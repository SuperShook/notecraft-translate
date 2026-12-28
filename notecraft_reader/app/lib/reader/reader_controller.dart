// Notecraft · 阅读器状态机
//
// 这个文件里**没有一处**判断「这是 PDF 还是 EPUB」。所有格式差异都被
// [BookSource] 挡住了：翻页、缩放、适应宽度、目录、进度、主题，全部只跟
// 抽象打交道。EPUB 多出来的「能重排」能力用 [ReflowableBook] 这个接口询问，
// 而不是去问格式 —— 前者可扩展（将来 MOBI、TXT 也能重排），后者会把
// 格式判断撒得到处都是。
//
// 状态放在这里而不是 StatefulWidget 里，是因为同一份状态要被顶栏、正文、
// 底栏、目录面板四处读，靠 setState 往上抛回调会很快变成一团。

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

// material 里也有一个 PageMetrics（PageView 的），与 book_model 的同名，
// 这里只用到后者的语义，所以把前者挡掉。
import 'package:flutter/material.dart' hide PageMetrics;

import '../demo/tokens.dart';
import '../engines/book_model.dart';
// 页面缝隙与「适应宽度/适应整页」的算法放在 page_canvas 里 —— 画布与状态机
// 必须用同一套数字，否则居中会偏。宁可让状态机依赖这个文件，也不要各算一份。
import '../engines/page_canvas.dart';
// 纸与墨的色值、以及深色化位图的那条矩阵，都在这里 —— PDF 与 EPUB 共用一份。
import '../engines/paper_tone.dart';
import 'reader_prefs.dart';

/// 缩放方式。
enum ReaderFit {
  /// 适应宽度：占满可用宽度，高度溢出就纵向滚动。
  width,

  /// 适应整页：整页都在视口里（两侧留白）。
  page,

  /// 用户自己捏的倍率。
  custom,
}

/// 页面排列方式。PDF 与 EPUB 共用同一套。
enum ReaderLayout {
  /// 单页：一次一页。
  single,

  /// 双页：左右并排，像摊开的书。
  spread,

  /// 连续滚动：所有页纵向连排。
  scroll,
}

/// 阅读器状态。
class ReaderController extends ChangeNotifier {
  ReaderController({
    required this.book,
    required NoteTokens tokens,
    required this.dark,
  })  : _tokens = tokens,
        _bodySize = _defaultBodySize(book),
        _lineHeight = 1.72 {
    _style = _styleFrom(tokens);
    _rebuildMetrics();
  }

  final BookSource book;
  NoteTokens _tokens;
  bool dark;

  /// 当前主题令牌。界面拿它和 `context.tok` 比对，决定要不要重排。
  NoteTokens get tokens => _tokens;

  /// 这本书能不能重排。能的话才显示字号控件 —— 见 [ReflowableBook] 的注释。
  bool get reflowable => book is ReflowableBook;

  // ── 排版规格 ────────────────────────────────────────────────────────

  late BookStyle _style;
  double _bodySize;
  final double _lineHeight;

  /// 当前排版与配色规格。传给 [BookSource.render] 与 [ReflowableBook.reflow]。
  BookStyle get style => _style;

  /// 正文字号（point）。EPUB 改它有意义，PDF 改了没用（版面是纸自带的）。
  double get bodySize => _bodySize;

  static double _defaultBodySize(BookSource b) {
    // 中文按 17.5pt 起步（比西文的 16 舒服），西文小一点。
    final lang = b.language?.toLowerCase() ?? '';
    return (lang.startsWith('zh') || lang.startsWith('ja') || lang.startsWith('ko')) ? 17.5 : 16.0;
  }

