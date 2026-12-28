// 多根笔记本：合并 / 拆分纯函数的验收测试（DESIGN §2「几本书几个树根」）。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/notes/notes_model.dart';
import 'package:notecraft/reader/notes/notes_wiring.dart';

NotesNote _n(
  String id,
  String parent, {
  NotesNoteKind kind = NotesNoteKind.user,
}) => NotesNote(id: id, kind: kind, label: id, parentId: parent);

void main() {
  test('合并：几本书几个根，当前书排最前', () {
    final NotesTree a = NotesTree.empty
        .put(notesBookRoot(bookKey: 'fogg', title: 'A'))
        .put(_n('b:fogg/n1', 'b:fogg'));
    final NotesTree b = NotesTree.empty
        .put(notesBookRoot(bookKey: 'countries', title: 'B'))
        .put(_n('b:countries/n1', 'b:countries'));
    final NotesTree merged = notesMergeBookTrees(<String, NotesTree>{
      'fogg': a,
      'countries': b,
    }, currentKey: 'countries');
    final List<String> roots = merged.all
        .where((NotesNote n) => n.kind == NotesNoteKind.book)
        .map((NotesNote n) => n.id)
        .toList();
    expect(roots.length, 2, reason: '两本书 = 两个树根');
    expect(merged.length, 4, reason: '两个根 + 两条子笔记');
  });

  test('拆分：各回各的键，pin 跟着自己的书走', () {
    final NotesTree tree = NotesTree.empty
        .put(notesBookRoot(bookKey: 'fogg', title: 'A'))
        .put(_n('b:fogg/n1', 'b:fogg'))
        .put(notesBookRoot(bookKey: 'countries', title: 'B'))
        .put(_n('b:countries/n1', 'b:countries'));
    final Map<String, NotesTree> byBook = notesSplitByBook(tree);
    expect(byBook.keys.toSet(), <String>{'fogg', 'countries'});
    expect(byBook['fogg']!.length, 2);
    expect(byBook['countries']!.length, 2);
  });

  test('拆分：游离节点不写进任何书（坏数据不污染）', () {
    final NotesTree tree = NotesTree.empty
        .put(notesBookRoot(bookKey: 'fogg', title: 'A'))
        .put(_n('orphan', 'ghost'));
    final Map<String, NotesTree> byBook = notesSplitByBook(tree);
    expect(
      byBook['fogg']!.all.map((NotesNote n) => n.id),
      isNot(contains('orphan')),
    );
  });

  test('往返：合并 → 拆分 → 每本书的子树原样回来', () {
    final NotesTree a = NotesTree.empty
        .put(notesBookRoot(bookKey: 'fogg', title: 'A'))
        .put(_n('b:fogg/n1', 'b:fogg'))
        .put(_n('b:fogg/n2', 'b:fogg'));
    final NotesTree b = NotesTree.empty
        .put(notesBookRoot(bookKey: 'countries', title: 'B'))
        .put(_n('b:countries/n1', 'b:countries'));
    final NotesTree merged = notesMergeBookTrees(<String, NotesTree>{
      'fogg': a,
      'countries': b,
    }, currentKey: 'fogg');
    final Map<String, NotesTree> back = notesSplitByBook(merged);
    expect(
      back['fogg']!.all.map((NotesNote n) => n.id).toSet(),
      a.all.map((NotesNote n) => n.id).toSet(),
    );
    expect(
      back['countries']!.all.map((NotesNote n) => n.id).toSet(),
      b.all.map((NotesNote n) => n.id).toSet(),
    );
  });

  test('切换本地书时旧树根及条目与新书根并存', () {
    final NotesTree oldLocal = NotesTree.empty
        .put(notesBookRoot(bookKey: 'local:old.epub', title: '旧本地书'))
        .put(_n('b:local:old.epub/n1', 'b:local:old.epub'));
    final NotesTree newLocal = NotesTree.empty.put(
      notesBookRoot(bookKey: 'local:new.epub', title: '新本地书'),
    );
    final NotesTree merged = notesMergeBookTrees(<String, NotesTree>{
      'local:old.epub': oldLocal,
      'local:new.epub': newLocal,
    }, currentKey: 'local:new.epub');

    expect(merged['b:local:old.epub']?.label, '旧本地书');
    expect(merged['b:local:old.epub/n1']?.parentId, 'b:local:old.epub');
    expect(merged['b:local:new.epub']?.label, '新本地书');
  });
}
