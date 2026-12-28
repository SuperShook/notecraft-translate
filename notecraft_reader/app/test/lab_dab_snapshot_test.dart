import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/dab_brush.dart';

List<Offset> _pts(double y, double len) {
  final List<Offset> o = <Offset>[];
  for (int i = 0; i < 110; i++) {
    final double t = i / 109;
    o.add(Offset(60 + t * len, y + 34 * math.sin(t * math.pi * 2)));
  }
  return o;
}

List<double> _pres(int n) {
  final List<double> o = <double>[];
  for (int i = 0; i < n; i++) {
    final double t = i / (n - 1);
    o.add(0.06 + 0.94 * math.pow(math.sin(t * math.pi), 0.55).toDouble());
  }
  return o;
}

void main() {
  testWidgets('导出印章笔快照', (WidgetTester tester) async {
    await tester.runAsync(() async {
      final Map<TipShape, List<ui.Image>> tips = await DabTips.ensureAll();
      const int w = 1400;
      const int h = 800;
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final Canvas c = Canvas(rec);
      c.drawColor(const Color(0xFFFAF8F3), BlendMode.src);
      for (int i = 0; i < DabBrushes.all.length; i++) {
        final DabSpec s = DabBrushes.all[i];
        final double y = 90 + i * 150.0;
        final List<Offset> pts = _pts(y, 900);
        paintDabStroke(
          canvas: c,
          pts: pts,
          pressures: _pres(pts.length),
          spec: s,
          scale: 3.2,
          tips: tips,
        );
      }
      final ByteData? bd =
          await (await rec.endRecording().toImage(w, h)).toByteData(
        format: ui.ImageByteFormat.png,
      );
      final File out = File('H:/DSH workspace/_lab/dab.png');
      out.parent.createSync(recursive: true);
      out.writeAsBytesSync(bd!.buffer.asUint8List());
      // ignore: avoid_print
      print('WROTE ${out.lengthSync()} bytes');
    });
  });
}
