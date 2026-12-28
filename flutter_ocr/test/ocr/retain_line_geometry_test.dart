import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/retain_line_geometry.dart';

void main() {
  test('逐行几何：中文两行 baseline 递推 + 双带（fs=10, ratio=1.12）', () {
    final g = layoutRetainParagraph(
      lines: const <RetainLineInput>[
        RetainLineInput(width: 100, text: '中文'),
        RetainLineInput(width: 90, text: '中文'),
      ],
      fontSize: 10,
      lineHeightRatio: 1.12,
    );
    expect(g.leading, closeTo(3.91, 1e-6));
    final a = g.lines[0];
    expect(a.baseline, closeTo(7.29, 1e-6));
    expect(a.glyphTop, closeTo(7.29 - 8.8, 1e-6));
    expect(a.glyphBottom, closeTo(7.29 + 1.2, 1e-6));
    expect(a.fitTop, closeTo(0, 1e-6));
    expect(a.fitBottom, closeTo(7.29, 1e-6));
    expect(g.lines[1].baseline, closeTo(18.49, 1e-6));
    expect(g.height, closeTo(18.49, 1e-6));
    expect(g.between, closeTo(3.91 + 0.16 * 10, 1e-6));
  });

  test('逐行：英文行 descent .28 影响下一行 baseline（prev.below + above 约束）', () {
    final g = layoutRetainParagraph(
      lines: const <RetainLineInput>[
        RetainLineInput(width: 100, text: 'abc'),
        RetainLineInput(width: 90, text: '中文'),
      ],
      fontSize: 10,
      lineHeightRatio: 1.12,
    );
    final a = g.lines[0];
    expect(a.glyphBottom, closeTo(7.29 + 2.8, 1e-6)); // 'abc' descent .28
    // max(7.29+3.91+7.29=18.49, 7.29+2.8+8.8=18.89) = 18.89
    expect(g.lines[1].baseline, closeTo(18.89, 1e-6));
  });

  test('boxAbove/boxBelow（行内公式盒）参与逐行 edgeTop/edgeBottom 与 glyph 扩带', () {
    final g = layoutRetainParagraph(
      lines: const <RetainLineInput>[
        RetainLineInput(width: 50, text: '中文', ascent: 9, descent: 2),
      ],
      fontSize: 10,
      lineHeightRatio: 1.12,
    );
    final l = g.lines.single;
    expect(l.fitTop, closeTo(0, 1e-6));
    expect(l.fitBottom, closeTo(11, 1e-6));
    expect(l.glyphTop, closeTo(9 - 9, 1e-6));
    expect(l.glyphBottom, closeTo(9 + 2, 1e-6));
    expect(g.bandFits(10.9), isFalse);
    expect(g.bandFits(11.0), isTrue);
  });

  test('inkExtents 字符类：accent 大写 .98；拉丁降 .28；中文标点 .20；纯中文 .12', () {
    expect(sourceHanSerifInkExtents('À').ascent, 0.98);
    expect(sourceHanSerifInkExtents('Ḁ').ascent, 0.98); // U+1E00
    expect(sourceHanSerifInkExtents('Ẃ').ascent, 0.98); // U+1E82
    expect(sourceHanSerifInkExtents('abc').descent, 0.28);
    expect(sourceHanSerifInkExtents('中文，').descent, 0.20);
    expect(sourceHanSerifInkExtents('中文').descent, 0.12);
  });

  test('justified 时行宽抹平到 available；x/forced/justified 透传', () {
    final g = layoutRetainParagraph(
      lines: const <RetainLineInput>[
        RetainLineInput(width: 80, available: 120, justified: true, x: 5),
        RetainLineInput(
          width: 60,
          available: 120,
          justified: false,
          forced: true,
        ),
      ],
      fontSize: 10,
      lineHeightRatio: 1.12,
    );
    expect(g.lines[0].width, 120);
    expect(g.lines[0].x, 5);
    expect(g.lines[0].justified, isTrue);
    expect(g.lines[1].width, 60);
    expect(g.lines[1].forced, isTrue);
  });
}
