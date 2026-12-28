import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/proto/anchor/anchor.dart';
import 'package:notecraft/proto/fixture/fake_book.dart';
import 'package:notecraft/proto/ink/ink_cells.dart';
import 'package:notecraft/proto/ink/ink_contract.dart';
import 'package:notecraft/proto/ink/ink_freehand.dart';

/// ② 正文自由笔迹（按字格分解）的验收。
///
/// 这一条要兑现的承诺是：**在文字上画的东西，重排之后还贴在同样的字上**。
/// 断言不能是「看起来没跑偏」，只能是「每个点在它那个字格里的相对位置没变」——
/// 那是「贴住同一段文字」的数学定义。
BookLocator at(int block, int off) =>
    BookLocator(chapter: 0, block: block, charOffset: off);

/// 一本书在两种纸张尺寸下的排版。**文字一字不改**，变的只有格子的大小：
/// 这正是「换字号 / 换窗宽」在假书上能造出来的等价情形。
FakeBook compact() => FakeBook();
FakeBook roomy() => FakeBook(pageSize: const Size(840, 1260));

/// 一笔横穿 [a]..[b] 那一行字的手写。
InkStroke slantedStroke(FakeBook book, int block, int from, int to, {int n = 12}) {
  final List<CharCell> cells = <CharCell>[];
  final Rect lineBox = book.lineRects(block ~/ book.linesPerPage)[block % book.linesPerPage];
  final double w = (book.pageSize.width - 56) / book.charsPerLine;
  final double x0 = lineBox.left + from * w;
  final double x1 = lineBox.left + to * w;
  final List<InkPoint> pts = <InkPoint>[
    for (int i = 0; i < n; i++)
      InkPoint(
        x: x0 + (x1 - x0) * i / (n - 1),
        y: lineBox.center.dy,
        pressure: 0.5,
        t: i * 8,
      ),
  ];
  cells.clear();
  return InkStroke(
    id: 's1',
    pageId: 'fake:0',
    brush: Brushes.pen,
    points: pts,
    createdAt: 1,
  );
}

/// 一个点在第 [ci] 格里的相对位置。用来验「重排之后相对位置没变」。
({double u, double v}) relOf(Offset p, List<CharCell> cells, int ci) {
  final CharCell c = cells[ci];
  return (
    u: (p.dx - c.rect.left) / c.rect.width,
    v: (p.dy - c.lineBox.top) / c.lineBox.height,
  );
}

