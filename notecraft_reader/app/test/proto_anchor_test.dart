// 锚定层单测（口径见 design/DECISIONS-anchor-v1.md §G）。
//
// 这里自带一个内存假书（本文件内部，不依赖 lib/proto/fixture）：每页固定 3 行、
// 每行 10 个字，行框 x 从 40 起、行高 10。也就是说**页内文字横向只占 x∈[40,120)**，
// 页框 420 宽、630 高（PageSize.ebook）。
//
// 为什么不用 lib/proto/fixture/fake_book.dart：那条链有别人在同时改，
// 单测自己带一个小 stub，别人的改动牵连不到这里。

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/proto/anchor/anchor.dart';

/// 一行文字在页内的排版结果。行宽 = 字数 × 8。
class FakeLine {
  const FakeLine(this.page, this.startChar, this.text, this.top);

  final int page;
  final int startChar;
  final String text;
  final double top;

  double get left => 40;
  double get width => text.length * 8.0;
  double get bottom => top + 10;
  ui.Rect get rect => ui.Rect.fromLTWH(left, top, width, 10);
}

/// 20 行的内存假书：页 = 块（PDF 的映射，见 book_locator.dart 顶部注释）。
class FakeBook implements LocatableBook {
  FakeBook(this.pages);

  /// 每页的整页文字。空串表示这一页不存在。
  final List<String> pages;

  static const double lineHeight = 10;
  static const double firstLineTop = 40;
  static const double charWidth = 8;

  final Map<int, List<FakeLine>> _lines = <int, List<FakeLine>>{};

  List<FakeLine> linesOf(int page) {
    final List<FakeLine>? cached = _lines[page];
    if (cached != null) return cached;
    final String text = (page < 0 || page >= pages.length) ? '' : pages[page];
    final List<FakeLine> out = <FakeLine>[];
    for (int i = 0; i < text.length; i += 10) {
      final int end = (i + 10 < text.length) ? i + 10 : text.length;
      out.add(FakeLine(page, i, text.substring(i, end),
          firstLineTop + (i ~/ 10) * lineHeight));
    }
    _lines[page] = out;
    return out;
  }

  static BookLocator _at(int page, int offset) =>
      BookLocator(chapter: 0, block: page, charOffset: offset);

  @override
  BookLocator? locatorAtPage(int page) =>
      (page < 0 || page >= pages.length || pages[page].isEmpty)
          ? null
          : _at(page, 0);

  @override
  Future<BookLocator?> locatorAt(int page, ui.Offset pagePoint) async {
    final List<FakeLine> lines = linesOf(page);
    if (lines.isEmpty) return null;
    for (final FakeLine line in lines) {
      if (pagePoint.dy >= line.top && pagePoint.dy < line.bottom) {
        int ci = ((pagePoint.dx - line.left) / charWidth).floor();
        if (ci < 0) ci = 0;
        if (ci > line.text.length) ci = line.text.length;
        return _at(page, line.startChar + ci);
      }
    }
    return _at(page, 0);
  }

  @override
  Future<int> pageOf(BookLocator locator) async =>
      (locator.block >= 0 && locator.block < pages.length) ? locator.block : -1;

