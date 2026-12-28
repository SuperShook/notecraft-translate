/// 数据层测试。
///
/// 这里刻意**不测界面** —— 界面在 `app/test/` 里测。这一层要守住的是模型规则，
/// 而模型里最容易写错、错了又最难事后修的三条是：
///   1) 书与笔记本多对多：同一本书进两个笔记本，两边进度各走各的；
///   2) 删文件夹不动笔记本、删笔记本不动书；
///   3) 序列化往返不丢字段（含以后会加的新字段要能降级读）。
import 'dart:convert';

import 'package:notecraft_core/notecraft_core.dart';
import 'package:test/test.dart';

/// 节点形状的稳定快照：id / 父子 / 顺序 / 标题 / 挂的摘录。
/// 「枝桠逐字不变」这类断言靠它深比较 —— 光比长度看不出挂错了枝。
String shapeOfNode(OutlineNode n) =>
    '${n.id}|parent=${n.parentId}|order=${n.order}|${n.title}|markup=${n.markupId}';

void main() {
  group('序列化', () {
    test('整库 JSON 往返后完全一致', () {
      final lib = Library();
      final svc = LibraryService(lib);
      final book = svc.importBook(fileName: 'box.pdf', pageCount: 342, sizeBytes: 5 * 1024 * 1024);
      final nb = svc.addNotebook('统计学大师之路', bookIds: <String>[book.id]);
      svc.addTextExcerpt(
        notebookId: nb.id,
        bookId: book.id,
        page: 26,
        text: '看到领航员',
        rects: const <Rect4>[Rect4(10.5, 20.25, 40, 12)],
        start: 1234,
        length: 5,
        comment: '港口管理制度',
      );

      final encoded = jsonEncode(LibraryCodec.encode(lib));
      final back = LibraryCodec.decode(jsonDecode(encoded) as Map<String, dynamic>);

      expect(back.books.length, 1);
      expect(back.books.single.title, 'box');
      expect(back.books.single.pageCount, 342);
      expect(back.books.single.sizeLabel, '5.0 MB');
      expect(back.notebooks.length, 1);

      final nb2 = back.notebooks.single;
      expect(nb2.name, '统计学大师之路');
      expect(nb2.bookIds, <String>[book.id]);
      // v6 起摘录的家在全库表上（跟着书走），不在笔记本里。
      final m2 = back.markups.single;
      expect(m2.text, '看到领航员');
      expect(m2.bookId, book.id);
      expect(m2.rects.single, const Rect4(10.5, 20.25, 40, 12));
      expect(m2.start, 1234);
      expect(m2.comment, '港口管理制度');
      expect(nb2.outline.single.markupId, m2.id);
      expect(nb2.markups, isEmpty, reason: 'v6 起笔记本身上不再挂摘录');
    });

    test('未知的摘录类型不会崩，退回高亮', () {
      final json = <String, dynamic>{
        'version': 2,
        'notebooks': <dynamic>[
          <String, dynamic>{
            'id': 'nb_1',
            'name': 'x',
            'bookIds': <dynamic>[],
            'markups': <dynamic>[
              <String, dynamic>{'id': 'mk_1', 'bookId': 'bk_1', 'page': 1, 'kind': 'futureKind', 'text': 't'}
            ],
            'outline': <dynamic>[],
          }
        ],
      };
      final lib = LibraryCodec.decode(json);
      // 老文件的摘录写在笔记本里，读进来会搬进全库表，所以仍然读得到。
      expect(lib.markups.single.kind, MarkupKind.highlight);
    });

    test('v1 旧文件里摘录写的是 docId，读得回来', () {
      // 这份数据真的存在过：v1 把「书」叫 doc。升级不能让老用户的摘录全丢。
      final lib = LibraryCodec.decode(<String, dynamic>{
        'version': 1,
        'notebooks': <dynamic>[
          <String, dynamic>{
            'id': 'nb_1',
            'name': 'x',
            'docs': <dynamic>[
              <String, dynamic>{'id': 'doc_7', 'name': 'a.pdf'}
            ],
            'markups': <dynamic>[
              <String, dynamic>{'id': 'mk_1', 'docId': 'doc_7', 'page': 3, 'text': '旧摘录'}
            ],
          }
        ],
      });
      expect(lib.markups.single.bookId, 'doc_7');
    });

    test('空字段能容忍（向前兼容）', () {
      final lib = LibraryCodec.decode(<String, dynamic>{'version': 2});
      expect(lib.notebooks, isEmpty);
      expect(lib.books, isEmpty);
    });
  });

  group('书与笔记本是多对多', () {
    late Library lib;
    late LibraryService svc;
    late Book book;

    setUp(() {
      lib = Library();
      svc = LibraryService(lib);
      book = svc.importBook(fileName: '政府论.pdf', pageCount: 200);
    });

    test('同一本书进两个笔记本，两边进度各走各的', () {
      final a = svc.addNotebook('政治学', bookIds: <String>[book.id]);
      final b = svc.addNotebook('西方哲學', bookIds: <String>[book.id]);
      svc.setPage(a.id, 50);
      svc.setPage(b.id, 120);

      expect(lib.booksOf(a).single.id, book.id);
      expect(lib.booksOf(b).single.id, book.id);
      expect(a.page, 50);
      expect(b.page, 120);
      expect(lib.progressOf(a), closeTo(0.25, 1e-9));
      expect(lib.progressOf(b), closeTo(0.6, 1e-9));
    });

    test('从笔记本里拿掉书，书还在书库里', () {
      final a = svc.addNotebook('政治学', bookIds: <String>[book.id]);
      svc.removeBookFromNotebook(a.id, book.id);
      expect(a.bookIds, isEmpty);
      expect(lib.books.length, 1);
      expect(lib.bookById(book.id), isNotNull);
    });

    test('删笔记本绝不动书', () {
      final a = svc.addNotebook('政治学', bookIds: <String>[book.id]);
      svc.addTextExcerpt(notebookId: a.id, bookId: book.id, page: 1, text: 'x', rects: const <Rect4>[]);
      expect(svc.removeNotebook(a.id), isTrue);
      expect(lib.notebooks, isEmpty);
      expect(lib.books.length, 1, reason: '书是纯资源，删笔记本不该影响它');
    });

    test('删除书是「软删除」：行留着、bookIds 留着、笔记全部保留', () {
      // 旧口径：removeBook 把书从库上 removeWhere 硬删，顺手把各笔记本的
      // bookIds 也摘干净，理由是「留着悬空 id 会让封面变空、进度算不出来」。
      // 用户改口径了：删书 = 把书标记成「失落笔记」，保留原笔记的所有状态、
      // 变灰、不可跳转、并显示它曾经的书名。书那一行必须留下 —— 书名是从
      // fileName 现算的，行没了名字就没了。
      final a = svc.addNotebook('政治学', bookIds: <String>[book.id]);
      svc.setPrimaryBook(a.id, book.id);
      expect(svc.removeBook(book.id), isTrue);

      expect(lib.bookById(book.id), isNotNull, reason: '软删除：行留着，书名与 id 才留得住');
      expect(lib.bookById(book.id)!.isLost, isTrue);
      expect(lib.books.length, 1, reason: '不是 removeWhere，长度不变');
      expect(a.bookIds, <String>[book.id],
          reason: 'bookIds 里留着它 —— 这是「这条失落笔记属于哪个笔记本」的唯一来源');
      expect(a.primaryBookId, book.id,
          reason: '主力书 id 也留着：书复活后自动恢复，用户不用重设；封面/进度靠 primaryBookOf 返回 null 解决');
      expect(lib.primaryBookOf(a), isNull, reason: '但当前主力书解析不出来 —— 它打不开');
      expect(lib.liveBooks, isEmpty);
      expect(lib.lostBooks.map((b) => b.id), <String>[book.id]);
      expect(svc.removeBook(book.id), isFalse, reason: '重复调用返回 false（判据是原本是否失落，不是长度）');
    });

    test('失落书不出现在活书列表，但 bookById 仍解析得到', () {
      final a = svc.addNotebook('政治学', bookIds: <String>[book.id]);
      final other = svc.importBook(fileName: '活着.pdf');

      expect(lib.liveBooks.map((b) => b.id), <String>[book.id, other.id],
          reason: '两本都活着，书架上都该有（截断顺序按导入顺序）');
      expect(lib.booksOf(a).map((b) => b.id), <String>[book.id], reason: '失落前照旧在列表里');

      svc.removeBook(book.id);

      expect(lib.liveBooks.map((b) => b.id), <String>[other.id], reason: '书架上不该有失落书那一格');
      expect(lib.booksOf(a), isEmpty, reason: 'booksOf 自动只给活书 —— 不靠界面各自过滤');
      expect(lib.booksOf(a).contains(lib.bookById(book.id)), isFalse);
      expect(lib.bookById(book.id), isNotNull, reason: '但按 id 仍查得到：书名与身份从这里取');
      expect(lib.bookById(book.id)!.title, book.title, reason: '曾经的书名还在');
    });

    test('重复导入同一本书不会在库里出现两份', () {
      final again = svc.importBook(fileName: '政府论.pdf', pageCount: 210, sizeBytes: 1234);
      expect(lib.books.length, 1);
      expect(again.id, book.id);
      expect(again.pageCount, 210, reason: '这次才知道的页数要补上');
    });

    test('同名不同大小视为两本不同的书', () {
      svc.importBook(fileName: '政府论.pdf', sizeBytes: 1234);
      svc.importBook(fileName: '政府论.pdf', sizeBytes: 9999);
      expect(lib.books.length, 2, reason: '同名不同书很常见，只按文件名去重会吃掉一本');
    });

    test('主力书默认取第一本，也可以手动改', () {
      final second = svc.importBook(fileName: '政府论·下.pdf', pageCount: 180);
      final a = svc.addNotebook('政治学', bookIds: <String>[book.id, second.id]);
      expect(lib.primaryBookOf(a)!.id, book.id);
      expect(svc.setPrimaryBook(a.id, second.id), isTrue);
      expect(lib.primaryBookOf(a)!.id, second.id);
    });

    test('不能把不在笔记本里的书设成主力书', () {
      final other = svc.importBook(fileName: '别人的书.pdf');
      final a = svc.addNotebook('政治学', bookIds: <String>[book.id]);
      expect(svc.setPrimaryBook(a.id, other.id), isFalse);
      expect(lib.primaryBookOf(a)!.id, book.id);
    });

    test('空笔记本没有主力书，进度是 0 而不是崩', () {
      final a = svc.addNotebook('草稿');
      expect(a.isEmpty, isTrue);
      expect(lib.primaryBookOf(a), isNull);
      expect(lib.progressOf(a), 0);
    });
  });

  group('文件夹是索引，不是目录', () {
    late Library lib;
    late LibraryService svc;
    late Book book;
    late Notebook nb;
    late BookFolder folder;

    setUp(() {
      lib = Library();
      svc = LibraryService(lib);
      book = svc.importBook(fileName: 'a.pdf');
      nb = svc.addNotebook('政治学', bookIds: <String>[book.id]);
      folder = svc.addFolder('重点书目');
    });

    test('同一个笔记本可以同时归入多个文件夹', () {
      final other = svc.addFolder('政治 / 历史');
      expect(svc.setMembership(nb.id, folder.id, true), isTrue);
      expect(svc.setMembership(nb.id, other.id, true), isTrue);
      expect(nb.folderIds.length, 2);
      expect(lib.notebooksIn(folder.id).single.id, nb.id);
      expect(lib.notebooksIn(other.id).single.id, nb.id);
    });

    test('删掉文件夹，笔记本和书都还在', () {
      svc.setMembership(nb.id, folder.id, true);
      expect(svc.removeFolder(folder.id), isTrue);
      expect(lib.folders, isEmpty);
      expect(lib.notebooks.single.id, nb.id);
      expect(lib.books.length, 1);
      expect(nb.folderIds, isEmpty, reason: '只抹掉那条引用');
    });

    test('系统文件夹不给删也不给改名', () {
      final recent = BookFolder(id: kRecentFolderId, name: '最近使用的笔记本', system: true);
      lib.folders.add(recent);
      expect(svc.removeFolder(recent.id), isFalse);
      expect(svc.renameFolder(recent.id, '乱改'), isFalse);
      expect(recent.name, '最近使用的笔记本');
    });

    test('最近使用的笔记本按上次打开倒序，且不收空笔记本', () {
      final empty = svc.addNotebook('草稿');
      final older = svc.addNotebook('旧的', bookIds: <String>[book.id]);
      svc.touchNotebook(nb.id, at: DateTime(2026, 10, 16));
      svc.touchNotebook(older.id, at: DateTime(2026, 10, 10));
      svc.touchNotebook(empty.id, at: DateTime(2026, 10, 20));

      final recent = lib.recentNotebooks();
      expect(recent.map((n) => n.name), <String>['政治学', '旧的']);
      expect(recent.any((n) => n.id == empty.id), isFalse);
    });

    test('挪动文件夹会整份回写序号', () {
      final b = svc.addFolder('B');
      final c = svc.addFolder('C');
      expect(<double>[folder.order, b.order, c.order], <double>[1, 2, 3]);
      expect(svc.moveFolder(c.id, -1), isTrue);
      expect(<double>[folder.order, c.order, b.order], <double>[1, 2, 3]);
      expect(svc.moveFolder(folder.id, -1), isFalse, reason: '已经在最前了');
    });
  });

  group('标签', () {
    late Library lib;
    late LibraryService svc;
    late Notebook a;
    late Notebook b;

    setUp(() {
      lib = Library();
      svc = LibraryService(lib);
      a = svc.addNotebook('政治学');
      b = svc.addNotebook('西方哲學');
    });

    test('贴标签时会自动把标签建出来', () {
      expect(svc.addTag(a.id, '重点'), isTrue);
      expect(lib.tags.single.name, '重点');
      expect(svc.addTag(a.id, '重点'), isFalse, reason: '重复贴同一个标签不该有变化');
      expect(a.tags, <String>['重点']);
    });

    test('改名会改写所有笔记本身上的引用', () {
      svc.addTag(a.id, '重点');
      svc.addTag(b.id, '重点');
      expect(svc.renameTag('重点', '核心'), 2);
      expect(a.tags, <String>['核心']);
      expect(b.tags, <String>['核心']);
      expect(lib.tagByName('重点'), isNull);
      expect(lib.tagsInUse().single.name, '核心');
    });

    test('改成已存在的名字就是合并，不是报错', () {
      svc.addTag(a.id, '重点');
      svc.addTag(a.id, '必读');
      svc.addTag(b.id, '必读');
      svc.renameTag('重点', '必读');
      expect(a.tags, <String>['必读'], reason: '用户把两个标签改成同名，意思就是想合并');
      expect(b.tags, <String>['必读']);
      expect(lib.tags.length, 1);
    });

    test('删标签会从所有笔记本身上摘掉', () {
      svc.addTag(a.id, '重点');
      svc.addTag(b.id, '重点');
      expect(svc.deleteTag('重点'), 2);
      expect(a.tags, isEmpty);
      expect(b.tags, isEmpty);
      expect(lib.tags, isEmpty);
    });

    test('标签清单按用得多排前面，且只列在用的', () {
      svc.addTag(a.id, '重点');
      svc.addTag(b.id, '重点');
      svc.addTag(a.id, '必读');
      svc.ensureTag('没人用的');
      expect(lib.tagsInUse().map((t) => t.name), <String>['重点', '必读']);
      expect(lib.tagCountOf('重点'), 2);
    });

    test('换色改的是标签本身，全库同名标签一起变', () {
      svc.addTag(a.id, '重点');
      svc.addTag(b.id, '重点');
      expect(svc.recolorTag('重点', 0xFFDD3333), isTrue);
      expect(lib.tagByName('重点')!.color, 0xFFDD3333);
    });
  });

  group('摘录与大纲', () {
    late Library lib;
    late LibraryService svc;
    late Book book;
    late Notebook nb;

    setUp(() {
      lib = Library();
      svc = LibraryService(lib);
      book = svc.importBook(fileName: 'a.pdf', pageCount: 10);
      nb = svc.addNotebook('测试本', bookIds: <String>[book.id]);
    });

    test('摘录会自动在大纲里生成一条挂接它的节点', () {
      final r = svc.addTextExcerpt(
        notebookId: nb.id,
        bookId: book.id,
        page: 3,
        text: '第一段摘录',
        rects: const <Rect4>[Rect4(1, 2, 3, 4)],
      );
      expect(lib.markupsOf(nb).length, 1);
      expect(nb.outline.length, 1);
      expect(r.node.markupId, r.markup.id);
      expect(r.node.title, '第一段摘录');
      expect(svc.nodeOfMarkup(nb.id, r.markup.id)!.id, r.node.id);
      expect(lib.noteCountOf(nb), 1);
    });

    test('同级节点按加入顺序递增 order', () {
      final a = svc.addTextExcerpt(notebookId: nb.id, bookId: book.id, page: 1, text: 'a', rects: const <Rect4>[]);
      final b = svc.addTextExcerpt(notebookId: nb.id, bookId: book.id, page: 2, text: 'b', rects: const <Rect4>[]);
      expect(a.node.order, lessThan(b.node.order));
      expect(nb.childrenOf(null).map((n) => n.title), <String>['a', 'b']);
    });

    test('可以挂到指定父节点下', () {
      final parent = svc.addOutlineNode(nb.id, title: '第一章');
      final child = svc.addTextExcerpt(
        notebookId: nb.id,
        bookId: book.id,
        page: 5,
        text: '子摘录',
        rects: const <Rect4>[],
        parentId: parent.id,
      );
      expect(child.node.parentId, parent.id);
      expect(nb.childrenOf(parent.id).map((n) => n.title), <String>['子摘录']);
      expect(child.node.order, 1.0);
    });

    test('删除节点默认只拆这条枝桠，不动全库那一条摘录（本次口径修订）', () {
      // 旧口径是「删节点连带删摘录」—— 那是「一切账目在笔记本」时代的做法。
      // 现在摘录的老家是书：同一个笔记本里可以挂多处、别的笔记本也可能挂着它，
      // 删一处引用就抹掉全库那一条，等于替用户别的引用做了决定。
      final parent = svc.addOutlineNode(nb.id, title: '第一章');
      svc.addTextExcerpt(
        notebookId: nb.id,
        bookId: book.id,
        page: 5,
        text: '子摘录',
        rects: const <Rect4>[],
        parentId: parent.id,
      );
      expect(lib.markupsOf(nb).length, 1);
      expect(svc.removeOutlineNode(nb.id, parent.id), isTrue);
      expect(nb.outline, isEmpty, reason: '子节点不能留成孤儿');
      expect(lib.markups.length, 1, reason: '摘录的老家是书，删一处引用不该带走全库那一条');
      expect(lib.markupsOf(nb).single.text, '子摘录', reason: '摘录本身还在，只是没有枝桠挂它了');
    });

    test('显式传 removeMarkupToo: true 时才会连带删掉摘录', () {
      // 这条支路留给「这条摘录就是靠这个节点活着的」特例。默认值翻面以后，
      // 得有人守着它，否则 removeMarkupToo 会变成一个没有任何调用点的死参数。
      final r = svc.addTextExcerpt(
          notebookId: nb.id, bookId: book.id, page: 5, text: '连根拔', rects: const <Rect4>[]);
      expect(svc.removeOutlineNode(nb.id, r.node.id, removeMarkupToo: true), isTrue);
      expect(nb.outline, isEmpty);
      expect(lib.markups, isEmpty, reason: '显式要求连带删除时，全库那一条要一起走');
    });

    test('删大纲节点（默认）不动笔记本体，别的笔记本指向同一条摘录的节点仍在', () {
      final other = svc.addNotebook('另一个本', bookIds: <String>[book.id]);
      final r = svc.addTextExcerpt(
          notebookId: nb.id, bookId: book.id, page: 1, text: '一', rects: const <Rect4>[]);
      // B 里也挂一处指向同一条摘录的节点（书级摘录，两个笔记本可以各挂各的）。
      other.outline.add(OutlineNode(
          id: 'nd_other', order: 1.0, title: '一', markupId: r.markup.id));

      expect(svc.removeOutlineNode(nb.id, r.node.id), isTrue);
      expect(nb.outline, isEmpty, reason: '只拆掉本笔记本这一处引用');
      expect(lib.markupsOf(nb), hasLength(1),
          reason: '书还在这个笔记本里，摘录依旧可见 —— 只是再没有枝桠挂它（节点和视野是两件事）');
      expect(other.outline.single.id, 'nd_other', reason: '别的笔记本的枝桠原样留着');
      expect(lib.markups.length, 1, reason: '摘录是全库那一条，没被带走');
      expect(lib.markupsOf(other), hasLength(1), reason: 'B 那边照旧看得见它');
    });

    test('一条摘录挂两处时 nodesOfMarkup 收回全部，nodeOfMarkup 仍给第一个', () {
      final parent = svc.addOutlineNode(nb.id, title: '第一章');
      final r = svc.addTextExcerpt(
          notebookId: nb.id, bookId: book.id, page: 1, text: '同一条挂两处', rects: const <Rect4>[]);
      // 第二条引用：同一个笔记本里再挂一处（跨书嫁接、主题阅读里是常态）。
      nb.outline.add(OutlineNode(
          id: 'nd_dup', parentId: parent.id, order: 1.0, title: '同一条挂两处', markupId: r.markup.id));

      final nodes = svc.nodesOfMarkup(nb.id, r.markup.id);
      expect(nodes.length, 2, reason: '摘录是全库一条，大纲位置只是引用，引用可以是复数');
      expect(nodes.map((n) => n.id).toSet(), <String>{r.node.id, 'nd_dup'});
      expect(svc.nodeOfMarkup(nb.id, r.markup.id)!.id, r.node.id, reason: '兼容入口给第一个命中的');
      expect(lib.markups.length, 1, reason: '两处引用仍然只有一条摘录');
    });

    test('书被移出笔记本后：节点留在原位、可判为外链，别的笔记本形状逐字不变', () {
      // 甲案的基线：枝桠位置永不改变。书只是不再属于这个笔记本，老家（书）还在书库。
      final a = svc.addNotebook('甲', bookIds: <String>[book.id]);
      final b = svc.addNotebook('乙', bookIds: <String>[book.id]);
      final r = svc.addTextExcerpt(
          notebookId: a.id, bookId: book.id, page: 1, text: '一', rects: const <Rect4>[]);
      b.outline.add(OutlineNode(id: 'nd_b', order: 2.0, title: '乙的引用', markupId: r.markup.id));
      final bShape = b.outline.map(shapeOfNode).toList();

      expect(svc.removeBookFromNotebook(a.id, book.id), isTrue);

      expect(a.outline.single.id, r.node.id, reason: '枝桠位置永不改变，不重排也不折叠');
      expect(shapeOfNode(a.outline.single), shapeOfNode(r.node));
      expect(lib.isExternalRef(a, a.outline.single), isTrue, reason: '这本书不再属于这个笔记本 → 外链');
      expect(lib.externalRefsOf(a).map((n) => n.id), <String>[r.node.id]);
      expect(lib.isExternalRef(b, b.outline.single), isFalse, reason: '乙还含这本书，是自家人');
      expect(b.outline.map(shapeOfNode).toList(), bShape, reason: '另一个笔记本的树形状逐字不变');
      expect(lib.markups.length, 1, reason: '摘录一条都没被删 —— 它的老家是书');
      expect(lib.bookById(book.id), isNotNull, reason: '书还在书库，只是不再属于甲');
    });

    test('把书加回来后：枝桠逐字复原、摘录重新可见', () {
      final a = svc.addNotebook('甲', bookIds: <String>[book.id]);
      final r = svc.addTextExcerpt(
          notebookId: a.id, bookId: book.id, page: 1, text: '一', rects: const <Rect4>[]);
      final before = a.outline.map(shapeOfNode).toList();

      svc.removeBookFromNotebook(a.id, book.id);
      expect(lib.isExternalRef(a, a.outline.single), isTrue);
      expect(lib.markupsOf(a), isEmpty, reason: '看不见了，但节点还在（这就是甲案要灰显的那一态）');

      expect(svc.addBookToNotebook(a.id, book.id), isTrue);
      expect(a.outline.map(shapeOfNode).toList(), before, reason: '加回来是逐字复原，不重排、不重建');
      expect(lib.isExternalRef(a, a.outline.single), isFalse, reason: '恢复成自家人');
      expect(lib.markupsOf(a).single.id, r.markup.id, reason: '摘录重新可见');
      expect(lib.externalRefsOf(a), isEmpty);
    });

    test('删摘录会同步清掉指向它的大纲节点', () {
      final r = svc.addTextExcerpt(
          notebookId: nb.id, bookId: book.id, page: 1, text: 'x', rects: const <Rect4>[]);
      expect(svc.removeMarkup(nb.id, r.markup.id), isTrue);
      expect(nb.outline, isEmpty, reason: '不能留下指向不存在摘录的节点');
      expect(svc.removeMarkup(nb.id, r.markup.id), isFalse);
    });

    test('整本书失落（软删除）后：判为 lostBook 而非外链，且照旧删得掉', () {
      // 与「书被移出笔记本」是两支：那条书还活着（能加回来）= externalRef；
      // 这条书已失落 = lostBook（不可跳转，界面给的是按书标识 + 原书名）。
      // 两者必须判得开 —— 判混了界面就会为失落书亮一个点不动的「加回来」。
      final r = svc.addTextExcerpt(
          notebookId: nb.id, bookId: book.id, page: 1, text: '孤本笔记', rects: const <Rect4>[]);

      expect(svc.removeBook(book.id), isTrue);

      expect(lib.bookById(book.id), isNotNull, reason: '软删除：行留着，书名才留得住');
      expect(lib.bookById(book.id)!.isLost, isTrue);
      expect(nb.outline.single.id, r.node.id, reason: '节点留在树上，位置不变');
      expect(lib.noteStateOf(nb, nb.outline.single), NoteState.lostBook);
      expect(lib.isExternalRef(nb, nb.outline.single), isFalse,
          reason: '失落 ≠ 外链：外链是「书还在、能加回来」');
      expect(lib.externalRefsOf(nb), isEmpty, reason: '外链名单里不含失落笔记');
      expect(lib.markupsOf(nb), hasLength(1), reason: '保留原笔记的所有状态 —— 仍可见，只是变灰');

      // 状态判定改了以后，删除闸门那条第二条路不许跟着坏掉。
      expect(svc.removeMarkup(nb.id, r.markup.id), isTrue, reason: '树上仍挂着它，就还删得掉');
      expect(nb.outline, isEmpty);
      expect(lib.markups, isEmpty);
    });

    test('不能把节点拖进自己的子树里', () {
      final parent = svc.addOutlineNode(nb.id, title: '第一章');
      final child = svc.addOutlineNode(nb.id, title: '第一节', parentId: parent.id);
      expect(svc.moveNode(nb.id, parent.id, newParentId: child.id), isFalse);
      expect(nb.nodeById(parent.id)!.parentId, isNull);
    });

    test('同一本书在两个笔记本里看到的是同一批摘录（本次口径修订）', () {
      // 这一条原来断言「互不干扰」—— 那是旧口径（一切账目在笔记本）。用户明确
      // 要求改成「一本书的笔记跟着这本书走」：这本书在很多笔记本里都存在时，
      // 它的笔记在各个笔记本里都保持相同。所以现在断言的是同一批。
      final other = svc.addNotebook('另一个本', bookIds: <String>[book.id]);
      final a = svc.addTextExcerpt(
          notebookId: nb.id, bookId: book.id, page: 1, text: '书级笔记', rects: const <Rect4>[]);

      expect(identical(svc.markupsOfBook(other.id, book.id).single, a.markup), isTrue,
          reason: '在 A 里记的，B 里看到的是同一条，不是各存一份副本');
      a.markup.updatedAt = DateTime(2030);
      expect(svc.markupsOfBook(other.id, book.id).single.updatedAt, DateTime(2030),
          reason: '改一处，另一个笔记本立刻同变');

      expect(svc.removeNotebook(nb.id), isTrue);
      expect(svc.markupsOfBook(other.id, book.id).single.id, a.markup.id,
          reason: '删笔记本不动书级笔记');
    });
  });

  group('存储', () {
    test('存下去再读回来是一样的一份库', () async {
      final store = MemoryStore();
      final svc = LibraryService(Library());
      final book = svc.importBook(fileName: 'a.epub', sizeBytes: 2048);
      final nb = svc.addNotebook('本子', bookIds: <String>[book.id]);
      svc.addTag(nb.id, '重点');
      svc.addTextExcerpt(notebookId: nb.id, bookId: book.id, page: 7, text: 'x', rects: const <Rect4>[]);

      await store.save(svc.library);
      final back = await store.load();

      expect(store.saveCount, 1);
      expect(back!.books.single.format, BookFormat.epub);
      expect(back.notebooks.single.tags, <String>['重点']);
      expect(back.markups.length, 1, reason: '摘录跟着库走，不在笔记本里');
    });

    test('没存过的时候 load 返回 null，而不是空库', () async {
      expect(await MemoryStore().load(), isNull);
    });

    test('id 生成器会从已有数据恢复计数，重开后不会撞 id', () {
      final lib = Library();
      final svc = LibraryService(lib);
      final book = svc.importBook(fileName: 'c.pdf');
      final nb = svc.addNotebook('库', bookIds: <String>[book.id]);
      svc.addTextExcerpt(notebookId: nb.id, bookId: book.id, page: 1, text: 'a', rects: const <Rect4>[]);
      svc.addTextExcerpt(notebookId: nb.id, bookId: book.id, page: 1, text: 'b', rects: const <Rect4>[]);

      // 模拟「重开程序」：用同一份数据重新建一个 service
      final svc2 = LibraryService(lib);
      final r = svc2.addTextExcerpt(
          notebookId: nb.id, bookId: book.id, page: 2, text: 'c', rects: const <Rect4>[]);

      final ids = lib.markups.map((m) => m.id).toList();
      expect(ids.toSet().length, ids.length, reason: 'id 不能重复');
      expect(r.markup.id, 'mk_3');
    });
  });

  group('小工具', () {
    test('格式从扩展名判，不认的退回 other 而不是抛异常', () {
      expect(bookFormatFromExt('a.PDF'), BookFormat.pdf);
      expect(bookFormatFromExt('a.epub'), BookFormat.epub);
      expect(bookFormatFromExt('a.azw3'), BookFormat.mobi);
      expect(bookFormatFromExt('a.djvu'), BookFormat.other);
      expect(bookFormatFromExt('没有扩展名'), BookFormat.other);
    });

    test('书名取自文件名，去掉扩展名', () {
      expect(Book(id: 'b', fileName: '政治学通识.epub', format: BookFormat.epub).title, '政治学通识');
      expect(Book(id: 'b', fileName: '没有点', format: BookFormat.other).title, '没有点');
      expect(Book(id: 'b', fileName: '.gitignore', format: BookFormat.other).title, '.gitignore');
    });

    test('字节数写成人看的', () {
      expect(humanSize(0), '—');
      expect(humanSize(2048), '2 KB');
      expect(humanSize(5 * 1024 * 1024), '5.0 MB');
      expect(humanSize(3 * 1024 * 1024 * 1024), '3.00 GB');
    });

    test('矩形往返', () {
      const r = Rect4(1.5, 2.5, 3, 4);
      expect(Rect4.fromJson(r.toJson()), r);
    });
  });
}
