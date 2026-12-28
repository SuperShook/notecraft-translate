// 笔刷观感对照图：同一笔输入，五种「压力 → 线宽」规则，看出五种手感。
//
//   cd notecraft\app
//   flutter test tool/ink_brush_compare.dart
//   -> notecraft/design/ink-brush-compare.png
//      notecraft/design/ink-brush-zoom.png
//
// 核心结论（本图要证明的）：thinning 与压感曲线是同一个东西。
//   get_stroke_radius.dart:10  radius = size * easing(0.5 - thinning * (0.5 - pressure))
//   把 thinning 固定成 1.0，参数 t 就恒等于 pressure，easing 就是「压力 → 线宽比例」本身。
//   所以下面四行全部用 thinning: 1.0，彼此只差一条曲线 C(p)。
//
// 一次性取证工具，放 tool/ 不进全量套件。

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

const double kScale = 3.2;
const double kPageW = 460;
const double kRowH = 108;
const double kHeadH = 80;
const double kTableH = 118;
const double kStrokeX = 22;

// 名义线宽：所有「有压感」的行都在压力 0.5 处画成一样粗，
// 这样屏幕上唯一的差异就是「粗细变化的幅度」，不是谁更粗。
const double kNominal = 2.4;

const ui.Color kPaper = ui.Color(0xFFF8F4ED);
const ui.Color kInk = ui.Color(0xFF17120C);
const ui.Color kLabel = ui.Color(0xFF7C6F5F);
const ui.Color kDim = ui.Color(0xFFA79A88);
const ui.Color kRule = ui.Color(0xFFDCD0BE);
const ui.Color kAccent = ui.Color(0xFF9A5B33);
const ui.Color kDark = ui.Color(0xFF3A322A);

double _ident(double p) => p;

/// Saber 的默认调制：effective width = size * (0.5 + pressure)。
double _saber(double p) => 0.5 + p;

/// 我们候选：地板 0.16 保证轻笔不至于消失，再压一点中段让重笔有分量。
double _ours(double p) => 0.16 + 0.84 * math.pow(p, 0.8).toDouble();

class Model {
  Model({
    required this.id,
    required this.title,
    required this.note,
    required this.curve,
    required this.caption,
    this.smoothing = 0.0,
    this.streamline = 0.5,
    this.simplify = false,
  });
  final String id;
  final String title;
  final String note;
  final String caption;
  final double Function(double) curve;
  final double smoothing;
  final double streamline;
  final bool simplify;

  /// width = 2 * size * curve(p)，令 p=0.5 处等于 kNominal。
  double get size => kNominal / (2 * curve(0.5));
  double widthAt(double p) => 2 * size * curve(p.clamp(0.0, 1.0));
}

final List<Model> kModels = <Model>[
  Model(id: 'A', title: 'A   现状：drawPath + strokeWidth 2.4（恒定，与压力无关）',
      note: '一笔一个线宽。压力采到了、也存进模型了，但渲染层没人读它。',
      curve: (double p) => 0.5, caption: '常量，压力不参与', smoothing: 0.45, streamline: 0.3),
  Model(id: 'B', title: 'B   Saber 默认观感（等效 C(p) = 0.5 + p）',
      note: '主流笔记软件的默认手感：整笔偏粗，轻重差别温和。',
      curve: _saber, caption: '斜率平缓'),
  Model(id: 'C', title: 'C   SpeedyNote 线性（C(p) = p，线宽 = 基准 x 压力）',
      note: '最物理正确。但轻笔压力 0.06 时线宽只剩 0.29px —— 笔画会断断续续。',
      curve: _ident, caption: '过原点，轻笔归零'),
  Model(id: 'D', title: 'D   我们候选（C(p) = 0.16 + 0.84 x p^0.8，streamline 关掉）',
      note: '轻笔保底 0.93px 看得见，重笔 3.56px 有分量；曲线形状以后可调。',
      curve: _ours, caption: '有地板 + 压中段', streamline: 0.0),
  Model(id: 'E', title: 'E   D + 抽稀（几何 RDP 0.15px + 压感按弧长 0.02）',
      note: '点只剩 1/8，线一模一样 —— 「抽稀肉眼看不出来」成立。',
      curve: _ours, caption: '与 D 同曲线', streamline: 0.0, simplify: true),
];

