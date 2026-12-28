// 「日」字手写对照 —— 同一个字、同一份压力剖面，五种「压力 → 线宽」规则。
//
//   cd notecraft\app
//   flutter test tool/ink_hanzi_compare.dart
//   -> notecraft/design/ink-hanzi-compare.png
//
// 与 ink_brush_compare.dart 的区别：那里是抽象正弦波，这里是真笔画。
// 四笔（左竖 / 横折 / 中横 / 底横）的几何与压力剖面写死，五行只换 C(p)。
// 一次性取证工具，放 tool/ 不进全量套件。

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

const double kScale = 2.0;
const double kPageW = 470;
const double kHeadH = 74;
const double kRowH = 210;
const double kTableH = 130;
const double kNominal = 1.8;
const double kCharScale = 2.8;

const ui.Color kPaper = ui.Color(0xFFF8F4ED);
const ui.Color kInk = ui.Color(0xFF17120C);
const ui.Color kLabel = ui.Color(0xFF7C6F5F);
const ui.Color kDim = ui.Color(0xFFA79A88);
const ui.Color kRule = ui.Color(0xFFDCD0BE);
const ui.Color kDark = ui.Color(0xFF3A322A);

double _flat(double p) => 1.0;
double _saber(double p) => 0.5 + p;
double _linear(double p) => p;
double _ours(double p) => 0.16 + 0.84 * math.pow(p, 0.8).toDouble();

class Model {
  final String id;
  final String title;
  final String note;
  final String caption;
  final double Function(double) curve;
  final bool simplify;
  const Model(this.id, this.title, this.note, this.caption, this.curve,
      [this.simplify = false]);

  double get size => kNominal / (2 * curve(0.5));
  double widthAt(double p) => 2 * size * curve(p.clamp(0.0, 1.0));
}

final List<Model> kModels = <Model>[
  const Model('A', '现状 drawPath，恒定', '压力参与了 0% —— 这就是今天的实际效果', '常量',
      _flat),
  const Model('B', 'Saber 默认 C(p)=0.5+p', '整笔偏胖，轻重差别温和', '斜率平缓', _saber),
  const Model('C', 'SpeedyNote 线性 C(p)=p', '最物理正确，但轻笔会断线', '过原点', _linear),
  const Model('D', '我们候选 0.16+0.84*p^0.8', '有地板 + 中段压一下', '有地板', _ours),
  const Model('E', 'D + 抽稀（RDP 0.15 并 压感 0.02）', '点只剩三分之一，线一模一样', '与 D 同曲线',
      _ours, true),
];

class HanSeg {
  final List<ui.Offset> ctrl;
  final List<List<double>> keys;
  const HanSeg(this.ctrl, this.keys);
}

/// 四笔的骨架 + 压力剖面（按弧长归一化位置的采样点）。
/// 折角在 t≈0.445（横 44px + 竖 55px），那里给一个顿笔。
final List<HanSeg> kHan = <HanSeg>[
  const HanSeg(<ui.Offset>[ui.Offset(3, 2), ui.Offset(2, 30), ui.Offset(4.5, 58)], <List<double>>[
    <double>[0, 0.82], <double>[0.06, 0.55], <double>[0.5, 0.24], <double>[0.9, 0.30], <double>[1, 0.76],
  ]),
  const HanSeg(<ui.Offset>[ui.Offset(2, 3), ui.Offset(45, 1.5), ui.Offset(47, 57)], <List<double>>[
    <double>[0, 0.80], <double>[0.06, 0.40], <double>[0.38, 0.22], <double>[0.445, 0.92],
    <double>[0.50, 0.48], <double>[0.62, 0.26], <double>[0.9, 0.30], <double>[1, 0.72],
  ]),
  const HanSeg(<ui.Offset>[ui.Offset(2, 30), ui.Offset(45, 28.5)], <List<double>>[
    <double>[0, 0.80], <double>[0.08, 0.44], <double>[0.6, 0.20], <double>[0.88, 0.34], <double>[1, 0.86],
  ]),
  const HanSeg(<ui.Offset>[ui.Offset(2, 57), ui.Offset(46, 55.5)], <List<double>>[
    <double>[0, 0.82], <double>[0.08, 0.44], <double>[0.6, 0.20], <double>[0.88, 0.40], <double>[1, 0.88],
  ]),
];

