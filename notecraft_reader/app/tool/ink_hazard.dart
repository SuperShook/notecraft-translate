import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

StrokeOptions _o({bool complete = true, bool simulate = false, double thinning = 0.75, double size = 4.2}) =>
    StrokeOptions(
      size: size, thinning: thinning, smoothing: 0.45, streamline: 0.3,
      simulatePressure: simulate, isComplete: complete,
      start: StrokeEndOptions.start(taperEnabled: false),
      end: StrokeEndOptions.end(taperEnabled: false),
    );

double _maxWidth(List<Offset> o) {
  if (o.isEmpty) return 0;
  double mn = o.first.dy, mx = mn;
  for (final q in o) { mn = math.min(mn, q.dy); mx = math.max(mx, q.dy); }
  return mx - mn;
}

void main() {
  test('hazards', () {
    print('=== 风险 1：鼠标 / 无压感设备 → pressure = 0 → 笔迹变成发丝 ===');
    for (final p in <double>[0.0, 0.25, 0.5, 0.75, 1.0]) {
      final pts = <PointVector>[for (int i = 0; i < 30; i++) PointVector(20 + i * 2.0, 100, p)];
      final w = _maxWidth(getStroke(pts, options: _o()));
      print('  pressure=${p.toStringAsFixed(2)}  直径=${w.toStringAsFixed(2)} px'
          '  （size=4.2, thinning=0.75）');
    }
    print('  ⇒ 压感恒 0 时笔迹细到 1.05px，视觉上等于消失。必须有「无压感→恒定 0.5」的兜底。');

    print('');
    print('=== 风险 2：simulatePressure=true 在无压感设备上是正确的兜底 ===');
    final flat = <PointVector>[for (int i = 0; i < 30; i++) PointVector(20 + i * 2.0, 100, 0.0)];
    print('  pressure 全 0 + simulatePressure:false → 直径 ${_maxWidth(getStroke(flat, options: _o())).toStringAsFixed(2)}');
    print('  pressure 全 0 + simulatePressure:true  → 直径 ${_maxWidth(getStroke(flat, options: _o(simulate: true))).toStringAsFixed(2)}');

    print('');
    print('=== 风险 3：单点 / 重合点 / 极短笔会不会崩或吐空 ===');
    final cases = <String, List<PointVector>>{
      '1 点': <PointVector>[PointVector(50, 50, 0.8)],
      '2 重合点': <PointVector>[PointVector(50, 50, 0.8), PointVector(50, 50, 0.8)],
      '5 点全重合': <PointVector>[for (int i = 0; i < 5; i++) PointVector(50, 50, 0.8)],
      '空': <PointVector>[],
    };
    for (final e in cases.entries) {
      final o = getStroke(e.value, options: _o());
      print('  ${e.key.padRight(10)} → 轮廓点 ${o.length.toString().padLeft(4)}');
    }

    print('');
    print('=== 风险 4：size=0 或 thinning=1 的退化 ===');
    print('  size=0        → 轮廓点 ${getStroke(<PointVector>[for (int i = 0; i < 20; i++) PointVector(20 + i * 2.0, 100, 0.7)], options: _o(size: 0)).length}');
    final t1 = getStroke(<PointVector>[for (int i = 0; i < 20; i++) PointVector(20 + i * 2.0, 100, 0.03)], options: _o(thinning: 1.0));
    print('  thinning=1.0, p=0.03 → 直径 ${_maxWidth(t1).toStringAsFixed(4)}（趋近 0，路径退化成一条线）');

    print('');
    print('=== 风险 5：streamline 的拖尾在草稿态有多明显 ===');
    for (final sl in <double>[0.0, 0.15, 0.3, 0.5]) {
      final pts = <PointVector>[for (int i = 0; i < 40; i++) PointVector(20 + i * 3.0, 100, 0.8)];
      final o = StrokeOptions(size: 4.2, thinning: 0.75, smoothing: 0.45, streamline: sl,
          simulatePressure: false, isComplete: false,
          start: StrokeEndOptions.start(taperEnabled: false),
          end: StrokeEndOptions.end(taperEnabled: false));
      final out = getStroke(pts, options: o);
      final right = out.map((q) => q.dx).reduce(math.max);
      print('  streamline=${sl.toStringAsFixed(2)}  笔尖落后 ${(pts.last.dx - right).toStringAsFixed(2)} px');
    }

    print('');
    print('=== 风险 6：高亮笔必须 thinning=0 + 无 taper，否则一条直线变枣核 ===');
    final hl = <PointVector>[for (int i = 0; i < 40; i++) PointVector(20 + i * 3.0, 100, 0.5)];
    for (final cfg in <String, StrokeOptions>{
      'thinning=0, 无taper': _o(size: 12, thinning: 0.0),
      'thinning=0.75, 无taper': _o(size: 12, thinning: 0.75),
      'thinning=0.75 + taper': StrokeOptions(size: 12, thinning: 0.75, smoothing: 0.45, streamline: 0.3,
          simulatePressure: false, isComplete: true,
          start: StrokeEndOptions.start(taperEnabled: true),
          end: StrokeEndOptions.end(taperEnabled: true)),
    }.entries) {
      final out = getStroke(hl, options: cfg.value);
      final ys = out.map((q) => q.dy);
      print('  ${cfg.key.padRight(24)} 厚度范围 ${ys.reduce(math.min).toStringAsFixed(1)}–${ys.reduce(math.max).toStringAsFixed(1)}'
          '  = 最厚 ${_maxWidth(out).toStringAsFixed(1)}px');
    }
  });
}
