/// 数据层 · 导出 / 导入的测试。
///
/// 这一组守的是「备份真的能救命」这件事，所以测的重点不是 happy path 有多
/// 顺，而是**出错时会不会假装成功**：
///   * 一份不相干的 JSON 必须被拒，不能被读成空库（空库一旦被界面拿去覆盖
///     当前库，就是替用户删了数据）；
///   * 新版本写的文件必须被拒，不能按老格式硬解；
///   * 往返必须一个字段都不丢 —— 尤其 runs 的 href 和 records 的嵌套 data，
///     它们最容易被「反正是自由结构」这种理由糊过去。
import 'dart:convert';

import 'package:notecraft_core/notecraft_core.dart';
import 'package:test/test.dart';

/// 造一份「什么都有」的库：书、文件夹、标签、笔记本、带段内样式与链接的
/// 子块、通用记录。导出测试的价值全在于这份库够不够复杂 —— 只放一本书
/// 的往返测试，跑绿了也证明不了什么。
Library makeRichLibrary() {
  final Library lib = Library();
  final LibraryService svc = LibraryService(lib);

  final BookFolder folder = svc.addFolder('经济学', icon: 'book');
  final Book book = svc.importBook(
    fileName: 'statistics.pdf',
    path: r'C:\Users\someone\Books\statistics.pdf',
    sizeBytes: 5 * 1024 * 1024,
    pageCount: 342,
  );
  final Notebook nb = svc.addNotebook(
    '统计学大师之路',
    bookIds: <String>[book.id],
    folderIds: <String>[folder.id],
  );
  svc.setRemark(nb.id, '第三章开始看不懂');
  svc.addTag(nb.id, '在读');

  final ({Markup markup, OutlineNode node}) made = svc.addTextExcerpt(
    notebookId: nb.id,
    bookId: book.id,
    page: 26,
    text: '看到领航员',
    rects: const <Rect4>[Rect4(10.5, 20.25, 40, 12)],
    start: 1234,
    length: 5,
    comment: '港口管理制度',
    title: '领航',
  );

  final MarkupBlock block = svc.addBlock(nb.id, made.markup.id, text: 'abcdef');
  svc.setBlockRuns(nb.id, made.markup.id, block.id, <InlineRun>[
    InlineRun(start: 0, length: 3, styles: <InlineStyle>{InlineStyle.bold}, href: 'https://example.com/a?b=1'),
    InlineRun(start: 3, length: 3, styles: <InlineStyle>{InlineStyle.italic}),
  ]);

  svc.addRecord(
    'flashcard',
    title: '什么是机会成本',
    body: '放弃的最高价值选项',
    data: <String, dynamic>{
      'front': '机会成本',
      'tags': <String>['经济学', '基础'],
      'review': <String, dynamic>{
        'ease': 2.5,
        'due': '2026-01-01',
        'history': <int>[1, 2, 3],
      },
    },
  );

  return lib;
}

