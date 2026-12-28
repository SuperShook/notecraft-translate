// 分页墨层的**窗格身份**：双书两格各画各的，谁也不许看见谁的墨。
//
// 改之前这一层把 pane 写死成 1 —— 单书单格时看不出问题（永远是那一格），
// 双书/拆分一开就露馅：两个格子的墨挂在同一个窗格号上，绘制与橡皮都分不开。
// 所以断言落在三条用户能看见的性质上：
//   1) 落笔盖章的 pane 跟着挂载处走（不是常量 1）；
//   2) 每一格只画本格的墨（同一本书、同一页、只有窗格号不同）；
//   3) 橡皮只擦本格，另一格同一位置一个字都不掉。

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

/// 记录画布上出现过的几何。只用来回答一个问题：**这一笔被画出来了吗**。
/// 变换只考虑 canvas.scale（本层只用它）。
class _Probe implements Canvas {
  final List<ui.Rect> all = <ui.Rect>[];

  double k = 1;

  @override
  void save() {}

  @override
  void restore() => k = 1;

  @override
  void scale(double sx, [double? sy]) => k = sx;

  ui.Rect _t(ui.Rect r) =>
      ui.Rect.fromLTWH(r.left * k, r.top * k, r.width * k, r.height * k);

  void _add(ui.Rect r) {
    if (r.isFinite) all.add(_t(r));
  }

  @override
  void drawPath(ui.Path path, Paint paint) => _add(path.getBounds());

  @override
  void drawRect(ui.Rect rect, Paint paint) => _add(rect);

  @override
  void drawRRect(RRect rrect, Paint paint) => _add(rrect.outerRect);

  @override
  void drawCircle(ui.Offset c, double r, Paint paint) =>
      _add(ui.Rect.fromCircle(center: c, radius: r));

  @override
  void drawLine(ui.Offset p1, ui.Offset p2, Paint paint) =>
      _add(ui.Rect.fromPoints(p1, p2));

  @override
  void drawPoints(ui.PointMode mode, List<ui.Offset> pts, Paint paint) {
    for (final ui.Offset p in pts) {
      _add(ui.Rect.fromCircle(center: p, radius: 0.001));
    }
  }

  @override
  void noSuchMethod(Invocation invocation) {}
}

/// 一条落在 [pane] 格、纸张坐标 y = [y] 的横线。bookKey 与页号都相同 ——
/// 这一组用例要证明「只有窗格号能把两格分开」。
FreehandStroke inkAt(int pane, double y, {String book = 'A'}) => FreehandStroke(
      tool: InkTool.pen,
      pane: pane,
      page: 0,
      bookKey: book,
      points: <ui.Offset>[ui.Offset(40, y), ui.Offset(200, y)],
    );

PagedInkPainter painter(int pane, List<Stroke> strokes, {String book = 'A'}) =>
    PagedInkPainter(
      strokes: strokes,
      page: 0,
      pane: pane,
      bookKey: book,
      scale: 1,
      inkColor: const Color(0xFF111111),
      highlightColor: const Color(0xFFFFD54F),
      accent: const Color(0xFFD97706),
      draft: null,
      draftTick: 0,
      revision: 0,
      // 探针要看到内层绘制调用（缓存会把它们录进 Picture）。
      useCache: false,
    );

Widget _layer(InkController c, int pane, {String book = 'A'}) => PagedInkLayer(
      controller: c,
      pageIndex: 0,
      pane: pane,
      scale: 1,
      bookKey: book,
      inkColor: const Color(0xFF111111),
      accent: const Color(0xFFD97706),
    );

/// 两格竖排：上面那一格占 0..600，下面那一格占 600..1200（纸张 400×600）。
Widget _twoPanes(InkController c, {String bookA = 'A', String bookB = 'B'}) =>
    MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: Column(
          children: <Widget>[
            SizedBox(width: 400, height: 600, child: _layer(c, 1, book: bookA)),
            SizedBox(width: 400, height: 600, child: _layer(c, 2, book: bookB)),
          ],
        ),
      ),
    );

InkController _pen() => InkController()
  ..enabled = true
  ..tool = InkTool.pen;

/// 默认画布只有 800×600，两格竖排要 1200 高，纸会被父级夹扁。
void _bigCanvas(WidgetTester tester) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(3000, 3000);
  addTearDown(tester.view.reset);
}

Future<void> _drag(WidgetTester tester, Offset from, Offset to) async {
  final TestGesture g = await tester.startGesture(from);
  await g.moveTo(to);
  await tester.pump();
  await g.up();
  await tester.pumpAndSettle();
}

