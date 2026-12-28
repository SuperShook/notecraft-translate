import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/proto/excerpt/excerpt_contract.dart';
import 'package:notecraft/proto/excerpt/excerpt_locator.dart';
import 'package:notecraft/proto/fixture/fake_book.dart';

/// 多段摘录（ExcerptRun）的验收测试。全部喂 FakeBook，不需要真引擎。
///
/// 对应 DECISIONS-anchor-v1.md §E 与 §G3/§G4，以及任务书的验收 a~d。
BookLocator at(int block, int off) => BookLocator(chapter: 0, block: block, charOffset: off);

ExcerptRun run(int b0, int o0, int b1, int o1, {String text = ''}) =>
    ExcerptRun(start: at(b0, o0), end: at(b1, o1), text: text);

/// 把 rectsFor 的结果摊平成一串 (页, 矩形)，方便按几何断言。
List<({int page, Rect rect})> flat(Map<int, List<Rect>> m) => <({int page, Rect rect})>[
      for (final MapEntry<int, List<Rect>> e in m.entries)
        for (final Rect r in e.value) (page: e.key, rect: r),
    ];

void main() {
  late FakeBook book;
  late ExcerptLocator loc;

  setUp(() {
    book = FakeBook();
    loc = ExcerptLocator(book: book);
  });

  // ───────────────────────── a. 5 段不连续选区 ─────────────────────────
  test('a. 5 段不连续选区 = 1 条摘录 5 个 run，画出 5 组矩形，且没有矩形跨过段间空隙', () async {
    // 第 1、2 段故意放在**同一行**上，中间留空（第 6..10 格）：
    // 只要实现里出现了「把几段并成一个包围盒」的写法，这个空隙就会被涂上色。
    final List<ExcerptRun> picked = <ExcerptRun>[
      run(0, 2, 0, 6),
      run(0, 10, 0, 14),
      run(1, 4, 1, 8),
      run(3, 2, 3, 6),
      run(6, 12, 6, 16),
    ];

    final Excerpt? e = await loc.makeExcerptFromRuns(
      id: 'e5', docId: 'd',
      runs: picked,
      kind: ExcerptKind.highlight, color: 0xFFFFE082, now: 1,
    );
    expect(e, isNotNull);
    expect(e!.runCount, 5, reason: '5 段不连续选区必须落成 5 个 run');
    expect(e.text.isNotEmpty, isTrue);

    final ExcerptPlacement p = await loc.place(e);
    expect(p.state, PlacementState.exact);
    expect(p.liveRuns.length, 5);

    final Map<int, List<Rect>> rects = await loc.rectsFor(p);
    final List<({int page, Rect rect})> all = flat(rects);
    expect(all.length, 5, reason: '每段都只占一行，5 段 = 5 个矩形');
    expect(all.every((({int page, Rect rect}) x) => x.page == 0), isTrue);

    // 逐段独立核对：整条画出来的矩形必须**恰好**是各段自己矩形的并，
    // 多一个就说明并框了，少一个就说明漏画了。
    final List<Rect> expected = <Rect>[];
    for (final ExcerptRun r in e.runs) {
      final Map<int, List<Rect>> one = await loc.rectsForRun(r);
      expected.addAll(one[0] ?? const <Rect>[]);
    }
    expect(expected.length, 5);
    for (final Rect r in expected) {
      expect(rects[0]!.contains(r), isTrue, reason: '缺了一段 $r');
    }

    // 铁律：不存在任何横跨两段之间空隙的矩形。
    // 同在第 0 行的两段之间那段空隙（第 6..10 格）必须没有任何矩形覆盖。
    final Rect line0 = book.lineRects(0)[0];
    final double charW = (book.pageSize.width - 56) / book.charsPerLine;
    final Rect gap = Rect.fromLTRB(
      line0.left + 6 * charW,
      line0.top,
      line0.left + 10 * charW,
      line0.bottom,
    );
    for (final Rect r in rects[0]!) {
      expect(r.overlaps(gap), isFalse,
          reason: '矩形 $r 跨过了两段之间的空隙 —— 说明并框了');
    }
    // 也断言：第 0 行上只有 2 个矩形，且互不重叠
    final List<Rect> onLine0 = rects[0]!
        .where((Rect r) => r.top >= line0.top - 0.5 && r.bottom <= line0.bottom + 0.5)
        .toList();
    expect(onLine0.length, 2);
    expect(onLine0[0].overlaps(onLine0[1]), isFalse);
  });
  // ───────────────────────── b. 跨页 ─────────────────────────
  test('b. 一段在第 0 页、一段在第 2 页 -> 两组矩形分别落在各自页上', () async {
    // FakeBook 固定 3 页 × 8 行：block 5 在第 0 页，block 17 在第 2 页。
    expect(5 ~/ book.linesPerPage, 0);
    expect(17 ~/ book.linesPerPage, 2);

    final Excerpt e = (await loc.makeExcerptFromRuns(
      id: 'ex', docId: 'd',
      runs: <ExcerptRun>[run(5, 2, 5, 9), run(17, 3, 17, 11)],
      kind: ExcerptKind.highlight, color: 0xFFFFE082, now: 1,
    ))!;
    expect(e.runCount, 2);

    final ExcerptPlacement p = await loc.place(e);
    expect(p.state, PlacementState.exact);

    final Map<int, List<Rect>> rects = await loc.rectsFor(p);
    expect(rects.keys.toSet(), <int>{0, 2}, reason: '两段分属第 0 页与第 2 页');
    expect(rects[0]!.length, 1);
    expect(rects[2]!.length, 1);
    expect(rects.containsKey(1), isFalse, reason: '中间那页什么都没选，不许出现色块');

    // 第 5 行在第 0 页，第 17 行是第 2 页的第 1 行
    final Rect line0 = book.lineRects(0)[5];
    final Rect line2 = book.lineRects(2)[17 % book.linesPerPage];
    expect(rects[0]!.first.top, closeTo(line0.top + line0.height * 0.16, 0.01));
    expect(rects[2]!.first.top, closeTo(line2.top + line2.height * 0.16, 0.01));
  });

  test('b2. 单段本身跨页（第 0 页末行到第 1 页第二行）也在两页上各得矩形', () async {
    final Excerpt e = (await loc.makeExcerptFromRuns(
      id: 'ex2', docId: 'd',
      runs: <ExcerptRun>[run(7, 10, 9, 5)],
      kind: ExcerptKind.underline, color: 0xFF4FC3F7, now: 1,
    ))!;
    final Map<int, List<Rect>> rects = await loc.rectsFor(await loc.place(e));
    expect(rects.keys.toSet(), <int>{0, 1});
    expect(rects[0]!.length, 1);
    expect(rects[1]!.length, 2);
  });

  // ───────────────────── c. 部分丢失 -> partial ─────────────────────
  test('c. 手工把某段 locator 改越界 -> 整条 partial，其余段照画，越界那段不出现在画面上', () async {
    final Excerpt healthy = (await loc.makeExcerptFromRuns(
      id: 'ep', docId: 'd',
      runs: <ExcerptRun>[run(1, 2, 1, 9), run(4, 2, 4, 9), run(6, 2, 6, 9)],
      kind: ExcerptKind.highlight, color: 0xFFFFE082, now: 1,
    ))!;
    expect(healthy.runCount, 3);

    // 手工破坏中间那一段：block 999 远超 3 页 × 8 行 = 24 行（越界），
    // 指纹也换成一个书里根本不存在的串，保证它一定定位不到。
    final List<ExcerptRun> broken = <ExcerptRun>[
      healthy.runs[0],
      ExcerptRun(start: at(999, 2), end: at(999, 9), text: 'ZZZZZZZZZ'),
      healthy.runs[2],
    ];
    final Excerpt damaged = healthy.copyWith(runs: broken);
    expect(damaged.runCount, 3, reason: '越界不等于空段，它仍然占一个 run');

    final ExcerptPlacement p = await loc.place(damaged);
    expect(p.state, PlacementState.partial, reason: '有丢有留必须是 partial，不是整条报废');
    expect(p.isDrawable, isTrue, reason: '活着的那两段还得能画');
    expect(p.liveRuns.length, 2);
    expect(p.lostCount, 1);
    // 越界的 block 999 在规范化后排在最后，所以「坏掉的那段」是 runs.last。
    expect(p.runs.last.isDrawable, isFalse);
    expect(p.runs.last.note, isNotNull);
    expect(p.statusLabel.contains('部分未定位'), isTrue, reason: 'partial 必须在界面上可见地区别于 exact');

    final Map<int, List<Rect>> rects = await loc.rectsFor(p);
    final List<({int page, Rect rect})> all = flat(rects);
    expect(all.length, 2, reason: '只画还活着的那两段');
    expect(all.every((({int page, Rect rect}) x) => x.page == 0), isTrue);

    // 越界那一段原位置（block 999 钳制后是最后一行）不许出现任何矩形
    final Rect ghostLine = book.lineRects(2)[book.linesPerPage - 1];
    for (final Rect r in rects.values.expand((List<Rect> rs) => rs)) {
      expect(r.overlaps(ghostLine), isFalse, reason: '丢掉的那段不许画出来（宁可不画也不画错）');
    }
  });

  test('c2. 一段都定位不到时整条 unlocated，一个矩形都不给', () async {
    final Excerpt ghost = Excerpt.fromRuns(
      id: 'cg', docId: 'd',
      runs: <ExcerptRun>[
        run(999, 2, 999, 9, text: 'ZZZZZZZZZ'),
        run(998, 2, 998, 9, text: 'YYYYYYYYY'),
      ],
      text: 'ZZZZZZZZZYYYYYYYYY',
      kind: ExcerptKind.highlight, color: 0, createdAt: 0,
    );
    final ExcerptPlacement p = await loc.place(ghost);
    expect(p.state, PlacementState.unlocated);
    expect(p.lostCount, 2);
    expect(await loc.rectsFor(p), isEmpty);
  });
  // ───────────────────────── d. 规范化 ─────────────────────────
  test('d. 乱序 + 重叠 + 相接的 run 列表 -> 升序、去重叠、相接已合并', () {
    final Excerpt e = Excerpt.fromRuns(
      id: 'dn', docId: 'd',
      // 故意打乱的输入：第 1 段与第 3 段相接（10..10）、第 2 段与第 4 段重叠（12..20 与 5..15）
      runs: <ExcerptRun>[
        run(2, 0, 2, 10),
        run(0, 5, 0, 15),
        run(2, 10, 2, 18),
        run(0, 12, 0, 20),
        run(5, 0, 5, 4),
      ],
      text: 'x',
      kind: ExcerptKind.highlight, color: 0, createdAt: 0,
    );

    expect(e.runCount, 3, reason: '5 段乱序输入应该收敛成 3 段');
    expect(e.runs[0], run(0, 5, 0, 20), reason: '重叠的两段并成一段');
    expect(e.runs[1], run(2, 0, 2, 18), reason: '相接的两段并成一段');
    expect(e.runs[2], run(5, 0, 5, 4));

    // 升序
    for (int i = 1; i < e.runCount; i++) {
      expect(e.runs[i - 1].start.compareTo(e.runs[i].start), lessThan(0));
    }
    // 去重叠：任意两段都不相交也不相接
    for (int i = 0; i < e.runCount; i++) {
      for (int j = i + 1; j < e.runCount; j++) {
        expect(e.runs[i].intersectsOrTouches(e.runs[j]), isFalse);
      }
    }

    // 幂等：再规范化一次结果不变
    final Excerpt again = e.copyWith();
    expect(again.runCount, 3);
    for (int i = 0; i < 3; i++) {
      expect(again.runs[i], e.runs[i]);
    }
  });

  test('d2. 零长度段被丢掉（不是一段，是没选）', () {
    final Excerpt e = Excerpt.fromRuns(
      id: 'z', docId: 'd',
      runs: <ExcerptRun>[run(1, 5, 1, 5), run(1, 2, 1, 4), run(3, 0, 3, 1)],
      text: 'x', kind: ExcerptKind.highlight, color: 0, createdAt: 0,
    );
    expect(e.runCount, 2);
    expect(e.runs.first, run(1, 2, 1, 4));
  });

  test('d3. 反向拖出来的段被正过来（不会出现 start > end 的 run）', () {
    final Excerpt e = Excerpt.fromRuns(
      id: 'r', docId: 'd',
      runs: <ExcerptRun>[ExcerptRun(start: at(2, 9), end: at(2, 3))],
      text: 'x', kind: ExcerptKind.highlight, color: 0, createdAt: 0,
    );
    expect(e.runCount, 1);
    expect(e.runs.first.start, at(2, 3));
    expect(e.runs.first.end, at(2, 9));
  });

  // ───────────────── 落盘红线：只存锚，不存几何 ─────────────────
  test('多段摘录落盘没有任何坐标、页码、派生矩形', () {
    final Excerpt e = Excerpt.fromRuns(
      id: 'j', docId: 'd',
      runs: <ExcerptRun>[run(1, 2, 1, 9), run(4, 3, 4, 11)],
      text: 'ab',
      kind: ExcerptKind.highlight, color: 0, createdAt: 0,
    );
    final Map<String, Object?> j = e.toJson();
    expect(j.keys.toSet(), <String>{'id', 'doc', 'runs', 'txt', 'k', 'c', 't'});
    // 只看摘录自己这一份（整个 ProtoDoc 里还有 ink 的 'pages' 键，跟摘录无关）
    final String raw = j.toString();
    for (final String banned in <String>['rect', 'page', 'offsetX', 'offsetY', 'left', 'top']) {
      expect(raw.contains(banned), isFalse, reason: '落盘数据里出现了 $banned');
    }
    // run 的键只有两个端点加指纹文本
    final Map<String, Object?> r0 =
        ((j['runs']! as List<Object?>).first!) as Map<String, Object?>;
    expect(r0.keys.toSet(), <String>{'s', 'e', 't'});
  });
}