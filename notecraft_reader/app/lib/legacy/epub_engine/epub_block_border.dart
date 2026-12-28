// Notecraft · EPUB 块边框的纯绘制：按 CSS 盒模型把一段边框画到给定矩形里
//
// 为什么单独一个文件、而且只认 dart:ui：边框的几何有三处最容易出错，而且错
// 了都"看起来只是细了一点"，截图里发现不了：
//
//   1) 描边的位置。Canvas 的 stroke 以路径为中心向两侧各扩 width/2，直接拿
//      rect 画会把外侧 width/2 伸到盒子外面，压在相邻块上（表格拼线时会叠成
//      两倍粗）。所以路径先内缩 width/2，描边整个落在 rect 内部。
//   2) 虚线/点线必须分段。Path 一条路径只画一条线，dash 只能靠
//      computeMetrics().extractPath() 逐段取出来后分别画。
//   3) double 是两条线，不是一条粗线。CSS 的 double 有中间的空隙，画成
//      单条 width 会被看成 solid。
//
// 这一层不读文件、不碰 DOM、不查样式表：样式字符串由调用方算好再递进来。
// 好处是它可以被 RecordingCanvas 直接钉住（见 test/epub_block_border_test.dart）。

import 'dart:ui';

/// 按 CSS 盒模型在 [rect] 内画一圈边框。
///
/// - [style] 为 `none` / `hidden`（大小写、首尾空白不敏感）或 [width] <= 0 时
///   一个绘制指令都不发 —— 这是判据，不是优化：`border-style: none` 的块上
///   画一条看不见的线会把相邻块的描边叠粗。
/// - `solid`：圆角用 `drawRRect`，[radius] <= 0 用 `drawRect`。
/// - `dashed` / `dotted`：按 [dashLength] / [gapLength] 分段，每段一次 `drawPath`。
/// - `double`：两条同心细线（各占 width/3，中间留 width/3 空隙）。
/// - `inset` / `outset`：CSS2 2.5D 明暗边（inset 上/左深、下/右浅；outset 相反），
///   用四条斜接梯形填满整圈宽度，不叠画独立矩形。
/// - `groove` / `ridge`：外圈 + 内圈各半宽的双环斜接梯形，明暗互为表里
///   （groove 外圈上/左深、下/右浅，内圈相反；ridge 相反）。明暗由作者
///   border-color 向黑/白确定性地混合 35% 得到、保留 alpha；CSS 未规定具体
///   色数，这是与浏览器近似（同色系）的实现选择。
/// - 3D 四式（inset/outset/groove/ridge）忽略 [radius]，以直角斜接绘制；
///   其余样式保持原有圆角行为。纯色边不改变布局几何。
/// - 描边不吃掉外侧像素：原有 solid/dashed/dotted/double 路径先内缩 width/2；
///   3D 梯形只覆盖 [rect] 内的边框带，绝不溢出外侧。
void paintBlockBorder({
  required Canvas canvas,
  required Rect rect,
  required String style,
  required double width,
  required Color color,
  required double radius,
  double dashLength = 4,
  double gapLength = 3,
}) {
  final normalized = style.trim().toLowerCase();
  if (normalized == 'none' || normalized == 'hidden') return;
  if (width <= 0) return;
  if (rect.width <= 0 || rect.height <= 0) return;

  switch (normalized) {
    case 'dashed':
    case 'dotted':
      _paintSegmented(
        canvas: canvas,
        rect: rect,
        width: width,
        color: color,
        radius: radius,
        dashLength: normalized == 'dotted' ? width : dashLength,
        gapLength: gapLength,
        roundCaps: normalized == 'dotted',
      );
    case 'double':
      // 三条等分的竖带：line / gap / line，各自居中在内缩 w/6 与 5w/6 处。
      final line = width / 3;
      _paintSolidRing(canvas, _inset(rect, width / 6), line, color, radius, width / 6);
      _paintSolidRing(canvas, _inset(rect, width * 5 / 6), line, color, radius, width * 5 / 6);
    case 'inset':
    case 'outset':
    case 'groove':
    case 'ridge':
      _paintBevelRing(canvas, rect, normalized, width, color);
    default:
      // solid，以及任何我们不认识的 style（浏览器对未知值是忽略 border 宽度，
      // 但这里宁可画成 solid：宁可粗一点，也不要在表格里丢掉整条线）。
      _paintSolidRing(canvas, _inset(rect, width / 2), width, color, radius, width / 2);
  }
}

