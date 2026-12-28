// Notecraft · 统一的阅读页
//
// 全文只有这一处把「书」画到屏幕上，PDF 与 EPUB 走的是同一条路径：
//   ReaderController → BookPageCanvas → 屏幕
// 所以滚动惯性、翻页手势、缩放锚点、双击、键盘、点击区域这些**只有一份实现**。
// 这是「两种格式阅读体验完全相同」的落点：不是两套代码调得像，而是只有一套。
//
// 交互一览（两种格式完全一致）：
//   · 点击左右两侧 → 上一页 / 下一页
//   · 横向拖动超过阈值 → 翻页；双指捏合 / Ctrl+滚轮 → 缩放
//   · 滚轮 → 单页与双页模式下翻页；连续滚动模式下自然滚动
//   · 键盘 → ← → PageUp PageDown 翻页，+ - 缩放，0 适应宽度，T 目录
//   · 双击 → 在「适应宽度」与「适应整页」之间切换

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../demo/tokens.dart';
import '../engines/book_model.dart';
import '../engines/page_canvas.dart';
import 'reader_chrome.dart';
import 'reader_controller.dart';
import 'reader_highlights.dart';

/// 翻页的拖动阈值（逻辑像素）。太小会误触，太大要拖很久。
const double kFlipThreshold = 56;

/// 点黄块的命中容差（页内 point）。鼠标点得准，但触摸板与缩放手势的落点
/// 总有 1–2px 误差；正好点在黄块边上，不该被判成「点在空白处」。
const double kHighlightHitPad = 2;

/// 一条高亮在这一页上的命中矩形：markupId + 页内 point 坐标矩形。
///
/// 画黄块与「点黄块」共用这一份数据，两处不可能算出不一样的结果。
typedef HlRect = ({String markupId, ui.Rect rect});