  @override
  Future<BookSelection?> selectionBetween(BookLocator a, BookLocator b) async {
    BookLocator s = a;
    BookLocator e = b;
    if (s > e) {
      final BookLocator t = s;
      s = e;
      e = t;
    }
    if (s.block < 0 || s.block >= pages.length) return null;
    if (s.charOffset < 0 ||
        s.charOffset > pages[s.block].length ||
        e.charOffset < 0) {
      return null;
    }

    final List<SelectionQuad> quads = <SelectionQuad>[];
    final StringBuffer text = StringBuffer();
    for (int p = s.block; p <= e.block; p++) {
      if (p < 0 || p >= pages.length || pages[p].isEmpty) return null;
      if (p > s.block) text.write('\n');
      final String body = pages[p];
      final int from = (p == s.block) ? s.charOffset : 0;
      int to = (p == e.block) ? e.charOffset : body.length;
      if (to > body.length) to = body.length;
      if (from > to) return null;
      text.write(body.substring(from, to));
      for (final FakeLine line in linesOf(p)) {
        final int lineEnd = line.startChar + line.text.length;
        if (lineEnd <= from || line.startChar >= to) continue;
        final int cutStart = from > line.startChar ? from : line.startChar;
        final int cutEnd = to < lineEnd ? to : lineEnd;
        quads.add(SelectionQuad(
          page: p,
          rect: ui.Rect.fromLTWH(
            line.left + (cutStart - line.startChar) * charWidth,
            line.top,
            (cutEnd - cutStart) * charWidth,
            lineHeight,
          ),
        ));
      }
    }
    if (quads.isEmpty) return null;
    return BookSelection(start: s, end: e, text: text.toString(), quads: quads);
  }

  @override
  BookStyle get style => const BookStyle(
        paper: PageSize.ebook,
        bodySize: 12,
        lineHeight: 1.5,
        background: Color(0xFFFFFFFF),
        text: Color(0xFF000000),
        muted: Color(0xFF999999),
        link: Color(0xFF0000FF),
        codeBackground: Color(0xFFEEEEEE),
        rule: Color(0xFFCCCCCC),
        quoteBar: Color(0xFF888888),
      );

  @override
  Future<void> applyStyle(BookStyle style) async {}

  @override
  int get chapterCount => 1;

  @override
  Future<String> chapterTitle(int chapter) async => '第 1 章';
}

/// 假书的版面：3 页（= 3 块），每页 20 个字 → 每页正好 2 行。
FakeBook makeBook() => FakeBook(<String>[
      'The quick brown fox.', // 0..9 = 'The quick ', 10..19 = 'brown fox.'
      'Jumps over the lazy', // 0..9 = 'Jumps over', 10..19 = ' the lazy '
      'g dog. clean text e', // 0..9 = 'g dog. cle', 10..19 = 'an text e '
    ]);

BookLocator L(int block, int offset) =>
    BookLocator(chapter: 0, block: block, charOffset: offset);

const double eps = 1.0e-9;

bool near(double a, double b) => (a - b).abs() < 1.0e-6;

bool sameRect(ui.Rect a, ui.Rect b) =>
    near(a.left, b.left) &&
    near(a.top, b.top) &&
    near(a.width, b.width) &&
    near(a.height, b.height);

String dumpRects(Map<int, List<ui.Rect>> m) => m.entries
    .map((MapEntry<int, List<ui.Rect>> e) =>
        'p${e.key}: ${e.value.map((ui.Rect r) => r.toString()).join('|')}')
    .join(' ');