void main() {
  const int block = 3;
  const int from = 5;
  const int to = 10;

  Future<FreehandInk> make(FakeBook book) async {
    final InkStroke s = slantedStroke(book, block, from, to);
    final List<CharCell> cells = await cellsFor(book, at(block, from), at(block, to));
    final TextRangeAnchor anchor = TextRangeAnchor(
      docId: 'd',
      runs: <TextRange>[TextRange(start: at(block, from), end: at(block, to))],
      fingerprint: book.lineAt(block).substring(from, to),
    );
    return FreehandInk.decompose(
      id: 'f1', docId: 'd', pageId: 'fake:0',
      stroke: s, anchor: anchor, cells: cells,
    )!;
  }

  test('分解：cid 落在区间内、横向单调、纵向在行中间', () async {
    final FreehandInk f = await make(compact());
    expect(f.length, 12);
    expect(f.lineCount, 1, reason: '这一笔只压了一行');
    expect(f.points.first.ci, 0);
    expect(f.points.last.ci, 4, reason: '横穿 5 个字，最后一个点在第 5 格');
    // u 是「格内比例」，所以它每到下一个格子就归零重来 —— 单调的是 (ci, u) 这个整体，
    // 不是 u 本身。按 u 单调去断言就会把一个正确的实现判成错的。
    for (int i = 1; i < f.points.length; i++) {
      final CellPoint a = f.points[i - 1];
      final CellPoint b = f.points[i];
      expect(b.ci >= a.ci, isTrue, reason: 'ci 不该回退');
      if (b.ci == a.ci) {
        expect(b.u >= a.u, isTrue, reason: '同一格内从左往右，u 不该回退');
      }
    }
    for (final CellPoint p in f.points) {
      expect(p.v, closeTo(0.5, 0.01), reason: '画在行中间，v 应当是一半');
    }
  });

  test('原地往返：同一排版下投影回原坐标（逐点一致）', () async {
    final FakeBook book = compact();
    final InkStroke s = slantedStroke(book, block, from, to);
    final FreehandInk f = await make(book);
    final List<Offset>? back = await f.project(AnchorContext(book: book));
    expect(back, isNotNull);
    expect(back!.length, s.points.length);
    for (int i = 0; i < back.length; i++) {
      expect(back[i].dx, closeTo(s.points[i].x, 0.001));
      expect(back[i].dy, closeTo(s.points[i].y, 0.001));
    }
  });

  test('★ 换排版后仍贴在同样的字上：每个点的格子内相对位置不变', () async {
    final FreehandInk f = await make(compact());
    final FakeBook wide = roomy();

    final List<Offset>? after = await f.project(AnchorContext(book: wide));
    expect(after, isNotNull);

    final List<CharCell> cellsNow = await cellsFor(wide, at(block, from), at(block, to));
    expect(cellsNow.length, 5);

    for (int i = 0; i < after!.length; i++) {
      final CellPoint was = f.points[i];
      final ({double u, double v}) now = relOf(after[i], cellsNow, was.ci);
      expect(now.u, closeTo(was.u, 1e-9),
          reason: '点 $i 在它那个字格里横向的比例变了 —— 这就是「跑偏」');
      expect(now.v, closeTo(was.v, 1e-9), reason: '点 $i 纵向比例变了');
    }

    // 而且它确实跟着字变大而移动了（否则这个测试证明不了任何事）。
    final List<Offset>? before = await f.project(AnchorContext(book: compact()));
    expect(before, isNotNull);
    expect(after.first.dx, isNot(closeTo(before!.first.dx, 1.0)),
        reason: '纸张宽了一倍，笔迹的横向位置必须跟着变');
  });

  test('字格比落笔时少了（那段文字变短）-> 不画，而不是把点挪到别的字上', () async {
    final FakeBook book = compact();
    final FreehandInk f = await make(book);
    // 把锚缩到一个字的长度：有点找不到自己的格子了。
    final FreehandInk shorter = FreehandInk(
      id: f.id, docId: f.docId, pageId: f.pageId,
      anchor: TextRangeAnchor(
        docId: 'd',
        runs: <TextRange>[TextRange(start: at(block, from), end: at(block, from + 1))],
        fingerprint: book.lineAt(block).substring(from, from + 1),
      ),
      points: f.points, brush: f.brush, createdAt: f.createdAt, lineCount: f.lineCount,
    );
    expect(await shorter.project(AnchorContext(book: book)), isNull);
  });

  test('书不给字格 -> 不画（调用方应退回整笔平移）', () async {
    final FreehandInk f = await make(compact());
    final AnchorContext noCells = AnchorContext(book: _NoCells());
    expect(await f.project(noCells), isNull);
  });

  test('走样提示：行数变了就报 true，没变就报 false', () async {
    final FakeBook book = compact();
    final FreehandInk oneLine = await make(book);
    expect(await oneLine.drifted(AnchorContext(book: book)), isFalse);

    // 同一笔、同一个锚，但记下来的行数是 1，而现在这段文字占 2 行
    // —— 这就是「重排把这段拆成了两行」之后该有的提示。
    final FreehandInk twoLines = FreehandInk(
      id: 'f2', docId: 'd', pageId: 'fake:0',
      anchor: TextRangeAnchor(
        docId: 'd',
        runs: <TextRange>[TextRange(start: at(block, 2), end: at(block + 1, 9))],
        fingerprint: '',
      ),
      points: oneLine.points, brush: oneLine.brush,
      createdAt: 1, lineCount: 1,
    );
    expect(await twoLines.lineCountNow(AnchorContext(book: book)), 2);
    expect(await twoLines.drifted(AnchorContext(book: book)), isTrue);
  });

  test('落盘：只有锚与比例，没有页框坐标；往返一致', () async {
    final FreehandInk f = await make(compact());
    final Map<String, Object?> json = f.toJson();
    final String dump = json.toString();
    expect(dump.contains('anchor'), isFalse);
    expect(dump.contains('rect'), isFalse);
    expect(dump.contains('page'), isTrue, reason: 'page 是粗索引，允许存在');

    final FreehandInk back = FreehandInk.fromJson(json);
    expect(back.anchor.runs.length, 1);
    expect(back.anchor.runs.first.start.block, block);
    expect(back.length, f.length);
    expect(back.lineCount, f.lineCount);
    for (int i = 0; i < f.points.length; i++) {
      expect(back.points[i].ci, f.points[i].ci);
      expect(back.points[i].u, closeTo(f.points[i].u, 1e-12));
      expect(back.points[i].v, closeTo(f.points[i].v, 1e-12));
    }
    expect(back.brush.id, f.brush.id);
  });
}

/// 一本书，什么都不给 —— 模拟「引擎还没实现 CellBook」的今天。
class _NoCells implements LocatableBook {
  @override
  BookLocator? locatorAtPage(int page) => null;

  @override
  Future<BookLocator?> locatorAt(int page, Offset pagePoint) async => null;

  @override
  Future<int> pageOf(BookLocator locator) async => 0;

  @override
  Future<BookSelection?> selectionBetween(BookLocator a, BookLocator b) async => null;

  @override
  BookStyle get style => throw UnimplementedError();

  @override
  Future<void> applyStyle(BookStyle style) async {}

  @override
  int get chapterCount => 1;

  @override
  Future<String> chapterTitle(int chapter) async => 'x';
}
