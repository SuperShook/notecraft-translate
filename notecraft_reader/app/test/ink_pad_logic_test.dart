import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/ink_pad.dart';

/// 防抖：distance=0 必须原样返回；开着时把锯齿压小。
void main() {
  test('Stabilizer off = identity', () {
    final Stabilizer s = Stabilizer(distance: 0);
    const Offset p = Offset(10, 10);
    expect(s.push(p), p);
    expect(s.push(const Offset(50, 40)), const Offset(50, 40));
  });

  test('Stabilizer smooths a zigzag', () {
    final Stabilizer s = Stabilizer(distance: 24);
    final List<Offset> raw = <Offset>[];
    final List<Offset> out = <Offset>[];
    for (int i = 0; i < 40; i++) {
      final Offset p = Offset(i * 2.0, i.isEven ? 0.0 : 6.0);
      raw.add(p);
      out.add(s.push(p));
    }
    double dev(List<Offset> pts) {
      double m = 0;
      for (int i = 2; i < pts.length; i++) {
        final double d = ((pts[i] - pts[i - 1]).dy - (pts[i - 1] - pts[i - 2]).dy).abs();
        if (d > m) m = d;
      }
      return m;
    }

    expect(dev(out), lessThan(dev(raw)));
    // 端点必须原地不动，不然笔迹会漂移。
    expect(out.first, raw.first);
  });

  test('PressureTune endpoints and gamma', () {
    const PressureTune lin = PressureTune();
    expect(lin.at(0), 0);
    expect(lin.at(1), 1);
    expect(lin.at(0.5), closeTo(0.5, 1e-9));

    const PressureTune hard = PressureTune(gamma: 2);
    expect(hard.at(0.5), closeTo(0.25, 1e-9));

    const PressureTune lift = PressureTune(lo: 0.2, hi: 0.8, gamma: 1);
    expect(lift.at(0.2), 0);
    expect(lift.at(0.8), 1);
    expect(lift.at(0.5), closeTo(0.5, 1e-9));
    expect(lift.at(0.1), 0);
    expect(lift.at(0.9), 1);
  });

  /// 回归：单点笔迹 + 毛笔（_hairs 里 clamp(2, pts.length) 曾抛 ArgumentError，
  /// 异常穿进插件回调 → 进程 0xc000041d 退出）。
  testWidgets('single-point brush stroke renders', (WidgetTester tester) async {
    await tester.runAsync(() async {
      final PadStroke st = PadStroke(width: 7, brush: 4)..add(const Offset(40, 40), 0.5, 0);
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final Canvas c = Canvas(rec);
      InkPadPainter(
        multi: <PadStroke>[],
        band: <PadStroke>[st],
        cur: st,
        curBand: true,
        tiltGain: 1.2,
        fibers: null,
        fiberAngle: 0,
      ).paint(c, const Size(200, 120));
      final ui.Image img = await rec
          .endRecording()
          .toImage(200, 120);
      final ByteData? bytes = await img.toByteData(format: ui.ImageByteFormat.png);
      expect(bytes, isNotNull);
      for (final PadStroke s in <PadStroke>[st]) {
        expect(halfWsOf(s, 1.2, 0), isNotEmpty);
      }
    });
  });
}
