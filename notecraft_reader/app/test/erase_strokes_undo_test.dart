import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

void main() {
  test('判空删除：一步删掉一条笔迹，撤销能整条还回来', () {
    final InkController c = InkController();
    c.commit(FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 3,
      points: <ui.Offset>[for (int i = 0; i < 20; i++) ui.Offset(i * 3.0, 40)],
      pressures: <double>[for (int i = 0; i < 20; i++) 0.5],
    ));
    final Stroke victim = c.strokes.first;
    c.eraseStrokes(<Stroke>[victim]);
    final int afterDelete = c.strokeCount;
    c.undo();
    final int afterUndo = c.strokeCount;
    // ignore: avoid_print
    print('DELSTROKE afterDelete=' + afterDelete.toString() +
        ' afterUndo=' + afterUndo.toString() +
        ' canRedo=' + c.canRedo.toString());
    expect(afterDelete, 0);
    expect(afterUndo, 1, reason: '撤销一次整条回来');
  });
}