void main() {
  group('往返', () {
    test('什么都有的一份库：导出再导入，逐项都还在', () {
      final Library lib = makeRichLibrary();
      final String text = exportToJson(lib, now: DateTime.utc(2026, 1, 2, 3, 4, 5));
      final Library back = importFromJson(text);

      expect(back.books.length, 1);
      expect(back.books.single.fileName, 'statistics.pdf');
      expect(back.books.single.pageCount, 342);
      // 书路径是这台机器上的绝对路径，必须原样带过去：导入方能不能打开
      // 那本书是另一回事，但数据层不许把它改掉。
      expect(back.books.single.path, r'C:\Users\someone\Books\statistics.pdf');

      expect(back.folders.length, 1);
      expect(back.folders.single.name, '经济学');

      expect(back.notebooks.length, 1);
      final Notebook nb = back.notebooks.single;
      expect(nb.name, '统计学大师之路');
      expect(nb.remark, '第三章开始看不懂');
      expect(nb.tags, contains('在读'));
      expect(nb.bookIds, <String>[back.books.single.id]);
      expect(nb.folderIds, <String>[back.folders.single.id]);

      expect(nb.markups, isEmpty, reason: 'v6 起笔记本身上不挂摘录');
      expect(back.markups.length, 1);
      final Markup m = back.markups.single;
      expect(m.page, 26);
      expect(m.text, '看到领航员');
      expect(m.comment, '港口管理制度');
      expect(m.kind, MarkupKind.highlight);
      expect(m.rects.single, const Rect4(10.5, 20.25, 40, 12));

      expect(m.blocks.length, 1);
      final MarkupBlock b = m.blocks.single;
      expect(b.text, 'abcdef');
      expect(b.runs.length, 2);
      // 段内链接最容易被序列化吃掉：它是可选键，丢了也不会报错。
      expect(b.runs.first.href, 'https://example.com/a?b=1');
      expect(b.runs.first.styles, <InlineStyle>{InlineStyle.bold});
      expect(b.runs.last.href, isNull);
      expect(b.runs.last.styles, <InlineStyle>{InlineStyle.italic});

      expect(back.records.length, 1);
      final GenericNoteRecord r = back.records.single;
      expect(r.kind, 'flashcard');
      expect(r.title, '什么是机会成本');
      expect(r.data['tags'], <String>['经济学', '基础']);
      final Map<String, dynamic> review =
          (r.data['review'] as Map<dynamic, dynamic>).cast<String, dynamic>();
      expect(review['ease'], 2.5);
      expect(review['history'], <int>[1, 2, 3]);
    });

    test('空库也能往返，不抛', () {
      final String text = exportToJson(Library());
      final Library back = importFromJson(text);
      expect(back.books, isEmpty);
      expect(back.notebooks, isEmpty);
      expect(back.records, isEmpty);
    });

    test('导出 → 导入 → 再导出，两次文本完全一致（幂等）', () {
      final Library lib = makeRichLibrary();
      final DateTime now = DateTime.utc(2026, 5, 6, 7, 8, 9);
      final String once = exportToJson(lib, now: now);
      final String twice = exportToJson(importFromJson(once), now: now);
      // 钉住「导入没有悄悄改数据」：多跑一圈不产生任何差异，说明解析与
      // 序列化是对称的。不对称的话，用户反复备份恢复会一点点磨损数据。
      expect(twice, once);
    });
  });

  group('信封', () {
    test('导出的 version 等于 kLibraryFormatVersion，且带 format 与计数', () {
      final Library lib = makeRichLibrary();
      final Map<String, dynamic> j =
          jsonDecode(exportToJson(lib)) as Map<String, dynamic>;

      expect(j['format'], kLibraryExportFormat);
      expect(j['version'], kLibraryFormatVersion);
      expect(j['version'], LibraryCodec.formatVersion);
      expect((j['library'] as Map<String, dynamic>)['version'], kLibraryFormatVersion);

      final Map<String, dynamic> meta = j['meta'] as Map<String, dynamic>;
      expect(meta['books'], 1);
      expect(meta['notebooks'], 1);
      expect(meta['markups'], 1);
      expect(meta['records'], 1);
    });

    test('导出的 JSON 能被 jsonEncode 再 jsonDecode 一遍仍然等值', () {
      final Library lib = makeRichLibrary();
      final String text = exportToJson(lib);
      // 这一步看着多余，实际是在抓「有没有非 JSON 类型漏进 Map」——
      // 比如把 DateTime 或 Set 直接塞进 meta，jsonEncode 时才会炸。
      final Object? round = jsonDecode(jsonEncode(jsonDecode(text) as Map<String, dynamic>));
      expect(round, jsonDecode(text));
    });

    test('exportedAt 用 UTC，且能被原样读回', () {
      final DateTime now = DateTime.utc(2026, 3, 4, 5, 6, 7);
      final Map<String, dynamic> j =
          jsonDecode(exportToJson(Library(), now: now)) as Map<String, dynamic>;
      expect(j['exportedAt'], '2026-03-04T05:06:07.000Z');
      expect(LibraryExport.fromJson(j).exportedAt, now);
    });

    test('meta 可以被手改，导入不拿它当真值', () {
      final Library lib = makeRichLibrary();
      final Map<String, dynamic> j =
          jsonDecode(exportToJson(lib)) as Map<String, dynamic>;
      // 有人把 meta 里的计数改成 999：它只是给人看的，导入必须无视它，
      // 真值一律以 library 段为准。
      (j['meta'] as Map<String, dynamic>)['notebooks'] = 999;
      final Library back = importFromJson(jsonEncode(j));
      expect(back.notebooks.length, 1);
    });
  });

  group('拒绝坏文件（每一条都要抛，不能假装成功）', () {
    test('format 不对：抛，且消息里写明期望值与实际值', () {
      final String text = jsonEncode(<String, dynamic>{
        'format': 'some-other-app',
        'version': 5,
        'library': <String, dynamic>{},
      });
      expect(
        () => importFromJson(text),
        throwsA(
          isA<LibraryFormatException>().having(
            (LibraryFormatException e) => e.message,
            'message',
            allOf(contains(kLibraryExportFormat), contains('some-other-app')),
          ),
        ),
      );
    });

    test('version 高于当前：抛，且提示先升级软件', () {
      final String text = jsonEncode(<String, dynamic>{
        'format': kLibraryExportFormat,
        'version': kLibraryFormatVersion + 1,
        'library': <String, dynamic>{'version': kLibraryFormatVersion},
      });
      expect(
        () => importFromJson(text),
        throwsA(
          isA<LibraryFormatException>().having(
            (LibraryFormatException e) => e.message,
            'message',
            contains('升级'),
          ),
        ),
      );
    });

    test('缺 library 段：抛', () {
      final String text = jsonEncode(<String, dynamic>{
        'format': kLibraryExportFormat,
        'version': kLibraryFormatVersion,
      });
      expect(
        () => importFromJson(text),
        throwsA(
          isA<LibraryFormatException>().having(
            (LibraryFormatException e) => e.message,
            'message',
            contains('library'),
          ),
        ),
      );
    });

    test('version 缺失：抛（不猜它是不是 v1）', () {
      final String text = jsonEncode(<String, dynamic>{
        'format': kLibraryExportFormat,
        'library': <String, dynamic>{},
      });
      expect(
        () => importFromJson(text),
        throwsA(isA<LibraryFormatException>().having(
          (LibraryFormatException e) => e.message,
          'message',
          contains('version'),
        )),
      );
    });

    test('不是 JSON：抛，并带上解析器的定位信息', () {
      expect(
        () => importFromJson('{ 这不是 json'),
        throwsA(isA<LibraryFormatException>().having(
          (LibraryFormatException e) => e.message,
          'message',
          contains('JSON'),
        )),
      );
    });

    test('空文件：抛', () {
      expect(() => importFromJson('   '), throwsA(isA<LibraryFormatException>()));
    });

    test('顶层是数组：抛（不是对象就没有信封）', () {
      expect(
        () => importFromJson('[1,2,3]'),
        throwsA(isA<LibraryFormatException>().having(
          (LibraryFormatException e) => e.message,
          'message',
          contains('JSON 对象'),
        )),
      );
    });

    test('随便一份 {} ：不许被当成空库导入', () {
      // 这是最危险的一种「坏文件」：它长得无害，一旦被读成空库、界面再
      // 顺手 flush 一次，用户的真库就没了。
      expect(() => importFromJson('{}'), throwsA(isA<LibraryFormatException>()));
    });

    test('库本体的 version 高于当前：迁移器再挡一道', () {
      final String text = jsonEncode(<String, dynamic>{
        'format': kLibraryExportFormat,
        'version': kLibraryFormatVersion,
        // 信封说 v5，里面的库自称 v99：不能只信信封。
        'library': <String, dynamic>{'version': kLibraryFormatVersion + 94},
      });
      expect(() => importFromJson(text), throwsA(isA<LibraryFormatException>()));
    });
  });

  group('裸库文件（磁盘上那份 library.json 本身）', () {
    test('没有 format 但有 version + 库列表：按裸库读进来', () {
      // 用户今天唯一能自己做的备份，就是把 library.json 拷出来。导入必须
      // 认它，否则那条最朴素的救命路就断了。
      final Library lib = makeRichLibrary();
      final String bare = jsonEncode(LibraryCodec.encode(lib));
      final Library back = importFromJson(bare);
      expect(back.notebooks.single.name, '统计学大师之路');
      expect(back.records.single.kind, 'flashcard');
    });

    test('旧版本裸库（v4）也能读：迁移链照常跑', () {
      final String bare = jsonEncode(<String, dynamic>{
        'version': 4,
        'books': <dynamic>[],
        'notebooks': <dynamic>[],
        'folders': <dynamic>[],
        'tags': <dynamic>[],
      });
      final Library back = importFromJson(bare);
      expect(back.records, isEmpty);
    });

    test('笔记本引用了库里没有的书 id：不抛，那本书被跳过', () {
      // 对应「对方文件里带了本机没有的书 id」这一情形。数据层不拦：id 只是
      // 一个字符串，书本身是同一份文件里的另一条记录，导入后一起换了，
      // 所以正常情况下根本不会缺。真缺了（手改过的文件 / 只导出了部分数据）
      // 也必须能打开 —— 丢一本书是小事，整库打不开是大事。
      final String bare = jsonEncode(<String, dynamic>{
        'version': kLibraryFormatVersion,
        'books': <dynamic>[],
        'notebooks': <dynamic>[
          <String, dynamic>{
            'id': 'nb_1',
            'name': '有笔记但书不在',
            'bookIds': <String>['book_that_does_not_exist'],
          },
        ],
        'folders': <dynamic>[],
        'tags': <dynamic>[],
        'records': <dynamic>[],
      });

      final Library back = importFromJson(bare);
      final Notebook nb = back.notebooks.single;
      expect(nb.bookIds, <String>['book_that_does_not_exist']);
      // 引用原样留着（用户以后把书放回来就能自己接上），但查找路径必须
      // 安全地跳过它。
      expect(back.booksOf(nb), isEmpty);
      expect(back.primaryBookOf(nb), isNull);
      expect(back.progressOf(nb), 0);
    });
  });
}
