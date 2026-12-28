// Notecraft · 分页显示单元：给一页书 + 适配方式 + 缩放，画出那张纸
//
// 与 reader_page.dart 是同一条口径（BookSource → BookPageCanvas），区别只在
// 这里不依赖 ReaderController：控制器管的是「读什么书、翻到哪、进度怎么记」，
// 这里只管「把第 N 页按倍率摆到舞台上」。拆开是为了能单独测，也能嵌进别的
// 外壳（分栏并排、缩略图流）而不必再抄一份画页代码。
//
// 两条硬约定：
//   * **缩放不重排**。倍率只做画布变换（BookPageCanvas.zoom）与渲染请求
//     （RenderRequest.scale），页面的逻辑尺寸永远是 pageSizeAt 给的那个值 ——
//     这是「放大不撕裂」的前提。
//   * **组件不缓存**。渲染结果的缓存归 BookSource（翻页来回、缩放微调都会
//     重复请求同一页）；这里只留住「正在飞的那一个 Future」，免得每帧重建
//     Future 把 FutureBuilder 打回 loading（那看起来就是翻页闪一下白）。

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../app/log.dart';
import '../../engines/book_model.dart';
import '../../engines/page_canvas.dart';
import '../../legacy/epub_engine/epub_layout.dart';
import '../../legacy/epub_engine/epub_managed_page_renderer.dart';
import '../../legacy/epub_engine/epub_source.dart';
import '../a11y/paged_semantics.dart';
import 'paged_picture_cache.dart';

/// 适配方式。与阅读器外壳现有三档语义一致：hybrid_main.dart 的
/// ReaderFitMode、page_canvas.dart 的 ViewFit 都是这三档。
enum PagedFit { fitWidth, fitPage, actual }

/// 把一页塞进可用区域。
///
/// [pageSize] 是这一页的逻辑尺寸（point）；[box] 是舞台可用尺寸（逻辑像素）；
/// [margin] 是四周留白（px，**每一边**），fitWidth / fitPage 都要从 box 里
/// 各扣掉两条。
///
/// 返回「每 point 对应多少逻辑像素」的倍率。
///
/// 兜底一律返回 1.0：box 为 0 / 负 / 无穷、纸张尺寸非法，都不得返回 NaN 或
/// 负数 —— 那种值会让 SizedBox 抛断言，整页直接白屏。
double fitScaleFor({
  required Size pageSize,
  required Size box,
  required PagedFit fit,
  double margin = 0,
}) {
  if (fit == PagedFit.actual) return 1.0;
  if (!pageSize.width.isFinite || pageSize.width <= 0) return 1.0;

  final double m = (margin.isFinite && margin > 0) ? margin : 0;
  final double w = box.width - m * 2;
  final double h = box.height - m * 2;

  switch (fit) {
    case PagedFit.fitWidth:
      // 宽度塞满：高度溢出就溢出，交给外壳的滚动条。
      if (!w.isFinite || w <= 0) return 1.0;
      return w / pageSize.width;
    case PagedFit.fitPage:
      // 整页塞进去：宽高都得放得下，取更紧的那一边。
      if (!pageSize.height.isFinite || pageSize.height <= 0) return 1.0;
      if (!w.isFinite || w <= 0 || !h.isFinite || h <= 0) return 1.0;
      return math.min(w / pageSize.width, h / pageSize.height);
    case PagedFit.actual:
      return 1.0;
  }
}

/// 一页。尺寸 = 页面逻辑尺寸 × 适配倍率 × [zoomMul]。
///
/// 用 StatefulWidget 而不是 StatelessWidget，是因为 [BookSource.render] 是
/// 异步的，而 FutureBuilder 的 future 每帧新建一个对象就会被重置回 loading。
/// 状态里只记「当前正在飞的 Future 和它的 key」，不记渲染结果 —— 结果归
/// BookSource 的缓存。
class PagedPageView extends StatefulWidget {
  const PagedPageView({
    super.key,
    required this.book,
    required this.pageIndex,
    required this.fit,
    required this.zoomMul,
    required this.margin,
    required this.paper,
    this.ink,
    required this.border,
    this.showPageNumber = true,
    this.pageNumberColor,
    this.scaleOverride,
    this.sizeToContent = false,
    this.managedRenderer,
    this.animateGif = true,
    this.contentRevision = 0,
  });

  /// Existing reader setting: false pauses EPUB GIFs at their first frame.
  final bool animateGif;

