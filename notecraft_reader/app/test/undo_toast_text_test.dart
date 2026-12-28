import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';

String ink(String verb, Set<int> pages, String what) => UndoAction(
      verb: verb, what: what, pages: pages, books: const <String>{'bk'})
    .describe(bookLabel: '福格行为模型');

void main() {
  test('提示文案：单页 / 多页 / 超三页 / 长书名 / 笔记类不带书页', () {
    final String one = ink('撤销', <int>{99}, '笔画');
    final String two = ink('撤销', <int>{11, 47}, '橡皮');
    final String many = ink('撤销', <int>{2, 6, 8, 99, 30}, '笔画');
    final String longName = UndoAction(
            verb: '重做',
            what: '笔画',
            pages: const <int>{0},
            books: const <String>{'bk'})
        .describe(bookLabel: '一本名字特别特别长的中文书');
    final String note = UndoAction(
            verb: '撤销',
            what: '移动',
            pages: const <int>{},
            books: const <String>{'bk'})
        .describe(bookLabel: '行为三要素');
    // ignore: avoid_print
    print('TOAST1 ' + one);
    // ignore: avoid_print
    print('TOAST2 ' + two);
    // ignore: avoid_print
    print('TOAST3 ' + many);
    // ignore: avoid_print
    print('TOAST4 ' + longName);
    // ignore: avoid_print
    print('TOAST5 ' + note);
    expect(one, '撤销了《福格行为模型》第 100 页的笔画');
    expect(two, '撤销了《福格行为模型》第 12、48 页的橡皮');
    expect(many, '撤销了《福格行为模型》第 3、7、9 等 5 页的笔画');
    expect(longName.startsWith('重做了《一本名字特别特别长的中文'), isTrue);
    expect(longName.contains('…'), isTrue, reason: '长书名要截断');
    expect(note, '撤销了笔记《行为三要素》的移动');
  });
}
