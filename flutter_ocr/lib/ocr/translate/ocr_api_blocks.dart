// ocr/translate/ocr_api_blocks.dart
// OCR API 的页结果 -> TranslateBlock（和 OcrBox -> spans 同一个去处）。
//
// OCR API（GLM-OCR / PaddleOCR-VL）返回的是块级结果：label + content + bbox。
// bbox 是 provider 自己的坐标（页图像素）；用 [pageSizesPt] 把每一页缩到 pt。
// 块内文字可能多行，所以不估字号（fontSizePt 留 null，渲染计划会兜底估）。
library;

import '../../ocr/ocr_api.dart';
import '../translate_block.dart';

/// 把若干页 OCR API 结果转成翻译块。
///
/// [pageSizesPt]：每页的 pt 尺寸 [w, h]（按页序号）。没有就按 1.0 缩放。
List<TranslateBlock> blocksFromOcrApiPages({
  required List<OcrApiPage> pages,
  List<List<double>>? pageSizesPt,
}) {
  final out = <TranslateBlock>[];
  for (var pi = 0; pi < pages.length; pi++) {
    final page = pages[pi];
    var scale = 1.0;
    if (pageSizesPt != null && pi < pageSizesPt.length && page.width != null && page.width! > 0) {
      scale = pageSizesPt[pi][0] / page.width!;
    }
    var bi = 0;
    for (final b in page.blocks) {
      final text = b.content.trim();
      if (text.isEmpty) continue;
      final box = b.bbox;
      if (box == null || box.length != 4 || box[2] <= box[0] || box[3] <= box[1]) continue;
      final kind = blockKindOfLabel(b.label.toLowerCase());
      out.add(TranslateBlock(
        id: 'p' + pi.toString() + '_b' + bi.toString(),
        page: pi,
        kind: kind,
        bboxPx: <double>[box[0], box[1], box[2], box[3]],
        bboxPt: <double>[box[0] * scale, box[1] * scale, box[2] * scale, box[3] * scale],
        sourceText: text,
        spanIds: const <String>[],
      ));
      bi += 1;
    }
  }
  return out;
}
