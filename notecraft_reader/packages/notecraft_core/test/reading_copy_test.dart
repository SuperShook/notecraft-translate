/// 数据层 · 阅读副本（裸文档迁移 · 模式三）的测试。
///
/// 这一组守的不是 happy path，而是**边界**：一份阅读副本必须能独立打开，
/// 又必须一条笔记归属都不带。所以测的重点是：
///   * 导出**只读**（原库逐字不变）；
///   * 导出**搜不到**任何引用指针与账目（comment / blocks / notebookId /
///     复习卡 / 页间链接 / 文件夹 / 标签 / 其它书的 id）；
///   * 只带纯色块高亮（keepKinds 未显式放开时，其余六种一条都不带）；
///   * 读回来是一个**能正常显示和计数**的新笔记本，
///     且 id 用目标库的生成器重编、与老数据不撞车；
///   * 坏输入整份拒绝，且**目标库一个字不动**。
import 'dart:convert';

import 'package:notecraft_core/notecraft_core.dart';
import 'package:test/test.dart';

/// 一整库快照 —— 深比较用。JSON 逐字相同就等于整库逐字相同。
String snapshotOf(Library lib) => jsonEncode(LibraryCodec.encode(lib));

/// 造一份「什么都有一点」的源库。
///
/// 刻意含：书级高亮两条、另外五种摘录各一条、一条带批注与子块的高亮、
/// 一条 notebookId 非空的高亮、第二本书、第二本书里的一条摘录、
/// 复习卡、页间链接、文件夹、标签、备注。
/// 只放一条高亮的库，往返跑绿了也证明不了「裸」这件事。
({
  Library lib,
  LibraryService svc,
  Book book,
  Book otherBook,
  Notebook nb,
  Markup h1,
  Markup h2,
}) makeSourceLibrary() {
  final Library lib = Library();
  final LibraryService svc = LibraryService(lib);

  svc.addFolder('经济学');

  final Book book = svc.importBook(
    fileName: '政治学通识.pdf',
    path: r'C:\Books\政治学通识.pdf',
    sizeBytes: 1234567,
    pageCount: 342,
    fileTime: DateTime.utc(2024, 3, 4, 5, 6, 7),
  );
  book.author = '包刚升';

  final Notebook nb = svc.addNotebook('政治学', bookIds: <String>[book.id]);
  svc.setRemark(nb.id, '寒假读完');
  svc.addTag(nb.id, '在读');

  // 高亮 #1：带批注与子块（都要被丢掉），几何两个矩形。
  final Markup h1 = svc
      .addTextExcerpt(
        notebookId: nb.id,
        bookId: book.id,
        page: 26,
        text: '看到领航员',
        rects: const <Rect4>[Rect4(10.5, 20.25, 40, 12), Rect4(9.5, 34.5, 37, 12)],
        color: '#FFE082',
        start: 1234,
        length: 5,
        comment: '港口管理制度',
        title: '领航',
      )
      .markup;
  svc.addBlock(nb.id, h1.id, text: '用户自己写的子块');
  svc.gradeCard(h1.id, ReviewGrade.good, now: DateTime.utc(2026, 1, 1));

  // 高亮 #2：干净的纯色高亮（往返要逐字还原的那一条）。
  final Markup h2 = svc
      .addTextExcerpt(
        notebookId: nb.id,
        bookId: book.id,
        page: 5,
        text: '政府的目的是保护财产',
        rects: const <Rect4>[Rect4(12, 30, 88, 12.5)],
        color: '#FBE9A8',
        start: 512,
        length: 11,
      )
      .markup;

  // 另外五种摘录：都带着「别义」，默认一条都不该进副本。
  svc.addTextExcerpt(
    notebookId: nb.id,
    bookId: book.id,
    page: 30,
    text: '斯密的看不见的手',
    rects: const <Rect4>[Rect4(8, 44, 60, 11)],
    kind: MarkupKind.underline,
    start: 2048,
    length: 8,
  );
  svc.addTextExcerpt(
    notebookId: nb.id,
    bookId: book.id,
    page: 31,
    text: '波浪线标的那句',
    rects: const <Rect4>[Rect4(8, 55, 60, 11)],
    kind: MarkupKind.wavy,
  );
  svc.addTextExcerpt(
    notebookId: nb.id,
    bookId: book.id,
    page: 32,
    text: '删掉的那句',
    rects: const <Rect4>[Rect4(8, 66, 60, 11)],
    kind: MarkupKind.strike,
  );
  svc.addTextExcerpt(
    notebookId: nb.id,
    bookId: book.id,
    page: 33,
    text: '方框里的那句',
    rects: const <Rect4>[Rect4(8, 77, 60, 11)],
    kind: MarkupKind.boxComment,
    comment: '这是方框批注',
  );
  svc.addTextExcerpt(
    notebookId: nb.id,
    bookId: book.id,
    page: 34,
    text: '图片摘录：要带图才能显示',
    rects: const <Rect4>[Rect4(8, 88, 60, 60)],
    kind: MarkupKind.imageExcerpt,
  );
  svc.addTextExcerpt(
    notebookId: nb.id,
    bookId: book.id,
    page: 35,
    text: '手写墨迹：要带笔迹数据才能显示',
    rects: const <Rect4>[Rect4(8, 99, 60, 40)],
    kind: MarkupKind.ink,
  );

  // notebookId 非空的高亮：它属于这本笔记本，不是书级素材 —— 默认也不该进副本。
  lib.markups.add(Markup(
    id: svc.ids.next('mk'),
    bookId: book.id,
    notebookId: nb.id,
    page: 99,
    kind: MarkupKind.highlight,
    text: '这本笔记本自己的高亮',
  ));

  // 第二本书 + 它自己的一条高亮：绝不能跟着第一本书的副本走。
  final Book otherBook = svc.importBook(
    fileName: '福格行为模型.epub',
    path: r'C:\Books\福格行为模型.epub',
    sizeBytes: 7654321,
    pageCount: 100,
  );
  final Notebook otherNb = svc.addNotebook('行为设计', bookIds: <String>[otherBook.id]);
  svc.addTextExcerpt(
    notebookId: otherNb.id,
    bookId: otherBook.id,
    page: 7,
    text: '别把它带走',
    rects: const <Rect4>[Rect4(1, 2, 3, 4)],
  );

  // 页间链接与自由类目记录：都是「引用指针 / 账目」，一条都不许进副本。
  svc.addLink(
    bookId: book.id,
    from: LinkAnchor(kind: LinkTargetKind.bookPage, bookId: book.id, page: 26),
    to: LinkAnchor(kind: LinkTargetKind.bookPage, bookId: book.id, page: 5),
  );
  svc.addRecord(
    'flashcard',
    title: '什么是机会成本',
    body: '放弃的最高价值选项',
    data: <String, dynamic>{'front': '机会成本', 'due': '2026-01-01'},
  );

  return (
    lib: lib,
    svc: svc,
    book: book,
    otherBook: otherBook,
    nb: nb,
    h1: h1,
    h2: h2,
  );
}