/// Paint-time value for one independently styled border edge.
class BlockBorderSide {
  const BlockBorderSide({
    required this.width,
    required this.style,
    required this.color,
  });
  final double width;
  final String style;
  final Color color;
}

/// Draw any subset of the four edges. Unlike [paintBlockBorder] the sides can
/// carry different widths/styles/colours (e.g. only a left accent bar).
/// Uniform rounded borders still use [paintBlockBorder]; this path is for
/// independently styled sides and draws square corners.
void paintBlockBorderSides({
  required Canvas canvas,
  required Rect rect,
  BlockBorderSide? top,
  BlockBorderSide? right,
  BlockBorderSide? bottom,
  BlockBorderSide? left,
  double dashLength = 4,
  double gapLength = 3,
}) {
  if (rect.width <= 0 || rect.height <= 0) return;
  final List<(String, BlockBorderSide?)> edges = <(String, BlockBorderSide?)>[
    ('top', top), ('right', right), ('bottom', bottom), ('left', left),
  ];
  for (final (String edge, BlockBorderSide? raw) in edges) {
    if (raw == null || raw.width <= 0) continue;
    final String style = raw.style.trim().toLowerCase();
    if (style == 'none' || style == 'hidden') continue;
    if (style == 'inset' || style == 'outset') {
      final Rect? area = _sideArea(rect, edge, raw.width);
      if (area != null) {
        _fill(canvas, area, _border3DColor(raw.color, style, edge, outer: true));
      }
    } else if (style == 'groove' || style == 'ridge') {
      _paintBevelEdge(canvas, rect, edge, style, raw.width, raw.color);
    } else if (style == 'double') {
      _paintDoubleEdge(canvas, rect, edge, raw.width, raw.color);
    } else if (style == 'dashed' || style == 'dotted') {
      _paintSegmentedEdge(
        canvas: canvas,
        rect: rect,
        edge: edge,
        width: raw.width,
        color: raw.color,
        dash: style == 'dotted' ? raw.width : dashLength,
        gap: gapLength,
        roundCaps: style == 'dotted',
      );
    } else {
      final Rect? area = _sideArea(rect, edge, raw.width);
      if (area == null) continue;
      canvas.drawRect(
        area,
        Paint()
          ..style = PaintingStyle.fill
          ..color = raw.color,
      );
    }
  }
}

Rect? _sideArea(Rect rect, String edge, double width) {
  final double w = width.clamp(0.0, rect.width);
  final double h = width.clamp(0.0, rect.height);
  switch (edge) {
    case 'top':
      return Rect.fromLTRB(rect.left, rect.top, rect.right, rect.top + h);
    case 'bottom':
      return Rect.fromLTRB(rect.left, rect.bottom - h, rect.right, rect.bottom);
    case 'left':
      return Rect.fromLTRB(rect.left, rect.top, rect.left + w, rect.bottom);
    case 'right':
      return Rect.fromLTRB(rect.right - w, rect.top, rect.right, rect.bottom);
  }
  return null;
}