class Trail {
  final List<ui.Offset> pts;
  final List<double> prs;
  const Trail(this.pts, this.prs);
  List<PointVector> get vectors => <PointVector>[
        for (int i = 0; i < pts.length; i++)
          PointVector(pts[i].dx, pts[i].dy, prs[i]),
      ];
}

double _interp(List<List<double>> keys, double t) {
  if (t <= keys.first[0]) return keys.first[1];
  for (int i = 1; i < keys.length; i++) {
    if (t <= keys[i][0]) {
      final double a = keys[i - 1][0];
      final double b = keys[i][0];
      final double u = (b - a) <= 0 ? 0 : (t - a) / (b - a);
      return keys[i - 1][1] + (keys[i][1] - keys[i - 1][1]) * u;
    }
  }
  return keys.last[1];
}

Trail _trail(HanSeg s, double seed) {
  final List<ui.Offset> raw = <ui.Offset>[];
  for (int i = 0; i + 1 < s.ctrl.length; i++) {
    final ui.Offset a = s.ctrl[i];
    final ui.Offset b = s.ctrl[i + 1];
    final int n = math.max(1, ((b - a).distance / 0.8).round());
    for (int j = 0; j < n; j++) {
      raw.add(ui.Offset.lerp(a, b, j / n)!);
    }
  }
  raw.add(s.ctrl.last);

  // 手抖：低频正弦，波长约 40px。五行共用同一份，所以它不是变量。
  final List<ui.Offset> pts = <ui.Offset>[];
  double arc = 0;
  for (int i = 0; i < raw.length; i++) {
    if (i > 0) arc += (raw[i] - raw[i - 1]).distance;
    pts.add(ui.Offset(
      raw[i].dx + math.sin(arc * 0.16 + seed) * 0.30,
      raw[i].dy + math.cos(arc * 0.11 + seed * 1.7) * 0.20,
    ));
  }

  double total = 0;
  for (int i = 1; i < pts.length; i++) {
    total += (pts[i] - pts[i - 1]).distance;
  }
  final List<double> prs = <double>[];
  double acc = 0;
  for (int i = 0; i < pts.length; i++) {
    if (i > 0) acc += (pts[i] - pts[i - 1]).distance;
    prs.add(_interp(s.keys, total <= 0 ? 0 : acc / total).clamp(0.0, 1.0));
  }
  return Trail(pts, prs);
}

final List<Trail> kTrails = <Trail>[
  _trail(kHan[0], 0.0),
  _trail(kHan[1], 1.3),
  _trail(kHan[2], 2.6),
  _trail(kHan[3], 3.9),
];

double _segDist(ui.Offset p, ui.Offset a, ui.Offset b) {
  final ui.Offset ab = b - a;
  final double l2 = ab.dx * ab.dx + ab.dy * ab.dy;
  if (l2 == 0) return (p - a).distance;
  final double t = (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / l2).clamp(0.0, 1.0);
  return (p - ui.Offset(a.dx + ab.dx * t, a.dy + ab.dy * t)).distance;
}

Set<int> _rdp(List<ui.Offset> pts, double eps) {
  final Set<int> keep = <int>{0, pts.length - 1};
  final List<List<int>> stack = <List<int>>[
    <int>[0, pts.length - 1]
  ];
  while (stack.isNotEmpty) {
    final List<int> r = stack.removeLast();
    double best = -1;
    int at = -1;
    for (int i = r[0] + 1; i < r[1]; i++) {
      final double d = _segDist(pts[i], pts[r[0]], pts[r[1]]);
      if (d > best) {
        best = d;
        at = i;
      }
    }
    if (at >= 0 && best > eps) {
      keep.add(at);
      stack.add(<int>[r[0], at]);
      stack.add(<int>[at, r[1]]);
    }
  }
  return keep;
}

