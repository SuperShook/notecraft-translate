// 译文预览（翻译页完成后用）：原文 / 译文 / 对照 三模式 + 翻页 + 缩放。
//
// 数据由 loadTranslatePreview 准备：pdfium 渲原页位图 + 采样块颜色 + 组
// PageRenderPlan；译文模式用 TranslatedPageView（与阅读视图同一个画笔）。
// 翻页：页面按需加载并缓存（初始页由调用方传进来）；缩放：InteractiveViewer。
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_ocr/ocr/rgb_image.dart';
import 'package:flutter_ocr/ocr/translate/page_render_plan.dart';
import 'package:flutter_ocr/ocr/translate/translate_queue.dart';
import 'package:flutter_ocr/ocr/translate/translated_layout.dart'
    show TextWidthMeasurer;
import 'package:flutter_ocr/ocr/translate/translated_page_view.dart';
import 'package:flutter_ocr/ocr/translate/visual_profile.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/pdf/render.dart';

/// 预览要画的一页。
class TranslatePreviewData {
  const TranslatePreviewData({
    required this.baseImage,
    required this.plan,
    required this.pageSize,
    required this.pageIndex,
  });

  final ui.Image baseImage;
  final PageRenderPlan plan;

  /// 页面逻辑尺寸（pt）。
  final Size pageSize;
  final int pageIndex;
}

/// 预览加载器（测试可注入）。
typedef TranslatePreviewLoader =
    Future<TranslatePreviewData> Function(
      String pdfPath,
      int pageIndex,
      List<TranslateBlock> blocks,
      double dpi,
    );

Future<ui.Image> _rgbToImage(PdfRenderResult r) {
  final n = r.width * r.height;
  final rgba = Uint8List(n * 4);
  for (var i = 0; i < n; i++) {
    final s = i * 3;
    final d = i * 4;
    rgba[d] = r.rgb[s];
    rgba[d + 1] = r.rgb[s + 1];
    rgba[d + 2] = r.rgb[s + 2];
    rgba[d + 3] = 255;
  }
  final c = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    rgba,
    r.width,
    r.height,
    ui.PixelFormat.rgba8888,
    c.complete,
  );
  return c.future;
}

/// 预览页底图的默认渲染 dpi。
const double kTranslatePreviewDpi = 120.0;

/// 一页的底图 + 采样色（一次算好；渲染计划随译文更新反复重算）。
class TranslatePageBase {
  const TranslatePageBase({
    required this.baseImage,
    required this.colors,
    required this.pageSize,
    required this.pageIndex,
  });

  final ui.Image baseImage;
  final Map<String, BlockColors> colors;
  final Size pageSize;
  final int pageIndex;
}

/// 实时预览的页底图加载器（测试可注入）。
typedef TranslatePageBaseLoader =
    Future<TranslatePageBase> Function(int pageIndex);

/// 渲染一页底图并采样该页所有可译块的颜色（包括尚未译出的块，
/// 这样译文一到达就能按原底色画，不用等下一次加载）。
Future<TranslatePageBase> loadTranslatePageBase(
  String pdfPath,
  int pageIndex,
  List<TranslateBlock> blocks,
  double dpi, {
  double previewDpi = kTranslatePreviewDpi,
}) async {
  final render = renderPdfPageToRgb(
    pdfPath: pdfPath,
    pageIndex: pageIndex,
    dpi: previewDpi,
  );
  final baseImage = await _rgbToImage(render);
  final rgbImg = RgbImage(render.width, render.height, render.rgb);
  final k = dpi > 0 ? previewDpi / dpi : 1.0;
  final colors = <String, BlockColors>{};
  for (final b in blocks) {
    if (b.page != pageIndex) continue;
    if (!b.kind.translatable) continue;
    final bx = b.bboxPx;
    if (bx.length != 4) continue;
    colors[b.id] = sampleBlockColors(rgbImg, <double>[
      bx[0] * k,
      bx[1] * k,
      bx[2] * k,
      bx[3] * k,
    ]);
  }
  final pageSize = Size(
    render.width * 72.0 / previewDpi,
    render.height * 72.0 / previewDpi,
  );
  return TranslatePageBase(
    baseImage: baseImage,
    colors: colors,
    pageSize: pageSize,
    pageIndex: pageIndex,
  );
}

