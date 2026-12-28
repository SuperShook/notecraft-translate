import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/proto/excerpt/excerpt_contract.dart';
import 'package:notecraft/proto/excerpt/excerpt_locator.dart';
import 'package:notecraft/proto/fixture/fake_book.dart';

/// 自愈搜的**唯一性**判定：同一句话在本章出现两处以上时，宁可不画。
///
/// 对应 DECISIONS-anchor-v1.md §A4「宁可不画也不画错」。距离（近的就是原来那处）
/// 只是先验，不是证据 —— 页眉、每章开头同一句套话会让「同一段文字 + 同一个偏移 +
/// 同一个长度」在好几个块里同时成立，此时按最近的挑就是**静默错贴**。
BookLocator at(int block, int off) =>
    BookLocator(chapter: 0, block: block, charOffset: off);

/// 24 行 × 20 字。偏移 4..12（9 字）是「重复的那句话」所在的位置。
///
/// block 2 一定放这句话；[dupeOnTwoBlocks] 为真时 block 7 在同一偏移上再放一次，
/// 其余块各放各的唯一串 —— 这样「直接命中失败 → 进模糊搜」与「搜到几处」两件事
/// 可以分别控制，测的就是唯一性那一步。
List<String> _grid({required bool dupeOnTwoBlocks}) {
  final List<String> out = <String>[];
  for (int b = 0; b < 24; b++) {
    final String tag = 'B${b.toString().padLeft(2, '0')}·'; // 4 字
    final bool dupe = b == 2 || (dupeOnTwoBlocks && b == 7);
    final String phrase =
        dupe ? 'DUPLICATE' : 'q${b.toString().padLeft(2, '0')}000000'; // 9 字
    out.add('$tag${phrase}fffffff'); // 4 + 9 + 7 = 20
  }
  return out;
}

/// 一条「位置在 block 0、但指纹是别处的句子」的摘录 —— 直接取必然对不上，
/// 于是必定走进模糊搜。这就是换排版 / 换书之后的自愈入口。
Excerpt _dangling() => Excerpt.fromRuns(
      id: 'amb',
      docId: 'd',
      runs: <ExcerptRun>[
        ExcerptRun(start: at(0, 4), end: at(0, 13), text: 'DUPLICATE'),
      ],
      text: '',
      kind: ExcerptKind.highlight,
      color: 0xFFFFE082,
      createdAt: 1,
    );

void main() {
  test('同一句话在本章出现两处 -> 不认领，落 unlocated，并说清是「不止一处」', () async {
    final FakeBook book = FakeBook(lines: _grid(dupeOnTwoBlocks: true));
    final ExcerptLocator loc = ExcerptLocator(book: book);

    final ExcerptPlacement p = await loc.place(_dangling());

    // block 2 与 block 7 都能命中「DUPLICATE」，谁都不比谁更像原来那处。
    // 旧实现会挑 block 2（更近）并报 repaired —— 看起来自愈成功，其实可能贴错了行。
    expect(p.state, PlacementState.unlocated);
    expect(p.liveRuns, isEmpty, reason: '不确定的段一律不画');
    expect(p.runs.single.note, contains('不止一处'));
    expect(await loc.rectsFor(p), isEmpty);
  });

  test('同一句话只有一处 -> 仍然照常自愈到那一处（没有把自愈关掉）', () async {
    final FakeBook book = FakeBook(lines: _grid(dupeOnTwoBlocks: false));
    final ExcerptLocator loc = ExcerptLocator(book: book);

    final ExcerptPlacement p = await loc.place(_dangling());

    expect(p.state, PlacementState.repaired);
    expect(p.liveRuns.length, 1);
    expect(p.runs.single.resolvedStart!.block, 2);
    expect(p.runs.single.resolvedStart!.charOffset, 4);
    expect((await loc.rectsFor(p))[0], isNotEmpty);
  });
}
