// PDF 页 → RGB 位图（3 通道、行紧密排列，stride == width * 3）。
//
// Windows 侧这条路以前是 python pypdfium2 干的；Android 上没有 python，这就是
// Dart 侧的等价链路——同一个 pdfium（pdfium_dart 的 native asset）、同一个
// FPDF_DOCUMENT，所以文字层（text_layer.dart / inject.dart）零改动即可复用。
//
// 实测约束（证据见 .tmp/render-research/report.md §4/§7）：
//   * pdfium 只输出 BGR / BGRx / BGRA，没有 RGB 格式，换序只能自己做。
//   * 页面默认透明：渲染前必须先 FPDFBitmap_FillRect(0xFFFFFFFF) 铺白底，
//     否则透明区域是黑的，OCR 直接崩。
//   * stride 传 0 让 pdfium 按 (width * bytesPerPixel) 自己对齐算，再用
//     FPDFBitmap_GetStride 读回真值；不要自己猜 4 字节对齐。
//   * bitmap 用 first_scan = NULL 让 pdfium 分配（它负责释放），我们只负责
//     FPDFBitmap_Destroy；页/文档成对关闭，所有异常路径都在 finally 里。
//   * 页面自身的 /Rotate 不会被 FPDF_RenderPageBitmap 自动应用（实测：
//     /Rotate=0/90/180 三份同一内容的 PDF 在 rotate=0 时逐字节相同），
//     必须显式传 FPDFPage_GetRotation，并按 90/270 交换画布宽高。
//   * 这个 rotate 参数吃的是"四分之一圈"(0..3)，不是角度——fpdfview.h 的
//     注释写的是 degrees，但实测传 90/270 都被折叠成 rotate%4=2（即 180°，
//     二者输出逐字节相同）。pypdfium2 同样传 0..3。所以这里传 quarters。
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium;

import 'pdfium_ffi.dart';
import 'pdfium_gate.dart';

/// FPDFBitmap_* 格式常量（fpdfview.h）。
///
/// 只有这两个对渲染有意义：pdfium 没有 RGB 格式。
const int kPdfBitmapBgr = 2; // 3 B/px：B, G, R
const int kPdfBitmapBgra = 4; // 4 B/px：B, G, R, A

/// FPDF_RenderPageBitmap 的 flags（fpdfview.h）。
const int kPdfRenderAnnot = 0x01;
const int kPdfRenderReverseByteOrder = 0x10;

/// 取像素的两种做法（都能工作，默认 [bgrSwizzle]）。
enum PdfRgbPixelPath {
  /// FPDFBitmap_BGR(2)：3 字节/像素，再在 Dart 里做一次 BGR→RGB 换序。
  ///
  /// 默认选这条的理由：内存只有 3/4（A4@300dpi 少约 9 MB 峰值），换序是一次
  /// 顺序遍历；而且不依赖 FPDF_REVERSE_BYTE_ORDER 在本 build 里的实际行为
  /// （调研报告 §7 标注该 flag 未在真机上做过像素验证）。
  bgrSwizzle,

  /// FPDFBitmap_BGRA(4) + FPDF_REVERSE_BYTE_ORDER(0x10)：让 pdfium 直接写成
  /// R,G,B,A，再逐像素丢掉 alpha。省掉换序，但每像素多读 1 字节。
  bgraReverseByteOrder,
}

/// 一页的渲染结果。
class PdfRenderResult {
  const PdfRenderResult({
    required this.width,
    required this.height,
    required this.rgb,
  });

  /// 位图宽（像素），已按 /Rotate 交换过——即"显示"方向。
  final int width;

  /// 位图高（像素），已按 /Rotate 交换过。
  final int height;

  /// 3 通道 RGB，行紧密排列：stride == width * 3，顺序 R,G,B。
  final Uint8List rgb;
}

/// 把 [pdfPath] 的第 [pageIndex] 页渲染成 RGB24 位图。
///
/// [dpi] 是目标分辨率（PDF 单位是 1/72 inch，所以像素 = 点 * dpi / 72）。
/// 尺寸按 `ceil` 取值，与 pypdfium2 管线（`ceil(pt * dpi / 72)`）逐像素对齐：
/// 同一 DPI 下与既有 328 页基线（.tmp/stress/png）尺寸完全一致，才能做逐字节比对。
/// 用 round 会在小数部分 x.0~x.5 的页面上少 1 px（实测本书 @200dpi 相差 1 px，
/// 与基线 PNG 无法逐像素比对）。
///
/// 失败一律抛异常（[StateError] 带 pdfium 错误码文本），不返回半成品。
PdfRenderResult renderPdfPageToRgb({
  required String pdfPath,
  required int pageIndex,
  double dpi = 200,
  PdfRgbPixelPath pixelPath = PdfRgbPixelPath.bgrSwizzle,
}) => withPdfiumGate(
  () => _renderPdfPageToRgb(
    pdfPath: pdfPath,
    pageIndex: pageIndex,
    dpi: dpi,
    pixelPath: pixelPath,
  ),
);

