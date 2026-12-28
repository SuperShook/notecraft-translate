/// 搜索索引测试。
///
/// 这一层要守住的是「用户实际会碰到的四件事」：
///   1) 能搜到子块里的字，并且拿得到父级那张卡片；
///   2) 删掉/改掉一条之后，旧字**再也搜不到**（这是最容易漏的一步）；
///   3) 一个常用字不会把界面拖死（结果集有上限、能翻页、顺序稳定）；
///   4) 全角/大小写这类输入差异不该让人以为坏了。
import 'package:notecraft_core/notecraft_core.dart';
import 'package:test/test.dart';

/// 造一个库：一个笔记本、一本书、若干摘录。
({Library lib, LibraryService svc, Notebook nb, Book book}) makeLib() {
  final Library lib = Library();
  final LibraryService svc = LibraryService(lib);
  final Book book = svc.importBook(fileName: 'leak.pdf', pageCount: 300);
  final Notebook nb = svc.addNotebook('政治学导论', bookIds: <String>[book.id]);
  return (lib: lib, svc: svc, nb: nb, book: book);
}

void main() {
  group('归一化', () {
    test('全角字母与数字转半角，且转小写', () {
      expect(normalizeForSearch('ＡＩ'), 'ai');
      expect(normalizeForSearch('GPT－4'), 'gpt-4');
      expect(normalizeForSearch('１２３'), '123');
    });

    test('全角空格与零宽字符不留痕', () {
      expect(normalizeForSearch('合法\u3000性'), '合法 性');
      expect(normalizeForSearch('合\u200b法'), '合法');
    });

    test('中文原样保留，不会被折成拼音或去掉标点', () {
      expect(normalizeForSearch('权力的合法性'), '权力的合法性');
    });
  });

  group('切片段', () {
    test('三字片段按「挪一格」切，共 8 个', () {
      expect(trigramsOf('权力的合法性来自同意').toList(), <String>[
        '权力的', '力的合', '的合法', '合法性', '法性来', '性来自', '来自同', '自同意',
      ]);
    });

    test('正好 3 字只有 1 个片段，不足 3 字没有片段', () {
      expect(trigramsOf('合法性').toList(), <String>['合法性']);
      expect(trigramsOf('合法').toList(), isEmpty);
    });

    test('表情（非 BMP）不会把字符串切坏', () {
      expect(trigramsOf('看😀这里').toList(), <String>['看😀这', '😀这里']);
    });
  });

  group('增删改查', () {
    test('新增一条摘录后能按原文搜到', () {
      final t = makeLib();
      final idx = InMemorySearchIndex();
      final r = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 12,
        text: '权力的合法性来自同意',
        rects: const <Rect4>[],
      );
      indexMarkup(idx, r.markup);

      final res = idx.search('合法性');
      expect(res.hits.single.ownerId, r.markup.id);
      expect(res.hits.single.isBlock, isFalse);
    });

    test('删掉摘录后旧字再也搜不到（不是靠全盘重建）', () {
      final t = makeLib();
      final idx = InMemorySearchIndex();
      final r = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 12,
        text: '权力的合法性来自同意',
        rects: const <Rect4>[],
      );
      indexMarkup(idx, r.markup);
      expect(idx.search('合法性').hits, isNotEmpty);

      unindexMarkup(idx, r.markup.id);
      expect(idx.search('合法性').hits, isEmpty);
      // 片段行也必须被清掉，否则表会一直涨
      expect(idx.length, 0);
    });

    test('改文本是先死而后生：旧字搜不到、新字搜得到', () {
      final t = makeLib();
      final idx = InMemorySearchIndex();
      final r = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 12,
        text: '权力的合法性来自同意',
        rects: const <Rect4>[],
      );
      indexMarkup(idx, r.markup);

      r.markup.text = '权力的强制性来自暴力';
      r.markup.updatedAt = DateTime.now();
      indexMarkup(idx, r.markup);

      expect(idx.search('合法性').hits, isEmpty);
      expect(idx.search('强制性').hits.single.ownerId, r.markup.id);
    });

    test('同一张卡片重复写索引不会出现两条结果', () {
      final t = makeLib();
      final idx = InMemorySearchIndex();
      final r = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 1,
        text: '制度的变迁',
        rects: const <Rect4>[],
      );
      indexMarkup(idx, r.markup);
      indexMarkup(idx, r.markup);
      indexMarkup(idx, r.markup);
      expect(idx.search('制度').total, 1);
    });
  });

  group('卡片与子块', () {
    test('搜子块里的字，命中的是整张卡片，并且能追回父级', () {
      final t = makeLib();
      final idx = InMemorySearchIndex();
      final r = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 30,
        text: '权力的合法性来自同意',
        rects: const <Rect4>[],
      );
      final b1 = t.svc.addBlock(t.nb.id, r.markup.id, text: '我问了 AI，它的意思是……');
      final b2 = t.svc.addBlock(t.nb.id, r.markup.id, text: '这句话出自卢梭的《社会契约论》');
      indexMarkup(idx, r.markup);

      final res = idx.search('AI');
      expect(res.total, 1, reason: '两个子块都命中 AI，但展示单位是同一张卡片');
      final hit = res.hits.single;
      expect(hit.ownerId, r.markup.id);
      expect(hit.blockId, b1.id);
      expect(hit.isBlock, isTrue);
      // 界面拿到 ownerId 之后要能回到卡片本身
      expect(t.lib.markupById(hit.ownerId)!.text, '权力的合法性来自同意');
      expect(t.lib.markupOfBlock(b2.id)!.id, r.markup.id);
    });

    test('删掉子块后它的字搜不到，父级原文还在', () {
      final t = makeLib();
      final idx = InMemorySearchIndex();
      final r = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 30,
        text: '权力的合法性来自同意',
        rects: const <Rect4>[],
      );
      final b = t.svc.addBlock(t.nb.id, r.markup.id, text: '卢梭说过的原话');
      indexMarkup(idx, r.markup);
      expect(idx.search('卢梭').hits, isNotEmpty);

      t.svc.removeBlock(t.nb.id, r.markup.id, b.id);
      indexMarkup(idx, r.markup);
      expect(idx.search('卢梭').hits, isEmpty);
      expect(idx.search('合法性').hits, isNotEmpty);
    });

    test('改子块文本后旧字搜不到、新字搜得到', () {
      final t = makeLib();
      final idx = InMemorySearchIndex();
      final r = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 30,
        text: '权力的合法性来自同意',
        rects: const <Rect4>[],
      );
      final b = t.svc.addBlock(t.nb.id, r.markup.id, text: '卢梭说过的原话');
      indexMarkup(idx, r.markup);

      t.svc.updateBlockText(t.nb.id, r.markup.id, b.id, '孟德斯鸠说过的原话');
      indexMarkup(idx, r.markup);
      expect(idx.search('卢梭').hits, isEmpty);
      expect(idx.search('孟德斯鸠').hits.single.blockId, b.id);
    });

    test('删摘录时子块的索引记录一起走（级联）', () {
      final t = makeLib();
      final idx = InMemorySearchIndex();
      final r = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 30,
        text: '权力的合法性来自同意',
        rects: const <Rect4>[],
      );
      t.svc.addBlock(t.nb.id, r.markup.id, text: '卢梭说过的原话');
      indexMarkup(idx, r.markup);
      expect(idx.length, 2);

      unindexMarkup(idx, r.markup.id);
      expect(idx.length, 0);
      expect(idx.search('卢梭').hits, isEmpty);
    });

    test('建卡片时可以一次带上多段子块', () {
      final t = makeLib();
      final r = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 1,
        text: '原文',
        rects: const <Rect4>[],
        blocks: <String>['我的理解', '  ', 'AI 的回答'],
      );
      expect(r.markup.blocks.length, 2, reason: '空白子块不该被建出来');
      expect(r.markup.blocks.map((b) => b.text).toList(), <String>['我的理解', 'AI 的回答']);
    });
  });

  group('高频词防御', () {
    test('单字只在书名/标签里查，不进全文', () {
      final t = makeLib();
      final idx = InMemorySearchIndex();
      final r = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 1,
        text: '权力的合法性来自同意',
        rects: const <Rect4>[],
      );
      indexMarkup(idx, r.markup);
      rebuildIndex(idx, t.lib);

      // 「权」在原文里有，但单字查询不走全文 —— 结果为空，界面会提示改成多字
      expect(idx.search('权').hits, isEmpty);
      // 「政」在笔记本名「政治学导论」里，走小域能搜到
      expect(idx.search('政').hits, isNotEmpty);
    });

    test('结果集有上限，并且 hasMore 说得对', () {
      final t = makeLib();
      final idx = InMemorySearchIndex();
      for (int i = 0; i < 250; i++) {
        final r = t.svc.addTextExcerpt(
          notebookId: t.nb.id,
          bookId: t.book.id,
          page: i,
          text: '制度变迁的第 $i 条笔记',
          rects: const <Rect4>[],
        );
        indexMarkup(idx, r.markup);
      }

      final page1 = idx.search('制度变迁');
      expect(page1.total, 250);
      expect(page1.hits.length, 100, reason: '默认上限 100，多的一条都不许取出来');
      expect(page1.hasMore, isTrue);

      final page3 = idx.search('制度变迁', offset: 200);
      expect(page3.hits.length, 50);
      expect(page3.hasMore, isFalse);
    });

    test('翻页不重复、不丢条目（顺序确定）', () {
      final t = makeLib();
      final idx = InMemorySearchIndex();
      // 同一毫秒写入的一批，最容易暴露「只按时间排」的跳条目问题
      final DateTime same = DateTime(2026, 10, 1, 12);
      for (int i = 0; i < 30; i++) {
        final r = t.svc.addTextExcerpt(
          notebookId: t.nb.id,
          bookId: t.book.id,
          page: i,
          text: '制度变迁 $i',
          rects: const <Rect4>[],
        );
        r.markup.updatedAt = same;
        indexMarkup(idx, r.markup);
      }

      final Set<String> seen = <String>{};
      for (int off = 0; off < 30; off += 10) {
        for (final h in idx.search('制度变迁', limit: 10, offset: off).hits) {
          expect(seen.add(h.ownerId), isTrue, reason: '同一张卡片出现在了两页里');
        }
      }
      expect(seen.length, 30, reason: '翻完三页应该正好覆盖全部 30 条');
    });

    test('空查询返回空，不返回全库', () {
      final t = makeLib();
      final idx = InMemorySearchIndex();
      rebuildIndex(idx, t.lib);
      expect(idx.search('').hits, isEmpty);
      expect(idx.search('   ').hits, isEmpty);
    });
  });

  group('输入差异不该让人以为坏了', () {
    test('全角 ＡＩ 能搜到 AI', () {
      final t = makeLib();
      final idx = InMemorySearchIndex();
      final r = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 1,
        text: 'AI 的回答',
        rects: const <Rect4>[],
      );
      indexMarkup(idx, r.markup);
      expect(idx.search('ＡＩ').hits, isNotEmpty);
    });

    test('大小写不影响', () {
      final t = makeLib();
      final idx = InMemorySearchIndex();
      final r = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 1,
        text: 'MarginNote 的对比',
        rects: const <Rect4>[],
      );
      indexMarkup(idx, r.markup);
      expect(idx.search('marginnote').hits, isNotEmpty);
    });

    test('首尾空格不影响', () {
      final t = makeLib();
      final idx = InMemorySearchIndex();
      final r = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 1,
        text: '制度的变迁',
        rects: const <Rect4>[],
      );
      indexMarkup(idx, r.markup);
      expect(idx.search('  制度  ').hits, isNotEmpty);
    });
  });

  group('重建与边界', () {
    test('rebuildIndex 把整库摘录与小域都收进去', () {
      final t = makeLib();
      final r1 = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 1,
        text: '第一本书的摘录',
        rects: const <Rect4>[],
      );
      t.svc.addBlock(t.nb.id, r1.markup.id, text: '子块里的字');
      final r2 = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 2,
        text: '第二条摘录',
        rects: const <Rect4>[],
      );
      final idx = InMemorySearchIndex();
      rebuildIndex(idx, t.lib);

      expect(idx.search('第一本书').hits.single.ownerId, r1.markup.id);
      expect(idx.search('子块里的字').hits.single.blockId, isNotNull);
      expect(idx.search('第二条').hits.single.ownerId, r2.markup.id);
      expect(idx.search('政治学导论').hits, isNotEmpty, reason: '笔记本名要进小域');
    });

    test('重建会清掉脏数据（索引里指向已删摘录的记录）', () {
      final t = makeLib();
      final idx = InMemorySearchIndex();
      final r = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 1,
        text: '会被删掉的一条',
        rects: const <Rect4>[],
      );
      indexMarkup(idx, r.markup);
      // 模拟「索引写成功但主库那条没写成」的半截状态
      t.svc.removeMarkup(t.nb.id, r.markup.id);
      expect(idx.search('会被删掉').hits, isNotEmpty);

      rebuildIndex(idx, t.lib);
      expect(idx.search('会被删掉').hits, isEmpty);
    });

    test('超长文本（约 6 万字）能建索引也能搜到', () {
      final t = makeLib();
      final idx = InMemorySearchIndex();
      final String longText = List<String>.filled(6000, '这是一段很长的摘录内容').join();
      final r = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 1,
        text: longText,
        rects: const <Rect4>[],
      );
      final Stopwatch sw = Stopwatch()..start();
      indexMarkup(idx, r.markup);
      sw.stop();
      expect(idx.search('很长').hits, isNotEmpty);
      expect(sw.elapsedMilliseconds, lessThan(2000), reason: '6 万字建索引不该超过 2 秒');
    });

    test('空白摘录不进索引（不留空记录占位）', () {
      final t = makeLib();
      final idx = InMemorySearchIndex();
      final r = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 1,
        text: '   ',
        rects: const <Rect4>[],
      );
      indexMarkup(idx, r.markup);
      expect(idx.length, 0);
    });
  });

  group('序列化', () {
    test('子块能往返，且旧文件（没有 blocks 字段）读成空子块', () {
      final t = makeLib();
      final r = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 5,
        text: '原文',
        rects: const <Rect4>[],
      );
      t.svc.addBlock(t.nb.id, r.markup.id, text: '我的理解');
      t.svc.addBlock(t.nb.id, r.markup.id, text: 'AI 的回答');

      final Map<String, dynamic> json = LibraryCodec.encode(t.lib);
      // 版本号跟着 codec 走，不在测试里钉死数字（v4 = 子块可带 runs）
      expect(json['version'], LibraryCodec.formatVersion);
      final Library back = LibraryCodec.decode(json);
      final Markup m = back.markups.single;
      expect(m.blocks.length, 2);
      expect(m.blocks.first.text, '我的理解');

      final Map<String, dynamic> old = <String, dynamic>{
        'version': 2,
        'notebooks': <dynamic>[
          <String, dynamic>{
            'id': 'nb_1',
            'name': 'x',
            'bookIds': <dynamic>[],
            'markups': <dynamic>[
              <String, dynamic>{'id': 'mk_1', 'bookId': 'bk_1', 'page': 1, 'kind': 'highlight', 'text': 't'},
            ],
          },
        ],
      };
      final Markup oldMarkup = LibraryCodec.decode(old).markups.single;
      expect(oldMarkup.blocks, isEmpty);
      expect(oldMarkup.text, 't');
    });

    test('子块 id 会喂进 id 生成器，重开不会撞 id', () {
      final t = makeLib();
      final r = t.svc.addTextExcerpt(
        notebookId: t.nb.id,
        bookId: t.book.id,
        page: 1,
        text: '原文',
        rects: const <Rect4>[],
      );
      t.svc.addBlock(t.nb.id, r.markup.id, text: 'a');
      t.svc.addBlock(t.nb.id, r.markup.id, text: 'b');

      final Library back = LibraryCodec.decode(LibraryCodec.encode(t.lib));
      final LibraryService svc2 = LibraryService(back);
      final Markup m = back.markups.single;
      final Set<String> before = m.blocks.map((b) => b.id).toSet();
      final MarkupBlock fresh = svc2.addBlock(back.notebooks.single.id, m.id, text: 'c');
      expect(before.contains(fresh.id), isFalse, reason: '新子块拿到了旧子块用过的 id');
    });
  });
}
