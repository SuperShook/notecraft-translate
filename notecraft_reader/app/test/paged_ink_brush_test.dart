// 分页舞台上的墨：墨被夹在纸内（数据 + 视觉两层），橡皮擦是**圆形笔刷**。
//
// 这两件事都是用户直接抱怨出来的：
//   7)「笔迹你忘了做限制，可以画出页面外」
//   8)「橡皮擦不是框选操作，它是一个笔刷！」
// 所以断言尽量落在**用户能看见的那两条性质**上：纸外的点一条都不许存；被刷圈
// 扫过的墨消失、没扫过的一条不动；换页后另一页的墨还在；半径改了擦除范围跟着变。

import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

/// 记录画布上出现过的矩形与圆，用来验几何。变换只考虑 canvas.scale（本层只用它）。
class _Probe implements Canvas {
  final List<ui.Rect> rects = <ui.Rect>[];
  final List<ui.Rect> circles = <ui.Rect>[];

  double k = 1;

  @override
  void save() {}

  @override
  void restore() => k = 1;

  @override
  void scale(double sx, [double? sy]) => k = sx;

  @override
  void drawRect(ui.Rect rect, Paint paint) => rects.add(_t(rect));

  @override
  void drawRRect(RRect rrect, Paint paint) => rects.add(_t(rrect.outerRect));

  @override
  void drawCircle(ui.Offset c, double r, Paint paint) =>
      circles.add(_t(ui.Rect.fromCircle(center: c, radius: r)));

  @override
  void drawLine(ui.Offset p1, ui.Offset p2, Paint paint) {}

  @override
  void drawPoints(ui.PointMode mode, List<ui.Offset> pts, Paint paint) {}

  @override
  void drawPath(ui.Path path, Paint paint) => rects.add(_t(path.getBounds()));

  ui.Rect _t(ui.Rect r) =>
      ui.Rect.fromLTWH(r.left * k, r.top * k, r.width * k, r.height * k);

  @override
  void noSuchMethod(Invocation invocation) {}
}

FreehandStroke inkOn(int page, List<ui.Offset> pts,
        {InkTool tool = InkTool.pen}) =>
    FreehandStroke(tool: tool, pane: 1, page: page, points: pts);

/// 一层纸上的墨层。纸的逻辑尺寸固定 400×600（point），显示尺寸 = 它 × scale。
Widget host(
  InkController c, {
  int page = 0,
  double scale = 1,
  double? eraserRadius,
}) =>
    MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 400 * scale,
          height: 600 * scale,
          child: PagedInkLayer(
            controller: c,
            pageIndex: page,
            pane: 1,
            scale: scale,
            inkColor: const Color(0xFF111111),
            accent: const Color(0xFFD97706),
            eraserRadius: eraserRadius,
          ),
        ),
      ),
    );

InkController penController() => InkController()
  ..enabled = true
  ..tool = InkTool.pen;

/// 默认测试画布只有 800×600，放大倍率下 400×600 的纸放不进去，纸会被父级夹扁 ——
/// 那样量到的「纸张尺寸」就不是这条用例要验的那个数。所以每条用例先把画布放大。
void bigCanvas(WidgetTester tester) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(3000, 3000);
  addTearDown(tester.view.reset);
}

