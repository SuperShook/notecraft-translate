// TRANSVIEW: 「对照 / 译文」右栏 —— 译文页列表（PaperDuet 式「同页版面」）。
//
// 每页 = 原页底图（pdfrx 渲染，缓存） + 已译块「采样底色涂白 + 原位译文」
//      + 未译可译块的灰色占位条（不露未译原文）。
// 左栏（原文）永远是阅读器自己的 pdfrx 页，本控件不碰它；不写 PDF。
// 数据来自 TranslationStore（blocks 是那批已译块）。
import 'dart:async';
import 'dart:collection';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_ocr/ocr/rgb_image.dart';
import 'package:flutter_ocr/ocr/translate/page_render_plan.dart';
import 'package:flutter_ocr/ocr/translate/pdf_export.dart'
    show renderTranslatedPagePdf;
import 'package:flutter_ocr/pdf/pdfium_ffi.dart' show PdfiumFfi;
import 'package:flutter_ocr/ocr/translate/translated_page_view.dart';
import 'package:flutter_ocr/ocr/translate/visual_profile.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:pdfrx/pdfrx.dart';

import '../app/log.dart';
import '../reader/shell/shell_chrome.dart' show ReaderPalette;
import 'live_translate.dart' show loadChineseFont;

/// 一页的译文画布：底图 + 已译块（涂白+译文）+ 未译块灰占位。
class TranslatedDocColumn extends StatefulWidget {
  const TranslatedDocColumn({
    super.key,
    required this.document,
    required this.blocks,
    required this.pageCount,
    required this.currentPage,
    required this.palette,
    required this.fontFamily,
    required this.fontFallback,
    required this.rev,
    this.onPageChanged,
    this.sourcePathProvider,
    this.originalController,
    this.syncScrollDefault = true,
    this.pageBytes = const <int, Uint8List>{},
    this.pageStatus = const <int, String>{},
    this.pageEpoch = 0,
  });

  /// pdfrx 文档（阅读器给的那份）。
  final PdfDocument document;

  /// 已译块（translatedText 有值的 + 其它块也在这份里）。
  final List<TranslateBlock> blocks;
  final int pageCount;

  /// 当前页（0 基）：左栏翻到哪页，右栏跟到哪页。
  final int currentPage;
  final ReaderPalette palette;
  final String fontFamily;
  final List<String> fontFallback;

  /// blocks / 字体变了 → rev 变；清缓存重算。
  final int rev;

  /// 右栏自己翻到另一页时回调（宿主据此让左栏跟过去）。
  final ValueChanged<int>? onPageChanged;

  /// 源 PDF 文件路径提供者。非空 → 译文页生成**真 PDF 字节**（真实文字对象、嵌入
  /// 中文字体）用 pdfrx 显示：原生拖选/复制、缩放平移和原版 PDF 一样；null → 退回
  /// 旧的自绘画布路径（测试/无 pdfium 环境）。
  final Future<String?> Function()? sourcePathProvider;

  /// 原页（左栏）的 pdfrx 控制器：「锁定同步滚动」时把它的可见区/缩放镜像到译文页。
  final PdfViewerController? originalController;

  /// 译文页与原文页的同步滚动默认是否锁定（可在栏内按钮切换）。
  final bool syncScrollDefault;

  /// P0-c 页级门槛：页级 runner 产出的单页译文 PDF 字节（PageState.done.bytes）。
  /// 提供后直接显示这些字节，不再走旧路径自行 renderTranslatedPagePdf（避免双重排版）。
  final Map<int, Uint8List> pageBytes;

  /// P0-c 页级门槛：每页状态条文案（'' = 已 done 有 bytes；非空 = 排队中/翻译中 · d/t 段/已暂停/保留原文/失败）。
  /// 该 map 非空即进入「页级门槛模式」：未 done 的页只显示状态条，不显示旧画布/旧缓存译文。
  final Map<int, String> pageStatus;

  /// P0-c：任务/书切换代号。变化时清空内部 _pdfBytes/_pdfVer 缓存（新任务/新书不残留旧 bytes）。
  final int pageEpoch;

  @override
  State<TranslatedDocColumn> createState() => _TranslatedDocColumnState();
}

