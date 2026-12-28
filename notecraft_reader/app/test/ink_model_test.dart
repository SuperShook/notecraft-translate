// 墨迹模型单测：工具集、不可变笔迹、全局撤销栈、擦除命中。
//
// 全部是纯数据断言 —— 不建控件、不跑渲染。
import 'dart:ui' show Color, Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke freehand(
  List<Offset> pts, {
  int pane = 1,
  InkTool tool = InkTool.pen,
  Color? color,
  double? width,
}) =>
    FreehandStroke(
      tool: tool,
      pane: pane,
      points: pts,
      color: color,
      width: width,
    );

ShapeStroke shape(
  Offset a,
  Offset b, {
  int pane = 1,
  InkTool tool = InkTool.rect,
}) =>
    ShapeStroke(tool: tool, pane: pane, start: a, end: b);

void main() {
  group('工具集', () {
    test('13 个工具，标签与快捷键都不为空且快捷键不重复', () {
      expect(InkTool.values.length, 13);

      final Set<String> seen = <String>{};
      for (final InkTool t in InkTool.values) {
        expect(t.label, isNotEmpty, reason: t.name);
        expect(t.shortcut, isNotEmpty, reason: t.name);
        expect(seen.add(t.shortcut), isTrue, reason: t.name);
      }
    });

    test('产墨 / 作用于文字 / 作用于内容 三档分得开', () {
      const List<InkTool> inkTools = <InkTool>[
        InkTool.pen,
        InkTool.highlighter,
        InkTool.line,
        InkTool.rect,
        InkTool.oval,
        InkTool.lasso,
      ];
      for (final InkTool t in inkTools) {
        expect(t.drawsInk, isTrue, reason: t.name);
        expect(t.kind, InkToolKind.ink, reason: t.name);
      }

      for (final InkTool t in <InkTool>[InkTool.textHighlight, InkTool.underline]) {
        expect(t.drawsInk, isFalse, reason: t.name);
        expect(t.kind, InkToolKind.text, reason: t.name);
      }

      for (final InkTool t in <InkTool>[
        InkTool.select,
        InkTool.textBox,
        InkTool.imageBox,
        InkTool.link,
        InkTool.eraser,
      ]) {
        expect(t.drawsInk, isFalse, reason: t.name);
        expect(t.kind, InkToolKind.content, reason: t.name);
      }
    });

    test('只有 line / rect / oval 是两点形状', () {
      final List<String> twoPoint = <String>[
        for (final InkTool t in InkTool.values)
          if (t.isTwoPointShape) t.name,
      ];
      expect(twoPoint, <String>['line', 'rect', 'oval']);
    });

    test('橡皮擦三档齐全', () {
      expect(EraserMode.values.length, 3);
      expect(EraserMode.stroke.label, '按笔划擦');
      expect(EraserMode.block.label, '按块擦');
      expect(EraserMode.through.label, '穿透擦');
      for (final EraserMode m in EraserMode.values) {
        expect(m.description, isNotEmpty, reason: m.name);
      }
    });
  });

  group('笔迹', () {
    test('自由折线保存点、窗格与工具，颜色线宽默认不存', () {
      final FreehandStroke s = freehand(<Offset>[
        const Offset(1, 2),
        const Offset(3, 4),
      ], pane: 2);

      expect(s.pane, 2);
      expect(s.tool, InkTool.pen);
      expect(s.points, <Offset>[const Offset(1, 2), const Offset(3, 4)]);
      expect(s.start, const Offset(1, 2));
      expect(s.end, const Offset(3, 4));
      expect(s.color, isNull);
      expect(s.width, isNull);
    });

    test('显式覆盖颜色线宽能存下来', () {
      final FreehandStroke s = freehand(<Offset>[
        const Offset(0, 0),
      ], color: const Color(0xFF00FF00), width: 3.5);

      expect(s.color, const Color(0xFF00FF00));
      expect(s.width, 3.5);
    });

    test('点的列表不可变：外部拿到的 List 改不动，源数组也不会被反过来改', () {
      final List<Offset> src = <Offset>[const Offset(0, 0), const Offset(1, 1)];
      final FreehandStroke s = freehand(src);

      expect(() => s.points.add(const Offset(2, 2)), throwsUnsupportedError);
      src.add(const Offset(9, 9));
      expect(s.points.length, 2);
    });

    test('窗格号 1 基：0 与负数被断言拦下', () {
      expect(
        () => FreehandStroke(
          tool: InkTool.pen,
          pane: 0,
          points: <Offset>[Offset.zero],
        ),
        throwsAssertionError,
      );
      expect(
        () => ShapeStroke(
          tool: InkTool.rect,
          pane: -1,
          start: Offset.zero,
          end: const Offset(1, 1),
        ),
        throwsAssertionError,
      );
    });

    test('两点形状只认 line / rect / oval，其余工具被断言拦下', () {
      expect(
        () => ShapeStroke(
          tool: InkTool.pen,
          pane: 1,
          start: Offset.zero,
          end: const Offset(1, 1),
        ),
        throwsAssertionError,
      );
      expect(
        () => FreehandStroke(
          tool: InkTool.eraser,
          pane: 1,
          points: <Offset>[Offset.zero],
        ),
        throwsAssertionError,
      );
    });
  });

  group('包围盒', () {
    test('L 形折线取外接矩形', () {
      final FreehandStroke s = freehand(<Offset>[
        const Offset(10, 10),
        const Offset(50, 10),
        const Offset(50, 30),
        const Offset(80, 30),
      ]);

      expect(s.bounds, const Bounds(left: 10, top: 10, right: 80, bottom: 30));
      expect(s.bounds.width, 70);
      expect(s.bounds.height, 20);
      expect(s.bounds.topLeft, const Offset(10, 10));
      expect(s.bounds.center, const Offset(45, 20));
    });

    test('单点：尺寸为 0，仍包含它自己', () {
      final FreehandStroke s = freehand(<Offset>[
        const Offset(7, 9),
      ]);

      expect(s.bounds, const Bounds(left: 7, top: 9, right: 7, bottom: 9));
      expect(s.bounds.width, 0);
      expect(s.bounds.height, 0);
      expect(s.bounds.isEmpty, isTrue);
      expect(s.bounds.contains(const Offset(7, 9)), isTrue);
    });

    test('两点矩形：对角点顺序任意，包围盒自动归一化', () {
      final ShapeStroke s = shape(const Offset(30, 40), const Offset(10, 20));

      expect(s.points, <Offset>[const Offset(30, 40), const Offset(10, 20)]);
      expect(s.start, const Offset(30, 40));
      expect(s.end, const Offset(10, 20));
      expect(s.bounds, const Bounds(left: 10, top: 20, right: 30, bottom: 40));
      expect(s.bounds.toRect().width, 20);
    });

    test('空点集的包围盒是 zero', () {
      expect(Bounds.fromPoints(const <Offset>[]), Bounds.zero);
    });

    test('包含 / 相交 / 外扩', () {
      const Bounds outer = Bounds(left: 0, top: 0, right: 10, bottom: 10);
      const Bounds inner = Bounds(left: 2, top: 2, right: 8, bottom: 8);
      const Bounds far = Bounds(left: 50, top: 50, right: 60, bottom: 60);

      expect(outer.containsBounds(inner), isTrue);
      expect(inner.containsBounds(outer), isFalse);
      expect(outer.overlaps(inner), isTrue);
      expect(outer.overlaps(far), isFalse);
      expect(
        outer.inflate(5),
        const Bounds(left: -5, top: -5, right: 15, bottom: 15),
      );
      expect(
        outer.inflate(-1),
        const Bounds(left: 1, top: 1, right: 9, bottom: 9),
      );
    });
  });

  group('撤销栈', () {
    test('推 3 步、撤 2 步、重做 2 步：顺序严格后进先出', () {
      final InkHistory h = InkHistory();
      final FreehandStroke a = freehand(<Offset>[Offset.zero]);
      final FreehandStroke b = freehand(<Offset>[Offset.zero], pane: 2);
      final FreehandStroke c = freehand(<Offset>[Offset.zero]);

      h.push(a);
      h.push(b);
      h.push(c);
      expect(h.strokes, <Stroke>[a, b, c]);
      expect(h.strokeCount, 3);
      expect(h.undoDepth, 3);
      expect(h.canUndo, isTrue);
      expect(h.canRedo, isFalse);

      expect(h.undo()!.strokes.single, c);
      expect(h.undo()!.strokes.single, b);
      expect(h.strokes, <Stroke>[a]);
      expect(h.redoDepth, 2);

      expect(h.redo()!.strokes.single, b);
      expect(h.redo()!.strokes.single, c);
      expect(h.strokes, <Stroke>[a, b, c]);
      expect(h.canRedo, isFalse);
      expect(h.redo(), isNull);
    });

    test('撤到底返回 null，不改动任何东西', () {
      final InkHistory h = InkHistory();
      expect(h.canUndo, isFalse);
      expect(h.undo(), isNull);

      h.push(freehand(<Offset>[Offset.zero]));
      expect(h.undo(), isNotNull);
      expect(h.canUndo, isFalse);
      expect(h.undo(), isNull);
      expect(h.redoDepth, 1);
    });

    test('新的一步清空 redo', () {
      final InkHistory h = InkHistory();
      final FreehandStroke a = freehand(<Offset>[Offset.zero]);
      final FreehandStroke d = freehand(<Offset>[const Offset(5, 5)], pane: 2);

      h.push(a);
      h.undo();
      expect(h.canRedo, isTrue);

      h.push(d);
      expect(h.canRedo, isFalse);
      expect(h.redo(), isNull);
      expect(h.strokes, <Stroke>[d]);
    });

    test('复合步整步撤销：4 条笔迹的一次粘贴 = 一次撤销', () {
      final InkHistory h = InkHistory();
      final FreehandStroke base = freehand(<Offset>[Offset.zero]);
      final List<Stroke> pasted = <Stroke>[
        freehand(<Offset>[const Offset(1, 1)]),
        freehand(<Offset>[const Offset(2, 2)], pane: 2),
        shape(const Offset(3, 3), const Offset(4, 4)),
        freehand(<Offset>[const Offset(5, 5)], tool: InkTool.highlighter),
      ];

      h.push(base);
      h.pushAll(pasted);
      expect(h.strokeCount, 5);
      expect(h.undoDepth, 2);

      final InkStep step = h.undo()!;
      expect(step.isComposite, isTrue);
      expect(step.length, 4);
      expect(h.strokes, <Stroke>[base]);
      expect(h.canUndo, isTrue);

      h.undo();
      expect(h.strokes, isEmpty);
      expect(h.canUndo, isFalse);

      h.redo();
      expect(h.strokes, <Stroke>[base]);
      h.redo();
      expect(h.strokes, <Stroke>[base, ...pasted]);
    });

    test('空复合步不入栈（否则撤销一次什么都没变）', () {
      final InkHistory h = InkHistory();
      h.pushAll(const <Stroke>[]);
      expect(h.canUndo, isFalse);
      expect(h.undoDepth, 0);
    });

    test('深度封顶：超出上限从最旧那头丢', () {
      final InkHistory h = InkHistory(maxDepth: 3);
      final List<Stroke> all = <Stroke>[
        for (int i = 0; i < 5; i++) freehand(<Offset>[Offset(i.toDouble(), 0)]),
      ];
      for (final Stroke s in all) {
        h.push(s);
      }

      expect(h.undoDepth, 3);
      expect(h.strokes, <Stroke>[all[2], all[3], all[4]]);
      expect(h.undo(), isNotNull);
      expect(h.undo(), isNotNull);
      expect(h.undo(), isNotNull);
      expect(h.undo(), isNull);
    });

    test('默认深度 200', () {
      final InkHistory h = InkHistory();
      expect(h.maxDepth, 200);
      for (int i = 0; i < 205; i++) {
        h.push(freehand(<Offset>[Offset(i.toDouble(), 0)]));
      }
      expect(h.undoDepth, 200);
      expect(h.strokes.first.start.dx, 5);
    });

    test('按窗格过滤：跨窗格混排的栈，各格只取自己的', () {
      final InkHistory h = InkHistory();
      final FreehandStroke p1a = freehand(<Offset>[Offset.zero]);
      final FreehandStroke p2a = freehand(<Offset>[Offset.zero], pane: 2);
      final FreehandStroke p1b = freehand(<Offset>[const Offset(1, 1)]);
      final ShapeStroke p2b =
          shape(const Offset(0, 0), const Offset(2, 2), pane: 2);

      h.push(p1a);
      h.push(p2a);
      h.push(p1b);
      h.push(p2b);

      expect(h.strokesInPane(1), <Stroke>[p1a, p1b]);
      expect(h.strokesInPane(2), <Stroke>[p2a, p2b]);
      expect(h.strokesInPane(3), isEmpty);

      // 撤掉最后一步（落在第 2 格），第 1 格的笔迹不受影响
      h.undo();
      expect(h.strokesInPane(2), <Stroke>[p2a]);
      expect(h.strokesInPane(1), <Stroke>[p1a, p1b]);
    });

    test('clear 之后两边都空', () {
      final InkHistory h = InkHistory();
      h.push(freehand(<Offset>[Offset.zero]));
      h.undo();
      h.clear();
      expect(h.canUndo, isFalse);
      expect(h.canRedo, isFalse);
      expect(h.strokes, isEmpty);
    });
  });

  group('擦除命中', () {
    // 橡皮擦拖出一个 20x20 方框的轮廓，容差 1。
    EraserSweep sweep() => EraserSweep(
          pane: 1,
          points: <Offset>[
            const Offset(0, 0),
            const Offset(20, 0),
            const Offset(20, 20),
            const Offset(0, 20),
          ],
        );

    // 压过方框上边的手写线：路径相交，但包围盒探出方框外。
    final FreehandStroke crossInk = freehand(<Offset>[
      const Offset(10, -5),
      const Offset(10, 5),
    ]);
    // 离轮廓 5：什么模式都不该碰。
    final FreehandStroke nearButOutside = freehand(<Offset>[
      const Offset(25, 10),
      const Offset(26, 10),
    ]);
    // 方框正中的文本高亮：压不到轮廓，但整个被方框包住。
    final FreehandStroke centerText = freehand(<Offset>[
      const Offset(9, 9),
      const Offset(11, 11),
    ], tool: InkTool.textHighlight);
    // 下划线：与方框有交集，但探出容差外，也不算被包住。
    final FreehandStroke edgeUnderline = freehand(<Offset>[
      const Offset(10, 18),
      const Offset(10, 25),
    ], tool: InkTool.underline);
    // 另一格里的同形手写线：跨窗格永不被擦。
    final FreehandStroke otherPane = freehand(<Offset>[
      const Offset(10, -5),
      const Offset(10, 5),
    ], pane: 2);
    // 方框内的小段手写：完全被包住。
    final FreehandStroke insideInk = freehand(<Offset>[
      const Offset(5, 5),
      const Offset(6, 6),
    ]);

    final List<Stroke> candidates = <Stroke>[
      crossInk,
      nearButOutside,
      centerText,
      edgeUnderline,
      otherPane,
      insideInk,
    ];

    test('按笔划擦：只擦压到的墨迹，文字高亮 / 下划线不动', () {
      final List<Stroke> hit = eraserTargets(
        sweep: sweep(),
        candidates: candidates,
        mode: EraserMode.stroke,
        tolerance: 1,
      );
      expect(hit, <Stroke>[crossInk]);
    });

    test('按块擦：只擦被拖动矩形整个包住的批注', () {
      final List<Stroke> hit = eraserTargets(
        sweep: sweep(),
        candidates: candidates,
        mode: EraserMode.block,
        tolerance: 1,
      );
      expect(hit, <Stroke>[centerText, insideInk]);
    });

    test('穿透擦：路径压到、或包围盒有交集，都擦；不分工具类别', () {
      final List<Stroke> hit = eraserTargets(
        sweep: sweep(),
        candidates: candidates,
        mode: EraserMode.through,
        tolerance: 1,
      );
      expect(hit, <Stroke>[crossInk, centerText, edgeUnderline, insideInk]);
    });

    test('跨窗格笔迹永远不在命中里', () {
      final EraserSweep e = sweep();
      expect(e.bounds, const Bounds(left: 0, top: 0, right: 20, bottom: 20));
      for (final EraserMode m in EraserMode.values) {
        final List<Stroke> hit = eraserTargets(
          sweep: e,
          candidates: candidates,
          mode: m,
          tolerance: 1,
        );
        expect(hit.contains(otherPane), isFalse, reason: m.name);
      }
    });

    test('橡皮擦扫过的窗格号 1 基，0 被断言拦下', () {
      expect(
        () => EraserSweep(pane: 0, points: <Offset>[Offset.zero]),
        throwsAssertionError,
      );
    });

    test('点到线段距离：垂足落在段内 / 落在端点外', () {
      expect(
        InkHit.pointToSegment(
          const Offset(5, 3),
          Offset.zero,
          const Offset(10, 0),
        ),
        closeTo(3, 1e-9),
      );
      expect(
        InkHit.pointToSegment(
          const Offset(13, 4),
          Offset.zero,
          const Offset(10, 0),
        ),
        closeTo(5, 1e-9),
      );
      expect(
        InkHit.pointToSegment(const Offset(3, 4), Offset.zero, Offset.zero),
        closeTo(5, 1e-9),
      );
    });
  });
}
