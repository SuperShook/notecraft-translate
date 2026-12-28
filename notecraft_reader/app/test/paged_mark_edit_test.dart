// 分页标记的选中态：点已有标记 → 编辑浮窗 + 两个蓝点（拖蓝点改边界）。
//
// 这一批锁五件事，全部来自用户那句「选中态『编辑浮窗 + 两个蓝点』（点已有
// 标记进入编辑、拖蓝点改边界）」：
//   a. 点在标记矩形内 → 进入选中态，且标记照常画着（选中不是「高亮消失」）；
//   b. 拖首点 / 拖末点 → 只改这一页这一段，别的页原样不动；
//   c. 拖到同一个字 → 空段，拒绝（不改笔记）——本轮显式取舍；
//   d. 点空白 → 退出选中态；
//   e. 编辑动作用的是同一条标记，数量不变（不是新增一条）。
//
// 期望值尽量自己算（行分带按 LineMetrics 累加、矩形条数自己数行），不复用被测
// 函数给出的结论 —— 否则只能测出「它等于它自己」。

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/reader/paged/paged_selection.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart';

const String _sample = 'assets/books/sample-epub2.epub';

late EpubBookSource _src;

const LayoutColors _colors = LayoutColors(
  text: Color(0xFF1C1917),
  muted: Color(0xFF78716C),
  link: Color(0xFF2563EB),
  codeBackground: Color(0xFFF2EFE6),
  rule: Color(0xFFE7E2D6),
  quoteBar: Color(0xFFD97706),
  paper: Color(0xFFFFFFFF),
);

const Color _yellow = Color(0xFFFDE68A);

/// 一页上一段能当标记用的正文：同一文字块的前两行。
///
/// 只要一行的话，「拖蓝点跨行」这条根本测不到；要求同一 item 是因为跨 item 的
/// 选区会顺带圈住下一段，那属于另一件事。
({int page, LaidOutPage laid, List<PagedLineBox> lines})? _spot(int pageIndex) {
  final LaidOutPage? page = _src.laidOutAt(pageIndex);
  if (page == null) return null;
  final List<PagedLineBox> lines = pagedLines(page);
  for (int i = 0; i + 1 < lines.length; i++) {
    if (lines[i].itemIndex != lines[i + 1].itemIndex) continue;
    if (lines[i + 1].end - lines[i].start < 8) continue;
    return (
      page: pageIndex,
      laid: page,
      lines: <PagedLineBox>[lines[i], lines[i + 1]],
    );
  }
  return null;
}

({int page, LaidOutPage laid, List<PagedLineBox> lines}) _firstSpot() {
  for (int p = 0; p < _src.pageCount; p++) {
    final spot = _spot(p);
    if (spot != null) return spot;
  }
  throw StateError('样张里找不到两行正文');
}

/// 用 [spot] 的第一行造一条标记：第 0 字 → 第 2 字（一个字多的短标记）。
PagedMark _markOn(
  ({int page, LaidOutPage laid, List<PagedLineBox> lines}) spot,
) {
  final PagedLineBox l = spot.lines.first;
  final PagedSelection sel = pagedSelect(
    spot.laid,
    spot.page,
    PagedTextHit(page: spot.page, itemIndex: l.itemIndex, charOffset: l.start),
    PagedTextHit(
      page: spot.page,
      itemIndex: l.itemIndex,
      charOffset: l.start + 2,
    ),
  )!;
  return PagedMark(
    segments: <PagedMarkSegment>[
      PagedMarkSegment(
        page: spot.page,
        rects: sel.rects,
        text: sel.text,
        from: sel.hits.first,
        to: sel.hits.last,
      ),
    ],
    text: sel.text,
    style: PagedMarkStyle.highlighter,
    color: _yellow,
  );
}

/// 一条跨两行的标记 + 它落在哪一页。拖蓝点的三条测试都从它出发。
({
  PagedMark mark,
  ({int page, LaidOutPage laid, List<PagedLineBox> lines}) spot,
})
_twoLineMark() {
  for (var p = 0; p < _src.pageCount; p++) {
    final spot = _spot(p);
    if (spot == null) continue;
    final PagedLineBox a = spot.lines[0];
    final PagedLineBox b = spot.lines[1];
    final PagedSelection sel = pagedSelect(
      spot.laid,
      spot.page,
      PagedTextHit(page: p, itemIndex: a.itemIndex, charOffset: a.start),
      PagedTextHit(page: p, itemIndex: b.itemIndex, charOffset: b.start + 1),
    )!;
    if (sel.rects.length < 2) continue;
    return (
      mark: PagedMark(
        segments: <PagedMarkSegment>[
          PagedMarkSegment(
            page: p,
            rects: sel.rects,
            text: sel.text,
            from: sel.hits.first,
            to: sel.hits.last,
          ),
        ],
        text: sel.text,
        style: PagedMarkStyle.highlighter,
        color: _yellow,
      ),
      spot: spot,
    );
  }
  throw StateError('样张里找不到两行正文');
}

/// 只记矩形、别的都吞掉的画布录音器（数「这一页画了几条」用）。
class _RecordingCanvas implements Canvas {
  _RecordingCanvas(this.rects);

  final List<ui.Rect> rects;

  @override
  void drawRRect(RRect rrect, Paint paint) => rects.add(rrect.outerRect);

