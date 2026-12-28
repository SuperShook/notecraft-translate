// 分页舞台上的墨：页身份、纸张坐标、按页擦除。
//
// 这一层最容易悄悄错的地方是「看着对，换了页才发现串了」—— 所以断言尽量落在
// **几何等价**上：同一份墨在它自己那页画出来的矩形，必须等于「纸张坐标 × 倍率」
// 这条独立算式的值；换到别页必须一条都不画。
//
// 撤销栈只有一条（InkController），这里也顺带锁住「分页落笔 → 全局撤销」仍然
// 是同一条路：撤掉的是最后落的那一笔，不管它落在第几页。

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

/// 记录画布上出现过的**矩形**（含被 canvas.scale 变换过的），用来验几何。
class _Probe implements Canvas {
  final List<ui.Rect> rects = <ui.Rect>[];
  final List<ui.Offset> points = <ui.Offset>[];
  final List<ui.Path> paths = <ui.Path>[];
  final List<ui.PointMode> pointModes = <ui.PointMode>[];

  /// 当前画布变换（这里只会出现 canvas.scale）。
  double k = 1;

  @override
  void save() {}

  @override
  void restore() {
    k = 1;
  }

  @override
  @override
  void scale(double sx, [double? sy]) {
    k = sx;
  }

  ui.Rect _t(ui.Rect r) =>
      ui.Rect.fromLTWH(r.left * k, r.top * k, r.width * k, r.height * k);

  @override
  void drawRect(ui.Rect rect, Paint paint) => rects.add(_t(rect));

  @override
  void drawRRect(RRect rrect, Paint paint) => rects.add(_t(rrect.outerRect));

  @override
  void drawLine(ui.Offset p1, ui.Offset p2, Paint paint) {
    points
      ..add(ui.Offset(p1.dx * k, p1.dy * k))
      ..add(ui.Offset(p2.dx * k, p2.dy * k));
  }

  @override
  void drawPoints(ui.PointMode mode, List<ui.Offset> pts, Paint paint) {
    pointModes.add(mode);
    for (final ui.Offset p in pts) {
      points.add(ui.Offset(p.dx * k, p.dy * k));
    }
  }

  @override
  void drawPath(ui.Path path, Paint paint) {
    paths.add(path);
    final ui.Rect b = path.getBounds();
    rects.add(_t(b));
  }

  @override
  void noSuchMethod(Invocation invocation) {}
}

/// 一条落在 [page] 上、纸张坐标的横线。
FreehandStroke inkOn(int page, List<ui.Offset> pts, {InkTool tool = InkTool.pen}) =>
    FreehandStroke(tool: tool, pane: 1, page: page, points: pts);