// ── 输入：一笔的压力剖面（三笔，同一套压力） ────────────────────────────
class Dab {
  Dab({required this.x0, required this.y0, required this.amp, required this.phase, required this.drift});
  final double x0;
  final double y0;
  final double amp;
  final double phase;
  final double drift;
  final List<ui.Offset> points = <ui.Offset>[];
  final List<double> pressures = <double>[];
  void gen() {
    const int n = 120;
    for (int i = 0; i < n; i++) {
      final double t = i / (n - 1);
      points.add(ui.Offset(
        x0 + t * 84,
        y0 + math.sin(t * math.pi * 2.3 + phase) * amp + t * drift,
      ));
      final double envelope = math.pow(math.sin(t * math.pi), 0.42).toDouble();
      final double wobble = 0.82 + 0.18 * math.sin(t * math.pi * 3.4 + phase * 0.6);
      final double dip = 1.0 - 0.55 * math.exp(-math.pow((t - 0.55) / 0.055, 2));
      pressures.add((0.06 + 0.94 * envelope * wobble * dip).clamp(0.0, 1.0));
    }
  }
  /// 压力最低点在哪（0..1）—— 只在笔画中段找。
  /// 压力公式的包络两端本来就会掉到 0（那是起收笔），全局最小永远落在起点，
  /// 拿它当「手松了一下」会指错位置。
  double get dipT {
    final int hi = (pressures.length * 0.75).round();
    int at = (pressures.length * 0.25).round();
    for (int i = at; i <= hi; i++) {
      if (pressures[i] < pressures[at]) at = i;
    }
    return at / (pressures.length - 1);
  }
  double get dipX => kStrokeX + x0 + dipT * 84;
  List<PointVector> get vectors => <PointVector>[
        for (int i = 0; i < points.length; i++) PointVector(points[i].dx, points[i].dy, pressures[i]),
      ];
}

List<Dab> makeDabs() {
  final List<Dab> dabs = <Dab>[
    Dab(x0: 8, y0: 0, amp: 13, phase: 0.3, drift: -4),
    Dab(x0: 106, y0: 3, amp: 15, phase: 2.0, drift: 3),
    Dab(x0: 204, y0: -2, amp: 12, phase: 3.5, drift: -6),
  ];
  for (final Dab d in dabs) {
    d.gen();
  }
  return dabs;
}

// ── 抽稀：几何 RDP（迭代式，修掉 ink_sharp.dart 里那个递归 bug） ───────────
double _perp(ui.Offset p, ui.Offset a, ui.Offset b) {
  final double dx = b.dx - a.dx;
  final double dy = b.dy - a.dy;
  final double len2 = dx * dx + dy * dy;
  if (len2 == 0) return (p - a).distance;
  final double t = ((p.dx - a.dx) * dx + (p.dy - a.dy) * dy) / len2;
  final ui.Offset proj = ui.Offset(a.dx + t * dx, a.dy + t * dy);
  return (p - proj).distance;
}

double _segDist(ui.Offset p, ui.Offset a, ui.Offset b) {
  final double dx = b.dx - a.dx;
  final double dy = b.dy - a.dy;
  final double len2 = dx * dx + dy * dy;
  if (len2 == 0) return (p - a).distance;
  final double t = (((p.dx - a.dx) * dx + (p.dy - a.dy) * dy) / len2).clamp(0.0, 1.0);
  return (p - ui.Offset(a.dx + t * dx, a.dy + t * dy)).distance;
}

/// 轮廓 B 上每个点到轮廓 A 的最大距离（单边 Hausdorff）。
double _maxDev(List<ui.Offset> a, List<ui.Offset> b) {
  if (a.length < 2 || b.isEmpty) return double.nan;
  double worst = 0;
  for (final ui.Offset p in b) {
    double best = double.infinity;
    for (int i = 0; i + 1 < a.length; i++) {
      final double d = _segDist(p, a[i], a[i + 1]);
      if (d < best) best = d;
      if (best == 0) break;
    }
    if (best > worst) worst = best;
  }
  return worst;
}

