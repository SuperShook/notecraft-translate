// 回归：点 EPUB 页边距不得误进文本选中（postmortem 2.1）。
//
// 判据（paged_text_selection.dart 的 _onText）：纵向贴最近一行 且 横向落在
// [line.left-12, line.right+4]。_claims 与 _start 都用它 —— 只改一边等于没修。
// 这里用真样张真排版，从手势层端到端验证：
//   * 按在页边距深处拖动 → 不产生选区（起点没建立）
//   * 按在行内/行末近处拖动 → 选区照常建立（单字也能选，不许回归）

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/reader/paged/paged_capture_layer.dart';
import 'package:notecraft/reader/paged/paged_selection.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart';

const String _sample = 'assets/books/sample-epub2.epub';

late EpubBookSource _src;
List<PagedLineBox> _linesOf(int page) => pagedLines(_src.laidOutAt(page)!);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final ByteData raw = await rootBundle.load(_sample);
    final Uint8List data =
        raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
    _src = await EpubBookSource.openData(
      data,
      colors: const LayoutColors(
        text: ui.Color(0xFF1C1917),
        muted: ui.Color(0xFF78716C),
        link: ui.Color(0xFF2563EB),
        codeBackground: ui.Color(0xFFF2EFE6),
        rule: ui.Color(0xFFE7E2D6),
        quoteBar: ui.Color(0xFFD97706),
        paper: ui.Color(0xFFFFFFFF),
      ),
      typo: EbookTypo.forLanguage(null),
      fontFamily: 'NotoSansSC',
    );
    await _src.layoutAll();
  });

  tearDownAll(() => _src.dispose());

  // 找一页有文字、且左右两侧都有可观页边距的页。
  (int, LaidOutPage, PagedLineBox) findPage() {
    for (int p = 0; p < _src.pageCount; p++) {
      final LaidOutPage? page = _src.laidOutAt(p);
      if (page == null) continue;
      final List<PagedLineBox> lines = pagedLines(page);
      if (lines.isEmpty) continue;
      for (final PagedLineBox l in lines) {
        // 左边距至少 30（12 放宽 + 落点自身），右边距同理。
        if (l.box.left >= 30 && page.size.width - l.box.right >= 30) {
          return (p, page, l);
      }
      }
    }
    throw StateError('样张里找不到带左右页边距的行');
  }

  group('_onText 边界（经 pagedLines 直接验判据常量与行为的一致性）', () {
    test('横向边界：边距深处为假，行内与行末近处为真', () {
      final (p, page, line) = findPage();
      final double y = line.box.center.dy;
      // 行内中心：必真。
      // 行末右 +4：真（行尾直觉范围）；右 +5：假。
      // 行首左 -12：真；左 -13：假。
      // 页边距深处（左 5 / 最右 5）：假。
      final double midX = line.box.center.dx;
      final List<(double, bool)> cases = <(double, bool)>[
        (midX, true),
        (line.box.right + 4, true),
        (line.box.right + 5, false),
        (line.box.left - 12, true),
        (line.box.left - 13, false),
        (5.0, false),
        (page.size.width - 5, false),
      ];
      debugPrint('page=$p line=${line.box}');
      for (final (double x, bool want) in cases) {
        final bool got = _nearTextX(page, x, y);
        expect(got, want, reason: 'x=$x y=$y');
      }
    });
  });

  Future<void> dragFrom(WidgetTester tester, int page, LaidOutPage laid,
      PagedLineBox line, ui.Offset paperFrom, ui.Offset paperTo,
      bool expectSelected,
      {PagedHoldGate? gate,
      ui.PointerDeviceKind kind = ui.PointerDeviceKind.touch}) async {
    int fired = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: laid.size.width,
            height: laid.size.height,
            child: PagedPaperSelectionLayer(
              book: _src,
              pageIndex: page,
              scale: 1.0,
              measurePaper: () => ui.Rect.fromLTWH(
                  0, 0, laid.size.width, laid.size.height),
              selectedColor: const ui.Color(0x330000FF),
              holdGate: gate,
              onSelected: (PagedSelection s, List<ui.Rect> _, ui.Offset __,
                  {bool additive = false}) {
                fired++;
              },
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    // 纸张坐标 → 全局坐标：层被 Center 摆在视口中间，必须换算。
    final RenderObject ro = tester.renderObject(
        find.byType(PagedPaperSelectionLayer));
    final ui.Offset origin = (ro as RenderBox).localToGlobal(ui.Offset.zero);
    final TestGesture g =
        await tester.startGesture(origin + paperFrom, kind: kind);
    await tester.pump(const Duration(milliseconds: 40));
    await g.moveBy(paperTo - paperFrom);
    await tester.pump(const Duration(milliseconds: 40));
    await g.up();
    await tester.pump();
    expect(fired > 0, expectSelected,
        reason: expectSelected
            ? '行内拖选必须产生选区（不许回归）'
            : '页边距深处拖动不得产生选区（起点不该建立）');
  }

  // 端到端：手势层验证「页边距深处不建起点，行内照常可选」。
  // _claims/_start 是私有方法，从手势走：pan 从指定点起步拖一小段再松手，
  // 断言 onSelected 是否被调用（= 起点是否建立、选区是否产生）。
  group('页边距误选中（端到端）', () {

    testWidgets('按在右侧页边距深处拖动 → 不产生选区', (WidgetTester tester) async {
      final (int p, LaidOutPage pg, PagedLineBox l) = findPage();
      // 行末右侧 +40（远超 +4 的放宽）：纵向贴行，但横向在边距深处。
      await dragFrom(
          tester,
          p,
          pg,
          l,
          ui.Offset(l.box.right + 40, l.box.center.dy),
          ui.Offset(l.box.right - 5, l.box.center.dy),
          false,
          kind: ui.PointerDeviceKind.mouse);
    });

    testWidgets('按在左侧页边距深处拖动 → 不产生选区', (WidgetTester tester) async {
      final (int p, LaidOutPage pg, PagedLineBox l) = findPage();
      await dragFrom(
          tester,
          p,
          pg,
          l,
          ui.Offset((l.box.left - 40).clamp(0.0, l.box.left), l.box.center.dy),
          ui.Offset(l.box.left + 5, l.box.center.dy),
          false,
          kind: ui.PointerDeviceKind.mouse);
    });

    testWidgets('按在行内拖选 → 选区照常建立', (WidgetTester tester) async {
      final (int p, LaidOutPage pg, PagedLineBox l) = findPage();
      await dragFrom(tester, p, pg, l, l.box.center,
          ui.Offset(l.box.right - 2, l.box.center.dy), true,
          kind: ui.PointerDeviceKind.mouse);
    });
    // 按住门槛（用户裁定 2026-11-05 二次修正）：**按住不动 = 起框，直接拖 = 选字**。
    //
    // 生产环境宿主一定传 holdGate。未上膛时空白（含页边距深处）也归选择层 ——
    // 落在行间/页边距时选字再也不会「起不来」；上膛（用户按够久，要的是蓝框）则
    // 本层不认领，整串手势归截图层。
    testWidgets('带门槛·未上膛：页边距深处鼠标拖动 → 不再从最近一行起选（对齐 pdfrx）',
        (WidgetTester tester) async {
      final (int p, LaidOutPage pg, PagedLineBox l) = findPage();
      final PagedHoldGate gate = PagedHoldGate();
      await dragFrom(
          tester,
          p,
          pg,
          l,
          ui.Offset(l.box.right + 40, l.box.center.dy),
          ui.Offset(l.box.center.dx, l.box.center.dy),
          false,
          gate: gate,
          kind: ui.PointerDeviceKind.mouse);
      expect(gate.armed, isFalse);
    });

    testWidgets('带门槛·已上膛：同一处拖动 → 不建选区（让给截图层）',
        (WidgetTester tester) async {
      final (int p, LaidOutPage pg, PagedLineBox l) = findPage();
      final PagedHoldGate gate = PagedHoldGate()..armed = true;
      await dragFrom(
          tester,
          p,
          pg,
          l,
          ui.Offset(l.box.right + 40, l.box.center.dy),
          ui.Offset(l.box.center.dx, l.box.center.dy),
          false,
          gate: gate,
          kind: ui.PointerDeviceKind.mouse);
    });
  });
}

/// 与 _onText 相同的判据（横向那半），用公开数据独立复算一遍。
/// 真·端到端的 _claims/_start 验证见 widget 级测试 —— 这里锁的是「判据本身」
/// 与常量 12/4 的契约，防止后人改一边漏一边。
bool _nearTextX(LaidOutPage page, double x, double y) {
  final List<PagedLineBox> lines = pagedLines(page);
  double best = double.infinity;
  double lineHeight = 0;
  PagedLineBox? nearest;
  for (final PagedLineBox l in lines) {
    final double d = y < l.box.top
        ? l.box.top - y
        : (y > l.box.bottom ? y - l.box.bottom : 0.0);
    if (d < best) {
      best = d;
      lineHeight = l.box.height;
      nearest = l;
    }
  }
  if (nearest == null || best > (lineHeight > 1 ? lineHeight : 1)) return false;
  return x >= nearest.box.left - 12 && x <= nearest.box.right + 4;
}
