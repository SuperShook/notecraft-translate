import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/brush_lab.dart';

/// 引擎 B（多边形 + 纹理）离屏快照：用来证明「不用印章也能拉开差距」。
void main() {
  testWidgets('导出引擎B快照', (WidgetTester tester) async {
    await tester.runAsync(() async {
      const Size size = Size(1400, 760);
      final ui.Image img = await debugRenderLab(size, engine: 1);
      final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.png);
      final File out = File('H:/DSH workspace/_lab/tex.png');
      out.parent.createSync(recursive: true);
      out.writeAsBytesSync(bd!.buffer.asUint8List());
      // ignore: avoid_print
      print('WROTE ${out.path} ${out.lengthSync()} bytes');
    });
  });
}