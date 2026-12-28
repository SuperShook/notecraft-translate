import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/text_match.dart';

void main() {
  test('normalizeMatchText: 连字/断行连字符/大小写/标点', () {
    expect(
      normalizeMatchText('ﬁnal  algo-\nrithm, TEST.'),
      'final algorithm test',
    );
  });

  test('textMatchScore: 相等/包含/3-gram', () {
    final String s = normalizeMatchText(
      'The quick brown fox jumps over the lazy dog',
    );
    expect(textMatchScore(s, s), 1.0);
    expect(
      textMatchScore(normalizeMatchText('quick brown'), s),
      greaterThan(0.85),
    );
    expect(
      textMatchScore(
        normalizeMatchText('quick brown fox'),
        normalizeMatchText('The quick brown fox jumps'),
      ),
      greaterThan(0.85),
    );
    final double d = textMatchScore(
      normalizeMatchText('完全不同的文字'),
      normalizeMatchText('another text'),
    );
    expect(d, lessThan(0.25));
  });

  test('bboxOverlapScore + matchBlockForSelection', () {
    final rects = <List<double>>[
      <double>[10, 10, 110, 30],
    ];
    final box = <double>[
      0,
      0,
      100,
      40,
    ]; // 选区 x 10..110 与框 0..100 重叠 90/100 → 0.9
    expect(bboxOverlapScore(rects, box), closeTo(0.9, 0.01));
    final r = matchBlockForSelection(
      text: 'quick brown fox',
      rects: rects,
      blockTexts: <String>[
        'The quick brown fox jumps',
        'unrelated content here',
      ],
      blockBoxes: <List<double>?>[
        box,
        <double>[300, 300, 400, 320],
      ],
    );
    expect(r.index, 0);
    expect(r.score, greaterThan(0.5));
  });

  test('norm1000 双向换算（含非零 viewBox）', () {
    final n = toNorm1000(<double>[50, 25, 150, 75], 200, 100);
    expect(n, <int>[250, 250, 750, 750]);
    final back = fromNorm1000(n, <double>[10, 20, 200, 100]);
    expect(back[0], closeTo(60, 0.01));
    expect(back[1], closeTo(45, 0.01));
    expect(back[2], closeTo(160, 0.01));
    expect(back[3], closeTo(95, 0.01));
  });
}
