import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ui.Image makeTip(int n) {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  final p = Paint()
    ..shader = ui.Gradient.radial(Offset(n / 2, n / 2), n / 2,
        <Color>[const Color(0xFF000000), const Color(0x00000000)]);
  c.drawCircle(Offset(n / 2, n / 2), n / 2, p);
  return rec.endRecording().toImageSync(n, n);
}

double _ms(void Function() f, int iter) {
  f();
  final sw = Stopwatch()..start();
  for (int i = 0; i < iter; i++) {
    f();
  }
  sw.stop();
  return sw.elapsedMicroseconds / 1000 / iter;
}

String fmt(double v) => v.toStringAsFixed(3);

void main() {
  test('atlas', () {
    final tip = makeTip(128);
    const tipRect = Rect.fromLTWH(0, 0, 128, 128);

    print('=== A. drawAtlas stamp count (record only) ===');
    for (final n in <int>[200, 500, 1000, 2500, 5000, 10000]) {
      final rnd = math.Random(7);
      final rects = <Rect>[];
      for (int i = 0; i < n; i++) {
        rects.add(Rect.fromLTWH(rnd.nextDouble() * 420, rnd.nextDouble() * 630,
            2.0 + rnd.nextDouble() * 10.0, 2.0 + rnd.nextDouble() * 10.0));
      }
      final xs = <RSTransform>[
        for (final r in rects)
          RSTransform.fromComponents(rotation: 0, scale: r.width / 128,
              anchorX: 0, anchorY: 0, translateX: r.left, translateY: r.top)
      ];
      final t = _ms(() {
        final rc = ui.PictureRecorder();
        final cc = Canvas(rc);
        cc.drawAtlas(tip, xs, <Rect>[for (int i = 0; i < n; i++) tipRect],
            null, null, null, Paint());
        rc.endRecording().dispose();
      }, 20);
      print('  n=' + n.toString().padLeft(6) + '  record ' + fmt(t) + ' ms');
    }

    print('');
    print('=== B. draft stroke: stamps per frame ===');
    for (final pts in <int>[60, 150, 400, 1000]) {
      final rects = <Rect>[];
      for (int i = 0; i < pts; i++) {
        rects.add(Rect.fromLTWH(20.0 + i * 0.4 - 3,
            300.0 + math.sin(i * 0.1) * 40 - 3, 6, 6));
      }
      final xs = <RSTransform>[
        for (final r in rects)
          RSTransform.fromComponents(rotation: 0, scale: r.width / 128,
              anchorX: 0, anchorY: 0, translateX: r.left, translateY: r.top)
      ];
      final t = _ms(() {
        final rc = ui.PictureRecorder();
        final cc = Canvas(rc);
        cc.drawAtlas(tip, xs, <Rect>[for (int i = 0; i < pts; i++) tipRect],
            null, null, null, Paint());
        rc.endRecording().dispose();
      }, 60);
      print('  n=' + pts.toString().padLeft(5) + '  record ' + fmt(t) + ' ms');
    }

    print('');
    print('=== C. drawAtlas raster toImageSync 420x630 ===');
    for (final n in <int>[200, 1000, 2500, 5000]) {
      final rnd = math.Random(3);
      final rects = <Rect>[];
      for (int i = 0; i < n; i++) {
        rects.add(Rect.fromLTWH(rnd.nextDouble() * 420, rnd.nextDouble() * 630,
            2.0 + rnd.nextDouble() * 10.0, 2.0 + rnd.nextDouble() * 10.0));
      }
      final xs = <RSTransform>[
        for (final r in rects)
          RSTransform.fromComponents(rotation: 0, scale: r.width / 128,
              anchorX: 0, anchorY: 0, translateX: r.left, translateY: r.top)
      ];
      final sw = Stopwatch()..start();
      const iter = 10;
      for (int k = 0; k < iter; k++) {
        final rec = ui.PictureRecorder();
        final cc = Canvas(rec);
        cc.drawAtlas(tip, xs, <Rect>[for (int i = 0; i < n; i++) tipRect],
            null, null, null, Paint());
        rec.endRecording().toImageSync(420, 630).dispose();
      }
      sw.stop();
      print('  n=' + n.toString().padLeft(5) + '  raster ' +
          fmt(sw.elapsedMicroseconds / 1000 / iter) + ' ms');
    }

    print('');
    print('=== D. drawRawAtlas (pre-packed typed data) ===');
    for (final n in <int>[1000, 5000]) {
      final rnd = math.Random(3);
      final raw = Float32List(n * 4);
      final rects32 = Float32List(n * 4);
      for (int i = 0; i < n; i++) {
        final s = 2.0 + rnd.nextDouble() * 10.0;
        raw[i * 4] = s / 128;
        raw[i * 4 + 1] = 0;
        raw[i * 4 + 2] = rnd.nextDouble() * 420;
        raw[i * 4 + 3] = rnd.nextDouble() * 630;
        rects32[i * 4] = 0;
        rects32[i * 4 + 1] = 0;
        rects32[i * 4 + 2] = 128;
        rects32[i * 4 + 3] = 128;
      }
      final t = _ms(() {
        final rc = ui.PictureRecorder();
        final cc = Canvas(rc);
        cc.drawRawAtlas(tip, raw, rects32, null, null, null, Paint());
        rc.endRecording().dispose();
      }, 20);
      print('  n=' + n.toString().padLeft(5) + '  record ' + fmt(t) + ' ms');
    }

    tip.dispose();
  });
}