  BookStyle _styleFrom(NoteTokens t) {
    // 阅读页整屏都是纸。
    //
    // EPUB：纸色直接进排版，墨色烘进每一段 TextPainter，所以深色主题下用的是
    // 深色纸配浅色字，一步到位。
    //
    // PDF：墨是烘死在位图里的，把纸染深只会得到「深底黑字」，整页看不见。所以
    // 位图**永远按浅色纸渲**，深色主题在画布那一步套一条颜色矩阵把它映到深色纸
    // 上（见 paper_tone.dart 的 darkRasterMatrix）—— 位图缓存因此与主题无关，
    // 切深浅色一帧都不用重渲。显示出来的纸色由 ReaderController.paperColor 给。
    //
    // 关键：两边的纸与墨取自 paper_tone.dart 的同一对常量，逐位相同。这是
    // 「PDF 与 EPUB 的深色看起来完全一样」唯一站得住的做法 —— 靠两边各调一套
    // 色值去「对齐」，改一次就会漂一次。
    final darkPaper = dark && reflowable;
    final paper = darkPaper ? kReadingPaperDark : kReadingPaperLight;
    final ink = darkPaper ? kReadingInkDark : kReadingInkLight;
    return BookStyle(
      paper: PageSize.ebook,
      bodySize: _bodySize,
      lineHeight: _lineHeight,
      background: paper,
      text: ink,
      muted: darkPaper ? t.muted : t.paperMuted,
      link: darkPaper ? t.blueSoft : t.blue,
      codeBackground: darkPaper ? t.panel : t.paperPanel,
      rule: darkPaper ? t.line2 : t.paperLine,
      quoteBar: t.accent,
      // 排版层自建 TextPainter，拿不到主题的字体回落链。不显式带上应用自带的
      // CJK 字体族名，桌面 Web 上中文会整页排成豆腐块；不带上系统回落链，
      // 韩文 / 阿拉伯 / 泰文这些自带字体没有的字形同样是豆腐块。
      fontFamily: kReadingFontFamily,
      fontFamilyFallback: kFontFallback,
      honorPageBreak: honorPageBreak,
    );
  }

  /// 位图页在深色主题下要套的那层变换；其它情况为 null（不套）。
  ///
  /// 只有「PDF + 深色」会命中：位图恒在浅色纸上渲，这里把它映成同一张深色纸。
  /// 取 [kReadingPaperLight] 作源纸色而不是纯白 —— 光栅的底就是这块温白。
  List<double>? get rasterFilter => _rasterOnLightPaper
      ? darkRasterMatrix(sourcePaper: kReadingPaperLight, sourceInk: const ui.Color(0xFF000000))
      : null;

  /// 光栅页此刻仍躺在浅色纸上，显示时要靠滤镜翻过来。
  bool get _rasterOnLightPaper => dark && !reflowable;

  /// 当前纸张颜色。页面画布用它画纸的底色，必须和渲染出来的内容一致，
  /// 否则会出现「内容是一张深色纸、外框是浅色」的错位。
  ///
  /// 不能直接用 `_style.background`：PDF 的位图底色恒为浅色（那是渲染参数，
  /// 见 _styleFrom 的注释），深色主题下显示出来的纸色要跟 EPUB 一样深。
  ui.Color get paperColor => _rasterOnLightPaper ? kReadingPaperDark : _style.background;

  /// 纸张描边色。跟着纸的明暗走，不跟着主题走：夜里纸是深色的，再描一条浅色边
  /// 就成了一块发光的方框；而白天纸是温白的，就该用浅色的边。
  ///
  /// 判据用亮度而不是比较某一个具体色值 —— 纸色以后换了也不用回来改这里。
  ui.Color get paperBorderColor =>
      paperIsDark(paperColor) ? _tokens.line : _tokens.paperLine;

  /// 切换深浅色。EPUB 需要重排（颜色在排版时就烘进了 TextPainter），
  /// PDF 只需要重渲位图（底色是渲染参数）。
  Future<void> setDark(bool value, {void Function(int, int)? onProgress}) async {
    if (dark == value) return;
    dark = value;
    _style = _styleFrom(_tokens);
    await _applyStyle(onProgress: onProgress);
  }

  /// 换主题令牌（切到另一套 palette 时用）。
  Future<void> setTokens(NoteTokens tokens, {void Function(int, int)? onProgress}) async {
    _tokens = tokens;
    _style = _styleFrom(tokens);
    await _applyStyle(onProgress: onProgress);
  }

  /// 一次性换令牌 + 深浅色。
  ///
  /// 界面切主题时两个值总是同时变（浅色/深色是两套 palette），分两次调会
  /// **重排两遍** —— 一本大书就是白白多等几秒。所以提供一个合并入口。
  Future<void> setTheme(NoteTokens tokens, bool isDark, {void Function(int, int)? onProgress}) async {
    if (identical(tokens, _tokens) && isDark == dark) return;
    _tokens = tokens;
    dark = isDark;
    _style = _styleFrom(tokens);
    await _applyStyle(onProgress: onProgress);
  }

