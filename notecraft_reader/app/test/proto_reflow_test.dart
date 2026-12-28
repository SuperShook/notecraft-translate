// 「换排版之后笔记不乱跑」的端到端回归（DECISIONS-anchor-v1 §G2）。
//
// 这是整个锚定体系唯一真正要对用户兑现的承诺。所以它必须是一个能失败的测试，
// 而不是「看起来还行」的截图。
//
// 做法：同一本书（内容完全一样）用两套排版参数各排一次 —— 行高、留白都不同，
// 于是同一段文字的矩形完全不同。摘录的 locator 一个字都没改，重排后必须
// 仍然 exact，并且解析出来的矩形必须落在**新排版**的那一行上。

import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/proto/excerpt/excerpt_contract.dart';
import 'package:notecraft/proto/excerpt/excerpt_locator.dart';
import 'package:notecraft/proto/fixture/fake_book.dart';

void main() {
  /// 紧凑排版：正文占满页高。
  FakeBook tight() => FakeBook(lineFraction: 1.0);

  /// 宽松排版：正文只占 58% 页高，行被压扁、下方一大片留白。
  FakeBook loose() => FakeBook(lineFraction: 0.58);

  ExcerptRun run(int block, int from, int to, FakeBook b) => ExcerptRun(
        start: BookLocator(chapter: 0, block: block, charOffset: from),
        end: BookLocator(chapter: 0, block: block, charOffset: to),
        text: b.lineAt(block).substring(from, to),
      );

  test('同一段文字换排版：locator 一字未改，重排后仍 exact', () async {
    final FakeBook a = tight();
    final FakeBook b = loose();
    // 两套排版的行文字必须一样 —— 否则验的就不是「排版变了」，而是「换了本书」。
    expect(a.lineAt(3), b.lineAt(3));

    final ExcerptLocator la = ExcerptLocator(book: a);
    final Excerpt e = (await la.makeExcerptFromRuns(
      id: 'e', docId: 'd',
      runs: <ExcerptRun>[run(3, 5, 15, a)],
      kind: ExcerptKind.highlight, color: 0xFFFFE082, now: 1,
    ))!;

    final ExcerptPlacement pa = await la.place(e);
    expect(pa.state, PlacementState.exact);

    final ExcerptLocator lb = ExcerptLocator(book: b);
    final ExcerptPlacement pb = await lb.place(e);
    expect(pb.state, PlacementState.exact,
        reason: '排版变了但文字没变，锚必须直接命中，不该掉成 partial/unlocated');

    // 位置确实变了（否则这个测试证明不了任何事）。
    final Map<int, List<Rect>> ra = await la.rectsFor(pa);
    final Map<int, List<Rect>> rb = await lb.rectsFor(pb);
    expect(ra[0]!.first.top, isNot(closeTo(rb[0]!.first.top, 0.5)),
        reason: '两套排版的行高不同，纵坐标必须不同——这说明我们算的是「现算的几何」');

    // 但「落在第几行」没变：新矩形必须在宽松排版第 3 行的字带里。
    final Rect lineB = b.lineRects(0)[3];
    final Rect got = rb[0]!.first;
    expect(got.top, closeTo(lineB.top + lineB.height * 0.16, 0.01));
    expect(got.height, closeTo(lineB.height * 0.68, 0.01));
  });

  test('多段摘录换排版：段数不变、每段各归各位、不并框', () async {
    final FakeBook a = tight();
    final FakeBook b = loose();
    final ExcerptLocator la = ExcerptLocator(book: a);
    final Excerpt e = (await la.makeExcerptFromRuns(
      id: 'e', docId: 'd',
      runs: <ExcerptRun>[run(1, 2, 7, a), run(1, 13, 18, a), run(4, 0, 6, a)],
      kind: ExcerptKind.highlight, color: 0xFFFFE082, now: 1,
    ))!;
    expect(e.runCount, 3);

    final ExcerptLocator lb = ExcerptLocator(book: b);
    final ExcerptPlacement pb = await lb.place(e);
    expect(pb.state, PlacementState.exact);
    expect(pb.liveRuns.length, 3);

    final Map<int, List<Rect>> rb = await lb.rectsFor(pb);
    expect(rb[0]!.length, 3, reason: '三段各一个矩形，多一个就说明并框了');

    // 第 1 行上两段之间的空隙（第 7..13 格）必须没有任何矩形覆盖。
    final Rect line1 = b.lineRects(0)[1];
    final double charW = (b.pageSize.width - 56) / b.charsPerLine;
    // 空隙两边各内缩 0.5px：段的右边缘与空隙左边缘可能**恰好相等**，
    // 而 Rect.overlaps 在浮点误差下会把「贴边」判成相交 —— 那是测量误差，不是并框。
    // 我们要抓的是「整块跨过去」，不是「挨着」。
    final Rect gap = Rect.fromLTRB(
      line1.left + 7 * charW + 0.5,
      line1.top,
      line1.left + 13 * charW - 0.5,
      line1.bottom,
    );
    for (final Rect r in rb[0]!) {
      expect(r.overlaps(gap), isFalse, reason: '矩形 $r 跨进了没选中的空隙');
    }
  });

  test('书被换掉（同一 locator 指向别的字）：判 unlocated，不画', () async {
    final FakeBook a = tight();
    final ExcerptLocator la = ExcerptLocator(book: a);
    // 注意用 fromRuns 而不是 makeExcerptFromRuns：后者会拿书里的真文本**重写**指纹，
    // 于是这段就是准的，测不出「书被换掉」。要模拟换书，必须手写一个对不上的指纹。
    final Excerpt e = Excerpt.fromRuns(
      id: 'e', docId: 'd',
      runs: const <ExcerptRun>[
        ExcerptRun(
          start: BookLocator(chapter: 0, block: 3, charOffset: 5),
          end: BookLocator(chapter: 0, block: 3, charOffset: 15),
          text: '这一段文字在这个位置根本不存在',
        ),
      ],
      text: '这一段文字在这个位置根本不存在',
      kind: ExcerptKind.highlight, color: 0xFFFFE082, createdAt: 1,
    );

    final ExcerptPlacement p = await la.place(e);
    expect(p.state, PlacementState.unlocated);
    expect(p.isDrawable, isFalse);
    expect(await la.rectsFor(p), isEmpty, reason: '宁可不画，也不画在错的地方');
  });
}