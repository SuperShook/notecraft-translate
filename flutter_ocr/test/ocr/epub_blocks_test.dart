import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/epub_blocks.dart';
import 'package:flutter_ocr/ocr/translate/page_render_plan.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';

void main() {
  group('EPUB 适配器：TextItem -> TranslateBlock', () {
    test('框、字号、行高、字体族、blockIndex 都带过来', () {
      final blocks = blocksFromEpubItems(page: 2, items: const <EpubTextItem>[
        EpubTextItem(
          text: '  第一段  ',
          x: 10,
          y: 20,
          width: 200,
          height: 30,
          fontSize: 14,
          lineHeightRatio: 1.4,
          fontFamily: 'Noto Serif',
          blockIndex: 7,
        ),
      ]);
      expect(blocks.length, 1);
      final b = blocks.single;
      expect(b.id, 'p2_b7');
      expect(b.sourceText, '第一段');
      expect(b.bboxPt, <double>[10, 20, 210, 50]);
      expect(b.fontSizePt, 14);
      expect(b.lineHeightRatio, 1.4);
      expect(b.fontFamily, 'Noto Serif');
    });

    test('空文本、零面积框跳过', () {
      final blocks = blocksFromEpubItems(page: 0, items: const <EpubTextItem>[
        EpubTextItem(text: '   ', x: 0, y: 0, width: 100, height: 20, fontSize: 12),
        EpubTextItem(text: '坏框', x: 0, y: 0, width: 0, height: 20, fontSize: 12),
        EpubTextItem(text: '好块', x: 0, y: 0, width: 100, height: 20, fontSize: 12),
      ]);
      expect(blocks.length, 1);
      expect(blocks.single.sourceText, '好块');
    });

    test('译短短的用原字号；译长了按框逐档缩（走同一拟合器）', () {
      final shortBlocks = blocksFromEpubItems(page: 0, items: const <EpubTextItem>[
        EpubTextItem(
          text: 'Short text.',
          x: 0, y: 0, width: 300, height: 30, fontSize: 12, blockIndex: 0,
        ),
      ]);
      final shortPlan = buildRenderPlan(
        page: 0,
        blocks: <TranslateBlock>[shortBlocks.single.withTranslation('短译文。')],
      );
      expect(shortPlan.texts.first.fontSize, 12);

      final long = blocksFromEpubItems(page: 0, items: const <EpubTextItem>[
        EpubTextItem(
          text: 'Long text.',
          x: 0, y: 0, width: 100, height: 30, fontSize: 12, blockIndex: 0,
        ),
      ]);
      final longPlan = buildRenderPlan(
        page: 0,
        blocks: <TranslateBlock>[long.single.withTranslation('中' * 30)],
      );
      expect(longPlan.texts.first.fontSize, lessThan(12));
      expect(longPlan.texts.first.fontSize, greaterThanOrEqualTo(8 - 1e-6));
      for (final t in longPlan.texts) {
        expect(t.baselineY, lessThanOrEqualTo(30));
      }
    });
  });
}