/// 把副本 JSON 当文本读，转成可改的 Map —— 造坏输入用。
Map<String, dynamic> asMap(String text) =>
    (jsonDecode(text) as Map<dynamic, dynamic>).cast<String, dynamic>();

void main() {
  group('导出只读', () {
    test('导出前后原库逐字不变（LibraryCodec.encode 深比较）', () {
      final t = makeSourceLibrary();
      final String before = snapshotOf(t.lib);
      exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5));
      expect(snapshotOf(t.lib), before, reason: '导出是「看一眼」，不该改原库一个字段。');
    });

    test('同一本书导出两次逐字相同（时间固定住时）', () {
      final t = makeSourceLibrary();
      final DateTime at = DateTime.utc(2026, 1, 2, 3, 4, 5);
      final String a = exportReadingCopy(t.lib, t.book.id, now: at);
      final String b = exportReadingCopy(t.lib, t.book.id, now: at);
      expect(b, a, reason: '阅读顺序要稳定（List.sort 不保证稳定，得靠 id 兜底）。');
    });
  });

  group('导出内容', () {
    test('信封带自己的 format 与 version，且 meta 报出条数、页数与书名', () {
      final t = makeSourceLibrary();
      final Map<String, dynamic> j =
          asMap(exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5)));
      expect(j['format'], kReadingExportFormat);
      expect(j['format'], isNot(kLibraryExportFormat), reason: '两条导入路径的标记必须分开。');
      expect(j['version'], kReadingExportVersion);
      expect(j['exportedAt'], DateTime.utc(2026, 1, 2, 3, 4, 5).toIso8601String());
      final Map<String, dynamic> meta = (j['meta'] as Map<dynamic, dynamic>).cast<String, dynamic>();
      expect(meta['highlights'], 2);
      expect(meta['pages'], 342);
      expect(meta['title'], '政治学通识');
      expect(j['notebookName'], '政治学通识 阅读副本');
    });

    test('副本里只有这一本书，第二本书连书名都搜不到', () {
      final t = makeSourceLibrary();
      final String text = exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5));
      final Map<String, dynamic> j = asMap(text);
      final ReadingCopy copy = ReadingCopy.parse(text);
      expect(j.containsKey('books'), isFalse, reason: '副本不是库：不该有库的顶层列表。');
      expect(copy.book.fileName, '政治学通识.pdf');
      expect(copy.book.author, '包刚升');
      expect(copy.book.pageCount, 342);
      expect(copy.book.sizeBytes, 1234567);
      expect(copy.book.color, 0xFF8A8A8A);
      expect(copy.highlights.length, 2);
      expect(text.contains('福格行为模型'), isFalse);
      expect(text.contains('别把它带走'), isFalse);
      expect(text.contains(t.otherBook.id), isFalse);
    });

    test('导出里搜不到 comment / blocks / notebookId / 记录 / 链接 / 文件夹 / 标签', () {
      final t = makeSourceLibrary();
      final String text = exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5));
      for (final String key in <String>[
        'comment',
        'blocks',
        'notebookId',
        'records',
        'links',
        'folders',
        'tags',
        'outline',
        'parentId',
        'created',
        'updatedAt',
      ]) {
        expect(text.contains('"' + key + '"'), isFalse, reason: '副本里不该出现 ' + key + ' 这个键。');
      }
      expect(text.contains('港口管理制度'), isFalse, reason: '用户的批注是笔记，不是素材。');
      expect(text.contains('用户自己写的子块'), isFalse, reason: '子块同样是用户写的内容。');
      expect(text.contains('这本笔记本自己的高亮'), isFalse);
      expect(text.contains('什么机会成本'), isFalse);
      expect(text.contains('经济学'), isFalse);
      expect(text.contains('在读'), isFalse);
      expect(text.contains('寒假读完'), isFalse);
    });

    test('原库的对象 id 在导出里一个都搜不到（id 由目标库现编）', () {
      final t = makeSourceLibrary();
      final String text = exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5));
      for (final String id in t.lib.allIds()) {
        expect(text.contains(id), isFalse, reason: '副本不许带走任何 id：' + id + '。');
      }
    });
  });

  group('只带纯色块高亮', () {
    test('默认只带 highlight：下划线 / 波浪线 / 删除线 / 方框 / 图片 / 墨迹一条都不在', () {
      final t = makeSourceLibrary();
      final ReadingCopy copy = ReadingCopy.parse(
          exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5)));
      expect(copy.highlights.map((h) => h.kind).toList(),
          <MarkupKind>[MarkupKind.highlight, MarkupKind.highlight]);
      for (final String gone in <String>[
        '斯密的看不见的手',
        '波浪线标的那句',
        '删掉的那句',
        '方框里的那句',
        '图片摘录：要带图才能显示',
        '手写墨迹：要带笔迹数据才能显示',
      ]) {
        expect(copy.highlights.any((h) => h.text == gone), isFalse, reason: gone + ' 不该进副本。');
      }
      expect(kReadingCopyDefaultKeepKinds, <MarkupKind>{MarkupKind.highlight});
    });

    test('keepKinds 显式放开下划线：它进来，其余五种仍然不进', () {
      final t = makeSourceLibrary();
      final ReadingCopy copy = ReadingCopy.parse(exportReadingCopy(
        t.lib,
        t.book.id,
        keepKinds: <MarkupKind>{MarkupKind.highlight, MarkupKind.underline},
        now: DateTime.utc(2026, 1, 2, 3, 4, 5),
      ));
      expect(copy.highlights.map((h) => h.kind).toSet(),
          <MarkupKind>{MarkupKind.highlight, MarkupKind.underline});
      expect(copy.highlights.length, 3);
      expect(copy.highlights.any((h) => h.text == '斯密的看不见的手'), isTrue);
      expect(copy.highlights.any((h) => h.text == '波浪线标的那句'), isFalse);
      expect(copy.highlights.any((h) => h.text == '手写墨迹：要带笔迹数据才能显示'), isFalse);
    });

    test('keepKinds 传空集 = 只要原文不要标记，书仍然在', () {
      final t = makeSourceLibrary();
      final ReadingCopy copy = ReadingCopy.parse(exportReadingCopy(
        t.lib,
        t.book.id,
        keepKinds: const <MarkupKind>{},
        now: DateTime.utc(2026, 1, 2, 3, 4, 5),
      ));
      expect(copy.highlights, isEmpty);
      expect(copy.book.fileName, '政治学通识.pdf');
      expect(copy.meta['highlights'], 0);
    });

    test('notebookId 非空的高亮即使也是 highlight 也不带走（它属于某本笔记本）', () {
      final t = makeSourceLibrary();
      final ReadingCopy copy = ReadingCopy.parse(
          exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5)));
      expect(copy.highlights.any((h) => h.text == '这本笔记本自己的高亮'), isFalse);
      expect(copy.highlights.length, 2);
    });
  });

  group('往返', () {
    test('空库读回来：1 本新笔记本 + 1 本书 + N 条高亮，条条都看得见', () {
      final t = makeSourceLibrary();
      final String text = exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5));

      final Library back = Library();
      importReadingCopy(text, LibraryService(back));

      expect(back.notebooks.length, 1);
      final Notebook nb = back.notebooks.single;
      expect(nb.name, '政治学通识 阅读副本');
      expect(nb.bookIds, <String>[back.books.single.id]);
      expect(nb.primaryId, back.books.single.id);

      expect(back.books.length, 1);
      expect(back.books.single.fileName, '政治学通识.pdf');
      expect(back.books.single.pageCount, 342);
      expect(back.books.single.author, '包刚升');

      // 副本本身不带账目：读回来也不该凭空长出这些。
      expect(back.folders, isEmpty);
      expect(back.tags, isEmpty);
      expect(back.records, isEmpty);
      expect(back.links, isEmpty);
      expect(back.lostBooks, isEmpty);

      expect(back.markups.length, 2);
      expect(back.markupsOf(nb).length, 2, reason: 'markupsOf 是「看得见」的入口，这里必须数得出来。');
      expect(back.noteCountOf(nb), 2);
      for (final Markup m in back.markupsOf(nb)) {
        expect(m.notebookId, isNull, reason: '读回来的高亮一律是书级的。');
        expect(m.comment, isNull, reason: '批注没带走，读回来也不该有。');
        expect(m.blocks, isEmpty, reason: '子块没带走。');
      }

      // 平铺节点：每条高亮一个，全部挂在根下，都能判成 live。
      expect(nb.outline.length, 2);
      for (final OutlineNode n in nb.outline) {
        expect(n.parentId, isNull, reason: '平铺：节点都在根层，父子挂载关系不还原。');
        expect(n.title, isNotEmpty);
        final Markup? m = back.markupById(n.markupId!);
        expect(m, isNotNull);
        expect(n.title, m!.text.trim());
        expect(back.noteStateOf(nb, n), NoteState.live);
        expect(back.canOpenMarkup(m), isTrue);
      }
      expect(nb.childrenOf(null).map((n) => n.id).toSet(), nb.outline.map((n) => n.id).toSet());
    });

    test('同一个副本再读一次：不会重复建书，但会再建一个笔记本', () {
      final t = makeSourceLibrary();
      final String text = exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5));

      final Library back = Library();
      final LibraryService into = LibraryService(back);
      importReadingCopy(text, into);
      importReadingCopy(text, into);

      expect(back.books.length, 1, reason: '同名同大小视为同一本，绝不能建出两份。');
      expect(back.notebooks.length, 2);
      expect(back.markups.length, 4);
    });

    test('导入到一本已有同名同大小书的库：沿用既有那本书，不重复建', () {
      final t = makeSourceLibrary();
      final String text = exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5));

      final Library target = Library();
      final LibraryService into = LibraryService(target);
      final Book existing = into.importBook(
        fileName: '政治学通识.pdf',
        path: r'C:\Books\政治学通识.pdf',
        sizeBytes: 1234567,
        pageCount: 342,
      );
      final String existingId = existing.id;

      importReadingCopy(text, into);

      expect(target.books.length, 1);
      expect(target.books.single.id, existingId, reason: '去重口径走 importBook，不另写一套。');
      expect(target.notebooks.single.bookIds, <String>[existingId]);
      expect(target.markups.length, 2);
    });

    test('notebookName 可以覆盖，用来替代默认的书名 + 阅读副本', () {
      final t = makeSourceLibrary();
      final String text = exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5));
      final Library back = Library();
      importReadingCopy(text, LibraryService(back), notebookName: '送给朋友的一份');
      expect(back.notebooks.single.name, '送给朋友的一份');
    });
  });

  group('id 不撞车', () {
    test('导入到已有同名书与其它摘录的库：新老 id 无一个重叠，老数据一条不少', () {
      final t = makeSourceLibrary();
      final String text = exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5));

      final Library target = Library();
      final LibraryService into = LibraryService(target);
      final Book otherBook = into.importBook(
        fileName: '政治学通识.pdf',
        path: r'C:\Books\政治学通识.pdf',
        sizeBytes: 1234567,
      );
      final Notebook otherNb = into.addNotebook('我自己建的笔记本', bookIds: <String>[otherBook.id]);
      final Markup mine = into
          .addTextExcerpt(
            notebookId: otherNb.id,
            bookId: otherBook.id,
            page: 1,
            text: '我原来的摘录',
            rects: const <Rect4>[Rect4(1, 2, 3, 4)],
          )
          .markup;
      final List<String> beforeIds = target.allIds().toList();

      importReadingCopy(text, into);

      final List<String> afterIds = target.allIds().toList();
      expect(afterIds.toSet().length, afterIds.length, reason: '导入后全库 id 不能有重复。');
      expect(afterIds.toSet().containsAll(beforeIds), isTrue, reason: '老 id 一个都不能被顶掉。');

      // 老数据本身也没变。
      expect(target.books.length, 1);
      expect(target.books.single.id, otherBook.id);
      expect(target.markupById(mine.id)!.text, '我原来的摘录');
      expect(target.markupById(mine.id)!.rects, <Rect4>[Rect4(1, 2, 3, 4)]);
      expect(otherNb.outline.length, 1);
      expect(target.notebookById(otherNb.id)!.name, '我自己建的笔记本');

      // 新摘录拿的是生成器里下一个号，不是 mk_1（那是 mine 的）。
      final List<String> newIds =
          target.markups.where((m) => m.id != mine.id).map((m) => m.id).toList();
      expect(newIds.length, 2);
      expect(newIds.contains(mine.id), isFalse);
      expect(newIds.toSet().length, 2);
    });
  });

  group('坏输入', () {
    test('不是本格式：整库备份、裸库、随机 JSON 都被拒，目标库一字不变', () {
      final t = makeSourceLibrary();
      final Library target0 = Library();
      final LibraryService into = LibraryService(target0);
      into.importBook(fileName: '福格行为模型.epub', sizeBytes: 42);
      final String before = snapshotOf(target0);

      // 整库备份：走 importFromJson 是对的，走副本入口必须拒 —— 否则两条路径就混了。
      final String libraryExport = exportToJson(t.lib, now: DateTime.utc(2026, 1, 2));
      expect(() => importReadingCopy(libraryExport, into),
          throwsA(isA<LibraryFormatException>()));

      expect(() => importReadingCopy('{"a": 1}', into),
          throwsA(isA<LibraryFormatException>()));
      expect(() => importReadingCopy('[]', into), throwsA(isA<LibraryFormatException>()));
      expect(() => importReadingCopy('这不是 JSON', into),
          throwsA(isA<LibraryFormatException>()));
      expect(() => importReadingCopy('', into), throwsA(isA<LibraryFormatException>()));
      expect(snapshotOf(target0), before, reason: '拒绝之后目标库必须一个字没变。');
    });

    test('版本过新：拒', () {
      final t = makeSourceLibrary();
      final String text = exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5));
      final Map<String, dynamic> j = asMap(text);
      j['version'] = kReadingExportVersion + 1;
      expect(() => ReadingCopy.parse(jsonEncode(j)),
          throwsA(isA<LibraryFormatException>()));
    });

    test('版本号是 0 或不是数字：拒', () {
      final t = makeSourceLibrary();
      final String text = exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5));
      final Map<String, dynamic> j = asMap(text);
      j['version'] = 0;
      expect(() => ReadingCopy.parse(jsonEncode(j)),
          throwsA(isA<LibraryFormatException>()));
      j['version'] = 'v1';
      expect(() => ReadingCopy.parse(jsonEncode(j)),
          throwsA(isA<LibraryFormatException>()));
    });

    test('缺 book / 缺 highlights / 缺笔记本名 / 空文件名：拒', () {
      final t = makeSourceLibrary();
      final String text = exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5));
      final String noBook = jsonEncode(asMap(text)..remove('book'));
      final String noHighlights = jsonEncode(asMap(text)..remove('highlights'));
      final String noName = jsonEncode(asMap(text)..remove('notebookName'));
      final Map<String, dynamic> blankName = asMap(text);
      blankName['book'] = <String, dynamic>{'fileName': '  '};
      for (final String bad in <String>[
        noBook,
        noHighlights,
        noName,
        jsonEncode(blankName),
      ]) {
        expect(() => ReadingCopy.parse(bad), throwsA(isA<LibraryFormatException>()));
      }
    });

    test('高亮字段类型不对（rects 不是四元组 / page 不是数字 / kind 不是字符串）：拒', () {
      final t = makeSourceLibrary();
      final String text = exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5));

      final Map<String, dynamic> badRects = asMap(text);
      final List<dynamic> hs = badRects['highlights'] as List<dynamic>;
      (hs.first as Map<String, dynamic>)['rects'] = <dynamic>[<dynamic>[1, 2]];
      expect(() => ReadingCopy.parse(jsonEncode(badRects)),
          throwsA(isA<LibraryFormatException>()));

      final Map<String, dynamic> badPage = asMap(text);
      ((badPage['highlights'] as List<dynamic>).first as Map<String, dynamic>)['page'] = '6';
      expect(() => ReadingCopy.parse(jsonEncode(badPage)),
          throwsA(isA<LibraryFormatException>()));

      final Map<String, dynamic> badKind = asMap(text);
      ((badKind['highlights'] as List<dynamic>).first as Map<String, dynamic>)['kind'] = 7;
      expect(() => ReadingCopy.parse(jsonEncode(badKind)),
          throwsA(isA<LibraryFormatException>()));

      final Map<String, dynamic> notList = asMap(text);
      notList['highlights'] = 'nope';
      expect(() => ReadingCopy.parse(jsonEncode(notList)),
          throwsA(isA<LibraryFormatException>()));
    });

    test('坏输入落到 importReadingCopy 时，目标库仍然一个字没变', () {
      final t = makeSourceLibrary();
      final String text = exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5));
      final Map<String, dynamic> bad = asMap(text);
      ((bad['highlights'] as List<dynamic>).first as Map<String, dynamic>)['rects'] = 'oops';

      final Library target = Library();
      final LibraryService into = LibraryService(target);
      into.importBook(fileName: '福格行为模型.epub', sizeBytes: 42);
      final String before = snapshotOf(target);
      expect(() => importReadingCopy(jsonEncode(bad), into),
          throwsA(isA<LibraryFormatException>()));
      expect(snapshotOf(target), before);
    });
  });

  group('几何保真', () {
    test('往返之后 rects / start / length / color / page / text 逐字相等', () {
      final t = makeSourceLibrary();
      final String text = exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5));

      final Library back = Library();
      importReadingCopy(text, LibraryService(back));

      final Markup m = back.markups.firstWhere((x) => x.text == '看到领航员');
      expect(m.page, t.h1.page);
      expect(m.kind, t.h1.kind);
      expect(m.color, t.h1.color);
      expect(m.start, t.h1.start);
      expect(m.length, t.h1.length);
      expect(m.rects, t.h1.rects, reason: '两个矩形逐字相同。');
      expect(m.rects.length, 2);

      final Markup clean = back.markups.firstWhere((x) => x.text == '政府的目的是保护财产');
      expect(clean.page, t.h2.page);
      expect(clean.start, t.h2.start);
      expect(clean.length, t.h2.length);
      expect(clean.color, '#FBE9A8');
      expect(clean.rects, <Rect4>[Rect4(12, 30, 88, 12.5)]);

      // 导出里写的是 0 基页号，不是别的页码口径。
      final ReadingCopy copy = ReadingCopy.parse(text);
      expect(copy.highlights.map((h) => h.page).toList(), <int>[5, 26], reason: '按页号排序，先 5 后 26。');
    });

    test('逐条对齐：源库里的 highlight 与副本里的高亮一一对应', () {
      final t = makeSourceLibrary();
      final ReadingCopy copy = ReadingCopy.parse(
          exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5)));
      final List<Markup> source = t.lib.markups
          .where((m) => m.bookId == t.book.id && m.kind == MarkupKind.highlight)
          .toList()
        // 源库里那条 notebookId 非空的高亮不在副本里，对齐时要排掉。
        ..removeWhere((m) => m.notebookId != null);
      expect(source.length, copy.highlights.length);
      for (final ReadingHighlight h in copy.highlights) {
        final Markup src = source.firstWhere((s) => s.text == h.text);
        expect(h.page, src.page);
        expect(h.rects, src.rects);
        expect(h.start, src.start);
        expect(h.length, src.length);
        expect(h.color, src.color);
      }
    });
  });

  group('边界', () {
    test('bookId 不存在：抛 ArgumentError（代码错与数据坏分得开）', () {
      final t = makeSourceLibrary();
      expect(() => exportReadingCopy(t.lib, 'bk_999'), throwsArgumentError);
    });

    test('这本书一条高亮都没有：副本只有书，一条高亮也不伪造', () {
      final Library lib = Library();
      final LibraryService svc = LibraryService(lib);
      final Book book = svc.importBook(fileName: '空书.pdf', pageCount: 10);
      svc.addNotebook('空书', bookIds: <String>[book.id]);

      final ReadingCopy copy = ReadingCopy.parse(
          exportReadingCopy(lib, book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5)));
      expect(copy.highlights, isEmpty);
      expect(copy.notebookName, '空书 阅读副本');
      expect(copy.meta['highlights'], 0);
      expect(copy.meta['pages'], 10);

      final Library back = Library();
      importReadingCopy(exportReadingCopy(lib, book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5)),
          LibraryService(back));
      expect(back.markups, isEmpty);
      expect(back.notebooks.single.name, '空书 阅读副本');
      expect(back.notebooks.single.bookIds.length, 1);
      expect(back.notebooks.single.outline, isEmpty);
    });

    test('失落书也能导出：副本里只带素材，不带失落这个账目', () {
      final t = makeSourceLibrary();
      t.svc.removeBook(t.book.id);
      final String text = exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5));
      expect(text.contains('lostAt'), isFalse, reason: '失落标记是账目，不进副本。');
      final ReadingCopy copy = ReadingCopy.parse(text);
      expect(copy.highlights.length, 2);

      expect(t.lib.bookById(t.book.id)!.isLost, isTrue, reason: '前提：这本书确实已失落。');

      final Library back = Library();
      importReadingCopy(text, LibraryService(back));
      expect(back.lostBooks, isEmpty, reason: '读回来是一本能正常打开的副本。');
      expect(back.books.single.fileName, '政治学通识.pdf');
    });

    test('副本 JSON 走整库导入入口会被拒（两条路径不混）', () {
      final t = makeSourceLibrary();
      final String text = exportReadingCopy(t.lib, t.book.id, now: DateTime.utc(2026, 1, 2, 3, 4, 5));
      expect(() => importFromJson(text), throwsA(isA<LibraryFormatException>()));
    });
  });
}
