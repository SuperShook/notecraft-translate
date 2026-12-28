import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke _line(InkTool tool, double y) => FreehandStroke(
      tool: tool, pane: 1, page: 0, bookKey: 'b', width: 3,
      points: <ui.Offset>[for (int i = 0; i < 40; i++) ui.Offset(10 + i * 2.0, y)],
      pressures: <double>[for (int i = 0; i < 40; i++) 0.7],
    );

/// 走一遍真实链路：开批 → 擦 → 判空 → 结束（判死的折叠进同一步）。
Future<void> _drag(InkController c, ui.Offset at, double r) async {
  c.beginEraseBatch();
  c.eraseMaskAlong(
    EraserSweep(pane: 1, page: 0, points: <ui.Offset>[at]),
    tolerance: r,
    blotAt: (ui.Offset o) => EraseCircle(at, r),
  );
  final Set<Stroke> gone = <Stroke>{};
  for (final FreehandStroke s in c.eraseBatchStrokes) {
    if (await pagedStrokeIsInvisible(s, const Color(0xFF111111))) gone.add(s);
  }
  c.endEraseBatch(drop: gone);
}

void main() {
  test('不变式：走完链路后，栈里不许留下看得见却被判死的笔迹', () async {
    final InkController c = InkController()..enabled = true;
    c.commit(_line(InkTool.pen, 30));
    c.commit(_line(InkTool.pen, 150));
    c.commit(_line(InkTool.highlighter, 270));
    c.commit(_line(InkTool.pen, 390));

    // 第 30 行：整条擦光（半径 60 覆盖全段）
    await _drag(c, const ui.Offset(50, 30), 60);
    // 第 70 行：只擦中间一小段
    await _drag(c, const ui.Offset(50, 150), 8);
    // 第 110 行（荧光笔）：整条擦光
    await _drag(c, const ui.Offset(50, 270), 60);

    final List<FreehandStroke> alive = c.strokes.whereType<FreehandStroke>().toList();
    int stillInvisible = 0;
    for (final FreehandStroke s in alive) {
      if (await pagedStrokeIsInvisible(s, const Color(0xFF111111))) stillInvisible++;
    }
    final int traces = alive.fold<int>(0, (int a, FreehandStroke s) => a + s.traces.length);
    // ignore: avoid_print
    print('INVARIANT alive=' + alive.length.toString() +
        ' stillInvisible=' + stillInvisible.toString() +
        ' traces=' + traces.toString());

    expect(stillInvisible, 0, reason: '判死的笔迹不许留在栈里');
    expect(alive.length, 2, reason: '两条整条擦光的被删掉，只剩被擦一小段的和没碰过的');
    expect(traces, 1, reason: '被擦光的两条连同它们的轨迹一起消失，只剩活着的这条的轨迹');

    // 再撤销一次：最近一步是被擦光的那条（含删除），应当整条回来
    c.undo();
    final int afterUndo = c.strokeCount;
    // ignore: avoid_print
    print('INVARIANT undo strokes=' + afterUndo.toString());
    expect(afterUndo, 3, reason: '撤销一次把荧光笔那条连擦痕一起还原');
  });
}
