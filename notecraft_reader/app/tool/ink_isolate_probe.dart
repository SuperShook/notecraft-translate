// 两个风险点实测：
//  1 getStroke 能不能丢进 isolate（满页重算想并行的话，这是前提）
//  2 easing 曲线是不是真的能当「压感响应曲线」用

import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

Float32List _outlineInIsolate(List<double> flat) {
  final List<PointVector> pts = <PointVector>[];
  for (int i = 0; i < flat.length; i += 3) {
    pts.add(PointVector(flat[i], flat[i + 1], flat[i + 2]));
  }
  final List<ui.Offset> o = getStroke(
    pts,
    options: StrokeOptions(
      size: 4.2,
      thinning: 0.75,
      simulatePressure: false,
      isComplete: true,
    ),
  );
  final Float32List out = Float32List(o.length * 2);
  for (int i = 0; i < o.length; i++) {
    out[i * 2] = o[i].dx;
    out[i * 2 + 1] = o[i].dy;
  }
  return out;
}

void main() {
  test('getStroke 在 isolate 里可用，且 easing 能当压感曲线', () async {
    final Float32List flat = Float32List(300 * 3);
    for (int i = 0; i < 300; i++) {
      flat[i * 3] = i * 1.0;
      flat[i * 3 + 1] = math.sin(i / 20) * 15;
      flat[i * 3 + 2] = 0.2 + 0.8 * (i / 300);
    }

    Float32List? got;
    String? err;
    try {
      got = await Isolate.run(() => _outlineInIsolate(flat));
    } catch (e) {
      err = e.toString();
    }
    // ignore: avoid_print
    print('isolate: ' + (err != null
        ? 'FAILED  ' + err
        : 'OK  轮廓点 ' + (got!.length ~/ 2).toString()));

    // easing 曲线影响：radius = size * easing(0.5 - thinning*(0.5 - p))
    final List<ui.Offset> pts = <ui.Offset>[
      for (int i = 0; i < 200; i++) ui.Offset(i * 1.6, math.sin(i / 26) * 12),
    ];
    final List<double> pr = <double>[
      for (int i = 0; i < 200; i++) 0.15 + 0.85 * math.sin(i / 200 * math.pi),
    ];
    // 三种曲线：线性 / 软（轻压更粗）/ 硬（重压才粗）
    final Map<String, double Function(double)> curves = <String, double Function(double)>{
      'linear': (double t) => t,
      'soft  ': (double t) => math.pow(t, 0.45).toDouble(),
      'hard  ': (double t) => math.pow(t, 2.6).toDouble(),
    };
    final StringBuffer b = StringBuffer('easing 对同一笔的宽度影响');
    curves.forEach((String name, double Function(double) f) {
      final List<ui.Offset> o = getStroke(
        <PointVector>[
          for (int i = 0; i < pts.length; i++)
            PointVector(pts[i].dx, pts[i].dy, pr[i]),
        ],
        options: StrokeOptions(
          size: 6.0,
          thinning: 0.75,
          simulatePressure: false,
          isComplete: true,
          easing: f,
        ),
      );
      // 用多边形面积 / 周长粗算平均笔宽
      double area = 0;
      for (int i = 0; i < o.length; i++) {
        final ui.Offset a = o[i];
        final ui.Offset c = o[(i + 1) % o.length];
        area += a.dx * c.dy - c.dx * a.dy;
      }
      area = area.abs() / 2;
      double len = 0;
      for (int i = 1; i < pts.length; i++) {
        len += (pts[i] - pts[i - 1]).distance;
      }
      b.write('\n  ' + name + '  平均笔宽 ' +
          (area / len).toStringAsFixed(3) + 'px');
    });
    // ignore: avoid_print
    print(b.toString());

    expect(err, isNull);
  });
}