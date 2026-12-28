// ocr/ocr_spans.dart
// 扫描 PDF 适配器：把 OCR 的输出（OcrBox）转成 spans 的通用字典格式，
// 这样翻译编排与块合并（blocksFromSpans）对扫描件和原生文字层一视同仁。
//
// 字段口径与 text_spans.dart 的 span 一致：text / bbox_px / conf；
// 另带 points_px（四边形，给写层算行高/行宽用，layout.dart 已接）。
library;

import 'onnx_ocr.dart';

/// OcrBox 是 4 个点的四边形（8 个数字，tl,tr,br,bl 顺序，与 det 输出一致）。
/// 不是 4 点的框（旧/异常数据）直接跳过 —— 下游都按 bbox_px 四边形处理。
List<Map<String, dynamic>> spansFromOcrBoxes(List<OcrBox> boxes) {
  final out = <Map<String, dynamic>>[];
  for (final b in boxes) {
    final t = b.text.trim();
    if (t.isEmpty) continue;
    if (b.points.length != 8) continue;
    final bb = b.bbox;
    if (bb[2] <= bb[0] || bb[3] <= bb[1]) continue;
    out.add(<String, dynamic>{
      'text': t,
      'bbox_px': <double>[bb[0], bb[1], bb[2], bb[3]],
      'conf': b.score,
      'points_px': <double>[...b.points],
    });
  }
  return out;
}