class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.book,
    required this.dark,
    required this.onClose,
    required this.onToggleTheme,
    this.title,
    this.initialLayout,
    this.initialFit,
    this.initialPage = 0,
    this.initialToc = false,
    this.onPickFile,
    this.highlights = const <int, List<ReaderHighlight>>{},
    this.focusPage,
    this.onTapHighlight,
  });

  final BookSource book;
  final bool dark;
  final VoidCallback onClose;
  final VoidCallback onToggleTheme;
  final String? title;

  /// 「换一本书看」。只有阅读器独立入口（reader_main）传它 ——
  /// 从书架进来的那条路换书是「返回书架」，不需要这个按钮。
  /// 拖放虽然随时可用，但拖不动的时候总得留一个能点的口子。
  final VoidCallback? onPickFile;

  /// 初始版面 / 缩放方式 / 起始页。自动截图与「从书架续读」都靠它，
  /// 免得为了设一个初始值去操作界面。
  final ReaderLayout? initialLayout;
  final ReaderFit? initialFit;
  final int initialPage;

  /// 是否一进来就展开目录。目录面板没有可点的 DOM 节点，自动截图只能
  /// 靠这个参数把它打开。日常使用中它由用户点顶栏的目录按钮触发。
  final bool initialToc;

  /// 页号 → 这一页要涂黄的几段原文。
  ///
  /// 只存「文字」，不存矩形：矩形是排版的结果，缩放、重排之后会变，
  /// 由书自己按文字现算（见 [HighlightableBook.rectsForTextOn]）。
  final Map<int, List<ReaderHighlight>> highlights;

  /// 「翻到这一页」。与 [initialPage] 的区别是它在阅读器**已经开着**时也生效 ——
  /// 从搜索窗点一条摘录，要的就是同一本书当场跳过去，而不是重建整个阅读页。
  final int? focusPage;

  /// 点在某条高亮的黄块上时，把它的 markupId 交出去。
  ///
  /// 为 null 时黄块完全不参与命中判断，点击行为与没有高亮时一模一样
  /// （独立阅读器 reader_main 走的就是这条：那里没有摘录库，也就没窗可开）。
  final ValueChanged<String>? onTapHighlight;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  ReaderController? _controller;
  final ScrollController _scroll = ScrollController();

  /// 单页 / 双页那一路的纵向滚动（内容比视口高时才用得上）。
  /// 与 [_scroll] 分开：两条路的偏移语义不同（一个按页累加，一个按像素），
  /// 共用一个控制器会在切换版面时把位置带过去，看起来像「切一下就跳走了」。
  final ScrollController _vScroll = ScrollController();
  final FocusNode _focus = FocusNode(debugLabel: 'reader');

  /// 正在用代码滚动（滚到某一页），此时不要把滚动位置反算成页码，
  /// 否则会和动画打架、页码乱跳。
  bool _syncing = false;

  /// 页号 → 这一页的黄块矩形（markupId + 页内 point 矩形）。**按页缓存**：
  /// 缩放、切主题、滚动都会重建，而算矩形要先排版，重复算是白烧 CPU。
  /// 页数不多，不必淘汰；书或高亮集合一变就整份丢掉（页码与内容都换了，
  /// 留着就是错的）。
  final Map<int, Future<List<HlRect>>?> _hlRects = <int, Future<List<HlRect>>?>{};

  /// 已经落地的命中矩形，**同步可读** —— 点击命中判断没法 await 一个 Future。
  final Map<int, List<HlRect>> _hlDrawn = <int, List<HlRect>>{};

  /// 每页一个 key：命中判断靠它拿页自己的 RenderBox，把全局坐标换成页内坐标。
  final Map<int, GlobalKey> _pageKeys = <int, GlobalKey>{};

  ReaderController get _c => _controller!;

  /// 这一页要涂黄的矩形；没有高亮时返回 null —— 调用方据此**不**多挂一个
  /// FutureBuilder（绝大多数页都没有高亮，不该为它们多付一层构建开销）。
  Future<List<HlRect>>? _highlightRects(int page) {
    if (_hlRects.containsKey(page)) return _hlRects[page];
    final List<ReaderHighlight>? list = widget.highlights[page];
    final BookSource book = widget.book;
    Future<List<HlRect>>? future;
    // PDF 还不实现按文字取矩形（见 HighlightableBook 的注释），
    // 于是这里自然落到空表：不是特例分支，就是接口没实现。
    if (list != null && list.isNotEmpty && book is HighlightableBook) {
      // 显式 as：HighlightableBook 与 BookSource 之间没有继承关系，
      // 类型提升不成立，只能自己转。
      future = _rectsOf(book as HighlightableBook, page, list);
      // 算完顺手留一份同步可读的：点黄块时不可能现等这个 Future。
      unawaited(future.then((List<HlRect> r) {
        if (mounted) _hlDrawn[page] = r;
      }));
    }
    _hlRects[page] = future;
    return future;
  }

  /// 两份高亮表是否一模一样。外壳每次 build 都会新建一份 Map，
  /// 用 identical 比较会让缓存每帧作废（等于没缓存），所以这里比内容。
  /// 规模是「一本书的摘录条数」，几十条，逐条比不心疼。
  static bool _sameHighlights(
    Map<int, List<ReaderHighlight>> a,
    Map<int, List<ReaderHighlight>> b,
  ) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (final MapEntry<int, List<ReaderHighlight>> e in a.entries) {
      final List<ReaderHighlight>? other = b[e.key];
      if (other == null || other.length != e.value.length) return false;
      for (var i = 0; i < e.value.length; i++) {
        if (e.value[i].markupId != other[i].markupId) return false;
        if (e.value[i].text != other[i].text) return false;
      }
    }
    return true;
  }

  static Future<List<HlRect>> _rectsOf(
    HighlightableBook book,
    int page,
    List<ReaderHighlight> list,
  ) async {
    final List<HlRect> out = <HlRect>[];
    for (final ReaderHighlight h in list) {
      // 一条高亮可能落成好几个矩形（跨行、跨段），每个都单独记 markupId ——
      // 拍平成 List<Rect> 就再也说不出「这块是哪个摘录的」。
      for (final ui.Rect r in await book.rectsForTextOn(page, h.text)) {
        out.add((markupId: h.markupId, rect: r));
      }
    }
    return out;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 控制器在这里建而不是 initState：token 与亮度都来自 Theme，
    // 只有依赖建立之后才读得到。建的时候就把正确的规格传进去，
    // 省掉一次「先用错颜色排一遍、再重排一遍」。
    final t = context.tok;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final existing = _controller;
    if (existing == null) {
      _controller = ReaderController(book: widget.book, tokens: t, dark: isDark)
        ..addListener(_onChanged);
      // 初始版面：先设 layout 再设 fit —— zoom 是两者的函数，顺序反了会
      // 按单页算一次倍率，双页模式下第一帧就偏一半。
      final init = widget.initialLayout;
      if (init != null) _controller!.setLayout(init);
      final fit = widget.initialFit;
      if (fit != null) _controller!.setFit(fit);
      // focusPage（搜索窗点摘录）优先：它是「用户刚刚点名要看的那一页」，
      // initialPage 只是「上次读到哪」。
      final int? focus = widget.focusPage;
      if (focus != null) {
        _controller!.goTo(focus);
      } else if (widget.initialPage > 0) {
        _controller!.goTo(widget.initialPage);
      }
      // showToc/hideToc 会 notifyListeners，而 didChangeDependencies 正处在构建
      // 阶段，直接调等于在 build 里 setState。推到首帧之后再做。
      //
      // 目录默认常驻，所以这里必须主动把目录读出来 —— 以前唯一会加载它的是
      // 「用户点开目录」，默认展开的话侧栏摆在那儿、里面永远停在「正在读取目录…」。
      // 窄屏放不下 300 宽的侧栏（正文会被挤到只剩一百多），只在窄屏收起；
      // 用户仍可用顶栏按钮叫出来。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_layoutOf(context).isCompact) {
          _controller?.hideToc();
        } else {
          _controller?.openToc();
        }
      });
      return;
    }
    // 主题被外部改掉（切深浅色、换调色板）时跟上。
    if (!identical(t, existing.tokens) || isDark != existing.dark) {
      unawaited(existing.setTheme(t, isDark));
    }
  }

  @override
  void didUpdateWidget(covariant ReaderPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 换书：页码与正文全变了，缓存的矩形一条都不能留。
    // 高亮集合变了（用户新加/删了摘录）同理 —— 但矩形本身是按文字算的，
    // 旧的那些并没有错，只是我们无从知道哪条变了，整份重算更简单也更可靠。
    if (!identical(oldWidget.book, widget.book) ||
        !_sameHighlights(oldWidget.highlights, widget.highlights)) {
      _hlRects.clear();
      _hlDrawn.clear();
    }
    // 阅读器已经开着时又点了一条摘录（同一个 key，不重建），靠这里翻过去。
    final int? focus = widget.focusPage;
    if (focus != null && focus != oldWidget.focusPage) {
      _controller?.goTo(focus);
    }
  }

  void _onChanged() {
    if (!mounted) return;
    setState(() {});
    if (_c.layout == ReaderLayout.scroll && !_syncing) {
      _jumpToPage();
    }
  }

  void _jumpToPage() {
    if (!_scroll.hasClients) return;
    // +kReaderPad：连续滚动的 ListView 上下各留了一圈 kReaderPad，
    // 内容原点并不等于视口原点。少了这一截，跳过去总是「差一点点没到顶」。
    final target = _c.offsetOf(_c.page) + kReaderPad;
    if ((_scroll.offset - target).abs() < 2) return;
    _syncing = true;
    _scroll
        .animateTo(
          target.clamp(0, _scroll.position.maxScrollExtent),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        )
        .whenComplete(() => _syncing = false);
  }

  @override
  void dispose() {
    _controller?.removeListener(_onChanged);
    _controller?.dispose();
    _scroll.dispose();
    _vScroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _toggleTheme() async {
    // 主题归上层管（整个应用一起切）。这里只通知上层，真正的重排由
    // didChangeDependencies 收到新 token 后统一触发 —— 只有一处会重排。
    widget.onToggleTheme();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      // 这一层必须是 Material 而不是 ColoredBox：顶栏里有 PopupMenuButton（字号、
      // 排版、视图、缩放四个菜单），它按设计要一个 Material 祖先来拿墨水层。
      // 用 ColoredBox 时 release 构建看不出来（断言被关掉），debug 下整页顶一条红带：
      // 「No Material widget found.」
      child: Material(
        color: t.canvas,
        child: Column(
          children: <Widget>[
            ReaderTopBar(
              c: _c,
              onClose: widget.onClose,
              onToggleTheme: _toggleTheme,
              title: widget.title,
              onPickFile: widget.onPickFile,
            ),
            Expanded(
              child: Row(
                children: <Widget>[
                  if (_c.showToc)
                    ReaderTocPanel(
                      c: _c,
                      layout: _layoutOf(context),
                      onPick: (i) {
                        _c.pickToc(i);
                      },
                    ),
                  Expanded(child: _stage(t)),
                ],
              ),
            ),
            ReaderBottomBar(c: _c, layout: _layoutOf(context), compact: _layoutOf(context).isCompact),
          ],
        ),
      ),
    );
  }

  Layout _layoutOf(BuildContext context) =>
      Layout.of(BoxConstraints.tight(MediaQuery.sizeOf(context)));

  Widget _stage(NoteTokens t) {
    return LayoutBuilder(
      builder: (context, cons) {
        // 汇报视口尺寸 —— zoom 是它的函数。放在 build 里而不是 postFrame，
        // 是为了让本帧就用上正确尺寸，避免第一帧按错倍率画完再跳一下。
        if ((cons.maxWidth - _c.viewport.width).abs() > 0.5 ||
            (cons.maxHeight - _c.viewport.height).abs() > 0.5) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _c.setViewport(Size(cons.maxWidth, cons.maxHeight));
          });
        }

        final stage = _c.layout == ReaderLayout.scroll
            ? _scrollStage(t, cons)
            : _pageStage(t, cons);

        return Stack(
          children: <Widget>[
            Positioned.fill(
              child: _gestureLayer(child: stage, viewWidth: cons.maxWidth),
            ),
            if (_c.busy) Positioned.fill(child: _busyOverlay(t)),
          ],
        );
      },
    );
  }

  /// 单页 / 双页：把页面居中摆好。
  Widget _pageStage(NoteTokens t, BoxConstraints cons) {
    final zoom = _c.zoom;
    final spread = _c.layout == ReaderLayout.spread;
    final left = spread && !_c.page.isEven ? _c.page - 1 : _c.page;
    final pages = <int>[left, if (spread) left + 1].where((p) => p < _c.pageCount).toList(growable: false);

    final w = pages.fold<double>(0, (a, p) => a + _c.sizeOf(p).width * zoom) +
        kPageGutter * (pages.length - 1);
    final h = pages.fold<double>(0, (a, p) => math.max(a, _c.sizeOf(p).height * zoom));

    return Scrollbar(
      controller: _vScroll,
      child: SingleChildScrollView(
        controller: _vScroll,
        scrollDirection: Axis.vertical,
        physics: h <= cons.maxHeight ? const NeverScrollableScrollPhysics() : null,
        child: SizedBox(
          width: cons.maxWidth,
          height: math.max(cons.maxHeight, h + kReaderPad * 2),
          child: Center(
            child: SizedBox(
              width: w,
              height: h,
              child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (var i = 0; i < pages.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(width: kPageGutter),
                  _pageView(pages[i], zoom),
                ],
              ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 连续滚动：所有页纵向连排。
  ///
  /// 用固定 itemExtent 而不是自适应高度：滚动条要能立刻算出总高度与位置，
  /// 而且每一页的高度本来就已知（PageSize × zoom），没有理由让布局再量一遍。
  Widget _scrollStage(NoteTokens t, BoxConstraints cons) {
    final zoom = _c.zoom;
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (_syncing) return false;
        if (n is ScrollUpdateNotification || n is ScrollEndNotification) {
          final p = _c.pageAtExtent(n.metrics.pixels - kReaderPad);
          if (p != _c.page) {
            // 滚动里改页码不能再触发「滚到某页」，否则会和手指抢。
            _syncing = true;
            _c.goTo(p);
            _syncing = false;
          }
        }
        return false;
      },
      child: Scrollbar(
        controller: _scroll,
        child: ListView.builder(
          controller: _scroll,
          padding: const EdgeInsets.symmetric(vertical: kReaderPad),
          itemCount: _c.pageCount,
          itemBuilder: (context, i) {
            final size = _c.sizeOf(i);
            return SizedBox(
              height: size.height * zoom + kScrollGap,
              child: Center(child: _pageView(i, zoom)),
            );
          },
        ),
      ),
    );
  }

  Widget _pageView(int page, double zoom) {
    final size = _c.sizeOf(page);
    // 位图页必须按**物理像素**渲，不能按逻辑像素。屏幕上 1 个逻辑像素往往对应
    // 1.25 / 1.5 / 2 个物理像素（Windows 显示缩放、Retina），只渲逻辑尺寸再让
    // 显卡拉大，整页就是糊的 —— 「原生很清晰的 PDF 跑出来很模糊」就是这条。
    // EPUB 走矢量绘制，多出来的分辨率对它没有意义，但也无害；多渲的像素由
    // BookSource 的 LRU 与 kMaxRasterPixels 兜住。
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final Future<List<HlRect>>? hl = _highlightRects(page);
    return FutureBuilder<PageContent>(
      future: _c.renderPage(page, zoom * dpr),
      builder: (context, snap) {
        // 这一页没有高亮：直接画空表，不多挂一层 FutureBuilder。
        if (hl == null) {
          return _canvas(page, zoom, size, snap.data, const <HlRect>[]);
        }
        return FutureBuilder<List<HlRect>>(
          future: hl,
          builder: (context, hs) {
            return _canvas(page, zoom, size, snap.data, hs.data ?? const <HlRect>[]);
          },
        );
      },
    );
  }

  /// 一页画布。两个 FutureBuilder 分支共用，免得参数表抄两遍、抄漏一个。
  Widget _canvas(
    int page,
    double zoom,
    PageSize size,
    PageContent? content,
    List<HlRect> hits,
  ) {
    // KeyedSubtree 是个代理组件：加这一层 key 不改画布的尺寸与位置，
    // 但命中判断能顺着它拿到这一页真正的 RenderBox。
    return KeyedSubtree(
      key: _pageKeys.putIfAbsent(page, () => GlobalKey()),
      child: BookPageCanvas(
        size: size,
        content: content,
        zoom: zoom,
        pageIndex: page,
        // 纸张颜色必须跟正文一致：正文的颜色在排版时就烘进绘制指令了，
        // 画布若固定用令牌的 paper，夜里会画出浅纸配浅字，整页看不见。
        paper: _c.paperColor,
        border: _c.paperBorderColor,
        // 深色主题下 PDF 的整页反相。位图本身仍是浅色纸，所以切主题不用重渲。
        rasterMatrix: _c.rasterFilter,
        // 矩形是**页内 point 坐标**，缩放由画布自己乘 —— 这里再乘一次就翻倍了。
        highlights: <ui.Rect>[for (final HlRect h in hits) h.rect],
      ),
    );
  }

  /// 手势层：点击翻页、拖动翻页、捏合缩放、滚轮。
  ///
  /// 用 [GestureDetector] 的 scale 系列而不是 drag：scale 能同时拿到
  /// 单指位移与双指倍率，一套回调就能区分「翻页」与「缩放」；
  /// 而 drag 与 scale 挂在同一个 detector 上会互相抢占。
  ///
  /// 两个必须自己记的状态（框架不给）：
  ///   · [ScaleStartDetails] **没有** scale —— 倍率是「相对 start 的比值」，
  ///     所以基准只能自己记；
  ///   · [ScaleEndDetails] **没有** focalPoint —— 结束时的落点只能在 update
  ///     里一路记下来。
  /// 想当然地写 `d.scale` / `d.localFocalPoint` 是编译不过的。
  /// 点到的黄块是哪条高亮的。null = 没点在黄块上。
  ///
  /// 坐标换算全交给这一页自己的 RenderBox（globalToLocal），不在这里重算
  /// 居中、页间距与滚动偏移 —— 那些一旦算错就是「点不准」，还极难查。
  String? _highlightAt(Offset global) {
    final double zoom = _c.zoom;
    if (zoom <= 0) return null;
    for (final MapEntry<int, List<HlRect>> e in _hlDrawn.entries) {
      if (e.value.isEmpty) continue;
      final RenderObject? ro = _pageKeys[e.key]?.currentContext?.findRenderObject();
      if (ro is! RenderBox || !ro.hasSize) continue;
      final Offset local = ro.globalToLocal(global);
      if (local.dx < 0 ||
          local.dy < 0 ||
          local.dx > ro.size.width ||
          local.dy > ro.size.height) {
        continue;
      }
      final Offset pt = local / zoom;
      // 后画的压在上面：矩形重叠时认最后一条。
      for (int i = e.value.length - 1; i >= 0; i--) {
        if (e.value[i].rect.inflate(kHighlightHitPad).contains(pt)) {
          return e.value[i].markupId;
        }
      }
    }
    return null;
  }

  Widget _gestureLayer({required Widget child, required double viewWidth}) {
    var startFocal = Offset.zero;
    var lastFocal = Offset.zero;
    var lastScale = 1.0;
    var zooming = false;

    return Listener(
      onPointerSignal: (e) {
        if (e is! PointerScrollEvent) return;
        final keys = HardwareKeyboard.instance.logicalKeysPressed;
        final zoomMod = keys.contains(LogicalKeyboardKey.controlLeft) ||
            keys.contains(LogicalKeyboardKey.controlRight) ||
            keys.contains(LogicalKeyboardKey.metaLeft) ||
            keys.contains(LogicalKeyboardKey.metaRight);
        if (zoomMod) {
          _c.zoomBy(e.scrollDelta.dy < 0 ? 1.08 : 1 / 1.08);
          return;
        }
        // 连续滚动模式下让 ListView 自己处理滚轮。
        if (_c.layout == ReaderLayout.scroll) return;
        if (e.scrollDelta.dy > 0) {
          _c.next();
        } else if (e.scrollDelta.dy < 0) {
          _c.prev();
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: () => _c.setFit(_c.fit == ReaderFit.width ? ReaderFit.page : ReaderFit.width),
        onTapUp: (d) {
          // 点在黄块上：先把这条摘录的编辑窗叫出来，并且**不翻页**。
          // 黄块比「左/右三分区」具体得多，先判它；没接回调时（独立阅读器）
          // 整段跳过，点击行为与没有高亮时一模一样。
          final ValueChanged<String>? tapHighlight = widget.onTapHighlight;
          if (tapHighlight != null) {
            final String? hit = _highlightAt(d.globalPosition);
            if (hit != null) {
              tapHighlight(hit);
              return;
            }
          }
          // 连续滚动模式里点击不翻页（用户是在滚，不是在翻）。
          if (_c.layout == ReaderLayout.scroll) return;
          // 用正文区自己的宽度，不能用 context.size —— 那是整个 ReaderPage 的宽度
          // （含常驻目录栏），而 localPosition 是正文区内的坐标。
          // 混用会让右侧翻页区被目录栏吃掉：实测读者宽 1176、目录栏 276、正文区 900，
          // 门槛却算成 x > 846（0.72 × 1176），于是右边只剩最后 54px 能点中。
          final double w = viewWidth;
          final double x = d.localPosition.dx;
          if (x < w * 0.28) {
            _c.prev();
          } else if (x > w * 0.72) {
            _c.next();
          }
          // 中间那一条以前用来开合目录。现在目录是常驻侧栏、只由它自己的 X
          // 或顶栏按钮收起，所以点正文中间什么都不做 —— 点到空白就把侧栏收掉
          // 是最容易让人恼火的一种「聪明」。
        },
        onScaleStart: (d) {
          startFocal = d.localFocalPoint;
          lastFocal = d.localFocalPoint;
          lastScale = 1.0;
          zooming = d.pointerCount >= 2;
        },
        onScaleUpdate: (d) {
          lastFocal = d.localFocalPoint;
          if (d.pointerCount >= 2 || (d.scale - lastScale).abs() > 0.02) {
            zooming = true;
            final f = lastScale == 0 ? 1.0 : d.scale / lastScale;
            if (f.isFinite && f > 0 && f != 1.0) _c.zoomBy(f);
            lastScale = d.scale;
          }
        },
        onScaleEnd: (d) {
          if (zooming) return;
          final dx = lastFocal.dx - startFocal.dx;
          final dy = lastFocal.dy - startFocal.dy;
          if (dx.abs() < kFlipThreshold || dx.abs() < dy.abs()) return;
          if (_c.layout == ReaderLayout.scroll) return;
          if (dx < 0) {
            _c.next();
          } else {
            _c.prev();
          }
        },
        child: child,
      ),
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.pageDown || k == LogicalKeyboardKey.space) {
      _c.next();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.pageUp) {
      _c.prev();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown) {
      if (_c.layout == ReaderLayout.scroll) {
        _scroll.jumpTo(math.min(_scroll.offset + 120, _scroll.position.maxScrollExtent));
      } else {
        _c.next();
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp) {
      if (_c.layout == ReaderLayout.scroll) {
        _scroll.jumpTo(math.max(_scroll.offset - 120, 0));
      } else {
        _c.prev();
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.equal || k == LogicalKeyboardKey.add) {
      _c.zoomBy(1.15);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.minus) {
      _c.zoomBy(1 / 1.15);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.digit0) {
      _c.fitWidth();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyT) {
      _c.toggleToc();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.escape) {
      if (_c.showToc) {
        _c.hideToc();
      } else {
        widget.onClose();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// 重排期间的遮罩。用进度条而不是转圈：重排是「有确定终点」的活，
  /// 进度条能让用户知道还要等多久。
  Widget _busyOverlay(NoteTokens t) {
    return ColoredBox(
      color: t.canvas.withValues(alpha: 0.82),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text('正在重新排版…', style: TextStyle(fontSize: 13, color: t.muted)),
            const SizedBox(height: 12),
            SizedBox(
              width: 200,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: _c.busyProgress.clamp(0.0, 1.0),
                  minHeight: 4,
                  backgroundColor: t.panel2,
                  valueColor: AlwaysStoppedAnimation<Color>(t.accent),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '${(_c.busyProgress * 100).round()}%',
              style: TextStyle(fontSize: 11.5, color: t.faint),
            ),
          ],
        ),
      ),
    );
  }
}