  /// 这一页内容的版本号。同一 [book] 身份下某页被就地更新（例如译文替换）
  /// 时，宿主把 `EpubBookSource.pageRevision(page)` 传进来；值一变就只重发
  /// 这一页的渲染并让矢量缓存键带上它。默认 0 时键与既有调用方一致。
  final int contentRevision;

  /// [managed-image experiment] Optional injected managed renderer. null
  /// (default, used by production readers) keeps the entire legacy
  /// book.render/PagedVectorCache path unchanged. When non-null this view
  /// renders through [EpubManagedPageRenderer.renderPage] and owns the
  /// returned display lease until the State is disposed or the picture is
  /// replaced and the new content has been painted.
  final EpubManagedPageRenderer? managedRenderer;

  final BookSource book;

  /// 0 基页码。
  final int pageIndex;

  final PagedFit fit;

  /// 用户额外放大倍数。1.0 = 不额外放大。
  final double zoomMul;

  /// 舞台四周留白（px，每一边）。
  final double margin;

  /// 纸张颜色。必须跟正文的排版色一致（夜里深纸配浅字），否则整页看不见。
  final ui.Color paper;

  /// 正文字色：占位骨架条由它派生（见 BookPageCanvas.ink 的注释）。
  final ui.Color? ink;

  /// 纸张描边色。
  final ui.Color border;

  /// 是否在这一页的纸面上显示 1 基页码。
  final bool showPageNumber;

  /// 页码色；null = 组件自带的兜底色。外壳配色板传进来。
  final Color? pageNumberColor;

  /// 直接用这个倍率，跳过组件自己按约束算适配。
  ///
  /// 为什么需要：外壳要能自己决定「一页多大」（比如把外层留白、面板宽度一起
  /// 算进去，或者把用户的额外缩放一起乘进来）。给了它就等于说「尺寸我算好了，
  /// 你只管画」。
  final double? scaleOverride;

  /// true = 尺寸严格等于「纸 × 倍率」，**不再用 OverflowBox 撑开约束**。
  ///
  /// 为什么需要：OverflowBox 的语义是「拿父级给的约束当自己的尺寸」，放进
  /// 可滚动/可平移的父级（约束无限）时它自己就成无限大 —— 直接布局崩。
  /// 可滚动场景必须走这一档，让纸的高矮成为滚动内容的一部分。
  final bool sizeToContent;

  @override
  State<PagedPageView> createState() => _PagedPageViewState();
}

/// 只提供语义、不画任何东西的画笔。
///
/// `CustomPaint` 的 `semanticsBuilder` 是 Flutter 给"自绘内容"暴露无障碍节点的
/// 唯一入口：没有它，TextPainter 画出来的字在系统里等于不存在。
class _LineSemanticsPainter extends CustomPainter {
  _LineSemanticsPainter(this.lines);

  final List<CustomPainterSemantics> lines;

  @override
  void paint(ui.Canvas canvas, ui.Size size) {}

  @override
  SemanticsBuilderCallback get semanticsBuilder =>
      (ui.Size size) => lines;

  @override
  bool shouldRepaint(_LineSemanticsPainter old) => !identical(old.lines, lines);
}

/// `_last` 的内容与归属：三者绑定在一起，不可能只改一半。
class _LastRendered {
  const _LastRendered({
    required this.content,
    required this.page,
    required this.paper,
  });

  final PageContent content;
  final int page;
  final ui.Color paper;
}

/// Managed-path page content variants. Preview and HD are distinct types,
/// cache keys and leases; the State keeps the owning lease alive while its
/// content is displayed or pending release.
enum _ManagedKind { preview, hd }

class _ManagedPageContent extends VectorPage {
  _ManagedPageContent(ManagedPageView view, ValueNotifier<int> clock)
    : super(
        size: view.pageSize,
        repaint: view.motions.isEmpty ? null : clock,
        draw: (ui.Canvas canvas) => view.paint(canvas, elapsedMs: clock.value),
      );
}

/// Legacy vector page whose static base is cached as a Picture while its few
/// animated native layers are repainted from a clock. Keeps the default reader
/// path on cached page replay instead of re-recording text/image every frame.
class _LegacyScenePage extends VectorPage {
  _LegacyScenePage({
    required PageSize size,
    required ui.Picture picture,
    required EpubVectorPage source,
    required ValueNotifier<int> clock,
  }) : super(
         size: size,
         repaint: clock,
         draw: (ui.Canvas canvas) {
           canvas.drawPicture(picture);
           source.paintSceneOverlay(canvas, clock.value);
         },
       );