void _paintDoubleEdge(
  Canvas canvas,
  Rect rect,
  String edge,
  double width,
  Color color,
) {
  final double line = width / 3;
  if (line <= 0) return;
  final Paint paint = Paint()
    ..style = PaintingStyle.fill
    ..color = color;
  // Outer line hugs the border box; inner line is separated by one line width.
  for (final bool outer in <bool>[true, false]) {
    final double offset = outer ? 0 : 2 * line;
    Rect? r;
    switch (edge) {
      case 'top':
        final double y0 = rect.top + offset;
        if (y0 >= rect.bottom) continue;
        final double y1 = y0 + line < rect.bottom ? y0 + line : rect.bottom;
        r = Rect.fromLTRB(rect.left, y0, rect.right, y1);
      case 'bottom':
        final double y1 = rect.bottom - offset;
        if (y1 <= rect.top) continue;
        final double y0 = y1 - line > rect.top ? y1 - line : rect.top;
        r = Rect.fromLTRB(rect.left, y0, rect.right, y1);
      case 'left':
        final double x0 = rect.left + offset;
        if (x0 >= rect.right) continue;
        final double x1 = x0 + line < rect.right ? x0 + line : rect.right;
        r = Rect.fromLTRB(x0, rect.top, x1, rect.bottom);
      case 'right':
        final double x1 = rect.right - offset;
        if (x1 <= rect.left) continue;
        final double x0 = x1 - line > rect.left ? x1 - line : rect.left;
        r = Rect.fromLTRB(x0, rect.top, x1, rect.bottom);
    }
    if (r != null) canvas.drawRect(r, paint);
  }
}

void _paintSegmentedEdge({
  required Canvas canvas,
  required Rect rect,
  required String edge,
  required double width,
  required Color color,
  required double dash,
  required double gap,
  required bool roundCaps,
}) {
  final double inset = width / 2;
  final Path path = Path();
  switch (edge) {
    case 'top':
      path.moveTo(rect.left + inset, rect.top + inset);
      path.lineTo(rect.right - inset, rect.top + inset);
    case 'bottom':
      path.moveTo(rect.left + inset, rect.bottom - inset);
      path.lineTo(rect.right - inset, rect.bottom - inset);
    case 'left':
      path.moveTo(rect.left + inset, rect.top + inset);
      path.lineTo(rect.left + inset, rect.bottom - inset);
    case 'right':
      path.moveTo(rect.right - inset, rect.top + inset);
      path.lineTo(rect.right - inset, rect.bottom - inset);
  }
  final Paint paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..color = color
    ..strokeCap = roundCaps ? StrokeCap.round : StrokeCap.butt;
  final double stepDash = dash > 0 ? dash : width;
  final double stepGap = gap > 0 ? gap : width;
  for (final metric in path.computeMetrics()) {
    var start = 0.0;
    while (start < metric.length) {
      final double end = start + stepDash < metric.length ? start + stepDash : metric.length;
      canvas.drawPath(metric.extractPath(start, end, startWithMoveTo: true), paint);
      start = end + stepGap;
    }
  }
}

/// 一条实心描边环。[inset] 是路径相对 [box] 内缩的距离，用来把描边整个收在
/// 盒子内侧（保证描边不吃掉外侧像素），同时同步缩小圆角。
void _paintSolidRing(
  Canvas canvas,
  Rect box,
  double strokeWidth,
  Color color,
  double radius,
  double inset,
) {
  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = strokeWidth
    ..color = color;
  final r = _clampedRadius(box, radius - inset);
  if (r <= 0) {
    canvas.drawRect(box, paint);
  } else {
    canvas.drawRRect(RRect.fromRectAndRadius(box, Radius.circular(r)), paint);
  }
}