List<int> rdpGeom(List<ui.Offset> pts, double eps) {
  final int n = pts.length;
  if (n < 3) return <int>[for (int i = 0; i < n; i++) i];
  final List<bool> keep = List<bool>.filled(n, false);
  keep[0] = true;
  keep[n - 1] = true;
  final List<List<int>> stack = <List<int>>[<int>[0, n - 1]];
  while (stack.isNotEmpty) {
    final List<int> seg = stack.removeLast();
    final int a = seg[0];
    final int b = seg[1];
    if (b - a < 2) continue;
    double best = -1;
    int idx = -1;
    for (int i = a + 1; i < b; i++) {
      final double d = _perp(pts[i], pts[a], pts[b]);
      if (d > best) {
        best = d;
        idx = i;
      }
    }
    if (best > eps && idx > 0) {
      keep[idx] = true;
      stack.add(<int>[a, idx]);
      stack.add(<int>[idx, b]);
    }
  }
  return <int>[for (int i = 0; i < n; i++) if (keep[i]) i];
}

/// 压感单独简化：在已保留的下标上，对压力信号再做一次 Douglas-Peucker。
List<int> rdpPressure(List<double> ps, List<int> idx, double eps) {
  final int m = idx.length;
  if (m < 3) return idx;
  final List<bool> keep = List<bool>.filled(m, false);
  keep[0] = true;
  keep[m - 1] = true;
  final List<List<int>> stack = <List<int>>[<int>[0, m - 1]];
  while (stack.isNotEmpty) {
    final List<int> seg = stack.removeLast();
    final int a = seg[0];
    final int b = seg[1];
    if (b - a < 2) continue;
    final double xa = idx[a].toDouble();
    final double xb = idx[b].toDouble();
    final double pa = ps[idx[a]];
    final double pb = ps[idx[b]];
    double best = -1;
    int at = -1;
    for (int i = a + 1; i < b; i++) {
      final double x = idx[i].toDouble();
      final double lerp = pa + (pb - pa) * ((x - xa) / (xb - xa));
      final double d = (ps[idx[i]] - lerp).abs();
      if (d > best) {
        best = d;
        at = i;
      }
    }
    if (best > eps && at > 0) {
      keep[at] = true;
      stack.add(<int>[a, at]);
      stack.add(<int>[at, b]);
    }
  }
  return <int>[for (int i = 0; i < m; i++) if (keep[i]) idx[i]];
}

/// 两段抽稀必须取「并集」，不能让压感那一段把几何那一段保下来的点又删掉。
/// 早期版本是「先几何、再在几何结果上按压感删」，实测最大偏差 2.59px —— 因为
/// 几何 RDP 保下来的点恰恰是几何上最要紧的点，按压感删掉它们等于破坏几何。
List<PointVector> simplify(Dab d, double epsGeom, double epsPressure) {
  final Set<int> keep = <int>{...rdpGeom(d.points, epsGeom)};
  keep.addAll(rdpPressure(
      d.pressures, <int>[for (int i = 0; i < d.points.length; i++) i], epsPressure));
  final List<int> sorted = keep.toList()..sort();
  return <PointVector>[
    for (final int i in sorted) PointVector(d.points[i].dx, d.points[i].dy, d.pressures[i]),
  ];
}

// ── 画 ───────────────────────────────────────────────────────────────
StrokeOptions _opts(Model m) => StrokeOptions(
      size: m.size,
      thinning: 1.0,
      smoothing: m.smoothing,
      streamline: m.streamline,
      easing: m.curve,
      simulatePressure: false,
      isComplete: true,
      start: StrokeEndOptions.start(taperEnabled: true, customTaper: 4),
      end: StrokeEndOptions.end(taperEnabled: true, customTaper: 4),
    );

