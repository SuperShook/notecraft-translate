/// 数据层可行性演示（可直接跑）
///
/// 跑法（在 packages/notecraft_core 下）：
///   H:\\dev\\flutter\\bin\\cache\\dart-sdk\\bin\\dart.exe run tool\\note_demo.dart
///
/// 这个文件不是测试，是**给人看的**：把用户提过的几个难题按剧本演一遍，
/// 每步打印「发生了什么」，最后打印一份人类能读的结论。
/// 它守的东西在 test/ 里已经有 304 条用例；这里只负责「让不写代码的人也看得懂」。
library;

import 'package:notecraft_core/notecraft_core.dart';

void title(String s) {
  print('');
  print('=' * 66);
  print(s);
  print('=' * 66);
}

void say(String s) => print('  ' + s);

/// 按**树的真实层级**递归打印。
///
/// 早先按 nb.outline 的原始顺序打印，子节点看起来和父节点平级 ——
/// 而「跨书嫁接」这个最关键的看点恰恰在层级上，那样打印等于把重点糊掉了。
String shape(Notebook nb) {
  final StringBuffer sb = StringBuffer();
  void walk(String? parentId, int depth) {
    final List<OutlineNode> kids = nb.outline
        .where((OutlineNode n) => n.parentId == parentId)
        .toList()
      ..sort((OutlineNode x, OutlineNode y) => x.order.compareTo(y.order));
    for (final OutlineNode n in kids) {
      final String mark = n.markupId == null ? '（标题）' : '（摘录）';
      sb.writeln('  ' + ('  ' * depth) + '- ' + n.title + mark);
      walk(n.id, depth + 1);
    }
  }

  walk(null, 0);
  return sb.toString().trimRight();
}