/// 虚线 / 点线：沿内缩后的圆角矩形周长逐段取路径，每段一次 drawPath。
void _paintSegmented({
  required Canvas canvas,
  required Rect rect,
  required double width,
  required Color color,
  required double radius,
  required double dashLength,
  required double gapLength,
  required bool roundCaps,
}) {
  final box = _inset(rect, width / 2);
  final perimeter = Path();
  final r = _clampedRadius(box, radius - width / 2);
  if (r <= 0) {
    perimeter.addRect(box);
  } else {
    perimeter.addRRect(RRect.fromRectAndRadius(box, Radius.circular(r)));
  }

  final dash = dashLength > 0 ? dashLength : width;
  final gap = gapLength > 0 ? gapLength : width;
  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..color = color
    ..strokeCap = roundCaps ? StrokeCap.round : StrokeCap.butt;

  for (final metric in perimeter.computeMetrics()) {
    var start = 0.0;
    while (start < metric.length) {
      final end = start + dash < metric.length ? start + dash : metric.length;
      canvas.drawPath(metric.extractPath(start, end, startWithMoveTo: true), paint);
      start = end + gap;
    }
  }
}

// ── CSS2 3D border styles (inset/outset/groove/ridge) ────────────────────
//
// CSS 2.2 describes the appearances but deliberately leaves the exact colour
// adjustment to the UA. We choose a deterministic 35% blend of the author
// border-color toward white (light) or black (dark), preserving alpha. This is
// an approximation of classic browser bevels, not a palette mandated by spec.

const double _kBevelShade = 0.35;

Color _shadeBevel(Color base, {required bool light}) {
  final int argb = base.toARGB32();
  final int a = (argb >> 24) & 0xFF;
  int channel(int shift) {
    final int v = (argb >> shift) & 0xFF;
    final double mixed = light
        ? v + (255 - v) * _kBevelShade
        : v * (1 - _kBevelShade);
    return mixed.round().clamp(0, 255);
  }
  return Color((a << 24) | (channel(16) << 16) | (channel(8) << 8) | channel(0));
}

/// Top/left are the "top-left" edges for 3D lighting; bottom/right opposite.
bool _isTopLeftEdge(String edge) => edge == 'top' || edge == 'left';

/// CSS2 bevel orientation:
/// - inset: top/left dark, bottom/right light.
/// - outset: top/left light, bottom/right dark.
/// - groove: outer top/left dark, outer bottom/right light; inner reversed.
/// - ridge: outer top/left light, outer bottom/right dark; inner reversed.
Color _border3DColor(
  Color base,
  String style,
  String edge, {
  required bool outer,
}) {
  final bool tl = _isTopLeftEdge(edge);
  bool light;
  switch (style) {
    case 'inset':
      light = !tl;
    case 'outset':
      light = tl;
    case 'groove':
      light = outer ? !tl : tl;
    case 'ridge':
      light = outer ? tl : !tl;
    default:
      return base;
  }
  return _shadeBevel(base, light: light);
}

void _fill(Canvas canvas, Rect area, Color color) {
  canvas.drawRect(
    area,
    Paint()
      ..style = PaintingStyle.fill
      ..color = color,
  );
}

/// Polygon filling one side of the bevel ring between [outer] and [inner]
/// rectangles. Adjacent sides meet along their 45° miter edges, so there are
/// no double-painted corner rectangles or gaps.
Path _bevelTrapezoid(Rect outer, Rect inner, String edge) {
  final Path p = Path();
  switch (edge) {
    case 'top':
      p.moveTo(outer.left, outer.top);
      p.lineTo(outer.right, outer.top);
      p.lineTo(inner.right, inner.top);
      p.lineTo(inner.left, inner.top);
    case 'right':
      p.moveTo(outer.right, outer.top);
      p.lineTo(outer.right, outer.bottom);
      p.lineTo(inner.right, inner.bottom);
      p.lineTo(inner.right, inner.top);
    case 'bottom':
      p.moveTo(outer.right, outer.bottom);
      p.lineTo(outer.left, outer.bottom);
      p.lineTo(inner.left, inner.bottom);
      p.lineTo(inner.right, inner.bottom);
    case 'left':
      p.moveTo(outer.left, outer.bottom);
      p.lineTo(outer.left, outer.top);
      p.lineTo(inner.left, inner.top);
      p.lineTo(inner.left, inner.bottom);
  }
  p.close();
  return p;
}

