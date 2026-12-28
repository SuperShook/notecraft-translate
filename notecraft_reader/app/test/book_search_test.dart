// 书正文索引 + 笔记过滤的单测（W3）。
//
// 刻意全部用假书：真 EPUB 的解析链慢且会随别人的改动漂，
// 而这里要验的是索引逻辑本身（懒加载、跨行、坏页、大小写）。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/notes/book_search.dart';

/// 假书：pages[i] 是第 i 页的正文；元素为 null 表示「这一页读取就抛异常」。
/// calls 用来证明懒加载——同一页不许被取第二遍。
class FakeBook {
  FakeBook(this.pages);

  final List<String?> pages;
  int calls = 0;
  final List<int> requested = <int>[];

  Future<String> textOf(int page) async {
    calls++;
    requested.add(page);
    final String? text = pages[page];
    if (text == null) throw StateError('bad page $page');
    return text;
  }

  BookSearchIndex build() =>
      BookSearchIndex(pageCount: pages.length, textOf: textOf);
}

/// 笔记的假实现：只满足 NoteRecord 的四个 getter。
class FakeNote implements NoteRecord {
  FakeNote(this.id, this.label, this.body, [this.page]);

  @override
  final String id;
  @override
  final String label;
  @override
  final String body;
  @override
  final int? page;
}

