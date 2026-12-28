import 'dart:ui' show Offset, Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/proto/excerpt/excerpt_contract.dart';
import 'package:notecraft/proto/excerpt/excerpt_locator.dart';
import 'package:notecraft/proto/fixture/fake_book.dart';
import 'package:notecraft/proto/proto_store.dart';

BookLocator at(int block, int off) => BookLocator(chapter: 0, block: block, charOffset: off);

/// 单段 run 的简写。测试里把它当「一段选区」用。
ExcerptRun run(int b0, int o0, int b1, int o1, {String text = ''}) =>
    ExcerptRun(start: at(b0, o0), end: at(b1, o1), text: text);

void main() {
  group('假书 fixture 自洽', () {
    test('内容可预测：第 3 行以 P1L4 开头', () {
      final FakeBook b = FakeBook();
      expect(b.lineAt(3).startsWith('P1L4'), isTrue);
      expect(b.lineAt(8).startsWith('P2L1'), isTrue);
      expect(b.lineCount, 24);
    });

    test('每行 20 字', () {
      final FakeBook b = FakeBook();
      for (int i = 0; i < b.lineCount; i++) {
        expect(b.lineAt(i).length, 20);
      }
    });

    test('locatorAt 落在第 2 行的中段', () async {
      final FakeBook b = FakeBook();
      final List<Rect> rects = b.lineRects(0);
      final Offset p = Offset(
        rects[2].left + (b.pageSize.width - 56) / 20 * 5,
        rects[2].center.dy,
      );
      final BookLocator? l = await b.locatorAt(0, p);
      expect(l!.block, 2);
      expect(l.charOffset, closeTo(5, 1));
    });

    test('selectionBetween 能取到跨行文本，方向反了也正过来', () async {
      final FakeBook b = FakeBook();
      final BookSelection? fwd = await b.selectionBetween(at(1, 4), at(3, 6));
      final BookSelection? rev = await b.selectionBetween(at(3, 6), at(1, 4));
      expect(fwd, isNotNull);
      expect(fwd!.text, rev!.text);
      expect(fwd.start.compareTo(fwd.end), lessThan(0));
      expect(fwd.text.contains('\n'), isTrue);
    });

    test('同一点选区返回 null', () async {
      final FakeBook b = FakeBook();
      expect(await b.selectionBetween(at(2, 5), at(2, 5)), isNull);
    });

    test('跨页选区的每一行矩形归到它自己那一页（不是整段贴到起始页）', () async {
      final FakeBook b = FakeBook();
      // 第 0 页最后一行（block 7）到第 1 页第二行（block 9）
      final BookSelection? sel = await b.selectionBetween(at(7, 10), at(9, 5));
      expect(sel, isNotNull);
      final Set<int> pages = sel!.quads.map((SelectionQuad q) => q.page).toSet();
      expect(pages, <int>{0, 1}, reason: '跨页选区必须落在两页上');
      final List<SelectionQuad> onFirst = sel.quads.where((SelectionQuad q) => q.page == 0).toList();
      final List<SelectionQuad> onSecond = sel.quads.where((SelectionQuad q) => q.page == 1).toList();
      expect(onFirst.length, 1);
      expect(onSecond.length, 2, reason: '第 1 页上从行首到 block 9 第 5 格，共 2 行');
      // 各自落在自己那一页的行带内
      expect(onFirst.first.rect.top, closeTo(b.lineRects(0)[7].top + b.lineRects(0)[7].height * 0.16, 0.01));
      expect(onSecond.first.rect.top, closeTo(b.lineRects(1)[0].top + b.lineRects(1)[0].height * 0.16, 0.01));
    });
  });
  group('摘录链条', () {
    late FakeBook book;
    late ExcerptLocator loc;

    setUp(() {
      book = FakeBook();
      loc = ExcerptLocator(book: book);
    });

    test('从选区造摘录：存 locator，不存矩形和页码', () async {
      final Excerpt? e = await loc.makeExcerpt(
        id: 'e1',
        docId: 'book-1',
        a: at(2, 3),
        b: at(2, 12),
        kind: ExcerptKind.highlight,
        color: 0xFFFFE082,
        now: 100,
      );
      expect(e, isNotNull);
      expect(e!.runCount, 1);
      expect(e.runs.first.start, at(2, 3));
      expect(e.runs.first.end, at(2, 12));
      expect(e.text.length, 9);
      expect(e.isValid, isTrue);

      // 硬约束：json 里不能出现 page / rects / 任何坐标。
      final Map<String, Object?> j = e.toJson();
      expect(j.containsKey('page'), isFalse);
      expect(j.containsKey('rects'), isFalse);
      expect(j.containsKey('s'), isFalse, reason: '两点模型已退役');
      expect(j.containsKey('e'), isFalse, reason: '两点模型已退役');
      expect(j.keys, containsAll(<String>['id', 'doc', 'runs', 'txt', 'k', 'c', 't']));
      expect(j['runs'], isA<List<Object?>>());
      expect((j['runs']! as List<Object?>).length, 1);
    });

    test('反方向选取被归一化', () async {
      final Excerpt? e = await loc.makeExcerpt(
        id: 'e',
        docId: 'd',
        a: at(5, 14),
        b: at(2, 3),
        kind: ExcerptKind.underline,
        color: 0xFF000000,
        now: 1,
      );
      expect(e!.runs.first.start, at(2, 3));
      expect(e.runs.first.end, at(5, 14));
    });

    test('空选区返回 null（不产生零长度摘录）', () async {
      expect(
        await loc.makeExcerpt(
          id: 'e', docId: 'd', a: at(2, 5), b: at(2, 5),
          kind: ExcerptKind.highlight, color: 0, now: 0,
        ),
        isNull,
      );
    });

    test('定位：原样能取到 -> exact', () async {
      final Excerpt e = (await loc.makeExcerpt(
        id: 'e', docId: 'd', a: at(2, 3), b: at(2, 12),
        kind: ExcerptKind.highlight, color: 0, now: 0,
      ))!;
      final ExcerptPlacement p = await loc.place(e);
      expect(p.state, PlacementState.exact);
      expect(p.isDrawable, isTrue);
      expect(p.liveRuns.length, 1);
      expect(p.lostCount, 0);
      expect(p.statusLabel, '精确');
    });

    test('定位：矩形按页返回，且落在页框内', () async {
      final Excerpt e = (await loc.makeExcerpt(
        id: 'e', docId: 'd', a: at(2, 3), b: at(2, 12),
        kind: ExcerptKind.highlight, color: 0, now: 0,
      ))!;
      final Map<int, List<Rect>> rects = await loc.rectsFor(await loc.place(e));
      expect(rects.keys, <int>[0]);
      expect(rects[0]!.length, 1);
      final Rect r = rects[0]!.first;
      expect(r.left, greaterThanOrEqualTo(0));
      expect(r.right, lessThanOrEqualTo(420));
      expect(r.width, closeTo((420 - 56) / 20 * 9, 0.01));
    });

    test('跨行选区画成多个矩形（不是一个大包围盒）', () async {
      final Excerpt e = (await loc.makeExcerpt(
        id: 'e', docId: 'd', a: at(1, 14), b: at(3, 6),
        kind: ExcerptKind.highlight, color: 0, now: 0,
      ))!;
      final Map<int, List<Rect>> rects = await loc.rectsFor(await loc.place(e));
      expect(rects[0]!.length, 3);
      // 中间那行应当是整行宽
      final Rect mid = rects[0]![1];
      expect(mid.width, closeTo(420 - 56, 0.01));
    });

    test('定位自愈：书的内容在摘录之前插了一段，模糊搜能找回来', () async {
      // 造一条在第 10 行的摘录。起点取 0 而不是 2：起点一旦落到「行号前缀之后」，
      // 摘下来的就是纯正文，而假书每页同一行的正文一模一样（三页都有 L3·abcdef），
      // 那就不再是「一处」了 —— 自愈此时按 §A4 拒绝认领，测的就不是这条用例的意图。
      final Excerpt e = (await loc.makeExcerpt(
        id: 'e', docId: 'd', a: at(10, 0), b: at(10, 11),
        kind: ExcerptKind.highlight, color: 0, now: 0,
      ))!;

      // 模拟「书变了」：把这条摘录的 locator 整体挪走 3 行，文本不变。
      final Excerpt moved = e.copyWith(runs: <ExcerptRun>[
        ExcerptRun(start: at(13, 0), end: at(13, 11), text: e.runs.first.text),
      ]);
      final ExcerptPlacement p = await loc.place(moved);

      expect(p.state, PlacementState.repaired, reason: '模糊搜应该找回第 10 行');
      expect(p.liveRuns.first.resolvedStart!.block, 10);
      expect(p.note, isNull, reason: '全中但有自愈，不算丢段');
    });

    test('定位失败：文本在书里根本不存在 -> unlocated，且不画', () async {
      final Excerpt ghost = Excerpt.fromRuns(
        id: 'g', docId: 'd',
        runs: <ExcerptRun>[run(4, 0, 4, 7, text: 'ZZZZZZZ')],
        text: 'ZZZZZZZ',
        kind: ExcerptKind.highlight, color: 0, createdAt: 0,
      );
      final ExcerptPlacement p = await loc.place(ghost);
      expect(p.state, PlacementState.unlocated);
      expect(p.isDrawable, isFalse);
      expect(p.liveRuns, isEmpty);
      expect(await loc.rectsFor(p), isEmpty, reason: '宁可不画也不画错');
    });

    test('换字号（换排版）后页码变了，摘录仍指向同一段文字', () async {
      final Excerpt e = (await loc.makeExcerpt(
        id: 'e', docId: 'd', a: at(9, 4), b: at(9, 13),
        kind: ExcerptKind.highlight, color: 0, now: 0,
      ))!;
      final String before = e.text;

      // 换一个每页行数不同的书（模拟重排后分页变化）
      final FakeBook reflowed = FakeBook(linesPerPage: 5);
      final ExcerptLocator l2 = ExcerptLocator(book: reflowed);
      final ExcerptPlacement p = await l2.place(e);

      expect(p.isDrawable, isTrue);
      // 原第 9 行在新排版下是第 1 页第 4 行（block 不变，只有页码变）
      expect(p.liveRuns.first.resolvedStart!.block, 9);
      expect(await reflowed.pageOf(p.liveRuns.first.resolvedStart!), 1);
      expect(e.text, before);
    });

    test('摘录种类只是样式，不影响定位', () async {
      for (final ExcerptKind k in ExcerptKind.values) {
        final Excerpt e = (await loc.makeExcerpt(
          id: 'e', docId: 'd', a: at(6, 1), b: at(6, 9),
          kind: k, color: 0, now: 0,
        ))!;
        expect((await loc.place(e)).state, PlacementState.exact, reason: k.name);
      }
    });
  });
  group('存储往返', () {
    test('摘录 + 笔迹一起存读，摘录定位结果不变', () async {
      final FakeBook book = FakeBook();
      final ExcerptLocator loc = ExcerptLocator(book: book);
      final ProtoDoc doc = ProtoDoc();

      doc.excerpts.add((await loc.makeExcerpt(
        id: 'e1', docId: 'd', a: at(3, 2), b: at(3, 15),
        kind: ExcerptKind.wavy, color: 0xFF66BB6A, now: 7,
      ))!);

      final ProtoDoc back = ProtoDoc.fromJson(doc.toJson());
      expect(back.excerpts.length, 1);
      expect(back.excerpts.first.text, doc.excerpts.first.text);
      expect(back.excerpts.first.runs.first, doc.excerpts.first.runs.first);
      expect(back.excerpts.first.kind, ExcerptKind.wavy);

      final ExcerptPlacement p = await ExcerptLocator(book: FakeBook()).place(back.excerpts.first);
      expect(p.state, PlacementState.exact);
    });

    test('多段摘录存读后段数、顺序与指纹长度都不变形', () async {
      final FakeBook book = FakeBook();
      final ExcerptLocator loc = ExcerptLocator(book: book);
      final Excerpt original = (await loc.makeExcerptFromRuns(
        id: 'm', docId: 'd',
        runs: <ExcerptRun>[run(1, 2, 1, 9), run(4, 3, 4, 11), run(12, 0, 12, 6)],
        kind: ExcerptKind.note, color: 0xFFBA68C8, now: 3,
      ))!;
      expect(original.runCount, 3);

      final Excerpt back = ProtoDoc.fromJson(ProtoDoc(excerpts: <Excerpt>[original]).toJson())
          .excerpts
          .first;
      expect(back.runCount, 3);
      for (int i = 0; i < 3; i++) {
        expect(back.runs[i].start, original.runs[i].start);
        expect(back.runs[i].end, original.runs[i].end);
        expect(back.runs[i].text, original.runs[i].text);
        expect(back.runs[i].visibleLength, original.runs[i].visibleLength);
      }
      // 指纹就藏在同步里：读回来还能精确重定位，说明段级指纹没丢
      expect((await loc.place(back)).state, PlacementState.exact);
    });

    test('存储 key 与正式库分开，互不干扰', () {
      expect(ProtoDoc.storageKey, 'notecraft.proto.v2');
      expect(ProtoDoc.storageKey, isNot('notecraft.library.v1'));
      expect(ProtoDoc.currentVersion, 2, reason: 'Excerpt 从两点变成 runs，版本必须递增');
    });

    test('未来版本的数据拒绝读取，不静默降级', () {
      final Map<String, Object?> future = ProtoDoc().toJson()..['v'] = 99;
      expect(() => ProtoDoc.fromJson(future), throwsStateError);
    });

    test('MemoryProtoStore 能存取清', () async {
      final ProtoStore s = MemoryProtoStore();
      expect((await s.load()).excerpts, isEmpty);
      final ProtoDoc d = ProtoDoc();
      d.excerpts.add(Excerpt.fromRuns(
        id: 'a', docId: 'd',
        runs: <ExcerptRun>[run(0, 0, 0, 3)],
        text: 'P1L1', kind: ExcerptKind.note, color: 0, createdAt: 0,
      ));
      await s.save(d);
      expect((await s.load()).excerpts.length, 1);
      await s.clear();
      expect((await s.load()).excerpts, isEmpty);
    });
  });
}