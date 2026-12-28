import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

/// 一次轻点：只有 1 个点（这是纸上能落下的最小墨）。
FreehandStroke _tap(List<EraseTrace> traces) => FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 3,
      points: <ui.Offset>[const ui.Offset(100, 100)],
      pressures: <double>[1],
      traces: traces,
    );

/// 两个点：最短的一划。
FreehandStroke _dash(List<EraseTrace> traces) => FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 3,
      points: <ui.Offset>[const ui.Offset(100, 100), const ui.Offset(103, 100)],
      pressures: <double>[1, 1],
      traces: traces,
    );

EraseTrace _blot(double x, double y, double r) =>
    EraseTrace(<ui.Offset>[ui.Offset(x, y)], r * 2);

void main() {
  test('最小墨（单点轻点 / 两点短划）：擦光要判死，留一点要保留', () async {
    final bool tapGone = await pagedStrokeIsInvisible(
        _tap(<EraseTrace>[_blot(100, 100, 20)]), const Color(0xFF111111));
    final bool dashGone = await pagedStrokeIsInvisible(
        _dash(<EraseTrace>[_blot(101, 100, 20)]), const Color(0xFF111111));
    final bool dashKeep = await pagedStrokeIsInvisible(
        _dash(<EraseTrace>[_blot(96, 100, 1.0)]), const Color(0xFF111111));
    // ignore: avoid_print
    print('MININK tapGone=' + tapGone.toString() +
        ' dashGone=' + dashGone.toString() +
        ' dashKeep=' + dashKeep.toString());
    expect(tapGone, isTrue, reason: '单点轻点被擦掉也必须判得出来');
    expect(dashGone, isTrue);
    expect(dashKeep, isFalse, reason: '只擦掉旁边一点点 ⟹ 保留');
  });
}