void main() {
  // startGesture 注入的事件默认 kind=touch；「手指与笔功能分离」默认关会拒收。
  setUpAll(() => pagedTouchIsTouch = true);

  group('绘制：每一格只画本格的墨', () {
    test('同一本书同一页、只有窗格号不同 ⟹ 两格互相看不见', () {
      final List<Stroke> strokes = <Stroke>[inkAt(1, 100), inkAt(2, 300)];

      final _Probe p1 = _Probe();
      painter(1, strokes).paint(p1, const ui.Size(400, 600));
      expect(p1.all.any((ui.Rect r) => r.center.dy < 200), isTrue,
          reason: '本格的墨必须画出来');
      expect(p1.all.any((ui.Rect r) => r.center.dy > 200), isFalse,
          reason: '另一格的墨不许出现在这一格');

      final _Probe p2 = _Probe();
      painter(2, strokes).paint(p2, const ui.Size(400, 600));
      expect(p2.all.any((ui.Rect r) => r.center.dy > 200), isTrue,
          reason: '另一格同理（对偶，防「只按 pane==1 过滤」的假修复）');
      expect(p2.all.any((ui.Rect r) => r.center.dy < 200), isFalse);
    });

    test('双书（不同书键）+ 各自窗格：仍各画各的', () {
      final List<Stroke> strokes = <Stroke>[
        inkAt(1, 100, book: 'A'),
        inkAt(2, 300, book: 'B'),
      ];
      final _Probe p1 = _Probe();
      painter(1, strokes, book: 'A').paint(p1, const ui.Size(400, 600));
      expect(p1.all.any((ui.Rect r) => r.center.dy < 200), isTrue);
      expect(p1.all.any((ui.Rect r) => r.center.dy > 200), isFalse);
    });
  });

  group('落笔：盖章的 pane 来自挂载处', () {
    test('pane 必须 1 基：传 0 当场断言失败（漏换算不许静默通过）', () {
      expect(
        () => PagedInkLayer(
          controller: InkController(),
          pageIndex: 0,
          pane: 0,
          scale: 1,
          inkColor: const Color(0xFF111111),
          accent: const Color(0xFFD97706),
        ),
        throwsAssertionError,
      );
    });

    testWidgets('两格各画一笔：笔迹的 pane 分别是 1 与 2', (WidgetTester tester) async {
      _bigCanvas(tester);
      final InkController c = _pen();
      await tester.pumpWidget(_twoPanes(c));
      await tester.pumpAndSettle();

      await _drag(tester, const Offset(100, 100), const Offset(200, 100));
      await _drag(tester, const Offset(100, 700), const Offset(200, 700));

      expect(c.strokeCount, 2, reason: '两格各一笔');
      expect(c.strokes.map((Stroke s) => s.pane).toList(), <int>[1, 2],
          reason: '窗格号跟着挂载处走，不再写死 1');
      // 两笔都落在各自那格的纸坐标里（第二格的 700 屏坐标 = 纸内 100）。
      expect(c.strokes.first.points.first, const ui.Offset(100, 100));
      expect(c.strokes.last.points.first, const ui.Offset(100, 100));
    });

    testWidgets('双书：两格的笔迹各带自己的书键，互不串页',
        (WidgetTester tester) async {
      _bigCanvas(tester);
      final InkController c = _pen();
      await tester.pumpWidget(_twoPanes(c));
      await tester.pumpAndSettle();

      await _drag(tester, const Offset(100, 100), const Offset(200, 100));
      await _drag(tester, const Offset(100, 700), const Offset(200, 700));

      expect(c.strokes.map((Stroke s) => s.bookKey).toList(), <String>['A', 'B']);
      expect(c.strokes.map((Stroke s) => s.pane).toList(), <int>[1, 2]);
    });
  });

  group('橡皮：只擦本格', () {
    testWidgets('另一格同一位置（同书同页同坐标）一个形状都不许加',
        (WidgetTester tester) async {
      _bigCanvas(tester);
      final InkController c = _pen();
      // 两格的墨**完全重叠**：同一本书、同一页、同一纸张坐标，只有 pane 不同。
      // 这正是「书键 + 页号」分不开的那种情形。
      c.commit(inkAt(1, 100));
      c.commit(inkAt(2, 100));

      await tester.pumpWidget(MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: 400, height: 600, child: _layer(c, 2)),
        ),
      ));
      await tester.pumpAndSettle();

      c
        ..tool = InkTool.eraser
        ..eraserMode = EraserMode.block;
      await tester.pumpAndSettle();
      await _drag(tester, const Offset(90, 100), const Offset(160, 100));

      final FreehandStroke mine =
          c.strokes.firstWhere((Stroke s) => s.pane == 2) as FreehandStroke;
      final FreehandStroke other =
          c.strokes.firstWhere((Stroke s) => s.pane == 1) as FreehandStroke;
      expect(eraseCirclesOf(mine), isNotEmpty, reason: '本格必须被擦到（否则这条用例什么都没证明）');
      expect(eraseCirclesOf(other), isEmpty, reason: '另一格的墨在屏幕上根本没被碰过');
      expect(c.strokeCount, 2, reason: '遮罩擦除不新增/不拆分笔迹');
    });
  });
}
