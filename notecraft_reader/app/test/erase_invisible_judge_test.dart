import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke _line(List<EraseCircle> masks) => FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 4,
      points: <ui.Offset>[for (int i = 0; i < 60; i++) ui.Offset(10 + i * 2.0, 100)],
      pressures: <double>[for (int i = 0; i < 60; i++) 0.8],
      erased: masks,
    );

void main() {
  test('判空：遮罩盖满 → 看不见；只盖一半 → 仍看得见', () async {
    final List<EraseCircle> full = <EraseCircle>[
      for (int x = 0; x <= 140; x += 10)
        EraseCircle(ui.Offset(x.toDouble(), 100), 12, halfH: 40),
    ];
    final List<EraseCircle> half = <EraseCircle>[
      for (int x = 0; x <= 60; x += 10)
        EraseCircle(ui.Offset(x.toDouble(), 100), 12, halfH: 40),
    ];
    final bool goneFull =
        await pagedStrokeIsInvisible(_line(full), const Color(0xFF111111));
    final bool goneHalf =
        await pagedStrokeIsInvisible(_line(half), const Color(0xFF111111));
    // ignore: avoid_print
    print('JUDGE full=' + goneFull.toString() + ' half=' + goneHalf.toString());
    expect(goneFull, isTrue, reason: '整条被盖住 ⟹ 判为看不见');
    expect(goneHalf, isFalse, reason: '只盖一半 ⟹ 仍看得见，不许删');
  });
}