void _fillBevelRing(
  Canvas canvas,
  Rect outer,
  Rect inner, {
  required String style,
  required Color base,
  required bool outerBand,
}) {
  for (final String edge in <String>['top', 'right', 'bottom', 'left']) {
    final Path path = _bevelTrapezoid(outer, inner, edge);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.fill
        ..color = _border3DColor(base, style, edge, outer: outerBand),
    );
  }
}

/// Uniform 3D ring for [paintBlockBorder]. inset/outset use one bevel band;
/// groove/ridge split the border width into an outer and an inner half-band
/// with opposite lighting. Square mitred corners (radius ignored for 3D).
void _paintBevelRing(Canvas canvas, Rect rect, String style, double width, Color base) {
  final double limit = (rect.width < rect.height ? rect.width : rect.height) / 2;
  if (limit <= 0) return;
  final double w = width < limit ? width : limit;
  if (w <= 0) return;
  if (style == 'groove' || style == 'ridge') {
    final double half = w / 2;
    final Rect mid = _inset(rect, half);
    final Rect inner = _inset(rect, w);
    _fillBevelRing(canvas, rect, mid, style: style, base: base, outerBand: true);
    _fillBevelRing(canvas, mid, inner, style: style, base: base, outerBand: false);
  } else {
    _fillBevelRing(canvas, rect, _inset(rect, w), style: style, base: base, outerBand: true);
  }
}

/// Independent edge groove/ridge: two equal half-bands across the band depth
/// (outer half toward the box edge, inner half toward the box interior).
void _paintBevelEdge(
  Canvas canvas,
  Rect rect,
  String edge,
  String style,
  double width,
  Color base,
) {
  final Rect? whole = _sideArea(rect, edge, width);
  if (whole == null) return;
  final double depth = (edge == 'top' || edge == 'bottom') ? whole.height : whole.width;
  if (depth <= 0) return;
  final double half = depth / 2;
  Rect outerArea;
  Rect innerArea;
  switch (edge) {
    case 'top':
      outerArea = Rect.fromLTRB(whole.left, whole.top, whole.right, whole.top + half);
      innerArea = Rect.fromLTRB(whole.left, whole.top + half, whole.right, whole.bottom);
    case 'bottom':
      outerArea = Rect.fromLTRB(whole.left, whole.bottom - half, whole.right, whole.bottom);
      innerArea = Rect.fromLTRB(whole.left, whole.top, whole.right, whole.bottom - half);
    case 'left':
      outerArea = Rect.fromLTRB(whole.left, whole.top, whole.left + half, whole.bottom);
      innerArea = Rect.fromLTRB(whole.left + half, whole.top, whole.right, whole.bottom);
    case 'right':
      outerArea = Rect.fromLTRB(whole.right - half, whole.top, whole.right, whole.bottom);
      innerArea = Rect.fromLTRB(whole.left, whole.top, whole.right - half, whole.bottom);
    default:
      return;
  }
  _fill(canvas, outerArea, _border3DColor(base, style, edge, outer: true));
  _fill(canvas, innerArea, _border3DColor(base, style, edge, outer: false));
}

/// 内缩，但不会缩成负尺寸（width 大到吃掉整块时退化成一条贴着中心的线）。
Rect _inset(Rect rect, double by) {
  final dx = by < rect.width / 2 ? by : rect.width / 2;
  final dy = by < rect.height / 2 ? by : rect.height / 2;
  return Rect.fromLTRB(rect.left + dx, rect.top + dy, rect.right - dx, rect.bottom - dy);
}

double _clampedRadius(Rect box, double radius) {
  if (radius <= 0) return 0;
  final limit = (box.width < box.height ? box.width : box.height) / 2;
  return radius < limit ? radius : limit;
}
