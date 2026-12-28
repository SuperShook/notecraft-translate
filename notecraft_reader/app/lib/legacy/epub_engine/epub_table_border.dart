// CSS 2.2 table border conflict resolution (collapsed-border model).
// Pure value logic; geometry and painting stay in epub_layout.dart.

import 'epub_css.dart';

/// One candidate border on a grid boundary. A candidate is either a cell edge
/// or the table element's own outer edge.
class TableBorderCandidate {
  const TableBorderCandidate({
    required this.widthPt,
    required this.style,
    required this.colorArgb,
    required this.isCell,
  });

  final double widthPt;
  final String style;
  final int colorArgb;
  final bool isCell;

  bool get hidden => style == 'hidden';

  TableBorderCandidate withColor(int argb) => TableBorderCandidate(
    widthPt: widthPt,
    style: style,
    colorArgb: argb,
    isCell: isCell,
  );
}

double _borderWidthPt(String? raw, double em) {
  if (raw == null) return 2.25; // medium = 3 CSS px
  final String s = raw.trim().toLowerCase();
  if (s == 'thin') return 0.75;
  if (s == 'medium') return 2.25;
  if (s == 'thick') return 3.75;
  final RegExpMatch? m = RegExp(
    r'^([0-9.]+)\s*(px|pt|em|rem)?$',
  ).firstMatch(s);
  if (m == null) return 0;
  final double? n = double.tryParse(m.group(1)!);
  if (n == null || n <= 0) return 0;
  switch (m.group(2) ?? 'px') {
    case 'pt':
      return n;
    case 'px':
      return n * 0.75;
    case 'em':
    case 'rem':
      return n * em;
    default:
      return 0;
  }
}

/// Convert one declared CSS border side into a candidate. In CSS the initial
/// border-style is `none`, so a width/colour alone does not draw a border.
/// A visible style without an explicit width uses `medium`.
TableBorderCandidate? tableBorderCandidateFromCss(
  CssBorderSide? side,
  double fontSize, {
  required int fallbackColorArgb,
  required bool isCell,
}) {
  if (side == null) return null;
  final String style = (side.style ?? 'none').trim().toLowerCase();
  if (style == 'none' || style.isEmpty) return null;
  final double width = _borderWidthPt(side.width, fontSize);
  if (width <= 0) return null;
  return TableBorderCandidate(
    widthPt: width,
    style: style,
    colorArgb: side.colorArgb ?? fallbackColorArgb,
    isCell: isCell,
  );
}

int _stylePriority(String style) {
  switch (style) {
    case 'double':
      return 8;
    case 'solid':
      return 7;
    case 'dashed':
      return 6;
    case 'dotted':
      return 5;
    case 'ridge':
      return 4;
    case 'outset':
      return 3;
    case 'groove':
      return 2;
    case 'inset':
      return 1;
    default:
      return 0;
  }
}

/// CSS 2.2 §17.6.2.1 collapsed-border precedence:
/// hidden wins outright; then wider border; then style priority; then cell
/// over table. Equal candidates keep the first supplied (so caller can assign
/// deterministic ownership: lower/right cells own shared boundaries on ties).
TableBorderCandidate? resolveTableBorderConflict(
  Iterable<TableBorderCandidate?> candidates,
) {
  TableBorderCandidate? best;
  for (final TableBorderCandidate? c in candidates) {
    if (c == null) continue;
    if (c.hidden) return c;
    if (best == null) {
      best = c;
      continue;
    }
    if (c.widthPt > best.widthPt) {
      best = c;
      continue;
    }
    if (c.widthPt < best.widthPt) continue;
    final int a = _stylePriority(c.style);
    final int b = _stylePriority(best.style);
    if (a > b) {
      best = c;
    } else if (a == b && c.isCell && !best.isCell) {
      best = c;
    }
  }
  return best;
}

/// Paintable style used by the canvas layer. Recognized styles keep their own
/// painter (including CSS2 3D inset/outset/groove/ridge, drawn by
/// paintBlockBorderSides); unknown/unsupported values conservatively fall back
/// to solid as with ordinary block borders. Conflict precedence lives in
/// [_stylePriority] and is independent of this paint fallback.
String tableBorderPaintStyle(String style) {
  const Set<String> supported = <String>{
    'double',
    'dashed',
    'dotted',
    'inset',
    'outset',
    'groove',
    'ridge',
  };
  return supported.contains(style) ? style : 'solid';
}
