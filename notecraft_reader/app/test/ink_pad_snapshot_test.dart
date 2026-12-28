import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/ink_pad.dart';

/// 同一条中心线，三种驱动信号：压力扫过 / 侧锋扫过 / 两者都恒。
PadStroke _stroke(double y, int mode, {double width = 7.0}) {
  final PadStroke s = PadStroke(width: width, brush: 4);
  for (int i = 0; i <= 120; i++) {
    final double t = i / 120;
    final double x = 80 + t * 840;
    final double yy = y + 24 * math.sin(t * math.pi * 2);
    final double press = mode == 0
        ? 0.12 + 0.88 * t
        : mode == 1
            ? 1.0
            : 0.6;
    final double tilt = mode == 1 ? (math.pi / 4) * math.sin(t * math.pi) : 0.0;
    s.add(Offset(x, yy), press, tilt);
  }
  return s;
}

void main() {
  testWidgets('导出书写台快照', (WidgetTester tester) async {
    await tester.runAsync(() async {
      const int w = 1000;
      const int h = 800;
      final List<PadStroke> multi = <PadStroke>[
        _stroke(70, 0),
        _stroke(180, 1),
        _stroke(290, 2, width: 26.0),
      ];
      final List<PadStroke> band = <PadStroke>[
        _stroke(470, 0),
        _stroke(590, 1),
        _stroke(700, 2, width: 26.0),
      ];
      final ui.Image fibers = await makeFiberMask();
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final Canvas c = Canvas(rec);
      InkPadPainter(
        multi: multi,
        band: band,
        cur: null,
        curBand: false,
        tiltGain: 0.9,
        fibers: fibers,
        fiberAngle: 0.0,
      )
          .paint(c, const Size(1000, 800));
      final ByteData? bd = await (await rec.endRecording().toImage(w, h))
          .toByteData(format: ui.ImageByteFormat.png);
      final File out = File('H:/DSH workspace/_lab/inkpad.png');
      out.parent.createSync(recursive: true);
      out.writeAsBytesSync(bd!.buffer.asUint8List());
      // ignore: avoid_print
      print('WROTE ' + out.lengthSync().toString() + ' bytes');
    });
  });
}
