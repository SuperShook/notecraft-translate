// retain_geometry.dart —— node 级 geometry 装配（retain_geometry 契约）：
// box/width、stream 2/4 padding、多段装配、contentInsets（formulaInsets + retainLift + retainInkFloor）、
// 逐行 x（firstLineIndent/hangingIndent）、node 级 measureTextBand（firstTop/lastBottom/bandBottomInset）。
// 依据 RetainPDF-fit-model-Dart移植清单.md 与验收窗口第 4 节门槛。
library;

import 'dart:math' as math;

import 'retain_line_geometry.dart';

class RetainRect {
  const RetainRect(this.left, this.top, this.right, this.bottom);
  final double left, top, right, bottom;
  double get width => right - left;
  double get height => bottom - top;
}

class RetainInsets {
  const RetainInsets(this.top, this.bottom);
  final double top;
  final double bottom;
}

class RetainNodeGeometry {
  RetainNodeGeometry({
    required this.box,
    required this.clientHeight,
    required this.contentHeight,
    required this.scrollHeight,
    required this.lines,
    required this.text,
    required this.band,
    required this.visual,
    required this.bandBottomInset,
    required this.insets,
  });
  final RetainRect box;
  final double clientHeight;
  final double contentHeight;
  final double scrollHeight;
  final List<RetainLineGeometry> lines;
  final List<RetainRect> text;
  final List<RetainRect> band;
  final List<RetainRect> visual;
  final double bandBottomInset;
  final RetainInsets insets;
}

/// retain 缩进（geometry.js:186-199）。
({double firstLineIndent, double hangingIndent}) retainIndents({
  required double fontSize,
  bool refs = false,
  bool singleNowrap = false,
  double indent = 0,
  double indentEm = 0,
  double hangEm = 0,
}) {
  final double firstLineIndent = (refs || singleNowrap || hangEm > 0)
      ? 0.0
      : (indentEm > 0 ? indentEm * fontSize : math.max(0.0, indent));
  final double hangingIndent = refs
      ? 1.1 * fontSize
      : (singleNowrap ? 0.0 : hangEm * fontSize);
  return (firstLineIndent: firstLineIndent, hangingIndent: hangingIndent);
}

bool mathFormulaDeep(String tex) => RegExp(
  r'[_^]|\\(?:frac|dfrac|tfrac|sqrt|sum|prod|int|iint|iiint|lim|underset|overset|substack)\b',
).hasMatch(tex);

double _round2(double v) => (v * 100).roundToDouble() / 100;

/// formulaInsets（typography-retain.js:478-496）。
RetainInsets formulaInsets({
  required double fontSize,
  required double boxHeight,
  required List<String> formulas,
}) {
  if (fontSize <= 0 || boxHeight <= 8 || formulas.isEmpty) {
    return const RetainInsets(0, 0);
  }
  final bool deep = formulas.any(mathFormulaDeep);
  var top = (fontSize * (deep ? 0.07 : 0.045)).clamp(0.25, 1.15).toDouble();
  var bottom = (fontSize * (deep ? 0.18 : 0.11)).clamp(0.55, 2.6).toDouble();
  final double cap = math.min(boxHeight * 0.18, math.max(0.0, boxHeight - 8));
  if (top + bottom > cap) {
    final double s = cap / (top + bottom);
    top *= s;
    bottom *= s;
  }
  return RetainInsets(_round2(top), _round2(bottom));
}

/// contentInsets（retain.js:129-155）：formulaInsets → retainLift 减 top →
/// retainInkFloor（needed = floor + (ascent-0.729)*fs，extra ≤ boxH*.4，> top+0.005 才顶替）。
RetainInsets retainContentInsets({
  required double fontSize,
  required double boxHeight,
  List<String> formulas = const <String>[],
  double retainLift = 0,
  double? retainInkFloor,
  double inkAscent = 0,
}) {
  RetainInsets insets = formulaInsets(
    fontSize: fontSize,
    boxHeight: boxHeight,
    formulas: formulas,
  );
  if (retainLift.isFinite && retainLift > 0) {
    insets = RetainInsets(insets.top - retainLift, insets.bottom);
  }
  if (retainInkFloor != null && retainInkFloor.isFinite) {
    final double needed = retainInkFloor + (inkAscent - 0.729) * fontSize;
    final double extra = math.min(
      math.max(0.0, needed),
      math.max(0.0, boxHeight) * 0.4,
    );
    if (extra > insets.top + 0.005) {
      insets = RetainInsets(extra, insets.bottom);
    }
  }
  return insets;
}

/// 一段的输入：已由断行层折好的行（每行自然宽/文本/justified/forced）与缩进。
class RetainParagraphSpec {
  const RetainParagraphSpec({
    required this.lines,
    this.firstLineIndent = 0,
    this.hangingIndent = 0,
  });
  final List<RetainLineInput> lines;
  final double firstLineIndent;
  final double hangingIndent;
}

