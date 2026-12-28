import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke _stroke() => FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 4,
      points: <ui.Offset>[for (int i = 0; i < 50; i++) ui.Offset(10 + i * 2.0, 100)],
      pressures: <double>[for (int i = 0; i < 50; i++) 0.8],
    );

EraseTrace _sweep(double x0, double x1) =>
    EraseTrace(<ui.Offset>[ui.Offset(x0, 100), ui.Offset(x1, 100)], 30);

void main() {
  test('删除的验收：盖满→判死→真删（轨迹随之消失）；盖一半→保留', () async {
    final FreehandStroke kept = _stroke().withTraces(<EraseTrace>[_sweep(-20, 60)]);
    final FreehandStroke dead = _stroke().withTraces(<EraseTrace>[_sweep(-20, 140)]);
    final bool keptInvisible =
        await pagedStrokeIsInvisible(kept, const Color(0xFF111111));
    final bool deadInvisible =
        await pagedStrokeIsInvisible(dead, const Color(0xFF111111));

    final InkController c = InkController();
    c.commit(kept);
    c.commit(dead);
    final List<FreehandStroke> visible =
        c.strokes.whereType<FreehandStroke>().toList();
    final FreehandStroke deadNow = visible.firstWhere((FreehandStroke s) =>
        s.traces.isNotEmpty && s.traces.first.points.last.dx > 100);
    c.eraseStrokes(<Stroke>[deadNow]);
    final int afterCount = c.strokeCount;
    final int tracesLeft = c.strokes
        .whereType<FreehandStroke>()
        .fold<int>(0, (int a, FreehandStroke s) => a + s.traces.length);
    c.undo();
    final int afterUndo = c.strokeCount;
    // ignore: avoid_print
    print('ACCEPT keptInvisible=' + keptInvisible.toString() +
        ' deadInvisible=' + deadInvisible.toString() +
        ' afterDelete=' + afterCount.toString() +
        ' tracesLeft=' + tracesLeft.toString() +
        ' afterUndo=' + afterUndo.toString());
    expect(keptInvisible, isFalse, reason: '只盖一半不许删');
    expect(deadInvisible, isTrue, reason: '盖满必须判死');
    expect(afterCount, 1, reason: '死的那条被真的删掉');
    expect(tracesLeft, 1, reason: '剩下的轨迹属于活着的那条，不应连带消失');
    expect(afterUndo, 2, reason: '撤销一次把它连轨迹一起还原');
  });
}