  /// 改字号。只有能重排的书才有实际效果。
  Future<void> setBodySize(double size, {void Function(int, int)? onProgress}) async {
    final clamped = size.clamp(11.0, 30.0);
    if ((clamped - _bodySize).abs() < 0.01) return;
    _bodySize = clamped;
    _style = _styleFrom(_tokens);
    await _applyStyle(onProgress: onProgress);
  }

  /// 书里写的分页符要不要生效（`break-before: always`）。
  ///
  /// 默认**要**：作者写它多半就是想让那一节另起一页，是排版意图。关掉之后那
  /// 些声明被当成没写过，正文顺着往下流 —— 好处是一章里的碎节不再各占半页纸。
  /// PDF 不上这个开关（页是固定的，没有「重排」这回事）。
  bool get honorPageBreak => _honorPageBreak;
  bool _honorPageBreak = ReaderPrefs.current.honorPageBreak;

  Future<void> setHonorPageBreak(bool value, {void Function(int, int)? onProgress}) async {
    if (_honorPageBreak == value) return;
    _honorPageBreak = value;
    // 偏好跟着人走，所以顺手记住 —— 下次开别的书还是这个选择。
    unawaited(ReaderPrefs.setHonorPageBreak(value));
    _style = _styleFrom(_tokens);
    await _applyStyle(onProgress: onProgress);
  }

  Future<void> _applyStyle({void Function(int, int)? onProgress}) async {
    // 先记住现在读到哪，重排之后要回到同一处。
    final anchor = _locatorOfCurrentPage();

    _renders.clear();
    // 注意：这里**必须**显式转换。`ReflowableBook` 不是 `BookSource` 的子类型，
    // 所以 `rb is ReflowableBook` 不会把 rb 提升成 ReflowableBook —— 直接
    // `rb.reflow()` 是编译不过的。用模式匹配把能力取出来再调。
    if (book case final ReflowableBook rb) {
      _busy = true;
      _progress = 0;
      notifyListeners();
      await rb.reflow(_style, onProgress: (done, total) {
        _progress = total == 0 ? 1 : done / total;
        onProgress?.call(done, total);
        notifyListeners();
      });
      _rebuildMetrics();
      _busy = false;
      _progress = 1;
    }

    // 回到原来那一处。页码会变，所以用 locator 而不是页码。
    // （`&&` 右侧的模式匹配要加括号，否则被解析成 bool 操作数。）
    if (anchor != null && (book is LocatableBook)) {
      final p = await (book as LocatableBook).pageOf(anchor);
      _page = p.clamp(0, math.max(0, book.pageCount - 1)).toInt();
    } else {
      _page = _page.clamp(0, math.max(0, book.pageCount - 1)).toInt();
    }
    notifyListeners();
  }

  // ── 页面尺寸表 ──────────────────────────────────────────────────────

  /// 每页的逻辑尺寸。全部同步拿 —— 滚动定位要立刻算总高度，
  /// 不能等 IO（这就是 [PageMetrics] 存在的理由）。
  late List<PageSize> _sizes;

  /// 累计高度（含页间距），用于滚动模式的定位与进度换算。
  late List<double> _offsets;

  PageSize sizeOf(int page) {
    if (page < 0 || page >= _sizes.length) return PageSize.a4;
    return _sizes[page];
  }

  void _rebuildMetrics() {
    final n = book.pageCount;
    _sizes = List<PageSize>.generate(n, book.pageSizeAt, growable: false);
    _offsets = List<double>.filled(n, 0, growable: false);
    var acc = 0.0;
    for (var i = 0; i < n; i++) {
      _offsets[i] = acc;
      acc += _sizes[i].height * zoom + kScrollGap;
    }
    _totalExtent = acc;
  }

  double _totalExtent = 0;
  double get totalExtent => _totalExtent;

  /// 连续滚动模式下，第 [page] 页顶部距内容原点的距离。
  double offsetOf(int page) =>
      (page >= 0 && page < _offsets.length) ? _offsets[page] : 0;

  /// 内容原点距 [y] 处，落在第几页。
  int pageAtExtent(double y) {
    if (_offsets.isEmpty) return 0;
    // 二分：页数可能上千，线性扫会在每帧滚动里拖慢。
    var lo = 0, hi = _offsets.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_offsets[mid] <= y) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  // ── 缩放与布局 ──────────────────────────────────────────────────────

