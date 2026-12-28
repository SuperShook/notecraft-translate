// page_png.dart
// 把单页译文 PDF 字节渲染成 PNG（给译文视图 pane1 的逐页覆盖层用）。
// 背景：pane1 若直接指向「整本虚拟 PDF」，每次换书都要重建整本 + openData + 新 viewer
// → 白页。改为：虚拟书只在进入时建一次（空白页，供滚动/缩放/同步），每页 done 时只
// 栅格化这一页并替换它的覆盖图 → 只刷新那一页，不动其它页/pane0/滚动。
// 注意：渲染走内存（FPDF_LoadMemDocument64），**不写临时文件** —— 实测打包后的
// App 写 systemTemp 被拒（PathAccessException: 拒绝访问），之前 PAGE-IMG 全失败。
library;

import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'render.dart';

/// 同步版：内存加载 PDF 字节 → 渲染 page0 → RGB → PNG。失败抛异常（isolate 里收）。
Uint8List? renderSinglePagePdfBytesToPng(
  Uint8List pdfBytes, {
  double dpi = 150,
}) {
  if (pdfBytes.isEmpty) return null;
  final PdfRenderResult r = renderPdfBytesPageToRgb(
    pdfBytes: pdfBytes,
    pageIndex: 0,
    dpi: dpi,
  );
  final img.Image im = img.Image.fromBytes(
    width: r.width,
    height: r.height,
    bytes: r.rgb.buffer,
    bytesOffset: r.rgb.offsetInBytes,
    numChannels: 3,
    order: img.ChannelOrder.rgb,
  );
  return img.encodePng(im, level: 3);
}

/// isolate 版（不卡 UI）。
Future<Uint8List?> renderSinglePagePdfBytesToPngIsolated(
  Uint8List pdfBytes, {
  double dpi = 150,
}) => Isolate.run<Uint8List?>(
  () => renderSinglePagePdfBytesToPng(pdfBytes, dpi: dpi),
);

/// 原 PDF 指定页 → PNG（skipped/保留原文页显示原页内容用；不经过页面渲染管线）。
Future<Uint8List?> renderPdfPageToPngIsolated(
  String pdfPath,
  int pageIndex, {
  double dpi = 150,
}) => Isolate.run<Uint8List?>(() {
  try {
    final PdfRenderResult r = renderPdfPageToRgb(
      pdfPath: pdfPath,
      pageIndex: pageIndex,
      dpi: dpi,
    );
    final img.Image im = img.Image.fromBytes(
      width: r.width,
      height: r.height,
      bytes: r.rgb.buffer,
      bytesOffset: r.rgb.offsetInBytes,
      numChannels: 3,
      order: img.ChannelOrder.rgb,
    );
    return img.encodePng(im, level: 3);
  } catch (_) {
    return null;
  }
});
