import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

/// 一个很小的点（和用户"点了个小点儿"等价）。
FreehandStroke _dot(List<EraseTrace> traces) => FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 3,
      points: <ui.Offset>[
        const ui.Offset(100, 100), const ui.Offset(101, 100),
        const ui.Offset(101, 101),
      ],
      pressures: <double>[1, 1, 1],
      traces: traces,
    );

/// 一条又细又长的笔迹（最容易"量不出来"的形态）。
FreehandStroke _hair(List<EraseTrace> traces) => FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 1.5,
      points: <ui.Offset>[for (int i = 0; i < 200; i++) ui.Offset(i * 2.0, 100)],
      pressures: <double>[for (int i = 0; i < 200; i++) 0.6],
      traces: traces,
    );

void main() {
  test('小点与细长笔迹：擦光必须判死、留一点必须保留', () async {
    final bool dotGone = await pagedStrokeIsInvisible(
        _dot(<EraseTrace>[EraseTrace(<ui.Offset>[const ui.Offset(95, 100),
          const ui.Offset(106, 100)], 30)]), const Color(0xFF111111));
    final bool dotKeep = await pagedStrokeIsInvisible(
        _dot(<EraseTrace>[EraseTrace(<ui.Offset>[const ui.Offset(95, 100),
          const ui.Offset(99, 100)], 8)]), const Color(0xFF111111));
    final bool hairGone = await pagedStrokeIsInvisible(
        _hair(<EraseTrace>[EraseTrace(<ui.Offset>[const ui.Offset(-10, 100),
          const ui.Offset(410, 100)], 30)]), const Color(0xFF111111));
    // ignore: avoid_print
    print('TINY dotGone=' + dotGone.toString() +
        ' dotKeep=' + dotKeep.toString() +
        ' hairGone=' + hairGone.toString());
    expect(dotGone, isTrue, reason: '小点被擦光也必须能判死（否则永远删不掉）');
    expect(dotKeep, isFalse, reason: '小点还剩一点 ⟹ 保留');
    expect(hairGone, isTrue, reason: '细长笔迹擦光也要判死');
  });
}
