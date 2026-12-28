import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/retain_line_geometry.dart';
import 'package:flutter_ocr/ocr/translate/retain_geometry.dart';

void main() {
  test('box/width：bbox 与 styleWidth；clientHeight', () {
    final g = layoutRetainNode(
      bbox: const <double>[10, 20, 210, 120],
      fontSize: 10,
      lineHeightRatio: 1.12,
      paragraphs: const <RetainParagraphSpec>[
        RetainParagraphSpec(
          lines: <RetainLineInput>[RetainLineInput(width: 100, text: '中文')],
        ),
      ],
    );
    expect(g.box.left, 10);
    expect(g.box.top, 20);
    expect(g.box.right, 210);
    expect(g.clientHeight, 100);
    final g2 = layoutRetainNode(
      bbox: const <double>[10, 20, 210, 120],
      styleWidth: 300,
      fontSize: 10,
      lineHeightRatio: 1.12,
      paragraphs: const <RetainParagraphSpec>[],
    );
    expect(g2.box.right, 310);
  });

  test('stream 2/4 padding：内容宽 = (right-4)-(left+2)，x 从 contentLeft 起', () {
    final g = layoutRetainNode(
      bbox: const <double>[0, 0, 200, 100],
      isStream: true,
      fontSize: 10,
      lineHeightRatio: 1.12,
      paragraphs: const <RetainParagraphSpec>[
        RetainParagraphSpec(
          lines: <RetainLineInput>[RetainLineInput(width: 500, text: '中文')],
        ),
      ],
    );
    // 不 clamp 自然宽（500）；x = contentLeft = 2
    expect(g.lines.single.width, 500);
    expect(g.lines.single.x, 2);
  });

  test('多段装配：段间 between=leading+gapEm*fs，contentHeight 累计，band 绝对坐标', () {
    final g = layoutRetainNode(
      bbox: const <double>[0, 0, 200, 100],
      fontSize: 10,
      lineHeightRatio: 1.12,
      paragraphs: const <RetainParagraphSpec>[
        RetainParagraphSpec(
          lines: <RetainLineInput>[RetainLineInput(width: 50, text: '中文')],
        ),
        RetainParagraphSpec(
          lines: <RetainLineInput>[RetainLineInput(width: 50, text: '中文')],
        ),
      ],
    );
    expect(g.lines[0].baseline, closeTo(7.29, 1e-6));
    expect(g.lines[1].baseline, closeTo(7.29 + 5.51 + 7.29, 1e-6));
    expect(g.contentHeight, closeTo(7.29 + 5.51 + 7.29, 1e-6));
    expect(g.scrollHeight, 100);
    expect(g.band.length, 2);
    expect(g.band[1].bottom - g.box.top, closeTo(7.29 + 5.51 + 7.29, 1e-6));
    expect(retainBandFits(g), isTrue);
  });

  test('retainIndents 公式（refs/singleNowrap/hangEm/indentEm/indent）', () {
    expect(
      retainIndents(fontSize: 10, refs: true).hangingIndent,
      closeTo(11, 1e-6),
    );
    expect(
      retainIndents(fontSize: 10, refs: true, indentEm: 2).firstLineIndent,
      0,
    );
    expect(
      retainIndents(fontSize: 10, indentEm: 2).firstLineIndent,
      closeTo(20, 1e-6),
    );
    expect(retainIndents(fontSize: 10, indent: 12).firstLineIndent, 12);
    expect(retainIndents(fontSize: 10, hangEm: 1).firstLineIndent, 0);
    expect(
      retainIndents(fontSize: 10, hangEm: 1).hangingIndent,
      closeTo(10, 1e-6),
    );
    expect(
      retainIndents(
        fontSize: 10,
        singleNowrap: true,
        indentEm: 2,
      ).firstLineIndent,
      0,
    );
  });

  test('首行缩进/悬挂缩进反映到逐行 x', () {
    final g = layoutRetainNode(
      bbox: const <double>[0, 0, 200, 100],
      fontSize: 10,
      lineHeightRatio: 1.12,
      paragraphs: const <RetainParagraphSpec>[
        RetainParagraphSpec(
          firstLineIndent: 20,
          hangingIndent: 10,
          lines: <RetainLineInput>[
            RetainLineInput(width: 50, text: '中文'),
            RetainLineInput(width: 50, text: '中文'),
          ],
        ),
      ],
    );
    expect(g.lines[0].x, closeTo(20, 1e-6));
    expect(g.lines[1].x, closeTo(10, 1e-6));
  });

  test('formulaInsets：deep vs 普通；空公式为 0；boxH<=8 为 0', () {
    final deep = formulaInsets(
      fontSize: 10,
      boxHeight: 100,
      formulas: <String>[r'x^2'],
    );
    expect(deep.top, closeTo(0.7, 1e-6));
    expect(deep.bottom, closeTo(1.8, 1e-6));
    final plain = formulaInsets(
      fontSize: 10,
      boxHeight: 100,
      formulas: <String>['x'],
    );
    expect(plain.top, closeTo(0.45, 1e-6));
    expect(plain.bottom, closeTo(1.1, 1e-6));
    expect(
      formulaInsets(
        fontSize: 10,
        boxHeight: 100,
        formulas: const <String>[],
      ).top,
      0,
    );
    expect(
      formulaInsets(fontSize: 10, boxHeight: 8, formulas: <String>['x']).top,
      0,
    );
  });

  test('contentInsets：retainLift 减 top；retainInkFloor 的 needed/extra 逻辑', () {
    final lift = retainContentInsets(
      fontSize: 10,
      boxHeight: 100,
      formulas: <String>[r'x^2'],
      retainLift: 0.1,
    );
    expect(lift.top, closeTo(0.6, 1e-6));
    final floor = retainContentInsets(
      fontSize: 10,
      boxHeight: 100,
      retainInkFloor: 2,
      inkAscent: 0.88,
    );
    // needed = 2 + (0.88-0.729)*10 = 3.51；extra=3.51 > 0.005 → top=3.51
    expect(floor.top, closeTo(3.51, 1e-6));
    expect(floor.bottom, 0);
  });

  test(
    'measureTextBand：firstTop/lastBottom 含 bandBottomInset；bandFits 用 clientHeight',
    () {
      final g = layoutRetainNode(
        bbox: const <double>[0, 0, 200, 20],
        fontSize: 10,
        lineHeightRatio: 1.12,
        formulas: <String>[r'x^2'],
        paragraphs: const <RetainParagraphSpec>[
          RetainParagraphSpec(
            lines: <RetainLineInput>[RetainLineInput(width: 50, text: '中文')],
          ),
        ],
      );
      expect(g.insets.top, closeTo(0.7, 1e-6));
      expect(g.bandBottomInset, closeTo(1.8, 1e-6));
      final m = measureRetainTextBand(g);
      // band.top - box.top = insets.top = 0.7；lastBottom = 0.7 + 7.29 + 1.8
      expect(m.firstTop, closeTo(0.7, 1e-6));
      expect(m.lastBottom, closeTo(0.7 + 7.29 + 1.8, 1e-6));
      expect(m.hasText, isTrue);
      expect(retainBandFits(g), isTrue);
    },
  );
  test('visual：文本节点为空；isOpaque 才 [box]；barrier = text+visual 空才 box', () {
    final t = layoutRetainNode(
      bbox: const <double>[0, 0, 200, 100],
      fontSize: 10,
      lineHeightRatio: 1.12,
      paragraphs: const <RetainParagraphSpec>[
        RetainParagraphSpec(
          lines: <RetainLineInput>[RetainLineInput(width: 50, text: '中文')],
        ),
      ],
    );
    expect(t.visual, isEmpty);
    expect(retainRenderedContentRects(t), t.text);
    final o = layoutRetainNode(
      bbox: const <double>[0, 0, 200, 100],
      isOpaque: true,
      fontSize: 10,
      lineHeightRatio: 1.12,
      paragraphs: const <RetainParagraphSpec>[],
    );
    expect(o.visual, hasLength(1));
    expect(retainRenderedContentRects(o).single.left, 0);
  });

  test('available 扣缩进：首行缩进 20、内容宽 200、justified → 行宽 180', () {
    final g = layoutRetainNode(
      bbox: const <double>[0, 0, 200, 100],
      fontSize: 10,
      lineHeightRatio: 1.12,
      paragraphs: const <RetainParagraphSpec>[
        RetainParagraphSpec(
          firstLineIndent: 20,
          lines: <RetainLineInput>[
            RetainLineInput(width: 50, text: '中文', justified: true),
          ],
        ),
      ],
    );
    expect(g.lines.single.x, closeTo(20, 1e-6));
    expect(g.lines.single.width, closeTo(180, 1e-6));
  });

  test('inkAscent 自动：含重音大写 + retainInkFloor 2 → top=4.51', () {
    final g = layoutRetainNode(
      bbox: const <double>[0, 0, 200, 100],
      fontSize: 10,
      lineHeightRatio: 1.12,
      retainInkFloor: 2,
      paragraphs: const <RetainParagraphSpec>[
        RetainParagraphSpec(
          lines: <RetainLineInput>[RetainLineInput(width: 50, text: 'À')],
        ),
      ],
    );
    expect(g.insets.top, closeTo(4.51, 1e-6));
  });

  test('空行/零宽行：不产生 text/band rect，hasText=false', () {
    final g = layoutRetainNode(
      bbox: const <double>[0, 0, 200, 100],
      fontSize: 10,
      lineHeightRatio: 1.12,
      paragraphs: const <RetainParagraphSpec>[
        RetainParagraphSpec(
          lines: <RetainLineInput>[RetainLineInput(width: 0, text: '')],
        ),
      ],
    );
    expect(g.text, isEmpty);
    expect(g.band, isEmpty);
    expect(measureRetainTextBand(g).hasText, isFalse);
    expect(retainBandFits(g), isTrue);
  });
}
