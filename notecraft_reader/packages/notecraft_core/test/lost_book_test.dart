/// 「失落书 / 失落笔记」口径的测试。
///
/// 用户的原话：「保留原笔记的所有状态，只是把它们变灰，前面打上一个按书特有的
/// 失落笔记标签，变成不可跳转状态，另外，如果一个笔记本里有 AB 两书都被删除，
/// 那么 AB 的笔记仍可以被区分，也就是说标识不同。失落笔记还可以显示自己曾经的
/// 书的具体名字。」
///
/// 这一层要守住四条：
///   1) 删书是**软删除**：行留着、书名留着、bookIds 留着，笔记一条不丢；
///   2) 失落笔记仍可见、但判成 lostBook，**不是**外链（外链的语义是「书还在，能加回来」）；
///   3) A、B 两本失落书可区分，且各自能报出曾经的书名；
///   4) 重新导入原文件 → 书复活 → 笔记恢复可见可跳转。
///
/// 判定一律走 [Library.noteStateOf] / [Library.canOpenMarkup]，不手拼条件。
import 'package:notecraft_core/notecraft_core.dart';
import 'package:test/test.dart';

void main() {
  group('失落笔记：删书不丢笔记，只是变灰不可跳转', () {
    late LibraryService svc;
    late Book a;
    late Book b;
    late Notebook nb;

    setUp(() {
      svc = LibraryService(Library());
      a = svc.importBook(fileName: 'A 的统计学.pdf', pageCount: 100, sizeBytes: 11);
      b = svc.importBook(fileName: 'B 的哲学史.pdf', pageCount: 80, sizeBytes: 22);
      nb = svc.addNotebook('主题阅读', bookIds: <String>[a.id, b.id]);
    });

    test('删书后：笔记仍可见、判为 lostBook 而不是 externalRef', () {
      final r = svc.addTextExcerpt(
          notebookId: nb.id, bookId: a.id, page: 1, text: '一的笔记', rects: const <Rect4>[]);

      expect(svc.removeBook(a.id), isTrue);

      expect(svc.library.markupsOf(nb), hasLength(1), reason: '保留原笔记的所有状态 —— 仍可见');
      expect(svc.library.noteStateOf(nb, nb.outline.single), NoteState.lostBook);
      expect(svc.library.isExternalRef(nb, nb.outline.single), isFalse,
          reason: '失落 ≠ 外链：外链是「书还在、能加回来」，失落书给的是标识与原书名');
      expect(svc.library.externalRefsOf(nb), isEmpty,
          reason: 'externalRefsOf 必须排除失落笔记，否则界面会去给失落书亮「加回来」');
      expect(svc.library.canOpenMarkup(r.markup), isFalse, reason: '不可跳转');
      expect(svc.library.markups.length, 1, reason: '笔记没被删');
    });

    test('失落笔记仍能报出曾经的书名，A、B 两本失落书可区分', () {
      final ra = svc.addTextExcerpt(
          notebookId: nb.id, bookId: a.id, page: 1, text: 'A 的笔记', rects: const <Rect4>[]);
      final rb = svc.addTextExcerpt(
          notebookId: nb.id, bookId: b.id, page: 2, text: 'B 的笔记', rects: const <Rect4>[]);

      svc.removeBook(a.id);
      svc.removeBook(b.id);

      expect(svc.library.noteStateOf(nb, ra.node), NoteState.lostBook);
      expect(svc.library.noteStateOf(nb, rb.node), NoteState.lostBook);

      final Book? lostA = svc.library.bookOfMarkup(ra.markup);
      final Book? lostB = svc.library.bookOfMarkup(rb.markup);
      expect(lostA, isNotNull, reason: '书那一行留着，才问得出曾经的书名');
      expect(lostA!.title, 'A 的统计学');
      expect(lostB!.title, 'B 的哲学史');

      expect(lostA.id, isNot(lostB.id), reason: '标识必须可区分：分别是哪一本失落的书');
      expect(svc.library.markupsOf(nb), hasLength(2), reason: '两本都失落，两条笔记都还在');
      expect(svc.library.lostBooks.map((x) => x.id).toSet(), <String>{a.id, b.id});
      expect(svc.library.liveBooks, isEmpty, reason: '两本都不在活书列表里');
    });

    test('书复活：重新导入原文件 → 标记清除、笔记恢复可见可跳转', () {
      final r = svc.addTextExcerpt(
          notebookId: nb.id, bookId: a.id, page: 1, text: '一的笔记', rects: const <Rect4>[]);
      svc.removeBook(a.id);
      expect(svc.library.canOpenMarkup(r.markup), isFalse);

      // 去重口径：同路径，或同名且大小一致 → 认定为同一本（见 importBook）。
      final Book again = svc.importBook(
          fileName: 'A 的统计学.pdf', pageCount: 100, sizeBytes: 11);

      expect(again.id, a.id, reason: '命中去重，是同一本，不是新建一本');
      expect(again.isLost, isFalse, reason: '失落标记被清掉');
      expect(svc.library.bookById(a.id)!.isLost, isFalse, reason: '是同一个对象');
      expect(svc.library.markups.length, 1, reason: '没有为了复活而重造笔记');
      expect(svc.library.noteStateOf(nb, r.node), NoteState.live, reason: '恢复成正常可见');
      expect(svc.library.canOpenMarkup(r.markup), isTrue, reason: '可跳转');
      expect(svc.library.externalRefsOf(nb), isEmpty);
      expect(svc.library.booksOf(nb).map((x) => x.id), contains(a.id), reason: '回到活书列表');
    });

    test('失落笔记仍删得掉（第二条路闸门不许被改坏）', () {
      final r = svc.addTextExcerpt(
          notebookId: nb.id, bookId: a.id, page: 1, text: '一的笔记', rects: const <Rect4>[]);
      svc.removeBook(a.id);

      expect(svc.library.markupsOf(nb), isNotEmpty, reason: '失落笔记仍可见');
      expect(svc.removeMarkup(nb.id, r.markup.id), isTrue, reason: '仍删得掉');
      expect(svc.library.markups, isEmpty);
      expect(nb.outline, isEmpty, reason: '不留悬空节点');
    });

    test('Book 序列化：老文件（无 lostAt 键）读成未失落，往返后标记仍正确', () {
      final r = svc.addTextExcerpt(
          notebookId: nb.id, bookId: a.id, page: 1, text: '一的笔记', rects: const <Rect4>[]);
      svc.removeBook(a.id);

      // 往返：失落标记要活下来。
      final Library back = LibraryCodec.decode(LibraryCodec.encode(svc.library));
      expect(back.bookById(a.id)!.isLost, isTrue, reason: '导出/导入往返后失落标记仍在');
      expect(back.bookById(a.id)!.title, 'A 的统计学');
      expect(back.noteStateOf(back.notebookById(nb.id)!, back.notebookById(nb.id)!.outline.single),
          NoteState.lostBook);

      // 老文件：把 lostAt 键整个去掉，应当读成未失落。
      final Map<String, dynamic> old = LibraryCodec.encode(svc.library);
      for (final dynamic bk in old['books'] as List<dynamic>) {
        (bk as Map<String, dynamic>).remove('lostAt');
      }
      final Library revived = LibraryCodec.decode(old);
      expect(revived.bookById(a.id)!.isLost, isFalse, reason: '没有这个键 = 未失落（向前兼容）');
      expect(revived.noteStateOf(revived.notebookById(nb.id)!,
          revived.notebookById(nb.id)!.outline.single), NoteState.live,
          reason: '缺键读成未失落 → 那条笔记随之判回正常');
      expect(r.markup.id, isNotEmpty);
    });

    test('导出导入整包往返后，失落状态与书名一致', () {
      svc.removeBook(a.id);
      final String text = exportToJson(svc.library);
      final Library back = importFromJson(text);
      expect(back.bookById(a.id)!.title, a.title);
      expect(back.lostBooks.map((x) => x.id), <String>[a.id]);
      expect(back.liveBooks.map((x) => x.id), <String>[b.id]);
    });

    test('失落书不能当主力书、也不能被「加进笔记本」（复活只有重新导入一条路）', () {
      // 这两条是 [Notebook.bookIds] 留着失落书 id 的代价，必须在数据层挡住：
      // 否则一个陈旧的书单 id 就能让一本打不开的书重新变成「主力书」——
      // 正是旧注释警告的「封面变空、进度算不出来」。
      expect(svc.setPrimaryBook(nb.id, b.id), isTrue, reason: '活书设得上');
      svc.removeBook(b.id);

      expect(svc.setPrimaryBook(nb.id, b.id), isFalse,
          reason: '失落书打不开，不该当主力书');
      expect(nb.primaryBookId, b.id,
          reason: '原本设上的那个 id 留着（removeBook 不动它）—— 书复活后主力书自动恢复');
      expect(svc.library.primaryBookOf(nb), isNull,
          reason: '但当前解析不出来：封面与进度不能指着一本打不开的书');

      final Notebook other = svc.addNotebook('另一个本');
      expect(svc.addBookToNotebook(other.id, b.id), isFalse,
          reason: '复活只有 importBook 一条路 —— 不能靠往书单里塞 id 把它变活');
      expect(other.bookIds, isEmpty, reason: '书单没被污染');
      expect(svc.library.bookById(b.id)!.isLost, isTrue, reason: '它仍是失落的，没被这行悄悄复活');
    });

    test('失落书与「未失落但被移出笔记本」是两支，状态不混', () {
      final ra = svc.addTextExcerpt(
          notebookId: nb.id, bookId: a.id, page: 1, text: 'A 的笔记', rects: const <Rect4>[]);
      final rb = svc.addTextExcerpt(
          notebookId: nb.id, bookId: b.id, page: 2, text: 'B 的笔记', rects: const <Rect4>[]);

      // A：书被移出笔记本（书还活着，能加回来）→ 外链。
      svc.removeBookFromNotebook(nb.id, a.id);
      // B：书整本失落 → 失落笔记。
      svc.removeBook(b.id);

      expect(svc.library.noteStateOf(nb, ra.node), NoteState.externalRef,
          reason: '书还活着，只是不在这个本子里 —— 这才是能「加回来」的外链');
      expect(svc.library.noteStateOf(nb, rb.node), NoteState.lostBook);
      expect(svc.library.externalRefsOf(nb).map((n) => n.id), <String>[ra.node.id],
          reason: '外链名单里只有 A 那一条，失落 B 不在其中');
      expect(svc.library.canOpenMarkup(ra.markup), isTrue);
      expect(svc.library.canOpenMarkup(rb.markup), isFalse);
    });
  });
}