PdfRenderResult _renderPdfPageToRgb({
  required String pdfPath,
  required int pageIndex,
  double dpi = 200,
  PdfRgbPixelPath pixelPath = PdfRgbPixelPath.bgrSwizzle,
}) {
  if (dpi <= 0) {
    throw ArgumentError.value(dpi, 'dpi', '必须为正数');
  }
  if (pageIndex < 0) {
    throw ArgumentError.value(pageIndex, 'pageIndex', '必须 >= 0');
  }

  final engine = PdfiumFfi.instance;
  engine.initLibrary();
  final api = engine.api;

  // 与 inject.dart 一致的路径传法（UTF-8，NUL 结尾）。
  final nativePath = pdfPath.toNativeUtf8();
  final pdfium.FPDF_DOCUMENT document;
  try {
    document = api.FPDF_LoadDocument(nativePath.cast(), nullptr);
  } finally {
    calloc.free(nativePath);
  }
  if (document == nullptr) {
    throw StateError(
      'FPDF_LoadDocument 失败(' + pdfPath + '): ' + engine.lastErrorMessage,
    );
  }

  try {
    final page = api.FPDF_LoadPage(document, pageIndex);
    if (page == nullptr) {
      throw StateError(
        'FPDF_LoadPage 返回 NULL(pageIndex=' +
            pageIndex.toString() +
            '): ' +
            engine.lastErrorMessage,
      );
    }
    try {
      return _renderPage(api, page, dpi: dpi, pixelPath: pixelPath);
    } finally {
      api.FPDF_ClosePage(page);
    }
  } finally {
    api.FPDF_CloseDocument(document);
  }
}

/// 同一件事但 PDF 字节在内存里（FPDF_LoadMemDocument64）：不落临时文件。
/// 译文视图 pane1 的逐页覆盖图用 —— 打包后的 App 写 systemTemp 会被拒访问
/// （实测 PathAccessException: 拒绝访问），所以不能走临时文件。
PdfRenderResult renderPdfBytesPageToRgb({
  required Uint8List pdfBytes,
  int pageIndex = 0,
  double dpi = 150,
  PdfRgbPixelPath pixelPath = PdfRgbPixelPath.bgrSwizzle,
}) => withPdfiumGate(
  () => _renderPdfBytesPageToRgb(
    pdfBytes: pdfBytes,
    pageIndex: pageIndex,
    dpi: dpi,
    pixelPath: pixelPath,
  ),
);

PdfRenderResult _renderPdfBytesPageToRgb({
  required Uint8List pdfBytes,
  required int pageIndex,
  required double dpi,
  required PdfRgbPixelPath pixelPath,
}) {
  if (pdfBytes.isEmpty) {
    throw ArgumentError.value(pdfBytes, 'pdfBytes', '空 PDF 字节');
  }
  if (dpi <= 0) {
    throw ArgumentError.value(dpi, 'dpi', '必须为正数');
  }
  if (pageIndex < 0) {
    throw ArgumentError.value(pageIndex, 'pageIndex', '必须 >= 0');
  }
  final engine = PdfiumFfi.instance;
  engine.initLibrary();
  final api = engine.api;
  // FPDF_LoadMemDocument64 不拷贝缓冲：文档关闭前这块内存必须保持有效 → 这里 finally 才释放。
  final Pointer<Uint8> buf = calloc<Uint8>(pdfBytes.length);
  buf.asTypedList(pdfBytes.length).setAll(0, pdfBytes);
  pdfium.FPDF_DOCUMENT document = nullptr;
  try {
    document = api.FPDF_LoadMemDocument64(
      buf.cast<Void>(),
      pdfBytes.length,
      nullptr,
    );
    if (document == nullptr) {
      throw StateError('FPDF_LoadMemDocument64 失败: ' + engine.lastErrorMessage);
    }
    final page = api.FPDF_LoadPage(document, pageIndex);
    if (page == nullptr) {
      throw StateError(
        'FPDF_LoadPage 返回 NULL(pageIndex=' +
            pageIndex.toString() +
            '): ' +
            engine.lastErrorMessage,
      );
    }
    try {
      return _renderPage(api, page, dpi: dpi, pixelPath: pixelPath);
    } finally {
      api.FPDF_ClosePage(page);
    }
  } finally {
    if (document != nullptr) api.FPDF_CloseDocument(document);
    calloc.free(buf);
  }
}