  @override
  bool get hasAnimatedScene => true;
}

class _ManagedPreviewContent extends VectorPage {
  _ManagedPreviewContent(ManagedPreviewView view)
    : super(
        size: view.pageSize,
        draw: (ui.Canvas canvas) => view.paint(canvas),
      );
}

/// One adopted managed display root: either a 128px PREVIEW page or an HD page.
class _ManagedActive {
  _ManagedActive._({
    required this.kind,
    required this.page,
    required this.paper,
    required this.renderer,
    required this.book,
    required this.token,
    required this.content,
    this.hd,
    this.preview,
  });

  factory _ManagedActive.hd(
    ManagedPageView view,
    int token,
    int page,
    ui.Color paper,
    EpubManagedPageRenderer renderer,
    BookSource book,
    ValueNotifier<int> sceneClock,
  ) => _ManagedActive._(
    kind: _ManagedKind.hd,
    page: page,
    paper: paper,
    renderer: renderer,
    book: book,
    token: token,
    content: _ManagedPageContent(view, sceneClock),
    hd: view,
  );

  factory _ManagedActive.preview(
    ManagedPreviewView view,
    int token,
    int page,
    ui.Color paper,
    EpubManagedPageRenderer renderer,
    BookSource book,
  ) => _ManagedActive._(
    kind: _ManagedKind.preview,
    page: page,
    paper: paper,
    renderer: renderer,
    book: book,
    token: token,
    content: _ManagedPreviewContent(view),
    preview: view,
  );

  final _ManagedKind kind;
  final int page;
  final ui.Color paper;
  final EpubManagedPageRenderer renderer;
  final BookSource book;
  final int token;
  final PageContent content;
  final ManagedPageView? hd;
  final ManagedPreviewView? preview;

  bool get isPreview => kind == _ManagedKind.preview;

  /// Only an HD page may suppress a late lower-fidelity preview for the same
  /// visible page/paper/book/renderer (zoom changes never downgrade HD).
  bool reusableFor(PagedPageView widget) =>
      page == widget.pageIndex &&
      paper == widget.paper &&
      identical(renderer, widget.managedRenderer) &&
      identical(book, widget.book);

  bool get isReleased => isPreview ? preview!.isReleased : hd!.isReleased;

  void release() {
    if (isPreview) {
      preview!.release();
    } else {
      hd!.release();
    }
  }
}

class _PagedPageViewState extends State<PagedPageView> {
  // ── managed path state (all unused when widget.managedRenderer == null) ──
  Future<PageContent>? _managedRender;
  String? _managedKey;
  int _managedRequestSeq = 0;
  bool _managedDisposed = false;
  final ValueNotifier<int> _sceneClockValue = ValueNotifier<int>(0);
  final Stopwatch _sceneClock = Stopwatch();
  Timer? _sceneTimer;
  bool _sceneTickerEnabled = true;

  bool get _hasAnimatedPage {
    if (_managedActive?.hd?.motions.isNotEmpty ?? false) return true;
    final _LastRendered? last = _last;
    if (last == null ||
        last.page != widget.pageIndex ||
        last.paper != widget.paper) {
      return false;
    }
    final PageContent content = last.content;
    return content is VectorPage && content.hasAnimatedScene;
  }