/// 准备一页预览：渲染原页 + 采样颜色 + 组渲染计划（完成后一次性预览用）。
Future<TranslatePreviewData> loadTranslatePreview(
  String pdfPath,
  int pageIndex,
  List<TranslateBlock> blocks,
  double dpi,
) async {
  final base = await loadTranslatePageBase(pdfPath, pageIndex, blocks, dpi);
  final plan = buildRenderPlan(
    page: pageIndex,
    blocks: blocks,
    colors: base.colors,
    pageWidth: base.pageSize.width,
    pageHeight: base.pageSize.height,
  );
  return TranslatePreviewData(
    baseImage: base.baseImage,
    plan: plan,
    pageSize: base.pageSize,
    pageIndex: pageIndex,
  );
}

enum TranslatePreviewMode { original, translated, compare }

/// 译文预览：原文 / 译文 / 对照；翻页（按需加载 + 缓存）；InteractiveViewer 缩放。
class TranslatePreview extends StatefulWidget {
  const TranslatePreview({
    super.key,
    required this.initialData,
    required this.loadPage,
    this.pageCount = 1,
    this.initialMode = TranslatePreviewMode.compare,
  });

  /// 初始显示的那一页。
  final TranslatePreviewData initialData;

  /// 其他页的加载函数。
  final Future<TranslatePreviewData> Function(int pageIndex) loadPage;

  /// 总页数（翻页上限）。
  final int pageCount;
  final TranslatePreviewMode initialMode;

  @override
  State<TranslatePreview> createState() => _TranslatePreviewState();
}

