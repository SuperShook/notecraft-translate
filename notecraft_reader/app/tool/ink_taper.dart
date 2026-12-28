import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

StrokeOptions _o({double? customTaper, bool taper = true, double size = 4.2, bool complete = true}) =>
    StrokeOptions(
      size: size,
      thinning: 0.75,
      smoothing: 0.45,
      streamline: 0.0,
      simulatePressure: false,
      isComplete: complete,
      start: StrokeEndOptions.start(taperEnabled: taper, customTaper: customTaper),
      end: StrokeEndOptions.end(taperEnabled: taper, customTaper: customTaper),
    );

/// 水平直线的真实横向厚度：按 x 分桶取 max(y)-min(y)
List<double> _thickness(List<Offset> outline, double x0, double len, int buckets) {
  final res = List<double>.filled(buckets, 0);
  final w = len / buckets;
  for (int b = 0; b < buckets; b++) {
    final lo = x0 + b * w;
    final hi = lo + w;
    double? mn, mx;
    for (final o in outline) {
      if (o.dx >= lo && o.dx < hi) {
        mn = mn == null ? o.dy : math.min(mn, o.dy);
        mx = mx == null ? o.dy : math.max(mx, o.dy);
      }
    }
    res[b] = (mn != null && mx != null) ? (mx - mn) : 0;
  }
  return res;
}

String _fmt(List<double> v) => v.map((e) => e.toStringAsFixed(2).padLeft(6)).join(' ');

List<PointVector> _line(double sx, double len, int n) => <PointVector>[
      for (int i = 0; i < n; i++)
        PointVector(sx + len * i / (n - 1), 100, 0.85),
    ];

void main() {
  test('taper envelope', () {
    print('=== 每行是从左到右 8 段的横向厚度（px），笔 size=4.2，压力恒 0.85 ===');
    print('    理论上恒定压力下粗细应恒为 4.2；低于 4.2 的地方就是 taper 在削 ===');
    print('');
    for (final len in <double>[20, 60, 150]) {
      print('--- 笔长 ${len.toStringAsFixed(0)}px ---');
      for (final tc in <String, StrokeOptions>{
        'taper默认(null)': _o(),
        'taper=6px': _o(customTaper: 6),
        'taper=3px': _o(customTaper: 3),
        '无taper': _o(taper: false),
      }.entries) {
        final outline = getStroke(_line(20, len, 40), options: tc.value);
        print('  ${tc.key.padRight(16)} ${_fmt(_thickness(outline, 20, len, 8))}');
      }
      print('');
    }

    print('=== 汉字常见笔画长度（笔 size=4.2，压力恒 0.85），最粗处 ===');
    for (final len in <double>[6, 10, 20, 40, 80]) {
      final a = _thickness(getStroke(_line(20, len, 20), options: _o()), 20, len, 8);
      final b = _thickness(getStroke(_line(20, len, 20), options: _o(customTaper: 3)), 20, len, 8);
      print('  长=${len.toStringAsFixed(0).padLeft(3)}px  taper默认 最粗=${a.reduce(math.max).toStringAsFixed(2)}'
          '   taper=3 最粗=${b.reduce(math.max).toStringAsFixed(2)}');
    }
  });
}