class _TranslatedDocColumnState extends State<TranslatedDocColumn> {
  // P0-c S1：连续滚动（照 PaperBridge PdfView：单一滚动容器里的逐页列，不再一页一屏 PageView）
  final ScrollController _scroll = ScrollController();
  int _lastReportedPage = -1;
  double _maxWidth = 0;

  /// 底图（LRU）。
  final LinkedHashMap<int, ui.Image> _images = LinkedHashMap<int, ui.Image>();
  final Set<int> _loading = <int>{};
  final Map<int, _PageArt> _art = <int, _PageArt>{};

  static const int _kMaxImages = 8;
  static const double _kRenderScale = 1.6; // 页 pt → 渲染像素（≈115 dpi）

  // ── 真 PDF 译文页（pdfrx 显示；原生文字选中/复制/缩放）──────────────────
  final Map<int, Uint8List> _pdfBytes = <int, Uint8List>{};
  final Map<int, int> _pdfVer = <int, int>{};
  final Set<int> _pdfBuilding = <int>{};
  final Map<int, PdfViewerController> _pdfCtrls = <int, PdfViewerController>{};
  final Set<PdfViewerController> _hookedTrans = <PdfViewerController>{};
  PdfViewerController? _hookedOrig;
  Timer? _pdfDebounce;
  String? _srcPath;
  bool _srcPathTried = false;
  bool _syncLock = true;
  bool _mirroring = false;

  void _syncProvidedBytes() {
    // 门槛模式下内部缓存以宿主 pageBytes 为准：宿主不再提供的页（queued/running/skipped/error）删除旧缓存。
    if (widget.pageStatus.isNotEmpty || widget.pageBytes.isNotEmpty) {
      final List<int> stale = <int>[
        for (final int k in _pdfBytes.keys)
          if (!widget.pageBytes.containsKey(k)) k,
      ];
      for (final int k in stale) {
        _pdfBytes.remove(k);
        _pdfVer.remove(k);
      }
    }
    for (final MapEntry<int, Uint8List> e in widget.pageBytes.entries) {
      final Uint8List v = e.value;
      if (v.isEmpty) continue;
      if (_pdfBytes[e.key] != v) {
        _pdfBytes[e.key] = v;
        _pdfVer[e.key] = (_pdfVer[e.key] ?? 0) + 1;
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _syncLock = widget.syncScrollDefault;
    _syncProvidedBytes();
    _scroll.addListener(_onScrollChanged);
    _hookOriginal();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scrollToPage(_clampPage(widget.currentPage));
    });
    Log.instance.info(
      'transview',
      'COL init srcProv=' + (widget.sourcePathProvider != null).toString(),
    );
    if (widget.sourcePathProvider != null) _ensurePdfInputs();
  }

  @override
  void dispose() {
    _pdfDebounce?.cancel();
    _unhookOriginal();
    for (final PdfViewerController c in _hookedTrans) {
      c.removeListener(_onTransChanged);
    }
    _hookedTrans.clear();
    _scroll.removeListener(_onScrollChanged);
    _scroll.dispose();
    for (final ui.Image img in _images.values) {
      img.dispose();
    }
    _images.clear();
    super.dispose();
  }

  int _clampPage(int p) =>
      p.clamp(0, widget.pageCount <= 0 ? 0 : widget.pageCount - 1);

  @override
  void didUpdateWidget(covariant TranslatedDocColumn old) {
    super.didUpdateWidget(old);
    if (old.pageEpoch != widget.pageEpoch) {
      // 新任务/新书：清空内部译文页字节缓存，避免旧任务 bytes 残留。
      _pdfBytes.clear();
      _pdfVer.clear();
      _pdfBuilding.clear();
    }
    _syncProvidedBytes();
    if (old.rev != widget.rev ||
        old.fontFamily != widget.fontFamily ||
        old.fontFallback.length != widget.fontFallback.length) {
      // 译文 / 字体变了：只作废旧画布计划（plan）重算；底图与采样像素缓存保留不动
      // —— 流式翻译时每完成一块都会 rev++，重渲底图会把界面卡死。
      _art.clear();
      // 真 PDF 译文页：防抖后重生成当前页（每块回来都会更新页面）。
      _schedulePdfRebuild();
    }
    if (old.originalController != widget.originalController) {
      _unhookOriginal();
      _hookOriginal();
      _mirrorFromOriginal();
    }
    if (old.currentPage != widget.currentPage) {
      final int p = _clampPage(widget.currentPage);
      // 自己滚动上报的 currentPage 不再重复跳转（避免抖动）
      if (p != _lastReportedPage) _scrollToPage(p);
      _ensurePdfFor(p);
    }
  }

