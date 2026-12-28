import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/history/global_undo.dart';
import 'package:notecraft/reader/history/undoable_step.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';

void main() {
  test('笔记树移动：值快照动作能撤销/重做，且提示不带书页', () {
    String tree = 'A → B';
    final ValueStep<String> step = ValueStep<String>(
      what: '移动',
      before: 'A → B',
      after: 'B → A',
      displayName: '行为三要素',
      onApply: (String v) => tree = v,
    );
    final GlobalUndoStack<UndoableStep> stack =
        GlobalUndoStack<UndoableStep>();
    tree = step.after;
    stack.push(step);
    final UndoableStep undone = stack.popForUndo()!;
    undone.revert();
    final String afterUndo = tree;
    final UndoableStep redone = stack.popForRedo()!;
    redone.apply();
    final String afterRedo = tree;
    final String text = UndoAction(
      verb: '撤销',
      what: '移动',
      pages: const <int>{},
      books: const <String>{},
      noteLabel: '行为三要素',
    ).describe(bookLabel: '福格行为模型');
    // ignore: avoid_print
    print('NOTESTEP undo=' + afterUndo + ' redo=' + afterRedo + ' text=' + text);
    expect(afterUndo, 'A → B', reason: '撤销回到改前的树');
    expect(afterRedo, 'B → A');
    expect(text, '撤销了笔记《行为三要素》的移动');
  });
}
