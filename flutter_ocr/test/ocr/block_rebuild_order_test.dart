import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/layout_detect.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';

Map<String, dynamic> _sp(
  String t,
  double x0,
  double y0,
  double x1,
  double y1, {
  int order = 0,
}) => <String, dynamic>{
  'text': t,
  'bbox_px': <double>[x0, y0, x1, y1],
  'size_pt': 8.5,
  'order': order,
};

void main() {
  test('目录拆页码后块仍保留原 streamOrder', () {
    final List<Map<String, dynamic>> spans = <Map<String, dynamic>>[];
    for (var i = 0; i < 8; i++) {
      final double y = 100.0 + i * 30.0;
      final String n = (100 + i).toString();
      spans.add(
        _sp(
          'Chapter ' + String.fromCharCode(65 + i) + ' title words ' + n,
          100,
          y,
          548,
          y + 18,
          order: 1000 + i * 10,
        ),
      );
      spans.add(_sp(n, 520, y, 548, y + 18, order: 1005 + i * 10));
    }
    final List<TranslateBlock> blocks = blocksFromSpans(
      page: 7,
      spans: spans,
      dpi: 200,
    );
    expect(blocks, isNotEmpty);
    final TranslateBlock ch = blocks.firstWhere(
      (b) => b.sourceText.contains('Chapter A'),
    );
    expect(ch.streamOrder, 1000, reason: '目录条目重建 span 时 streamOrder 不得丢成 0');
    final TranslateBlock chB = blocks.firstWhere(
      (b) => b.sourceText.contains('Chapter B'),
    );
    expect(chB.streamOrder, 1010);
  });

  test('旧表格路径拆单元格后块仍保留原 streamOrder 与样式字段', () {
    final int tableId = kLayoutLabels.indexOf('table');
    final List<LayoutBox> boxes = <LayoutBox>[
      LayoutBox(<double>[100, 100, 700, 260], 0.9, tableId),
    ];
    final List<Map<String, dynamic>> spans = <Map<String, dynamic>>[
      _sp('one', 120, 120, 220, 140, order: 201),
      _sp('monarchy', 420, 120, 620, 140, order: 205),
      _sp('two', 120, 170, 220, 190, order: 211),
      _sp('republic', 420, 170, 620, 190, order: 215),
      // 版面框外的正文 >30% 迫使走旧文字层表格路径。
      _sp('outside one', 120, 320, 420, 340, order: 301),
      _sp('outside two', 120, 350, 420, 370, order: 311),
      _sp('outside three', 120, 380, 420, 400, order: 321),
      _sp('outside four', 120, 410, 420, 430, order: 331),
    ];
    final List<TranslateBlock> blocks = blocksFromSpans(
      page: 8,
      spans: spans,
      layoutBoxes: boxes,
      dpi: 100,
    );
    final List<TranslateBlock> cells = blocks
        .where((b) => b.id.contains('_c'))
        .toList();
    expect(cells.length, greaterThan(1));
    final TranslateBlock one = cells.firstWhere(
      (b) => b.sourceText.trim() == 'one',
    );
    expect(one.streamOrder, 201, reason: '表格单元格重建块时 streamOrder 不得丢成 0');
    final TranslateBlock monarchy = cells.firstWhere(
      (b) => b.sourceText.trim() == 'monarchy',
    );
    expect(monarchy.streamOrder, 205);
  });
}
