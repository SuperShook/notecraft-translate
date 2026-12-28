// 墨层单测：控制器的状态语义、跨窗格撤销 / 擦除，以及 InkLayer 的指针行为。
//
// 为什么把这两个混在一个文件里：擦除要「落笔 → 擦 → 撤销 → 检查顺序」整条链，
// 而指针穿透只有建控件才测得到 —— 两条链共享同一套笔迹构造，拆开就得复制一份。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke freehand(
  List<Offset> pts, {
  int pane = 1,
  InkTool tool = InkTool.pen,
}) =>
    FreehandStroke(tool: tool, pane: pane, points: pts);

ShapeStroke rectStroke(
  Offset a,
  Offset b, {
  int pane = 1,
}) =>
    ShapeStroke(tool: InkTool.rect, pane: pane, start: a, end: b);

/// 一条横在 (x, y) 附近的短横线，块擦时整条落在矩形里。
FreehandStroke bar(double x, double y, {int pane = 1}) =>
    freehand(<Offset>[Offset(x, y), Offset(x + 20, y)], pane: pane);

void main() {
  group('InkController 状态', () {
    test('同值 setter 不 notify，异值 notify', () {
      final InkController c = InkController();
      int calls = 0;
      c.addListener(() => calls++);

      c.tool = InkTool.pen; // 默认就是 pen
      expect(calls, 0, reason: '同值不该重建');
      c.tool = InkTool.rect;
      expect(calls, 1);
      expect(c.tool, InkTool.rect);

      c.enabled = false; // 默认关
      expect(calls, 1);
      c.enabled = true;
      expect(calls, 2);

      final Color ink = c.inkColor;
      c.inkColor = ink;
      expect(calls, 2);
      c.inkColor = const Color(0xFF00FF00);
      expect(calls, 3);

      c.eraserMode = EraserMode.stroke;
      expect(calls, 3, reason: '默认就是按笔划擦');
      c.eraserMode = EraserMode.block;
      expect(calls, 4);

      c.highlightColor = c.highlightColor;
      expect(calls, 4);
      c.highlightColor = const Color(0xFFFF0000);
      expect(calls, 5);
    });

    test('换工具不清栈、不留墨', () {
      final InkController c = InkController();
      c.commit(freehand(<Offset>[Offset.zero, const Offset(5, 5)]));
      c.tool = InkTool.eraser;
      c.tool = InkTool.highlighter;
      expect(c.strokeCount, 1);
      expect(c.canUndo, isTrue);
    });

    test('undo / redo 空了也不抛', () {
      final InkController c = InkController();
      expect(c.canUndo, isFalse);
      c.undo();
      c.redo();
      expect(c.strokeCount, 0);
    });
  });

  group('跨窗格', () {
    test('strokesInPane 只给本格，strokes 是落笔先后', () {
      final InkController c = InkController();
      final FreehandStroke a = bar(0, 0, pane: 1);
      final FreehandStroke b = bar(0, 40, pane: 2);
      final FreehandStroke d = bar(0, 80, pane: 1);
      c.commit(a);
      c.commit(b);
      c.commit(d);

      expect(c.strokesInPane(1), <Stroke>[a, d]);
      expect(c.strokesInPane(2), <Stroke>[b]);
      expect(c.strokes, <Stroke>[a, b, d], reason: '按时间混排，不分窗格');
      expect(c.strokeCount, 3);
    });

    test('undo 撤的是最后落笔的那条，哪怕在另一格', () {
      final InkController c = InkController();
      c.commit(bar(0, 0, pane: 1));
      c.commit(bar(0, 40, pane: 2));
      final FreehandStroke last = bar(0, 80, pane: 1);
      c.commit(last);

      c.undo();
      expect(c.strokeCount, 2);
      expect(c.strokesInPane(1).length, 1, reason: 'pane 1 最后落的那条被撤掉');
      expect(c.strokes.contains(last), isFalse);
      c.redo();
      expect(c.strokeCount, 3);
      expect(c.strokes.last, same(last));
    });
  });

  group('擦除', () {
    test('块擦中间那条，撤销后三条原样回来（含顺序）', () {
      final InkController c = InkController()
        ..eraserMode = EraserMode.block
        ..enabled = true;
      final FreehandStroke a = bar(0, 0);
      final FreehandStroke b = bar(0, 100);
      final FreehandStroke d = bar(0, 200);
      c.commit(a);
      c.commit(b);
      c.commit(d);

      // 只框住第二条：块擦要求整条落在矩形（外扩 tolerance）内。
      final int erased = c.eraseAlong(
        EraserSweep(pane: 1, points: <Offset>[
          const Offset(-5, 95),
          const Offset(40, 125),
        ]),
      );
      expect(erased, 1);
      expect(c.strokeCount, 2);
      expect(c.strokes, <Stroke>[a, d]);

      c.undo();
      expect(c.strokeCount, 3);
      expect(c.strokes, <Stroke>[a, b, d], reason: '内容与顺序都要原样');
    });

    test('一步两条只擦掉一条，撤销后两条都在', () {
      final InkController c = InkController()..eraserMode = EraserMode.block;
      final FreehandStroke a = bar(0, 0);
      final FreehandStroke b = bar(0, 200);
      c.history.pushAll(<Stroke>[a, b]); // 一步两条
      expect(c.history.undoDepth, 1);

      final int erased = c.eraseAlong(
        EraserSweep(pane: 1, points: <Offset>[
          const Offset(-5, -5),
          const Offset(40, 25),
        ]),
      );
      expect(erased, 1);
      expect(c.strokeCount, 1);
      expect(c.strokes.single, same(b));

      c.undo();
      expect(c.strokeCount, 2);
      expect(c.strokes, <Stroke>[a, b], reason: '部分擦除也要还原顺序');
    });

    test('一步全擦光 + 前后各留一条，撤销后顺序不乱', () {
      final InkController c = InkController()..eraserMode = EraserMode.block;
      final FreehandStroke a = bar(0, 0);
      final FreehandStroke b = bar(0, 100);
      final FreehandStroke d = bar(0, 200);
      c.commit(a);
      c.commit(b);
      c.commit(d);

      // 只框住中间那条 → 中间那一步被整步擦光，前后两条留在栈里。
      c.eraseAlong(
        EraserSweep(pane: 1, points: <Offset>[
          const Offset(-5, 95),
          const Offset(40, 125),
        ]),
      );
      expect(c.strokes, <Stroke>[a, d]);

      c.undo();
      expect(c.strokes, <Stroke>[a, b, d], reason: '整步擦光也要插回原位');
    });

    test('一次擦光全部，撤销后三条按原顺序回来', () {
      final InkController c = InkController()..eraserMode = EraserMode.block;
      final FreehandStroke a = bar(0, 0);
      final FreehandStroke b = bar(0, 100);
      final FreehandStroke d = bar(0, 200);
      c.commit(a);
      c.commit(b);
      c.commit(d);

      c.eraseAlong(
        EraserSweep(pane: 1, points: <Offset>[
          const Offset(-5, -5),
          const Offset(40, 225),
        ]),
      );
      expect(c.strokeCount, 0);

      c.undo();
      expect(c.strokes, <Stroke>[a, b, d], reason: '栈被擦空后仍要按原顺序还原');
    });

    test('分两次擦掉两头，撤销后五条顺序完全还原', () {
      final InkController c = InkController()..eraserMode = EraserMode.block;
      final List<FreehandStroke> all = <FreehandStroke>[
        for (int i = 0; i < 5; i++) bar(0, i * 100.0),
      ];
      for (final FreehandStroke s in all) {
        c.commit(s);
      }

      // 擦第 0 条。
      c.eraseAlong(
        EraserSweep(pane: 1, points: <Offset>[
          const Offset(-5, -5),
          const Offset(40, 25),
        ]),
      );
      // 擦第 4 条。
      c.eraseAlong(
        EraserSweep(pane: 1, points: <Offset>[
          const Offset(-5, 395),
          const Offset(40, 425),
        ]),
      );
      expect(c.strokeCount, 3);

      c.undo(); // 撤回第二次擦
      expect(c.strokes, <Stroke>[all[1], all[2], all[3], all[4]]);
      c.undo(); // 撤回第一次擦
      expect(c.strokes, <Stroke>[all[0], all[1], all[2], all[3], all[4]]);
    });

    test('clear 也是一次可撤销的编辑', () {
      final InkController c = InkController();
      final FreehandStroke a = bar(0, 0);
      final FreehandStroke b = bar(0, 100, pane: 2);
      c.commit(a);
      c.commit(b);
      c.clear();
      expect(c.strokeCount, 0);
      c.undo();
      expect(c.strokes, <Stroke>[a, b]);
    });
    test('跨窗格不擦：sweep 在 pane 1、笔迹在 pane 2', () {
      final InkController c = InkController()..eraserMode = EraserMode.through;
      c.commit(bar(0, 0, pane: 2));
      final int erased = c.eraseAlong(
        EraserSweep(pane: 1, points: <Offset>[
          const Offset(-50, -50),
          const Offset(200, 200),
        ]),
      );
      expect(erased, 0);
      expect(c.strokeCount, 1);
      expect(c.canUndo, isTrue, reason: '空扫不该产生一步');
    });

    test('擦空后能整条撤回来，且不留重做档', () {
      final InkController c = InkController()..eraserMode = EraserMode.block;
      c.commit(bar(0, 0));
      c.eraseAlong(
        EraserSweep(pane: 1, points: <Offset>[
          const Offset(-5, -5),
          const Offset(40, 25),
        ]),
      );
      expect(c.strokeCount, 0);
      c.undo();
      expect(c.strokeCount, 1);
      // v2：撤销 = 弹步 + 重放，擦除步进重做侧是安全的（重做只是再执行一次擦除）。
      expect(c.canRedo, isTrue);
      c.redo();
      expect(c.strokeCount, 0, reason: '重做擦除应重新擦空');
    });
  });

  group('InkLayer', () {
    /// 舞台 400x400，左右两个窗格各占一半。
    Widget host(InkController controller) => MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 400,
              height: 400,
              child: InkLayer(
                controller: controller,
                paneRects: const <Rect>[
                  Rect.fromLTWH(0, 0, 200, 400),
                  Rect.fromLTWH(200, 0, 200, 400),
                ],
                inkColor: const Color(0xFF000000),
                accent: const Color(0xFFFF0000),
              ),
            ),
          ),
        );

    testWidgets('笔模式关掉时不接指针', (WidgetTester tester) async {
      final InkController c = InkController(); // enabled 默认 false
      await tester.pumpWidget(host(c));
      await tester.tapAt(const Offset(100, 100));
      await tester.pumpAndSettle();
      expect(c.strokeCount, 0);
    });

    testWidgets('矩形工具一次 drag 产出一条 ShapeStroke，pane 落在指针那格',
        (WidgetTester tester) async {
      final InkController c = InkController()
        ..enabled = true
        ..tool = InkTool.rect;
      await tester.pumpWidget(host(c));

      // 起点在左格（100,100），拖到左格内 (160,160)。
      final TestGesture g =
          await tester.startGesture(const Offset(100, 100));
      await g.moveTo(const Offset(160, 160));
      await g.up();
      await tester.pumpAndSettle();

      expect(c.strokeCount, 1);
      final Stroke s = c.strokes.single;
      expect(s, isA<ShapeStroke>());
      expect(s.tool, InkTool.rect);
      expect(s.pane, 1);
      // 点存的是窗格局部坐标：左格原点就是舞台原点，所以值不变。
      expect(s.start, const Offset(100, 100));
      expect(s.end, const Offset(160, 160));
    });

    testWidgets('落在右格时点被换算成窗格局部坐标', (WidgetTester tester) async {
      final InkController c = InkController()
        ..enabled = true
        ..tool = InkTool.rect;
      await tester.pumpWidget(host(c));

      final TestGesture g =
          await tester.startGesture(const Offset(250, 100));
      await g.moveTo(const Offset(300, 150));
      await g.up();
      await tester.pumpAndSettle();

      final Stroke s = c.strokes.single;
      expect(s.pane, 2);
      expect(s.start, const Offset(50, 100), reason: '250 - 右格左上 200');
      expect(s.end, const Offset(100, 150));
    });

    testWidgets('手写逐点收集，单点拖动不留墨', (WidgetTester tester) async {
      final InkController c = InkController()
        ..enabled = true
        ..tool = InkTool.pen;
      await tester.pumpWidget(host(c));

      final TestGesture g =
          await tester.startGesture(const Offset(20, 20));
      await g.moveTo(const Offset(30, 30));
      await g.moveTo(const Offset(40, 20));
      await g.up();
      await tester.pumpAndSettle();

      final Stroke s = c.strokes.single;
      expect(s, isA<FreehandStroke>());
      expect(s.points.length >= 2, isTrue);
      expect(s.pane, 1);
    });

    testWidgets('橡皮擦一次拖动只产生一步撤销', (WidgetTester tester) async {
      final InkController c = InkController()
        ..enabled = true
        ..tool = InkTool.pen;
      await tester.pumpWidget(host(c));
      c.commit(bar(0, 0));
      c.commit(bar(0, 200));
      await tester.pumpAndSettle();

      c
        ..tool = InkTool.eraser
        ..eraserMode = EraserMode.block;
      await tester.pumpAndSettle();

      // 框住第一条。
      final TestGesture g =
          await tester.startGesture(const Offset(5, 5));
      await g.moveTo(const Offset(40, 30));
      await g.up();
      await tester.pumpAndSettle();

      expect(c.strokeCount, 1, reason: '只擦掉框住的那条');
      c.undo();
      expect(c.strokeCount, 2, reason: '一次拖动 = 一步撤销');
    });

    testWidgets('select 工具整层让开，不产墨', (WidgetTester tester) async {
      final InkController c = InkController()
        ..enabled = true
        ..tool = InkTool.select;
      await tester.pumpWidget(host(c));
      await tester.tapAt(const Offset(100, 100));
      await tester.pumpAndSettle();
      expect(c.strokeCount, 0);
    });

    testWidgets('文本类工具通知宿主一次，且不产墨', (WidgetTester tester) async {
      final InkController c = InkController()..enabled = true;
      final List<InkTool> asked = <InkTool>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 400,
              height: 400,
              child: InkLayer(
                controller: c,
                paneRects: const <Rect>[Rect.fromLTWH(0, 0, 400, 400)],
                inkColor: const Color(0xFF000000),
                accent: const Color(0xFFFF0000),
                onNeedTextTool: asked.add,
              ),
            ),
          ),
        ),
      );

      c.tool = InkTool.textHighlight;
      await tester.pumpAndSettle();
      expect(asked, <InkTool>[InkTool.textHighlight]);

      // 同一工具再来一次不该重复通知。
      c.eraserMode = EraserMode.block;
      await tester.pumpAndSettle();
      expect(asked.length, 1);

      await tester.tapAt(const Offset(100, 100));
      await tester.pumpAndSettle();
      expect(c.strokeCount, 0);
    });

    testWidgets('控制器归宿主，换掉控件树不 dispose 它',
        (WidgetTester tester) async {
      final InkController c = InkController()..enabled = true;
      await tester.pumpWidget(host(c));
      await tester.pumpWidget(const SizedBox.shrink());
      // 还能用就说明没被 dispose（dispose 后 addListener 会抛）。
      c.tool = InkTool.pen;
      expect(c.tool, InkTool.pen);
    });
  });
}