class _TranslatePreviewState extends State<TranslatePreview> {
  late TranslatePreviewMode _mode = widget.initialMode;
  late int _page = widget.initialData.pageIndex;
  late TranslatePreviewData _data = widget.initialData;
  final Map<int, TranslatePreviewData> _cache = <int, TranslatePreviewData>{};
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cache[_page] = widget.initialData;
  }

  @override
  void dispose() {
    for (final d in _cache.values) {
      d.baseImage.dispose();
    }
    _cache.clear();
    super.dispose();
  }

  Future<void> _goTo(int page) async {
    if (page < 0 || page >= widget.pageCount || page == _page || _loading) {
      return;
    }
    final cached = _cache[page];
    if (cached != null) {
      setState(() {
        _page = page;
        _data = cached;
        _error = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await widget.loadPage(page);
      if (!mounted) {
        d.baseImage.dispose();
        return;
      }
      _cache[page] = d;
      setState(() {
        _page = page;
        _data = d;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '加载第 ' + (page + 1).toString() + ' 页失败：' + e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final total = widget.pageCount <= 0 ? 1 : widget.pageCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            IconButton(
              key: const Key('preview_prev'),
              tooltip: '上一页',
              icon: const Icon(Icons.chevron_left),
              onPressed: _page > 0 && !_loading ? () => _goTo(_page - 1) : null,
            ),
            Text(
              '第 ' + (_page + 1).toString() + ' / ' + total.toString() + ' 页',
            ),
            IconButton(
              key: const Key('preview_next'),
              tooltip: '下一页',
              icon: const Icon(Icons.chevron_right),
              onPressed: _page < total - 1 && !_loading
                  ? () => _goTo(_page + 1)
                  : null,
            ),
            const Spacer(),
            if (_loading)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        const SizedBox(height: 4),
        SegmentedButton<TranslatePreviewMode>(
          segments: const <ButtonSegment<TranslatePreviewMode>>[
            ButtonSegment<TranslatePreviewMode>(
              value: TranslatePreviewMode.original,
              label: Text('原文'),
            ),
            ButtonSegment<TranslatePreviewMode>(
              value: TranslatePreviewMode.translated,
              label: Text('译文'),
            ),
            ButtonSegment<TranslatePreviewMode>(
              value: TranslatePreviewMode.compare,
              label: Text('对照'),
            ),
          ],
          selected: <TranslatePreviewMode>{_mode},
          onSelectionChanged: (Set<TranslatePreviewMode> s) {
            if (s.isNotEmpty) setState(() => _mode = s.first);
          },
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 360,
          child: _error != null
              ? Center(child: Text(_error!))
              : ClipRect(
                  child: InteractiveViewer(
                    // 换页时重置缩放/平移
                    key: ValueKey<int>(_page),
                    minScale: 1.0,
                    maxScale: 4.0,
                    child: _body(d),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _body(TranslatePreviewData d) {
    Widget original() => RawImage(image: d.baseImage, fit: BoxFit.contain);
    Widget translated() => Center(
      child: AspectRatio(
        aspectRatio: d.pageSize.width / d.pageSize.height,
        child: TranslatedPageView(
          pageSize: d.pageSize,
          plan: d.plan,
          baseImage: d.baseImage,
        ),
      ),
    );
    switch (_mode) {
      case TranslatePreviewMode.original:
        return original();
      case TranslatePreviewMode.translated:
        return translated();
      case TranslatePreviewMode.compare:
        return Row(
          children: <Widget>[
            Expanded(child: original()),
            const SizedBox(width: 8),
            Expanded(child: translated()),
          ],
        );
    }
  }
}

// ===========================================================================
// 实时译文预览（逐块刷新）
// ===========================================================================

/// 实时译文源：持有与翻译层同一批 [TranslateBlock] 引用（translatedText 原地更新）。
/// * 底图 + 采样色按页只加载一次（[ensureBase]）；
/// * 每完成一块调 [onItem]：只让该页的 plan 失效并通知，不重渲 pdfium；
/// * [planOf] 现算并缓存，直到该页下一块完成。
class TranslateLiveSource extends ChangeNotifier {
  TranslateLiveSource({
    required this.blocks,
    required this.loadBase,
    this.pageCount = 1,
    this.measureWidth,
    this.fontFamily,
    this.fontFamilyFallback,
    this.fontWeight = FontWeight.w400,
  });

  final List<TranslateBlock> blocks;
  final TranslatePageBaseLoader loadBase;
  final int pageCount;

  /// 与 painter 同一 TextStyle 的测量；null = 静态字宽表（仅当两边字体一致时使用）。
  final TextWidthMeasurer? measureWidth;
  final String? fontFamily;
  final List<String>? fontFamilyFallback;
  final FontWeight fontWeight;

  final Map<int, TranslatePageBase> _bases = <int, TranslatePageBase>{};
  final Map<int, PageRenderPlan> _plans = <int, PageRenderPlan>{};
  final Map<int, Future<void>> _loading = <int, Future<void>>{};
  bool _disposed = false;
  int _revision = 0;

  int get revision => _revision;

  TranslatePageBase? baseOf(int page) => _bases[page];

  PageRenderPlan? planOf(int page) {
    final base = _bases[page];
    if (base == null) return null;
    final cached = _plans[page];
    if (cached != null) return cached;
    final plan = buildRenderPlan(
      page: page,
      blocks: blocks,
      colors: base.colors,
      measureWidth: measureWidth,
    );
    _plans[page] = plan;
    return plan;
  }

  /// 首次进入某页时加载底图 + 颜色；并发调用合并。
  Future<void> ensureBase(int page) {
    if (_bases.containsKey(page)) return Future<void>.value();
    final pending = _loading[page];
    if (pending != null) return pending;
    final fut = () async {
      try {
        final base = await loadBase(page);
        if (_disposed) {
          base.baseImage.dispose();
          return;
        }
        _bases[page] = base;
        _plans.remove(page);
        notifyListeners();
      } finally {
        _loading.remove(page);
      }
    }();
    _loading[page] = fut;
    return fut;
  }

  /// 翻译层每完成一块调用一次（成功或失败都可以）：只让该页的 plan 失效并通知。
  void onItem(QueueItem item, [int? done, int? total]) {
    if (_disposed) return;
    _plans.remove(item.block.page);
    _revision += 1;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final b in _bases.values) {
      b.baseImage.dispose();
    }
    _bases.clear();
    _plans.clear();
    _loading.clear();
    super.dispose();
  }
}

/// 实时译文预览：边翻边画（原文 / 译文 / 对照 + 翻页 + 缩放 + 悬停高亮块框）。
///
/// 用法：translatePdf 的 onCollected 里拿 blocks 建 [TranslateLiveSource]，
/// onProgress(item, …) 调 source.onItem(item)，把 source 交给本控件。
class TranslateLivePreview extends StatefulWidget {
  const TranslateLivePreview({
    super.key,
    required this.source,
    this.initialPage,
    this.initialMode = TranslatePreviewMode.compare,
    this.height = 360,
  });

  final TranslateLiveSource source;
  final int? initialPage;
  final TranslatePreviewMode initialMode;
  final double height;

  @override
  State<TranslateLivePreview> createState() => _TranslateLivePreviewState();
}

class _TranslateLivePreviewState extends State<TranslateLivePreview> {
  late TranslatePreviewMode _mode = widget.initialMode;
  late int _page;
  bool _loading = false;
  String? _error;
  String? _hoverId;

  int get _maxPage =>
      widget.source.pageCount <= 0 ? 0 : widget.source.pageCount - 1;

  @override
  void initState() {
    super.initState();
    _page = _initialPage();
    widget.source.addListener(_onSource);
    _loading = widget.source.baseOf(_page) == null;
    _ensurePage();
  }

  @override
  void didUpdateWidget(covariant TranslateLivePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      oldWidget.source.removeListener(_onSource);
      widget.source.addListener(_onSource);
      _hoverId = null;
      _error = null;
      final int p = _page < 0 ? 0 : (_page > _maxPage ? _maxPage : _page);
      _page = p;
      _loading = widget.source.baseOf(_page) == null;
      _ensurePage();
    }
  }

  @override
  void dispose() {
    widget.source.removeListener(_onSource);
    super.dispose();
  }

  int _initialPage() {
    final p =
        widget.initialPage ??
        (widget.source.blocks.isEmpty ? 0 : widget.source.blocks.first.page);
    if (p < 0) return 0;
    return p > _maxPage ? _maxPage : p;
  }

  void _onSource() {
    if (!mounted) return;
    // 直接 setState：同一帧内多次通知由 Flutter 自动合并成一次 build。
    // （不要只挂 addPostFrameCallback —— 没有已排程帧时它不会触发。）
    setState(() {
      if (_hoverId != null && !_hasBlockOnPage(_hoverId!, _page)) {
        _hoverId = null;
      }
    });
  }

  bool _hasBlockOnPage(String id, int page) =>
      widget.source.blocks.any((b) => b.id == id && b.page == page);

  Future<void> _ensurePage() async {
    final page = _page;
    if (widget.source.baseOf(page) != null) return;
    try {
      await widget.source.ensureBase(page);
    } catch (e) {
      if (mounted && _page == page) {
        setState(() {
          _loading = false;
          _error = '加载第 ' + (page + 1).toString() + ' 页失败：' + e.toString();
        });
      }
      return;
    }
    if (!mounted || _page != page) return;
    setState(() {
      _loading = false;
      _error = null;
    });
  }

  void _goTo(int page) {
    if (page < 0 || page > _maxPage || page == _page) return;
    setState(() {
      _page = page;
      _hoverId = null;
      _error = null;
      _loading = widget.source.baseOf(page) == null;
    });
    _ensurePage();
  }

  Rect? _rectOf(String id) {
    for (final b in widget.source.blocks) {
      if (b.id != id || b.page != _page) continue;
      final r = b.bboxPt;
      if (r == null || r.length != 4) return null;
      return Rect.fromLTRB(r[0], r[1], r[2], r[3]);
    }
    return null;
  }

  void _hoverAt(Offset local, Size box, Size pageSize) {
    if (box.width <= 0 || box.height <= 0) return;
    final x = local.dx / box.width * pageSize.width;
    final y = local.dy / box.height * pageSize.height;
    String? hit;
    for (final b in widget.source.blocks) {
      if (b.page != _page) continue;
      final r = b.bboxPt;
      if (r == null || r.length != 4) continue;
      if (x >= r[0] - 2 && x <= r[2] + 2 && y >= r[1] - 2 && y <= r[3] + 2) {
        hit = b.id;
        break;
      }
    }
    if (hit != _hoverId) setState(() => _hoverId = hit);
  }

  void _clearHover() {
    if (_hoverId != null) setState(() => _hoverId = null);
  }

  @override
  Widget build(BuildContext context) {
    final total = _maxPage + 1;
    final base = widget.source.baseOf(_page);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            IconButton(
              key: const Key('live_prev'),
              tooltip: '上一页',
              icon: const Icon(Icons.chevron_left),
              onPressed: _page > 0 ? () => _goTo(_page - 1) : null,
            ),
            Text(
              '第 ' + (_page + 1).toString() + ' / ' + total.toString() + ' 页',
            ),
            IconButton(
              key: const Key('live_next'),
              tooltip: '下一页',
              icon: const Icon(Icons.chevron_right),
              onPressed: _page < _maxPage ? () => _goTo(_page + 1) : null,
            ),
            const Spacer(),
            if (_loading)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        const SizedBox(height: 4),
        SegmentedButton<TranslatePreviewMode>(
          segments: const <ButtonSegment<TranslatePreviewMode>>[
            ButtonSegment<TranslatePreviewMode>(
              value: TranslatePreviewMode.original,
              label: Text('原文'),
            ),
            ButtonSegment<TranslatePreviewMode>(
              value: TranslatePreviewMode.translated,
              label: Text('译文'),
            ),
            ButtonSegment<TranslatePreviewMode>(
              value: TranslatePreviewMode.compare,
              label: Text('对照'),
            ),
          ],
          selected: <TranslatePreviewMode>{_mode},
          onSelectionChanged: (Set<TranslatePreviewMode> s) {
            if (s.isNotEmpty && s.first != _mode) {
              setState(() => _mode = s.first);
            }
          },
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: widget.height,
          child: _error != null
              ? Center(child: Text(_error!))
              : base == null
              ? const Center(child: CircularProgressIndicator())
              : ClipRect(
                  child: InteractiveViewer(
                    key: ValueKey<int>(_page),
                    minScale: 1.0,
                    maxScale: 4.0,
                    child: _body(base),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _body(TranslatePageBase base) {
    final plan = widget.source.planOf(_page);
    Widget original() => RawImage(image: base.baseImage, fit: BoxFit.contain);
    Widget translated() {
      if (plan == null) return const SizedBox.shrink();
      return LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final pw = base.pageSize.width;
          final ph = base.pageSize.height;
          if (pw <= 0 || ph <= 0) return const SizedBox.shrink();
          var w = constraints.maxWidth.isFinite ? constraints.maxWidth : pw;
          var h = w * ph / pw;
          if (constraints.maxHeight.isFinite && h > constraints.maxHeight) {
            h = constraints.maxHeight;
            w = h * pw / ph;
          }
          final box = Size(w, h);
          return Center(
            child: SizedBox(
              width: w,
              height: h,
              child: MouseRegion(
                onHover: (e) => _hoverAt(e.localPosition, box, base.pageSize),
                onExit: (_) => _clearHover(),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) =>
                      _hoverAt(d.localPosition, box, base.pageSize),
                  child: TranslatedPageView(
                    pageSize: base.pageSize,
                    plan: plan,
                    baseImage: base.baseImage,
                    fontFamily: widget.source.fontFamily,
                    fontFamilyFallback: widget.source.fontFamilyFallback,
                    fontWeight: widget.source.fontWeight,
                    highlightRect: _hoverId == null ? null : _rectOf(_hoverId!),
                  ),
                ),
              ),
            ),
          );
        },
      );
    }

    switch (_mode) {
      case TranslatePreviewMode.original:
        return original();
      case TranslatePreviewMode.translated:
        return translated();
      case TranslatePreviewMode.compare:
        return Row(
          children: <Widget>[
            Expanded(child: original()),
            const SizedBox(width: 8),
            Expanded(child: translated()),
          ],
        );
    }
  }
}