  // ── 真 PDF 译文页：生成 / 缓存 / 同步 ────────────────────────────────

  void _ensurePdfInputs() {
    if (widget.sourcePathProvider == null) return;
    if (!_srcPathTried) {
      Log.instance.info('transview', 'PDF-ENSURE start');
      _srcPathTried = true;
      final Future<String?> Function()? prov = widget.sourcePathProvider;
      if (prov != null) {
        unawaited(
          prov()
              .then((String? p) {
                if (!mounted) return;
                _srcPath = p;
                _ensurePdfFor(_clampPage(widget.currentPage));
                for (final int i in List<int>.of(_art.keys)) {
                  _ensurePdfFor(i);
                }
              })
              .catchError((Object _) {}),
        );
      }
    }
  }

  void _schedulePdfRebuild() {
    if (widget.sourcePathProvider == null) return;
    _pdfDebounce?.cancel();
    _pdfDebounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      final int cur = _clampPage(widget.currentPage);
      for (final int i in <int>{cur, ..._pdfBytes.keys}) {
        if ((i - cur).abs() <= 1) _ensurePdfFor(i, force: true);
      }
    });
  }

  void _ensurePdfFor(int idx, {bool force = false}) {
    // P0-c：优先消费页级 runner 产出的单页字节；页级门槛模式下不再走旧路径自行排版。
    final Uint8List? provided = widget.pageBytes[idx];
    if (provided != null && provided.isNotEmpty) {
      if (_pdfBytes[idx] != provided) {
        _pdfBytes[idx] = provided;
        _pdfVer[idx] = (_pdfVer[idx] ?? 0) + 1;
      }
      return;
    }
    if (widget.pageStatus.isNotEmpty) return;
    if (widget.sourcePathProvider == null) return;
    if (_srcPath == null || !_srcPathTried) return;
    if (!force && (_pdfBytes.containsKey(idx) || _pdfBuilding.contains(idx))) {
      return;
    }
    if (_pdfBuilding.contains(idx)) return;
    final List<TranslateBlock> all = widget.blocks;
    final bool anyTranslated = all.any(
      (TranslateBlock b) =>
          b.page == idx &&
          b.kind.translatable &&
          (b.translatedText?.trim().isNotEmpty ?? false),
    );
    if (!anyTranslated) return;
    final String src = _srcPath!;
    _pdfBuilding.add(idx);
    unawaited(
      Isolate.run<Uint8List?>(() {
            try {
              final Uint8List? font = loadChineseFont();
              if (font == null) return null;
              return renderTranslatedPagePdf(
                engine: PdfiumFfi.instance,
                srcPath: src,
                pageIndex: idx,
                blocks: all,
                fontBytes: font,
              );
            } catch (_) {
              return null;
            }
          })
          .then((Uint8List? bytes) {
            _pdfBuilding.remove(idx);
            if (!mounted || bytes == null || bytes.isEmpty) return;
            setState(() {
              _pdfBytes[idx] = bytes;
              _pdfVer[idx] = (_pdfVer[idx] ?? 0) + 1;
            });
          })
          .catchError((Object _) {
            _pdfBuilding.remove(idx);
          }),
    );
  }

  PdfViewerController _pdfCtrlFor(int idx) =>
      _pdfCtrls.putIfAbsent(idx, () => PdfViewerController());

  void _hookTrans(PdfViewerController c) {
    if (_hookedTrans.add(c)) c.addListener(_onTransChanged);
  }

  void _hookOriginal() {
    final PdfViewerController? c = widget.originalController;
    if (c == null) return;
    _hookedOrig = c;
    c.addListener(_onOriginalChanged);
  }

  void _unhookOriginal() {
    _hookedOrig?.removeListener(_onOriginalChanged);
    _hookedOrig = null;
  }

  bool _matrixClose(Matrix4 a, Matrix4 b) {
    for (var i = 0; i < 16; i++) {
      if ((a.storage[i] - b.storage[i]).abs() > 0.01) return false;
    }
    return true;
  }

  /// 把 [from] 的可见区按「页内归一化中心 + 页内可见比例」镜像到 [to]（to 是单页文档）。
  void _mirror(
    PdfViewerController from,
    PdfViewerController to,
    int fromPage1,
  ) {
    if (!from.isReady || !to.isReady) return;
    final List<Rect> srcLayouts = from.layout.pageLayouts;
    if (fromPage1 < 1 || fromPage1 > srcLayouts.length) return;
    final Rect pr = srcLayouts[fromPage1 - 1];
    if (pr.width <= 0 || pr.height <= 0) return;
    final Rect v = from.visibleRect;
    if (v.width <= 0 || v.height <= 0) return;
    final List<Rect> dstLayouts = to.layout.pageLayouts;
    if (dstLayouts.isEmpty) return;
    final Rect pr0 = dstLayouts.first;
    final double fx = (v.center.dx - pr.left) / pr.width;
    final double fy = (v.center.dy - pr.top) / pr.height;
    final double fw = v.width / pr.width;
    final double fh = v.height / pr.height;
    final Rect target = Rect.fromCenter(
      center: Offset(pr0.left + fx * pr0.width, pr0.top + fy * pr0.height),
      width: fw * pr0.width,
      height: fh * pr0.height,
    );
    final Matrix4 m = to.calcMatrixForRect(target);
    if (_matrixClose(to.value, m)) return;
    _mirroring = true;
    try {
      to.value = m;
    } finally {
      _mirroring = false;
    }
  }

  /// 左栏（原文）可见区变了 → 连续滚动到对应页 + 页内比例（同步锁定）。
  void _onOriginalChanged() {
    if (_mirroring || !_syncLock || !_scroll.hasClients) return;
    final PdfViewerController? orig = widget.originalController;
    if (orig == null || !orig.isReady) return;
    final int p1 = _page1At(orig);
    final List<Rect> ls = orig.layout.pageLayouts;
    double frac = 0.5;
    if (p1 >= 1 && p1 <= ls.length) {
      final Rect pr = ls[p1 - 1];
      if (pr.height > 0) {
        final Rect v = orig.visibleRect;
        if (v.width > 0 && v.height > 0) {
          frac = ((v.center.dy - pr.top) / pr.height)
              .clamp(0.02, 0.98)
              .toDouble();
        }
      }
    }
    final int p = (p1 - 1).clamp(0, widget.pageCount - 1);
    double off = 0;
    for (var i = 0; i < p; i++) {
      off += _pageSlotHeight(i);
    }
    off += _pageSlotHeight(p) * frac - _scroll.position.viewportDimension / 2;
    off = off.clamp(0.0, _scroll.position.maxScrollExtent);
    _mirroring = true;
    try {
      _scroll.jumpTo(off);
    } finally {
      _mirroring = false;
    }
  }

  /// 当前可见页（1 基）：可见区中心所在页；不在任何页内则取中心最近的页。
  int _page1At(PdfViewerController c) {
    final List<Rect> ls = c.layout.pageLayouts;
    if (ls.isEmpty) return 1;
    final Offset center = c.visibleRect.center;
    for (var i = 0; i < ls.length; i++) {
      if (ls[i].contains(center)) return i + 1;
    }
    var best = 1;
    var bestD = double.infinity;
    for (var i = 0; i < ls.length; i++) {
      final double d = (ls[i].center.dy - center.dy).abs();
      if (d < bestD) {
        bestD = d;
        best = i + 1;
      }
    }
    return best;
  }

  /// 译文页（连续滚动）→ 镜像回左栏原文：按当前可见页 + 滚动比例定位原页。
  void _onTransChanged() {
    // 连续滚动模式下由 _onScrollChanged/_scrollToPage 驱动，页面内小 viewer 不反向驱动原栏。
  }

  void _mirrorFromOriginal() {
    _onOriginalChanged();
  }

  // ── 每页产物：pageSize + plan + 占位块 ──────────────────────────────────

  _PageArt? _artFor(int idx) {
    _PageArt? a = _art[idx];
    if (a != null) return a;
    final ui.Image? img = _images[idx];
    if (img == null) return null;
    a = _computeArt(idx, img);
    _art[idx] = a;
    return a;
  }

  _PageArt _computeArt(int idx, ui.Image img) {
    final List<TranslateBlock> pageBlocks = <TranslateBlock>[
      for (final TranslateBlock b in widget.blocks)
        if (b.page == idx) b,
    ];
    final double wPt = img.width / _kRenderScale;
    final double hPt = img.height / _kRenderScale;
    // 颜色采样（每块 bg/text 色）——采样图是它自己的像素。
    final RgbImage? sample = _rgbOf(img);
    final Map<String, BlockColors> colors = <String, BlockColors>{};
    if (sample != null) {
      final double pxPerPt = img.width / wPt;
      for (final TranslateBlock b in pageBlocks) {
        final List<double>? box = b.bboxPt;
        if (box == null || box.length != 4) continue;
        final bool translated =
            b.kind.translatable &&
            (b.translatedText?.trim().isNotEmpty ?? false);
        if (translated) {
          colors[b.id] = sampleBlockColors(sample, <double>[
            box[0] * pxPerPt,
            box[1] * pxPerPt,
            box[2] * pxPerPt,
            box[3] * pxPerPt,
          ]);
        }
      }
    }
    // 流式占位：可译但还没拿到译文的块 → **逐行**灰条（按原行盒，保留原版式行形状）；
    // 没有行盒的旧数据才退回整块框。译完该块即被涂白+译文顶掉。
    final List<List<double>> placeholders = <List<double>>[];
    for (final TranslateBlock b in pageBlocks) {
      if (!b.kind.translatable) continue;
      if (b.translatedText?.trim().isNotEmpty ?? false) continue;
      final List<List<double>>? lines = b.linesPt;
      if (lines != null && lines.isNotEmpty) {
        for (final List<double> l in lines) {
          if (l.length != 4) continue;
          placeholders.add(<double>[l[0], l[1], l[2], l[3]]);
        }
        continue;
      }
      final List<double>? box = b.bboxPt;
      if (box == null || box.length != 4) continue;
      placeholders.add(<double>[box[0], box[1], box[2], box[3]]);
    }
    final PageRenderPlan plan = buildRenderPlan(
      page: idx,
      blocks: pageBlocks,
      colors: colors.isEmpty ? null : colors,
      pageWidth: wPt,
      pageHeight: hPt,
      measureWidth: textPainterMeasurer(
        fontFamily: widget.fontFamily,
        fontFamilyFallback: widget.fontFallback,
      ),
    );
    // 每行译文预计算：用与 painter 相同的 TextStyle/TextPainter 求基线偏移，
    // 下面用可选中的 Text 控件按同一基线摆放（覆盖层，支持拖选/复制）。
    final List<_DrawLine> drawLines = <_DrawLine>[];
    for (final TextPlacement t in plan.texts) {
      final Color col = Color(0xFF000000 | (t.textRgb ?? 0x000000));
      final TextStyle st = translatedTextStyle(
        fontSize: t.fontSize,
        color: col,
        fontFamily: widget.fontFamily,
        fontFamilyFallback: widget.fontFallback,
      );
      final TextPainter tp = TextPainter(
        text: TextSpan(text: t.text, style: st),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        textScaler: TextScaler.noScaling,
      )..layout();
      final double base = tp.computeDistanceToActualBaseline(
        TextBaseline.alphabetic,
      );
      tp.dispose();
      drawLines.add(
        _DrawLine(
          text: t.text,
          x: t.x,
          top: t.baselineY - base,
          fontSize: t.fontSize,
          color: col,
        ),
      );
    }
    return _PageArt(
      plan: plan,
      placeholders: placeholders,
      lines: drawLines,
      wPt: wPt,
      hPt: hPt,
    );
  }

  RgbImage? _rgbOf(ui.Image img) {
    // 同步拿不到像素：用无 async 的路径不现实 → 这里只做一次（缓存里）。
    // 见 [_ensureLoaded] 在加载时顺手算好 RgbImage，放 _rgbMap。
    return _rgbCache[img];
  }

  final Map<ui.Image, RgbImage> _rgbCache = <ui.Image, RgbImage>{};

  // ── 加载 ─────────────────────────────────────────────────────────────────

  void _ensureLoaded(int idx) {
    if (idx < 0 || idx >= widget.pageCount) return;
    if (_art.containsKey(idx) || _loading.contains(idx)) return;
    _loading.add(idx);
    unawaited(_loadPage(idx));
  }

  Future<void> _loadPage(int idx) async {
    try {
      if (idx >= widget.document.pages.length) return;
      final PdfPage pg = widget.document.pages[idx];
      final double wPt = pg.width;
      final double hPt = pg.height;
      if (wPt <= 0 || hPt <= 0) return;
      final int pxW = (wPt * _kRenderScale).round();
      final int pxH = (hPt * _kRenderScale).round();
      final PdfImage? img = await pg.render(
        width: pxW,
        height: pxH,
        fullWidth: pxW.toDouble(),
        fullHeight: pxH.toDouble(),
        backgroundColor: 0xFFFFFFFF,
      );
      if (img == null) return;
      ui.Image? raster;
      try {
        raster = await img.createImage(
          protectRects: <Rect>[
            Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
          ],
        );
      } finally {
        img.dispose();
      }
      if (!mounted) {
        raster?.dispose();
        return;
      }
      // 采样用的 RGB 图（一次算好）。
      final ByteData? bd = await raster!.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (bd != null) {
        final Uint8List rgba = bd.buffer.asUint8List();
        final int n = raster.width * raster.height;
        final Uint8List rgb = Uint8List(n * 3);
        for (int i = 0, j = 0; i < n; i++, j += 4) {
          rgb[i * 3] = rgba[j];
          rgb[i * 3 + 1] = rgba[j + 1];
          rgb[i * 3 + 2] = rgba[j + 2];
        }
        _rgbCache[raster] = RgbImage(raster.width, raster.height, rgb);
      }
      if (!mounted) {
        raster.dispose();
        return;
      }
      setState(() {
        _images[idx] = raster!;
        _evict();
        _loading.remove(idx);
      });
    } catch (_) {
      _loading.remove(idx);
    }
  }

  void _evict() {
    while (_images.length > _kMaxImages) {
      final int oldest = _images.keys.first;
      final ui.Image? img = _images.remove(oldest);
      if (img != null) {
        _rgbCache.remove(img);
        img.dispose();
      }
      _art.remove(oldest);
    }
  }

  // ── 连续滚动（S1）：页面槽高/定位/当前页上报 ────────────────────────────

  double _pageAspect(int idx) {
    final _PageArt? art = _art[idx];
    if (art != null && art.wPt > 0 && art.hPt > 0) return art.wPt / art.hPt;
    return 612.0 / 792.0;
  }

  double _pageSlotHeight(int idx) {
    final double w = _maxWidth > 0 ? _maxWidth : 600;
    return w / _pageAspect(idx) + 12;
  }

  void _scrollToPage(int idx, {bool notify = false}) {
    if (!_scroll.hasClients) return;
    double off = 0;
    for (var i = 0; i < idx; i++) {
      off += _pageSlotHeight(i);
    }
    final double max = _scroll.position.maxScrollExtent;
    off = off.clamp(0.0, max);
    _lastReportedPage = idx;
    _mirroring = true;
    try {
      _scroll.jumpTo(off);
    } finally {
      _mirroring = false;
    }
  }

  int _pageAtOffset(double offset) {
    double acc = 0;
    final int n = widget.pageCount;
    for (var i = 0; i < n; i++) {
      final double h = _pageSlotHeight(i);
      if (offset < acc + h || i == n - 1) return i;
      acc += h;
    }
    return 0;
  }

  void _onScrollChanged() {
    if (!_scroll.hasClients || _mirroring) return;
    final int page = _pageAtOffset(_scroll.offset);
    if (page != _lastReportedPage) {
      _lastReportedPage = page;
      if (page != widget.currentPage) widget.onPageChanged?.call(page);
    }
  }

  // ── 画 ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final ReaderPalette p = widget.palette;
    if (widget.pageCount <= 0) return const SizedBox.shrink();
    return ColoredBox(
      color: p.canvas,
      child: Stack(
        children: <Widget>[
          LayoutBuilder(
            builder: (BuildContext _, BoxConstraints box) {
              _maxWidth = box.maxWidth;
              return ListView.builder(
                controller: _scroll,
                itemCount: widget.pageCount,
                itemBuilder: (BuildContext _, int i) => _buildPage(i),
              );
            },
          ),
          if (widget.sourcePathProvider != null)
            Positioned(
              right: 10,
              top: 10,
              child: Material(
                color: p.dark
                    ? const Color(0xCC2A2622)
                    : const Color(0xCCFFFFFF),
                borderRadius: BorderRadius.circular(16),
                elevation: 1,
                child: Tooltip(
                  message: _syncLock ? '同步滚动：已锁定（点此解锁）' : '同步滚动：未锁定（点此锁定）',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => setState(() => _syncLock = !_syncLock),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            _syncLock ? Icons.link : Icons.link_off,
                            size: 16,
                            color: _syncLock ? p.accent : p.muted,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '同步滚动',
                            style: TextStyle(
                              fontSize: 12,
                              color: _syncLock ? p.accent : p.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildStatusBar(int idx, String text) {
    final ReaderPalette p = widget.palette;
    return SizedBox(
      height: (_pageSlotHeight(idx) - 12).clamp(80.0, 2000.0),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: p.dark ? const Color(0xCC2A2622) : const Color(0xCCFFFFFF),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(text, style: TextStyle(fontSize: 13, color: p.muted)),
        ),
      ),
    );
  }

  Widget _buildPage(int idx) {
    // 页级门槛模式：只有 done（状态条为空）且宿主提供了 bytes 才显示 PDF；
    // 非空状态条优先于任何旧 bytes（旧 _pdfBytes 残留不得盖住 skipped/error/已暂停状态）。
    if (widget.pageStatus.isNotEmpty) {
      final String st = widget.pageStatus[idx] ?? '';
      final Uint8List? provided = widget.pageBytes[idx];
      final bool hasBytes = provided != null && provided.isNotEmpty;
      if (!hasBytes || st.isNotEmpty) {
        // 非 done 页：默认显示「挖空页」——原页底图 + 文字区逐行灰条挖空（照旧占位画布），
        // 不显示「排队中」浮标；只有失败/已暂停/保留原文这类需要提示的状态才叠加小状态条。
        final bool notice =
            st.contains('失败') || st.contains('暂停') || st.contains('保留原文');
        if (!notice) {
          // 落到下面的旧画布占位路径（不触发旧 PDF render；_ensurePdfFor 在门槛模式已 early-return）。
        } else {
          return _buildStatusBar(idx, st);
        }
      }
    }
    // 真 PDF 译文页：生成好就用 pdfrx 显示（文字可选/可复制、缩放平移原生）。
    final Uint8List? pdfBytes = _pdfBytes[idx];
    if (pdfBytes != null) {
      final PdfViewerController ctrl = _pdfCtrlFor(idx);
      _hookTrans(ctrl);
      final String srcName =
          'nc_trans_' +
          idx.toString() +
          '_' +
          (_pdfVer[idx] ?? 0).toString() +
          '_' +
          pdfBytes.length.toString();
      // 连续滚动里每页是一个「页面槽」：按该页宽高比定高，png/pdf 内容铺满槽。
      // PdfViewer 禁用内部 pan/zoom（panEnabled/scaleEnabled=false）→ 滚轮交给外层 ListView，
      // 整本像真 PDF 一样连续滚动；单页仍可选中文字。
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Center(
          child: AspectRatio(
            aspectRatio: _pageAspect(idx),
            child: ClipRect(
              child: PdfViewer.data(
                pdfBytes,
                sourceName: srcName,
                key: ValueKey<String>('nc_trans_' + idx.toString()),
                controller: ctrl,
                params: PdfViewerParams(
                  backgroundColor: widget.palette.canvas,
                  panEnabled: false,
                  scaleEnabled: false,
                  textSelectionParams: const PdfTextSelectionParams(
                    enabled: true,
                  ),
                  onViewerReady: (PdfDocument doc, PdfViewerController c) {
                    _pdfCtrls[idx] = c;
                    _hookTrans(c);
                  },
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (widget.sourcePathProvider != null) {
      _ensurePdfInputs();
      _ensurePdfFor(idx);
    }
    _ensureLoaded(idx);
    final _PageArt? art = _artFor(idx);
    final ui.Image? img = _images[idx];
    final ReaderPalette p = widget.palette;
    if (art == null || img == null) {
      return SizedBox(
        height: (_pageSlotHeight(idx) - 12).clamp(80.0, 2000.0),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2, color: p.muted),
          ),
        ),
      );
    }
    final Size pageSize = Size(art.wPt, art.hPt);
    return Padding(
      padding: const EdgeInsets.all(10),
      child: LayoutBuilder(
        builder: (BuildContext _, BoxConstraints c) {
          final double k = math.min(
            c.maxWidth / pageSize.width,
            c.maxHeight / pageSize.height,
          );
          final Size display = Size(pageSize.width * k, pageSize.height * k);
          return Center(
            child: SizedBox(
              width: display.width,
              height: display.height,
              child: SelectionArea(
                child: Stack(
                  fit: StackFit.expand,
                  // 行尾悬挂标点（≤0.5em）不能贴页边被裁。
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    CustomPaint(
                      painter: TranslatedPagePainter(
                        pageSize: pageSize,
                        plan: art.plan,
                        baseImage: img,
                        background: const Color(0xFFFFFFFF),
                        fontFamily: widget.fontFamily,
                        fontFamilyFallback: widget.fontFallback,
                        ink: null,
                        // 文字改用可选中的 Text 控件覆盖层画。
                        paintText: false,
                      ),
                    ),
                    if (art.placeholders.isNotEmpty)
                      CustomPaint(
                        painter: _PlaceholderPainter(
                          rects: art.placeholders,
                          pageSize: pageSize,
                          color: widget.palette.dark
                              ? const Color(0xFF3A342E)
                              : const Color(0xFFE6E2D9),
                        ),
                      ),
                    for (final _DrawLine l in art.lines)
                      Positioned(
                        left: l.x * k,
                        top: l.top * k,
                        child: Text(
                          l.text,
                          maxLines: 1,
                          softWrap: false,
                          textScaler: TextScaler.noScaling,
                          style: translatedTextStyle(
                            fontSize: l.fontSize * k,
                            color: l.color,
                            fontFamily: widget.fontFamily,
                            fontFamilyFallback: widget.fontFallback,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PageArt {
  _PageArt({
    required this.plan,
    required this.placeholders,
    required this.lines,
    required this.wPt,
    required this.hPt,
  });
  final PageRenderPlan plan;
  final List<List<double>> placeholders;
  final List<_DrawLine> lines;
  final double wPt;
  final double hPt;
}

/// 一行要画的译文（页面坐标 pt；top 为该行文字框顶）。
class _DrawLine {
  const _DrawLine({
    required this.text,
    required this.x,
    required this.top,
    required this.fontSize,
    required this.color,
  });
  final String text;
  final double x;
  final double top;
  final double fontSize;
  final Color color;
}

/// 流式占位：未译/正在译的可译块 → 浅灰框（译完被译文顶掉）。
class _PlaceholderPainter extends CustomPainter {
  _PlaceholderPainter({
    required this.rects,
    required this.pageSize,
    required this.color,
  });

  final List<List<double>> rects;
  final Size pageSize;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (pageSize.width <= 0 || pageSize.height <= 0) return;
    canvas.save();
    canvas.scale(size.width / pageSize.width, size.height / pageSize.height);
    final Paint paint = Paint()..color = color;
    for (final List<double> r in rects) {
      if (r.length != 4) continue;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(r[0], r[1], r[2], r[3]),
          const Radius.circular(2),
        ),
        paint,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _PlaceholderPainter old) =>
      old.rects != rects || old.pageSize != pageSize || old.color != color;
}
