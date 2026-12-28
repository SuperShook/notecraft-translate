// 分页舞台上「拿笔不出墨」的回归测试。
//
// 这是一次真实翻车：纸那层 Stack 的次序是「纸 / 标记 / 墨层 / 选择层」—— 选择层
// 在最上面，而它外面包着 MouseRegion（默认 opaque: true）与 RawGestureDetector
// （translucent）。命中测试到选择层就停了，底下的墨层一个指针都收不到。
//
// 症状极具欺骗性：墨层自己的一切都对（判据对、尺寸对、夹纸对），单测全绿，
// 因为那些测试把 PagedInkLayer 单独挂在树上，**从来没有经过这个 Stack**。
// 所以这里不测墨层自己，测的是**挂载处**：同一个 Stack、同一个次序。
//
// 复现过一次的判据：叠上选择层，一次拖动 strokes 从 1 变 0。

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

/// 宿主 [penLayerActive] 的同一条判据（本仓库只认 drawsInk）。
bool hostPenLayerActive(InkTool tool) => tool.drawsInk;

/// 宿主 [_setTool] 的同一条链：改工具 + 由工具派生 enabled。
void hostSetTool(InkController c, InkTool t) {
  c.tool = t;
  c.enabled = hostPenLayerActive(t);
}

/// 复刻 _pagedPaper 的 Stack：纸 / 墨层 / 选择层（选择层在最上）。
///
/// [selectionIgnoring] 用来模拟挂载处那道闸 —— 修好之后宿主传
/// `!pagedPointerRouting(tool).selection`，让该让开的那一层整片退出命中测试。
Widget paperStack(
  InkController c, {
  required bool selectionIgnoring,
  int page = 0,
  double scale = 1,
}) {
  return MaterialApp(
    home: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: 400 * scale,
        height: 600 * scale,
        child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            const Positioned.fill(child: ColoredBox(color: Color(0xFFFFFFFF))),
            Positioned.fill(
              child: PagedInkLayer(
                controller: c,
                pageIndex: page,
                pane: 1,
                scale: scale,
                inkColor: const Color(0xFF111111),
                accent: const Color(0xFFD97706),
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                ignoring: selectionIgnoring,
                child: SelectionChrome(),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 选择层的**指针外壳**：RawGestureDetector(translucent) > MouseRegion(opaque)。
///
/// 真 PagedPaperSelectionLayer 需要 EpubBookSource，这里只复刻它在树上的
/// 布局位置与那两个会把命中测试截断的属性 —— 出问题的正是它们。
class SelectionChrome extends StatelessWidget {
  const SelectionChrome({super.key});

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: const <Type, GestureRecognizerFactory>{},
      child: MouseRegion(
        onHover: (_) {},
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) {},
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

void bigCanvas(WidgetTester tester) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(3000, 3000);
  addTearDown(tester.view.reset);
}

void main() {
  // 同 paged_ink_brush_test：startGesture 默认 kind=touch，「手指和笔
  // 功能分离」默认关会拒收这些手势 —— 测试显式打开，保持原语义。
  setUpAll(() => pagedTouchIsTouch = true);
  group('墨层与选择层叠在一起时的指针归属', () {
    testWidgets('23. 选择层张开命中测试会把墨层挡死（这就是那个 bug 本身）',
        (WidgetTester tester) async {
      bigCanvas(tester);
      final InkController c = InkController();
      hostSetTool(c, InkTool.pen);
      await tester.pumpWidget(paperStack(c, selectionIgnoring: false));
      await tester.pumpAndSettle();

      final TestGesture g = await tester.startGesture(const Offset(100, 100));
      await g.moveTo(const Offset(200, 200));
      await g.up();
      await tester.pumpAndSettle();

      expect(c.strokeCount, 0,
          reason: '选择层没让开时墨层收不到指针 —— 这条用例是 bug 的活证据；'
              '修好之后它仍然成立，说明闸门确实在起作用，不是碰巧');
    });

    testWidgets('24. 让开选择层之后，同一棵树拿笔一定出墨', (WidgetTester tester) async {
      bigCanvas(tester);
      for (final double scale in <double>[1.0, 2.0, 0.5]) {
        final InkController c = InkController();
        hostSetTool(c, InkTool.pen);
        await tester.pumpWidget(
          paperStack(c, selectionIgnoring: true, scale: scale),
        );
        await tester.pumpAndSettle();

        final TestGesture g =
            await tester.startGesture(Offset(100 * scale, 100 * scale));
        await g.moveTo(Offset(200 * scale, 200 * scale));
        await g.up();
        await tester.pumpAndSettle();

        expect(c.strokeCount, 1, reason: '倍率 ${scale} 下拿笔必须出墨');
      }
    });

    testWidgets('25. 拿橡皮时也让开选择层，擦得掉', (WidgetTester tester) async {
      bigCanvas(tester);
      final InkController c = InkController();
      c.commit(FreehandStroke(
        tool: InkTool.pen,
        pane: 1,
        page: 0,
        points: <ui.Offset>[
          const ui.Offset(200, 400),
          const ui.Offset(200, 500),
        ],
      ));
      hostSetTool(c, InkTool.eraser);
      await tester.pumpWidget(paperStack(c, selectionIgnoring: true));
      await tester.pumpAndSettle();

      final TestGesture g = await tester.startGesture(const Offset(100, 450));
      await g.moveTo(const Offset(350, 450));
      await g.up();
      await tester.pumpAndSettle();

      expect(c.strokeCount, 0, reason: '橡皮也得真吃得到指针');
    });

    testWidgets('26. 判据只有一个：每个工具下两层恰好一层接指针',
        (WidgetTester tester) async {
      for (final InkTool t in InkTool.values) {
        final PagedPointerRouting r = pagedPointerRouting(t);
        expect(r.selection != r.ink, isTrue,
            reason: '两层同时接或同时不接：${t.name}');
      }
    });
  });

  group('工具链与笔模式', () {
    test('27. 宿主 _onTool(pen) 之后 enabled 为 true（笔才吃得到指针）', () {
      final InkController c = InkController();
      expect(c.enabled, isFalse, reason: '默认关：宿主挂上墨层不该立刻抢走指针');

      hostSetTool(c, InkTool.pen);
      expect(c.tool, InkTool.pen);
      expect(c.enabled, isTrue, reason: '拿笔 = 墨层吃指针');

      hostSetTool(c, InkTool.select);
      expect(c.enabled, isFalse, reason: '换回指针就该让开');

      hostSetTool(c, InkTool.highlighter);
      expect(c.enabled, isTrue, reason: '产墨类都该开');
    });

    test('28. 产墨类与橡皮都归墨层，其余归选择层', () {
      for (final InkTool t in <InkTool>[
        InkTool.pen,
        InkTool.highlighter,
        InkTool.line,
        InkTool.rect,
        InkTool.oval,
        InkTool.lasso,
        InkTool.eraser,
      ]) {
        expect(pagedPointerRouting(t).ink, isTrue,
            reason: '${t.name} 应当由墨层接指针（_passThrough 因此为 false）');
      }
    });
  });

  group('笔迹夹在纸内不把墨夹没', () {
    test('29. 量不到纸（0 / 非有限）时不夹，别把墨挤成一个点（回归）', () {
      // 这一条是「画了但什么都看不见」那个症状的根：纸面积若被算成 0，
      // 每个点都会被 clamp 到 (0,0)，一整笔塌成一个点。
      const ui.Offset p = ui.Offset(120, 340);
      for (final ui.Size bad in <ui.Size>[
        ui.Size.zero,
        const ui.Size(0, 600),
        const ui.Size(400, 0),
        const ui.Size(-5, 600),
        const ui.Size(double.infinity, 600),
        const ui.Size(double.nan, 600),
      ]) {
        expect(pagedClampToPaper(p, bad), p,
            reason: '纸尺寸 $bad 不可用时必须原样放行');
      }

      // 正常纸才夹。
      const ui.Size paper = ui.Size(400, 600);
      expect(pagedClampToPaper(const ui.Offset(-30, 900), paper),
          const ui.Offset(0, 600));
      expect(pagedClampToPaper(const ui.Offset(120, 340), paper),
          const ui.Offset(120, 340), reason: '纸内的点不该被动');
      expect(pagedClampToPaper(const ui.Offset(400, 600), paper),
          const ui.Offset(400, 600), reason: '边界上就停住');
    });

    testWidgets('30. 显式给 paperSize 时按它夹，不依赖实测',
        (WidgetTester tester) async {
      bigCanvas(tester);
      final InkController c = InkController();
      hostSetTool(c, InkTool.pen);
      await tester.pumpWidget(MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 800,
            height: 1200,
            child: PagedInkLayer(
              controller: c,
              pageIndex: 0,
              pane: 1,
              scale: 2,
              inkColor: const Color(0xFF111111),
              accent: const Color(0xFFD97706),
              // 纸上 400×600 点，显示倍率 2 ⇒ 本层 800×1200。
              paperSize: const ui.Size(400, 600),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final TestGesture g = await tester.startGesture(const Offset(200, 200));
      await g.moveTo(const Offset(300, 300)); // 纸内（倍率 2 ⇒ 纸上 (150,150)）
      await tester.pump();
      await g.moveTo(const Offset(5000, 5000)); // 越界 → 断笔
      await g.up();
      await tester.pumpAndSettle();

      // 契约变更：越界即断，不再把点夹到纸角。上界仍是**纸张 point**（400×600），
      // 但最后一个点应停在越界之前那个纸内点上。
      expect(c.strokes.single.points.last, const ui.Offset(150, 150),
          reason: '越界即断：最后一点是越界前的纸内点（纸张坐标，不是显示像素）');
    });
  });

  group('蓝点在所有档位都看得见', () {
    PagedMark markWithSpan(double span) => PagedMark(
          segments: <PagedMarkSegment>[
            PagedMarkSegment(
              page: 0,
              rects: <ui.Rect>[ui.Rect.fromLTWH(100, 200, span, 18)],
            ),
          ],
          text: 'word',
          style: PagedMarkStyle.highlighter,
          color: const Color(0xFFFFD54F),
        );

    test('31. 六档的典型倍率下两个蓝点都在', () {
      const Map<String, double> cases = <String, double>{
        'single': 2.4,
        'spread': 1.5,
        'split': 1.0,
        'singleScroll': 0.8,
        'spreadScroll': 0.6,
        'splitHorizontal': 0.4,
      };
      for (final MapEntry<String, double> e in cases.entries) {
        final PagedMarkEdgeHandles? h =
            pagedMarkEdgeHandles(markWithSpan(120), 0, e.value);
        expect(h, isNotNull, reason: '${e.key} 档该有把手');
        expect(h!.endVisible, isTrue,
            reason: '${e.key} 档（k=${e.value}）两个蓝点都要在');
      }
    });

    test('32. 点确实画在画布上，半径比旧值大且有白描边', () {
      final DotProbe probe = DotProbe();
      PagedMarkHandlesPainter(
        mark: markWithSpan(120),
        page: 0,
        scale: 1.5,
        accent: const Color(0xFF2563EB),
        hovered: PagedMarkHandle.none,
        previewRects: null,
        previewHandle: PagedMarkHandle.none,
      ).paint(probe, const ui.Size(600, 800));

      // 一个点 = 两次绘制（白底 + 蓝环），两个点 = 4。
      expect(probe.circles.length, 4);
      final Set<double> xs =
          probe.circles.map((ui.Rect r) => r.center.dx).toSet();
      expect(xs.length, 2, reason: '两个蓝点必须画在两个不同的位置');
      // 白底那圈半径 = 点半径 + 1（多出来的 1px 就是白描边）。
      final double outer = probe.circles.first.width / 2;
      expect(outer, closeTo(kPagedMarkHandleRadiusPx + 1.0, 0.01),
          reason: '白底比蓝点半径大 1px，那一圈就是白描边');
      // 蓝环画在 r-1 上，落在外圈里面。
      final double inner = probe.circles[1].width / 2;
      expect(inner, closeTo(kPagedMarkHandleRadiusPx - 1.0, 0.01),
          reason: '蓝环往里收 1px，白色的外圈才露得出来');
      // 可见性现在靠两件事，不再靠把半径越调越大：
      //   ① 半径 5.5 + 1px 白描边（外圈半径 6.5）；
      //   ② 圆心在文字外侧 gap 之外（见 kPagedMarkHandleGapPx）——
      //      压在字上的点看着像「字的装饰」，挪到留白里才像把手。
      expect(kPagedMarkHandleRadiusPx, greaterThanOrEqualTo(5.5));
      expect(kPagedMarkHandleGapPx, greaterThan(0),
          reason: '圆心必须离开文字边缘，否则点会压字（用户报的影响阅读）');
    });

    test('33. 选中态为空时一个点都不画（拿笔时不该冒出拖不动的把手）', () {
      final DotProbe probe = DotProbe();
      PagedMarkHandlesPainter(
        mark: null,
        page: 0,
        scale: 1.5,
        accent: const Color(0xFF2563EB),
        hovered: PagedMarkHandle.none,
        previewRects: null,
        previewHandle: PagedMarkHandle.none,
      ).paint(probe, const ui.Size(600, 800));
      expect(probe.circles, isEmpty);
    });
  });
}

/// 只记圆的探针。
class DotProbe implements Canvas {
  final List<ui.Rect> circles = <ui.Rect>[];

  @override
  void drawCircle(ui.Offset c, double r, Paint paint) =>
      circles.add(ui.Rect.fromCircle(center: c, radius: r));

  @override
  void drawLine(ui.Offset p1, ui.Offset p2, Paint paint) {}

  @override
  void noSuchMethod(Invocation invocation) {}
}
