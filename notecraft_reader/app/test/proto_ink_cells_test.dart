import 'dart:ui' show Offset, Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/proto/fixture/fake_book.dart';
import 'package:notecraft/proto/ink/ink_cells.dart';

/// 字格层（DECISIONS-ink-v1.md §C3 ②）的验收。
///
/// 字格是「正文自由笔迹跟着文字重排走」的唯一地基：它把「这个点在页面的哪个坐标」
/// 换成「这个点在第几个字的格子里的哪个比例」。所以它自己必须是对的 ——
/// 字格错一点，笔迹就会慢慢飘开，而飘开是渐进的，用户说不清哪一刻开始不对。
BookLocator at(int block, int off) =>
    BookLocator(chapter: 0, block: block, charOffset: off);

/// 一个**不实现** CellBook 的书：包住假书，只暴露 LocatableBook 那一面。
/// 用来验「引擎还没实现字格时怎么办」——那正是今天和明天的真实状态。
class PlainBook implements LocatableBook {
  PlainBook(this._b);

  final FakeBook _b;

  @override
  BookLocator? locatorAtPage(int page) => _b.locatorAtPage(page);

  @override
  Future<BookLocator?> locatorAt(int page, Offset pagePoint) =>
      _b.locatorAt(page, pagePoint);

  @override
  Future<int> pageOf(BookLocator locator) => _b.pageOf(locator);

  @override
  Future<BookSelection?> selectionBetween(BookLocator a, BookLocator b) =>
      _b.selectionBetween(a, b);

  @override
  BookStyle get style => _b.style;

  @override
  Future<void> applyStyle(BookStyle style) => _b.applyStyle(style);

  @override
  int get chapterCount => _b.chapterCount;

  @override
  Future<String> chapterTitle(int chapter) => _b.chapterTitle(chapter);
}

void main() {
  late FakeBook book;

  setUp(() => book = FakeBook());

  test('字格逐字给：个数 = 区间字数，序号连续，每格落在它自己那一行里', () async {
    final List<CharCell> cells = await cellsFor(book, at(0, 5), at(0, 10));
    expect(cells.length, 5, reason: '区间 5..10 是 5 个字');
    expect(cells.map((CharCell c) => c.index).toList(), <int>[0, 1, 2, 3, 4]);
    expect(cells.every((CharCell c) => c.page == 0), isTrue);

    final Rect lineBox = book.lineRects(0)[0];
    for (final CharCell c in cells) {
      expect(c.lineBox, lineBox, reason: '整行行箱必须一致 —— v 归一化到它');
      expect(c.rect.top >= lineBox.top - 0.01 && c.rect.bottom <= lineBox.bottom + 0.01, isTrue);
      expect(c.rect.left >= lineBox.left - 0.01 && c.rect.right <= lineBox.right + 0.01, isTrue);
    }
    // 相邻格子首尾相接、宽度一致 —— 等宽网格是这个假书的定义。
    for (int i = 1; i < cells.length; i++) {
      expect(cells[i].rect.left, closeTo(cells[i - 1].rect.right, 0.01));
      expect(cells[i].rect.width, closeTo(cells[0].rect.width, 0.01));
    }
  });

  test('字格与高亮矩形同源：单字选区的色块横向就是那一格', () async {
    final List<CharCell> cells = await cellsFor(book, at(0, 5), at(0, 6));
    final BookSelection sel = (await book.selectionBetween(at(0, 5), at(0, 6)))!;
    expect(cells.length, 1);
    expect(sel.quads.length, 1);
    expect(cells.first.rect.left, closeTo(sel.quads.first.rect.left, 0.01));
    expect(cells.first.rect.right, closeTo(sel.quads.first.rect.right, 0.01));
  });

  test('跨行区间：序号跨行继续，每格归到它自己那一页', () async {
    // linesPerPage = 8：block 7 在第 0 页，block 8 在第 1 页。
    final List<CharCell> cells = await cellsFor(book, at(7, 18), at(8, 2));
    expect(cells.length, 4, reason: '第 7 行末 2 字 + 第 8 行头 2 字');
    expect(cells.map((CharCell c) => c.index).toList(), <int>[0, 1, 2, 3]);
    expect(cells.take(2).every((CharCell c) => c.page == 0), isTrue);
    expect(cells.skip(2).every((CharCell c) => c.page == 1), isTrue);
    expect(cells[0].lineBox.top, isNot(closeTo(cells[2].lineBox.top, 0.01)),
        reason: '两行的行箱不同，v 才有意义');
  });

  test('空区间 / 反向区间不给字格（不是「给个空的凑数」）', () async {
    expect(await cellsFor(book, at(0, 5), at(0, 5)), isEmpty);
    expect(await cellsFor(book, at(0, 9), at(0, 4)), isEmpty);
  });

  test('书没实现 CellBook 时返回空 —— 宁可退回整笔平移，也不给近似字格', () async {
    final PlainBook plain = PlainBook(book);
    expect(await cellsFor(plain, at(0, 5), at(0, 10)), isEmpty);
  });

  test('lineCountOf 数的是行数，不是格子数', () async {
    final List<CharCell> one = await cellsFor(book, at(3, 2), at(3, 9));
    final List<CharCell> two = await cellsFor(book, at(3, 2), at(4, 9));
    expect(one.length, 7);
    expect(lineCountOf(one), 1);
    expect(lineCountOf(two), 2);
  });
}
