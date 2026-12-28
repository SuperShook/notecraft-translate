import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium;

import '../../pdf/pdfium_ffi.dart';
import '../../pdf/pdfium_gate.dart';

/// PDF facade（译文虚拟书）——方案 docs/transview-view-plan.md §0：
/// 把逐页产出的单页译文 PDF（PageState.done.bytes）装配成**一份真的多页译文 PDF**，
/// 交给 pdfrx/阅读器现有 PDF 书视图当普通 PDF 渲染（滚动条/缩放/选中浮窗/笔记摘录全是现成）。
///
/// 装配（pdfium）：FPDF_CreateNewDocument → 逐页：
///  - done 页：FPDF_LoadMemDocument64(单页译文 PDF) + FPDF_ImportPagesByIndex 导入第 0 页到目标第 i 页；
///  - skipped 页：从原 PDF 导入原页（保留原文）；
///  - 其余页：FPDFPage_New(原页宽高) 空白占位页；
/// 最后 FPDF_SaveAsCopy 导出整本字节。
///
/// 线程安全：所有 FPDF_* 调用包在 withPdfiumGate（与 pdfrx/flutter_ocr 其它导出同一把进程级门）。
/// 注意：FPDF_LoadMemDocument64 的内存缓冲在文档关闭前必须保持有效 → 本函数里先留着，最后统一释放。
/// 在后台 isolate 里读原 PDF 每页尺寸（pt）：540 页约 500ms，不能在 UI 线程做。
Future<List<List<double>>> pageSizesOfPdfIsolated(String path) {
  return Isolate.run<List<List<double>>>(() {
    PdfiumFfi.instance.initLibrary();
    return TranslatedBook.pageSizesOfPdf(path);
  });
}

/// 在后台 isolate 里装配整本译文 PDF（只发送纯数据，不捕获 State/Timer）。
/// UI 线程不卡：540 页占位 ~3ms，200 页 done ~440ms，交给后台。
Future<Uint8List> buildTranslatedBookPdfIsolated({
  required int pageCount,
  required List<List<double>> pageSizesPt,
  required Map<int, Uint8List> pageBytes,
  required Set<int> skipped,
  String? originalPath,
}) {
  return Isolate.run<Uint8List>(() {
    PdfiumFfi.instance.initLibrary();
    final TranslatedBook tb = TranslatedBook(
      pageCount: pageCount,
      pageSizesPt: pageSizesPt,
      originalPath: originalPath,
    );
    pageBytes.forEach((int k, Uint8List v) {
      tb.setPageBytes(k, v);
    });
    for (final int k in skipped) {
      tb.setSkipped(k);
    }
    return tb.buildPdfBytes();
  });
}

class TranslatedBook {
  TranslatedBook({
    required this.pageCount,
    required this.pageSizesPt,
    this.originalPath,
  });

  final int pageCount;

  /// 每页原始尺寸 pt [w, h]（虚拟书页尺寸与原页一致 → 与原文书对页同步）。
  final List<List<double>> pageSizesPt;

  /// 可选：原 PDF 路径（skipped 页导入原页保留原文时用）。
  final String? originalPath;

  final Map<int, Uint8List> _pageBytes = <int, Uint8List>{};
  final Set<int> _skipped = <int>{};

  /// 某页译文就绪（单页译文 PDF 字节）。返回 true 表示需要重装文档。
  bool setPageBytes(int page, Uint8List singlePagePdf) {
    if (page < 0 || page >= pageCount) return false;
    if (singlePagePdf.isEmpty) return false;
    _pageBytes[page] = singlePagePdf;
    _skipped.remove(page);
    return true;
  }

  /// 某页保留原文（skipped）。
  bool setSkipped(int page) {
    if (page < 0 || page >= pageCount) return false;
    _skipped.add(page);
    _pageBytes.remove(page);
    return true;
  }

  bool pageDone(int page) => _pageBytes.containsKey(page);
  bool pageSkipped(int page) => _skipped.contains(page);
  int get readyCount => _pageBytes.length + _skipped.length;

  /// 装配整本多页译文 PDF 字节。
  Uint8List buildPdfBytes() => withPdfiumGate(_build);

