import 'package:flutter_ocr/toc/toc.dart';
import 'package:flutter_ocr/toc/toc_sequence.dart';
import 'package:flutter_test/flutter_test.dart';

TocNode n(String t, int? p, {int level = 1, List<TocNode>? kids}) =>
    TocNode(t, level, printPage: p, page: p, children: kids);

void main() {
  group('sortSiblingsByPage', () {
    test('已单调的序列一动不动', () {
      final items = <int>[1, 2, 3, 4];
      expect(sortSiblingsByPage<int>(items, (int v) => v), items);
    });

    test('两栏交错的页码被排回印刷顺序', () {
      // 左1,右1,左2,右2 …（两栏目录按行主序合并的典型形状）
      final items = <int>[36, 443, 37, 445, 38, 447];
      expect(
        sortSiblingsByPage<int>(items, (int v) => v),
        <int>[36, 37, 38, 443, 445, 447],
      );
    });

    test('书末附录重新起编：整段留在末尾，不被甩到最前', () {
      final items = <int>[1, 2, 3, 4, 5, 1, 2, 3];
      expect(
        sortSiblingsByPage<int>(items, (int v) => v),
        <int>[1, 2, 3, 4, 5, 1, 2, 3],
      );
    });

    test('重启段短于 minRestartRun 时按普通倒退排序', () {
      final items = <int>[10, 20, 30, 5];
      expect(
        sortSiblingsByPage<int>(items, (int v) => v, minRestartRun: 3),
        <int>[5, 10, 20, 30],
      );
    });

    test('没有页码的条目跟着前一条走，不丢不跑到最前', () {
      final items = <int?>[10, null, 5, 20];
      final out = sortSiblingsByPage<int?>(items, (int? v) => v);
      expect(out.length, 4);
      expect(out.toSet(), items.toSet());
      expect(out, <int?>[5, 10, null, 20]);
    });

    test('两条也要排（同层只有两章时同样会交错）', () {
      expect(sortSiblingsByPage<int>(<int>[9, 1], (int v) => v), <int>[1, 9]);
    });

    test('单条不排', () {
      final items = <int>[9];
      expect(sortSiblingsByPage<int>(items, (int v) => v), items);
    });
  });

  group('orderTreeByPage', () {
    test('只动同层兄弟，父子结构原样保留', () {
      final tree = <TocNode>[
        n('第二章', 30, kids: <TocNode>[n('2.2', 33, level: 2), n('2.1', 31, level: 2)]),
        n('第一章', 1),
      ];
      final out = orderTreeByPage(tree);
      expect(out.map((e) => e.title).toList(), <String>['第一章', '第二章']);
      expect(out[1].children.map((e) => e.title).toList(), <String>['2.1', '2.2']);
      expect(out[1].level, 1);
      expect(out[1].children.every((c) => c.level == 2), isTrue);
    });

    test('来源字段在重排后不丢', () {
      final tree = <TocNode>[
        TocNode('B', 1,
            titleSource: 'body', srcPageIndex: 7, originalTitle: 'B?'),
        TocNode('A', 1, titleSource: 'toc', srcPageIndex: 3),
      ];
      final out = orderTreeByPage(tree);
      expect(out.first.title, 'B');
      expect(out.first.titleSource, 'body');
      expect(out.first.srcPageIndex, 7);
      expect(out.first.originalTitle, 'B?');
    });
  });
}
