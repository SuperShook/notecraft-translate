// Notecraft · 一个极小的 SVG 光栅器
//
// 为什么自己写而不是引依赖：
//   Flutter 没有内置 SVG 渲染。能渲染 SVG 的包（flutter_svg / vector_graphics）
//   都不小，而且 vector_graphics 还要预编译步骤。可我们要的只是**书的插图**——
//   中文书里那些章节装饰、简笔小图、流程图，绝大多数就是几个 rect / line /
//   circle 加一条 path。为这一小撮图形引一个通用渲染引擎不划算。
//
// 支持到哪为止（**画不出来的部分不会崩，也不出声地丢**，只是不画）：
//   图形   rect / circle / ellipse / line / polyline / polygon / path
//   分组   g（含 transform 与继承的画笔属性）
//   画笔   fill / stroke / stroke-width / opacity / fill-opacity / stroke-opacity
//   变换   translate / scale / rotate / matrix（可嵌套、可连写）
//   path   M L H V C S Q T A Z 全套，大小写（绝对/相对）都认；A 用折线逼近
//   颜色   #rgb / #rrggbb / #rrggbbaa / rgb() / rgba() / 二十来个常用色名
//   不支持 text（要字体排版，是另一件大事）、渐变、filter、clipPath、mask、
//          pattern、use、动画 —— 遇到就跳过。
//
// 一处**故意偏离 SVG 规范**的地方（写在 `_resolveFill` 旁边）：
//   规范说没写 fill 就填黑。可线稿插图常常只写 stroke、靠默认黑去填就会变成
//   一坨黑块。所以「有描边、没写填充」时我们按不填充处理。宁可少填，不可糊成一片。

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:xml/xml.dart';

/// 一个已经烘焙好变换的图形。
class SvgShape {
  const SvgShape({
    required this.path,
    this.fill,
    this.stroke,
    this.strokeWidth = 1,
  });

  final ui.Path path;

  /// null = 不填充。
  final ui.Color? fill;

  /// null = 不描边。
  final ui.Color? stroke;

  /// 用户单位下的线宽。
  final double strokeWidth;

  void paint(ui.Canvas canvas, double scale, {ui.Color? ink, ui.Color? paper}) {
    final f = _remap(fill, ink, paper);
    if (f != null) {
      canvas.drawPath(path, ui.Paint()..color = f..style = ui.PaintingStyle.fill);
    }
    final s = _remap(stroke, ink, paper);
    if (s != null && strokeWidth > 0) {
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = s
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = strokeWidth * scale
          ..strokeCap = ui.StrokeCap.round
          ..strokeJoin = ui.StrokeJoin.round,
      );
    }
  }
}

/// 把「近黑 / 近白」换成主题的墨色与纸色。
///
/// 不这么做的话，深色模式下书里的黑色线稿会画在深灰纸上 —— 整张图看不见。
/// 只替换极端明暗，彩色原样保留（插图里的颜色是内容，不该被主题改）。
ui.Color? _remap(ui.Color? c, ui.Color? ink, ui.Color? paper) {
  if (c == null) return null;
  if (ink == null && paper == null) return c;
  final l = c.computeLuminance();
  if (l <= 0.22 && ink != null) return ink.withValues(alpha: c.a);
  if (l >= 0.82 && paper != null) return paper.withValues(alpha: c.a);
  return c;
}

/// 解析好的一张 SVG。
class SvgDoc {
  SvgDoc({
    required this.width,
    required this.height,
    required this.shapes,
    this.skipped = const [],
  });

  /// 用户单位下的画布尺寸（viewBox 优先，其次 width/height，最后是几何包围盒）。
  final double width;
  final double height;

  final List<SvgShape> shapes;

  /// 认出来但画不了的东西（`<text>`、渐变引用…）。调用方可以记进 warning。
  final List<String> skipped;

  bool get isDrawable => shapes.isNotEmpty && width > 0 && height > 0;

  double get aspect => width <= 0 ? 1 : height / width;