/// 两段各自在**原始点**上跑，再取并集。串行（先几何后压感）会破坏几何：
/// 几何 RDP 保下来的点恰恰是几何上最要紧的，按压感删掉它们等于切角。
Trail simplifyTrail(Trail t) {
  final Set<int> keep = _rdp(t.pts, 0.15);
  int last = 0;
  for (int i = 1; i < t.pts.length; i++) {
    if ((t.prs[i] - t.prs[last]).abs() > 0.02) {
      keep.add(last);
      keep.add(i);
      last = i;
    }
  }
  keep.add(t.pts.length - 1);
  final List<int> idx = keep.toList()..sort();
  return Trail(
    <ui.Offset>[for (final int i in idx) t.pts[i]],
    <double>[for (final int i in idx) t.prs[i]],
  );
}

StrokeOptions _opts(Model m) => StrokeOptions(
      size: m.size,
      thinning: 1.0,
      smoothing: 0.0,
      streamline: 0.0,
      simulatePressure: false,
      isComplete: true,
      easing: m.curve,
      start: StrokeEndOptions.start(taperEnabled: true, customTaper: 4),
      end: StrokeEndOptions.end(taperEnabled: true, customTaper: 4),
    );

void _han(ui.Canvas c, Model m, ui.Offset o) {
  c.save();
  c.translate(o.dx, o.dy);
  c.scale(kCharScale);
  if (m.id == 'A') {
    final ui.Paint p = ui.Paint()
      ..color = kInk
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = kNominal
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round;
    for (final Trail t in kTrails) {
      final ui.Path path = ui.Path()..moveTo(t.pts.first.dx, t.pts.first.dy);
      for (int i = 1; i < t.pts.length; i++) {
        path.lineTo(t.pts[i].dx, t.pts[i].dy);
      }
      c.drawPath(path, p);
    }
  } else {
    final ui.Paint fill = ui.Paint()..color = kInk;
    for (final Trail t in kTrails) {
      final List<PointVector> vs = m.simplify ? simplifyTrail(t).vectors : t.vectors;
      c.drawPath(ui.Path()..addPolygon(getStroke(vs, options: _opts(m)), true), fill);
    }
  }
  c.restore();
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

Future<Uint8List> _encode(ui.PictureRecorder rec, int w, int h) async {
  final ui.Image img = await rec.endRecording().toImage(w, h);
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.png);
  return bd!.buffer.asUint8List();
}

