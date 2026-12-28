import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/page_file.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

void main() {
  test('页文件：编码 → 解码 → 字段一致（坐标误差 ≤0.01）', () {
    final FreehandStroke s = FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 3, bookKey: 'bk', width: 2.5,
      color: const Color(0xFF123456),
      points: <ui.Offset>[for (int i = 0; i < 40; i++) ui.Offset(10 + i * 1.37, 20 + i * 0.61)],
      pressures: <double>[for (int i = 0; i < 40; i++) (i % 10) / 10],
      erased: <EraseCircle>[
        EraseCircle(const ui.Offset(30, 20), 8),
        EraseCircle(const ui.Offset(50, 22), 6, halfH: 4, corner: 2),
      ],
    );
    final Uint8List bytes = encodePage(3, <FreehandStroke>[s]);
    final List<FreehandStroke> back = decodePage(bytes, page: 3, bookKey: 'bk', pane: 1);
    expect(back.length, 1);
    final FreehandStroke d = back.first;
    expect(d.points.length, s.points.length);
    expect(d.pressures!.length, s.pressures!.length);
    expect(d.erased.length, s.erased.length);
    expect(d.width, closeTo(2.5, 0.01));
    expect(d.color!.toARGB32(), 0xFF123456);
    double maxErr = 0;
    for (int i = 0; i < s.points.length; i++) {
      final double e = (d.points[i] - s.points[i]).distance;
      if (e > maxErr) maxErr = e;
    }
    // ignore: avoid_print
    print('PAGEFILE bytes=' + bytes.length.toString() +
        ' maxCoordErr=' + maxErr.toStringAsFixed(4) +
        ' masks=' + d.erased.length.toString());
    expect(maxErr, lessThan(0.011));
  });
}