  /// 把整张图画进 [canvas]：用户单位 → 屏幕要乘 [scale]。
  void paint(ui.Canvas canvas, double scale, {ui.Color? ink, ui.Color? paper}) {
    if (!isDrawable || scale <= 0) return;
    canvas.save();
    canvas.scale(scale);
    for (final s in shapes) {
      s.paint(canvas, scale, ink: ink, paper: paper);
    }
    canvas.restore();
  }
}

// ── 入口 ────────────────────────────────────────────────────────────────

/// 解析一段 SVG 源码；认不出就返回 null（调用方回落到占位块）。
///
/// 源码常常是「从 XHTML 里抠出来的一个 `<svg>` 片段」，命名空间声明留在外面的
/// `<html>` 上，所以这里外面套一层壳把 `svg` / `xlink` 两个命名空间声明齐 ——
/// 直接拿片段去喂 XML 解析器会因为 `xlink:href` 的前缀没有绑定而整个失败。
SvgDoc? parseSvg(String source) {
  if (source.trim().isEmpty) return null;

  final wrapped = '<ncroot xmlns="http://www.w3.org/2000/svg"'
      ' xmlns:xlink="http://www.w3.org/1999/xlink">$source</ncroot>';

  XmlElement? root;
  for (final text in [wrapped, _sanitize(source), source]) {
    try {
      final doc = XmlDocument.parse(text);
      final el = doc.rootElement;
      root = el.name.local == 'svg' ? el : _firstSvg(el);
      if (root != null) break;
    } catch (_) {
      // 换下一种喂法。
    }
  }
  if (root == null) return null;

  final viewBox = _parseNumbers(root.getAttribute('viewBox'));
  double? vbW, vbH;
  if (viewBox != null && viewBox.length == 4 && viewBox[2] > 0 && viewBox[3] > 0) {
    vbW = viewBox[2];
    vbH = viewBox[3];
  }

  final shapes = <SvgShape>[];
  final skipped = <String>[];
  final vbX = viewBox?[0];
  final vbY = viewBox?[1];
  var transform = _Affine.identity;
  if (vbX != null && vbY != null) {
    transform = _Affine.translate(-vbX, -vbY);
  }

  _walk(root, _Paint.initial, transform, shapes, skipped);

  final w = vbW ?? _numOr(root.getAttribute('width'), 300) ?? 300;
  final h = vbH ?? _numOr(root.getAttribute('height'), 150) ?? 150;

  if (shapes.isEmpty) return null;
  return SvgDoc(
    width: w,
    height: h,
    shapes: shapes,
    skipped: skipped,
  );
}

/// 修掉 XML 解析器最容易噎住的两类东西：未定义的实体（`&nbsp;`）与裸 `&`。
String _sanitize(String s) => s
    .replaceAll(RegExp(r'&(?!(?:#\d+|#x[0-9a-fA-F]+|[a-zA-Z][\w.-]*);)'), '&amp;')
    .replaceAll('&nbsp;', '&#160;');

XmlElement? _firstSvg(XmlElement el) {
  for (final c in el.childElements) {
    if (c.name.local == 'svg') return c;
    final nested = _firstSvg(c);
    if (nested != null) return nested;
  }
  return null;
}

// ── 画笔 ────────────────────────────────────────────────────────────────

class _Paint {
  const _Paint({this.fill, this.stroke, this.strokeWidth = 1, this.opacity = 1});

  /// 原样的字面量：null = 没写（继承或走默认），`'none'` = 明确不画。
  final String? fill;
  final String? stroke;
  final double strokeWidth;
  final double opacity;

  static const _Paint initial = _Paint();

  _Paint merge(Map<String, String> decls) => _Paint(
        fill: decls['fill'] ?? fill,
        stroke: decls['stroke'] ?? stroke,
        strokeWidth: _numOr(decls['stroke-width'], strokeWidth) ?? strokeWidth,
        opacity: opacity * (_numOr(decls['opacity'], 1) ?? 1),
      );