/// node 级装配：给定块 bbox、是否 stream、段列表、公式列表、lift/floor。
RetainNodeGeometry layoutRetainNode({
  required List<double> bbox, // [left, top, right, bottom]
  bool isStream = false,
  double? styleWidth,
  required double fontSize,
  required double lineHeightRatio,
  RetainFontMetrics metrics = const RetainFontMetrics(),
  required List<RetainParagraphSpec> paragraphs,
  List<String> formulas = const <String>[],
  double gapEm = 0.16,
  double retainLift = 0,
  double? retainInkFloor,
  bool isOpaque = false,
  double? inkAscent,
}) {
  // retainInkFloor 的 inkAscent：原库用该 node 所有段文本 join 后 inkExtents 的 ascent。
  final String joinedText = paragraphs
      .expand(
        (RetainParagraphSpec p) => p.lines.map((RetainLineInput l) => l.text),
      )
      .join();
  final double autoInkAscent = joinedText.isEmpty
      ? 0.0
      : sourceHanSerifInkExtents(joinedText).ascent;
  final double left = bbox[0], top = bbox[1];
  final double right = left + (styleWidth ?? math.max(0.1, bbox[2] - left));
  final double bottom = top + math.max(0.1, bbox[3] - top);
  final double contentLeft = isStream ? left + 2 : left;
  final double contentRight = isStream ? right - 4 : right;
  final double width = math.max(0.1, contentRight - contentLeft);
  final RetainRect box = RetainRect(left, top, right, bottom);
  final double clientHeight = bottom - top;
  final RetainInsets insets = retainContentInsets(
    fontSize: fontSize,
    boxHeight: clientHeight,
    formulas: formulas,
    retainLift: retainLift,
    retainInkFloor: retainInkFloor,
    inkAscent: inkAscent ?? autoInkAscent,
  );
  double y = insets.top;
  final allLines = <RetainLineGeometry>[];
  for (var pi = 0; pi < paragraphs.length; pi++) {
    final RetainParagraphSpec ps = paragraphs[pi];
    final List<double> xs = <double>[];
    final List<double> avails = <double>[];
    for (var i = 0; i < ps.lines.length; i++) {
      final double inset = i == 0 ? ps.firstLineIndent : ps.hangingIndent;
      xs.add(contentLeft + inset);
      // 可用宽 = 内容宽 - 本行缩进（measurer.js:131-132）；paintedWidth 的 justify 用。
      avails.add(math.max(0.0, width - inset));
    }
    final RetainParagraphGeometry pg = layoutRetainParagraph(
      lines: <RetainLineInput>[
        for (var i = 0; i < ps.lines.length; i++)
          RetainLineInput(
            width: ps
                .lines[i]
                .width, // 不 clamp：overfull 自然宽交给 collision/final-audit
            text: ps.lines[i].text,
            x: xs[i],
            available: avails[i],
            justified: ps.lines[i].justified,
            forced: ps.lines[i].forced,
            ascent: ps.lines[i].ascent,
            descent: ps.lines[i].descent,
          ),
      ],
      fontSize: fontSize,
      lineHeightRatio: lineHeightRatio,
      metrics: metrics,
      gapEm: gapEm,
    );
    for (final RetainLineGeometry l in pg.lines) {
      allLines.add(
        RetainLineGeometry(
          x: l.x,
          top: l.top + top + y,
          baseline: l.baseline + top + y,
          width: l.width,
          glyphTop: l.glyphTop + top + y,
          glyphBottom: l.glyphBottom + top + y,
          fitTop: l.fitTop + top + y,
          fitBottom: l.fitBottom + top + y,
          justified: l.justified,
          forced: l.forced,
        ),
      );
    }
    y += pg.height;
    if (pi < paragraphs.length - 1) y += pg.between;
  }
  final double contentHeight = y;
  final double scrollHeight = math.max(clientHeight, contentHeight);
  // geometry.js:118-124：text 需 width>.5 且 glyph 高>.5；空行/零宽行不建 band。
  final textRects = <RetainRect>[
    for (final l in allLines)
      if (l.width > 0.5 && l.glyphBottom - l.glyphTop > 0.5)
        RetainRect(l.x, l.glyphTop, l.x + l.width, l.glyphBottom),
  ];
  // 原库：line.end > line.start || line.width > .5 才进 band；这里以 width>.5 近似（无 start/end）。
  final bandRects = <RetainRect>[
    for (final l in allLines)
      if (l.width > 0.5) RetainRect(l.x, l.fitTop, l.x + l.width, l.fitBottom),
  ];
  return RetainNodeGeometry(
    box: box,
    clientHeight: clientHeight,
    contentHeight: contentHeight,
    scrollHeight: scrollHeight,
    lines: allLines,
    text: textRects,
    band: bandRects,
    visual: isOpaque ? <RetainRect>[box] : const <RetainRect>[],
    bandBottomInset: insets.bottom,
    insets: insets,
  );
}

/// barrier 取值（geometry.js:344-348）：text + visual，空才退回 [box]。
List<RetainRect> retainRenderedContentRects(RetainNodeGeometry g) {
  final all = <RetainRect>[...g.text, ...g.visual];
  return all.isEmpty ? <RetainRect>[g.box] : all;
}

/// node 级 measureTextBand：firstTop / lastBottom（含 bandBottomInset）/ hasText / bandFits。
class RetainTextBandMetrics {
  const RetainTextBandMetrics({
    required this.firstTop,
    required this.lastBottom,
    required this.hasText,
  });
  final double firstTop;
  final double lastBottom;
  final bool hasText;
}

RetainTextBandMetrics measureRetainTextBand(RetainNodeGeometry g) {
  if (g.band.isEmpty) {
    return const RetainTextBandMetrics(
      firstTop: 0,
      lastBottom: 0,
      hasText: false,
    );
  }
  double firstTop = double.infinity;
  double lastBottom = -double.infinity;
  for (final RetainRect r in g.band) {
    firstTop = math.min(firstTop, r.top - g.box.top);
    lastBottom = math.max(lastBottom, r.bottom - g.box.top + g.bandBottomInset);
  }
  return RetainTextBandMetrics(
    firstTop: firstTop,
    lastBottom: lastBottom,
    hasText: true,
  );
}

/// bandFits(node) = !hasText || lastBottom <= clientHeight + 1e-6。
bool retainBandFits(RetainNodeGeometry g) {
  final RetainTextBandMetrics m = measureRetainTextBand(g);
  return !m.hasText || m.lastBottom <= g.clientHeight + 1e-6;
}
