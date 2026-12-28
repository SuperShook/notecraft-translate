import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

void main() {
  test('一次橡皮拖动 = 一步：擦除和「判死后删除」合成同一步', () {
    final InkController c = InkController()..enabled = true;
    c.commit(FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 3,
      points: <ui.Offset>[for (int i = 0; i < 40; i++) ui.Offset(i * 2.0, 50)],
      pressures: <double>[for (int i = 0; i < 40; i++) 0.5],
    ));
    final int before = c.undoDepth;
    final FreehandStroke victim = c.strokes.first as FreehandStroke;
    c.beginEraseBatch();
    c.eraseMaskAlong(
      EraserSweep(pane: 1, page: 0, points: <ui.Offset>[const ui.Offset(20, 50)]),
      tolerance: 12,
      blotAt: (ui.Offset o) => EraseCircle(const ui.Offset(20, 50), 12),
    );
    final FreehandStroke after = c.eraseBatchStrokes.single;
    c.endEraseBatch(drop: <Stroke>{after});
    final int afterCommit = c.undoDepth;
    final int strokesAfter = c.strokeCount;
    c.undo();
    final int strokesUndo = c.strokeCount;
    // ignore: avoid_print
    print('ONESTEP before=' + before.toString() +
        ' afterCommit=' + afterCommit.toString() +
        ' strokesAfter=' + strokesAfter.toString() +
        ' strokesUndo=' + strokesUndo.toString());
    expect(afterCommit, before + 1, reason: '整次拖动只加一步');
    expect(strokesAfter, 0, reason: '判死的笔迹在一步里就消失');
    expect(strokesUndo, 1, reason: '撤销一次就整条回来（不用按两下）');
    expect(victim.points.length, 40);
  });
}