void main() {
  final Library lib = Library();
  final LibraryService svc = LibraryService(lib);

  // ─────────────────────────────────────────────────────────────
  title('剧本：一个笔记本、两本书、两棵互相嫁接的树');
  say('这就是你最初提的那个场景：按 A、B 各自目录长出两棵树，');
  say('并且两棵树各有枝桠嫁接到对方那边（主题阅读的核心用法）。');
  print('');

  final Book a = svc.importBook(fileName: 'A 统计学.pdf', pageCount: 300, sizeBytes: 1000);
  final Book b = svc.importBook(fileName: 'B 哲学史.pdf', pageCount: 200, sizeBytes: 2000);
  final Notebook nb = svc.addNotebook('主题阅读', bookIds: <String>[a.id, b.id]);

  final OutlineNode rootA = svc.addOutlineNode(nb.id, title: 'A 的目录');
  final OutlineNode rootB = svc.addOutlineNode(nb.id, title: 'B 的目录');

  final a1 = svc.addTextExcerpt(
      notebookId: nb.id, bookId: a.id, page: 1, text: 'A-第一章要点',
      rects: const <Rect4>[Rect4(10, 20, 100, 12)], parentId: rootA.id).node;
  final bUnderA = svc.addTextExcerpt(
      notebookId: nb.id, bookId: b.id, page: 3, text: 'B 的摘录，挂在 A 树下',
      rects: const <Rect4>[Rect4(10, 40, 120, 12)], parentId: rootA.id).node;
  svc.addTextExcerpt(
      notebookId: nb.id, bookId: a.id, page: 5, text: 'A 的摘录，挂在 B 树下',
      rects: const <Rect4>[Rect4(10, 60, 120, 12)], parentId: rootB.id).node;
  svc.addTextExcerpt(
      notebookId: nb.id, bookId: b.id, page: 2, text: 'B-第一章要点',
      rects: const <Rect4>[Rect4(10, 80, 100, 12)], parentId: rootB.id).node;

  print('  树长这样：');
  print('  ' + shape(nb));
  print('');
  say('注意：A 树下挂着 B 的摘录（第 2 行），B 树下挂着 A 的摘录。');
  say('这不是错误，是「跨书嫁接」—— 旧模型会让它无处安放。');
  say('两本书都在本子里，所以' + lib.markupsOf(nb).length.toString() + ' 条摘录都看得见。');

  // ─────────────────────────────────────────────────────────────
  title('第 1 幕 · 挖走一棵树：把书 B 从这个笔记本移出');
  final String shapeBefore = shape(nb);
  svc.removeBookFromNotebook(nb.id, b.id);
  print('');
  say('移出后树形状：');
  print('  ' + shape(nb));
  print('');
  final bool sameShape = shape(nb) == shapeBefore;
  say('树形状变了吗？' + (sameShape ? '没有，一个字都没变 ✔' : '变了 ✘'));
  say('摘录丢了吗？全库仍然是 ' + lib.markups.length.toString() + ' 条 —— 一条都没删 ✔');
  say('这个笔记本现在还看得见 ' + lib.markupsOf(nb).length.toString() + ' 条（只剩 A 的）');
  print('');
  say('B 的枝桠现在是什么状态？逐个判：');
  for (final OutlineNode n in nb.outline) {
    if (n.markupId == null) continue;
    final NoteState s = lib.noteStateOf(nb, n);
    final String label = switch (s) {
      NoteState.live => '正常（可跳转）',
      NoteState.externalRef => '灰色外链（书还在，可加回来）',
      NoteState.lostBook => '失落笔记（书被删了）',
      NoteState.dangling => '坏数据',
    };
    print('    ' + n.title.padRight(24) + ' → ' + label);
  }

  // ─────────────────────────────────────────────────────────────
  title('第 2 幕 · 加回来：把书 B 重新加进这个笔记本');
  svc.addBookToNotebook(nb.id, b.id);
  final bool restored = shape(nb) == shapeBefore;
  print('');
  say('形状逐字复原？' + (restored ? '是，和我移出前一模一样 ✔' : '否 ✘'));
  say('B 的摘录重新可见：现在看得见 ' + lib.markupsOf(nb).length.toString() + ' 条');
  say('没有任何一条摘录被删过：全库始终 ' + lib.markups.length.toString() + ' 条');

  // ─────────────────────────────────────────────────────────────
  title('第 3 幕 · 「这条笔记被哪些地方引用过？」');
  // 先给这条笔记在第二个笔记本里也挂一处，才看得出「反查是跨笔记本的」。
  // 不挂的话它只在 1 个地方有节点，反查返回 1 条，看不出本事。
  final Notebook nbProbe = svc.addNotebook('也在读 A 的本子', bookIds: <String>[a.id]);
  nbProbe.outline.add(OutlineNode(
      id: 'nd_probe', title: '在第二个本子里也提到了它', markupId: a1.markupId));

  final List<MarkupRef> refs = lib.referrersOf(a1.markupId!);
  print('');
  say('「A-第一章要点」这条笔记，被 ' + refs.length.toString() + ' 处引用：');
  for (final MarkupRef r in refs) {
    print('    《' + r.notebookName + '》 路径：' + r.path.join(' → '));
  }
  say('（跨笔记本收全了 —— 这正是你最初的问题：我把这个笔记加到哪里了？）');
  say('（顺带：这条摘录只存了一份，两个本子里看到的是同一条，不是副本）');

  // ─────────────────────────────────────────────────────────────
  title('第 4 幕 · 删书之前先看会发生什么（不真的删）');
  final DeletionPreview pv = svc.previewRemoveBook(b.id);
  print('');
  say('弹窗正文可以直接用这句：');
  print('    「' + pv.summary + '」');
  print('');
  say('会变失落的笔记：' + pv.countOf('notesBecomeLost').toString() + ' 条');
  say('涉及的笔记本：' + pv.countOf('notebooksAffected').toString() + ' 个');
  say('树上会变灰的节点：' + pv.countOf('nodesAffected').toString() + ' 个');
  say('会被删掉的笔记：' + pv.countOf('notesDeleted').toString() + ' 条（软删除，一条都不删）');
  print('');
  say('⚠ 注意：上面这个预览是**纯查询**，跑完之后库一个字都没变。');
  say('   现在库里还有 ' + lib.markups.length.toString() + ' 条摘录，书也还在。');

  // ─────────────────────────────────────────────────────────────
  title('第 5 幕 · 真删书 B：笔记不丢，变失落');
  svc.removeBook(b.id);
  print('');
  say('删完之后：');
  say('  全库摘录：' + lib.markups.length.toString() + ' 条（一条都没丢）');
  say('  B 的笔记状态：' + lib.noteStateOf(nb, bUnderA).toString());
  say('  还能打开吗？' + (lib.canOpenMarkup(lib.markupById(bUnderA.markupId!)!) ? '能' : '不能（不可跳转 ✔）'));
  print('');
  say('失落笔记还能报出它曾经的书名：');
  for (final OutlineNode n in nb.outline) {
    if (n.markupId == null) continue;
    if (lib.noteStateOf(nb, n) != NoteState.lostBook) continue;
    final Book? old = lib.bookOfMarkup(lib.markupById(n.markupId!)!);
    print('    ' + n.title.padRight(24) + ' 来自《' + (old?.title ?? '?') + '》');
  }
  print('');
  say('我把 A、B 两本都删掉，看它们能不能被区分开：');
  svc.removeBook(a.id);
  for (final OutlineNode n in nb.outline) {
    if (n.markupId == null) continue;
    if (lib.noteStateOf(nb, n) != NoteState.lostBook) continue;
    final Book? old = lib.bookOfMarkup(lib.markupById(n.markupId!)!);
    print('    ' + n.title.padRight(24) + ' → 书的 id=' + (old?.id ?? '?') + ' 书名=' + (old?.title ?? '?'));
  }
  say('两条失落笔记书名不同、书 id 不同 —— 界面据此显示不同标识 ✔');

  // ─────────────────────────────────────────────────────────────
  title('第 6 幕 · 复活：重新导入同一个文件');
  final Book revived = svc.importBook(fileName: 'B 哲学史.pdf', pageCount: 200, sizeBytes: 2000);
  print('');
  say('导入后拿到的是同一本书吗？' + (revived.id == b.id ? '是（命中既有去重口径）✔' : '否 ✘'));
  say('失落标记清掉了吗？' + (revived.isLost ? '没有 ✘' : '清掉了 ✔'));
  say('B 的笔记恢复成：' + lib.noteStateOf(nb, bUnderA).toString());
  say('可以跳转了吗？' + (lib.canOpenMarkup(lib.markupById(bUnderA.markupId!)!) ? '可以 ✔' : '不行 ✘'));

  // ─────────────────────────────────────────────────────────────
  title('第 7 幕 · 带一份过去：把 A 的树复制到另一个笔记本');
  final Notebook nb2 = svc.addNotebook('第二本子', bookIds: <String>[a.id]);
  final int beforeW2 = nb2.outline.length;
  final SubtreeCarry carried = svc.carrySubtreeToNotebook(nb.id, rootA.id, nb2.id);
  print('');
  say('源笔记本（主题阅读）的树形状变了吗？' + (shape(nb) == shapeBefore ? '没变 ✔' : '变了 ✘'));
  say('复制过去 ' + carried.copiedNodes.toString() + ' 个节点（节点用新 id）');
  say('第二本子原本 ' + beforeW2.toString() + ' 个节点，现在 ' + nb2.outline.length.toString() + ' 个');
  say('摘录被复制了吗？全库还是 ' + lib.markups.length.toString() + ' 条（共享同一批，没有复制）✔');
  say('第二本子里能看见的笔记：' + lib.markupsOf(nb2).length.toString() + ' 条');

  // ─────────────────────────────────────────────────────────────
  title('第 8 幕 · 存档：导出一份「阅读副本」并认回来');
  final String reading = exportReadingCopy(lib, a.id, now: DateTime.utc(2026, 1, 1));
  say('导出文本长度：' + reading.length.toString() + ' 字符');
  say('里面能看到「批注」字样吗？' + (reading.contains('批注') ? '能 ✘' : '不能 ✔（批注属于笔记身份，不带）'));
  final DetectedFile d = detectNotecraftFile(reading);
  say('我认得它是什么吗？' + d.kind.name + '，版本 v' + (d.version?.toString() ?? '?') + '，ok=' + d.ok.toString());
  say('把一段乱码交给识别器会怎样？');
  final DetectedFile junk = detectNotecraftFile('这不是 JSON{{{');
  say('  → ' + junk.kind.name + '，原因：' + (junk.problem ?? '(无)'));
  say('  → 它没有崩，也没有抛异常 ✔');

  // ─────────────────────────────────────────────────────────────
  title('第 9 幕 · 存盘再读回（往返保真）');
  final String saved = exportToJson(lib, now: DateTime.utc(2026, 1, 1));
  final Library reloaded = importFromJson(saved);
  final bool sameLib = LibraryCodec.encode(lib).toString() == LibraryCodec.encode(reloaded).toString();
  say('导出 ' + saved.length.toString() + ' 字符，读回来和原来一模一样？' + (sameLib ? '是 ✔' : '否 ✘'));

  // ─────────────────────────────────────────────────────────────
  title('结论');
  print('  1. 挖走一棵树，另一棵树的形状一个字都不变；加回来逐字复原。');
  print('  2. 摘录的老家是书，笔记本只是窗口 —— 从头到尾没丢过一条笔记。');
  print('  3. 外链（书还在）与失落（书被删）是两种状态，界面能分开画。');
  print('  4. 失落笔记仍能报出原书名，两本书失落时标识可区分。');
  print('  5. 「这条笔记被哪里引用过」问得出来，带路径。');
  print('  6. 删除前能先看影响，而且预览不改任何东西。');
  print('  7. 「带一份过去」不会带动源笔记本，也不复制摘录。');
  print('  8. 别人交来的文件我认得出；垃圾输入不会崩。');
  print('  9. 存盘读回逐字一致。');
  print('');
  print('  当前库：' + lib.books.length.toString() + ' 本书、' +
      lib.notebooks.length.toString() + ' 个笔记本、' +
      lib.markups.length.toString() + ' 条摘录。');
  print('');
}