void _outline(ui.Canvas c, ui.Offset o, List<ui.Offset> pts) {
  if (pts.length < 3) return;
  c.drawPath(
    ui.Path()..addPolygon(<ui.Offset>[for (final ui.Offset p in pts) p + o], true),
    ui.Paint()..color = kInk..style = ui.PaintingStyle.fill..isAntiAlias = true,
  );
}

void _polyline(ui.Canvas c, ui.Offset o, List<ui.Offset> pts) {
  final ui.Path path = ui.Path();
  for (int i = 0; i < pts.length; i++) {
    final ui.Offset p = pts[i] + o;
    if (i == 0) {
      path.moveTo(p.dx, p.dy);
    } else {
      path.lineTo(p.dx, p.dy);
    }
  }
  c.drawPath(
    path,
    ui.Paint()
      ..color = kInk
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = kNominal
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round,
  );
}

void _drawStrokes(ui.Canvas c, ui.Offset o, int index, List<Dab> dabs, List<List<List<ui.Offset>>> outlines) {
  if (index == 0) {
    for (final Dab d in dabs) {
      _polyline(c, o, d.points);
    }
    return;
  }
  for (final List<ui.Offset> s in outlines[index]) {
    _outline(c, o, s);
  }
}

void _label(ui.Canvas c, String text, ui.Offset at, double size, {ui.Color? color}) {
  final ui.ParagraphBuilder pb = ui.ParagraphBuilder(ui.ParagraphStyle(
    fontFamily: 'NotoSansSC',
    fontSize: size,
    textDirection: ui.TextDirection.ltr,
    maxLines: 1,
  ))
    ..pushStyle(ui.TextStyle(color: color ?? kLabel, fontSize: size))
    ..addText(text);
  c.drawParagraph(pb.build()..layout(const ui.ParagraphConstraints(width: 1000)), at);
}

/// 压力 → 线宽 的映射小图。x = 压力 0..1，y = 线宽 0..4px。
void _mapChart(ui.Canvas c, ui.Rect box, Model m, List<Dab> dabs) {
  c.drawRect(box, ui.Paint()..color = const ui.Color(0xFFFFFFFF).withValues(alpha: 0.55));
  c.drawRect(box, ui.Paint()..color = kRule..style = ui.PaintingStyle.stroke..strokeWidth = 0.4);
  const double maxW = 4.0;
  double px(double p) => box.left + 4 + p * (box.width - 18);
  double py(double w) => box.bottom - 8 - (w / maxW) * (box.height - 16);
  for (final double w in <double>[1, 2, 3, 4]) {
    c.drawLine(ui.Offset(box.left + 4, py(w)), ui.Offset(box.right - 16, py(w)),
        ui.Paint()..color = kRule..strokeWidth = 0.25);
    _label(c, w == 4 ? '4px' : w.toStringAsFixed(0),
        ui.Offset(box.right - 15, py(w) - 2.4), 3.6, color: kDim);
  }
  final ui.Path path = ui.Path();
  for (int i = 0; i <= 60; i++) {
    final double p = i / 60;
    final ui.Offset q = ui.Offset(px(p), py(m.widthAt(p)));
    if (i == 0) {
      path.moveTo(q.dx, q.dy);
    } else {
      path.lineTo(q.dx, q.dy);
    }
  }
  c.drawPath(path, ui.Paint()..color = kAccent..style = ui.PaintingStyle.stroke..strokeWidth = 1.0);
  for (final Dab d in dabs) {
    for (final double p in d.pressures) {
      c.drawCircle(ui.Offset(px(p), py(m.widthAt(p))), 0.5, ui.Paint()..color = kAccent.withValues(alpha: 0.45));
    }
  }
}