void main() {
  // 同 paged_ink_brush_test：startGesture 默认 kind=touch，「手指和笔
  // 功能分离」默认关会拒收这些手势 —— 测试显式打开，保持原语义。
  setUpAll(() => pagedTouchIsTouch = true);
  group('PagedInkPainter 的页过滤与几何', () {
    final FreehandStroke s = inkOn(3, <ui.Offset>[
      const ui.Offset(10, 20),
      const ui.Offset(110, 20),
    ]);

    PagedInkPainter painter({
      required int page,
      required double scale,
      List<Stroke>? strokes,
    }) =>
        PagedInkPainter(
          strokes: strokes ?? <Stroke>[s],
          page: page,
          pane: 1,
          scale: scale,
          inkColor: const Color(0xFF111111),
          highlightColor: const Color(0xFFFFD54F),
          accent: const Color(0xFFD97706),
          draft: null,
          draftTick: 0,
          revision: 0,
          // 这组用例用探针画布断言「出现了哪些绘制调用」；出缓存时第一次录的
          // 是 PictureRecorder，探针看不到内层。关掉缓存，它们测的仍是几何。
          // 缓存本身的正确性由 paged_ink_picture_cache_test 用真实光栅化钉住。
          useCache: false,
        );

    test('1. 墨在它自己的页上画出来，几何 = 纸张坐标 × 倍率', () {
      for (final double k in <double>[1.0, 1.5, 2.4]) {
        final _Probe probe = _Probe();
        painter(page: 3, scale: k).paint(probe, const ui.Size(600, 800));
        expect(probe.rects, hasLength(1), reason: '倍率 $k 下应当正好画一条');
        // 独立算式：纸张 x=10..110、y=20，乘倍率。
        expect(probe.rects.single.left, closeTo(10 * k, 0.01));
        expect(probe.rects.single.right, closeTo(110 * k, 0.01));
        expect(probe.rects.single.top, closeTo(20 * k, 0.01));
      }
    });

    test('2. 换到相邻页：一条都不画', () {
      for (final int other in <int>[0, 2, 4, 99]) {
        final _Probe probe = _Probe();
        painter(page: other, scale: 1).paint(probe, const ui.Size(600, 800));
        expect(probe.rects, isEmpty, reason: '第 $other 页不该出现第 3 页的墨');
        expect(probe.points, isEmpty);
      }
    });

    test('3. 转回原页仍在原位（换页往返后几何完全等价）', () {
      final _Probe first = _Probe();
      painter(page: 3, scale: 1.5).paint(first, const ui.Size(600, 800));
      final ui.Rect before = first.rects.single;

      // 「换走再换回来」只改变画哪一页，不改变那条笔迹本身。
      painter(page: 4, scale: 1.5).paint(_Probe(), const ui.Size(600, 800));
      final _Probe again = _Probe();
      painter(page: 3, scale: 1.5).paint(again, const ui.Size(600, 800));

      expect(again.rects.single, before);
    });

    test('4. 没有页身份的墨（连续流 / PDF）在分页舞台上一律不画', () {
      final FreehandStroke legacy =
          FreehandStroke(tool: InkTool.pen, pane: 1, points: const <ui.Offset>[
        ui.Offset(10, 10),
        ui.Offset(60, 10),
      ]);
      final _Probe probe = _Probe();
      painter(page: 0, scale: 1, strokes: <Stroke>[legacy])
          .paint(probe, const ui.Size(600, 800));
      expect(legacy.page, isNull);
      expect(probe.rects, isEmpty);
    });
  });

  group('EraserSweep 的页范围', () {
    test('5. 带页的扫掠只擦本页，带 null 的仍是老口径（只看窗格）', () {
      final FreehandStroke a = inkOn(1, <ui.Offset>[
        const ui.Offset(10, 10),
        const ui.Offset(30, 10),
      ]);
      final FreehandStroke b = inkOn(2, <ui.Offset>[
        const ui.Offset(10, 10),
        const ui.Offset(30, 10),
      ]);
      final List<Stroke> all = <Stroke>[a, b];
      final List<ui.Offset> sweep = <ui.Offset>[
        const ui.Offset(0, 0),
        const ui.Offset(60, 60),
      ];

      final List<Stroke> onPage1 = eraserTargets(
        sweep: EraserSweep(pane: 1, page: 1, points: sweep),
        candidates: all,
        mode: EraserMode.block,
      );
      expect(onPage1, <Stroke>[a], reason: '只能擦第 1 页那一条');

      // 不带页 = 老行为：同一个窗格里的两条都在范围内。
      final List<Stroke> legacySweep = eraserTargets(
        sweep: EraserSweep(pane: 1, points: sweep),
        candidates: all,
        mode: EraserMode.block,
      );
      expect(legacySweep, <Stroke>[a, b], reason: '不传页时行为必须与今天一致');
    });
  });

  group('PagedInkLayer 控件', () {
    Widget host(InkController c, {int page = 0, double scale = 1}) =>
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
              ),
            ),
          ),
        );

    testWidgets('6. 在纸上落笔 → 存的是纸张坐标并带上页号', (WidgetTester tester) async {
      const double k = 2.0;
      final InkController c = InkController()
        ..enabled = true
        ..tool = InkTool.pen;
      await tester.pumpWidget(host(c, page: 7, scale: k));

      // 屏幕上拖 (40,60) → (140,60)，倍率 2 ⇒ 纸上 (20,30) → (70,30)。
      final TestGesture g = await tester.startGesture(const Offset(40, 60));
      await g.moveTo(const Offset(140, 60));
      await g.up();
      await tester.pumpAndSettle();

      expect(c.strokeCount, 1);
      final Stroke s = c.strokes.single;
      expect(s.page, 7, reason: '分页的墨必须记住自己在第几页');
      expect(s.pane, 1, reason: '分页舞台上每页都是一格');
      expect(s.start.dx, closeTo(20, 0.001));
      expect(s.start.dy, closeTo(30, 0.001));
      expect(s.end.dx, closeTo(70, 0.001));
    });

    testWidgets('7. 撤销 / 重做是同一条全局栈', (WidgetTester tester) async {
      final InkController c = InkController()
        ..enabled = true
        ..tool = InkTool.pen;
      await tester.pumpWidget(host(c, page: 2));

      for (int i = 0; i < 2; i++) {
        final TestGesture g = await tester.startGesture(
            Offset(20.0 + i * 10, 20));
        await g.moveTo(Offset(120.0 + i * 10, 20));
        await g.up();
        await tester.pumpAndSettle();
      }
      expect(c.strokeCount, 2);

      c.undo();
      expect(c.strokeCount, 1, reason: '撤的是最后落的那一笔');
      c.undo();
      expect(c.strokeCount, 0);
      c.redo();
      c.redo();
      expect(c.strokeCount, 2, reason: '重做把两步都放回来');
    });

    // 语义说明：block 档现在是**布尔差**（挖掉扫到的段），本用例要验的是
    // 「擦除只影响当前页」这个范围判据，所以用整条擦的那一档（stroke）。
    testWidgets('8. 橡皮擦只能擦本页的墨', (WidgetTester tester) async {
      final InkController c = InkController()
        ..enabled = true
        ..tool = InkTool.pen;
      // 第 1 页与第 2 页同一位置各一条。
      c.commit(inkOn(1, <ui.Offset>[
        const ui.Offset(10, 10),
        const ui.Offset(30, 10),
      ]));
      c.commit(inkOn(2, <ui.Offset>[
        const ui.Offset(10, 10),
        const ui.Offset(30, 10),
      ]));
      await tester.pumpWidget(host(c, page: 1));

      c
        ..tool = InkTool.eraser
        ..eraserMode = EraserMode.stroke;
      await tester.pumpAndSettle();

      final TestGesture g = await tester.startGesture(const Offset(0, 0));
      await g.moveTo(const Offset(60, 60));
      await g.up();
      await tester.pumpAndSettle();

      expect(c.strokeCount, 1, reason: '只该擦掉第 1 页那一条');
      expect(c.strokes.single.page, 2, reason: '留下的必须是第 2 页那条');
    });

    testWidgets('9. 拿着选择工具时墨层让开（不产墨）', (WidgetTester tester) async {
      final InkController c = InkController()
        ..enabled = false
        ..tool = InkTool.select;
      await tester.pumpWidget(host(c));
      final TestGesture g = await tester.startGesture(const Offset(20, 20));
      await g.moveTo(const Offset(120, 20));
      await g.up();
      await tester.pumpAndSettle();
      expect(c.strokeCount, 0);
    });

    testWidgets('10. 缩放之后同一份墨跟着倍率走，不漂', (WidgetTester tester) async {
      final InkController c = InkController()
        ..enabled = true
        ..tool = InkTool.pen;
      final FreehandStroke stroke = inkOn(0, <ui.Offset>[
        const ui.Offset(10, 20),
        const ui.Offset(60, 20),
      ]);
      c.commit(stroke);

      Future<ui.Rect> rectAt(double k) async {
        await tester.pumpWidget(host(c, scale: k));
        await tester.pumpAndSettle();
        final _Probe probe = _Probe();
        PagedInkPainter(
          strokes: c.strokes,
          page: 0,
          pane: 1,
          scale: k,
          inkColor: const Color(0xFF111111),
          highlightColor: const Color(0xFFFFD54F),
          accent: const Color(0xFFD97706),
          draft: null,
          draftTick: 0,
          revision: c.revision,
          useCache: false,
        ).paint(probe, const ui.Size(400, 600));
        return probe.rects.single;
      }

      final ui.Rect at1 = await rectAt(1);
      final ui.Rect at2 = await rectAt(2);
      expect(at2.left, closeTo(at1.left * 2, 0.01));
      expect(at2.right, closeTo(at1.right * 2, 0.01));
      expect(at2.top, closeTo(at1.top * 2, 0.01));
    });
  });
}