String _fmt(double v) => v.toStringAsFixed(2);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('产出 design/ink-hanzi-compare.png', () async {
    final FontLoader loader = FontLoader('NotoSansSC');
    loader.addFont(rootBundle.load('assets/fonts/NotoSansSC-VF.ttf'));
    await loader.load();

    final double H = kHeadH + kRowH * kModels.length + kTableH;
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas c = ui.Canvas(rec);
    c.scale(kScale);
    c.drawRect(ui.Rect.fromLTWH(0, 0, kPageW, H), ui.Paint()..color = kPaper);

    _label(c, '同一个「日」字，五种渲染规则', const ui.Offset(18, 8), 9.5, color: kDark);
    _label(c, '四笔的几何与压力剖面完全一样（起笔顿、行笔轻、折角顿、收笔顿），只换了第②层的「压力 → 线宽」。',
        const ui.Offset(18, 32), 5.2, color: kDim);
    _label(c, '名义线宽统一 1.8px —— 五行在压力 0.5 处一样粗，差别只在「粗细变化的幅度」。',
        const ui.Offset(18, 44), 5.2, color: kDim);

    final List<String> lines = <String>[];
    for (int i = 0; i < kModels.length; i++) {
      final Model m = kModels[i];
      final double top = kHeadH + i * kRowH;
      c.drawRect(ui.Rect.fromLTWH(0, top, kPageW, kRowH), ui.Paint()..color = const ui.Color(0xFFFFFFFF));
      c.drawRect(ui.Rect.fromLTWH(0, top, kPageW, kRowH),
          ui.Paint()..color = kRule..style = ui.PaintingStyle.stroke..strokeWidth = 0.4);

      _label(c, m.id, ui.Offset(18, top + 8), 9.0, color: kDark);
      _label(c, m.title, ui.Offset(36, top + 10), 6.6, color: kDark);
      _label(c, m.note, ui.Offset(18, top + 26), 5.2, color: kDim);

      _han(c, m, ui.Offset(96, top + 16));

      final List<double> ws = <double>[];
      for (final Trail t in kTrails) {
        for (final double p in t.prs) {
          ws.add(m.widthAt(p));
        }
      }
      final double lo = ws.reduce(math.min);
      final double hi = ws.reduce(math.max);
      final double mean = ws.reduce((double a, double b) => a + b) / ws.length;
      final double vis = (hi - lo) / mean * 100;
      _label(c, '最细 ' + _fmt(lo) + ' px', ui.Offset(258, top + 60), 6.0);
      _label(c, '最粗 ' + _fmt(hi) + ' px', ui.Offset(258, top + 72), 6.0);
      _label(c, '可见度 ' + vis.toStringAsFixed(0) + '%', ui.Offset(258, top + 88), 6.0,
          color: kDark);
      _label(c, m.caption, ui.Offset(258, top + 106), 5.2, color: kDim);
      if (m.simplify) {
        _label(c, '横折这一笔：点从 ' + kTrails[1].pts.length.toString() + ' 降到 '
            + simplifyTrail(kTrails[1]).pts.length.toString(),
            ui.Offset(258, top + 124), 4.8, color: kDim);
        _label(c, '点少了，轮廓点数不变 —— 这就是「看不出来」的机制',
            ui.Offset(18, top + kRowH - 14), 4.8, color: kDim);
      }
      lines.add(m.id + '  lo=' + _fmt(lo) + '  hi=' + _fmt(hi) + '  vis=' + vis.toStringAsFixed(0) + '%');
    }

    final double tt = kHeadH + kRowH * kModels.length + 8;
    _label(c, '这条曲线实际画出来是多少像素（名义线宽统一 1.8px，所以差别只在「变化幅度」）',
        ui.Offset(18, tt), 6.2, color: kDark);
    final List<String> head = <String>['行', '最细 px', '最粗 px', '极差比', '可见度', '曲线形状'];
    final List<double> colX = <double>[26, 66, 124, 182, 238, 300];
    for (int i = 0; i < head.length; i++) {
      _label(c, head[i], ui.Offset(colX[i], tt + 18), 5.4, color: kDim);
    }
    for (int i = 0; i < kModels.length; i++) {
      final Model m = kModels[i];
      final List<double> ws = <double>[];
      for (final Trail t in kTrails) {
        for (final double p in t.prs) {
          ws.add(m.widthAt(p));
        }
      }
      final double lo = ws.reduce(math.min);
      final double hi = ws.reduce(math.max);
      final double mean = ws.reduce((double a, double b) => a + b) / ws.length;
      final double ratio = lo > 0.001 ? hi / lo : double.infinity;
      final double vis = (hi - lo) / mean * 100;
      final double ry = tt + 32 + i * 13;
      _label(c, m.id, ui.Offset(colX[0], ry), 5.8, color: kDark);
      _label(c, _fmt(lo), ui.Offset(colX[1], ry), 5.8);
      _label(c, _fmt(hi), ui.Offset(colX[2], ry), 5.8);
      _label(c, ratio.isFinite ? (ratio.toStringAsFixed(1) + 'x') : '趋近 0', ui.Offset(colX[3], ry), 5.8);
      _label(c, vis.toStringAsFixed(0) + '%', ui.Offset(colX[4], ry), 5.8);
      _label(c, m.caption, ui.Offset(colX[5], ry), 5.2, color: kDim);
    }
    _label(c, '可见度 = (最粗 - 最细) / 平均线宽。太小 = 看不出压感；太大 = 轻笔会断线。',
        ui.Offset(18, tt + 32 + kModels.length * 13 + 6), 5.0, color: kDim);

    final Uint8List png = await _encode(rec, (kPageW * kScale).round(), (H * kScale).round());
    File('../design/ink-hanzi-compare.png').writeAsBytesSync(png);

    stdout.writeln('--- 「日」字四笔 ---');
    for (final Trail t in kTrails) {
      stdout.writeln('  原 ' + t.pts.length.toString()
          + ' 点 -> 抽稀 ' + simplifyTrail(t).pts.length.toString() + ' 点');
    }
    stdout.writeln('--- 指标 ---');
    for (final String l in lines) {
      stdout.writeln('  ' + l);
    }
  });
}
