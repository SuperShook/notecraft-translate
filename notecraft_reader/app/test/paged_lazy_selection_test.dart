// 惰性选区：松手之后选区、浮窗、蓝底都留着，直到「左键按在别的区域」。
//
// 这一批测试来自用户原话：
//   「应该是一个惰性状态，选中了松开鼠标也不该消失选中界面，左键点击其他区域
//     选中状态才应该消失」
//   「因为 4，我没法测试 ctrl 多片段选中」
//
// 三个层次各测一层，期望值都独立算一遍：
//   1. 纯判据（pagedPressTarget / pagedPressAction / pagedToolbarDismissAction
//      / pagedEscapeAction / pagedFragmentsAfterSelection）—— 直接喂数；
//   2. 手势层（PagedPaperSelectionLayer 真的泵起来，用手指事件走一遍）；
//   3. 外壳的**语义链**：把「按下 → 判据 → 该清什么」整条串起来验一次，
//      而不是各测一半 —— 用户报的两个极端（点了没反应 / 一点就全清）恰恰长在
//      两半之间的那道缝上。

import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show kPrimaryButton, kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/hybrid_main.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/reader/paged/paged_selection.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart';
import 'package:notecraft/reader/paged/paged_press_logic.dart';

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

/// 一页上一段能当标记 / 选区用的正文：同一文字块的前两行。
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

/// 用 [spot] 第一行造一次真实选区（纸张坐标的矩形）。
PagedSelection _selOn(
  ({int page, LaidOutPage laid, List<PagedLineBox> lines}) spot,
  int fromChar,
  int toChar,
) {
  final PagedLineBox l = spot.lines.first;
  return pagedSelect(
    spot.laid,
    spot.page,
    PagedTextHit(
        page: spot.page, itemIndex: l.itemIndex, charOffset: fromChar),
    PagedTextHit(page: spot.page, itemIndex: l.itemIndex, charOffset: toChar),
  )!;
}

