import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

// 复刻 get_stroke_radius.dart: getStrokeRadius
double rad(double size, double thinning, double p, double Function(double) easing) =>
    size * easing(0.5 - thinning * (0.5 - p));

List<PointVector> _line(int n) => <PointVector>[
      for (int i = 0; i < n; i++) PointVector(20 + i * 2.0, 100, i / (n - 1)),
    ];

double _widthOf(double Function(double) easing, double thinning, double p, double size) =>
    rad(size, thinning, p, easing);

void main() {
  test('easing input domain', () {
    print('=== 关键：StrokeOptions.easing 的输入不是压力，是「已按 thinning 折算过的半径系数」 ===');
    print('   get_stroke_radius.dart: size * easing(0.5 - thinning * (0.5 - pressure))');
    print('');
    for (final th in <double>[0.2, 0.5, 0.75, 1.0]) {
      final lo = 0.5 - th * 0.5; // p = 0
      final hi = 0.5 - th * (0.5 - 1.0); // p = 1
      print('  thinning=${th.toStringAsFixed(2)}  →  p=0 时喂给 easing 的值=${lo.toStringAsFixed(3)}'
          '，p=1 时=${hi.toStringAsFixed(3)}  （区间宽 = ${(hi - lo).toStringAsFixed(3)}）');
    }
    print('');
    print('  ⇒ 如果直接把「压感曲线 f:[0,1]→[0,1]」塞进 easing，');
    print('    它只会被喂到 [0.125, 0.875]（thinning=0.75）这一小段，曲线两端用不到；');
    print('    而且用户一改 thinning，同一个曲线形状就变了含义。');

    print('');
    print('=== 验证：同一条曲线 f(t)=t^0.4，塞进 easing vs 直接作用在 pressure 上 ===');
    final size = 4.2, thinning = 0.75;
    double curve(double t) => math.pow(t, 0.4).toDouble();

    print('  压力  |  easing=curve 后的直径 |  pressure 先过 curve 再算 |  差别');
    for (final p in <double>[0.0, 0.1, 0.25, 0.5, 0.75, 1.0]) {
      final viaEasing = _widthOf(curve, thinning, p, size);
      final viaPressure = _widthOf((t) => t, thinning, curve(p), size);
      print('  ${p.toStringAsFixed(2)}    |  ${viaEasing.toStringAsFixed(3).padLeft(8)}'
          '           |  ${viaPressure.toStringAsFixed(3).padLeft(8)}'
          '           |  ${(viaEasing - viaPressure).toStringAsFixed(3)}');
    }

    print('');
    print('=== thinning=0 时 easing 会被完全跳过（get_stroke_outline_points.dart:117-135） ===');
    for (final th in <double>[0.0, 0.75]) {
      print('  thinning=${th.toStringAsFixed(2)}  p=0.1 直径=${rad(size, th, 0.1, curve).toStringAsFixed(3)}'
          '，p=1.0 直径=${rad(size, th, 1.0, curve).toStringAsFixed(3)}');
    }

    print('');
    print('=== 实测：把曲线作用在输入点上，宽度是否真的按曲线走 ===');
    StrokeOptions opts(double Function(double) es, bool simulate) => StrokeOptions(
          size: 4.2, thinning: 0.75, smoothing: 0.45, streamline: 0.0,
          simulatePressure: simulate, isComplete: true,
          easing: es,
          start: StrokeEndOptions.start(taperEnabled: false),
          end: StrokeEndOptions.end(taperEnabled: false),
        );

    // 恒定压力 0.35 的直线，看直径
    for (final useCurve in <bool>[false, true]) {
      final pts = <PointVector>[
        for (int i = 0; i < 40; i++) PointVector(20 + i * 2.0, 100, useCurve ? curve(0.35) : 0.35),
      ];
      final outline = getStroke(pts, options: opts((t) => t, false));
      double mn = outline.first.dy, mx = mn;
      for (final o in outline) {
        mn = math.min(mn, o.dy);
        mx = math.max(mx, o.dy);
      }
      print('  压力=${useCurve ? 'curve(0.35)=' + curve(0.35).toStringAsFixed(3) : '0.35'}'
          '  → 实测直径 ${(mx - mn).toStringAsFixed(3)} px'
          '  （理论 ${rad(4.2, 0.75, useCurve ? curve(0.35) : 0.35, (t) => t).toStringAsFixed(3)}）');
    }
  });
}
