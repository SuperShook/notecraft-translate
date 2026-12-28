import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';

void main() {
  test('自由画布（freespace）与笔记类文案：都不带书和页', () {
    final String board = UndoAction(
      verb: '撤销',
      what: '笔画',
      pages: const <int>{},
      books: const <String>{},
      boardLabel: '自由画布 1',
    ).describe(bookLabel: '随便');
    final String note = UndoAction(
      verb: '撤销',
      what: '移动',
      pages: const <int>{},
      books: const <String>{'bk'},
    ).describe(bookLabel: '行为三要素');
    final String ink = UndoAction(
      verb: '撤销',
      what: '橡皮',
      pages: const <int>{11},
      books: const <String>{'bk'},
    ).describe(bookLabel: '福格行为模型');
    // ignore: avoid_print
    print('TOAST6 ' + board);
    // ignore: avoid_print
    print('TOAST7 ' + note);
    // ignore: avoid_print
    print('TOAST8 ' + ink);
    expect(board, '撤销了《自由画布 1》上的笔画');
    expect(note, '撤销了笔记《行为三要素》的移动');
    expect(ink, '撤销了《福格行为模型》第 12 页的橡皮');
  });
}
