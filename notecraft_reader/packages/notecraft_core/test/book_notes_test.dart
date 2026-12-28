/// 「笔记的家」在全库（[Library.markups]）这一条口径的测试。
///
/// 本次修订：原先摘录挂在笔记本上（design/DECISIONS-viewport-v3.md
/// 「一切账目在笔记本」），用户明确要求改成「一本书的笔记跟着这本书走 ——
/// 这本书在很多笔记本里都存在时，它的笔记在各个笔记本里都保持相同」。
///
/// 这一层要守住四条：
///   1) 同一本书在几个笔记本里看到的是**同一批**笔记（同一批 id、同一个对象）；
///   2) 笔记本级笔记（草稿纸 / 无书笔记那类）只属于它自己的笔记本；
///   3) 两个 id 都空的无主笔记不展示，但**绝不丢**；
///   4) 删笔记本、删书都不动笔记本身。
import 'dart:convert';

import 'package:notecraft_core/notecraft_core.dart';
import 'package:test/test.dart';

/// 三个笔记本都挂着同一本书 —— 就是用户说的「一本书在很多笔记本里都存在」。
({LibraryService svc, Book book, Notebook a, Notebook b, Notebook c}) threeNotebooks() {
  final LibraryService svc = LibraryService(Library());
  final Book book = svc.importBook(fileName: 'a.pdf', pageCount: 100);
  final Notebook a = svc.addNotebook('A', bookIds: <String>[book.id]);
  final Notebook b = svc.addNotebook('B', bookIds: <String>[book.id]);
  final Notebook c = svc.addNotebook('C', bookIds: <String>[book.id]);
  return (svc: svc, book: book, a: a, b: b, c: c);
}

/// 把一份新格式的库改造成 v5 老文件的样子：摘录写在笔记本里，库上既没有
/// 顶层 markups 也没有 links。`into` 指定塞进第几个笔记本（老文件里摘录
/// 只可能出现在「当时记它的那个笔记本」里）。
Map<String, dynamic> asV5(Library lib, {int into = 0}) {
  final Map<String, dynamic> json = Map<String, dynamic>.of(LibraryCodec.encode(lib));
  final List<dynamic> all = (json.remove('markups') as List<dynamic>?) ?? <dynamic>[];
  json.remove('links');
  json['version'] = 5;
  final List<dynamic> nbs = json['notebooks'] as List<dynamic>;
  for (final dynamic n in nbs) {
    (n as Map<String, dynamic>)['markups'] = <dynamic>[];
  }
  if (nbs.isNotEmpty) {
    (nbs[into] as Map<String, dynamic>)['markups'] = all;
  }
  return json;
}

Map<String, dynamic> copyOf(Map<String, dynamic> j) =>
    jsonDecode(jsonEncode(j)) as Map<String, dynamic>;

List<String> idsOf(Iterable<Markup> ms) => ms.map((m) => m.id).toList();

List<Map<String, dynamic>> notebooksIn(Map<String, dynamic> json) =>
    (json['notebooks'] as List<dynamic>).cast<Map<String, dynamic>>();

