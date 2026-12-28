import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/ocr/translate/page_render_plan.dart';

void main() {
  test('styled wrapped mixed CJK text never throws and segments cover each line', () {
    final b = TranslateBlock(
      id: 'b1',
      page: 0,
      kind: BlockKind.text,
      bboxPx: const <double>[140, 140, 700, 320],
      bboxPt: const <double>[50, 50, 250, 115],
      linesPt: const <List<double>>[
        <double>[50, 50, 250, 65],
        <double>[50, 70, 250, 115],
      ],
      sourceText: '1 16 France Chapter 3 and letting market forces guide society',
      spanIds: const <String>[],
      fontSizePt: 10,
      translatedText:
          '<s0>1 16</s0> ／第3章 法国人在争论什么 并让市场力量引导社会。大多数法国主流政治家反对这一做法，因为这意味着背离他们眼中人道的法国福利国家模式，转向野蛮的市场体系。法国再次陷入僵局。 petitioners and economists',
      styleInfo: const <int>[0x1D1232A],
    );
    final plan = buildRenderPlan(
      page: 0,
      blocks: <TranslateBlock>[b],
      pageWidth: 500,
      pageHeight: 600,
    );
    expect(plan.texts, isNotEmpty);
    var styled = 0;
    for (final t in plan.texts) {
      final segs = t.segments;
      if (segs == null) continue;
      final joined = segs.map((s) => s.text).join();
      expect(joined, t.text, reason: 'segments must cover the wrapped line');
      for (final s in segs) {
        if (s.bold || s.color != 0) styled++;
      }
    }
    expect(styled, greaterThan(0));
  });

  test('parseStyledText tolerates unbalanced tags', () {
    final r = parseStyledText('abc <s0>def <s1>ghi</s1>', const <int>[1, 2]);
    expect(r.plain, 'abc def ghi');
    expect(r.runs, isNotEmpty);
  });
}
