import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/page_file.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

void main() {
  test('页文件：奇数点 + 压力 + 轨迹（会造成非 2 字节对齐）也能解码', () {
    final FreehandStroke s = FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 1, bookKey: 'bk', width: 2,
      color: const Color(0xFF000000),
      points: <ui.Offset>[for (int i = 0; i < 5; i++) ui.Offset(i * 3.0, 7)],
      pressures: <double>[for (int i = 0; i < 5; i++) 0.5],
      traces: <EraseTrace>[
        EraseTrace(<ui.Offset>[const ui.Offset(1, 7), const ui.Offset(9, 7)], 20),
      ],
    );
    final Uint8List bytes = encodePage(1, <FreehandStroke>[s]);
    final List<FreehandStroke> back =
        decodePage(bytes, page: 1, bookKey: 'bk', pane: 1);
    // ignore: avoid_print
    print('ALIGN bytes=' + bytes.length.toString() +
        ' strokes=' + back.length.toString() +
        ' pts=' + (back.isEmpty ? 0 : back.first.points.length).toString() +
        ' traces=' + (back.isEmpty ? 0 : back.first.traces.length).toString());
    expect(back.length, 1);
    expect(back.first.points.length, 5);
    expect(back.first.traces.length, 1);
  });
}