  /// 解析成真正的颜色。见文件头「一处故意偏离」。
  ({ui.Color? fill, ui.Color? stroke}) resolve() {
    final s = _colorOf(stroke);
    ui.Color? f;
    if (fill == null) {
    // 有描边、又没写填充 —— 按不填充处理，否则线稿会糊成一坨黑。
    // ignore: prefer_const_constructors —— opacity 是运行时值，这一行没法 const。
    f = s == null ? ui.Color(0xFF000000).withValues(alpha: opacity) : null;
    } else {
      f = _colorOf(fill)?.withValues(alpha: opacity);
    }
    return (fill: f, stroke: s?.withValues(alpha: opacity));
  }

  static ui.Color? _colorOf(String? raw) {
    if (raw == null) return null;
    var s = raw.trim().toLowerCase();
    if (s.isEmpty || s == 'none' || s == 'transparent' || s == 'currentcolor') return null;
    if (s == 'inherit') return null;

    if (s.startsWith('#')) {
      var hex = s.substring(1);
      // 三步**必须互斥**：先补三位简写、再补 alpha、最后才是八位的换序。
      // 写成三个并列 if 的话，`#f00` 会一路走完三步（补成 6 位 → 补成 8 位 →
      // 再当成 rrggbbaa 换序），颜色就全错位了。
      if (hex.length == 3) {
        hex = hex.split('').map((c) => '$c$c').join(); // #rgb → rrggbb
      }
      if (hex.length == 6) {
        hex = 'ff$hex'; // rrggbb → aarrggbb
      } else if (hex.length == 8) {
        hex = hex.substring(6) + hex.substring(0, 6); // rrggbbaa → aarrggbb
      } else {
        return null;
      }
      final v = int.tryParse(hex, radix: 16);
      return v == null ? null : ui.Color(v);
    }

    final m = RegExp(r'^rgba?\(([^)]*)\)').firstMatch(s);
    if (m != null) {
      final parts = m.group(1)!.split(RegExp(r'[,\s/]+')).where((p) => p.isNotEmpty).toList();
      if (parts.length >= 3) {
        int ch(String t) {
          if (t.endsWith('%')) {
            return ((double.tryParse(t.substring(0, t.length - 1)) ?? 0) * 255 / 100).round().clamp(0, 255);
          }
          return (double.tryParse(t) ?? 0).round().clamp(0, 255);
        }

        final a = parts.length >= 4 ? (double.tryParse(parts[3]) ?? 1).clamp(0.0, 1.0) : 1.0;
        return ui.Color.fromARGB((a * 255).round(), ch(parts[0]), ch(parts[1]), ch(parts[2]));
      }
      return null;
    }

    return _namedColors[s];
  }
}

const Map<String, ui.Color> _namedColors = {
  'black': ui.Color(0xFF000000),
  'white': ui.Color(0xFFFFFFFF),
  'red': ui.Color(0xFFFF0000),
  'green': ui.Color(0xFF008000),
  'blue': ui.Color(0xFF0000FF),
  'yellow': ui.Color(0xFFFFFF00),
  'gray': ui.Color(0xFF808080),
  'grey': ui.Color(0xFF808080),
  'silver': ui.Color(0xFFC0C0C0),
  'maroon': ui.Color(0xFF800000),
  'olive': ui.Color(0xFF808000),
  'lime': ui.Color(0xFF00FF00),
  'aqua': ui.Color(0xFF00FFFF),
  'cyan': ui.Color(0xFF00FFFF),
  'teal': ui.Color(0xFF008080),
  'navy': ui.Color(0xFF000080),
  'fuchsia': ui.Color(0xFFFF00FF),
  'magenta': ui.Color(0xFFFF00FF),
  'purple': ui.Color(0xFF800080),
  'orange': ui.Color(0xFFFFA500),
  'brown': ui.Color(0xFFA52A2A),
  'pink': ui.Color(0xFFFFC0CB),
  'gold': ui.Color(0xFFFFD700),
  'darkgray': ui.Color(0xFFA9A9A9),
  'darkgrey': ui.Color(0xFFA9A9A9),
  'lightgray': ui.Color(0xFFD3D3D3),
  'lightgrey': ui.Color(0xFFD3D3D3),
};

// ── 遍历 ────────────────────────────────────────────────────────────────