void main() {
  group('一本书的笔记跟着这本书走', () {
    test('同一本书挂三个笔记本：三处看到同一批笔记（同一批 id）', () {
      final t = threeNotebooks();
      final r1 = t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: t.book.id, page: 1, text: '一', rects: const <Rect4>[]);
      final r2 = t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: t.book.id, page: 2, text: '二', rects: const <Rect4>[]);

      final List<String> want = <String>[r1.markup.id, r2.markup.id];
      expect(idsOf(t.svc.library.markupsOf(t.a)), want);
      expect(idsOf(t.svc.library.markupsOf(t.b)), want, reason: 'B 看到的是同一批');
      expect(idsOf(t.svc.library.markupsOf(t.c)), want, reason: 'C 看到的是同一批');
      expect(t.svc.library.markups.length, 2,
          reason: '库里只有两条，不是每个笔记本各存一份');
    });

    test('在 B 里加笔记，A 和 C 立刻看得到', () {
      final t = threeNotebooks();
      final r = t.svc.addTextExcerpt(
          notebookId: t.b.id, bookId: t.book.id, page: 7, text: '在 B 里记的', rects: const <Rect4>[]);

      expect(idsOf(t.svc.library.markupsOf(t.a)), <String>[r.markup.id]);
      expect(idsOf(t.svc.library.markupsOf(t.c)), <String>[r.markup.id]);
    });

    test('改一处三处都变：拿到的是同一个对象，不是副本', () {
      final t = threeNotebooks();
      final r = t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: t.book.id, page: 1, text: '一', rects: const <Rect4>[]);

      expect(identical(t.svc.library.markupsOf(t.b).single, r.markup), isTrue);
      expect(identical(t.svc.library.markupsOf(t.c).single, r.markup), isTrue);

      r.markup.updatedAt = DateTime(2030);
      expect(t.svc.library.markupsOf(t.b).single.updatedAt, DateTime(2030),
          reason: '改一处，B 里立刻同变');
      expect(t.svc.library.markupsOf(t.c).single.updatedAt, DateTime(2030));
    });

    test('可见顺序 = 全局表顺序（不是「谁先打开谁排前」）', () {
      final t = threeNotebooks();
      t.svc.addTextExcerpt(
          notebookId: t.b.id, bookId: t.book.id, page: 9, text: '先记的', rects: const <Rect4>[]);
      t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: t.book.id, page: 3, text: '后记的', rects: const <Rect4>[]);

      final List<String> global = t.svc.library.markups.map((m) => m.id).toList();
      expect(idsOf(t.svc.library.markupsOf(t.c)), global);
    });

    test('noteCountOf 现算：加一条，三个笔记本一起 +1', () {
      final t = threeNotebooks();
      expect(t.svc.library.noteCountOf(t.a), 0);
      t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: t.book.id, page: 1, text: '一', rects: const <Rect4>[]);
      expect(t.svc.library.noteCountOf(t.a), 1);
      expect(t.svc.library.noteCountOf(t.b), 1);
      expect(t.svc.library.noteCountOf(t.c), 1);
    });

    test('这本书不在这个笔记本里，就看不到它的笔记', () {
      final t = threeNotebooks();
      final Book other = t.svc.importBook(fileName: 'b.pdf', pageCount: 10);
      t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: other.id, page: 1, text: '别的书', rects: const <Rect4>[]);

      expect(t.svc.library.markupsOf(t.a), isEmpty,
          reason: 'A 里没挂那本书 —— 笔记按书分发，不认「在哪个笔记本写的」');
      expect(t.svc.library.markups.length, 1, reason: '但它稳稳留在库里');

      t.svc.addBookToNotebook(t.a.id, other.id);
      expect(t.svc.library.markupsOf(t.a).single.text, '别的书', reason: '书一挂进来笔记就到了');
      expect(t.svc.library.markupsOf(t.b), isEmpty, reason: 'B 仍没挂那本书');
    });
  });

  group('笔记本级笔记与无主笔记', () {
    test('笔记本级笔记不串门：只在自己那个笔记本里出现', () {
      final t = threeNotebooks();
      t.svc.library.markups.add(Markup(
        id: 'mk_901',
        notebookId: t.b.id,
        page: 0,
        kind: MarkupKind.highlight,
        text: 'B 的草稿纸',
      ));

      expect(idsOf(t.svc.library.markupsOf(t.b)), <String>['mk_901']);
      expect(t.svc.library.markupsOf(t.a), isEmpty);
      expect(t.svc.library.markupsOf(t.c), isEmpty);
    });

    test('笔记本级笔记即使这本笔记本里挂着同一本书，也只在它自己那里', () {
      final t = threeNotebooks();
      t.svc.library.markups.add(Markup(
        id: 'mk_902',
        notebookId: t.b.id,
        bookId: t.book.id,
        page: 4,
        kind: MarkupKind.highlight,
        text: '只属于 B',
      ));

      expect(idsOf(t.svc.library.markupsOf(t.b)), <String>['mk_902']);
      expect(t.svc.library.markupsOf(t.a), isEmpty, reason: 'notebookId 非空就是笔记本级');
      expect(t.svc.library.markupsOf(t.c), isEmpty);
    });

    test('无主笔记谁也看不到，但留在库里（不展示 ≠ 丢弃）', () {
      final t = threeNotebooks();
      t.svc.library.markups.add(Markup(
        id: 'mk_903',
        page: 0,
        kind: MarkupKind.highlight,
        text: '不知道从哪来的',
      ));

      expect(t.svc.library.markupsOf(t.a), isEmpty);
      expect(t.svc.library.markupsOf(t.b), isEmpty);
      expect(t.svc.library.markupsOf(t.c), isEmpty);
      expect(t.svc.library.markups.length, 1, reason: '一条都不许丢');
      expect(t.svc.library.markupById('mk_903')!.text, '不知道从哪来的');
    });

    test('书失落以后，它的笔记仍在这个笔记本里可见（只是变灰）', () {
      // 旧口径断言 markupsOf 为空（「书都没了，笔记本自然看不到它」）。
      // 用户改口径了：失落笔记**保留原笔记的所有状态，只是变灰** ——
      // 仍要可见，否则用户根本找不到那些笔记，也就无从看出它们失落了。
      final t = threeNotebooks();
      final r = t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: t.book.id, page: 1, text: '一', rects: const <Rect4>[]);

      expect(t.svc.removeBook(t.book.id), isTrue);
      expect(t.svc.library.markups.length, 1, reason: '删书不动笔记');
      expect(t.svc.library.markupById(r.markup.id)!.text, '一');
      expect(idsOf(t.svc.library.markupsOf(t.a)), <String>[r.markup.id],
          reason: '失落笔记仍在笔记本里可见（bookIds 留着 id，所以 markupsOf 照旧 yield）');
      expect(idsOf(t.svc.library.markupsOf(t.b)), <String>[r.markup.id],
          reason: 'B 也含这本书，所以 B 里一样看得见 —— 失落不是你一个人的事，是这本书的事');
      expect(t.b.outline, isEmpty,
          reason: 'B 没有自己的节点 —— 节点是建在 A 的树上的，所以灰显只发生在 A 那边');
    });
  });

  group('删除语义：笔记不能丢', () {
    test('删笔记本：书级笔记一条不动，别的笔记本照旧看得到', () {
      final t = threeNotebooks();
      final r = t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: t.book.id, page: 1, text: '一', rects: const <Rect4>[]);

      expect(t.svc.removeNotebook(t.a.id), isTrue);
      expect(t.svc.library.markups.length, 1, reason: '删的是笔记本，不是笔记');
      expect(idsOf(t.svc.library.markupsOf(t.b)), <String>[r.markup.id]);
      expect(idsOf(t.svc.library.markupsOf(t.c)), <String>[r.markup.id]);
    });

    test('删笔记本：笔记本级笔记留在库里，不静默删除', () {
      final t = threeNotebooks();
      t.svc.library.markups.add(Markup(
        id: 'mk_904',
        notebookId: t.b.id,
        page: 0,
        kind: MarkupKind.highlight,
        text: 'B 的草稿纸',
      ));

      expect(t.svc.removeNotebook(t.b.id), isTrue);
      expect(t.svc.library.markupById('mk_904'), isNotNull,
          reason: '它成了无主笔记 —— 不展示，但不丢');
      expect(t.svc.library.markupsOf(t.a), isEmpty);
    });

    test('removeMarkup 从任一个笔记本删都是全库删', () {
      final t = threeNotebooks();
      final r = t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: t.book.id, page: 1, text: '一', rects: const <Rect4>[]);

      expect(t.svc.removeMarkup(t.b.id, r.markup.id), isTrue, reason: 'B 里也看得见它，删得掉');
      expect(t.svc.library.markups, isEmpty);
      expect(t.svc.library.markupsOf(t.a), isEmpty);
      expect(t.svc.library.markupsOf(t.c), isEmpty);
    });

    test('removeMarkup 在这个笔记本看不见、树上也没节点指向它时返回 false，且什么都不删', () {
      final t = threeNotebooks();
      final Notebook other = t.svc.addNotebook('另一个本');
      final r = t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: t.book.id, page: 1, text: '一', rects: const <Rect4>[]);

      // 这条钉的仍然是 false —— 但要看清它构造的是**两条路都不成立**：另一个本
      // 一本书都没选（markupsOf 为空），它的树也是空的（没有任何节点指向这条）。
      // 只看得见「视野为空」就下结论，是这次连锁缺陷的成因，所以把第二条路也钉上。
      expect(t.svc.nodesOfMarkup(other.id, r.markup.id), isEmpty);
      expect(t.svc.removeMarkup(other.id, r.markup.id), isFalse, reason: '它看不见这条，树上也没挂着它');
      expect(t.svc.library.markups.length, 1, reason: '看不见就不该删');
      expect(t.a.outline, hasLength(1), reason: '连 t.a 那边的枝桠也没被顺手动过');
    });

    test('书被移出笔记本后，本子里挂着这条摘录仍删得掉（本次修订补的第二条路）', () {
      // 这条就是那个连锁缺陷：书的老家还在书库、节点还挂在树上，但视野
      // （markupsOf）里看不见了。只认视野的话，用户在这个笔记本里再也删不掉
      // 眼前明明白白挂着的那个节点 —— 甲案的灰色外链会变成只进不出的死结。
      final t = threeNotebooks();
      final r = t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: t.book.id, page: 1, text: '一', rects: const <Rect4>[]);
      expect(t.svc.removeBookFromNotebook(t.a.id, t.book.id), isTrue);

      expect(t.svc.library.markupsOf(t.a), isEmpty, reason: '视野里已经看不见它了');
      expect(t.svc.nodesOfMarkup(t.a.id, r.markup.id), hasLength(1), reason: '但枝桠还挂在树上');
      expect(t.svc.removeMarkup(t.a.id, r.markup.id), isTrue, reason: '本子里挂着它，就该删得掉');

      expect(t.svc.library.markups, isEmpty, reason: '删的是全库那一条');
      expect(t.a.outline, isEmpty, reason: '连带清掉了本笔记本的枝桠');
      expect(t.b.outline, isEmpty, reason: '别的笔记本指向它的节点也不留悬空');
    });

    test('nodesOfMarkupOfBook 收全外链节点，markupsOfBook 此时已空', () {
      final t = threeNotebooks();
      final r = t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: t.book.id, page: 1, text: '一', rects: const <Rect4>[]);
      expect(t.svc.nodesOfMarkupOfBook(t.a.id, t.book.id).map((n) => n.id), <String>[r.node.id]);

      t.svc.removeBookFromNotebook(t.a.id, t.book.id);
      expect(t.svc.markupsOfBook(t.a.id, t.book.id), isEmpty, reason: '书不在这了，视野里自然空');
      expect(t.svc.nodesOfMarkupOfBook(t.a.id, t.book.id).map((n) => n.id), <String>[r.node.id],
          reason: '节点不看视野 —— 这就是那条静默断边的解药');
      expect(t.a.bookIds.contains(t.book.id), isFalse);
      expect(t.svc.library.markups.length, 1, reason: '摘录仍在库上');
    });

    test('删大纲节点会清掉所有笔记本里指向它的节点', () {
      final t = threeNotebooks();
      final r = t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: t.book.id, page: 1, text: '一', rects: const <Rect4>[]);
      // B 里也挂一个指向同一条摘录的节点（书级摘录，两个笔记本可以各挂各的）。
      t.b.outline.add(OutlineNode(id: 'nd_901', title: '一', markupId: r.markup.id));

      expect(t.svc.removeMarkup(t.a.id, r.markup.id), isTrue);
      expect(t.a.outline, isEmpty);
      expect(t.b.outline, isEmpty, reason: '不能留下指向不存在摘录的节点');
    });
  });

  group('v5 老文件读进来', () {
    test('写在笔记本里的摘录被搬进全局表，markupsOf 取得到', () {
      final t = threeNotebooks();
      final r = t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: t.book.id, page: 1, text: '老文件里的摘录', rects: const <Rect4>[]);
      final Map<String, dynamic> v5 = asV5(t.svc.library);

      expect((v5['notebooks'] as List<dynamic>).first['markups'], hasLength(1),
          reason: '先确认造出来的是老样子');
      expect(v5.containsKey('markups'), isFalse);

      final Library back = LibraryCodec.decode(copyOf(v5));
      expect(back.markups.single.id, r.markup.id);
      expect(back.markups.single.text, '老文件里的摘录');
      expect(idsOf(back.markupsOf(back.notebooks[0])), <String>[r.markup.id],
          reason: '搬进全局表之后仍然取得到');
      expect(back.notebooks.first.markups, isEmpty, reason: '搬走之后笔记本侧不留副本');
    });

    test('搬过去的摘录是书级：含这本书的每个笔记本都看得到', () {
      final t = threeNotebooks();
      t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: t.book.id, page: 1, text: '一', rects: const <Rect4>[]);
      final Library back = LibraryCodec.decode(copyOf(asV5(t.svc.library)));

      expect(back.markups.single.notebookId, isNull, reason: '老文件里没有这个字段 = 书级');
      expect(back.markups.single.bookId, t.book.id);
      for (final Notebook nb in back.notebooks) {
        expect(idsOf(back.markupsOf(nb)), <String>[back.markups.single.id],
            reason: '每个含这本书的笔记本都该看到它');
      }
    });

    test('搬运幂等：同一个老文件读两遍、存一遍再读一遍都不翻倍', () {
      final t = threeNotebooks();
      t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: t.book.id, page: 1, text: '一', rects: const <Rect4>[]);
      final Map<String, dynamic> v5 = copyOf(asV5(t.svc.library));

      final Library first = LibraryCodec.decode(copyOf(v5));
      final Library second = LibraryCodec.decode(copyOf(v5));
      expect(second.markups.length, first.markups.length, reason: '同一个文件读两遍不翻倍');

      final Library third = LibraryCodec.decode(copyOf(LibraryCodec.encode(first)));
      expect(third.markups.length, 1, reason: '存一遍再读一遍也不翻倍');
      expect(third.notebooks.first.markups, isEmpty);
    });

    test('新写的文件不再往笔记本里写 markups 键，顶层有 markups 与 links', () {
      final t = threeNotebooks();
      t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: t.book.id, page: 1, text: '一', rects: const <Rect4>[]);

      final Map<String, dynamic> json = LibraryCodec.encode(t.svc.library);
      expect(json['version'], 6);
      expect(LibraryCodec.formatVersion, kLibraryFormatVersion);
      expect(json['markups'], hasLength(1));
      expect(json.containsKey('links'), isTrue);
      for (final Map<String, dynamic> nb in notebooksIn(json)) {
        expect(nb.containsKey('markups'), isFalse, reason: '笔记本侧不再是家');
      }
    });
  });

  group('查找与 id', () {
    test('markupById / markupOfBlock 在整库范围内找', () {
      final t = threeNotebooks();
      final r = t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: t.book.id, page: 1, text: '一', rects: const <Rect4>[]);
      final MarkupBlock blk = t.svc.addBlock(t.a.id, r.markup.id, text: '我的批注');

      expect(t.svc.library.markupById(r.markup.id)!.id, r.markup.id);
      expect(t.svc.library.markupOfBlock(blk.id)!.id, r.markup.id);
      expect(t.svc.library.markupById('mk_不存在'), isNull);
      expect(t.svc.library.markupOfBlock('bl_不存在'), isNull);
    });

    test('allIds 含摘录与子块 id，重开不会撞 id', () {
      final t = threeNotebooks();
      final r = t.svc.addTextExcerpt(
          notebookId: t.a.id, bookId: t.book.id, page: 1, text: '一', rects: const <Rect4>[]);
      final MarkupBlock blk = t.svc.addBlock(t.a.id, r.markup.id, text: '批注');

      final Set<String> ids = t.svc.library.allIds().toSet();
      expect(ids.contains(r.markup.id), isTrue);
      expect(ids.contains(blk.id), isTrue);
      expect(ids.contains(r.node.id), isTrue);

      final Library back = LibraryCodec.decode(copyOf(LibraryCodec.encode(t.svc.library)));
      final LibraryService reopened = LibraryService(back);
      final r2 = reopened.addTextExcerpt(
          notebookId: back.notebooks.first.id,
          bookId: back.books.first.id,
          page: 1,
          text: '二',
          rects: const <Rect4>[]);
      final MarkupBlock blk2 = reopened.addBlock(back.notebooks.first.id, r2.markup.id, text: '批注');
      expect(r2.markup.id, isNot(r.markup.id));
      expect(blk2.id, isNot(blk.id));
      expect(back.markups.map((m) => m.id).toSet().length, 2, reason: '重开撞了 id');
    });
  });
}