/// 顶部：输入的压力剖面（所有行共用这一条）。
void _inputChart(ui.Canvas c, ui.Rect box, List<Dab> dabs) {
  c.drawRect(box, ui.Paint()..color = const ui.Color(0xFFFFFFFF).withValues(alpha: 0.55));
  for (final double w in <double>[0.5, 1.0]) {
    final double y = box.bottom - 4 - w * (box.height - 12);
    c.drawLine(ui.Offset(box.left + 4, y), ui.Offset(box.right - 6, y),
        ui.Paint()..color = kRule..strokeWidth = 0.25);
  }
  for (final Dab d in dabs) {
    final ui.Path path = ui.Path();
    for (int i = 0; i < d.points.length; i++) {
      final double x = box.left + 4 + d.points[i].dx;
      final double y = box.bottom - 4 - d.pressures[i] * (box.height - 12);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    c.drawPath(path, ui.Paint()..color = kAccent..style = ui.PaintingStyle.stroke..strokeWidth = 0.9);
    // 最低点打个标记：下面每一行都在同一 x 画一条竖虚线。
    final double dx = d.dipX;
    final double dy = box.bottom - 4 - d.pressures[(d.dipT * (d.pressures.length - 1)).round()] * (box.height - 12);
    c.drawCircle(ui.Offset(dx, dy), 1.5, ui.Paint()..color = kAccent);
  }
  _label(c, 'p=1.0', ui.Offset(box.left - 1, box.top + 1), 3.8, color: kDim);
  _label(c, 'p=0.0', ui.Offset(box.left - 1, box.bottom - 5), 3.8, color: kDim);
}

Future<Uint8List> _encode(ui.PictureRecorder rec, int w, int h) async {
  final ui.Image img = await rec.endRecording().toImage(w, h);
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.png);
  return bd!.buffer.asUint8List();
}