/// 这些容器里的东西是「定义」不是「画面」，整棵不许画。
const _defTags = {
  'defs', 'clippath', 'mask', 'pattern', 'symbol', 'marker',
  'lineargradient', 'radialgradient', 'filter', 'style', 'title', 'desc',
  'metadata', 'script',
};

void _walk(
  XmlElement el,
  _Paint paint,
  _Affine transform,
  List<SvgShape> out,
  List<String> skipped,
) {
  for (final child in el.childElements) {
    final tag = child.name.local.toLowerCase();
    if (_defTags.contains(tag)) continue;
    if (tag == 'image' || tag == 'img') continue; // 位图由图片层处理

    // 元素的 `transform` 是**内层**，父级的是外层：点先过自己的，再过父级的。
    // `multiply` 的语义是 `a.multiply(b) == b · a`，所以要「自己的.multiply(父级)」。
    final t = _Affine.parse(child.getAttribute('transform')).multiply(transform);
    final p = paint.merge(_declsOf(child));

    if (tag == 'g' || tag == 'a' || tag == 'switch') {
      _walk(child, p, t, out, skipped);
      continue;
    }
    if (tag == 'text' || tag == 'tspan') {
      if (!skipped.contains('text')) skipped.add('text');
      continue;
    }
    if (tag == 'use') {
      if (!skipped.contains('use')) skipped.add('use');
      continue;
    }

    // 图形在写点时就把变换算进去（`ui.Path.transform` 在本机上不生效，见 `_Pen`）。
    final pen = _Pen(t);
    if (!_geometryOf(child, tag, pen)) continue;

    final resolved = p.resolve();
    if (resolved.fill == null && resolved.stroke == null) continue;
    out.add(SvgShape(
      path: pen.path,
      fill: resolved.fill,
      stroke: resolved.stroke,
      strokeWidth: p.strokeWidth * t.uniformScale,
    ));
  }
}

/// 元素的画笔声明：属性 + 行内 `style`（Inkscape 之类的工具把属性全塞在 style 里）。
Map<String, String> _declsOf(XmlElement el) {
  final out = <String, String>{};
  for (final name in const ['fill', 'stroke', 'stroke-width', 'opacity']) {
    final v = el.getAttribute(name);
    if (v != null && v.trim().isNotEmpty) out[name] = v.trim();
  }
  final style = el.getAttribute('style');
  if (style != null && style.contains(':')) {
    for (final part in style.split(';')) {
      final i = part.indexOf(':');
      if (i < 0) continue;
      final k = part.substring(0, i).trim().toLowerCase();
      final v = part.substring(i + 1).trim();
      if (v.isEmpty) continue;
      if (!out.containsKey(k)) out[k] = v;
    }
  }
  return out;
}

/// 往 `ui.Path` 里写点，**每个点都先穿过仿射变换**。
///
/// 为什么不最后统一调 `path.transform(matrix)`：本机 Flutter 的 `dart:ui` 上
/// 那是**空操作** —— 把 4x4 矩阵喂进去，像素级输出和不调用一模一样（实测：一个
/// 10×10 的方框做 `scale(2) translate(20,30)` 之后再画，屏幕上的墨迹一点没动）。
/// 所以变换只能在写点时自己算。顺带两个好处：图形坐标就是最终坐标，`getBounds`
/// 直接可用；线宽也能按变换的缩放比例一起放大。
class _Pen {
  _Pen(this.t);

  final _Affine t;
  final ui.Path path = ui.Path();

  double _x = 0, _y = 0, _sx = 0, _sy = 0;
  bool _drew = false;

  /// 当前点（用户坐标），`H` / `V` 与相对命令要靠它算。
  double get x => _x;
  double get y => _y;

  /// 真往路径里写过东西吗。只有 `M` 的 `d` 不算。
  bool get drew => _drew;

  void moveTo(double x, double y) {
    _x = x;
    _y = y;
    _sx = x;
    _sy = y;
    _drew = true;
    path.moveTo(t.px(x, y), t.py(x, y));
  }

  void lineTo(double x, double y) {
    _x = x;
    _y = y;
    _drew = true;
    path.lineTo(t.px(x, y), t.py(x, y));
  }

