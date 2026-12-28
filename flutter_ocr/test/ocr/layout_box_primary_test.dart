import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/layout_detect.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';

Map<String, dynamic> _sp(
  String t,
  double x0,
  double y0,
  double x1,
  double y1, {
  String font = '',
}) => <String, dynamic>{
  'text': t,
  'bbox_px': <double>[x0, y0, x1, y1],
  'size_pt': 8.5,
  'color': 0,
  'bold': false,
  'italic': false,
  if (font.isNotEmpty) 'font': font,
};

void main() {
  test('Phase1 版面框主切分：框内宽词距不拆字，边注框独立', () {
    final int textId = kLayoutLabels.indexOf('text');
    final int asideId = kLayoutLabels.indexOf('aside_text');
    final boxes = <LayoutBox>[
      LayoutBox(<double>[100, 100, 700, 260], 0.9, textId),
      LayoutBox(<double>[10, 100, 80, 200], 0.9, asideId),
    ];
    final spans = <Map<String, dynamic>>[
      _sp('international relations', 15, 110, 75, 135),
      _sp('Brazil’s', 110, 110, 190, 135),
      _sp('generals,', 210, 110, 300, 135),
      _sp('for example,', 330, 110, 470, 135),
      _sp('decompressed their', 110, 145, 430, 170),
    ];
    final blocks = blocksFromSpans(
      page: 1,
      spans: spans,
      layoutBoxes: boxes,
      dpi: 200,
    );
    expect(blocks.length, 2);
    final aside = blocks.firstWhere((b) => b.kind == BlockKind.aside);
    expect(aside.sourceText, contains('international relations'));
    final main = blocks.firstWhere((b) => b.kind == BlockKind.text);
    expect(main.sourceText, contains('Brazil’s'));
    expect(main.sourceText, contains('generals,'));
    expect(main.sourceText, contains('for example,'));
    expect(main.sourceText, contains('decompressed'));
    expect(main.linesPt!.length, 2);
  });

  test('Phase1 同框内编号问题行另起段，不把题干续行并到下一题', () {
    final int textId = kLayoutLabels.indexOf('text');
    final boxes = <LayoutBox>[
      LayoutBox(<double>[100, 100, 700, 400], 0.9, textId),
    ];
    final spans = <Map<String, dynamic>>[
      _sp('1. How has the past impacted current politics?', 110, 110, 650, 135),
      _sp('We pay little attention to the details', 110, 145, 500, 170),
      _sp('2. What are the main institutions?', 110, 180, 650, 205),
      _sp('Institutions are structures of power', 110, 215, 500, 240),
    ];
    final blocks = blocksFromSpans(
      page: 2,
      spans: spans,
      layoutBoxes: boxes,
      dpi: 200,
    );
    expect(blocks.length, 2);
    expect(blocks[0].sourceText, contains('1. How'));
    expect(blocks[0].sourceText, contains('We pay'));
    expect(blocks[1].sourceText, contains('2. What'));
    expect(blocks[1].sourceText, contains('Institutions'));
  });

  test('Phase1 表格页也走框主切分：table 框内按单元格拆，不再整页回退', () {
    final int textId = kLayoutLabels.indexOf('text');
    final int tableId = kLayoutLabels.indexOf('table');
    final boxes = <LayoutBox>[
      LayoutBox(<double>[100, 60, 700, 120], 0.9, textId),
      LayoutBox(<double>[100, 160, 700, 320], 0.9, tableId),
    ];
    final spans = <Map<String, dynamic>>[
      _sp('Text above the table', 110, 70, 400, 95),
      _sp('Number of Rulers', 120, 170, 280, 195),
      _sp('Legitimate Form', 420, 170, 620, 195),
      _sp('one', 120, 240, 180, 265),
      _sp('monarchy', 420, 240, 560, 265),
    ];
    final blocks = blocksFromSpans(
      page: 3,
      spans: spans,
      layoutBoxes: boxes,
      dpi: 200,
    );
    expect(
      blocks.where((b) => b.kind == BlockKind.text).length,
      greaterThanOrEqualTo(3),
    );
    final all = blocks.map((b) => b.sourceText).join(' | ');
    expect(all, contains('Text above the table'));
    expect(all, contains('Number of Rulers'));
    expect(all, contains('Legitimate Form'));
    expect(all, contains('monarchy'));
  });

  test('Phase1.2 同一文本框内主栏与页边注小栏按原生共享竖缝拆流，边注不混进正文', () {
    final int textId = kLayoutLabels.indexOf('text');
    final boxes = <LayoutBox>[
      LayoutBox(<double>[100, 100, 700, 300], 0.9, textId),
    ];
    final spans = <Map<String, dynamic>>[
      _sp('3. How does the political culture', 110, 110, 500, 135),
      _sp('demagogue', 560, 110, 680, 135),
      _sp('influence politics? Much depends', 110, 145, 500, 170),
      _sp('Manipulative politician who', 560, 145, 680, 170),
      _sp('on the customs and psychology', 110, 180, 500, 205),
      _sp('wins votes through impossible', 560, 180, 680, 205),
      _sp('4. What are the patterns of interaction?', 110, 220, 680, 245),
    ];
    final blocks = blocksFromSpans(
      page: 4,
      spans: spans,
      layoutBoxes: boxes,
      dpi: 200,
    );
    final q3 = blocks.firstWhere((b) => b.sourceText.contains('3. How does'));
    expect(q3.sourceText, isNot(contains('demagogue')));
    expect(q3.sourceText, contains('influence politics'));
    final note = blocks.firstWhere((b) => b.sourceText.contains('demagogue'));
    expect(note.sourceText, contains('Manipulative politician'));
    expect(note.sourceText, contains('wins votes through impossible'));
    expect(note.sourceText, isNot(contains('How does')));
    final q4 = blocks.firstWhere((b) => b.sourceText.contains('4. What are'));
    expect(q4.sourceText, isNot(contains('3. How does')));
    expect(q4.sourceText, isNot(contains('demagogue')));
  });

  test('Phase1.3 模型框裁掉段末行时，原生续行归回框内同段而不是变成 loose 孤块', () {
    final int textId = kLayoutLabels.indexOf('text');
    final boxes = <LayoutBox>[
      LayoutBox(<double>[100, 100, 700, 205], 0.9, textId),
    ];
    final spans = <Map<String, dynamic>>[
      _sp('3. How does the political culture', 110, 110, 500, 135),
      _sp('influence politics? Much depends', 110, 145, 500, 170),
      _sp('on the customs and psychology', 110, 180, 500, 205),
      _sp('4. What are the patterns of interaction?', 110, 220, 650, 245),
    ];
    final blocks = blocksFromSpans(
      page: 5,
      spans: spans,
      layoutBoxes: boxes,
      dpi: 200,
    );
    expect(blocks.length, 2);
    expect(blocks[0].sourceText, contains('3. How does'));
    expect(blocks[1].sourceText, contains('4. What are'));
  });

  test('Phase1.4 同 baseline 不同字体族（正文 vs Caecilia 小定义）即使 gap 很小也必须分开', () {
    final int textId = kLayoutLabels.indexOf('text');
    final boxes = <LayoutBox>[
      LayoutBox(<double>[100, 100, 700, 300], 0.9, textId),
    ];
    final spans = <Map<String, dynamic>>[
      _sp(
        '3. How does the political culture influence politics?',
        110,
        110,
        490,
        135,
        font: 'palatinoltstd',
      ),
      _sp('demagogue', 500, 110, 590, 135, font: 'caeciliastd'),
      _sp(
        'Much depends on the customs',
        110,
        140,
        490,
        165,
        font: 'palatinoltstd',
      ),
      _sp(
        'Manipulative politician who',
        500,
        140,
        690,
        165,
        font: 'caeciliastd',
      ),
    ];
    final blocks = blocksFromSpans(
      page: 6,
      spans: spans,
      layoutBoxes: boxes,
      dpi: 200,
    );
    final q = blocks.firstWhere((b) => b.sourceText.contains('3. How'));
    expect(q.sourceText, isNot(contains('demagogue')));
    expect(q.sourceText, contains('Much depends'));
    final side = blocks.firstWhere((b) => b.sourceText.contains('demagogue'));
    expect(side.sourceText, isNot(contains('How does')));
    expect(side.sourceText, isNot(contains('Much depends')));
    final def = blocks.firstWhere(
      (b) => b.sourceText.contains('Manipulative politician who'),
    );
    expect(def.sourceText, isNot(contains('How does')));
    expect(def.sourceText, isNot(contains('Much depends')));
  });
}
