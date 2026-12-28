import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';

void main() {
  test('跨页提示：本页不提示、别页提示，文字带书名和页码', () {
    const UndoAction a = UndoAction(
      verb: '撤销', what: '笔画', pages: <int>{99}, books: <String>{'bk'});
    final bool samePage = a.isElsewhere(bookKey: 'bk', page: 99);
    final bool otherPage = a.isElsewhere(bookKey: 'bk', page: 9);
    final bool otherBook = a.isElsewhere(bookKey: 'x', page: 99);
    final String text = a.describe(bookLabel: '福格行为模型');
    // ignore: avoid_print
    print('TOAST same=' + samePage.toString() +
        ' other=' + otherPage.toString() +
        ' otherBook=' + otherBook.toString() +
        ' text=' + text);
    expect(samePage, isFalse, reason: '本页的操作不提示');
    expect(otherPage, isTrue);
    expect(otherBook, isTrue);
    expect(text, '撤销了《福格行为模型》第 100 页的笔画');
  });
}
