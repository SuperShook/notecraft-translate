import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/history/document_undo.dart';
import 'package:notecraft/reader/history/undoable_step.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';
import 'dart:ui' as ui;

void main() {
  test('一条栈装两类动作：墨迹与笔记树按时间顺序撤销', () {
    final InkController ink = InkController()..enabled = true;
    final DocumentUndo undo = DocumentUndo(ink);
    String tree = 'A';
    ink.commit(FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 2,
      points: <ui.Offset>[const ui.Offset(1, 1), const ui.Offset(9, 9)],
      pressures: <double>[1, 1],
    ));
    undo.push(
      ValueStep<String>(
        what: '移动',
        before: 'A',
        after: 'B',
        displayName: '行为三要素',
        onApply: (String v) => tree = v,
      ),
      verb: '撤销',
      noteLabel: '行为三要素',
    );
    tree = 'B';
    final int depth = undo.depth;
    undo.undo(); // 撤笔记移动
    final String afterFirst = tree;
    final int strokesAfterFirst = ink.strokeCount;
    undo.undo(); // 撤墨迹
    final int strokesAfterSecond = ink.strokeCount;
    // ignore: avoid_print
    print('MIXED depth=' + depth.toString() +
        ' tree=' + afterFirst +
        ' strokesAfterFirst=' + strokesAfterFirst.toString() +
        ' strokesAfterSecond=' + strokesAfterSecond.toString());
    expect(depth, 2);
    expect(afterFirst, 'A', reason: '第一次撤销撤的是笔记移动');
    expect(strokesAfterFirst, 1, reason: '墨迹还没被撤');
    expect(strokesAfterSecond, 0, reason: '再撤一次才轮到墨迹');
  });
}