/// 页面对象已经打开时的渲染实现（不负责关闭 page/document）。
PdfRenderResult _renderPage(
  pdfium.PDFium api,
  pdfium.FPDF_PAGE page, {
  required double dpi,
  required PdfRgbPixelPath pixelPath,
}) {
  // FPDF_GetPageWidthF/HeightF 给的是未旋转的页面框（实测 /Rotate=90 的页面
  // 仍然返回竖版尺寸），所以显示方向要自己按 /Rotate 交换。
  final widthPt = api.FPDF_GetPageWidthF(page);
  final heightPt = api.FPDF_GetPageHeightF(page);
  if (widthPt <= 0 || heightPt <= 0) {
    throw StateError(
      '页面尺寸非法: ' + widthPt.toString() + ' x ' + heightPt.toString() + ' pt',
    );
  }

  final quarters = api.FPDFPage_GetRotation(page) & 3; // 0..3，顺时针四分之一圈
  final swapped = quarters.isOdd;
  final displayWidthPt = swapped ? heightPt : widthPt;
  final displayHeightPt = swapped ? widthPt : heightPt;
  final width = (displayWidthPt * dpi / 72.0).ceil();
  final height = (displayHeightPt * dpi / 72.0).ceil();
  if (width <= 0 || height <= 0) {
    throw StateError(
      'dpi=' +
          dpi.toString() +
          ' 换算得到非法尺寸 ' +
          width.toString() +
          ' x ' +
          height.toString(),
    );
  }

  final bytesPerPixel = pixelPath == PdfRgbPixelPath.bgrSwizzle ? 3 : 4;
  final format = pixelPath == PdfRgbPixelPath.bgrSwizzle
      ? kPdfBitmapBgr
      : kPdfBitmapBgra;

  // first_scan = NULL → pdfium 自己分配，stride = 0 → pdfium 自己算。
  final bitmap = api.FPDFBitmap_CreateEx(width, height, format, nullptr, 0);
  if (bitmap == nullptr) {
    throw StateError(
      'FPDFBitmap_CreateEx 返回 NULL(w=' +
          width.toString() +
          ', h=' +
          height.toString() +
          ', format=' +
          format.toString() +
          ')',
    );
  }
  try {
    // 白底必须在渲染前：否则透明区域渲染成黑色。
    api.FPDFBitmap_FillRect(bitmap, 0, 0, width, height, 0xFFFFFFFF);

    final flags =
        kPdfRenderAnnot |
        (pixelPath == PdfRgbPixelPath.bgraReverseByteOrder
            ? kPdfRenderReverseByteOrder
            : 0);
    api.FPDF_RenderPageBitmap(
      bitmap,
      page,
      0,
      0,
      width,
      height,
      quarters, // 四分之一圈，不是角度；见文件头注释
      flags,
    );

    final stride = api.FPDFBitmap_GetStride(bitmap);
    final buffer = api.FPDFBitmap_GetBuffer(bitmap);
    if (buffer == nullptr) {
      throw StateError('FPDFBitmap_GetBuffer 返回 NULL');
    }
    if (stride < width * bytesPerPixel) {
      throw StateError(
        'FPDFBitmap_GetStride 偏小: stride=' +
            stride.toString() +
            ' < width*bpp=' +
            (width * bytesPerPixel).toString(),
      );
    }

    // 视图必须在 FPDFBitmap_Destroy 之前拷走。
    final source = buffer.cast<Uint8>().asTypedList(stride * height);
    final rgb = _toRgb(
      source,
      width: width,
      height: height,
      stride: stride,
      pixelPath: pixelPath,
    );
    return PdfRenderResult(width: width, height: height, rgb: rgb);
  } finally {
    api.FPDFBitmap_Destroy(bitmap);
  }
}

/// BGR/BGRx/BGRA 缓冲 → 紧密 RGB24；顺带处理 pdfium 给的行尾填充。
Uint8List _toRgb(
  Uint8List source, {
  required int width,
  required int height,
  required int stride,
  required PdfRgbPixelPath pixelPath,
}) {
  final out = Uint8List(width * height * 3);
  final reversed = pixelPath == PdfRgbPixelPath.bgraReverseByteOrder;
  final sourceStep = reversed ? 4 : 3;
  var dst = 0;
  for (var y = 0; y < height; y++) {
    var src = y * stride;
    for (var x = 0; x < width; x++) {
      if (reversed) {
        // FPDF_REVERSE_BYTE_ORDER 之后是 R,G,B,A：直接取前三，丢掉 alpha。
        out[dst++] = source[src];
        out[dst++] = source[src + 1];
        out[dst++] = source[src + 2];
      } else {
        // 原生是 B,G,R：交换首尾。
        out[dst++] = source[src + 2];
        out[dst++] = source[src + 1];
        out[dst++] = source[src];
      }
      src += sourceStep;
    }
  }
  return out;
}
