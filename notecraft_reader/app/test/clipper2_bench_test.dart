// clipper2 基准：整条轮廓 vs 只算橡皮附近的局部窗口。
import 'dart:math' as _math;
import 'dart:ui' as ui;

import 'package:clipper2/clipper2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

List<ui.Offset> outlineOf(List<ui.Offset> pts) {
  final List<PointVector> pv = <PointVector>[
    for (final ui.Offset o in pts) PointVector(o.dx, o.dy),
  ];
  return getStroke(pv, options: StrokeOptions(size: 3));
}

Path64 toPath64(List<ui.Offset> poly) => <Point64>[
      for (final ui.Offset o in poly)
        Point64((o.dx * 100).round(), (o.dy * 100).round()),
    ];

Path64 circlePath(ui.Offset c, double r) {
  return <Point64>[
    for (int i = 0; i < 32; i++)
      Point64(
        ((c.dx + r * _cos(i)) * 100).round(),
        ((c.dy + r * _sin(i)) * 100).round(),
      ),
  ];
}

double _cos(int i) => _c[i % 32];
double _sin(int i) => _s[i % 32];
final List<double> _c = <double>[
  for (int i = 0; i < 32; i++) _cosRaw(i)
];
final List<double> _s = <double>[
  for (int i = 0; i < 32; i++) _sinRaw(i)
];
double _cosRaw(int i) => _math.cos(i * 2 * _math.pi / 32);
double _sinRaw(int i) => _math.sin(i * 2 * _math.pi / 32);

void main() {
  test('clipper2 差集基准', () {
    for (final int n in <int>[200, 1000, 2000]) {
      final List<ui.Offset> pts = <ui.Offset>[
        for (int i = 0; i < n; i++)
          ui.Offset(i * 1.5, 40 * (i % 7 == 0 ? 1 : 0.2)),
      ];
      final List<ui.Offset> poly = outlineOf(pts);
      final Path64 subject = toPath64(poly);
      final Paths64 clip = <Path64>[
        for (int i = 0; i < 20; i++)
          circlePath(ui.Offset(n * 1.5 * (i + 1) / 21, 0), 12),
      ];
      final Stopwatch sw = Stopwatch()..start();
      for (int k = 0; k < 5; k++) {
        Clipper.difference(subject: <Path64>[subject], clip: clip, fillRule: FillRule.nonZero);
      }
      sw.stop();
      print('CLIP n=' + n.toString() + ' verts=' + poly.length.toString() +
          ' avg=' + (sw.elapsedMicroseconds / 5 / 1000).toStringAsFixed(2) + 'ms');

      // 局部窗口：只取橡皮附近的点（模拟真实用法）
      final List<ui.Offset> near = <ui.Offset>[
        for (final ui.Offset p in pts)
          if ((p.dx - n * 1.5 / 2).abs() < 60) p,
      ];
      if (near.length > 4) {
        final Path64 local = toPath64(outlineOf(near));
        final Stopwatch sw2 = Stopwatch()..start();
        for (int k = 0; k < 5; k++) {
          Clipper.difference(subject: <Path64>[local], clip: clip, fillRule: FillRule.nonZero);
        }
        sw2.stop();
        print('CLIP-LOCAL n=' + near.length.toString() +
            ' avg=' + (sw2.elapsedMicroseconds / 5 / 1000).toStringAsFixed(2) + 'ms');
      }
    }
  });
}
