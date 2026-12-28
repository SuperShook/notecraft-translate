import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/page_file.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

void main() {
  test('页文件 v2：轨迹往返不丢（擦痕必须能存下来）', () {
    final FreehandStroke s = FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 3, bookKey: 'bk', width: 2.5,
      color: const Color(0xFF123456),
      points: <ui.Offset>[for (int i = 0; i < 30; i++) ui.Offset(i * 1.5, 40)],
      pressures: <double>[for (int i = 0; i < 30; i++) 0.6],
      traces: <EraseTrace>[
        EraseTrace(<ui.Offset>[const ui.Offset(10, 40), const ui.Offset(25, 40)], 24),
      ],
    );
    final Uint8List bytes = encodePage(3, <FreehandStroke>[s]);
    final List<FreehandStroke> back =
        decodePage(bytes, page: 3, bookKey: 'bk', pane: 1);
    final FreehandStroke d = back.single;
    // ignore: avoid_print
    print('PAGEV2 bytes=' + bytes.length.toString() +
        ' traces=' + d.traces.length.toString() +
        ' w=' + (d.traces.isEmpty ? 0 : d.traces.first.width).toString() +
        ' circles=' + eraseCirclesOf(d).length.toString());
    expect(d.traces.length, 1);
    expect(d.traces.first.width, closeTo(24, 0.02));
    expect(d.traces.first.points.length, 2);
    expect(eraseCirclesOf(d), isNotEmpty);
  });
}
