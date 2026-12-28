// 译文右窗格原位换页：只把已经译好的单页 PDF 换进现有虚拟书文档的对应槽位，
// 不重开整本、不换 viewer、不动滚动/缩放/页号。
//
// 为什么不用 assemble()：assemble 会重排整本并重新发布所有页的
// PdfDocumentPageStatusChangedEvent（整本缓存失效、任何选区被清）。这里改为
// 保留每页自己的临时 PdfDocument 存活——未替换页对象保持原样，pdfrx 只对
// 被替换的那一页触发 modified 事件并失效该页缓存/文字索引。

import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

/// 把 [target] 中键为 0 基页下标的页换成对应单页 PDF 的页对象。
/// 返回的文档持有这些页的真实内容，调用方必须保证它们与 [target] 同寿命
/// （在 [target] 释放前不要 dispose；可挂到 PdfBookSource.retainDocuments）。
Future<List<PdfDocument>> replacePdfPagesInPlace(
  PdfDocument target,
  Map<int, Uint8List> replacements, {
  required String sourcePrefix,
}) async {
  if (replacements.isEmpty) return const <PdfDocument>[];
  final List<PdfPage> pages = List<PdfPage>.of(target.pages);
  final List<PdfDocument> opened = <PdfDocument>[];
  final List<PdfDocument> done = <PdfDocument>[];
  try {
    for (final MapEntry<int, Uint8List> e in replacements.entries) {
      final int index = e.key;
      if (index < 0 || index >= pages.length) continue;
      final Uint8List bytes = e.value;
      if (bytes.isEmpty) continue;
      final PdfDocument doc = await PdfDocument.openData(
        bytes,
        sourceName:
            sourcePrefix +
            '-' +
            index.toString() +
            '-' +
            DateTime.now().microsecondsSinceEpoch.toString(),
        useProgressiveLoading: false,
      );
      if (doc.pages.isEmpty) {
        doc.dispose();
        continue;
      }
      opened.add(doc);
      pages[index] = doc.pages.first;
    }
    if (opened.isEmpty) return const <PdfDocument>[];
    target.pages = pages;
    done.addAll(opened);
    opened.clear();
    return done;
  } finally {
    for (final PdfDocument d in opened) {
      d.dispose();
    }
  }
}