void main() {
  // 这组测试用 startGesture 注入的事件默认 kind=touch（模拟手指）。
  // 「手指和笔功能分离」开关默认关（触摸当鼠标、不进墨层）会让这些手势
  // 全被识别器拒收 —— 测试里显式打开开关，保持「手指在纸上画」的原语义；
  // 真机的默认行为（关）由宿主测试另行覆盖。
  setUpAll(() => pagedTouchIsTouch = true);

  // 半径是全局设置：每条用例跑完还原，免得互相污染。
  tearDown(() => PagedEraserSettings.radius.value = kPagedEraserRadius);

  group('笔迹夹在纸内', () {
    // 契约变更（用户 2026-10-21）：「当笔迹超过页面范围时，断绝输入。
    // 只有后续的超链接笔可以豁免。」
    // 于是「把越界点夹回边界继续画」被废掉了 —— 那会在纸边拖出一条用户没画过
    // 的直线。现在越界当场收笔：纸内那一段留下，纸外一个点都不存。
    testWidgets('11. 拖出纸外即断笔：纸内部分保留、纸外一个点都不存（各倍率）',
        (WidgetTester tester) async {
      bigCanvas(tester);
      for (final double k in <double>[1.0, 2.0, 0.5]) {
        final InkController c = penController();
        await tester.pumpWidget(host(c, scale: k));

        // 纸是 400×600 point。屏幕坐标 (100k, 100k) 是纸内，之后拖到纸外老远。
        final TestGesture g =
            await tester.startGesture(Offset(100 * k, 100 * k));
        await g.moveTo(Offset(150 * k, 150 * k)); // 仍在纸内
        await tester.pump();
        await g.moveTo(Offset(-500 * k, -500 * k)); // 越界 → 断笔
        await tester.pump();
        await g.moveTo(Offset(2000 * k, 3000 * k)); // 越界之后不再加
        await g.up();
        await tester.pumpAndSettle();

        expect(c.strokeCount, 1, reason: '倍率 $k 下应当留下一条');
        final Stroke s = c.strokes.single;
        expect(s.points.first, const ui.Offset(100, 100),
            reason: '纸内的落笔点不该被动');
        for (final ui.Offset p in s.points) {
          expect(p.dx, inInclusiveRange(0, 400), reason: '倍率 $k 下 x 越界：$p');
          expect(p.dy, inInclusiveRange(0, 600), reason: '倍率 $k 下 y 越界：$p');
        }
        // 关键：最后一个点必须是**纸内那个**，而不是被夹到纸角的 (400,600)。
        expect(s.points.last, const ui.Offset(150, 150),
            reason: '越界即断：最后一个点停在越界之前那个纸内点上');
      }
    });

    testWidgets('12. 贴边落笔后拖出纸外：断在越界那一刻，不收在纸角',
        (WidgetTester tester) async {
      bigCanvas(tester);
      final InkController c = penController();
      await tester.pumpWidget(host(c));

      final TestGesture g = await tester.startGesture(const Offset(390, 590));
      await g.moveTo(const Offset(395, 595)); // 仍在纸内
      await tester.pump();
      await g.moveTo(const Offset(500, 700)); // 越界 → 断笔
      await g.up();
      await tester.pumpAndSettle();

      expect(c.strokeCount, 1);
      final Stroke s = c.strokes.single;
      expect(s.points.first, const ui.Offset(390, 590),
          reason: '纸内的起点原样保留');
      expect(s.points.last, const ui.Offset(395, 595),
          reason: '越界即断：一个纸外的像素都不许存，也不许夹到纸角');
    });

    testWidgets('13. 画面上也有与纸同圆角的裁剪（视觉那一半）',
        (WidgetTester tester) async {
      bigCanvas(tester);
      final InkController c = penController();
      await tester.pumpWidget(host(c));

      final Finder clip = find.descendant(
        of: find.byType(MouseRegion),
        matching: find.byType(ClipRRect),
      );
      expect(clip, findsWidgets, reason: '墨层要自己包一层裁剪');
      final ClipRRect r = tester.widget<ClipRRect>(clip.first);
      expect(r.borderRadius, kPagedPaperClip,
          reason: '圆角必须与纸一致（NRadius.r6），切方了会露出纸角外面的墨');
    });
  });

  group('橡皮擦 = 圆形笔刷', () {
    testWidgets('14. 沿轨迹擦掉被刷圈扫过的墨，没扫过的一条不动',
        (WidgetTester tester) async {
      bigCanvas(tester);
      final InkController c = penController();
      // 被扫过的：竖线 x=200，横着刷过去必然压到。
      c.commit(inkOn(0, <ui.Offset>[
        const ui.Offset(200, 400),
        const ui.Offset(200, 500),
      ]));
      // 没扫过的：离轨迹 150 point，远在半径之外。
      c.commit(inkOn(0, <ui.Offset>[
        const ui.Offset(100, 300),
        const ui.Offset(350, 300),
      ]));
      await tester.pumpWidget(host(c));

      c
        ..tool = InkTool.eraser
        ..eraserMode = EraserMode.stroke;
      await tester.pumpAndSettle();

      final TestGesture g = await tester.startGesture(const Offset(100, 450));
      await g.moveTo(const Offset(350, 450));
      await g.up();
      await tester.pumpAndSettle();

      expect(c.strokeCount, 1, reason: '只擦掉被刷圈扫过的那一条');
      expect(c.strokes.single.start, const ui.Offset(100, 300),
          reason: '远处那条必须原样留着');
    });

    testWidgets('15. 只擦本页（换页后另一页的墨还在）', (WidgetTester tester) async {
      bigCanvas(tester);
      final InkController c = penController();
      c.commit(inkOn(1, <ui.Offset>[
        const ui.Offset(200, 400),
        const ui.Offset(200, 500),
      ]));
      c.commit(inkOn(2, <ui.Offset>[
        const ui.Offset(200, 400),
        const ui.Offset(200, 500),
      ]));
      await tester.pumpWidget(host(c, page: 1));

      c.tool = InkTool.eraser;
      await tester.pumpAndSettle();

      final TestGesture g = await tester.startGesture(const Offset(150, 450));
      await g.moveTo(const Offset(260, 450));
      await g.up();
      await tester.pumpAndSettle();

      expect(c.strokeCount, 1, reason: '同一位置的两条，只该擦本页那一条');
      expect(c.strokes.single.page, 2, reason: '留下的是第 2 页那条');
    });

    testWidgets('16. 半径改了，擦除范围跟着变（同一个位置同一个手势）',
        (WidgetTester tester) async {
      bigCanvas(tester);
      // 墨在 x=200、y=400..440 的竖线上；笔刷走 y=455 的横线 ⇒ 最近距离 15 point。
      Future<int> strokesLeftAfterSweep(double radius) async {
        final InkController c = penController();
        c.commit(inkOn(0, <ui.Offset>[
          const ui.Offset(200, 400),
          const ui.Offset(200, 440),
        ]));
        await tester.pumpWidget(host(c, eraserRadius: radius));
        c.tool = InkTool.eraser;
        await tester.pumpAndSettle();

        final TestGesture g = await tester.startGesture(const Offset(100, 455));
        await g.moveTo(const Offset(350, 455));
        await g.up();
        await tester.pumpAndSettle();
        return c.strokeCount;
      }

      expect(await strokesLeftAfterSweep(8), 1, reason: '半径 8 < 15，够不着');
      expect(await strokesLeftAfterSweep(25), 0, reason: '半径 25 > 15，扫到了');
    });

    testWidgets('17. 半径的全局调整口生效（宿主以后接 UI 用这一个）',
        (WidgetTester tester) async {
      bigCanvas(tester);
      expect(PagedEraserSettings.setRadius(25), 25);
      // 非法值回落到默认，别把笔刷改成 0 让人以为橡皮坏了。
      expect(PagedEraserSettings.setRadius(double.nan), kPagedEraserRadius);
      expect(PagedEraserSettings.setRadius(-3), kPagedEraserRadius);

      PagedEraserSettings.setRadius(25);
      final InkController c = penController();
      c.commit(inkOn(0, <ui.Offset>[
        const ui.Offset(200, 400),
        const ui.Offset(200, 440),
      ]));
      await tester.pumpWidget(host(c));
      c.tool = InkTool.eraser;
      await tester.pumpAndSettle();

      final TestGesture g = await tester.startGesture(const Offset(100, 455));
      await g.moveTo(const Offset(350, 455));
      await g.up();
      await tester.pumpAndSettle();
      expect(c.strokeCount, 0, reason: '全局半径 25 生效，15 的距离被扫到');
    });

    testWidgets('18. block 档 = 布尔差：只把扫到的那一段从笔迹里挖掉',
        (WidgetTester tester) async {
      bigCanvas(tester);
      final InkController c = penController();
      // A 是一条横线，橡皮从中间竖着切过去 —— 布尔差会把它切成两段。
      c.commit(inkOn(0, <ui.Offset>[
        const ui.Offset(60, 100),
        const ui.Offset(160, 100),
      ]));
      // B 在远处：一条都不该动。
      c.commit(inkOn(0, <ui.Offset>[
        const ui.Offset(400, 300),
        const ui.Offset(460, 300),
      ]));
      await tester.pumpWidget(host(c));

      c
        ..tool = InkTool.eraser
        ..eraserMode = EraserMode.block;
      await tester.pumpAndSettle();

      final TestGesture g = await tester.startGesture(const Offset(110, 60));
      await g.moveTo(const Offset(110, 140));
      await g.up();
      await tester.pumpAndSettle();

      // **用户裁定更新**：block 档是遮罩擦除 —— 原始点列一个都不动，只往被
      // 擦的笔迹上追加擦除形状。早先这里是「切点重建几何」（布尔差），抬笔那
      // 一下会把整条笔迹重算成折线，用户看到的是「擦完笔迹变形了」。
      // 所以断言改成：条数不变（不是断成两段）、点列不变、被擦的那条多了形状。
      // 断言只钉「用户能看见的那条契约」：笔迹不被拆分、原始点列不被改写。
      // 「遮罩真的记下了形状」由 paged_ink_eraser_shape_test.dart 在控制器层
      // 直接钉（那里可以精确构造 sweep 与 blotAt，不依赖合成手势）。
      expect(c.strokeCount, 2, reason: '遮罩擦除不新增/不拆分笔迹');
      for (final Stroke s in c.strokes) {
        expect(s.points.length, 2, reason: '原始几何必须保持原样（这正是不变形的原因）');
      }
    });
  });

  group('橡皮的刷圈', () {
    PagedInkPainter painter({
      required ui.Offset? cursor,
      double eraserRadius = kPagedEraserRadius,
      double scale = 1,
    }) =>
        PagedInkPainter(
          strokes: const <Stroke>[],
          page: 0,
          pane: 1,
          scale: scale,
          inkColor: const Color(0xFF111111),
          highlightColor: const Color(0xFFFFD54F),
          accent: const Color(0xFFD97706),
          draft: null,
          draftTick: 0,
          revision: 0,
          eraserRadius: eraserRadius,
          cursor: cursor,
          // 这组用例测「橡皮圆环」的画法：位置由 cursor 决定，圆点/圆环由
          // cursorKind 决定（生产路径由 pagedCursorKind 推出）。
          cursorKind: PagedCursorKind.ring,
        );

    test('19. 只画 1px 描边（圈里是真挖空的洞，不再填色），半径 = 擦除半径', () {
      final _Probe probe = _Probe();
      painter(cursor: const ui.Offset(100, 150), eraserRadius: 12)
          .paint(probe, const ui.Size(400, 600));

      // **契约更新**：光标圈里现在是真挖空的洞（整页一层 + BlendMode.clear），
      // 再填一层半透明就会盖住「洞里没有墨」这条反馈。洞本身由
      // paged_ink_erase_cache_test 用真实光栅化数像素钉住。
      expect(probe.circles, hasLength(1), reason: '只留一层描边');
      for (final ui.Rect r in probe.circles) {
        expect(r.center, const ui.Offset(100, 150));
        expect(r.width / 2, closeTo(12, 0.01),
            reason: '圈的半径必须等于擦除半径，否则这个圈是骗人的');
      }
    });

    test('20. 不拿橡皮（没有光标位置）时一个圈都不画', () {
      final _Probe probe = _Probe();
      painter(cursor: null).paint(probe, const ui.Size(400, 600));
      expect(probe.circles, isEmpty);
    });

    testWidgets('21. 鼠标悬停时记下位置（拿笔时不画圈）',
        (WidgetTester tester) async {
      bigCanvas(tester);
      final InkController c = penController();
      await tester.pumpWidget(host(c, scale: 2));

      PagedInkPainter currentPainter() {
        final CustomPaint paint = tester.widget<CustomPaint>(
          find.byWidgetPredicate(
              (Widget w) => w is CustomPaint && w.painter is PagedInkPainter),
        );
        return paint.painter! as PagedInkPainter;
      }

      final TestGesture mouse =
          await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(10, 10));
      addTearDown(mouse.removePointer);

      // 笔模式：悬停**不再是「没有圈」**，而是「画笔尖圆点」——
      // 2026-10-27 用户裁定：笔模式下系统光标隐藏，改由墨层画半透明的
      // 笔尖圆点（Surface 那种）。位置要记，但 painter 拿到 penCursorDot=true
      //（画笔尖点，不是橡皮那个大刷圈）。
      await mouse.moveTo(const Offset(400, 600));
      await tester.pumpAndSettle();
      expect(currentPainter().cursorSource?.call(), const ui.Offset(200, 300),
          reason: '笔尖圆点要跟着指针');
      expect(currentPainter().penCursorDot, isTrue,
          reason: '笔模式画的是笔尖点，不是橡皮刷圈');

      c.tool = InkTool.eraser;
      await tester.pumpAndSettle();
      await mouse.moveTo(const Offset(400, 600));
      await tester.pumpAndSettle();
      // 本地像素 (400,600) ÷ 倍率 2 = 纸张坐标 (200,300)。
      expect(currentPainter().cursorSource?.call(), const ui.Offset(200, 300));
      expect(currentPainter().penCursorDot, isFalse,
          reason: '橡皮画的是大圈（笔刷半径），不是笔尖点');

      // 拖出纸外：鼠标离开本层会触发 onExit，圆环收起 —— 停在纸边上像残留。
      await mouse.moveTo(const Offset(4000, 6000));
      await tester.pumpAndSettle();
      expect(currentPainter().cursorSource?.call(), isNull, reason: '离开纸面就不该再留着圈');
    });

    testWidgets('22. 按住拖动时圆环跟着走（只用 hover 会定住不动）',
        (WidgetTester tester) async {
      bigCanvas(tester);
      final InkController c = penController();
      await tester.pumpWidget(host(c, scale: 2));

      c.tool = InkTool.eraser;
      await tester.pumpAndSettle();

      PagedInkPainter currentPainter() {
        final CustomPaint paint = tester.widget<CustomPaint>(
          find.byWidgetPredicate(
              (Widget w) => w is CustomPaint && w.painter is PagedInkPainter),
        );
        return paint.painter! as PagedInkPainter;
      }

      final TestGesture g = await tester.startGesture(const Offset(200, 200));
      await g.moveTo(const Offset(600, 400));
      await tester.pump();
      // 按下之后 onHover 不再来，圆环只能靠 pan 回调更新。
      expect(currentPainter().cursorSource?.call(), const ui.Offset(300, 200));
      await g.up();
      await tester.pumpAndSettle();
    });
  });
}