  /// 仿射把贝塞尔映成贝塞尔，控制点按同一条公式走 —— 精确，不是逼近。
  void cubicTo(double c1x, double c1y, double c2x, double c2y, double ex, double ey) {
    _x = ex;
    _y = ey;
    _drew = true;
    path.cubicTo(
      t.px(c1x, c1y),
      t.py(c1x, c1y),
      t.px(c2x, c2y),
      t.py(c2x, c2y),
      t.px(ex, ey),
      t.py(ex, ey),
    );
  }

  void quadTo(double cx, double cy, double ex, double ey) {
    _x = ex;
    _y = ey;
    _drew = true;
    path.quadraticBezierTo(t.px(cx, cy), t.py(cx, cy), t.px(ex, ey), t.py(ex, ey));
  }

  void close() {
    _x = _sx;
    _y = _sy;
    if (_drew) path.close();
  }

  /// 矩形（可带圆角）。轴对齐时圆角是真的；有旋转时退化成四角折线（圆角丢掉）。
  void addRect(double l, double tp, double r, double b, double rx, double ry) {
    _sx = l;
    _sy = tp;
    _x = r;
    _y = b;
    _drew = true;
    if (t.isAxisAligned) {
      path.addRRect(ui.RRect.fromRectAndRadius(
        _boxOf(ui.Rect.fromLTRB(l, tp, r, b)),
        ui.Radius.elliptical(rx * t.scaleX.abs(), ry * t.scaleY.abs()),
      ));
      return;
    }
    lineTo(r, tp);
    lineTo(r, b);
    lineTo(l, b);
    close();
  }

  /// 椭圆（`<circle>` / `<ellipse>`）。轴对齐时是真椭圆；有旋转时 48 边形。
  void addOval(ui.Rect box) {
    _sx = box.left;
    _sy = box.top;
    _x = box.right;
    _y = box.bottom;
    _drew = true;
    if (t.isAxisAligned) {
      path.addOval(_boxOf(box));
      return;
    }
    const segments = 48;
    final cx = box.center.dx, cy = box.center.dy;
    final rx = box.width / 2, ry = box.height / 2;
    for (var i = 0; i < segments; i++) {
      final a = i * 2 * math.pi / segments;
      final px = cx + rx * math.cos(a);
      final py = cy + ry * math.sin(a);
      if (i == 0) {
        moveTo(px, py);
      } else {
        lineTo(px, py);
      }
    }
    close();
  }

  /// 把轴对齐的盒子送到目标坐标（两个角走一遍变换就够）。
  ui.Rect _boxOf(ui.Rect r) {
    final x1 = t.px(r.left, r.top), y1 = t.py(r.left, r.top);
    final x2 = t.px(r.right, r.bottom), y2 = t.py(r.right, r.bottom);
    return ui.Rect.fromLTRB(
      math.min(x1, x2),
      math.min(y1, y2),
      math.max(x1, x2),
      math.max(y1, y2),
    );
  }
}

/// 把一个元素变成路径。返回是否真的写出了图形（`<rect width="0">` 之类返回 false）。
bool _geometryOf(XmlElement el, String tag, _Pen pen) {
  double? n(String name) => _numOr(el.getAttribute(name), null);

  switch (tag) {
    case 'rect':
      final w = n('width') ?? 0;
      final h = n('height') ?? 0;
      if (w <= 0 || h <= 0) return false;
      final x = n('x') ?? 0;
      final y = n('y') ?? 0;
      final rx = math.min(n('rx') ?? n('ry') ?? 0, w / 2);
      final ry = math.min(n('ry') ?? n('rx') ?? 0, h / 2);
      pen.addRect(x, y, x + w, y + h, rx, ry);
      return true;

    case 'circle':
      final r = n('r') ?? 0;
      if (r <= 0) return false;
      pen.addOval(ui.Rect.fromCircle(
        center: ui.Offset(n('cx') ?? 0, n('cy') ?? 0),
        radius: r,
      ));
      return true;

    case 'ellipse':
      final rx = n('rx') ?? 0;
      final ry = n('ry') ?? 0;
      if (rx <= 0 || ry <= 0) return false;
      pen.addOval(ui.Rect.fromCenter(
        center: ui.Offset(n('cx') ?? 0, n('cy') ?? 0),
        width: rx * 2,
        height: ry * 2,
      ));
      return true;

    case 'line':
      pen.moveTo(n('x1') ?? 0, n('y1') ?? 0);
      pen.lineTo(n('x2') ?? 0, n('y2') ?? 0);
      return true;

    case 'polyline':
    case 'polygon':
      final nums = _parseNumbers(el.getAttribute('points'));
      if (nums == null || nums.length < 4) return false;
      pen.moveTo(nums[0], nums[1]);
      for (var i = 2; i + 1 < nums.length; i += 2) {
        pen.lineTo(nums[i], nums[i + 1]);
      }
      if (tag == 'polygon') pen.close();
      return true;

    case 'path':
      return _pathFromData(el.getAttribute('d') ?? '', pen);

    default:
      return false;
  }
}

