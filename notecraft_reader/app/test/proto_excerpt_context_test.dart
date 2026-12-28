import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/proto/excerpt/excerpt_contract.dart';
import 'package:notecraft/proto/excerpt/excerpt_locator.dart';
import 'package:notecraft/proto/fixture/fake_book.dart';

/// 自愈的第二级判据：**前后文**（`ExcerptRun.head/tail`）。
///
/// 起因是一条我自己引入的硬规矩：模糊搜必须「唯一命中」。它挡住了错贴，但也带来
/// 一个洞 —— 同一句话在本章出现两处时，这一段**永远进不了自愈**（一律判 unlocated）。
/// 而「每章开头同一句套话」「页眉」「重复的强调句」在真书里很常见。
///
/// 这一级补上之后：段文本相同、前后文不同 ⟹ 判得出是哪一处；
/// 前后文也相同 ⟹ 仍然拒收（那才是真的分不出来，宁可不画）。
BookLocator at(int block, int off) =>
    BookLocator(chapter: 0, block: block, charOffset: off);

/// 24 行 × 20 字。偏移 4..12 那 8 个字是「会重复的那句话」所在的位置。
///
/// [sameSurroundings] 为真时，第 2 与第 7 行**整行一模一样**（连前后文也一样），
/// 用来测「真的分不出来时必须拒收」那条分支；为假时两行的前后文不同。
List<String> grid({required bool sameSurroundings}) {
  final List<String> out = <String>[];
  for (int b = 0; b < 24; b++) {
    final bool dup = b == 2 || b == 7;
    final String tag =
        dup && sameSurroundings ? 'ZZZ·' : 'B${b.toString().padLeft(2, '0')}·';
    final String mid = dup ? 'SENTENCE' : 'q${b.toString().padLeft(2, '0')}00000';
    final String fill;
    if (!dup) {
      fill = 'ffffffff';
    } else if (sameSurroundings) {
      fill = 'zzzzzzzz';
    } else {
      fill = b == 2 ? 'aaaaaaa1' : 'bbbbbbb2';
    }
    out.add('$tag$mid$fill'); // 4 + 8 + 8 = 20
  }
  return out;
}

/// 一条「段文本是 SENTENCE、位置在第 0 行（那里其实没有它）」的摘录。
/// 上下文由调用方给 —— 这正是落笔时记下来的东西。
Excerpt dangling({String head = '', String tail = ''}) => Excerpt.fromRuns(
      id: 'e',
      docId: 'd',
      runs: <ExcerptRun>[
        ExcerptRun(start: at(0, 4), end: at(0, 12), text: 'SENTENCE', head: head, tail: tail),
      ],
      text: '',
      kind: ExcerptKind.highlight,
      color: 0xFFFFE082,
      createdAt: 1,
    );

void main() {
  test('同文两处、前后文不同 -> 靠前后文认出真身（哪怕它不是最近的那个）', () async {
    // 第 2 行比第 7 行近，但落笔时记下的前后文属于第 7 行。
    final FakeBook book = FakeBook(lines: grid(sameSurroundings: false));
    final ExcerptLocator loc = ExcerptLocator(book: book);

    final ExcerptPlacement p = await loc.place(dangling(head: 'B07·', tail: 'bbbbbbb2'));

    expect(p.state, PlacementState.repaired, reason: '有上下文就该判得出来');
    expect(p.runs.single.resolvedStart!.block, 7,
        reason: '不能取最近的那个（第 2 行），要取前后文对得上的那个');
    expect(p.liveRuns.length, 1);
  });

  test('同文两处、前后文也相同 -> 仍然拒收（这才是真分不出来）', () async {
    final FakeBook book = FakeBook(lines: grid(sameSurroundings: true));
    final ExcerptLocator loc = ExcerptLocator(book: book);

    final ExcerptPlacement p = await loc.place(dangling(head: 'ZZZ·', tail: 'zzzzzzzz'));

    expect(p.state, PlacementState.unlocated);
    expect(p.runs.single.note, contains('不止一处'));
  });

  test('老数据没有上下文 -> 退回「唯一命中才认领」，两处就拒收', () async {
    final FakeBook book = FakeBook(lines: grid(sameSurroundings: false));
    final ExcerptLocator loc = ExcerptLocator(book: book);

    // 前后文都是空：判不了，也不许靠距离猜。
    final ExcerptPlacement p = await loc.place(dangling());
    expect(p.state, PlacementState.unlocated);
    expect(p.runs.single.note, contains('不止一处'));
  });

  test('落笔时会把前后文抓下来（各 32 字，贴着这一段）', () async {
    final FakeBook book = FakeBook();
    final ExcerptLocator loc = ExcerptLocator(book: book);

    final Excerpt e = (await loc.makeExcerpt(
      id: 'e', docId: 'd', a: at(3, 8), b: at(3, 14),
      kind: ExcerptKind.highlight, color: 0, now: 1,
    ))!;

    final ExcerptRun r = e.runs.single;
    // 假书的行是 'P1L4·' + body[i]（i 从 5 起），所以第 3 行 = 'P1L4·fghijklmnopqrst'。
    expect(r.text, 'ijklmn', reason: '第 3 行偏移 8..14');
    expect(r.head, 'P1L4·fgh', reason: '前面紧挨着的 8 个字（块首只有这么多）');
    expect(r.tail, 'opqrst', reason: '后面紧挨着的 6 个字（到行尾为止）');
    expect(r.hasContext, isTrue);
  });

  test('上下文落盘往返：head/tail 一个字不差', () async {
    final Excerpt e = Excerpt.fromRuns(
      id: 'e', docId: 'd',
      runs: <ExcerptRun>[
        ExcerptRun(start: at(1, 2), end: at(1, 9), text: 'SENTENCE',
            head: '前文', tail: '后文'),
      ],
      text: 'SENTENCE',
      kind: ExcerptKind.highlight, color: 0xFFFFE082, createdAt: 1,
    );
    final Excerpt back = Excerpt.fromJson(e.toJson());
    expect(back.runs.single.head, '前文');
    expect(back.runs.single.tail, '后文');
  });

  test('并集取外圈上下文：合起来之后的头是左段的、尾是右段的', () {
    final Excerpt e = Excerpt.fromRuns(
      id: 'e', docId: 'd',
      runs: <ExcerptRun>[
        ExcerptRun(start: at(1, 0), end: at(1, 4), text: 'ab', head: 'H1', tail: 'T1'),
        ExcerptRun(start: at(1, 4), end: at(1, 8), text: 'cd', head: 'H2', tail: 'T2'),
      ],
      text: '',
      kind: ExcerptKind.highlight,
      color: 0,
      createdAt: 1,
    );
    expect(e.runs.length, 1, reason: '相接的两段要合并');
    expect(e.runs.single.head, 'H1');
    expect(e.runs.single.tail, 'T2');
  });
}