void main() {
  final FakeBook book = makeBook();
  const ui.Size frame = ui.Size(420, 630); // = PageSize.ebook（§D1）
  final AnchorContext ctx0 = AnchorContext(book: book);
  AnchorContext rot(int r) => AnchorContext(book: book, rotation: r);

  test('① 同一排版下 resolve 两次逐像素一致，且位置就是 (u,v)×页框', () async {
    const PageAnchor pa = PageAnchor(
      docId: 'd',
      page: 1,
      u: 0.25,
      v: 0.75,
      pageW: 400,
      pageH: 800,
      rotation: 0,
    );
    final Map<int, List<ui.Rect>> r1 = await pa.resolve(ctx0);
    final Map<int, List<ui.Rect>> r2 = await pa.resolve(ctx0);
    expect(r1.keys.toList(), <int>[1]);
    expect(r1[1]!.length, 1);
    expect(sameRect(r1[1]![0], r2[1]![0]), isTrue,
        reason: '${dumpRects(r1)} vs ${dumpRects(r2)}');
    expect(near(r1[1]![0].left, 0.25 * frame.width), isTrue,
        reason: r1[1]![0].toString());
    expect(near(r1[1]![0].top, 0.75 * frame.height), isTrue,
        reason: r1[1]![0].toString());
    expect(r1[1]![0].width * r1[1]![0].height, 0, reason: '页锚是一个点，没有面积');
    expect(await pa.verify(ctx0), AnchorState.exact);

    final TextRangeAnchor ta = TextRangeAnchor(
      docId: 'd',
      runs: <TextRange>[TextRange(start: L(0, 0), end: L(0, 9))],
      fingerprint: 'The quick',
    );
    final Map<int, List<ui.Rect>> t1 = await ta.resolve(ctx0);
    final Map<int, List<ui.Rect>> t2 = await ta.resolve(ctx0);
    expect(t1[0]!.length, 1);
    expect(sameRect(t1[0]![0], t2[0]![0]), isTrue,
        reason: '${dumpRects(t1)} vs ${dumpRects(t2)}');
    expect(near(t1[0]![0].width, 9 * FakeBook.charWidth), isTrue,
        reason: dumpRects(t1));
    expect(await ta.verify(ctx0), AnchorState.exact);
  });

  test('② 旋转不变性：0/90/180/270 反变换回内容空间 === 落笔时的 (u,v)', () async {
    const double u = 0.25;
    const double v = 0.75;
    const PageAnchor pa = PageAnchor(
      docId: 'd',
      page: 1,
      u: u,
      v: v,
      pageW: 400,
      pageH: 800,
      rotation: 0,
    );
    for (final int r in <int>[0, 90, 180, 270]) {
      final Map<int, List<ui.Rect>> res = await pa.resolve(rot(r));
      expect(res.keys.toList(), <int>[1], reason: 'rot=$r');
      expect(res[1]!.length, 1);
      final ui.Rect p = res[1]![0];
      expect(p.width * p.height, 0, reason: 'rot=$r');

      // 把屏幕上的解析结果反变换回内容空间，必须等于落笔时的 (u,v)。
      final ui.Offset rel = pa.normalizedOf(
        ui.Offset(p.left, p.top),
        frame,
        rotationOverride: r,
      );
      expect(near(rel.dx, u), isTrue,
          reason: 'rot=$r u: ${rel.dx.toStringAsFixed(6)}');
      expect(near(rel.dy, v), isTrue,
          reason: 'rot=$r v: ${rel.dy.toStringAsFixed(6)}');

      // 页面自己的尺寸缩放（pageW/H ≠ 页框）也要被吃掉：归一化后与页框无关。
      expect(await pa.verify(rot(r)), AnchorState.exact);
    }
  });

  test('②b 旋转纯函数：90/180/270 的 (u,v) 变换与 §B1 一致，360 ≡ 0', () async {
    const PageAnchor pa = PageAnchor(
      docId: 'd',
      page: 1,
      u: 0.4,
      v: 0.3,
      pageW: 300,
      pageH: 500,
      rotation: 0,
    );
    final ui.Offset p0 = pa.pointIn(frame, rotationOverride: 0);
    expect(near(p0.dx, frame.width * 0.4), isTrue);
    expect(near(p0.dy, frame.height * 0.3), isTrue);

    // 90°：屏幕 x 来自内容 v 的翻转（右边缘），屏幕 y 来自内容 u。
    final ui.Offset p90 = pa.pointIn(frame, rotationOverride: 90);
    expect(near(p90.dx, frame.width * (1 - 0.3)), isTrue, reason: p90.toString());
    expect(near(p90.dy, frame.height * 0.4), isTrue, reason: p90.toString());

    final ui.Offset p180 = pa.pointIn(frame, rotationOverride: 180);
    expect(near(p180.dx, frame.width * (1 - 0.4)), isTrue);
    expect(near(p180.dy, frame.height * (1 - 0.3)), isTrue);

    final ui.Offset p270 = pa.pointIn(frame, rotationOverride: 270);
    expect(near(p270.dx, frame.width * 0.3), isTrue, reason: p270.toString());
    expect(near(p270.dy, frame.height * (1 - 0.4)), isTrue, reason: p270.toString());

    final ui.Offset p360 = pa.pointIn(frame, rotationOverride: 360);
    expect(near(p360.dx, p0.dx) && near(p360.dy, p0.dy), isTrue);

    // 正反变换往返恒等（四个角都试）。
    for (final int r in <int>[0, 90, 180, 270]) {
      for (final double u in <double>[0, 0.37, 1]) {
        for (final double v in <double>[0, 0.61, 1]) {
          final PageAnchor q = PageAnchor(
            docId: 'd',
            page: 1,
            u: u,
            v: v,
            pageW: 300,
            pageH: 500,
            rotation: 0,
          );
          final ui.Offset back = q.normalizedOf(q.pointIn(frame, rotationOverride: r),
              frame, rotationOverride: r);
          expect(near(back.dx, u) && near(back.dy, v), isTrue,
              reason: 'rot=$r (${u.toStringAsFixed(2)},${v.toStringAsFixed(2)}) → ('
                  '${back.dx.toStringAsFixed(4)},${back.dy.toStringAsFixed(4)})');
        }
      }
    }
  });

  test('③ 多段不连续：3 hunk → 3 组各自独立，没有跨越空隙的矩形', () async {
    // page0 两行：'The quick '(0..9) → x[40,120)，'brown fox.'(10..19) → x[40,112)。
    // page1 首行 'Jumps over' → x[40,120)。
    // 三个 run 故意包含**同一页的上下两行**：并框会把两行之间的空白也涂上色，
    // 所以「同一页出两个矩形」才是「绝不并框」被真正测到的形态。
    final TextRangeAnchor a = TextRangeAnchor(
      docId: 'd',
      runs: <TextRange>[
        TextRange(start: L(0, 0), end: L(0, 10)), // 'The quick '  → p0 x[40,120)
        TextRange(start: L(0, 10), end: L(0, 20)), // 'brown fox.'  → p0 第二行整行
        TextRange(start: L(1, 0), end: L(1, 4)), //  'Jump'        → p1 x[40,72)
      ],
      fingerprint: TextRangeAnchor.fingerprintOf(
          <String>['The quick ', 'brown fox.', 'Jump']),
    );
    final Map<int, List<ui.Rect>> res = await a.resolve(ctx0);
    expect(res.length, 2, reason: dumpRects(res));
    expect(res[0]!.length, 2, reason: '同一页两段必须各自成框: ${dumpRects(res)}');
    expect(res[1]!.length, 1, reason: dumpRects(res));
    expect(await a.verify(ctx0), AnchorState.exact);

    final ui.Rect first = res[0]![0];
    final ui.Rect second = res[0]![1];
    expect(near(first.left, 40) && near(first.width, 10 * FakeBook.charWidth), isTrue,
        reason: dumpRects(res));
    expect(near(second.left, 40) &&
            near(second.width, 10 * FakeBook.charWidth), isTrue,
        reason: dumpRects(res));
    expect(near(res[1]![0].left, 40) &&
            near(res[1]![0].width, 4 * FakeBook.charWidth), isTrue,
        reason: dumpRects(res));

    // 两段之间的空隙：'quick' 右端 x=120 到第二行行首 x=40 之间的空白区（y∈[40,60)），
    // 没有被任何 run 选中，任何矩形都不许碰它。
    const ui.Rect gap = ui.Rect.fromLTWH(125, 40, 5, 25);
    for (final ui.Rect r in res[0]!) {
      expect(r.overlaps(gap), isFalse, reason: '有矩形跨进了没选中的空隙: $r');
    }
    expect(first.overlaps(second), isFalse, reason: dumpRects(res));
    // 并框的反证：两段外接矩形横跨 x[40,120)、y[40,60)，把两行之间的空白全涂上。
    // 它不是任何一段真实的选区，所以「只出这两段、出不了它」正是 §E3-1 的要求。
    final ui.Rect merged = first.expandToInclude(second);
    expect(near(merged.width, 10 * FakeBook.charWidth), isTrue);
    expect(near(merged.height, 2 * FakeBook.lineHeight), isTrue);
    expect(sameRect(merged, first), isFalse);
    expect(sameRect(merged, second), isFalse);
    // 两行之间的空白（y∈[45,50)）：只有并框会盖这里。
    const ui.Rect lineGap = ui.Rect.fromLTWH(0, 45, 420, 5);
    expect(merged.overlaps(lineGap), isTrue,
        reason: '并框会把两行之间的空白也涂上色');
  });

  test('④ 部分丢失：中间 run 越界 → verify approximate，resolve 只出 2 组', () async {
    const BookLocator bad = BookLocator(chapter: 0, block: 5, charOffset: 0);
    final TextRangeAnchor a = TextRangeAnchor(
      docId: 'd',
      runs: <TextRange>[
        TextRange(start: L(0, 0), end: L(0, 10)),
        TextRange(start: bad, end: bad.copyWith(charOffset: 4)),
        TextRange(start: L(0, 15), end: L(0, 19)),
      ],
      fingerprint: TextRangeAnchor.fingerprintOf(
          <String>['The quick ', 'ghost', ' fox']),
    );
    final Map<int, List<ui.Rect>> res = await a.resolve(ctx0);
    expect(res.length, 1, reason: dumpRects(res));
    expect(res[0]!.length, 2, reason: '丢掉的那段不该出框: ${dumpRects(res)}');
    expect(await a.verify(ctx0), AnchorState.approximate);

    final List<String> texts = await a.textsOf(ctx0);
    expect(texts.length, 3);
    expect(texts[1], '');
    expect(texts[0], 'The quick ');
    expect(texts[2], ' fox');

    // 丢掉的那一段不该留下任何痕迹（未定位列表靠这个）。
    for (final ui.Rect r in res[0]!) {
      expect(r.width, greaterThan(0));
    }
  });

  test('④b 三段全丢 → missing，resolve 为空', () async {
    TextRange bad(int b) => TextRange(
          start: BookLocator(chapter: 0, block: b, charOffset: 0),
          end: BookLocator(chapter: 0, block: b, charOffset: 4),
        );
    final TextRangeAnchor a = TextRangeAnchor(
      docId: 'd',
      runs: <TextRange>[bad(9), bad(8)],
      fingerprint: 'ghostghost',
    );
    expect(await a.resolve(ctx0), isEmpty);
    expect(await a.verify(ctx0), AnchorState.missing);
  });

  test('⑤ 页边锚不入侵文字区：矩形与任一行文字框无交集', () async {
    final MarginAnchor left = MarginAnchor(
      docId: 'd',
      locator: L(1, 0),
      anchorText: 'Jumps over the lazy',
      side: 'left',
      dx: 40,
      dy: 0,
    );
    final Map<int, List<ui.Rect>> res = await left.resolve(ctx0);
    expect(res.length, 1, reason: dumpRects(res));
    expect(res[1]!.length, 1, reason: dumpRects(res));
    final ui.Rect rect = res[1]![0];
    expect(rect.right <= 0, isTrue, reason: '左边注没有指向页框外: $rect');
    expect(await left.verify(ctx0), AnchorState.exact);

    final MarginAnchor right = MarginAnchor(
      docId: 'd',
      locator: L(1, 0),
      anchorText: 'Jumps over the lazy',
      side: 'right',
      dx: 12,
      dy: 0,
    );
    final ui.Rect rr = (await right.resolve(ctx0))[1]![0];
    expect(rr.left >= frame.width, isTrue, reason: '右边注没有指向页框外: $rr');

    // 关键不变式：解析出来的矩形与**任一行文字框**都不相交（换哪一本假书都成立，
    // 因为 x 由页框边缘 + dx 决定，跟书的排版无关）。
    for (final MarginAnchor anchor in <MarginAnchor>[left, right]) {
      final Map<int, List<ui.Rect>> out = await anchor.resolve(ctx0);
      for (final MapEntry<int, List<ui.Rect>> e in out.entries) {
        for (final FakeLine line in book.linesOf(e.key)) {
          for (final ui.Rect r in e.value) {
            expect(r.overlaps(line.rect), isFalse,
                reason: '边注撞进文字行: $r ∩ ${line.rect}');
          }
        }
      }
    }

    // 同一段文字空了 → 段落没了才 missing。
    final MarginAnchor gone = MarginAnchor(
      docId: 'd',
      locator: L(9, 0),
      anchorText: 'Jumps over the lazy',
      side: 'left',
      dx: 40,
      dy: 0,
    );
    expect(await gone.verify(ctx0), AnchorState.missing);
    expect(await gone.resolve(ctx0), isEmpty);
  });

  test('⑥ PairAnchor 跨区（一端在文字区、一端在页边）→ 外接矩形', () async {
    final TextRangeAnchor inside = TextRangeAnchor(
      docId: 'd',
      runs: <TextRange>[TextRange(start: L(1, 0), end: L(1, 10))],
      fingerprint: 'Jumps over',
    );
    final MarginAnchor outside = MarginAnchor(
      docId: 'd',
      locator: L(1, 0),
      anchorText: 'Jumps over the lazy',
      side: 'left',
      dx: 40,
      dy: 0,
    );
    final PairAnchor pair = PairAnchor(a: inside, b: outside);
    final Map<int, List<ui.Rect>> res = await pair.resolve(ctx0);
    expect(res.length, 1, reason: dumpRects(res));
    expect(res[1]!.length, 1, reason: '同页两端点必须并成一个外接矩形: ${dumpRects(res)}');
    final ui.Rect box = res[1]![0];
    expect(near(box.left, -42), isTrue, reason: dumpRects(res));
    expect(near(box.top, FakeBook.firstLineTop), isTrue, reason: dumpRects(res));
    expect(near(box.right, 40 + 10 * FakeBook.charWidth), isTrue, reason: dumpRects(res));
    expect(await pair.verify(ctx0), AnchorState.exact);
    expect(pair.docId, 'd');
  });

  test('⑥b PairAnchor 跨页 → 每页一个外接矩形，不跨页并框', () async {
    final PairAnchor pair = PairAnchor(
      a: TextRangeAnchor(
        docId: 'd',
        runs: <TextRange>[TextRange(start: L(0, 0), end: L(0, 9))],
        fingerprint: 'The quick',
      ),
      b: TextRangeAnchor(
        docId: 'd',
        runs: <TextRange>[TextRange(start: L(2, 0), end: L(2, 9))],
        fingerprint: 'g dog. cle',
      ),
    );
    final Map<int, List<ui.Rect>> res = await pair.resolve(ctx0);
    expect(res.length, 2, reason: dumpRects(res));
    expect(res[0]!.length, 1, reason: dumpRects(res));
    expect(res[2]!.length, 1, reason: dumpRects(res));
    expect(res.containsKey(1), isFalse, reason: dumpRects(res));
  });

  test('⑥c PairAnchor 任一子锚 missing → 整体 missing，resolve 为空', () async {
    const PairAnchor pair = PairAnchor(
      a: PageAnchor(
        docId: 'd',
        page: 1,
        u: 0.5,
        v: 0.5,
        pageW: 400,
        pageH: 800,
        rotation: 0,
      ),
      b: PageAnchor(
        docId: 'd',
        page: 99,
        u: 0.5,
        v: 0.5,
        pageW: 400,
        pageH: 800,
        rotation: 0,
      ),
    );
    expect(await pair.verify(ctx0), AnchorState.missing);
    expect(await pair.resolve(ctx0), isEmpty);

    const PageAnchor gone = PageAnchor(
      docId: 'd',
      page: 99,
      u: 0.5,
      v: 0.5,
      pageW: 400,
      pageH: 800,
      rotation: 0,
    );
    expect(await gone.verify(ctx0), AnchorState.missing);
    expect(await gone.resolve(ctx0), isEmpty);
    expect(await gone.verify(AnchorContext(book: book, rotation: 90)),
        AnchorState.missing);
    expect(book.style.paper, PageSize.ebook);
  });

  test('④c 兼容 §C2 的字面形态：无分隔符的指纹，全中仍判 exact', () async {
    const TextRangeAnchor plain = TextRangeAnchor(
      docId: 'd',
      runs: <TextRange>[
        TextRange(start: BookLocator(chapter: 0, block: 0, charOffset: 0),
            end: BookLocator(chapter: 0, block: 0, charOffset: 10)),
        TextRange(start: BookLocator(chapter: 0, block: 1, charOffset: 0),
            end: BookLocator(chapter: 0, block: 1, charOffset: 4)),
      ],
      fingerprint: 'The quick Jump', // 直接拼接，没有分隔符
    );
    expect(await plain.resolve(ctx0), isNotEmpty);
    expect(await plain.verify(ctx0), AnchorState.exact);

    // 拼接文本对不上（少一个字）→ 判不出来，落到 missing 而不是硬猜 approximate。
    final TextRangeAnchor broken = TextRangeAnchor(
      docId: 'd',
      runs: plain.runs,
      fingerprint: 'The quick Jum',
    );
    expect(await broken.verify(ctx0), AnchorState.missing);

    // 带分隔符的形态才能判出中间一段丢：这正是选它做默认的理由。
    final TextRangeAnchor split = TextRangeAnchor(
      docId: 'd',
      runs: plain.runs,
      fingerprint: TextRangeAnchor.fingerprintOf(<String>['The quick ', 'Jump']),
    );
    expect(await split.verify(ctx0), AnchorState.exact);
  });
  test('⑦ 锚里没有屏幕坐标 / 派生几何：只有 LocatableBook 能回答「在哪」', () async {
    const PageAnchor pa = PageAnchor(
      docId: 'd',
      page: 0,
      u: 0.1,
      v: 0.2,
      pageW: 400,
      pageH: 800,
      rotation: 0,
    );
    // 同一份锚，换页框尺寸 → 解析结果跟着页框走，锚本身一字未改。
    final Map<int, List<ui.Rect>> a = await pa.resolve(ctx0);
    final AnchorContext doubled = AnchorContext(
      book: book,
      pageFrame: ui.Size(frame.width * 2, frame.height * 2),
    );
    final Map<int, List<ui.Rect>> b = await pa.resolve(doubled);
    // 锚一字未改，换页框就换个位置：这是「几何现算」最直接的证据。
    expect(near(b[0]![0].left, a[0]![0].left * 2), isTrue,
        reason: '${dumpRects(a)} vs ${dumpRects(b)}');
    expect(near(b[0]![0].top, a[0]![0].top * 2), isTrue,
        reason: '${dumpRects(a)} vs ${dumpRects(b)}');

    // 锚不带任何矩形字段：几何只在 resolve 的返回值里出现。
    final TextRangeAnchor ta = TextRangeAnchor(
      docId: 'd',
      runs: <TextRange>[TextRange(start: L(0, 0), end: L(0, 9))],
      fingerprint: 'The quick',
    );
    final Map<int, List<ui.Rect>> clipped =
        await ta.resolveClippedToFrame(ctx0);
    expect(clipped[0]!.length, 1);
    expect(near(clipped[0]![0].right, 40 + 9 * FakeBook.charWidth), isTrue,
        reason: dumpRects(clipped));
  });
}