  ReaderFit _fit = ReaderFit.page;
  ReaderLayout _layout = ReaderLayout.single;
  double _customZoom = 1.0;

  /// 视口可用尺寸，由正文区每帧汇报。zoom 是它的函数，所以必须有它。
  Size _viewport = const Size(800, 600);

  /// 正文区当前可用尺寸。界面拿它比对，决定要不要回报新尺寸。
  Size get viewport => _viewport;

  ReaderFit get fit => _fit;
  ReaderLayout get layout => _layout;

  /// 当前倍率。1.0 = 每 point 一个逻辑像素。
  double get zoom {
    final base = _sizes.isEmpty ? 1.0 : _fitZoom();
    return _fit == ReaderFit.custom ? _customZoom : base;
  }

  double _fitZoom() {
    const double pad = kReaderPad * 2;
    final perPage = _layout == ReaderLayout.spread ? 2 : 1;
    final availW = (_viewport.width - pad - kPageGutter * (perPage - 1)) / perPage;
    final availH = _viewport.height - pad;

    // 三种版面共用同一套倍率 —— 连续滚动**不再**强行按宽度适应。
    //
    // 曾经这里对 scroll 单独走 widthFit，理由是「每页独占一行，按宽适应才
    // 不会被横向裁掉」。后果是缩放控件说了不算：在 1400 宽的窗口里一本
    // EPUB（纸宽 420pt）会被算成 323%，顶栏却还显示着用户选的「适应整页」；
    // PDF 同样会到 228%。同一个控件在不同版面下给出完全不同的结果，正是
    // 「两种格式体验要一致」最容易被破坏的地方。
    //
    // 现在的语义：滚动只是把页纵向摞起来，倍率仍由缩放控件决定。
    // 默认的「适应整页」在滚动下意味着「一屏一页」，滚动过去看下一页。
    switch (_fit) {
      case ReaderFit.width:
        return ViewFit.widthFit(availWidth: availW, page: sizeOf(_page));
      case ReaderFit.page:
        return ViewFit.pageFit(
            availWidth: availW,
            availHeight: availH,
            page: sizeOf(_page),
          );
      case ReaderFit.custom:
        return _customZoom;
    }
  }

  void setViewport(Size size) {
    if ((size.width - _viewport.width).abs() < 0.5 && (size.height - _viewport.height).abs() < 0.5) {
      return;
    }
    _viewport = size;
    _rebuildMetrics();
    notifyListeners();
  }

  void setFit(ReaderFit f) {
    if (_fit == f) return;
    // 从「适应」切到「自己捏」时，起点是当前实际倍率，否则会突然跳一下。
    if (f == ReaderFit.custom) _customZoom = zoom;
    _fit = f;
    notifyListeners();
  }

  void setLayout(ReaderLayout m) {
    if (_layout == m) return;
    _layout = m;
    notifyListeners();
  }

  void zoomBy(double factor) {
    _customZoom = (zoom * factor).clamp(0.15, 8.0);
    _fit = ReaderFit.custom;
    notifyListeners();
  }

  /// 缩放到「适应宽度」。双击、快捷键、捏合结束都走这里。
  void fitWidth() => setFit(ReaderFit.width);

  // ── 页码与渲染 ──────────────────────────────────────────────────────

  int _page = 0;
  int get page => _page;
  int get pageCount => book.pageCount;

  /// 进度 0–1。底栏进度条与「已读百分比」都用它。
  double get progress => pageCount <= 1 ? 0 : _page / (pageCount - 1);

  void goTo(int page) {
    final p = page.clamp(0, math.max(0, pageCount - 1)).toInt();
    if (p == _page) return;
    _page = p;
    _syncTocActive();
    notifyListeners();
  }

  void next() => goTo(_page + (_layout == ReaderLayout.spread ? 2 : 1));
  void prev() => goTo(_page - (_layout == ReaderLayout.spread ? 2 : 1));

  BookLocator? _locatorOfCurrentPage() {
    if (book case final LocatableBook lb) return lb.locatorAtPage(_page);
    return null;
  }

  /// 渲染结果缓存。
  ///
  /// 键里带上缩放与底色：改了字号或主题之后，同一页的位图/排版是另一份。
  /// 用 Future 而不是结果做 value，是为了让「同一页被并发请求两次」只渲一次
  /// —— 滚动时非常容易发生。
  final Map<String, Future<PageContent>> _renders = {};

