import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/ink_pad.dart';

/// 单页 + 铅笔颗粒：确认 A 区（轮廓）也能看到石墨颗粒。
void main() {
  testWidgets('铅笔颗粒落在轮廓里', (WidgetTester tester) async {
    await tester.runAsync(() async {
      const int w = 1000;
      const int h = 600;
      final ui.Image grain = await makeGrainMask();
      final List<PadStroke> strokes = <PadStroke>[
        for (int i = 0; i < 3; i++)
          PadStroke(width: 3.0 + i * 2.5, brush: 2)
            ..add(Offset(60, 140.0 + i * 150), 0.35, 0)
            ..add(Offset(320, 80.0 + i * 150), 0.7, 0)
            ..add(Offset(660, 160.0 + i * 150), 1.0, 0)
            ..add(Offset(900, 110.0 + i * 150), 0.55, 0),
      ];
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final Canvas c = Canvas(rec);
      InkPadPainter(
        multi: strokes,
        band: <PadStroke>[],
        cur: null,
        curBand: false,
        tiltGain: 1.2,
        fibers: null,
        fiberAngle: 0,
        compare: false,
        grain: grain,
      ).paint(c, const Size(1000, 600));
      final ui.Image img = await rec.endRecording().toImage(w, h);
      final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.png);
      final File out = File('H:/DSH workspace/_lab/grain.png');
      out.parent.createSync(recursive: true);
      out.writeAsBytesSync(bd!.buffer.asUint8List());
      // ignore: avoid_print
      print('WROTE ' + out.lengthSync().toString() + ' bytes');
    });
  });
}
