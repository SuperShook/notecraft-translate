import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RSTransform;
import 'package:flutter_test/flutter_test.dart';

ui.Image tip(int n) {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawCircle(Offset(n / 2, n / 2), n / 2, Paint()
    ..shader = ui.Gradient.radial(Offset(n / 2, n / 2), n / 2,
        <Color>[const Color(0xFF000000), const Color(0x00000000)]));
  return rec.endRecording().toImageSync(n, n);
}

const double kTip = 128;

/// 每帧只为「新增的点」生成 stamp —— 这是实时的真实工作量。
void frame(Canvas c, ui.Image img, List<Offset> pts, List<double> prs,
    double baseSize, double spacing) {
  final List<RSTransform> xf = <RSTransform>[];
  final List<Rect> rects = <Rect>[];
  for (int i = 0; i < pts.length; i++) {
    final double sc = (0.25 + 0.75 * prs[i]) * baseSize / kTip;
    xf.add(RSTransform.fromComponents(rotation: 0, scale: sc,
        anchorX: 0, anchorY: 0,
        translateX: pts[i].dx - kTip * sc / 2,
        translateY: pts[i].dy - kTip * sc / 2));
    rects.add(const Rect.fromLTWH(0, 0, kTip, kTip));
  }
  c.drawAtlas(img, xf, rects, <Color>[], null, null, Paint());
}

double ms(int iter, void Function() f) {
  for (int i = 0; i < 30; i++) {
    f();
  }
  final sw = Stopwatch()..start();
  for (int i = 0; i < iter; i++) {
    f();
  }
  sw.stop();
  return sw.elapsedMicroseconds / 1000 / iter;
}

String f2(double v) => v.toStringAsFixed(3);

void main() {
  test('brush record', () {
    final ui.Image img = tip(128);

    print('=== 暖机后：一次 drawAtlas 的录制开销 ===');
    for (final n in <int>[30, 60, 120, 300, 1000]) {
      final List<Offset> pts = <Offset>[
        for (int i = 0; i < n; i++) Offset(40.0 + i * 0.8, 300 + math.sin(i * 0.1) * 20)
      ];
      final List<double> prs = <double>[
        for (int i = 0; i < n; i++) 0.3 + 0.7 * math.sin(math.pi * i / n)
      ];
      final double t = ms(200, () {
        final ui.PictureRecorder r = ui.PictureRecorder();
        final Canvas c = Canvas(r);
        frame(c, img, pts, prs, 9.0, 0.7);
        r.endRecording().dispose();
      });
      print('  n=' + n.toString().padLeft(5) + '  ' + f2(t) + ' ms');
    }

    print('');
    print('=== 加上重采样（按 spacing 沿折线插值）后 ===');
    for (final seg in <int>[20, 60, 120]) {
      final List<Offset> pts = <Offset>[
        for (int i = 0; i < seg; i++) Offset(40.0 + i * 1.6, 300 + math.sin(i * 0.2) * 20)
      ];
      final List<double> prs = <double>[
        for (int i = 0; i < seg; i++) 0.6
      ];
      final double t = ms(200, () {
        final List<Offset> path = <Offset>[];
        final List<double> pathP = <double>[];
        for (int i = 1; i < pts.length; i++) {
          final double d = (pts[i] - pts[i - 1]).distance;
          final int steps = math.max(1, (d / 0.7).ceil());
          for (int s = 0; s < steps; s++) {
            final double u = s / steps;
            path.add(Offset.lerp(pts[i - 1], pts[i], u)!);
            pathP.add(prs[i]);
          }
        }
        final ui.PictureRecorder r = ui.PictureRecorder();
        final Canvas c = Canvas(r);
        frame(c, img, path, pathP, 9.0, 0.7);
        r.endRecording().dispose();
      });
      print('  ' + seg.toString().padLeft(4) + ' 个输入点 → ' + f2(t) + ' ms');
    }

    img.dispose();
  });
}