  Future<PageContent> renderPage(int page, double scale) {
    final key = '$page@${scale.toStringAsFixed(3)}@${_style.background.toARGB32()}';
    final hit = _renders[key];
    if (hit != null) return hit;

    final f = book.render(RenderRequest(
      page: page,
      scale: scale,
      style: PageStyle(background: _style.background),
    ));
    _renders[key] = f;
    // 简单上限：超过 64 条就把最早的一半丢掉。这里不做精确 LRU ——
    // 真正的重活在 BookSource 里（PDF 侧有 8 页的位图 LRU）。
    if (_renders.length > 64) {
      final keys = _renders.keys.take(_renders.length ~/ 2).toList(growable: false);
      for (final k in keys) {
        _renders.remove(k);
      }
    }
    return f;
  }

  // ── 目录 ────────────────────────────────────────────────────────────

  List<TocEntry> _toc = const [];
  bool _tocLoaded = false;

  /// 目录默认常驻。它是这本书唯一的导航面，藏起来等于让读者每次都要多点一下；
  /// 侧栏宽度有上限（300），正文按剩余宽度重新适应，不会真的被挤没。
  /// 窄屏由 `ReaderPage` 在首帧之后收起（见那里的 `layout.isCompact`）。
  bool _showToc = true;
  int? _tocActive;

  List<TocEntry> get toc => _toc;
  bool get tocLoaded => _tocLoaded;
  bool get showToc => _showToc;

  /// 目录里当前高亮的是**第几条**，而不是「哪几条落在这一页」。
  ///
  /// 同一页上挂好几个书签是常态（一个章标题和它下面的小节经常同页，PDF 尤其多），
  /// 按页判定会让它们一起亮起来 —— 点了谁都看不出点了哪个。所以只认一项：
  /// 刚被点过的那条优先，翻页离开那一页之后再按页重算成「不晚于当前页的最后一条」。
  int? get tocActive => _tocActive;

  void _syncTocActive() {
    if (!_tocLoaded || _toc.isEmpty) {
      _tocActive = null;
      return;
    }
    final cur = _tocActive;
    if (cur != null && cur < _toc.length && _toc[cur].page == _page) return;
    int? found;
    for (var i = 0; i < _toc.length; i++) {
      if (_toc[i].page > _page) break;
      found = i;
    }
    _tocActive = found;
  }

  /// 点目录里的第 [index] 条。
  void pickToc(int index) {
    if (index < 0 || index >= _toc.length) return;
    goTo(_toc[index].page);
    // goTo 在「已经在这一页」时会直接返回，所以这里明确认下这一条。
    _tocActive = index;
    notifyListeners();
  }

  Future<void> loadToc() async {
    if (_tocLoaded) return;
    _toc = await book.outline();
    _tocLoaded = true;
    _syncTocActive();
    notifyListeners();
  }

  void toggleToc() {
    _showToc = !_showToc;
    if (_showToc) unawaited(loadToc());
    notifyListeners();
  }

  /// 展开目录栏，并把目录读出来（已经读过就只展开）。
  ///
  /// 默认常驻之后必须有这么一条路：以前唯一会调 [loadToc] 的地方是
  /// [toggleToc]，而默认展开的目录栏从来没人去点，就会一直停在
  /// 「正在读取目录…」—— 侧栏摆在那儿，里面却永远是空的。
  void openToc() {
    if (!_showToc) {
      _showToc = true;
      notifyListeners();
    }
    unawaited(loadToc());
  }

  void hideToc() {
    if (!_showToc) return;
    _showToc = false;
    notifyListeners();
  }

  // ── 重排进度 ────────────────────────────────────────────────────────

  bool _busy = false;
  double _progress = 1;

  /// 正在重排 / 载入。界面据此盖一层进度，而不是假装卡死。
  bool get busy => _busy;
  double get busyProgress => _progress;

  void setBusy(bool value, {double progress = 0}) {
    _busy = value;
    _progress = progress;
    notifyListeners();
  }

  /// 当前页的纯文本。状态栏与调试用，之后做检索与摘录也靠它。
  Future<String> textOfCurrentPage() => book.textAt(_page);

  @override
  void dispose() {
    _renders.clear();
    book.dispose();
    super.dispose();
  }
}

/// 阅读区四周的留白。
const double kReaderPad = 22;

/// 连续滚动时页与页之间的间距。
const double kScrollGap = 14;
