// retain_line_geometry.dart —— 移植 retain-pdf fit-model「retain」行模型的逐行双几何：
// 每行按该行文本/行内 box/metrics 重算 above/below/edgeTop/edgeBottom 与 baseline 递推。
// 依据 line-models/retain.js:81-97（见 RetainPDF 研究窗口验收 B1/B「必修」）。
library;

import 'dart:math' as math;

/// 字体度量（retain 默认 Source Han Serif：asc .88 / desc .12 / cap .729）。
class RetainFontMetrics {
  const RetainFontMetrics({
    this.ascent = 0.88,
    this.descent = 0.12,
    this.capHeight = 0.729,
  });
  final double ascent;
  final double descent;
  final double capHeight;
}

/// 一行文本的 ink 边界（em 单位，乘 fontSize 得 pt）。
class RetainInkExtents {
  const RetainInkExtents(this.ascent, this.descent);
  final double ascent;
  final double descent;
}

const int _accentUpper1 = 0xC0, _accentUpper2 = 0xDE; // À-Þ
const int _accentUpper3 = 0x100, _accentUpper4 = 0x17F; // Ā-ſ
const int _accentUpper5 = 0x1E00,
    _accentUpper6 = 0x1EFF; // Ḁ-ỿ（原库 \u1E00-\u1EFF）
const String _cjkPunctForInk = '，。、；：？！（）《》〈〉「」『』【】〖〗〔〕“”‘’…—';

bool _isAccentUpper(int c) =>
    (c >= _accentUpper1 && c <= _accentUpper2) ||
    (c >= _accentUpper3 && c <= _accentUpper4) ||
    (c >= _accentUpper5 && c <= _accentUpper6);

bool _isLatinLikeForInk(int c) =>
    (c >= 0x41 && c <= 0x5a) ||
    (c >= 0x61 && c <= 0x7a) ||
    (c >= 0x30 && c <= 0x39) ||
    '()[]{}'.contains(String.fromCharCode(c)) ||
    c == 0x2f ||
    c == 0x5c ||
    c == 0x7c ||
    c == 0x2c ||
    c == 0x3b ||
    c == 0x5f ||
    c == 0x40 ||
    c == 0x24 ||
    c == 0xa7 ||
    c == 0xb5 ||
    c == 0xdf ||
    c == 0xfe ||
    (c >= 0x0370 && c <= 0x03ff) ||
    (c >= 0x0400 && c <= 0x04ff);

/// retain 默认 inkExtents（sourceHanSerifInk，constants.js:58-65）。
RetainInkExtents sourceHanSerifInkExtents(String text) {
  var ascent = 0.88;
  var descent = 0.12;
  var hasLatin = false;
  var hasCjkPunct = false;
  for (final c in text.runes) {
    if (_isAccentUpper(c)) ascent = 0.98;
    if (_isLatinLikeForInk(c)) hasLatin = true;
    if (_cjkPunctForInk.contains(String.fromCharCode(c))) hasCjkPunct = true;
  }
  if (hasLatin) {
    descent = 0.28;
  } else if (hasCjkPunct) {
    descent = 0.20;
  }
  return RetainInkExtents(ascent, descent);
}

bool _hasVisibleText(String t) =>
    t.replaceAll(RegExp(r'[\s\u2028\uFFFC]'), '').isNotEmpty;

/// 断行层给的一行：自然宽 pt；justified 时实际占宽抹平到 available。
/// [ascent]/[descent] 来自 measurer 的行盒（pt，0 = 无行内盒）；[x] 逐行（缩进/居中）。
class RetainLineInput {
  const RetainLineInput({
    required this.width,
    this.text = '',
    this.x = 0,
    this.available = double.infinity,
    this.justified = false,
    this.forced = false,
    this.ascent = 0,
    this.descent = 0,
  });
  final double width;
  final String text;
  final double x;
  final double available;
  final bool justified;
  final bool forced;
  final double ascent;
  final double descent;
}

