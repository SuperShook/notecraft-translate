import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/tools/ink_history_v2.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke _s(int i) => FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 2,
      points: <ui.Offset>[ui.Offset(i * 5.0, 10), ui.Offset(i * 5.0, 30)],
      pressures: <double>[1, 1],
    );

void main() {
  test('撤销栈超上限：掉出窗口的步必须压平进基线（不许把笔迹弄丢/弄回）', () {
    final InkHistoryV2 h = InkHistoryV2(maxDepth: 3);
    for (int i = 1; i <= 6; i++) {
      h.push(<Stroke>[_s(i)]);
    }
    final int visible = h.strokes.length;
    final int depth = h.undoDepth;
    // 连撤 3 次（栈内全部）
    for (int i = 0; i < 3; i++) {
      h.undo();
    }
    final int afterUndoAll = h.strokes.length;
    // ignore: avoid_print
    print('TRIM visible=' + visible.toString() +
        ' depth=' + depth.toString() +
        ' afterUndoAll=' + afterUndoAll.toString());
    expect(depth, 3, reason: '上限 3');
    expect(visible, 6, reason: '压平进基线的 3 步仍在画面上');
    expect(afterUndoAll, 3, reason: '撤到底只回退栈内那 3 步，基线的 3 条不许消失');
  });
}
