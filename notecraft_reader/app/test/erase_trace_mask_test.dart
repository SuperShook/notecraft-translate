import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke _line(List<EraseTrace> traces) => FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 4,
      points: <ui.Offset>[for (int i = 0; i < 60; i++) ui.Offset(10 + i * 2.0, 100)],
      pressures: <double>[for (int i = 0; i < 60; i++) 0.8],
      traces: traces,
    );

EraseTrace _sweep(double x0, double x1) => EraseTrace(
      <ui.Offset>[ui.Offset(x0, 100), ui.Offset(x1, 100)], 26);

void main() {
  test('轨迹（不存圆）也能被展开成遮罩并被判空', () async {
    final bool full = await pagedStrokeIsInvisible(
        _line(<EraseTrace>[_sweep(-20, 160)]), const Color(0xFF111111));
    final bool half = await pagedStrokeIsInvisible(
        _line(<EraseTrace>[_sweep(-20, 70)]), const Color(0xFF111111));
    final int circles =
        eraseCirclesOf(_line(<EraseTrace>[_sweep(-20, 160)])).length;
    // ignore: avoid_print
    print('TRACEMASK full=' + full.toString() + ' half=' + half.toString() +
        ' circles=' + circles.toString());
    expect(full, isTrue);
    expect(half, isFalse);
    expect(circles, greaterThan(10), reason: '轨迹展开成圆，圆心距不超半径×0.4');
  });
}