// ── path 的 d 属性 ──────────────────────────────────────────────────────

final RegExp _dToken = RegExp(
  r'[MmLlHhVvCcSsQqTtAaZz]|[+-]?(?:\d*\.\d+|\d+\.?)(?:[eE][+-]?\d+)?',
);

/// 解析 `d` 并写进 [pen]。不认识的命令**停止解析**（后面多半也乱套了），但不抛。
///
/// 返回是否真写出了东西 —— `d="ZzQ"` 这种一个数字都没有的串要能被认出来，
/// 否则它会被当成一张「有图形的 SVG」，让调用方以为画出来了。
bool _pathFromData(String d, _Pen pen) {
  if (d.trim().isEmpty) return false;
  if (!d.contains(RegExp(r'\d'))) return false;
  final tok = _dToken.allMatches(d).map((m) => m.group(0)!).toList();
  if (tok.isEmpty) return false;

  var i = 0;
  double x = 0, y = 0; // 当前点
  double sx = 0, sy = 0; // 子路径起点
  double? lastCx, lastCy; // 上一段三次/二次的最后一个控制点
  String? prev;

  bool more() => i < tok.length;
  bool isCmd(String s) => s.length == 1 && 'MmLlHhVvCcSsQqTtAaZz'.contains(s);
  double n() => i < tok.length ? (double.tryParse(tok[i++]) ?? 0) : 0;
  bool flag() => i < tok.length && (tok[i++] == '1');

  var cmd = '';
  while (more()) {
    if (isCmd(tok[i])) {
      cmd = tok[i];
      i++;
    } else if (cmd.isEmpty) {
      return pen.drew;
    }

    final rel = cmd == cmd.toLowerCase();
    final ox = rel ? x : 0.0;
    final oy = rel ? y : 0.0;

    switch (cmd.toUpperCase()) {
      case 'M':
        x = ox + n();
        y = oy + n();
        pen.moveTo(x, y);
        sx = x;
        sy = y;
        // 后续成对的坐标隐式重新开始一条子路径（规范如此）。
        cmd = rel ? 'l' : 'L';

      case 'L':
        x = ox + n();
        y = oy + n();
        pen.lineTo(x, y);

      case 'H':
        x = ox + n();
        pen.lineTo(x, y);

      case 'V':
        y = oy + n();
        pen.lineTo(x, y);

      case 'C':
        final c1x = ox + n(), c1y = oy + n();
        final c2x = ox + n(), c2y = oy + n();
        final ex = ox + n(), ey = oy + n();
        pen.cubicTo(c1x, c1y, c2x, c2y, ex, ey);
        lastCx = c2x;
        lastCy = c2y;
        x = ex;
        y = ey;

      case 'S':
        final c1x = (prev == 'C' || prev == 'S') ? 2 * x - (lastCx ?? x) : x;
        final c1y = (prev == 'C' || prev == 'S') ? 2 * y - (lastCy ?? y) : y;
        final c2x = ox + n(), c2y = oy + n();
        final ex = ox + n(), ey = oy + n();
        pen.cubicTo(c1x, c1y, c2x, c2y, ex, ey);
        lastCx = c2x;
        lastCy = c2y;
        x = ex;
        y = ey;

      case 'Q':
        final c1x = ox + n(), c1y = oy + n();
        final ex = ox + n(), ey = oy + n();
        pen.quadTo(c1x, c1y, ex, ey);
        lastCx = c1x;
        lastCy = c1y;
        x = ex;
        y = ey;

      case 'T':
        final c1x = (prev == 'Q' || prev == 'T') ? 2 * x - (lastCx ?? x) : x;
        final c1y = (prev == 'Q' || prev == 'T') ? 2 * y - (lastCy ?? y) : y;
        final ex = ox + n(), ey = oy + n();
        pen.quadTo(c1x, c1y, ex, ey);
        lastCx = c1x;
        lastCy = c1y;
        x = ex;
        y = ey;

      case 'A':
        final rx = n(), ry = n();
        final rot = n();
        final large = flag();
        final sweep = flag();
        final ex = ox + n(), ey = oy + n();
        _arcTo(pen, x, y, rx, ry, rot, large, sweep, ex, ey);
        x = ex;
        y = ey;

      case 'Z':
        pen.close();
        x = sx;
        y = sy;

      default:
        return pen.drew;
    }
    prev = cmd.toUpperCase();
  }
  return pen.drew;
}