  void _syncSceneClock() {
    if (_managedDisposed || !mounted) return;
    final bool active = _sceneTickerEnabled && _hasAnimatedPage;
    if (active) {
      if (!_sceneClock.isRunning) _sceneClock.start();
      _sceneTimer ??= Timer.periodic(const Duration(milliseconds: 40), (_) {
        if (!mounted || _managedDisposed) return;
        if (!_hasAnimatedPage) {
          _syncSceneClock();
          return;
        }
        _sceneClockValue.value = _sceneClock.elapsedMilliseconds;
      });
    } else {
      _sceneTimer?.cancel();
      _sceneTimer = null;
      _sceneClock.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sceneTickerEnabled = TickerMode.of(context);
    _syncSceneClock();
  }

  /// Currently displayed managed page (HD or preview) with its owned lease.
  _ManagedActive? _managedActive;

  /// Old adopted roots held only until the frame that paints their replacement
  /// ends. Each is released exactly once (idempotent).
  final List<_ManagedActive> _managedRetiredPending = <_ManagedActive>[];
  bool _managedReleaseScheduled = false;

  /// 正在渲的那一页。null = 还没发起（第一帧之前）。
  Future<PageContent>? _render;
  int _renderRevision = 0;

  /// [_render] 对应的「页码@渲染倍率」。倍率本身没进 state，全靠这个 key 比。
  String? _renderKey;

  /// 最近一次成功渲染的内容，**连同它的归属**。
  ///
  /// 为什么三个值合成一个对象：它们必须同时更新。早先是 `_lastGood` +
  /// `_lastGoodPage` + `_lastGoodPaper` 三个独立字段，我漏更新过一次 page/paper，
  /// 于是切主题时把上一页的旧主题内容顶了上来 —— 屏幕上「纸变了、字没变」。
  /// 合成一个不可变值之后，这种「只改一半」的错误在类型上就不可能发生。
  _LastRendered? _last;

  @override
  void didUpdateWidget(covariant PagedPageView old) {
    super.didUpdateWidget(old);
    // 只对「页码 / 倍率 / 纸」变了重新发起。倍率还受舞台尺寸与物理像素比
    // 影响，那两个不是 widget 参数，交给 [_renderFor] 的 key 兜住。
    // 纸色也算一条：EPUB 的字色是排版时烘进绘制指令的，换纸必须重排。
    final bool paperChanged = old.paper != widget.paper;
    final bool gifChanged = old.animateGif != widget.animateGif;
    final bool bookChanged = !identical(old.book, widget.book);
    final bool rendererChanged = !identical(
      old.managedRenderer,
      widget.managedRenderer,
    );
    final bool revisionChanged = old.contentRevision != widget.contentRevision;
    if (bookChanged ||
        old.pageIndex != widget.pageIndex ||
        old.fit != widget.fit ||
        old.zoomMul != widget.zoomMul ||
        old.margin != widget.margin ||
        paperChanged ||
        gifChanged ||
        rendererChanged ||
        revisionChanged) {
      if (old.managedRenderer != null || widget.managedRenderer != null) {
        // Managed path: invalidate in-flight preview/HD tokens but DO NOT
        // release the currently displayed root here. It stays alive while the
        // replacement renders and is released only after the replacement has
        // been painted (or immediately if State is disposed).
        _managedRequestSeq++;
        _managedRender = null;
        _managedKey = null;
        if (old.managedRenderer != null && widget.managedRenderer == null) {
          _retireManagedForLegacySwitch();
        }
      }
      _renderRevision++;
      _render = null;
      _renderKey = null;
      // **换纸 = 旧内容作废，必须一起丢掉。**
      //
      // 实测的证据（NC_LOG 的 [draw] 行，同一毫秒内两条）：
      //   draw page=0 ink=ff1c1917   ← 旧主题的字色，先画了一次
      //   draw page=0 ink=ffe1e1e1   ← 新主题，后画
      // 两个 CustomPaint 同时在树上，旧的盖住了新的 —— 屏幕上就是「纸变深了
      // 但字还是黑的」。
      //
      // 根因是 _lastGood 只在「新内容还没来」时顶替，而切主题那一刻它保存的
      // 正是旧主题录的 VectorPage（颜色烘在 TextPainter 里）。既然换纸就一定
      // 要换色，这份旧内容没有任何复用价值 —— 直接丢掉，让这一帧显示空白纸，
      // 新内容到达后立刻画上。
      //
      // 翻页那条路不能丢（那正是修「翻页闪骨架条」用的），所以只在换纸/换书时丢。
      if (paperChanged || bookChanged || gifChanged) {
        _last = null;
      }
    }
    if (bookChanged || paperChanged || gifChanged || old.pageIndex != widget.pageIndex) {
      _sceneClock.reset();
      _sceneClockValue.value = 0;
      _syncSceneClock();
    }
  }

  /// 取这一页的渲染 Future；同一个「页码 + 倍率」不会重复发起。
  ///
  /// 返回的 [VectorPage] 已经过 [PagedVectorCache] 折成「画一条 drawPicture」的
  /// 等价物：绘制成本与页面复杂度脱钩，也不随倍率重录（键里没有 zoom）。
  Future<PageContent> _renderFor(double scale) {
    if (widget.managedRenderer != null) return _renderForManaged(scale);
    final int page = widget.pageIndex;
    final String sc = scale.toStringAsFixed(4);
    // 纸色必须进 key。EPUB 的字色是在**排版那一刻**烘进 TextPainter 的，而
    // 渲染结果按 key 缓存 —— 早先 key 只有「页码@倍率」，切主题后纸色变了、
    // key 没变，于是**复用上一主题的 Picture**：已经渲染过的那几页停在旧字色，
    // 只有还没渲的页拿到新颜色。用户看到的正是「上面几页不反色、下面两页后
    // 跳出来而且颜色不对」。
    //
    // 和 didUpdateWidget 里那条「纸色变了就清 _render」是一件事的两半：
    // 那条管「已经发起的」，这条管「缓存里复用的」。
    final String key =
        '$page@$sc@${widget.paper.toARGB32()}@gif:${widget.animateGif}'
        '@rev:${widget.contentRevision}';
    final Future<PageContent>? hit = _render;
    if (hit != null && _renderKey == key) return hit;
    final int revision = ++_renderRevision;
    final Future<PageContent> f = widget.book
        .render(
          RenderRequest(
            page: widget.pageIndex,
            scale: scale,
            style: PageStyle(background: widget.paper),
            animateGif: widget.animateGif,
          ),
        )
        .then<PageContent>(
          (content) => mounted && revision == _renderRevision ? _cached(content) : content,
        );
    _render = f;
    _renderKey = key;
    return f;
  }

  /// 矢量页过一遍 [PagedVectorCache]：同一页同纸色只录一次 Picture，之后每次
  /// 重画都只是 drawPicture。
  ///
  /// 位图页（PDF）原样返回 —— 缓存归 PdfBookSource 自己那份 LRU，这里再包一层
  /// 既没收益，还会把它按倍率渲好的位图藏起来。
  PageContent _cached(PageContent content) {
    if (content is! VectorPage) return content;
    // 同一本书就地更新了这一页时，书的身份（layoutSeq）和页号都没变，
    // 只有 contentRevision 变了。Picture 缓存键必须带上它，否则会命中旧
    // 内容录下的 Picture。revision 为 0 时原样透传，老调用方的键不变。
    final VectorPage vector = _revisioned(content);
    // **诊断开关**：临时绕过 Picture 缓存，验证「切主题后字色不对」是不是缓存
    // 命中了旧主题录的 Picture。设 NC_NOCACHE=1 生效。
    if (vector is EpubVectorPage && vector.hasAnimatedOverlay) {
      final CachedVectorPage cached = PagedVectorCache.of(
        book: widget.book,
        page: widget.pageIndex,
        paper: widget.paper,
        content: vector,
      );
      // Cached picture excludes the rotating layers; this small wrapper owns
      // the repaint clock and draws only those layers on top each tick.
      return _LegacyScenePage(
        size: vector.size,
        picture: cached.picture,
        source: vector,
        clock: _sceneClockValue,
      );
    }
    if (Log.instance.noPictureCache) return vector;
    return PagedVectorCache.of(
      book: widget.book,
      page: widget.pageIndex,
      paper: widget.paper,
      content: vector,
    ).page;
  }

  /// 把 [PagedPageView.contentRevision] 并入 EPUB 矢量页的缓存 tag。
  ///
  /// 只有非 0 revision 的 [EpubVectorPage] 才换 tag；默认 0 以及非 EPUB
  /// 矢量页（PDF 等）原样返回，缓存键完全不变。
  VectorPage _revisioned(VectorPage content) {
    if (widget.contentRevision == 0 || content is! EpubVectorPage) {
      return content;
    }
    return EpubVectorPage(
      size: content.size,
      draw: content.draw,
      buckets: content.buckets,
      motions: content.motions,
      gifOverlays: content.gifOverlays,
      sceneOrigin: content.sceneOrigin,
      sceneColors: content.sceneColors,
      tagOverride: '${content.tag}|rev:${widget.contentRevision}',
    );
  }

  // ── managed two-stage (preview → HD) helpers ──────────────────────────
  bool _managedCurrent(
    int token,
    EpubManagedPageRenderer renderer,
    int page,
    ui.Color paper,
  ) =>
      mounted &&
      !_managedDisposed &&
      token == _managedRequestSeq &&
      identical(widget.managedRenderer, renderer) &&
      widget.pageIndex == page &&
      widget.paper == paper;

  Future<PageContent> _renderForManaged(double scale) {
    final EpubManagedPageRenderer renderer = widget.managedRenderer!;
    final int page = widget.pageIndex;
    final ui.Color paper = widget.paper;
    final BookSource book = widget.book;
    final String sc = scale.toStringAsFixed(4);
    final String key =
        'managed:$page@$sc@${paper.toARGB32()}@${identityHashCode(renderer)}'
        '@rev:${widget.contentRevision}';
    final Future<PageContent>? hit = _managedRender;
    if (hit != null && _managedKey == key) return hit;
    final int token = ++_managedRequestSeq;
    final Completer<PageContent> completer = Completer<PageContent>();
    _managedRender = completer.future;
    _managedKey = key;

    // Stage 1 (preview) and stage 2 (HD) start concurrently. Each carries the
    // request token + kind; every stale/late result releases its own lease
    // immediately and never publishes or calls setState.
    unawaited(
      renderer
          .renderPreviewPage(page: page, paper: paper)
          .then<void>(
            (ManagedPreviewView? pv) {
              if (pv == null) return;
              if (!_managedCurrent(token, renderer, page, paper)) {
                pv.release();
                return;
              }
              _onManagedPreview(pv, token, page, paper, renderer, book);
            },
            onError: (Object e, StackTrace st) {
              // Preview is best-effort placeholder; HD path still decides display.
            },
          ),
    );
    unawaited(
      renderer
          .renderPage(page: page, scale: scale, paper: paper)
          .then<void>(
            (ManagedPageView hv) {
              if (!_managedCurrent(token, renderer, page, paper)) {
                hv.release();
                return;
              }
              _onManagedHd(hv, token, page, paper, renderer, book, completer);
            },
            onError: (Object e, StackTrace st) {
              if (!_managedCurrent(token, renderer, page, paper)) return;
              if (!completer.isCompleted) {
                final _ManagedActive? active = _managedActive;
                if (active != null &&
                    active.token == token &&
                    active.isPreview) {
                  // Preview is already on screen for this request: keep it as the
                  // best available frame instead of surfacing an error page.
                  completer.complete(active.content);
                } else {
                  completer.completeError(e, st);
                }
              }
            },
          ),
    );
    return completer.future;
  }

  void _onManagedPreview(
    ManagedPreviewView pv,
    int token,
    int page,
    ui.Color paper,
    EpubManagedPageRenderer renderer,
    BookSource book,
  ) {
    final _ManagedActive? active = _managedActive;
    if (active != null && !active.isPreview && active.reusableFor(widget)) {
      // HD is currently displayed for this exact page/paper/book and a newer
      // request (e.g. zoom) is pending: a late preview must never downgrade
      // the visible HD frame.
      pv.release();
      return;
    }
    final _ManagedActive next = _ManagedActive.preview(
      pv,
      token,
      page,
      paper,
      renderer,
      book,
    );
    setState(() {
      if (active != null && !identical(active, next)) {
        _managedRetiredPending.add(active);
      }
      _managedActive = next;
    });
    _syncSceneClock();
  }

  void _onManagedHd(
    ManagedPageView hv,
    int token,
    int page,
    ui.Color paper,
    EpubManagedPageRenderer renderer,
    BookSource book,
    Completer<PageContent> completer,
  ) {
    final _ManagedActive? active = _managedActive;
    if (active != null && active.hd != null && identical(active.hd, hv)) {
      // Defensive: duplicate HD delivery for the already-active view.
      hv.release();
      if (!completer.isCompleted) completer.complete(active.content);
      return;
    }
    final _ManagedActive next = _ManagedActive.hd(
      hv,
      token,
      page,
      paper,
      renderer,
      book,
      _sceneClockValue,
    );
    _sceneClock.reset();
    _sceneClockValue.value = 0;
    setState(() {
      if (active != null) _managedRetiredPending.add(active);
      _managedActive = next;
    });
    _syncSceneClock();
    if (!completer.isCompleted) completer.complete(next.content);
  }

  void _scheduleManagedRetireRelease() {
    if (_managedReleaseScheduled || _managedDisposed) return;
    _managedReleaseScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _managedReleaseScheduled = false;
      if (_managedDisposed) return;
      _releaseManagedPending();
    });
  }

  void _releaseManagedPending() {
    if (_managedRetiredPending.isEmpty) return;
    final List<_ManagedActive> release = List<_ManagedActive>.of(
      _managedRetiredPending,
    );
    _managedRetiredPending.clear();
    for (final _ManagedActive v in release) {
      v.release();
    }
  }

  /// Managed renderer removed while mounted: keep the old root alive until the
  /// current frame (which builds the legacy path) has finished painting.
  void _retireManagedForLegacySwitch() {
    final _ManagedActive? active = _managedActive;
    _managedActive = null;
    _syncSceneClock();
    if (active != null) _managedRetiredPending.add(active);
    if (_managedRetiredPending.isNotEmpty) {
      if (_managedReleaseScheduled) return;
      _managedReleaseScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _managedReleaseScheduled = false;
        if (_managedDisposed) return;
        _releaseManagedPending();
      });
    }
  }

  Widget _buildManagedCanvas(
    AsyncSnapshot<PageContent> snap,
    PageSize paperSize,
    double zoom,
  ) {
    final _ManagedActive? active = _managedActive;
    final bool reusable = active != null && active.reusableFor(widget);
    final PageContent? display = reusable ? active.content : null;
    // Only a frame that actually puts the newest active managed content into
    // the tree may retire older roots after this frame has painted.
    if (display != null && _managedRetiredPending.isNotEmpty) {
      _scheduleManagedRetireRelease();
    }
    return BookPageCanvas(
      size: paperSize,
      content: display,
      zoom: zoom,
      pageIndex: widget.pageIndex,
      paper: widget.paper,
      ink: widget.ink,
      border: widget.border,
    );
  }

  @override
  void dispose() {
    _managedDisposed = true;
    _sceneTimer?.cancel();
    _sceneTimer = null;
    _sceneClock.stop();
    _sceneClockValue.dispose();
    _managedRequestSeq++;
    _managedRender = null;
    _managedKey = null;
    final List<_ManagedActive> release = <_ManagedActive>[
      ..._managedRetiredPending,
      ?_managedActive,
    ];
    _managedRetiredPending.clear();
    _managedActive = null;
    for (final _ManagedActive v in release) {
      v.release();
    }
    // Legacy path: these can own recorded Pictures/Paragraphs after the book's
    // source is retired. Drop them here so embedded-font buffers are not pinned
    // until this disposed State happens to be garbage-collected.
    _render = null;
    _renderKey = null;
    _last = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints cons) {
        final PageSize paperSize = widget.book.pageSizeAt(widget.pageIndex);
        final double fit = fitScaleFor(
          pageSize: Size(paperSize.width, paperSize.height),
          box: Size(cons.maxWidth, cons.maxHeight),
          fit: widget.fit,
          margin: widget.margin,
        );
        // 显示倍率 = 适配倍率 × 用户额外放大倍数。
        final double zoom = widget.scaleOverride ?? (fit * widget.zoomMul);
        // 渲染倍率再乘物理像素比：屏幕上 1 个逻辑像素常对应 1.25 / 1.5 / 2 个
        // 物理像素，只按逻辑尺寸渲再让显卡拉大，整页就是糊的（reader_page.dart
        // 那条「原生很清晰、跑出来很模糊」的注释说的就是这件事）。矢量页
        // （EPUB）多渲的像素无害 —— 它根本不看 scale，绘制指令是 point 坐标。
        final double renderScale =
            zoom * MediaQuery.devicePixelRatioOf(context);

        // **无障碍语义层**：让系统（以及欧路/有道这类"划词取词"工具）能读到这一页的文字。
        // 我们自绘文本，没有节点 ⟹ UIA 在光标下取不到东西（用户 2026-11-13 报的最基本需求）。
        // 只对 EPUB（有 LaidOutPage）做；位图页（PDF）跳过。
        final BookSource book = widget.book;
        final LaidOutPage? laidOut = book is EpubBookSource
            ? book.laidOutAt(widget.pageIndex)
            : null;
        final List<CustomPainterSemantics> lineSemantics = laidOut == null
            ? const <CustomPainterSemantics>[]
            : buildPagedLineSemantics(
                page: laidOut,
                zoom: zoom,
                textDirection: Directionality.of(context),
              );

        final Widget sheet = Stack(
          children: <Widget>[
            Positioned.fill(
              child: FutureBuilder<PageContent>(
                future: _renderFor(renderScale),
                builder:
                    (BuildContext context, AsyncSnapshot<PageContent> snap) {
                      if (widget.managedRenderer != null) {
                        return _buildManagedCanvas(snap, paperSize, zoom);
                      }
                      // **新请求在飞的时候保留上一帧内容**，不要回到 loading。
                      //
                      // 换主题 / 换倍率 / 翻页都会发起新 render，而 FutureBuilder 一
                      // 拿到新 future 就先给 snapshot.data = null —— 于是书页在那一
                      // 帧变成骨架条：用户看到的「翻页一瞬间会闪过一行一行的圆角
                      // 矩形」就是这个（那不是白条，是**占位骨架条**本身）。
                      // 保留旧内容，新内容到了直接替换，中间没有任何空档。
                      final PageContent? ready = snap.connectionState == ConnectionState.done ? snap.data : null;
                      if (ready != null) {
                        _last = _LastRendered(
                          content: ready,
                          page: widget.pageIndex,
                          paper: widget.paper,
                        );
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) _syncSceneClock();
                        });
                      }
                      // 只有「同一页 + 同一张纸」才允许拿旧内容顶替：否则会显示错页
                      // 或错主题（切明暗时纸色变了，旧 Picture 的字色是旧的）。
                      final _LastRendered? last = _last;
                      final bool canReuse =
                          last != null &&
                          last.page == widget.pageIndex &&
                          last.paper == widget.paper;
                      return BookPageCanvas(
                        size: paperSize,
                        content: ready ?? (canReuse ? last.content : null),
                        zoom: zoom,
                        pageIndex: widget.pageIndex,
                        paper: widget.paper,
                        // 占位骨架条模仿字，所以要墨色 —— 与正文同一个来源。
                        ink: widget.ink,
                        border: widget.border,
                      );
                    },
              ),
            ),
            if (lineSemantics.isNotEmpty)
              Positioned.fill(
                // 不可见、不吃事件：只提供语义节点。
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _LineSemanticsPainter(lineSemantics),
                  ),
                ),
              ),
            if (widget.showPageNumber)
              Positioned(
                left: 0,
                right: 0,
                bottom: 8,
                child: IgnorePointer(
                  child: Center(
                    child: _PageNumber(
                      n: widget.pageIndex + 1,
                      color: widget.pageNumberColor,
                    ),
                  ),
                ),
              ),
          ],
        );

        // RepaintBoundary：纸自带一层独立绘制边界。
        //
        // 这是「重渲染传导到全屏」的闸门 —— 一页的 Picture 换了、页码那个
        // Positioned 动了、外面的墨层重画了，都只重绘**这一张纸**这一层，
        // 不会把整块舞台（含旁边那条长纸带、右缘滚动条）一起重绘。
        // 纸的内部除了这层之外没有别的边界，所以它恰好圈住「一页的像素」。
        //
        // sizeToContent：给外层滚动/平移用，纸的高矮就是内容的真实高矮。
        if (widget.sizeToContent) {
          return RepaintBoundary(
            child: SizedBox(
              width: paperSize.width * zoom,
              height: paperSize.height * zoom,
              child: sheet,
            ),
          );
        }

        return Padding(
          // 留白：与 fitScaleFor 扣掉的是同一条边距，纸才真正落在留白之内。
          padding: EdgeInsets.all(widget.margin),
          // OverflowBox：纸的尺寸由上面的公式**唯一决定**，不被舞台夹扁。
          // fitWidth 下高度本来就该溢出（交给外壳滚动），若让父级的约束把它
          // 压矮，页面会被裁掉下半截 —— 那不是适配，那是截断。
          child: OverflowBox(
            alignment: Alignment.center,
            minWidth: 0,
            minHeight: 0,
            maxWidth: double.infinity,
            maxHeight: double.infinity,
            child: RepaintBoundary(
              child: SizedBox(
                width: paperSize.width * zoom,
                height: paperSize.height * zoom,
                child: sheet,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 页脚页码：1 基，压在纸面下缘。
///
/// 为什么不交给 BookPageCanvas 的 pageNumber 参数：那个参数目前是**死参数**，
/// 画布声明了它却从未在 build 里用过（page_canvas.dart 里只有形参与字段两处
/// 出现）。所以这一层自己不传它、自己画 —— 将来画布真去实现那个参数时也不会
/// 变成画两遍。集成方二选一即可。
class _PageNumber extends StatelessWidget {
  const _PageNumber({required this.n, this.color});

  final int n;

  /// 页码色由外壳给。**不读 context.tok** —— 这个组件要能嵌进不提供
  /// NoteTokens 的外壳（阅读器用的是自己的 Chrome 色板，没有那套令牌；
  /// 早先在这里读令牌，装进阅读器就 build 抛异常，release 下渲染成一块灰）。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final Color c = color ?? const Color(0x801C1917);
    return Text('$n', style: TextStyle(fontSize: 11.5, color: c));
  }
}