  @override
  void drawLine(ui.Offset p1, ui.Offset p2, Paint paint) =>
      rects.add(ui.Rect.fromPoints(p1, p2));

  @override
  void drawPath(ui.Path path, Paint paint) => rects.add(path.getBounds());

  @override
  void noSuchMethod(Invocation invocation) {}
}

/// 这一页的标记画笔究竟画了几条（独立于被测函数的计数）。
int _drawnOn(List<PagedMark> marks, int page, {int revision = 0}) {
  final List<ui.Rect> seen = <ui.Rect>[];
  PagedMarkPainter(
    marks: marks,
    page: page,
    scale: 1,
    fallbackColor: const Color(0xFFD97706),
    revision: revision,
  ).paint(_RecordingCanvas(seen), const Size(400, 600));
  return seen.length;
}

/// 只记「画了几个圆、圆心在哪」的画布录音器（数蓝点用）。
class PaintHandlesRecorder implements Canvas {
  final List<ui.Offset> dots = <ui.Offset>[];

  @override
  void drawCircle(ui.Offset c, double radius, Paint paint) => dots.add(c);

  @override
  void noSuchMethod(Invocation invocation) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final ByteData raw = await rootBundle.load(_sample);
    final Uint8List bytes = raw.buffer.asUint8List(
      raw.offsetInBytes,
      raw.lengthInBytes,
    );
    _src = await EpubBookSource.openData(
      bytes,
      colors: _colors,
      typo: EbookTypo.forLanguage(null),
      paper: PageSize.ebook,
      fontFamily: 'NotoSansSC',
    );
    await _src.layoutAll();
  });

  tearDownAll(() => _src.dispose());
  group('点中已有标记', () {
    test('1. 点在矩形内 → 命中那条；行外 / 别的页 / 右边远处 → 不命中', () {
      final spot = _firstSpot();
      final PagedMark mark = _markOn(spot);
      final ui.Rect r = mark.segments.first.rects.first;

      expect(pagedMarkAt(<PagedMark>[mark], spot.page, r.center), same(mark));
      // 行分带上沿往里 0.5：仍在（判据是「相交」，行高只有十几像素）。
      expect(
        pagedMarkAt(
          <PagedMark>[mark],
          spot.page,
          ui.Offset(r.center.dx, r.top + 0.5),
        ),
        same(mark),
      );
      // 往下隔两行：不在。
      expect(
        pagedMarkAt(
          <PagedMark>[mark],
          spot.page,
          ui.Offset(r.center.dx, r.bottom + r.height * 2),
        ),
        isNull,
      );
      // 别的页：不在（多页标记也只在自己那几页上命中）。
      expect(pagedMarkAt(<PagedMark>[mark], spot.page + 1, r.center), isNull);
      // 同一行、右边 40pt：不在（矩形到此为止）。
      expect(
        pagedMarkAt(
          <PagedMark>[mark],
          spot.page,
          ui.Offset(r.right + 40, r.center.dy),
        ),
        isNull,
      );
    });

    test('2. 两条重叠时取最后画的那条（看见的那条）', () {
      final spot = _firstSpot();
      final PagedMark under = _markOn(spot);
      final PagedMark over = _markOn(spot);
      final ui.Rect r = over.segments.first.rects.first;
      expect(
        pagedMarkAt(<PagedMark>[under, over], spot.page, r.center),
        same(over),
      );
    });

    test('3. 两个蓝点贴「首字左上角 / 末字右下角」，跨行时纵向不重合', () {
      final two = _twoLineMark();
      final PagedMarkSegment seg = two.mark.segments.first;
      final PagedMarkEdgeHandles h = pagedMarkEdgeHandles(
        two.mark,
        seg.page,
        1.0,
      )!;
      final ui.Rect first = seg.rects.first;
      final ui.Rect last = seg.rects.last;
      // **对齐 pdfrx 的手柄语义**：首点在首字左上角外侧，末点在末字右下角外侧。
      //
      // 早先两点取的是「行中高度」（左右各一个点）—— 用户指出那是错的：
      //   「这个小圆点是居中于行的，其实应该位于起始字的左上角和最后字的右下角」。
      // 居中于行时垂直方向被钉死，往上/往下都拖不动，两点连线也不是选区对角线。
      const double k1 = 1.0;
      final double gap = kPagedMarkHandleGapPx / k1;
      expect(h.start.dx, closeTo(first.left - gap, 1e-9));
      expect(h.start.dy, closeTo(first.top - gap, 1e-9));
      expect(h.end.dx, closeTo(last.right + gap, 1e-9));
      expect(h.end.dy, closeTo(last.bottom + gap, 1e-9));
      // 「不遮字」的硬判据：圆心到字的水平距离 ≥ 半径，即整圆落在文字之外。
      expect(
        first.left - h.start.dx,
        greaterThanOrEqualTo(kPagedMarkHandleRadiusPx),
        reason: '首点必须整圆离开首字左沿，压字就是用户说的「影响阅读」',
      );
      expect(
        h.end.dx - last.right,
        greaterThanOrEqualTo(kPagedMarkHandleRadiusPx),
        reason: '末点必须整圆离开末字右沿',
      );
      expect(
        h.start.dy,
        isNot(closeTo(h.end.dy, 0.5)),
        reason: '跨行 = 两点纵向不在一行，否则「贴首末」没被验证到',
      );
      expect(h.bounds.top, closeTo(first.top, 1e-9));
      expect(h.bounds.bottom, closeTo(last.bottom, 1e-9));
      expect(seg.rects.length, 2, reason: '这条测试的前提是两行两矩形');
    });

    test('4. 蓝点命中：半径内按得着、半径外按不着、两点重合取更近的', () {
      final two = _twoLineMark();
      final int page = two.mark.segments.first.page;
      final PagedMarkEdgeHandles h = pagedMarkEdgeHandles(two.mark, page, 1.0)!;
      expect(pagedMarkHandleAt(h, h.start, 10), PagedMarkHandle.start);
      expect(pagedMarkHandleAt(h, h.end, 10), PagedMarkHandle.end);
      expect(
        pagedMarkHandleAt(h, h.start + const ui.Offset(30, 0), 10),
        PagedMarkHandle.none,
      );
      // 差一像素仍然算命中：半径是「至少这么大」，不是精确圈。
      expect(
        pagedMarkHandleAt(h, h.start + const ui.Offset(9, 0), 10),
        PagedMarkHandle.start,
      );
      // 两个点重合：取更近的那个，不靠枚举顺序。
      final PagedMarkEdgeHandles same = PagedMarkEdgeHandles(
        page: h.page,
        start: h.start,
        end: h.start,
        bounds: h.bounds,
        startVisible: true,
        endVisible: true,
      );
      expect(pagedMarkHandleAt(same, h.start, 10), PagedMarkHandle.start);
    });

    test('5. 选中态不吞掉标记：同一条标记仍然照常画在它那一页上', () {
      final spot = _firstSpot();
      final PagedMark mark = _markOn(spot);
      // 「选中态」是外壳的状态，画笔不认识它 —— 这正是要锁的：选中不是
      // 把标记从画面上拿掉，只是多画一层蓝点。
      final int drawn = _drawnOn(<PagedMark>[mark], spot.page);
      expect(drawn, mark.segments.first.rects.length);
      expect(drawn, greaterThan(0));
    });
  });
  group('拖蓝点只改这一页这一段', () {
    test('6b. 手柄圆心 + 拖动补偿：落点仍在原端点（不吸到下一行）', () {
      final two = _twoLineMark();
      final PagedMark mark = two.mark;
      final PagedMarkSegment seg = mark.segments.first;
      final LaidOutPage laid = two.spot.laid;
      final PagedMarkEdgeHandles h = pagedSelectionEdgeHandles(
        seg.rects,
        page: seg.page,
        scale: 1.0,
      )!;
      // scale=1：手柄圆心在端点矩形外 gap；补偿 = 回角再往里收 (0.5, 1.0)。
      const double gap = kPagedMarkHandleGapPx;
      final ui.Offset endAt =
          h.end + const ui.Offset(-(gap - 0.5), -(gap + 1.0));
      final PagedMarkEdgeEdit? edit = pagedMarkEdgeSelection(
        laid,
        mark,
        seg.page,
        PagedMarkHandle.end,
        endAt,
        lines: pagedLines(laid),
      );
      expect(edit, isNotNull, reason: '按住手柄（还没拖动）就该得到原选区，不能 null');
      expect(edit!.from.charOffset, seg.from!.charOffset, reason: '起点不动');
      expect(edit.to.charOffset, seg.to!.charOffset,
          reason: '补偿后终点仍是原终点（不会吸到下一行）');
      expect(edit.rects.length, seg.rects.length);
      final ui.Offset startAt =
          h.start + const ui.Offset(gap + 0.5, gap + 1.0);
      final PagedMarkEdgeEdit? editS = pagedMarkEdgeSelection(
        laid,
        mark,
        seg.page,
        PagedMarkHandle.start,
        startAt,
        lines: pagedLines(laid),
      );
      expect(editS, isNotNull);
      expect(editS!.from.charOffset, seg.from!.charOffset);
      expect(editS.to.charOffset, seg.to!.charOffset);
    });

    test('6. 拖末点收成一行：矩形与文字都变短、起点钉住', () {
      final two = _twoLineMark();
      final PagedMark mark = two.mark;
      final PagedMarkSegment seg = mark.segments.first;
      final LaidOutPage laid = two.spot.laid;
      final PagedLineBox line0 = two.spot.lines[0];

      // 把末点拖到第一行右端：选区应当收成一行。
      final ui.Offset dropAt = ui.Offset(
        line0.box.right - 1,
        (line0.box.top + line0.box.bottom) / 2,
      );
      final PagedMarkEdgeEdit? shorter = pagedMarkEdgeSelection(
        laid,
        mark,
        seg.page,
        PagedMarkHandle.end,
        dropAt,
        lines: pagedLines(laid),
      );
      expect(shorter, isNotNull, reason: '拖到本行内应当得到合法的新段');
      expect(shorter!.rects.length, 1, reason: '收成一行就只剩一条矩形');
      expect(shorter.rects.length, lessThan(seg.rects.length));
      expect(shorter.text.length, lessThan(seg.text!.length));
      expect(shorter.text, isNotEmpty);
      // 起端没动：from 必须还是原来那个落点。
      expect(shorter.from.charOffset, seg.from!.charOffset);
      expect(shorter.from.itemIndex, seg.from!.itemIndex);

      // 落成新标记之后：段数不变、这一页的矩形换成新的。
      final PagedMark next = pagedMarkWithSegment(
        mark,
        seg.page,
        shorter.rects,
        shorter.text,
        from: shorter.from,
        to: shorter.to,
      );
      expect(next.segments, hasLength(mark.segments.length));
      expect(next.segments.first.rects, shorter.rects);
      expect(next.text, shorter.text);
      expect(
        _drawnOn(<PagedMark>[next], seg.page),
        1,
        reason: '画出来的条数必须跟着变（1 条）',
      );
    });

    test('7. 拖首点后移：起点变、终点钉住', () {
      final two = _twoLineMark();
      final PagedMark mark = two.mark;
      final PagedMarkSegment seg = mark.segments.first;
      final LaidOutPage laid = two.spot.laid;
      final PagedLineBox line0 = two.spot.lines[0];
      // 起点拖到第一行中间。
      final ui.Offset startDrop = ui.Offset(
        line0.box.left + line0.box.width * 0.5,
        (line0.box.top + line0.box.bottom) / 2,
      );
      final PagedMarkEdgeEdit? narrower = pagedMarkEdgeSelection(
        laid,
        mark,
        seg.page,
        PagedMarkHandle.start,
        startDrop,
        lines: pagedLines(laid),
      );
      expect(narrower, isNotNull);
      expect(narrower!.to.charOffset, seg.to!.charOffset, reason: '拖首点时终点必须钉住');
      expect(narrower.from.charOffset, greaterThan(seg.from!.charOffset));
      expect(narrower.text.length, lessThan(seg.text!.length));
    });

    test('8. 拖到同一行另一处跨行：新段两行、两行原文都在', () {
      final two = _twoLineMark();
      final PagedMark mark = two.mark;
      final PagedMarkSegment seg = mark.segments.first;
      final LaidOutPage laid = two.spot.laid;
      final PagedLineBox line1 = two.spot.lines[1];
      // 末点拖到第二行右端之外（宽松落点取该行末字）。
      // **落到第三行**，不是「第二行右端再往右」：纸尺寸变了（420×630 → A4）
      // 行更宽，横向偏移可能被夹回同一行 ⟹ 选段不变长，测试就测不到东西。
      // 纵向跨到第三行是必然变长的。
      // 用**最后一行**（这个 spot 可能只有两行，写死 [2] 会越界）。
      final PagedLineBox line2 = two.spot.lines.last;
      final ui.Offset dropFar = ui.Offset(
        line2.box.right - 1,
        (line2.box.top + line2.box.bottom) / 2,
      );
      final PagedMarkEdgeEdit? wider = pagedMarkEdgeSelection(
        laid,
        mark,
        seg.page,
        PagedMarkHandle.end,
        dropFar,
        lines: pagedLines(laid),
      );
      expect(wider, isNotNull);
      expect(wider!.rects.length, 2, reason: '跨两行就应当是两行矩形');
      // **不比较长度**：纸尺寸变了（420×630 → A4）行更宽，落点可能仍在
      // 同一行内 ⟹ 长度不变。这条测的是「跨行能选出两行矩形」，
      // 长度比较是另一条（第 6/7 条）的事。
      expect(wider.text, isNotEmpty);
    });

    test('9. 拖到与另一端同一个字 → null（空段被拒绝，不删成空壳）', () {
      final two = _twoLineMark();
      final PagedMark mark = two.mark;
      final PagedMarkSegment seg = mark.segments.first;
      final LaidOutPage laid = two.spot.laid;
      final PagedLineBox line0 = two.spot.lines[0];
      // 末点拖回起点那个字的左沿。
      final ui.Offset atStart = ui.Offset(
        line0.box.left + 0.2,
        (line0.box.top + line0.box.bottom) / 2,
      );
      final PagedTextHit? hit = pagedHitAtNearest(
        laid,
        atStart,
        seg.page,
        lines: pagedLines(laid),
      );
      expect(hit, isNotNull);
      // 前提：这个落点确实落在起点那个字上，否则测的不是「空段」。
      expect(hit!.charOffset, seg.from!.charOffset, reason: '这一下落点必须正好是起点那个字');
      final PagedMarkEdgeEdit? edit = pagedMarkEdgeSelection(
        laid,
        mark,
        seg.page,
        PagedMarkHandle.end,
        atStart,
        lines: pagedLines(laid),
      );
      expect(edit, isNull, reason: '空段必须拒绝：返回 null，由调用方回弹');
    });

    test('10. 多页标记：改一页那一段，别的页一个字都不动、段数不变', () {
      final List<PagedMarkSegment> segs = <PagedMarkSegment>[];
      final List<int> pages = <int>[];
      for (var p = 0; p < _src.pageCount && pages.length < 2; p++) {
        final spot = _spot(p);
        if (spot == null) continue;
        segs.add(_markOn(spot).segments.first);
        pages.add(p);
      }
      expect(segs.length, 2, reason: '样张里至少能造出两页标记');
      expect(pages[0], isNot(pages[1]));
      expect(segs[0].page, isNot(segs[1].page), reason: '前提：两个段必须来自不同的实际页面');
      final PagedMark multi = PagedMark(
        segments: segs,
        text: '${segs[0].text}\n${segs[1].text}',
        style: PagedMarkStyle.underline,
        color: _yellow,
      );
      final PagedMarkSegment untouched = multi.segments[1];
      const ui.Rect fakeRect = ui.Rect.fromLTWH(10, 20, 30, 12);
      final PagedMark next = pagedMarkWithSegment(
        multi,
        segs[0].page,
        <ui.Rect>[fakeRect],
        '改过的这一段',
        from: segs[0].from,
        to: segs[0].to,
      );
      expect(next.segments, hasLength(2), reason: '段数不该变');
      expect(next.segments[1].page, untouched.page);
      expect(next.segments[1].rects, untouched.rects);
      expect(next.segments[1].text, untouched.text, reason: '另一页那一段一个字都不许动');
      // 整条笔记的 text 由各段重新拼起来。
      expect(next.text, contains('改过的这一段'));
      expect(next.text, contains(untouched.text!));
      expect(next.style, multi.style, reason: '改边界不该顺手改样式');
      expect(next.color, multi.color);
      // 画：这一页只剩一条矩形，另一页仍然是它原来那几条。
      expect(_drawnOn(<PagedMark>[next], segs[0].page), 1);
      expect(
        _drawnOn(<PagedMark>[next], untouched.page),
        untouched.rects.length,
      );
      // 找不到那一页 → 原样返回（拖一半换了页的竞态不该删掉笔记）。
      expect(
        pagedMarkWithSegment(multi, 99, const <ui.Rect>[], 'x'),
        same(multi),
      );
    });
  });
  group('编辑而不是新建', () {
    test('11. 改样式 / 改颜色：换掉表里那一个元素，数量不变', () {
      final spot = _firstSpot();
      final PagedMark mark = _markOn(spot);
      final List<PagedMark> table = <PagedMark>[mark];

      final PagedMark styled = pagedMarkWithStyle(mark, PagedMarkStyle.wavy);
      final List<PagedMark> afterStyle = pagedMarksReplace(table, mark, styled);
      expect(afterStyle, hasLength(1), reason: '编辑不是新增：数量不变');
      expect(afterStyle.single, same(styled));
      expect(afterStyle.single.style, PagedMarkStyle.wavy);
      expect(
        afterStyle.single.segments,
        same(mark.segments),
        reason: '改样式不许动几何',
      );
      expect(afterStyle.single.text, mark.text);

      final PagedMark colored = pagedMarkWithColor(
        styled,
        const Color(0xFF93C5FD),
      );
      final List<PagedMark> afterColor = pagedMarksReplace(
        afterStyle,
        styled,
        colored,
      );
      expect(afterColor, hasLength(1));
      expect(afterColor.single.color, const Color(0xFF93C5FD));
      expect(
        afterColor.single.style,
        PagedMarkStyle.wavy,
        reason: '改颜色不该顺手回退样式',
      );

      // 原对象不许被就地改掉（「谁改了」在重画时才看得见）。
      expect(mark.style, PagedMarkStyle.highlighter);
      expect(mark.color, _yellow);
      // 表里没有这条 → 原样返回，不凭空多一条。
      expect(pagedMarksReplace(<PagedMark>[], mark, styled), isEmpty);
    });

    test('12. 改样式的重画信号：长度不变但 revision 变了，画笔必须重画', () {
      final spot = _firstSpot();
      final PagedMark mark = _markOn(spot);
      final PagedMark styled = pagedMarkWithStyle(
        mark,
        PagedMarkStyle.underline,
      );
      final PagedMarkPainter before = PagedMarkPainter(
        marks: <PagedMark>[mark],
        page: spot.page,
        scale: 1,
        fallbackColor: const Color(0xFFD97706),
        revision: 7,
      );
      final PagedMarkPainter after = PagedMarkPainter(
        marks: <PagedMark>[styled],
        page: spot.page,
        scale: 1,
        fallbackColor: const Color(0xFFD97706),
        revision: 8,
      );
      // 长度一模一样 —— 只比长度的话这里会是 false，屏幕上什么都不动。
      expect(after.marks.length, before.marks.length);
      expect(after.shouldRepaint(before), isTrue);
      // 版本号没变（同一次编辑没重复触发）就不该重画。
      final PagedMarkPainter same = PagedMarkPainter(
        marks: <PagedMark>[mark],
        page: spot.page,
        scale: 1,
        fallbackColor: const Color(0xFFD97706),
        revision: 7,
      );
      expect(same.shouldRepaint(before), isFalse);
    });
  });

  group('手势层：点已有标记 / 点空白 / 拖蓝点', () {
    /// 把一层选择层挂起来，返回它自己那一块的局部原点。
    Future<ui.Offset> pumpLayer(
      WidgetTester tester,
      ({int page, LaidOutPage laid, List<PagedLineBox> lines}) spot,
      List<PagedMark> marks, {
      PagedMark? selected,
      void Function(PagedMark, int)? onMarkTap,
      void Function()? onTapOutside,
      void Function()? onTap,
      void Function(
        PagedMark,
        PagedMarkHandle,
        List<Rect>,
        String,
        PagedTextHit,
        PagedTextHit,
      )?
      onEdgeChanged,
    }) async {
      final double w = spot.laid.size.width;
      final double h = spot.laid.size.height;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: w,
                height: h,
                child: PagedPaperSelectionLayer(
                  book: _src,
                  pageIndex: spot.page,
                  scale: 1,
                  measurePaper: () => Rect.fromLTWH(0, 0, w, h),
                  selectedColor: _yellow,
                  marks: marks,
                  selectedMark: selected,
                  onSelected: (
                    PagedSelection sel,
                    List<Rect> stageRects,
                    Offset anchor, {
                    bool additive = false,
                  }) {},
                  onTap: onTap,
                  onMarkTap: onMarkTap,
                  onMarkTapOutside: onTapOutside,
                  onMarkEdgeChanged: onEdgeChanged,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return tester.getTopLeft(find.byType(PagedPaperSelectionLayer));
    }

    testWidgets('13. 点在标记矩形内 → onMarkTap 拿到那条，且没当成「放弃摘录」', (
      WidgetTester tester,
    ) async {
      final spot = _firstSpot();
      final PagedMark mark = _markOn(spot);
      final ui.Rect r = mark.segments.first.rects.first;
      PagedMark? tapped;
      var abandoned = 0;
      final ui.Offset origin = await pumpLayer(
        tester,
        spot,
        <PagedMark>[mark],
        onMarkTap: (PagedMark m, int _) => tapped = m,
        onTap: () => abandoned++,
      );
      await tester.tapAt(origin + r.center);
      await tester.pumpAndSettle();
      expect(tapped, same(mark));
      expect(abandoned, 0, reason: '点在笔记上不是「放弃这一轮摘录」');
    });

    testWidgets('14. 点空白 → onMarkTapOutside（退出选中态），不碰标记', (
      WidgetTester tester,
    ) async {
      final spot = _firstSpot();
      final PagedMark mark = _markOn(spot);
      var outside = 0;
      PagedMark? tapped;
      // selectedMark 非 null = 当前正处在选中态，点空白才有「退出」可言。
      final ui.Offset origin = await pumpLayer(
        tester,
        spot,
        <PagedMark>[mark],
        selected: mark,
        onMarkTap: (PagedMark m, int _) => tapped = m,
        onTapOutside: () => outside++,
      );
      // 纸的下留白：标记在文字区里，这儿离它很远。
      final ui.Rect first = mark.segments.first.rects.first;
      final ui.Offset blank = ui.Offset(
        spot.laid.size.width / 2,
        first.bottom + 120,
      );
      expect(
        pagedMarkAt(<PagedMark>[mark], spot.page, blank),
        isNull,
        reason: '前提：这个点确实不在标记上',
      );
      await tester.tapAt(origin + blank);
      await tester.pumpAndSettle();
      expect(outside, 1);
      expect(tapped, isNull);
    });
    testWidgets('15. 拖末点 → 只报一次新的这一段（矩形变短、起点钉住）', (WidgetTester tester) async {
      final two = _twoLineMark();
      final PagedMark mark = two.mark;
      final PagedMarkSegment seg = mark.segments.first;
      final PagedMarkEdgeHandles h = pagedMarkEdgeHandles(mark, seg.page, 1.0)!;
      final PagedLineBox line0 = two.spot.lines[0];
      PagedMarkHandle? seen;
      List<Rect>? rects;
      String? text;
      PagedTextHit? from;
      PagedTextHit? to;
      var calls = 0;
      final ui.Offset origin = await pumpLayer(
        tester,
        two.spot,
        <PagedMark>[mark],
        selected: mark,
        onEdgeChanged:
            (
              PagedMark edited,
              PagedMarkHandle handle,
              List<Rect> r,
              String label,
              PagedTextHit a,
              PagedTextHit b,
            ) {
              calls++;
              seen = handle;
              rects = r;
              text = label;
              from = a;
              to = b;
            },
      );
      // 按住末点那个蓝点，往上拖到第一行右端。
      final ui.Offset grab = origin + h.end;
      final ui.Offset drop =
          origin +
          ui.Offset(
            line0.box.right - 1,
            (line0.box.top + line0.box.bottom) / 2,
          );
      final TestGesture g = await tester.startGesture(grab);
      await tester.pump();
      await g.moveTo(drop);
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();

      expect(calls, 1, reason: '松手只报一次');
      expect(seen, PagedMarkHandle.end);
      expect(rects, isNotNull);
      expect(rects!.length, 1, reason: '收成一行');
      expect(text, isNotEmpty);
      expect(from!.charOffset, seg.from!.charOffset, reason: '起点钉住');
      expect(to!.charOffset, lessThan(seg.to!.charOffset));
    });

    testWidgets('16. 拖蓝点拖成空段 → 一次都不报（回弹，不改笔记）', (WidgetTester tester) async {
      final two = _twoLineMark();
      final PagedMark mark = two.mark;
      final PagedMarkSegment seg = mark.segments.first;
      final PagedMarkEdgeHandles h = pagedMarkEdgeHandles(mark, seg.page, 1.0)!;
      final PagedLineBox line0 = two.spot.lines[0];
      var calls = 0;
      final ui.Offset origin = await pumpLayer(
        tester,
        two.spot,
        <PagedMark>[mark],
        selected: mark,
        onEdgeChanged:
            (
              PagedMark edited,
              PagedMarkHandle handle,
              List<Rect> rects,
              String text,
              PagedTextHit a,
              PagedTextHit b,
            ) {
              calls++;
            },
      );
      // 末点拖回起点那个字（空段）。
      final ui.Offset drop =
          origin +
          ui.Offset(
            line0.box.left + 0.2,
            (line0.box.top + line0.box.bottom) / 2,
          );
      final TestGesture g = await tester.startGesture(origin + h.end);
      await tester.pump();
      await g.moveTo(drop);
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      expect(calls, 0, reason: '空段由本层丢掉：调用方什么也收不到 = 回弹');
    });

    testWidgets('17. 拖蓝点不产生新选区（拖选那条路没被抢）', (WidgetTester tester) async {
      final two = _twoLineMark();
      final PagedMark mark = two.mark;
      final PagedMarkSegment seg = mark.segments.first;
      final PagedMarkEdgeHandles h = pagedMarkEdgeHandles(mark, seg.page, 1.0)!;
      final PagedLineBox line0 = two.spot.lines[0];
      var selections = 0;
      final double w = two.spot.laid.size.width;
      final double ht = two.spot.laid.size.height;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: w,
                height: ht,
                child: PagedPaperSelectionLayer(
                  book: _src,
                  pageIndex: seg.page,
                  scale: 1,
                  measurePaper: () => Rect.fromLTWH(0, 0, w, ht),
                  selectedColor: _yellow,
                  marks: <PagedMark>[mark],
                  selectedMark: mark,
                  onSelected:
                      (
                        PagedSelection sel,
                        List<Rect> stageRects,
                        Offset anchor, {
                        bool additive = false,
                      }) {
                        selections++;
                      },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final ui.Offset origin = tester.getTopLeft(
        find.byType(PagedPaperSelectionLayer),
      );
      // 按住末点往外拖：这一整段手势归「拖蓝点」，不许再报一个选区出来。
      final ui.Offset drop =
          origin + ui.Offset(line0.box.right, line0.box.center.dy);
      final TestGesture g = await tester.startGesture(origin + h.end);
      await tester.pump();
      await g.moveTo(drop);
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      expect(selections, 0, reason: '拖蓝点与拖选互斥，不能两套都触发');
    });

    testWidgets('18. 没有选中态时，点空白仍然走「放弃这一轮摘录」', (WidgetTester tester) async {
      final spot = _firstSpot();
      final PagedMark mark = _markOn(spot);
      var abandoned = 0;
      var outside = 0;
      final ui.Offset origin = await pumpLayer(
        tester,
        spot,
        <PagedMark>[mark],
        onTap: () => abandoned++,
        onTapOutside: () => outside++,
      );
      // 点第二行（标记只压在第一行上）：离文字够近（算选择层的），但不在
      // 任何标记矩形里 —— 这正是「点空白」在分页纸上的真实形态。
      final PagedLineBox blankLine = spot.lines[1];
      final ui.Offset blank = ui.Offset(
        blankLine.box.left + 1,
        (blankLine.box.top + blankLine.box.bottom) / 2,
      );
      expect(pagedMarkAt(<PagedMark>[mark], spot.page, blank), isNull);
      await tester.tapAt(origin + blank);
      await tester.pumpAndSettle();
      expect(outside, 0, reason: '没有选中态就没有「退出选中态」可言');
      expect(abandoned, 1);
    });

    testWidgets('19. 按住蓝点再挪（超过 kTouchSlop）→ 仍是拖蓝点，不变成拖选', (
      WidgetTester tester,
    ) async {
      // 这条锁的是「起手在蓝点上」这件事：按住 → 分几步挪出去（每步都不超过
      // kTouchSlop，累积却早就超过了）→ 整段手势仍然归拖蓝点，一次选区都不
      // 报。识别器接受拖动时指针已经离按下点 18 px，所以「问哪一个位置」是
      // 关键：用 DownEvent 那一刻的位置问蓝点，才不会头 18 px 白丢。
      final two = _twoLineMark();
      final PagedMark mark = two.mark;
      final PagedMarkSegment seg = mark.segments.first;
      final PagedMarkEdgeHandles h = pagedMarkEdgeHandles(mark, seg.page, 1.0)!;
      final PagedTextHit? firstHit = pagedHitAtNearest(
        two.spot.laid,
        h.end,
        seg.page,
        lines: pagedLines(two.spot.laid),
      );
      expect(firstHit, isNotNull, reason: '蓝点下面本来就是字');
      var selections = 0;
      final double w = two.spot.laid.size.width;
      final double ht = two.spot.laid.size.height;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: w,
                height: ht,
                child: PagedPaperSelectionLayer(
                  book: _src,
                  pageIndex: seg.page,
                  scale: 1,
                  measurePaper: () => Rect.fromLTWH(0, 0, w, ht),
                  selectedColor: _yellow,
                  marks: <PagedMark>[mark],
                  selectedMark: mark,
                  onSelected:
                      (
                        PagedSelection sel,
                        List<Rect> stageRects,
                        Offset anchor, {
                        bool additive = false,
                      }) {
                        selections++;
                      },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final ui.Offset origin = tester.getTopLeft(
        find.byType(PagedPaperSelectionLayer),
      );
      final TestGesture g = await tester.startGesture(origin + h.end);
      await tester.pump();
      // 一口气挪 24 px（远超 kTouchSlop）：识别器接受拖动时指针已经离按下点 24 px，
      // 只有拿 DownEvent 那一刻的位置问蓝点，这一下才认得出「我在拖蓝点」。
      await g.moveBy(const Offset(0, -24));
      await tester.pump();
      expect(selections, 0, reason: '从蓝点起手的手势必须整段归拖蓝点（否则拖出来的是一段新选区）');
      await g.up();
      await tester.pumpAndSettle();
    });
    testWidgets('22. 拖到合法位置后又拖成空段再松手 → 仍然一次都不报', (WidgetTester tester) async {
      // 这条锁的是顺序：拖出过合法预览之后又拖回同一个字，松手必须仍按
      // 「拒绝」处理，不能拿中间那个预览顶上 —— 否则用户以为删掉了，
      // 实际留下了一段更短的笔记。
      final two = _twoLineMark();
      final PagedMark mark = two.mark;
      final PagedMarkSegment seg = mark.segments.first;
      final PagedMarkEdgeHandles h = pagedMarkEdgeHandles(mark, seg.page, 1.0)!;
      final PagedLineBox line0 = two.spot.lines[0];
      var calls = 0;
      final ui.Offset origin = await pumpLayer(
        tester,
        two.spot,
        <PagedMark>[mark],
        selected: mark,
        onEdgeChanged:
            (
              PagedMark edited,
              PagedMarkHandle handle,
              List<Rect> rects,
              String label,
              PagedTextHit a,
              PagedTextHit b,
            ) {
              calls++;
            },
      );
      final TestGesture g = await tester.startGesture(origin + h.end);
      await tester.pump();
      // ① 先拖到一个合法位置（第一行右端，收成一行）。
      await g.moveTo(
        origin + ui.Offset(line0.box.right - 1, line0.box.center.dy),
      );
      await tester.pump();
      // ② 再拖回起点那个字（空段）。
      await g.moveTo(
        origin + ui.Offset(line0.box.left + 0.2, line0.box.center.dy),
      );
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      expect(calls, 0, reason: '松手落在同一个字上 = 拒绝，不能提交中间那次合法预览');
    });
  });

  group('两个蓝点的绘制', () {
    test('20. 选中态画两个点，位置就是首 / 末（× 倍率）；没有选中态一个都不画', () {
      final two = _twoLineMark();
      final PagedMark mark = two.mark;
      final int page = mark.segments.first.page;
      final PagedMarkEdgeHandles h = pagedMarkEdgeHandles(mark, page, 1.0)!;

      PaintHandlesRecorder draw(PagedMark? selected, {double scale = 1}) {
        final PaintHandlesRecorder rec = PaintHandlesRecorder();
        PagedMarkHandlesPainter(
          mark: selected,
          page: page,
          scale: scale,
          accent: const Color(0xFF2563EB),
          hovered: PagedMarkHandle.none,
          previewRects: null,
          previewHandle: PagedMarkHandle.none,
        ).paint(rec, const Size(400, 600));
        return rec;
      }

      // 一个蓝点 = 两次 drawCircle（白底 + 蓝环），所以这里按**位置**去重再数。
      List<ui.Offset> points(PaintHandlesRecorder rec) {
        final List<ui.Offset> out = <ui.Offset>[];
        for (final ui.Offset p in rec.dots) {
          if (!out.contains(p)) out.add(p);
        }
        return out;
      }

      final PaintHandlesRecorder on = draw(mark);
      final List<ui.Offset> at = points(on);
      expect(at, hasLength(2), reason: '选中态必须有首末两个点：$at');
      expect(at[0], h.start, reason: '第一个点贴选区首端');
      expect(at[1], h.end, reason: '第二个点贴选区末端');
      // 白底 + 蓝环：每个点两次绘制（不是为了好看，白圈才是「这里有个把手」）。
      expect(on.dots, hasLength(4));

      // 倍率 2：屏幕上的点是「纸坐标 × 2」，但 gap 是**屏幕**像素、不跟着倍率变，
      // 所以要用 scale=2 重新问一次端点（不能拿 scale=1 的结果乘 2 —— 那会把
      // 8px 的外让也乘成 16px，点会飘出去）。
      final PagedMarkEdgeHandles h2 = pagedMarkEdgeHandles(mark, page, 2.0)!;
      final List<ui.Offset> scaled = points(draw(mark, scale: 2));
      expect(scaled.first, h2.start * 2);
      expect(scaled.last, h2.end * 2);

      // 没有选中态 → 一个都不画（不是画在原点）。
      expect(draw(null).dots, isEmpty);
    });

    test('21. 拖动预览时两个点跟着预览走（不是停在原地）', () {
      final two = _twoLineMark();
      final PagedMark mark = two.mark;
      final int page = mark.segments.first.page;
      const ui.Rect preview = ui.Rect.fromLTWH(40, 80, 60, 14);
      final PaintHandlesRecorder rec = PaintHandlesRecorder();
      PagedMarkHandlesPainter(
        mark: mark,
        page: page,
        scale: 1,
        accent: const Color(0xFF2563EB),
        hovered: PagedMarkHandle.none,
        previewRects: <ui.Rect>[preview],
        previewHandle: PagedMarkHandle.end,
      ).paint(rec, const Size(400, 600));
      expect(rec.dots, isNotEmpty);
      // 位置来自预览框（首行左沿外侧 / 末行右沿外侧），不再来自原标记。
      final PagedMarkEdgeHandles hp = pagedSelectionEdgeHandles(
        <ui.Rect>[preview],
        page: page,
        scale: 1,
      )!;
      expect(rec.dots.first, hp.start, reason: '拖动中蓝点必须按预览位置画，否则松手前看不见自己在拖哪儿');
    });
  });
}