String _fmt(double v) => v.toStringAsFixed(2);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('产出 design/ink-brush-*.png', () async {
    final FontLoader loader = FontLoader('NotoSansSC');
    loader.addFont(rootBundle.load('assets/fonts/NotoSansSC-VF.ttf'));
    await loader.load();

    final List<Dab> dabs = makeDabs();
    final List<List<List<ui.Offset>>> outlines = <List<List<ui.Offset>>>[];
    for (int i = 0; i < kModels.length; i++) {
      final Model m = kModels[i];
      if (i == 0) {
        outlines.add(<List<ui.Offset>>[]);
        continue;
      }
      outlines.add(<List<ui.Offset>>[
        for (final Dab d in dabs)
          getStroke(m.simplify ? simplify(d, 0.15, 0.02) : d.vectors, options: _opts(m)),
      ]);
    }

    // E 与 D 的几何差异（抽稀到底动了多少）
    // 两个方向都要量：E 的点离 D 的折线多远（抽稀本身动了多少），
    // 以及 D 的点离 E 的折线多远（E 的粗折线在哪儿切了角）。
    double devLine = 0;
    double devTip = 0;
    int keptPts = 0;
    for (int i = 0; i < dabs.length; i++) {
      final double a = _maxDev(outlines[3][i], outlines[4][i]);
      final double b = _maxDev(outlines[4][i], outlines[3][i]);
      if (a > devLine) devLine = a;
      if (b > devTip) devTip = b;
      keptPts = simplify(dabs[i], 0.15, 0.02).length;
    }

    // ── 主图 ──────────────────────────────────────────────────────
    final double H = kHeadH + kRowH * kModels.length + kTableH;
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas c = ui.Canvas(rec);
    c.scale(kScale);
    c.drawRect(ui.Rect.fromLTWH(0, 0, kPageW, H), ui.Paint()..color = kPaper);

    _label(c, '同一个输入，五种渲染规则 —— 你的笔在软件里长什么样，由这里决定',
        const ui.Offset(18, 8), 8.2, color: kDark);
    _inputChart(c, const ui.Rect.fromLTWH(18, 24, 424, 32), dabs);
    _label(c, '↑ 输入：三笔的压力剖面（同一份数据喂给下面每一行）', const ui.Offset(18, 60), 4.6, color: kDim);
    _label(c, '← 手松了一下：压力掉到最低。看这一列往下，各行进怎么处理它。',
        ui.Offset(dabs[1].dipX + 6, 60), 4.6, color: kAccent);

    for (int i = 0; i < kModels.length; i++) {
      final Model m = kModels[i];
      final double top = kHeadH + i * kRowH;
      c.drawLine(ui.Offset(0, top), ui.Offset(kPageW, top), ui.Paint()..color = kRule..strokeWidth = 0.4);
      // 竖虚线：把「手松了一下」那一列贯到底
      for (final Dab d in dabs) {
        c.drawLine(ui.Offset(d.dipX, top + 1), ui.Offset(d.dipX, top + kRowH - 1),
            ui.Paint()..color = kAccent.withValues(alpha: 0.20)..strokeWidth = 0.3);
      }
      _label(c, m.title, ui.Offset(18, top + 5), 6.6, color: const ui.Color(0xFF4A4036));
      _drawStrokes(c, ui.Offset(kStrokeX, top + 46), i, dabs, outlines);
      _label(c, m.note, ui.Offset(18, top + 78), 5.6);
      if (i > 0) {
        _mapChart(c, ui.Rect.fromLTWH(300, top + 24, 142, 46), m, dabs);
        _label(c, m.caption, ui.Offset(302, top + 72), 4.6, color: kDim);
      } else {
        _label(c, '（没有映射 —— 常量，压力不参与）', ui.Offset(302, top + 44), 5.0, color: kDim);
      }
    }

    // ── 底部指标表 ─────────────────────────────────────────────────
    final double tt = kHeadH + kRowH * kModels.length + 6;
    c.drawLine(ui.Offset(0, tt - 6), ui.Offset(kPageW, tt - 6), ui.Paint()..color = kRule..strokeWidth = 0.6);
    _label(c, '这条曲线实际画出来是多少像素（名义线宽统一 2.4px，所以差别只在「变化幅度」）',
        ui.Offset(18, tt), 6.2, color: kDark);

    final List<String> head = <String>['行', '最细 px', '最粗 px', '极差比', '可见度', '曲线形状'];
    final List<double> colX = <double>[26, 62, 120, 178, 234, 300];
    for (int i = 0; i < head.length; i++) {
      _label(c, head[i], ui.Offset(colX[i], tt + 16), 5.4, color: kDim);
    }

    final List<String> lines = <String>[];
    for (int i = 0; i < kModels.length; i++) {
      final Model m = kModels[i];
      final List<double> ws = <double>[];
      for (final Dab d in dabs) {
        for (final double p in d.pressures) {
          ws.add(m.widthAt(p));
        }
      }
      final double lo = ws.reduce(math.min);
      final double hi = ws.reduce(math.max);
      final double mean = ws.reduce((double a, double b) => a + b) / ws.length;
      final double ratio = lo > 0.001 ? hi / lo : double.infinity;
      final double vis = (hi - lo) / mean * 100;
      final double ry = tt + 28 + i * 13;
      _label(c, m.id, ui.Offset(colX[0], ry), 5.8, color: kDark);
      _label(c, _fmt(lo), ui.Offset(colX[1], ry), 5.8);
      _label(c, _fmt(hi), ui.Offset(colX[2], ry), 5.8);
      _label(c, ratio.isFinite ? (ratio.toStringAsFixed(1) + 'x') : '趋近 0', ui.Offset(colX[3], ry), 5.8);
      _label(c, vis.toStringAsFixed(0) + '%', ui.Offset(colX[4], ry), 5.8);
      _label(c, m.caption, ui.Offset(colX[5], ry), 5.2, color: kDim);
      lines.add(m.id + '  lo=' + _fmt(lo) + '  hi=' + _fmt(hi)
          + '  hi/lo=' + (ratio.isFinite ? ratio.toStringAsFixed(1) : 'inf')
          + '  vis=' + vis.toStringAsFixed(0) + '%');
    }
    final double ty = tt + 28 + kModels.length * 13 + 4;
    _label(c, '可见度 = (最粗 - 最细) / 平均线宽。太小 = 看不出压感；太大 = 轻笔会断线。',
        ui.Offset(18, ty), 5.0, color: kDim);
    _label(c, '抽稀实测：120 点 -> ' + keptPts.toString() + ' 点。整条线上 E 相对 D 最大偏差 '
        + _fmt(devLine) + 'px（比一根头发的百分之一还小）；'
        + _fmt(devTip) + 'px 那一个最差点落在收笔尖上（宽度趋零处）。',
        ui.Offset(18, ty + 10), 5.0, color: kDim);

    final Uint8List png = await _encode(rec, (kPageW * kScale).round(), (H * kScale).round());
    File('../design/ink-brush-compare.png').writeAsBytesSync(png);

    // ── 放大图：只取中间那一笔的「手松了一下」那一段 ────────────────
    const double zScale = 2.4;
    const double zx0 = 122, zy0 = 20, zx1 = 202, zy1 = 72;
    const double zw = (zx1 - zx0) * zScale;
    const double zh = (zy1 - zy0) * zScale;
    const double zRowH = 24 + zh;
    final double zH = 24 + zRowH * kModels.length;
    const double zW = 22 + zw + 122;
    final ui.PictureRecorder rz = ui.PictureRecorder();
    final ui.Canvas cz = ui.Canvas(rz);
    cz.scale(kScale);
    cz.drawRect(ui.Rect.fromLTWH(0, 0, zW, zH), ui.Paint()..color = kPaper);
    _label(cz, '放大 x' + zScale.toStringAsFixed(1) + '：中间那一笔「手松了一下」的前后。D 与 E 应只差在侧面小刻面。',
        const ui.Offset(10, 5), 5.8, color: kDark);
    for (int i = 0; i < kModels.length; i++) {
      final double rowTop = 22 + i * zRowH;
      cz.drawRect(ui.Rect.fromLTWH(10, rowTop, zw, zh), ui.Paint()..color = const ui.Color(0xFFFFFFFF));
      cz.save();
      cz.translate(10, rowTop);
      cz.clipRect(ui.Rect.fromLTWH(0, 0, zw, zh));
      cz.scale(zScale);
      cz.translate(-zx0, -zy0);
      cz.drawLine(ui.Offset(dabs[1].dipX, 0), ui.Offset(dabs[1].dipX, 200),
          ui.Paint()..color = kAccent.withValues(alpha: 0.25)..strokeWidth = 0.15);
      _drawStrokes(cz, ui.Offset(kStrokeX, 46), i, dabs, outlines);
      cz.restore();
      cz.drawRect(ui.Rect.fromLTWH(10, rowTop, zw, zh),
          ui.Paint()..color = kRule..style = ui.PaintingStyle.stroke..strokeWidth = 0.4);
      _label(cz, kModels[i].id, ui.Offset(13 + zw + 4, rowTop + 8), 8.0, color: kDark);
      _label(cz, _fmt(kModels[i].widthAt(0.06)) + ' ~ ' + _fmt(kModels[i].widthAt(1.0)) + ' px',
          ui.Offset(13 + zw + 4, rowTop + 24), 4.8, color: kDim);
      _label(cz, kModels[i].caption, ui.Offset(13 + zw + 4, rowTop + 34), 4.4, color: kDim);
    }
    final Uint8List zoom = await _encode(rz, (zW * kScale).round(), (zH * kScale).round());
    File('../design/ink-brush-zoom.png').writeAsBytesSync(zoom);

    stdout.writeln('--- 指标 ---');
    for (final String l in lines) {
      stdout.writeln('  ' + l);
    }
    stdout.writeln('--- 抽稀 ---');
    for (final Dab d in dabs) {
      stdout.writeln('  原 ' + d.points.length.toString()
          + ' -> 几何 ' + rdpGeom(d.points, 0.15).length.toString()
          + ' -> 压感 ' + simplify(d, 0.15, 0.02).length.toString());
    }
    stdout.writeln('  E 的点 -> D 的折线 最大偏差 = ' + _fmt(devLine) + 'px');
    stdout.writeln('  D 的点 -> E 的折线 最大偏差 = ' + _fmt(devTip) + 'px  (最差点在收笔尖)');
  });
}