/// 一行的垂直几何（原点 = 块顶，y 向下，pt）。
class RetainLineGeometry {
  const RetainLineGeometry({
    required this.x,
    required this.top,
    required this.baseline,
    required this.width,
    required this.glyphTop,
    required this.glyphBottom,
    required this.fitTop,
    required this.fitBottom,
    required this.justified,
    required this.forced,
  });
  final double x;
  final double top;
  final double baseline;
  final double width;
  final double glyphTop;
  final double glyphBottom;
  final double fitTop;
  final double fitBottom;
  final bool justified;
  final bool forced;
}

/// 一段的几何：行列表 + 高度 + 行距 leading + 段间距 between。
class RetainParagraphGeometry {
  const RetainParagraphGeometry({
    required this.lines,
    required this.height,
    required this.leading,
    required this.between,
    required this.fontSize,
  });
  final List<RetainLineGeometry> lines;
  final double height;
  final double leading;
  final double between;
  final double fontSize;

  /// 简化版（单行/单调 fitBottom 时等价）；node 级请用 measureTextBand（下一块）。
  bool bandFits(double boxHeight) =>
      lines.isEmpty || lines.last.fitBottom <= boxHeight + 1e-6;
}

/// retain line model 的逐行几何：每行重算 above/below/edgeTop/edgeBottom，
/// baseline = max(prev.baseline+prev.edgeBottom+leading+edgeTop, prev.baseline+prev.below+above)。
RetainParagraphGeometry layoutRetainParagraph({
  required List<RetainLineInput> lines,
  required double fontSize,
  required double lineHeightRatio,
  RetainFontMetrics metrics = const RetainFontMetrics(),
  double gapEm = 0.16,
}) {
  final double capPx = metrics.capHeight * fontSize;
  final double leading = math.max(
    0.0,
    (lineHeightRatio - metrics.capHeight) * fontSize,
  );
  final double paragraphLeading = math.max(
    0.0,
    (lineHeightRatio - 0.729) * fontSize,
  );
  final double textAscent = metrics.ascent * fontSize;
  final double textDescent = metrics.descent * fontSize;
  final out = <RetainLineGeometry>[];
  double? prevBaseline;
  double? prevEdgeBottom;
  double? prevBelow;
  for (final l in lines) {
    final double boxAbove = l.ascent > textAscent + 1e-6 ? l.ascent : 0.0;
    final double boxBelow = l.descent > textDescent + 1e-6 ? l.descent : 0.0;
    final RetainInkExtents ink = _hasVisibleText(l.text)
        ? sourceHanSerifInkExtents(l.text)
        : const RetainInkExtents(0, 0);
    final double above = math.max(ink.ascent * fontSize, boxAbove);
    final double below = math.max(ink.descent * fontSize, boxBelow);
    final double edgeTop = math.max(capPx, boxAbove);
    final double edgeBottom = math.max(0.0, boxBelow);
    final double baseline;
    if (prevBaseline == null) {
      baseline = edgeTop;
    } else {
      final double step = prevBaseline + prevEdgeBottom! + leading + edgeTop;
      final double inkMin = prevBaseline + prevBelow! + above;
      baseline = math.max(step, inkMin);
    }
    final double paintedWidth = l.justified && l.available.isFinite
        ? math.max(l.width, l.available)
        : l.width;
    out.add(
      RetainLineGeometry(
        x: l.x,
        top: baseline - edgeTop,
        baseline: baseline,
        width: paintedWidth,
        glyphTop: baseline - above,
        glyphBottom: baseline + below,
        fitTop: baseline - edgeTop,
        fitBottom: baseline + edgeBottom,
        justified: l.justified,
        forced: l.forced,
      ),
    );
    prevBaseline = baseline;
    prevEdgeBottom = edgeBottom;
    prevBelow = below;
  }
  final double height = out.isEmpty ? 0 : out.last.fitBottom;
  return RetainParagraphGeometry(
    lines: out,
    height: height,
    leading: leading,
    between: paragraphLeading + gapEm * fontSize,
    fontSize: fontSize,
  );
}
