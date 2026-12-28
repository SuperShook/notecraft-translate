import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/brush_lab.dart';

void main() {
  testWidgets('导出实验台快照供人工检查', (WidgetTester tester) async {
    await tester.runAsync(() async {
      const Size size = Size(1400, 760);
      final ui.Image img = await debugRenderLab(size);
      final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.png);
      final File out = File('H:/DSH workspace/_lab/snapshot.png');
      out.parent.createSync(recursive: true);
      out.writeAsBytesSync(bd!.buffer.asUint8List());
      // ignore: avoid_print
      print('WROTE ${out.path} ${out.lengthSync()} bytes');
    });
  });
}
