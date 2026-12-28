import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/tools/ink_history_v2.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke _s(int masks) => FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 3,
      points: <ui.Offset>[for (int i = 0; i < 20; i++) ui.Offset(100 + i * 2.0, 100)],
      pressures: <double>[for (int i = 0; i < 20; i++) 0.5],
      erased: <EraseCircle>[
        for (int i = 0; i < masks; i++) EraseCircle(ui.Offset(100.0 + i * 5, 100), 8),
      ],
    );

int _masks(InkHistoryV2 h) =>
    h.strokes.whereType<FreehandStroke>().fold<int>(0, (a, s) => a + s.erased.length);

void main() {
  test('v2：同一笔迹擦两次 → 撤销一次退第二刀 → 再撤销退第一刀 → 第三次才删笔迹', () {
    final InkHistoryV2 h = InkHistoryV2();
    final FreehandStroke a0 = _s(0);
    h.push(<Stroke>[a0]);
    final FreehandStroke a1 = _s(3);
    h.erase(<Stroke>[a0], <Stroke>[a1]);
    final FreehandStroke a2 = _s(6);
    h.erase(<Stroke>[a1], <Stroke>[a2]);
    final int both = _masks(h);
    h.undo();
    final int afterFirst = _masks(h);
    h.undo();
    final int afterSecond = _masks(h);
    final int strokesAfterSecond = h.strokes.length;
    h.undo();
    final int strokesAfterThird = h.strokes.length;
    // ignore: avoid_print
    print('V2 both=$both -> $afterFirst -> $afterSecond strokes=$strokesAfterSecond -> $strokesAfterThird');
    expect(afterFirst, 3, reason: '第一次撤销回到第一刀之后的版本');
    expect(afterSecond, 0, reason: '第二次撤销把第一刀也退掉');
    expect(strokesAfterSecond, 1, reason: '两次撤销后笔迹还在');
    expect(strokesAfterThird, 0, reason: '第三次撤销才把笔迹撤掉');
  });
}
