import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke _short() => FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 3,
      points: <ui.Offset>[for (int i = 0; i < 12; i++) ui.Offset(100 + i * 2.0, 100)],
      pressures: <double>[for (int i = 0; i < 12; i++) 0.5],
    );

void main() {
  test('擦掉整条笔迹 → 撤销一次：笔迹整条回来（与擦半截同一条路）', () {
    final InkController c = InkController()..enabled = true;
    c.commit(_short());
    c.beginEraseBatch();
    for (int i = 0; i < 12; i++) {
      final double x = 100 + i * 2.0;
      c.eraseMaskAlong(
        EraserSweep(pane: 1, page: 0, points: <ui.Offset>[ui.Offset(x, 100)]),
        tolerance: 12,
        blotAt: (ui.Offset o) => EraseCircle(ui.Offset(x, 100), 12),
      );
    }
    c.endEraseBatch();
    c.undo();
    final List<Stroke> back = c.strokes;
    // ignore: avoid_print
    print('WHOLE n=' + back.length.toString() +
        ' masks=' + (back.isEmpty ? -1 : (back.first as FreehandStroke).erased.length).toString());
    expect(back.length, 1, reason: '撤销后笔迹必须还在');
    expect((back.first as FreehandStroke).erased, isEmpty, reason: '遮罩必须清空');
  });
}