  Uint8List _build() {
    final PdfiumFfi engine = PdfiumFfi.instance;
    engine.initLibrary();
    final pdfium.PDFium api = engine.api;
    final pdfium.FPDF_DOCUMENT doc = api.FPDF_CreateNewDocument();
    if (doc == nullptr) throw StateError('FPDF_CreateNewDocument 失败');
    pdfium.FPDF_DOCUMENT orig = nullptr;
    if (originalPath != null && _skipped.isNotEmpty) {
      final Pointer<Utf8> p = originalPath!.toNativeUtf8();
      try {
        orig = api.FPDF_LoadDocument(p.cast(), nullptr);
      } finally {
        calloc.free(p);
      }
    }
    final List<Pointer<Uint8>> buffers = <Pointer<Uint8>>[];
    final List<pdfium.FPDF_DOCUMENT> sources = <pdfium.FPDF_DOCUMENT>[];
    try {
      for (var i = 0; i < pageCount; i++) {
        final Uint8List? bytes = _pageBytes[i];
        pdfium.FPDF_DOCUMENT src = nullptr;
        if (bytes != null && bytes.isNotEmpty) {
          final Pointer<Uint8> buf = calloc<Uint8>(bytes.length);
          buf.asTypedList(bytes.length).setAll(0, bytes);
          buffers.add(buf);
          src = api.FPDF_LoadMemDocument64(
            buf.cast<Void>(),
            bytes.length,
            nullptr,
          );
          if (src != nullptr) sources.add(src);
        } else if (_skipped.contains(i) && orig != nullptr) {
          src = orig;
        }
        if (src != nullptr) {
          final Pointer<Int> idx = calloc<Int>(1);
          idx[0] = bytes != null ? 0 : i;
          api.FPDF_ImportPagesByIndex(doc, src, idx, 1, i);
          calloc.free(idx);
        } else {
          final double w = i < pageSizesPt.length ? pageSizesPt[i][0] : 612.0;
          final double h = i < pageSizesPt.length ? pageSizesPt[i][1] : 792.0;
          final pdfium.FPDF_PAGE page = api.FPDFPage_New(doc, i, w, h);
          if (page != nullptr) api.FPDF_ClosePage(page);
        }
      }
      return _saveDoc(engine, doc);
    } finally {
      for (final pdfium.FPDF_DOCUMENT d in sources) {
        api.FPDF_CloseDocument(d);
      }
      if (orig != nullptr) api.FPDF_CloseDocument(orig);
      api.FPDF_CloseDocument(doc);
      for (final Pointer<Uint8> b in buffers) {
        calloc.free(b);
      }
    }
  }

  /// 读 PDF 每页尺寸（pt）。
  static List<List<double>> pageSizesOfPdf(String path) => withPdfiumGate(() {
    final PdfiumFfi engine = PdfiumFfi.instance;
    engine.initLibrary();
    final pdfium.PDFium api = engine.api;
    final Pointer<Utf8> p = path.toNativeUtf8();
    final pdfium.FPDF_DOCUMENT doc = api.FPDF_LoadDocument(p.cast(), nullptr);
    calloc.free(p);
    if (doc == nullptr) throw StateError('FPDF_LoadDocument 失败: ' + path);
    try {
      final int n = api.FPDF_GetPageCount(doc);
      final List<List<double>> out = <List<double>>[];
      for (var i = 0; i < n; i++) {
        final pdfium.FPDF_PAGE page = api.FPDF_LoadPage(doc, i);
        if (page == nullptr) {
          out.add(<double>[612.0, 792.0]);
          continue;
        }
        final double w = api.FPDF_GetPageWidthF(page);
        final double h = api.FPDF_GetPageHeightF(page);
        api.FPDF_ClosePage(page);
        out.add(<double>[w, h]);
      }
      return out;
    } finally {
      api.FPDF_CloseDocument(doc);
    }
  });
}

final Map<int, BytesBuilder> _sinks = <int, BytesBuilder>{};

int _writeBlock(
  Pointer<pdfium.FPDF_FILEWRITE_> self,
  Pointer<Void> data,
  int size,
) {
  final BytesBuilder? sink = _sinks[self.address];
  if (sink == null) return 0;
  if (size > 0) sink.add(data.cast<Uint8>().asTypedList(size));
  return 1;
}

Uint8List _saveDoc(
  PdfiumFfi engine,
  pdfium.FPDF_DOCUMENT doc, {
  int flags = 0,
}) {
  final BytesBuilder builder = BytesBuilder(copy: true);
  final Pointer<pdfium.FPDF_FILEWRITE_> holder =
      calloc<pdfium.FPDF_FILEWRITE_>();
  final NativeCallable<
    Int Function(Pointer<pdfium.FPDF_FILEWRITE_>, Pointer<Void>, UnsignedLong)
  >
  callable =
      NativeCallable<
        Int Function(
          Pointer<pdfium.FPDF_FILEWRITE_>,
          Pointer<Void>,
          UnsignedLong,
        )
      >.isolateLocal(_writeBlock, exceptionalReturn: 0);
  try {
    holder.ref
      ..version = 1
      ..WriteBlock = callable.nativeFunction;
    _sinks[holder.address] = builder;
    if (engine.api.FPDF_SaveAsCopy(doc, holder, flags) == 0) {
      throw StateError('FPDF_SaveAsCopy 失败');
    }
    return builder.takeBytes();
  } finally {
    _sinks.remove(holder.address);
    callable.close();
    calloc.free(holder);
  }
}
