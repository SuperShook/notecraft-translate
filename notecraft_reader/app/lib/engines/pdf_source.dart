// Notecraft · PDF 侧的 [BookSource] 实现：把 pdfrx 包成阅读器认的那一套
//
// PDF 的**书页控件**现在是 pdfrx 官方的 PdfViewer（见 hybrid_main.dart 的
// _pdfSlot）：滚动、文字选中、Ctrl+滚轮缩放、按倍率出高清光栅，这些自己写
// 永远调不到和官方一样的手感，索性交给它。
//
// 这个文件仍然有用，而且职责没变：它把 PdfDocument 包成 [BookSource]，提供
// 页数、页面尺寸、大纲、以及「按指定倍率渲一页」的引擎能力 —— 阅读器不认识
// pdfrx 的类型，只认识 BookSource。把引擎和控件分开，换控件时这一层不用动。

import 'dart:async';

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:pdfrx/pdfrx.dart';

import 'book_model.dart';

/// PDF 渲染的默认上限。
///
/// 为什么要设上限：一页 A4 按 4 倍缩放渲染就是 2381×3367 ≈ 3200 万像素，
/// 一张图 128MB。开几个这样的页面就会直接 OOM 崩掉进程。
/// 1600 万像素（约 4000×4000）已经远超任何屏幕的实际需要。
const int kMaxRasterPixels = 16 * 1024 * 1024;

// ── （已删除）PDF 文本几何层 ───────────────────────────────────────────────
//
// 这里原先有一整套「把 pdfrx 的 PdfPageText 转成我们自己的行/字 hit-box」的
// 代码：PdfPageGeometry / PdfTextLine / PdfGeometryCache / pdfGeometryFrom /
// pdfCharAt / pdfRectsForRange / pdfTextForRange。
//
// 全部删掉的原因：判定已经交还 pdfrx（用户明确要求，而且我那一版「整页取最近
// 一行」把空白判定做没了 —— 整张纸没有一处是空白）。既然不用自己的命中，
// 这套几何就没有调用方。
//
// 顺带的好处：不再依赖 `PdfTextFormatter`（它在 pdfrx_engine 0.7.4 里已经
// 不导出，升到 pdfrx 2.9.0 后这行编译不过）。
//
/// 把 pdfrx 的 [PdfDocument] 包成 [BookSource]。
class PdfBookSource implements BookSource {
  PdfBookSource._(this._doc, this._title, this._author, this._language);

  final PdfDocument _doc;

  /// 底层 pdfrx 文档。给「页几何缓存」用（它要 PdfTextFormatter 读文字）。
  PdfDocument get document => _doc;
  final String _title;
  final String _author;
  final String? _language;

  /// 位图 LRU。value 是已经解码好的 [ui.Image]。
  ///
  /// 用 LRU 而不是无限 Map：翻一本 500 页的 PDF 如果不淘汰，
  /// 正在渲染的页。避免同一页被并发渲染两次（滚动时很容易发生）。
  final Map<int, Future<_SharpRaster?>> _inflight =
      <int, Future<_SharpRaster?>>{};

  bool _disposed = false;

  /// 原位换页时临时打开的页源文档：被替换页的 PdfPage 仍指向它们，必须和
  /// 本书源同寿命（见 lib/engines/pdf_native_pages.dart）。
  final List<PdfDocument> _retainedDocs = <PdfDocument>[];

  void retainDocuments(Iterable<PdfDocument> docs) {
    _retainedDocs.addAll(docs);
  }

  /// 打开一个 PDF 文件（本地路径）。
  static Future<PdfBookSource> openFile(
    String path, {
    String? titleHint,
  }) async {
    final doc = await PdfDocument.openFile(path);
    return PdfBookSource._(
      doc,
      titleHint ?? _fileName(path),
      _docAuthor(doc),
      _docLanguage(doc),
    );
  }

  /// 从内存字节打开。用于「拖进来一个文件」或测试。
  ///
  /// [sourceName] 必须唯一 —— pdfrx 用它做缓存键，重名会导致取到别的文档。
  static Future<PdfBookSource> openData(
    Uint8List data, {
    required String sourceName,
    String? titleHint,
  }) async {
    final doc = await PdfDocument.openData(data, sourceName: sourceName);
    return PdfBookSource._(
      doc,
      titleHint ?? _fileName(sourceName),
      _docAuthor(doc),
      _docLanguage(doc),
    );
  }

  @override
  String get title => _title;

  @override
  String get author => _author;

  @override
  String? get language => _language;

  @override
  int get pageCount => _doc.pages.length;

  @override
  PageSize pageSizeAt(int page) {
    if (page < 0 || page >= _doc.pages.length) return PageSize.a4;
    final p = _doc.pages[page];
    // pdfrx 的 width/height 已经是「应用旋转之后」的显示尺寸，正是我们要的。
    // 但页面还没真正加载时这两个值是猜的，所以要 ensureLoaded 之后再读一次。
    return PageSize(p.width, p.height);
  }

  @override
  bool isReady(int page) => true;

  /// PDF 没有「解析不干净」这回事：页面是一整张位图，画不出来就是打不开，
  /// 那种情况在 [openData] 那一层就抛了。所以这里恒为空。
  @override
  List<String> get warnings => const [];

