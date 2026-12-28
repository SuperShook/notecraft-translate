import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/ocr_api.dart';
import 'package:flutter_ocr/ocr/onnx_ocr.dart';
import 'package:flutter_ocr/ocr/translate/ocr_api_blocks.dart';
import 'package:flutter_ocr/ocr/translate/translate_pipeline.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';

void main() {
  group('OCR API 页 -> TranslateBlock', () {
    test('bbox 按页宽缩到 pt；label 映射 kind；空内容/坏框跳过', () {
      final pages = <OcrApiPage>[
        const OcrApiPage(
          width: 1000,
          height: 1400,
          blocks: <OcrApiBlock>[
            OcrApiBlock(label: 'doc_title', content: 'Title', bbox: <double>[10, 20, 110, 60]),
            OcrApiBlock(label: 'text', content: 'Hello world', bbox: <double>[10, 100, 500, 200]),
            OcrApiBlock(label: 'text', content: '   ', bbox: <double>[0, 0, 10, 10]),
            OcrApiBlock(label: 'text', content: 'bad box', bbox: <double>[5, 5, 5, 10]),
            OcrApiBlock(label: 'table', content: 'cell', bbox: <double>[0, 0, 100, 50]),
          ],
        ),
      ];
      final blocks = blocksFromOcrApiPages(
        pages: pages,
        pageSizesPt: const <List<double>>[<double>[500, 700]],
      );
      expect(blocks.length, 3);
      expect(blocks[0].kind, BlockKind.title);
      expect(blocks[0].bboxPt, <double>[5, 10, 55, 30]);
      expect(blocks[1].kind, BlockKind.text);
      expect(blocks[1].bboxPt, <double>[5, 50, 250, 100]);
      expect(blocks[2].kind, BlockKind.table);
      expect(blocks[0].id, 'p0_b0');
    });
  });

  group('扫描件接进 translate_pipeline（collectBlocksWithOcr）', () {
    final pdfPath = '../fixtures/F1_p1.pdf';
    final hasPdfium = (Platform.environment['PDFIUM_DLL'] ?? '').isNotEmpty;

    test('没有文字层的页 -> 调 OCR 回调 -> OcrBox 变块', () async {
      if (!hasPdfium || !File(pdfPath).existsSync()) {
        markTestSkipped('缺 pdfium 或 F1_p1.pdf');
        return;
      }
      var calls = 0;
      final blocks = await collectBlocksWithOcr(
        pdfPath: pdfPath,
        maxPages: 1,
        ocrPage: (page, image) async {
          calls += 1;
          return <OcrBox>[
            OcrBox(<double>[100, 100, 400, 100, 400, 120, 100, 120], '第一行', 0.95),
            OcrBox(<double>[100, 130, 400, 130, 400, 150, 100, 150], '第二行', 0.95),
          ];
        },
      );
      expect(calls, 1);
      expect(blocks.length, 1);
      expect(blocks.single.sourceText.contains('第一行'), isTrue);
      expect(blocks.single.fontSizePt, greaterThan(0));
    });
  });
}
