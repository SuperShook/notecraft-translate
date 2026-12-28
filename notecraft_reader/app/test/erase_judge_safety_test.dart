import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke _s(InkTool tool, List<EraseTrace> traces) => FreehandStroke(
      tool: tool, pane: 1, page: 0, bookKey: 'b', width: 4,
      points: <ui.Offset>[for (int i = 0; i < 50; i++) ui.Offset(10 + i * 2.0, 100)],
      pressures: <double>[for (int i = 0; i < 50; i++) 0.8],
      traces: traces,
    );

EraseTrace _cover(double x0, double x1, {double w = 40}) =>
    EraseTrace(<ui.Offset>[ui.Offset(x0, 100), ui.Offset(x1, 100)], w);

void main() {
  test('判空安全：高亮笔同样生效；留 4pt 可见墨时绝不判死', () async {
    final bool hlFull = await pagedStrokeIsInvisible(
        _s(InkTool.highlighter, <EraseTrace>[_cover(-20, 140)]),
        const Color(0xFF111111));
    final bool hlHalf = await pagedStrokeIsInvisible(
        _s(InkTool.highlighter, <EraseTrace>[_cover(-20, 60)]),
        const Color(0xFF111111));
    // 末尾留 4pt 没盖住：那点墨看得见，绝不能删
    final bool tail = await pagedStrokeIsInvisible(
        _s(InkTool.pen, <EraseTrace>[_cover(-20, 84)]),
        const Color(0xFF111111));
    // ignore: avoid_print
    print('JUDGE2 hlFull=' + hlFull.toString() +
        ' hlHalf=' + hlHalf.toString() +
        ' tailVisible=' + tail.toString());
    expect(hlFull, isTrue, reason: '荧光笔被盖满也必须判死（判据要和绘制一致）');
    expect(hlHalf, isFalse);
    expect(tail, isFalse, reason: '还剩 4pt 可见墨 ⟹ 不许删');
  });
}
