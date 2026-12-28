import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/ocr_spans.dart';
import 'package:flutter_ocr/ocr/onnx_ocr.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';

void main() {
  group('扫描件适配器：OcrBox -> spans', () {
    test('四边形转 bbox_px / points_px / conf，空文本跳过', () {
      final spans = spansFromOcrBoxes(<OcrBox>[
        OcrBox(<double>[10, 20, 110, 20, 110, 40, 10, 40], ' 第一行 ', 0.93),
        OcrBox(<double>[10, 50, 110, 50, 110, 70, 10, 70], '   ', 0.5),
      ]);
      expect(spans.length, 1);
      final s = spans.single;
      expect(s['text'], '第一行');
      expect(s['bbox_px'], <double>[10, 20, 110, 40]);
      expect(s['conf'], 0.93);
      expect((s['points_px'] as List).length, 8);
    });

    test('非四边形（不是 8 个数）跳过', () {
      final spans = spansFromOcrBoxes(<OcrBox>[
        OcrBox(<double>[10, 20, 110, 40], '坏框', 0.9),
      ]);
      expect(spans, isEmpty);
    });

    test('结果能直接喂 blocksFromSpans，并得到 fontSizePt = 行框高(px)*72/dpi', () {
      final spans = spansFromOcrBoxes(<OcrBox>[
        OcrBox(<double>[100, 100, 400, 100, 400, 120, 100, 120], '第一行', 0.95),
      ]);
      final blocks = blocksFromSpans(page: 0, spans: spans, dpi: 200);
      expect(blocks.length, 1);
      expect(blocks.single.sourceText, '第一行');
      expect(blocks.single.fontSizePt, closeTo(20 * 72 / 200, 0.01));
    });
  });
}