/// 椭圆弧按端点参数化 → 圆心参数化，再折线逼近。
///
/// 用折线而不是交给 `Path.arcTo`：端点参数化要处理「半径不够」时自动放大、
/// 大小弧与顺逆时针四象限，手算圆心更直白，也不会在某几个象限上翻车。
void _arcTo(
  _Pen pen,
  double x0,
  double y0,
  double rx,
  double ry,
  double rotDeg,
  bool largeArc,
  bool sweep,
  double x1,
  double y1,
) {
  if (rx == 0 || ry == 0) {
    pen.lineTo(x1, y1);
    return;
  }
  rx = rx.abs();
  ry = ry.abs();
  final phi = rotDeg * math.pi / 180;
  final cosP = math.cos(phi), sinP = math.sin(phi);

  final dx2 = (x0 - x1) / 2, dy2 = (y0 - y1) / 2;
  final x1p = cosP * dx2 + sinP * dy2;
  final y1p = -sinP * dx2 + cosP * dy2;

  final lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry);
  if (lambda > 1) {
    final s = math.sqrt(lambda);
    rx *= s;
    ry *= s;
  }

  final den = rx * rx * y1p * y1p + ry * ry * x1p * x1p;
  final num = rx * rx * ry * ry - den;
  final coef = (largeArc != sweep ? 1.0 : -1.0) * math.sqrt(math.max(0, num / den));
  final cxp = coef * (rx * y1p / ry);
  final cyp = coef * (-ry * x1p / rx);
  final cx = cosP * cxp - sinP * cyp + (x0 + x1) / 2;
  final cy = sinP * cxp + cosP * cyp + (y0 + y1) / 2;

  double angle(double ux, double uy, double vx, double vy) {
    final dot = ux * vx + uy * vy;
    final len = math.sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy));
    if (len == 0) return 0;
    var a = math.acos((dot / len).clamp(-1.0, 1.0));
    if (ux * vy - uy * vx < 0) a = -a;
    return a;
  }

  final ux = (x1p - cxp) / rx, uy = (y1p - cyp) / ry;
  final theta1 = angle(1, 0, ux, uy);
  var dTheta = angle(ux, uy, (-x1p - cxp) / rx, (-y1p - cyp) / ry);
  if (!sweep && dTheta > 0) dTheta -= 2 * math.pi;
  if (sweep && dTheta < 0) dTheta += 2 * math.pi;

  final steps = math.max(6, (dTheta.abs() / (math.pi / 18)).ceil());
  for (var k = 1; k <= steps; k++) {
    final th = theta1 + dTheta * k / steps;
    pen.lineTo(
      cosP * rx * math.cos(th) - sinP * ry * math.sin(th) + cx,
      sinP * rx * math.cos(th) + cosP * ry * math.sin(th) + cy,
    );
  }
}