void main() {
  test('基本命中：词只在第 2 页出现 → 只回那一页，page 与 startInPage 正确', () async {
    final FakeBook book = FakeBook(<String?>[
      '第一页只有 alpha',
      '第二页有 needle 这个词',
      '第三页又只有 omega',
    ]);
    final List<BookHit> hits = await book.build().search('needle');

    expect(hits.length, 1);
    expect(hits.single.page, 1);
    // 0 基下标，且必须落在原文里 needle 真正开始的位置。
    expect(hits.single.startInPage, book.pages[1]!.indexOf('needle'));
    expect(hits.single.snippet, contains('needle'));
  });

  test('大小写不敏感 + 中文命中 + 跨行命中', () async {
    final FakeBook book = FakeBook(<String?>[
      'Hello World\n第二段中文内容',
    ]);
    final BookSearchIndex index = book.build();

    // 小写 query 命中大写原文。
    expect((await index.search('hello')).single.page, 0);
    // 大写 query 命中小写/混合原文。
    expect((await index.search('WORLD')).single.page, 0);
    // 中文命中，且 snippet 不被字节切坏（切坏会看到乱码/半个字）。
    final BookHit zh = (await index.search('中文内容')).single;
    expect(zh.snippet, contains('中文内容'));
    // 跨行：query 里带的是换行，命中却落在原文的 '\n' 上。
    final BookHit across = (await index.search('world\n第二段')).single;
    expect(across.page, 0);
    // snippet 必须已压掉换行，否则列表行高会被撑开。
    expect(across.snippet.contains('\n'), isFalse);
    expect(across.snippet, contains('World 第二段'));
  });

  test('snippet 边界：命中在页首 / 页尾不越界、不抛', () async {
    final String filler = 'y' * 60;
    final FakeBook book = FakeBook(<String?>[
      'abc', // 整页就是 query，前后都没有余量
      filler + 'zzzend', // 命中贴着页尾
      'STARTqqq' + filler, // 命中贴着页首
    ]);
    final BookSearchIndex index = book.build();

    final BookHit all = (await index.search('abc')).single;
    expect(all.snippet, 'abc');

    final BookHit tail = (await index.search('zzzend')).single;
    expect(tail.page, 1);
    expect(tail.snippet.endsWith('zzzend'), isTrue);

    final BookHit head = (await index.search('STARTqqq')).single;
    expect(head.page, 2);
    expect(head.snippet.startsWith('STARTqqq'), isTrue);
  });

  test('重复索引：连续 search 两次，textOf 调用次数不翻倍', () async {
    final FakeBook book = FakeBook(<String?>[
      'needle one',
      'nothing here',
      'needle three',
    ]);
    final BookSearchIndex index = book.build();
    // 构造完一页都没读（懒加载）。
    expect(book.calls, 0);
    expect(index.progress, 0);
    expect(index.done, isFalse);

    final List<BookHit> first = await index.search('needle');
    expect(first.map((BookHit h) => h.page).toList(), <int>[0, 2]);
    expect(book.calls, 3); // 每页只取一次
    expect(index.progress, 1.0);
    expect(index.done, isTrue);

    final List<BookHit> second = await index.search('needle');
    expect(second.map((BookHit h) => h.page).toList(), <int>[0, 2]);
    // 关键断言：第二次搜索读的是缓存，不是又解压一遍书。
    expect(book.calls, 3);
  });

  test('空 query / 全空白 query 不触发任何 textOf 调用', () async {
    final FakeBook book = FakeBook(<String?>['needle', 'needle']);
    final BookSearchIndex index = book.build();

    expect(await index.search(''), isEmpty);
    expect(await index.search('   '), isEmpty);
    expect(await index.search('\n\t '), isEmpty);
    expect(book.calls, 0);
  });

  test('某页抛异常 → 结果里没有它，其它页照常命中', () async {
    final FakeBook book = FakeBook(<String?>[
      'needle in first',
      null, // 这一页读取就炸
      'needle in third',
    ]);
    final BookSearchIndex index = book.build();

    final List<BookHit> hits = await index.search('needle');
    expect(hits.map((BookHit h) => h.page).toList(), <int>[0, 2]);
    // 坏页也被记账（记成空串），所以全书算走完一遍，不会再反复重试它。
    expect(index.progress, 1.0);
    expect(index.done, isTrue);
    expect(book.calls, 3);
    await index.search('needle');
    expect(book.calls, 3);
  });

  test('filterNotes：label 命中排前、body 命中在后，limit 生效，空 query 返回空', () async {
    final List<NoteRecord> notes = <NoteRecord>[
      FakeNote('n1', '会议纪要', '无关正文'),
      FakeNote('n2', '购物清单', '会议要讨论的东西'),
      FakeNote('n3', '其它', '也没有'),
    ];

    final List<NoteHit> hits = filterNotes(notes, '会议');
    expect(hits.map((NoteHit h) => h.id).toList(), <String>['n1', 'n2']);
    expect(hits[0].inBody, isFalse);
    expect(hits[1].inBody, isTrue);
    expect(hits[0].snippet, contains('会议'));

    // label 优先：limit=1 时保住 label 命中，而不是按笔记顺序取第一条。
    final List<NoteHit> one = filterNotes(notes, '会议', limit: 1);
    expect(one.length, 1);
    expect(one.single.id, 'n1');

    // 大小写不敏感。
    final List<NoteHit> en = filterNotes(
      <NoteRecord>[
        FakeNote('e1', 'Meeting notes', 'nothing'),
        FakeNote('e2', 'other', 'has MEETING inside'),
      ],
      'meeting',
    );
    expect(en.map((NoteHit h) => h.id).toList(), <String>['e1', 'e2']);

    // 空 / 全空白 query 一律空结果。
    expect(filterNotes(notes, ''), isEmpty);
    expect(filterNotes(notes, '  '), isEmpty);
  });

  test('limit 与 pagesPerTick 的边界：结果一致且不炸', () async {
    final FakeBook book = FakeBook(<String?>[
      'needle a',
      'needle b',
      'needle c',
    ]);
    final BookSearchIndex index = book.build();

    // limit 截断：只取前 limit 条，但仍按页码升序。
    final List<BookHit> two = await index.search('needle', limit: 2);
    expect(two.map((BookHit h) => h.page).toList(), <int>[0, 1]);

    // pagesPerTick 传 1 或 <=0 只是让出事件循环的节奏不同，结果不能变。
    final List<BookHit> slow = await index.search('needle', pagesPerTick: 1);
    expect(slow.map((BookHit h) => h.page).toList(), <int>[0, 1, 2]);
    final List<BookHit> weird = await index.search('needle', pagesPerTick: -5);
    expect(weird.map((BookHit h) => h.page).toList(), <int>[0, 1, 2]);

    // 同页多次命中：'aa' 在 'aaaa' 里有 3 处（含重叠）。
    final FakeBook overlap = FakeBook(<String?>['aaaa']);
    final List<BookHit> many = await overlap.build().search('aa');
    expect(many.length, 3);
    expect(many.map((BookHit h) => h.startInPage).toList(), <int>[0, 1, 2]);
  });
}