  @override
  Future<List<TocEntry>> outline() async {
    final nodes = await _doc.loadOutline();
    final out = <TocEntry>[];
    void walk(List<PdfOutlineNode> list, int level) {
      for (final n in list) {
        // dest 可能为 null（纯分组的标题）。也放进目录，页码指向下一项，
        // 这样点它不会跳到第 1 页去。
        final pageNo = n.dest?.pageNumber;
        out.add(
          TocEntry(
            title: n.title.trim().isEmpty ? '未命名章节' : n.title.trim(),
            page: pageNo == null
                ? (out.isEmpty ? 0 : out.last.page)
                : (pageNo - 1).clamp(0, pageCount - 1),
            level: level,
          ),
        );
        if (n.children.isNotEmpty) walk(n.children, level + 1);
      }
    }

    walk(nodes, 0);
    return out;
  }

  @override
  Future<String> textAt(int page) async {
    if (page < 0 || page >= _doc.pages.length) return '';
    final raw = await _doc.pages[page].loadText();
    return raw?.fullText ?? '';
  }

  @override
  Future<PageContent> render(RenderRequest request) async {
    if (_disposed) throw StateError('PdfBookSource 已释放');
    final size = pageSizeAt(request.page);

    // [lab 2026-11-01] 本类自己的 8 页位图 LRU 已删除：hybrid 演示链路里
    // PDF 显示全部归 pdfrx（它有自己的整页位图缓存），这份从不被填充，
    // 属于「睡着的第二套」。旧 reader_page 入口若重新启用，由 pdfrx 出图，
    // 不该有两套缓存各渲一份。
    final pending = _inflight[request.page];
    if (pending != null) {
      final r = await pending;
      if (r != null) return r.toPage(size);
    }

    final future = _renderPage(request.page, size, request);
    _inflight[request.page] = future;
    try {
      final r = await future;
      if (r == null) {
        // 渲染失败（损坏的页、内存不足）。给一张空白页，让阅读器继续能用，
        // 而不是整个界面崩掉。
        return RasterPage(size: size, image: _blankImage, pixelRatio: 1);
      }
      return r.toPage(size);
    } finally {
      unawaited(_inflight.remove(request.page));
    }
  }

  /// 渲一页成位图（无缓存：调用方自己管存亡）。
  Future<_SharpRaster?> _renderPage(
    int page,
    PageSize size,
    RenderRequest request,
  ) async {
    if (page < 0 || page >= _doc.pages.length) return null;

    // 目标像素尺寸，按上限收敛。
    var scale = request.scale;
    final rawPixels = size.width * scale * size.height * scale;
    if (rawPixels > kMaxRasterPixels) {
      scale = scale * (kMaxRasterPixels / rawPixels) * 0.999;
    }
    final w = (size.width * scale).round().clamp(1, 16384);
    final h = (size.height * scale).round().clamp(1, 16384);

    final pdfPage = _doc.pages[page];
    PdfImage? pdfImage;
    try {
      pdfImage = await pdfPage.render(
        fullWidth: w.toDouble(),
        fullHeight: h.toDouble(),
        backgroundColor: request.style.background.toARGB32(),
      );
      if (pdfImage == null) return null;
      // createImage 内部走 ImageDescriptor.raw(BGRA)，比 decodeImageFromPixels
      // 可靠：后者只有成功回调，解码失败时会永远挂着不返回。这里用它，
      // 失败会抛异常，我们能兜住。
      final image = await pdfImage.createImage();
      return _SharpRaster(image: image, pixelRatio: w / size.width);
    } catch (_) {
      return null;
    } finally {
      // PdfImage 是原始像素缓冲，解码完必须立刻释放，否则同一份页面数据
      // 同时以「像素缓冲」和「GPU 纹理」两种形式存在，内存翻倍。
      pdfImage?.dispose();
    }
  }

  /// 空白页，用于渲染失败时兜底。全局共享一张，不用反复创建。
  static final ui.Image _blankImage = _makeBlankImage();

  static ui.Image _makeBlankImage() {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 4, 4),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
    return recorder.endRecording().toImageSync(4, 4);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _inflight.clear();
    for (final PdfDocument d in _retainedDocs) {
      try {
        d.dispose();
      } catch (_) {}
    }
    _retainedDocs.clear();
    _doc.dispose();
  }

  // ── 元数据小工具 ────────────────────────────────────────────────────

  static String _fileName(String path) {
    final normalized = path.replaceAll('\\', '/');
    final name = normalized.split('/').last;
    return name.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');
  }

  /// PDF 的文档信息里通常没有作者，取不到就空串。
  static String _docAuthor(PdfDocument doc) {
    // pdfrx 没有暴露 /Info 字典的直接读取接口，先返回空串。
    // 之后要显示作者的话，可以用 doc.loadOutline 之外的方式补 —— 但不要在这里
    // 去解析原始字节，那是另一件事，不该混进引擎适配层。
    return '';
  }

  static String? _docLanguage(PdfDocument doc) {
    // 同上。PDF 的语言标记要靠 /Lang 或内容分析，不是必需的。
    return null;
  }
}

/// 一页的位图缓存项。
/// 一次渲染的位图结果（无缓存语义：谁拿到谁负责 dispose）。
class _SharpRaster {
  _SharpRaster({required this.image, required this.pixelRatio});

  final ui.Image image;
  final double pixelRatio;

  RasterPage toPage(PageSize size) =>
      RasterPage(size: size, image: image, pixelRatio: pixelRatio);
}