// ── 变换 ────────────────────────────────────────────────────────────────

/// 2D 仿射：[a c e; b d f; 0 0 1]。
class _Affine {
  const _Affine(this.a, this.b, this.c, this.d, this.e, this.f);

  final double a, b, c, d, e, f;

  static const _Affine identity = _Affine(1, 0, 0, 1, 0, 0);

  static _Affine translate(double tx, double ty) => _Affine(1, 0, 0, 1, tx, ty);

  /// 先应用自己，再应用 [o]。
  _Affine multiply(_Affine o) => _Affine(
        o.a * a + o.c * b,
        o.b * a + o.d * b,
        o.a * c + o.c * d,
        o.b * c + o.d * d,
        o.a * e + o.c * f + o.e,
        o.b * e + o.d * f + o.f,
      );

  double get uniformScale {
    final det = (a * d - b * c).abs();
    return det <= 0 ? 1 : math.sqrt(det);
  }

  /// 没有旋转、没有斜切 —— 矩形与椭圆可以直接在变换后的盒子上重新生成。
  bool get isAxisAligned => b == 0 && c == 0;

  double get scaleX => a;
  double get scaleY => d;

  /// 把用户坐标的点送到目标坐标。
  double px(double x, double y) => e + a * x + c * y;

  double py(double x, double y) => f + b * x + d * y;

  /// `translate(1,2) scale(3) rotate(45 10 10) matrix(…)`，可连写、可省逗号。
  static _Affine parse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return identity;
    var out = identity;
    for (final m in RegExp(r'(\w+)\s*\(([^)]*)\)').allMatches(raw)) {
      final name = m.group(1)!.toLowerCase();
      final args = _parseNumbers(m.group(2)) ?? const <double>[];
      final t = switch (name) {
        'translate' => translate(args.isNotEmpty ? args[0] : 0.0, args.length > 1 ? args[1] : 0.0),
        'scale' => _Affine(
            args.isNotEmpty ? args[0] : 1.0,
            0,
            0,
            args.length > 1 ? args[1] : (args.isNotEmpty ? args[0] : 1.0),
            0,
            0,
          ),
        'rotate' => _rotation(args),
        'matrix' when args.length >= 6 =>
          _Affine(args[0], args[1], args[2], args[3], args[4], args[5]),
        _ => identity,
      };
      // SVG 里一条 transform 里的多个函数是**从左到右依次作用**，
      // 也就是后面的在外面 —— 等价于「先自己的，再新来的」。
      out = t.multiply(out);
    }
    return out;
  }

  static _Affine _rotation(List<double> args) {
    if (args.isEmpty) return identity;
    final r = args[0] * math.pi / 180;
    final cosR = math.cos(r), sinR = math.sin(r);
    final rot = _Affine(cosR, sinR, -sinR, cosR, 0, 0);
    if (args.length >= 3) {
      return translate(args[1], args[2]).multiply(rot).multiply(translate(-args[1], -args[2]));
    }
    return rot;
  }
}

// ── 小工具 ──────────────────────────────────────────────────────────────

final RegExp _numRe = RegExp(r'[+-]?(?:\d*\.\d+|\d+\.?)(?:[eE][+-]?\d+)?');

List<double>? _parseNumbers(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final out = <double>[];
  for (final m in _numRe.allMatches(raw)) {
    final v = double.tryParse(m.group(0)!);
    if (v != null) out.add(v);
  }
  return out.isEmpty ? null : out;
}

/// 读一个带单位的长度（`12` / `12px` / `1.5em`）。认不出返回 [fallback]。
///
/// 单位一律不当回事：`px` 后面由排版层统一乘 `kCssPxToPt`，`em`/`%` 在 SVG 里
/// 依赖 font-size 或视口，我们都不读，退化成裸数字用。
double? _numOr(String? raw, double? fallback) {
  if (raw == null) return fallback;
  final m = _numRe.firstMatch(raw.trim());
  if (m == null) return fallback;
  return double.tryParse(m.group(0)!) ?? fallback;
}
