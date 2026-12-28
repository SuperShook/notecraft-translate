// 拖拽 / Tab / Shift+Tab / 删除 / 复制 / seq 排序稳定 —— 模型纯函数验收。
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/notes/notes_model.dart';

NotesNote _u(String id, String? parent, {int order = 0, int seq = 0}) =>
    NotesNote(id: id, kind: NotesNoteKind.user, label: id, parentId: parent, order: order, seq: seq);

void main() {
  group('排序稳定 (order, seq)', () {
    test('order 相同按创建序，不再按 id 字符串', () {
      final NotesTree t = NotesTree.empty
          .put(_u('zzz', null, order: 1000, seq: 1))
          .put(_u('aaa', null, order: 1000, seq: 2));
      final List<String> ids =
          t.childrenOf(null).map((NotesNote n) => n.id).toList();
      expect(ids, <String>['zzz', 'aaa']); // seq 1 在前，与 id 字母序相反
    });
  });

  group('moveNote 三段', () {
    late NotesTree t;
    setUp(() {
      t = NotesTree.empty
          .put(_u('a', null, order: 1000))
          .put(_u('b', null, order: 2000))
          .put(_u('c', null, order: 3000));
    });

    test('before：插到 b 前、同层', () {
      final NotesTree n = t.moveNote('c', targetId: 'b', side: NoteDropSide.before);
      expect(n['c']!.parentId, isNull);
      expect(n['c']!.order, greaterThan(n['a']!.order));
      expect(n['c']!.order, lessThan(n['b']!.order));
    });

    test('after：插到 b 后', () {
      final NotesTree n = t.moveNote('a', targetId: 'b', side: NoteDropSide.after);
      expect(n['a']!.parentId, isNull);
      expect(n['a']!.order, greaterThan(n['b']!.order));
      expect(n['a']!.order, lessThan(n['c']!.order));
    });

    test('into：成为 b 的子节点且排队尾', () {
      final NotesTree n = t.moveNote('a', targetId: 'b', side: NoteDropSide.into);
      expect(n['a']!.parentId, 'b');
      expect(n['a']!.order, n.orderForAppend('b') - 1000);
    });

    test('环：拖进自己的后代拒绝', () {
      NotesTree n = t.moveNote('b', targetId: 'a', side: NoteDropSide.into);
      n = n.moveNote('c', targetId: 'b', side: NoteDropSide.into);
      final NotesTree bad = n.moveNote('a', targetId: 'c', side: NoteDropSide.into);
      expect(bad['a']!.parentId, isNull); // 原样
    });
  });

  group('Tab / Shift+Tab', () {
    test('indent：a 成为前兄弟 b 的子节点', () {
      final NotesTree t = NotesTree.empty
          .put(_u('a', null, order: 1000))
          .put(_u('b', null, order: 2000));
      final NotesTree n = t.indentNote('b');
      expect(n['b']!.parentId, 'a');
    });

    test('indent 首个兄弟：原样', () {
      final NotesTree t = NotesTree.empty.put(_u('a', null));
      expect(t.indentNote('a')['a']!.parentId, isNull);
    });

    test('outdent：b 提回与父 a 同级、紧跟 a 后', () {
      NotesTree t = NotesTree.empty.put(_u('a', null, order: 1000)).put(_u('b', 'a'));
      final NotesTree n = t.outdentNote('b');
      expect(n['b']!.parentId, isNull);
      expect(n['b']!.order, greaterThan(n['a']!.order));
    });
  });

  group('删除 / 复制', () {
    test('删除含子树，书根不动，pin 落空清空', () {
      final NotesTree t = NotesTree.empty
          .put(NotesNote(id: 'r', kind: NotesNoteKind.book, label: 'R', parentId: null))
          .put(_u('a', 'r'))
          .put(_u('a1', 'a'))
          .put(_u('keep', 'r'));
      final (NotesTree, int) r = t.deleteNotes(<String>{'a'});
      expect(r.$2, 2); // a + a1
      expect(r.$1['a'], isNull);
      expect(r.$1['a1'], isNull);
      expect(r.$1['keep'], isNotNull);
      expect(r.$1['r'], isNotNull); // 书根不删
    });

    test('复制整子树到目标下，新 id 不撞源', () {
      final NotesTree t = NotesTree.empty
          .put(_u('a', null))
          .put(_u('a1', 'a'))
          .put(_u('dst', null));
      final (NotesTree, List<String>) r =
          t.copyNotesInto(<String>{'a'}, 'dst');
      expect(r.$2, hasLength(1));
      final String newRoot = r.$2.first;
      expect(newRoot, isNot('a'));
      expect(r.$1[newRoot]!.parentId, 'dst');
      // 子树也复制了：
      expect(
        r.$1.childrenOf(newRoot).map((NotesNote n) => n.label),
        contains('a1'),
      );
      expect(r.$1['a'], isNotNull); // 源还在
    });
  });
}