/// 用 [spot] 第一行造一条已落下的标记。
PagedMark _markOn(
  ({int page, LaidOutPage laid, List<PagedLineBox> lines}) spot,
) {
  final PagedLineBox l = spot.lines.first;
  final PagedSelection sel = _selOn(spot, l.start, l.start + 2);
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

/// 一个片段（模拟一次拖选的结果），端点也带上。
PagedFragment _fragment(
  ({int page, LaidOutPage laid, List<PagedLineBox> lines}) spot,
  int fromChar,
  int toChar,
) {
  final PagedLineBox l = spot.lines.first;
  final PagedSelection sel = _selOn(
    spot,
    (l.start + fromChar).clamp(l.start, l.end),
    (l.start + toChar).clamp(l.start, l.end),
  );
  return PagedFragment(
    page: spot.page,
    rects: sel.rects,
    text: sel.text,
    from: sel.hits.first,
    to: sel.hits.last,
  );
}

/// 纸面上一个「离文字够近、但不在任何标记 / 选区里」的点 —— 分页纸上「点空白」
/// 的真实形态就是第二行行首（第一行压着标记，第二行没有）。
///
/// 不用纸的下留白：样张的纸高往往超过测试视口，那个点会落到屏幕外，
/// `tapAt` 直接打不到控件上。
ui.Offset _blankOn(({int page, LaidOutPage laid, List<PagedLineBox> lines}) spot) {
  final PagedLineBox l = spot.lines[1];
  return ui.Offset(l.box.left + 1, (l.box.top + l.box.bottom) / 2);
}

/// 把一层选择层泵起来，返回它自己那一块的局部原点。
Future<ui.Offset> _pumpLayer(
  WidgetTester tester,
  ({int page, LaidOutPage laid, List<PagedLineBox> lines}) spot, {
  List<PagedMark> marks = const <PagedMark>[],
  PagedMark? selected,
  List<ui.Rect> pending = const <ui.Rect>[],
  List<PagedMarkSegment> pendingSegments = const <PagedMarkSegment>[],
  bool wordLongPress = false,
  void Function(PagedMarkHandle, List<ui.Rect>, String, PagedTextHit, PagedTextHit, int)? onLazySegment,
  void Function(PagedSelection, List<Rect>, Offset, {bool additive})? onSelected,
  void Function()? onTap,
  void Function(int)? onMarkTap,
  void Function()? onTapOutside,
  void Function(PagedPressTarget, int)? onPress,
}) async {
  final double w = spot.laid.size.width;
  final double h = spot.laid.size.height;
  await tester.pumpWidget(MaterialApp(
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
            pendingRects: pending,
            pendingSegments: pendingSegments,
            wordLongPress: wordLongPress,
            onLazySegmentEdgeChanged: onLazySegment,
            onSelected: onSelected ??
                (PagedSelection _s, List<Rect> _r, Offset _a,
                    {bool additive = false}) {},
            onTap: onTap,
            onMarkTap:
                onMarkTap == null ? null : (PagedMark m, int p) => onMarkTap(p),
            onMarkTapOutside: onTapOutside,
            onPress: onPress == null
                ? null
                : (PagedPressTarget t, int p, {required bool primary}) =>
                    onPress(t, p),
          ),
        ),
      ),
    ),
  ));
  await tester.pump();
  return tester.getTopLeft(find.byType(PagedPaperSelectionLayer));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final ByteData raw = await rootBundle.load(_sample);
    final Uint8List bytes =
        raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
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

  // ── 1. 纯判据：这一下按在谁身上 ──────────────────────────────────────────

  group('pagedPressTarget：按在谁身上', () {
    test('1. 按在本次选区里 → selection（不是 blank，也不是底下的 mark）', () {
      final spot = _firstSpot();
      final PagedLineBox l = spot.lines.first;
      final PagedSelection sel = _selOn(spot, l.start, l.start + 4);
      final PagedMark mark = _markOn(spot);
      // 取标记自己那条矩形里的一点：它在选区里，也压着那条旧标记 —— 这正是
      // 「按在我刚选的那段」与「按在底下那条旧笔记」会同时为真的场景。
      final ui.Rect inside = mark.segments.first.rects.first;
      expect(pagedMarkAt(<PagedMark>[mark], spot.page, inside.center), isNotNull,
          reason: '前提：这个落点同时也压着一条旧标记');
      expect(sel.rects.any((ui.Rect r) => r.contains(inside.center)), isTrue,
          reason: '前提：这个落点也在本次选区里');

      expect(
        pagedPressTarget(
          inside.center,
          page: spot.page,
          scale: 1,
          marks: <PagedMark>[mark],
          selectionRects: sel.rects,
        ),
        PagedPressTarget.selection,
        reason: '选区必须压过旧标记：按在自己刚选的那段上不是「去编辑底下那条」',
      );
    });

    test('2. 按在纸面空白（离选区与标记都远）→ blank', () {
      final spot = _firstSpot();
      final PagedLineBox l = spot.lines.first;
      final PagedSelection sel = _selOn(spot, l.start, l.start + 4);
      final PagedMark mark = _markOn(spot);
      // 纸的下留白：离文字区很远，也离标记很远。
      final ui.Offset blank = ui.Offset(
        spot.laid.size.width / 2,
        ui.Rect.fromLTWH(0, 0, spot.laid.size.width, spot.laid.size.height)
                .bottom -
            2,
      );
      expect(pagedMarkAt(<PagedMark>[mark], spot.page, blank), isNull,
          reason: '前提：这个点确实不在任何标记上');
      for (final ui.Rect r in sel.rects) {
        expect(r.contains(blank), isFalse, reason: '前提：也不在选区里');
      }
      expect(
        pagedPressTarget(
          blank,
          page: spot.page,
          scale: 1,
          marks: <PagedMark>[mark],
          selectionRects: sel.rects,
        ),
        PagedPressTarget.blank,
      );
    });

    test('3. 按在一条已落下的标记上（那一段不在选区里）→ mark', () {
      final spot = _firstSpot();
      final PagedMark mark = _markOn(spot);
      // 标记压在第一行前两个字的行分带上；取它的中心。
      final ui.Rect at = mark.segments.first.rects.first;
      expect(
        pagedPressTarget(at.center, page: spot.page, scale: 1,
            marks: <PagedMark>[mark]),
        PagedPressTarget.mark,
      );
    });

    test('4. 按在选中态那条标记的蓝点上 → handle（压过 selection）', () {
      final spot = _firstSpot();
      final PagedMark mark = _markOn(spot);
      final PagedMarkEdgeHandles h =
          pagedMarkEdgeHandles(mark, spot.page, 1.0)!;
      // 选中态那条标记的矩形这一并放进 selectionRects：蓝点正好压在选区首末，
      // 两条判据会同时命中，而拖蓝点必须赢。
      expect(
        pagedPressTarget(
          h.start,
          page: spot.page,
          scale: 1,
          marks: <PagedMark>[mark],
          selectionRects: mark.segments.first.rects,
          selectedMark: mark,
        ),
        PagedPressTarget.handle,
        reason: '蓝点优先：否则按住蓝点往外拖会被当成「按在选区里」而什么都不做',
      );
    });
  });

  // ── 2. 纯判据：按在纸上之后该做什么 ──────────────────────────────────────

  group('pagedPressAction：按在纸上之后清什么', () {
    test('5. 蓝点 / 选区里 → ignore（松手后的惰性靠这一条活着）', () {
      for (final PagedPressTarget t in <PagedPressTarget>[
        PagedPressTarget.handle,
        PagedPressTarget.selection,
      ]) {
        expect(
          pagedPressAction(t, editingMark: false, additive: false),
          PagedPressAction.ignore,
          reason: '$t 不该清任何东西',
        );
        expect(
          pagedPressAction(t, editingMark: true, additive: false),
          PagedPressAction.ignore,
          reason: '$t 在编辑态下同样不该清任何东西',
        );
      }
    });

    test('6. 空白：编辑态 → exitMarkEdit；新建态 → abandonFragments', () {
      expect(
        pagedPressAction(PagedPressTarget.blank,
            editingMark: true, additive: false),
        PagedPressAction.exitMarkEdit,
        reason: '编辑已有笔记时点空白只退编辑态，不该顺手丢掉攒下的摘录',
      );
      expect(
        pagedPressAction(PagedPressTarget.blank,
            editingMark: false, additive: false),
        PagedPressAction.abandonFragments,
      );
    });

    test('7. 空白 + 按着 Ctrl → ignore（那是「准备再攒一段」）', () {
      expect(
        pagedPressAction(PagedPressTarget.blank,
            editingMark: false, additive: true),
        PagedPressAction.ignore,
        reason: '按住 Ctrl 想在第二段起手，第一段的浮窗不能在按下那一刻就消失',
      );
    });

    test('8. 按在已有标记上 → 只收「新建选区」那一套，片段留着', () {
      expect(
        pagedPressAction(PagedPressTarget.mark,
            editingMark: false, additive: false),
        PagedPressAction.dropSelectionKeepFragments,
      );
    });
  });

  // ── 3. 纯判据：浮窗 dismiss / Esc / 片段表 ───────────────────────────────

  group('浮窗收起与 Esc 的分派', () {
    test('9. 这一下已经落在纸上 → 浮窗什么都不做（不抢选择层的语义）', () {
      expect(
        pagedToolbarDismissAction(takenByPaper: true, paged: true),
        PagedToolbarDismissAction.ignore,
      );
      expect(
        pagedToolbarDismissAction(takenByPaper: true, paged: false),
        PagedToolbarDismissAction.ignore,
      );
    });

    test('10. 按在纸外：分页模式连片段一起丢，非分页只收浮窗', () {
      expect(
        pagedToolbarDismissAction(takenByPaper: false, paged: true),
        PagedToolbarDismissAction.abandonFragments,
        reason: '浮窗收起来之后片段既看不见也点不着，留着只会在下次拖选时接在前面',
      );
      expect(
        pagedToolbarDismissAction(takenByPaper: false, paged: false),
        PagedToolbarDismissAction.dismissSelection,
      );
    });

    test('11. Esc 恰好收一层：没有东西可收 → ignore', () {
      expect(
        pagedEscapeAction(markSelected: false, hasToolbar: false, hasFragments: false),
        PagedEscapeAction.ignore,
        reason: '什么都没有时 Esc 必须往下传，Ctrl+Z 之类才不会被吃掉',
      );
    });

    test('12. Esc 三层：选中态 → 片段 → 裸浮窗，一次只收一层', () {
      expect(
        pagedEscapeAction(
            markSelected: true, hasToolbar: true, hasFragments: true),
        PagedEscapeAction.exitMarkEdit,
        reason: '编辑态在最外层：Esc 先脱这一层，不顺手丢掉新建摘录',
      );
      expect(
        pagedEscapeAction(
            markSelected: false, hasToolbar: true, hasFragments: true),
        PagedEscapeAction.abandonFragments,
      );
      expect(
        pagedEscapeAction(
            markSelected: false, hasToolbar: true, hasFragments: false),
        PagedEscapeAction.dismissSelection,
      );
    });
  });

  group('pagedFragmentsAfterSelection：Ctrl 追加 / 普通替换', () {
    test('13. additive → 追加（第一段还在，顺序保持）；否则只剩新的那一段', () {
      final spot = _firstSpot();
      final PagedFragment a = _fragment(spot, 0, 2);
      final PagedFragment b = _fragment(spot, 3, 5);

      final List<PagedFragment> kept =
          pagedFragmentsAfterSelection(<PagedFragment>[a], b, additive: true);
      expect(kept.length, 2);
      expect(identical(kept.first, a), isTrue, reason: '第一段必须是原来那一个');
      expect(identical(kept.last, b), isTrue);

      final List<PagedFragment> replaced =
          pagedFragmentsAfterSelection(<PagedFragment>[a], b, additive: false);
      expect(replaced.length, 1);
      expect(identical(replaced.single, b), isTrue,
          reason: '不按 Ctrl 拖第二段 = 替换，第一段不该留下');
    });
  });

  // ── 4. 手势层：松手之后的惰性 ─────────────────────────────────────────────

  group('手势层：松手之后选区仍然在', () {
    testWidgets('14. 拖选松手后再移动指针 / 移出纸面 → 一次都不清选区',
        (WidgetTester tester) async {
      final spot = _firstSpot();
      final double w = spot.laid.size.width;
      final double h = spot.laid.size.height;
      final List<bool> flags = <bool>[];
      final List<PagedSelection> got = <PagedSelection>[];
      var presses = 0;
      final ui.Offset origin = await _pumpLayer(
        tester,
        spot,
        onSelected: (PagedSelection s, List<Rect> r, Offset a,
            {bool additive = false}) {
          flags.add(additive);
          got.add(s);
        },
        onPress: (PagedPressTarget target, int page) => presses++,
      );

      final double midY = (spot.lines.first.box.top +
              spot.lines.first.box.bottom) /
          2;
      final ui.Offset from =
          origin + Offset(spot.lines.first.box.left + 1, midY);
      final ui.Offset to =
          origin + Offset(spot.lines.first.box.right - 1, midY);

      final TestGesture g = await tester.startGesture(
        from,
        kind: ui.PointerDeviceKind.mouse,
      );
      await tester.pump();
      await g.moveTo(to);
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();

      expect(got.length, 1, reason: '一次拖选报一次（鼠标拖选；触摸归平移）');
      expect(flags.single, isFalse, reason: '没按 Ctrl = 替换');
      expect(presses, 1, reason: '按下时只报一次');

      // 松手之后：同一个鼠标指针继续移动（hover）、移出纸面 —— 都不该产生
      // 任何新的回调（鼠标上抬后指针仍留在设备上，不能再 add 第二个鼠标）。
      await g.moveTo(origin + Offset(w - 2, h - 2));
      await tester.pump();
      await g.moveTo(origin - const Offset(200, 200));
      await tester.pumpAndSettle();

      expect(got.length, 1, reason: '松手后移动指针不该再报选区（惰性）');
      expect(flags.length, 1);
      expect(presses, 1, reason: '移动指针不是按下，不该报 press');
    });

    testWidgets('15. 在纸面空白处按下 → 那一刻就报 blank（不等抬起）',
        (WidgetTester tester) async {
      final spot = _firstSpot();
      final List<PagedPressTarget> seen = <PagedPressTarget>[];
      final ui.Offset origin = await _pumpLayer(
        tester,
        spot,
        onPress: (PagedPressTarget t, int page) => seen.add(t),
      );

      final ui.Offset blank = origin + _blankOn(spot);

      final TestGesture g = await tester.startGesture(blank);
      await tester.pump();
      expect(seen, <PagedPressTarget>[PagedPressTarget.blank],
          reason: '必须在**按下**那一刻就报 —— 浮窗的 TapRegion 也是按下就回调');
      await g.up();
      await tester.pumpAndSettle();
      expect(seen.length, 1, reason: '一次按下只报一次，不跟抬手重复');
    });

    testWidgets('16. 在已有选区内按下 → 报 selection（外壳据此什么都不做）',
        (WidgetTester tester) async {
      final spot = _firstSpot();
      final PagedLineBox l = spot.lines.first;
      final PagedSelection sel = _selOn(spot, l.start, l.start + 4);
      final List<PagedPressTarget> seen = <PagedPressTarget>[];
      final ui.Offset origin = await _pumpLayer(
        tester,
        spot,
        pending: sel.rects,
        onPress: (PagedPressTarget t, int page) => seen.add(t),
      );

      await tester.tapAt(origin + sel.rects.first.center);
      await tester.pumpAndSettle();
      expect(seen, <PagedPressTarget>[PagedPressTarget.selection],
          reason: '松手之后在蓝底上点一下，选区必须还在');
    });

    testWidgets('17. 在选区内抬起 → 不算「点空白」，onTap 一次都不报',
        (WidgetTester tester) async {
      final spot = _firstSpot();
      final PagedLineBox l = spot.lines.first;
      final PagedSelection sel = _selOn(spot, l.start, l.start + 4);
      var taps = 0;
      final ui.Offset origin = await _pumpLayer(
        tester,
        spot,
        pending: sel.rects,
        onTap: () => taps++,
      );

      await tester.tapAt(origin + sel.rects.first.center);
      await tester.pumpAndSettle();
      expect(taps, 0,
          reason: '按在自己刚选的那段里不是「放弃这一轮摘录」—— '
              '用户报的「松手一移动浮窗就没了」正是从这儿漏出去的');
    });

    testWidgets('18. Ctrl 拖第二段：两段的矩形都在，第一段没被清掉',
        (WidgetTester tester) async {
      final spot = _firstSpot();
      final PagedFragment first = _fragment(spot, 0, 2);
      List<PagedFragment> table = <PagedFragment>[first];
      final List<bool> flags = <bool>[];
      // 用真实外壳那一条语义链：onSelected 收到的 additive 决定替换还是追加。
      final ui.Offset origin = await _pumpLayer(
        tester,
        spot,
        pending: first.rects,
        onSelected: (PagedSelection s, List<Rect> _r, Offset _a,
            {bool additive = false}) {
          flags.add(additive);
          table = pagedFragmentsAfterSelection(
            table,
            PagedFragment(page: spot.page, rects: s.rects, text: s.text),
            additive: additive,
          );
        },
      );

      final double midY = (spot.lines.first.box.top +
              spot.lines.first.box.bottom) /
          2;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      final TestGesture g = await tester.startGesture(
          origin + Offset(spot.lines.first.box.left + 1, midY),
          kind: ui.PointerDeviceKind.mouse);
      await tester.pump();
      await g.moveTo(origin + Offset(spot.lines.first.box.right - 1, midY));
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

      expect(flags, <bool>[true], reason: '按下那一刻按着 Ctrl');
      expect(table.length, 2, reason: 'Ctrl = 追加：两段都在');
      expect(identical(table.first, first), isTrue, reason: '第一段原样保留');
    });

    testWidgets('19. 不按 Ctrl 拖第二段 → 只剩一段', (WidgetTester tester) async {
      final spot = _firstSpot();
      final PagedFragment first = _fragment(spot, 0, 2);
      List<PagedFragment> table = <PagedFragment>[first];
      final ui.Offset origin = await _pumpLayer(
        tester,
        spot,
        pending: first.rects,
        onSelected: (PagedSelection s, List<Rect> _r, Offset _a,
            {bool additive = false}) {
          table = pagedFragmentsAfterSelection(
            table,
            PagedFragment(page: spot.page, rects: s.rects, text: s.text),
            additive: additive,
          );
        },
      );

      final double midY = (spot.lines.first.box.top +
              spot.lines.first.box.bottom) /
          2;
      final TestGesture g = await tester.startGesture(
          origin + Offset(spot.lines.first.box.left + 1, midY),
          kind: ui.PointerDeviceKind.mouse);
      await tester.pump();
      await g.moveTo(origin + Offset(spot.lines.first.box.right - 1, midY));
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();

      expect(table.length, 1, reason: '不按 Ctrl = 替换');
      expect(identical(table.single, first), isFalse, reason: '留下的是新那一段');
    });

    testWidgets('20. 按在空白处抬起 → onTap 报一次（放弃这一轮）',
        (WidgetTester tester) async {
      final spot = _firstSpot();
      var taps = 0;
      final ui.Offset origin = await _pumpLayer(
        tester,
        spot,
        pending: _selOn(spot, spot.lines.first.start,
                spot.lines.first.start + 2)
            .rects,
        onTap: () => taps++,
      );

      await tester.tapAt(origin + _blankOn(spot));
      await tester.pumpAndSettle();
      expect(taps, 1);
    });

    testWidgets('21. 从编辑态按下空白：onTapOutside 报，onTap 不报（两种语义互不误伤）',
        (WidgetTester tester) async {
      final spot = _firstSpot();
      final PagedMark mark = _markOn(spot);
      var outside = 0;
      var taps = 0;
      final ui.Offset origin = await _pumpLayer(
        tester,
        spot,
        marks: <PagedMark>[mark],
        selected: mark,
        onTapOutside: () => outside++,
        onTap: () => taps++,
      );

      await tester.tapAt(origin + _blankOn(spot));
      await tester.pumpAndSettle();
      expect(outside, 1, reason: '按下时在编辑态 → 这一下是「退出编辑」');
      expect(taps, 0,
          reason: '同一时刻只有一句话是真的：不能又退编辑态又放弃摘录');
    });
  });

  // ── 4b. 派发顺序：纸上那一下一定先于浮窗的 TapRegion ─────────────────────

  group('派发顺序（[_pagedPressTakenByPaper] 的立足点）', () {
    testWidgets('25a. 同一次 PointerDown：选择层的 onPress 先于 TapRegion 的 onTapOutside',
        (WidgetTester tester) async {
      final spot = _firstSpot();
      final double w = spot.laid.size.width;
      final double h = spot.laid.size.height;
      final List<String> order = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: w,
              height: h,
              child: Stack(
                children: <Widget>[
                  Positioned.fill(
                    child: PagedPaperSelectionLayer(
                      book: _src,
                      pageIndex: spot.page,
                      scale: 1,
                      measurePaper: () => Rect.fromLTWH(0, 0, w, h),
                      selectedColor: _yellow,
                      onSelected: (PagedSelection _s, List<Rect> _r,
                          Offset _a, {bool additive = false}) {},
                      onPress: (PagedPressTarget target, int page,
                          {required bool primary}) => order.add('paper'),
                    ),
                  ),
                  // 浮窗的替身：一个 TapRegion 盖在纸上的一角，按在外面就回调。
                  Positioned(
                    left: 2,
                    top: 2,
                    width: 8,
                    height: 8,
                    child: TapRegion(
                      onTapOutside: (PointerDownEvent _) => order.add('toolbar'),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ));
      await tester.pump();

      final ui.Rect paper = ui.Rect.fromLTWH(0, 0, w, h);
      await tester.tapAt(tester.getTopLeft(find.byType(PagedPaperSelectionLayer)) +
          Offset(paper.width / 2, paper.height / 2));
      await tester.pumpAndSettle();

      expect(order.length, 2,
          reason: '这一次按下两个回调都该到：纸上的 onPress + 浮窗的 onTapOutside');
      expect(order.first, 'paper',
          reason: '选择层在命中链里更深，必须**先**收到 —— 外壳那个「这一下归纸」'
              '的判据就是靠这个顺序立起来的，不是靠猜');
      expect(order.last, 'toolbar');
    });
  });

  // ── 5. 外壳的语义链：按下 → 判据 → 清什么 ────────────────────────────────

  group('外壳语义链（与 HybridScreen 里那两处逐字同构）', () {
    /// 外壳那一小段状态的替身：只留下判据要读的那几个量。
    /// 「按下 → 判据 → 该清什么」整条走一遍，锁住两个极端都不会出现。
    ({bool toolbar, bool fragments, bool markEdit}) pressOnce({
      required PagedPressTarget target,
      required bool toolbar,
      required bool fragments,
      required bool markEdit,
      required bool additive,
    }) {
      switch (pagedPressAction(target,
          editingMark: markEdit, additive: additive)) {
        case PagedPressAction.ignore:
          return (toolbar: toolbar, fragments: fragments, markEdit: markEdit);
        case PagedPressAction.dropSelectionKeepFragments:
          return (toolbar: false, fragments: fragments, markEdit: markEdit);
        case PagedPressAction.exitMarkEdit:
          return (toolbar: false, fragments: fragments, markEdit: false);
        case PagedPressAction.abandonFragments:
          return (toolbar: false, fragments: false, markEdit: false);
      }
    }

    test('22. 松手后按在选区里 / 蓝点上 → 浮窗与片段都不动（惰性）', () {
      for (final PagedPressTarget t in <PagedPressTarget>[
        PagedPressTarget.selection,
        PagedPressTarget.handle,
      ]) {
        final r = pressOnce(
          target: t,
          toolbar: true,
          fragments: true,
          markEdit: false,
          additive: false,
        );
        expect(r.toolbar, isTrue, reason: '$t 之后浮窗必须还在');
        expect(r.fragments, isTrue, reason: '$t 之后片段必须还在');
      }
    });

    test('23. 按在纸面空白 → 浮窗与片段一起收（「左键点别处才消失」）', () {
      final r = pressOnce(
        target: PagedPressTarget.blank,
        toolbar: true,
        fragments: true,
        markEdit: false,
        additive: false,
      );
      expect(r.toolbar, isFalse);
      expect(r.fragments, isFalse);
      expect(r.markEdit, isFalse);
    });

    test('24. 编辑态下按空白 → 只退编辑态，片段一个都不能丢', () {
      final r = pressOnce(
        target: PagedPressTarget.blank,
        toolbar: true,
        fragments: true,
        markEdit: true,
        additive: false,
      );
      expect(r.markEdit, isFalse, reason: '这一下是「退出编辑」');
      expect(r.fragments, isTrue,
          reason: '「退出编辑」不该顺手把新建摘录的片段丢掉 —— 两种语义互不误伤');
    });

    test('25. 按着 Ctrl 按空白 → 什么都不动（准备再攒一段）', () {
      final r = pressOnce(
        target: PagedPressTarget.blank,
        toolbar: true,
        fragments: true,
        markEdit: false,
        additive: true,
      );
      expect(r.toolbar, isTrue, reason: 'Ctrl 追加第二段时第一段的浮窗必须还在');
      expect(r.fragments, isTrue);
    });
  });

  testWidgets('28. 长按正文 500ms 选词：触摸有效；移动取消；开关关闭不选',
      (WidgetTester tester) async {
    final spot = _firstSpot();
    final double midY =
        (spot.lines.first.box.top + spot.lines.first.box.bottom) / 2;
    Future<List<PagedSelection>> hold({
      required bool enabled,
      required bool move,
      bool secondary = false,
    }) async {
      final List<PagedSelection> got = <PagedSelection>[];
      final ui.Offset origin = await _pumpLayer(
        tester,
        spot,
        wordLongPress: enabled,
        onSelected: (PagedSelection s, List<Rect> _r, Offset _a,
            {bool additive = false}) {
          got.add(s);
        },
      );
      final ui.Offset at = origin +
          ui.Offset(spot.lines.first.box.left + 40, midY);
      final TestGesture g = await tester.startGesture(
        at,
        kind: secondary ? ui.PointerDeviceKind.mouse : ui.PointerDeviceKind.touch,
        buttons: secondary ? kSecondaryMouseButton : kPrimaryButton,
      );
      await tester.pump(const Duration(milliseconds: 80));
      if (move) {
        await g.moveBy(const ui.Offset(30, 0));
        await tester.pump(const Duration(milliseconds: 80));
      }
      await tester.pump(const Duration(milliseconds: 520));
      await g.up();
      await tester.pumpAndSettle();
      return got;
    }

    final List<PagedSelection> hit = await hold(enabled: true, move: false);
    expect(hit, hasLength(1), reason: '开关打开：触摸长按 500ms 选词（PDF 默认长按分支）');
    expect(hit.first.text.trim(), isNotEmpty);
    expect(await hold(enabled: false, move: false), isEmpty,
        reason: '按住门槛开启时由截图层管长按，选择层不许抢');
    expect(await hold(enabled: true, move: true), isEmpty,
        reason: '长按期间移动超过 touch slop 立刻取消');
    expect(await hold(enabled: true, move: false, secondary: true), isEmpty,
        reason: '鼠标右键长按不是选词（只认主键）');
  });

  testWidgets('26. 多段惰性选区：每段各有一对抓手，拖第二段只回传第二段', (WidgetTester tester) async {
    final spot = _firstSpot();
    final PagedFragment f0 = _fragment(spot, 0, 2);
    final PagedFragment f1 = _fragment(spot, 6, 8);
    final List<PagedMarkSegment> segs = <PagedMarkSegment>[
      PagedMarkSegment(page: f0.page, rects: f0.rects, text: f0.text, from: f0.from, to: f0.to),
      PagedMarkSegment(page: f1.page, rects: f1.rects, text: f1.text, from: f1.from, to: f1.to),
    ];
    int? gotSeg;
    String? gotText;
    PagedTextHit? gotFrom;
    final ui.Offset origin = await _pumpLayer(
      tester,
      spot,
      pending: <ui.Rect>[...f0.rects, ...f1.rects],
      pendingSegments: segs,
      onLazySegment: (PagedMarkHandle h, List<ui.Rect> rects, String text,
          PagedTextHit from, PagedTextHit to, int segIndex) {
        gotSeg = segIndex;
        gotText = text;
        gotFrom = from;
      },
    );
    final PagedMarkEdgeHandles? edges1 = pagedSelectionEdgeHandles(
      f1.rects,
      page: spot.page,
      scale: 1,
    );
    expect(edges1, isNotNull);
    final PagedLineBox line = spot.lines.first;
    final ui.Offset target = ui.Offset(
      line.box.left + 2,
      (line.box.top + line.box.bottom) / 2,
    );
    final TestGesture g = await tester.startGesture(origin + edges1!.start);
    await tester.pump();
    await g.moveTo(origin + target);
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(gotSeg, 1, reason: '拖的是第二段（segIndex=1），不能把两段并成一段');
    expect(gotText, isNotEmpty);
    expect(gotFrom!.charOffset, lessThan(f1.from!.charOffset));
  });

  testWidgets('27. pdfrx 输入规则：触摸拖字不进选择层；鼠标拖字才选；纸内远端空白鼠标也不起选',
      (WidgetTester tester) async {
    final spot = _firstSpot();
    final double w = spot.laid.size.width;
    final double h = spot.laid.size.height;
    final List<PagedSelection> got = <PagedSelection>[];
    final ui.Offset origin = await _pumpLayer(
      tester,
      spot,
      onSelected: (PagedSelection s, List<Rect> _r, Offset _a,
          {bool additive = false}) {
        got.add(s);
      },
    );
    final double midY =
        (spot.lines.first.box.top + spot.lines.first.box.bottom) / 2;
    final ui.Offset from =
        origin + Offset(spot.lines.first.box.left + 1, midY);
    final ui.Offset to =
        origin + Offset(spot.lines.first.box.right - 1, midY);

    // 触摸拖字：不认领选择手势（实际舞台里这串手势归 InteractiveViewer 平移）。
    final TestGesture touch = await tester.startGesture(from);
    await tester.pump();
    await touch.moveTo(to);
    await tester.pump();
    await touch.up();
    await tester.pumpAndSettle();
    expect(got, isEmpty, reason: '触摸拖字归平移，不再起选');

    // 鼠标拖字：照常选字。
    final TestGesture mouse = await tester.startGesture(
      from,
      kind: ui.PointerDeviceKind.mouse,
    );
    await tester.pump();
    await mouse.moveTo(to);
    await tester.pump();
    await mouse.up();
    await tester.pumpAndSettle();
    expect(got.length, 1, reason: '鼠标拖字仍由选择层接管');

    // 鼠标在纸内远端空白拖：不再“从最近一行起选”，让给截图层/视口。
    final TestGesture blank = await tester.startGesture(
      origin + Offset(w / 2, h - 2),
      kind: ui.PointerDeviceKind.mouse,
    );
    await tester.pump();
    await blank.moveTo(origin + Offset(w / 2, h - 42));
    await tester.pump();
    await blank.up();
    await tester.pumpAndSettle();
    expect(got.length, 1, reason: '空白不再起选（旧“空白直接拖=选字”已按 pdfrx 改掉）');
  });

  test('判据就一条：按下位置不在选区矩形里就退出（用户 2026-11-06 裁定）', () {
    // 用户原话：『只要点击或其他事件发生在其他位置就直接退出惰性态不就可以了？』
    // 老判据用外接框（pagedRectsBounds），短行右侧的空白、整块四周的边距都被算成
    // 『在选区里』⟹ 那一按 ignore ⟹ 惰性态退不出去（日志连续 PRESS target=selection）。
    // 现在只认逐行矩形：不在任何一行里就 blank，连行间那几像素的缝也算 blank。
    const List<ui.Rect> rects = <ui.Rect>[
      ui.Rect.fromLTWH(10, 10, 200, 20), // 长行
      ui.Rect.fromLTWH(10, 40, 80, 20), //  短行
    ];
    // 外接框 = (10,10)-(210,60)。这点在框内、但压在短行右侧的空白里。
    expect(
      pagedPressTarget(const ui.Offset(180, 50),
          page: 0, scale: 1.0, selectionRects: rects),
      PagedPressTarget.blank,
      reason: '短行右侧的空白必须算空白，否则点它退不出惰性态',
    );
    // 两行之间的缝：外接框时代算选区，现在算空白 —— 用户要的就是这个语义
    // （缝里点一下退出惰性态，可以接受）。
    expect(
      pagedPressTarget(const ui.Offset(60, 33),
          page: 0, scale: 1.0, selectionRects: rects),
      PagedPressTarget.blank,
      reason: '行间缝不再兜底：不在矩形里就退出',
    );
    // 压在短行自己身上仍然是 selection（不许误伤）。
    expect(
      pagedPressTarget(const ui.Offset(60, 50),
          page: 0, scale: 1.0, selectionRects: rects),
      PagedPressTarget.selection,
    );
  });
}
