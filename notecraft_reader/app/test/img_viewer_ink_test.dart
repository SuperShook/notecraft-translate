// 看图窗涂鸦层的判据回归：归一化坐标、手势互斥、橡皮与退出回传。
//
// 钉住这几件「改坏了也不会报错」的事：
//   1. 笔迹只存**图片归一化坐标**：旋转 / 镜像 / 缩放之后同一处落笔得到同一个
//      归一化值 —— 存屏幕坐标的话这三条一条都过不了。
//   2. 笔一落自动进涂鸦（stylus / invertedStylus），鼠标必须先在工具条上点笔；
//      不点就拖，仍然是平移、不落墨。
//   3. 涂鸦模式关掉 InteractiveViewer 的平移（panEnabled=false），缩放留着。
//   4. 橡皮 = **原生语义**：笔刷圆沿轨迹挖掉碰到的那一段，其余保留；整笔被
//      挖空后（判据来自渲染，见 pagedStrokeIsInvisible）笔迹才从历史里消失。
//   5. 笔迹与压感都来自原生栈：线条形状、粗细变化、擦痕切口不是这里自绘的，
//      这里只负责「回传归一化坐标」这一层交换格式。
//   6. 关闭的三条路径（ESC / X / 点图外空白）都回传；空笔迹不回传；
//      onInk == null 时行为与纯看图完全一致。

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/reader/img_viewer.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/shell/shell_chrome.dart';

/// 1x1 PNG（与 img_viewer_test.dart 同一份）：只求 Image 走完一次真实解码。
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/'
  'iZk9HQAAAABJRU5ErkJggg==',
);

/// 300×600 的图，纸面矩形落在 (300,250)..(500,350) ⟹ 宿主中心 (400,300)
/// 一定点中它。窗口 800×600 时 fit=1.0，盒子占 x 250..550、y 0..600，于是
/// 「舞台坐标 ↔ 归一化」的换算能手算。
LaidOutPage get _page => LaidOutPage(
  size: PageSize.ebook,
  contentOrigin: Offset.zero,
  items: <PageItem>[
    ImageItem(
      x: 300,
      y: 250,
      path: 'images/a.png',
      naturalWidth: 300,
      naturalHeight: 600,
      width: 200,
      height: 100,
    ),
  ],
);

class _Host extends StatelessWidget {
  const _Host({required this.onInk, required this.dim});

  final void Function(List<ImgViewerStroke> strokes)? onInk;
  final double dim;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const Key('host'),
      behavior: HitTestBehavior.opaque,
      onTapUp: (TapUpDetails d) {
        showImgViewerIfHit(
          context,
          _page,
          d.localPosition,
          imageOf: (ImageItem _) => MemoryImage(_png),
          dim: dim,
          // 适配新签名（回传多了一个纸张矩形）：本文件只断言笔迹本身，
          // 矩形另有 img_ink_map_test 钉住，这里直接丢掉。
          onInk: onInk == null
              ? null
              : (List<ImgViewerStroke> s, Rect _) => onInk!(s),
        );
      },
      child: const SizedBox.expand(child: ColoredBox(color: Colors.white)),
    );
  }
}

Future<void> _open(
  WidgetTester tester, {
  void Function(List<ImgViewerStroke> strokes)? onInk,
  double dim = 0.18,
}) async {
  await tester.pumpWidget(
    MaterialApp(home: Scaffold(body: _Host(onInk: onInk, dim: dim))),
  );
  await tester.tap(find.byKey(const Key('host')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('img-viewer')), findsOneWidget);
}

/// fit(s, tx, ty)：与 _fitMatrix 同形（z 也缩放）。
Matrix4 _m(double s, double tx, double ty) => Matrix4.identity()
  ..setEntry(0, 0, s)
  ..setEntry(1, 1, s)
  ..setEntry(2, 2, s)
  ..setEntry(0, 3, tx)
  ..setEntry(1, 3, ty);

Offset _toStage(Offset n, Matrix4 view, {int q = 0, bool mir = false}) =>
    imgViewerNormToStage(
      n,
      view: view,
      quarterTurns: q,
      mirrored: mir,
      pixelW: 300,
      pixelH: 600,
    );

Offset _toNorm(Offset s, Matrix4 view, {int q = 0, bool mir = false}) =>
    imgViewerStageToNorm(
      s,
      view: view,
      quarterTurns: q,
      mirrored: mir,
      pixelW: 300,
      pixelH: 600,
    );

bool _panEnabled(WidgetTester tester) => tester
    .widget<InteractiveViewer>(find.byType(InteractiveViewer))
    .panEnabled;

/// 两点之间按 2px 步长铺一串舞台点（橡皮扫掠要连续覆盖，中间不能断）。
List<Offset> _line(Offset a, Offset b, {double step = 2}) {
  final double d = (b - a).distance;
  final int n = d <= 0 ? 1 : (d / step).ceil();
  return <Offset>[for (int i = 0; i <= n; i++) Offset.lerp(a, b, i / n)!];
}

Future<void> _pen(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('img-viewer-ink-pen')));
  await tester.pump();
}

Future<void> _eraser(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('img-viewer-ink-eraser')));
  await tester.pump();
}

Future<void> _stroke(
  WidgetTester tester,
  Offset from,
  Offset to, {
  PointerDeviceKind kind = PointerDeviceKind.stylus,
}) async {
  final TestGesture g = await tester.startGesture(
    from,
    kind: kind,
    buttons: kPrimaryButton,
  );
  await tester.pump();
  await g.moveTo(to);
  await tester.pump();
  await g.up();
  await tester.pump();
}

/// 沿一串舞台点拖一笔（橡皮扫掠用：原生橡皮是「沿轨迹挖」，一次点按只挖
/// 一个圆，要擦掉一整条得走完整条线）。
Future<void> _sweep(
  WidgetTester tester,
  List<Offset> stagePoints, {
  PointerDeviceKind kind = PointerDeviceKind.mouse,
}) async {
  final TestGesture g = await tester.startGesture(
    stagePoints.first,
    kind: kind,
    buttons: kPrimaryButton,
  );
  await tester.pump();
  for (final Offset p in stagePoints.skip(1)) {
    await g.moveTo(p);
    await tester.pump();
  }
  await g.up();
  // 抬笔后的落墨/判空是异步的（原生层的 endEraseBatch 在 Future 里算可见性），
  // 只 pump 一次会让「擦干净就整笔消失」还没发生，后面读到的是擦前的历史。
  await tester.pumpAndSettle();
}

/// 橡皮扫掠后再等判空。
///
/// 「擦空了就整笔删掉」的判据是渲染出来的（pagedStrokeIsInvisible），要用
/// Picture.toImage 这个**引擎异步**；fake async 下它永远不完成，抬笔时交出去
/// 的那个 Future 就卡住 ⟹ 必须在 runAsync 里走完，否则测到的是「还没删」。
Future<void> _sweepErase(WidgetTester tester, List<Offset> stagePoints) async {
  await tester.runAsync(() async {
    await _sweep(tester, stagePoints);
    // 抬笔后判空的那个 Future 挂在真实事件循环上（toImage 是引擎异步）：
    // runAsync 回调一返回，fake async 就不会再让它往前跑，所以这里多转几圈。
    for (int i = 0; i < 30; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  });
  await tester.pumpAndSettle();
}

/// 带压力的原始笔事件（[TestGesture] 不带压力参数，压力只能自己造事件）。
///
/// 用原始事件而不是 TestGesture 是**故意的**：压感只能从 PointerEvent.pressure
/// 读，从别处补一个「看起来像压感」的线宽系数是假货。
Future<void> _pressureStroke(
  WidgetTester tester,
  Offset from,
  Offset to, {
  required double pressure,
  required int pointer,
}) async {
  void send(PointerEvent e) => tester.binding.handlePointerEvent(e);
  send(PointerDownEvent(
    pointer: pointer,
    position: from,
    kind: PointerDeviceKind.stylus,
    pressure: pressure,
    // 默认 pressureMin == pressureMax == 0 会让量程退化，归一化一律返回 1.0；
    // 显式给 0..1 量程，压感才是真的从事件里读出来的。
    pressureMin: 0.0,
    pressureMax: 1.0,
  ));
  await tester.pump();
  send(PointerMoveEvent(
    pointer: pointer,
    position: Offset.lerp(from, to, 0.5)!,
    kind: PointerDeviceKind.stylus,
    pressure: pressure,
    pressureMin: 0.0,
    pressureMax: 1.0,
    buttons: kPrimaryButton,
  ));
  await tester.pump();
  send(PointerMoveEvent(
    pointer: pointer,
    position: to,
    kind: PointerDeviceKind.stylus,
    pressure: pressure,
    pressureMin: 0.0,
    pressureMax: 1.0,
    buttons: kPrimaryButton,
  ));
  await tester.pump();
  send(PointerUpEvent(
    pointer: pointer,
    position: to,
    kind: PointerDeviceKind.stylus,
    pressure: pressure,
    pressureMin: 0.0,
    pressureMax: 1.0,
  ));
  await tester.pump();
}

Future<void> _esc(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
}

void main() {
  group('归一化坐标（纯函数）', () {
    test('舞台 ↔ 归一化：往返回到原点', () {
      final Matrix4 view = _m(1, 250, 0);
      for (final Offset n in <Offset>[
        Offset.zero,
        const Offset(1, 1),
        const Offset(0.5, 1 / 3),
        const Offset(0.125, 0.875),
      ]) {
        final Offset stage = _toStage(n, view);
        final Offset back = _toNorm(stage, view);
        print('INK norm=$n stage=$stage');
        expect(back.dx, closeTo(n.dx, 1e-9));
        expect(back.dy, closeTo(n.dy, 1e-9));
      }
    });

    test('旋转 90°：同一归一化点换到舞台的新位置，反算仍回到原归一化点', () {
      // 转 90° 后 fit = min(800/600, 600/300) = 4/3，平移 (200, -100)。
      final Matrix4 view = _m(4 / 3, 200, -100);
      const Offset n = Offset(0.25, 0.5);
      final Offset stage = _toStage(n, view, q: 1);
      print('INK rot90 stage=$stage');
      expect(stage.dx, closeTo(400, 1e-6));
      expect(stage.dy, closeTo(200, 1e-6));
      final Offset back = _toNorm(stage, view, q: 1);
      expect(back.dx, closeTo(n.dx, 1e-6));
      expect(back.dy, closeTo(n.dy, 1e-6));
    });

    test('镜像：x 关于盒子中心翻转，归一化值不变', () {
      final Matrix4 view = _m(1, 250, 0);
      const Offset n = Offset(0.25, 0.5);
      final Offset stage = _toStage(n, view, mir: true);
      print('INK mirror stage=$stage');
      expect(stage.dx, closeTo(475, 1e-6));
      expect(stage.dy, closeTo(300, 1e-6));
      final Offset back = _toNorm(stage, view, mir: true);
      expect(back.dx, closeTo(n.dx, 1e-6));
      expect(back.dy, closeTo(n.dy, 1e-6));
    });

    test('缩放 2×：同一归一化点落在两个不同的舞台点，反算都回到它', () {
      final Matrix4 fit = _m(1, 250, 0);
      // 2 倍居中：(800 - 600)/2 = 100，(600 - 1200)/2 = -300。
      final Matrix4 zoom = _m(2, 100, -300);
      const Offset n = Offset(0.25, 0.5);
      final Offset a = _toStage(n, fit);
      final Offset b = _toStage(n, zoom);
      print('INK zoom fit=$a 2x=$b');
      expect((a - b).distance, greaterThan(50));
      final Offset backA = _toNorm(a, fit);
      final Offset backB = _toNorm(b, zoom);
      expect(backA.dx, closeTo(n.dx, 1e-6));
      expect(backA.dy, closeTo(n.dy, 1e-6));
      expect(backB.dx, closeTo(n.dx, 1e-6));
      expect(backB.dy, closeTo(n.dy, 1e-6));
    });

    test('拖出图片的舞台点夹到 0..1，不会回传越界坐标', () {
      final Matrix4 view = _m(1, 250, 0);
      final Offset far = _toNorm(const Offset(0, 0), view);
      print('INK clamp=$far');
      expect(far.dx, 0);
      expect(far.dy, 0);
      final Offset far2 = _toNorm(const Offset(900, 900), view);
      expect(far2.dx, 1);
      expect(far2.dy, 1);
    });
  });

  group('涂鸦层与手势互斥', () {
    testWidgets('舞台里的笔迹层是原生 PagedInkLayer，且和图片在同一个 Transform 之内',
        (WidgetTester tester) async {
      await _open(tester);
      expect(find.byKey(const Key('img-viewer-ink')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('img-viewer-transform')),
          matching: find.byKey(const Key('img-viewer-ink')),
        ),
        findsOneWidget,
      );
      // 笔迹层必须**与图同尺寸**（300×600 的像素盒子）：它是归一化的分母，
      // 大一圈小一圈都会让笔迹缩放到错误的位置。
      expect(
        tester.getSize(find.byKey(const Key('img-viewer-ink'))),
        const Size(300, 600),
      );
      // 必须是原生墨层（PagedInkPainter 在里面）：自绘那条路没有压感、没有
      // 笔刷、橡皮只能整笔删，早就该没了。
      final PagedInkLayer layer = tester.widget<PagedInkLayer>(
        find.byKey(const Key('img-viewer-ink')),
      );
      // 虚拟纸面 = 图片像素盒：scale 1 + 纸尺寸 = 像素尺寸 ⟹ 层里的纸张坐标
      // 就是图片像素坐标，回传时只除一次图片宽高。
      expect(layer.scale, 1.0);
      expect(layer.paperSize, const Size(300, 600));
      expect(layer.clipRect, Offset.zero & const Size(300, 600));
      expect(layer.penWidth, 3.0);
      expect(
        find.descendant(
          of: find.byKey(const Key('img-viewer-ink')),
          matching: find.byType(CustomPaint),
        ),
        findsWidgets,
      );
      expect(_panEnabled(tester), isTrue);
    });

    testWidgets('工具条：笔 / 橡皮 / 6 色 / 粗细 0.5–8', (WidgetTester tester) async {
      await _open(tester);
      expect(find.byKey(const Key('img-viewer-ink-pen')), findsOneWidget);
      expect(find.byKey(const Key('img-viewer-ink-eraser')), findsOneWidget);
      for (int i = 0; i < inkColorPresets.length; i++) {
        expect(find.byKey(Key('img-viewer-ink-color-' + '$i')), findsOneWidget);
      }
      final Slider s = tester.widget<Slider>(
        find.byKey(const Key('img-viewer-ink-width')),
      );
      expect(s.min, 0.5);
      expect(s.max, 8.0);
    });

    testWidgets('笔一落自动进涂鸦并关掉平移；一笔两点都按归一化回传', (WidgetTester tester) async {
      final List<List<ImgViewerStroke>> log = <List<ImgViewerStroke>>[];
      await _open(tester, onInk: log.add);
      final TestGesture g = await tester.startGesture(
        const Offset(400, 200),
        kind: PointerDeviceKind.stylus,
      );
      await tester.pump();
      // 笔尖落下 → 涂鸦模式 → 平移关掉（缩放不受影响）。
      expect(_panEnabled(tester), isFalse);
      await g.moveTo(const Offset(450, 300));
      await tester.pump();
      await g.up();
      await tester.pump();
      await _esc(tester);
      expect(find.byKey(const Key('img-viewer')), findsNothing);
      expect(log.length, 1);
      final ImgViewerStroke s = log.single.single;
      print('INK stylus pts=${s.points}');
      expect(s.points.first.dx, closeTo(0.5, 1e-6));
      expect(s.points.first.dy, closeTo(1 / 3, 1e-6));
      expect(s.points.last.dx, closeTo(2 / 3, 1e-6));
      expect(s.points.last.dy, closeTo(0.5, 1e-6));
      expect(s.widthNorm, closeTo(3 / 300, 1e-9));
      expect(s.color, inkColorPresets.first);
      expect(s.eraserApplied, isFalse);
      for (final Offset p in s.points) {
        expect(p.dx, inInclusiveRange(0.0, 1.0));
        expect(p.dy, inInclusiveRange(0.0, 1.0));
      }
    });

    testWidgets('鼠标不点工具条就拖：仍是平移，不落墨、不回传', (WidgetTester tester) async {
      final List<List<ImgViewerStroke>> log = <List<ImgViewerStroke>>[];
      await _open(tester, onInk: log.add);
      await _stroke(
        tester,
        const Offset(400, 200),
        const Offset(450, 300),
        kind: PointerDeviceKind.mouse,
      );
      expect(_panEnabled(tester), isTrue);
      expect(log, isEmpty);
      await _esc(tester);
      expect(log, isEmpty);
      expect(find.byKey(const Key('img-viewer')), findsNothing);
    });

    testWidgets('点笔 → 鼠标能画；工具条自己点一下不关窗', (WidgetTester tester) async {
      final List<List<ImgViewerStroke>> log = <List<ImgViewerStroke>>[];
      await _open(tester, onInk: log.add);
      await _pen(tester);
      expect(find.byKey(const Key('img-viewer')), findsOneWidget);
      expect(_panEnabled(tester), isFalse);
      await _stroke(
        tester,
        const Offset(400, 200),
        const Offset(450, 300),
        kind: PointerDeviceKind.mouse,
      );
      await _esc(tester);
      expect(log.length, 1);
      expect(log.single.single.points.length, 2);
    });

    testWidgets('空笔迹不回传：进过涂鸦模式但没画', (WidgetTester tester) async {
      final List<List<ImgViewerStroke>> log = <List<ImgViewerStroke>>[];
      await _open(tester, onInk: log.add);
      await _pen(tester);
      await _esc(tester);
      expect(find.byKey(const Key('img-viewer')), findsNothing);
      expect(log, isEmpty);
    });

    testWidgets('onInk == null：画一笔再关，不崩、窗口正常关', (WidgetTester tester) async {
      await _open(tester);
      await _pen(tester);
      await _stroke(tester, const Offset(400, 200), const Offset(450, 300));
      await _esc(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('img-viewer')), findsNothing);
    });

    testWidgets('关闭按钮也走回传', (WidgetTester tester) async {
      final List<List<ImgViewerStroke>> log = <List<ImgViewerStroke>>[];
      await _open(tester, onInk: log.add);
      await _stroke(tester, const Offset(400, 200), const Offset(450, 300));
      await tester.tap(find.byKey(const Key('img-viewer-close')));
      await tester.pumpAndSettle();
      expect(log.length, 1);
      expect(find.byKey(const Key('img-viewer')), findsNothing);
    });

    testWidgets('点图外空白关闭也回传', (WidgetTester tester) async {
      final List<List<ImgViewerStroke>> log = <List<ImgViewerStroke>>[];
      await _open(tester, onInk: log.add);
      await _stroke(tester, const Offset(400, 200), const Offset(450, 300));
      await tester.tapAt(const Offset(60, 300));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('img-viewer')), findsNothing);
      expect(log.length, 1);
    });
  });

  group('旋转 / 镜像 / 橡皮', () {
    testWidgets('旋转 90° 后归一化笔迹不变', (WidgetTester tester) async {
      final List<List<ImgViewerStroke>> log = <List<ImgViewerStroke>>[];
      await _open(tester, onInk: log.add);
      await _stroke(tester, const Offset(400, 200), const Offset(450, 300));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pumpAndSettle();
      await _esc(tester);
      final ImgViewerStroke s = log.single.single;
      print('INK afterR pts=${s.points}');
      expect(s.points.first.dx, closeTo(0.5, 1e-6));
      expect(s.points.first.dy, closeTo(1 / 3, 1e-6));
      expect(s.points.last.dx, closeTo(2 / 3, 1e-6));
      expect(s.points.last.dy, closeTo(0.5, 1e-6));
    });

    testWidgets('镜像后归一化笔迹不变', (WidgetTester tester) async {
      final List<List<ImgViewerStroke>> log = <List<ImgViewerStroke>>[];
      await _open(tester, onInk: log.add);
      await _stroke(tester, const Offset(400, 200), const Offset(450, 300));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.pumpAndSettle();
      await _esc(tester);
      final ImgViewerStroke s = log.single.single;
      expect(s.points.first.dx, closeTo(0.5, 1e-6));
      expect(s.points.first.dy, closeTo(1 / 3, 1e-6));
    });

    testWidgets('镜像之后落笔，落点仍按未镜像的图片坐标记账', (WidgetTester tester) async {
      final List<List<ImgViewerStroke>> log = <List<ImgViewerStroke>>[];
      await _open(tester, onInk: log.add);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.pumpAndSettle();
      // 镜像后 stage 475 ↔ 归一化 0.25（见纯函数组）。
      await _stroke(tester, const Offset(475, 300), const Offset(500, 300));
      await _esc(tester);
      final ImgViewerStroke s = log.single.single;
      print('INK mirrored pts=${s.points}');
      expect(s.points.first.dx, closeTo(0.25, 1e-6));
      expect(s.points.first.dy, closeTo(0.5, 1e-6));
    });

    testWidgets('橡皮沿整条笔迹扫过：笔迹被挖空 ⟹ 不回传', (WidgetTester tester) async {
      final List<List<ImgViewerStroke>> log = <List<ImgViewerStroke>>[];
      await _open(tester, onInk: log.add);
      await _pen(tester);
      await _stroke(tester, const Offset(400, 200), const Offset(450, 300));
      await _eraser(tester);
      // 从笔迹起点走到终点：橡皮半径 12px 覆盖整条 3px 的线，一路挖干净。
      // 判空是**渲染判据**（pagedStrokeIsInvisible），不是几何近似 —— 所以
      // 这里断言的是「挖干净以后真的什么都不剩」。
      await _sweepErase(tester, _line(const Offset(400, 200), const Offset(450, 300)));
      expect(
        tester.widget<PagedInkLayer>(find.byKey(const Key('img-viewer-ink'))).controller.strokes,
        isEmpty,
      );
      await _esc(tester);
      expect(log, isEmpty);
    });

    testWidgets('橡皮只挖半径内的那一段，点列与其余墨都还在', (WidgetTester tester) async {
      final List<List<ImgViewerStroke>> log = <List<ImgViewerStroke>>[];
      await _open(tester, onInk: log.add);
      await _pen(tester);
      await _stroke(tester, const Offset(400, 200), const Offset(450, 300));
      await _eraser(tester);
      // 只在中段横着划一小刀（远离两端）：起点、终点都碰不到橡皮。
      await _sweep(tester, _line(const Offset(430, 240), const Offset(430, 260)));
      await _esc(tester);
      final ImgViewerStroke s = log.single.single;
      print('INK cut pts=${s.points.length} erased=${s.erased?.length}');
      expect(s.erased, isNotNull);
      expect(s.erased, isNotEmpty);
      // 点列**一个都没动**：原生块擦是把遮罩挂在笔迹上，不是把笔迹切开重采样。
      expect(s.points.first.dx, closeTo(0.5, 1e-6));
      expect(s.points.first.dy, closeTo(1 / 3, 1e-6));
      expect(s.points.last.dx, closeTo(2 / 3, 1e-6));
      expect(s.points.last.dy, closeTo(0.5, 1e-6));
    });

    testWidgets('两笔擦一笔：只剩没被擦到的那一笔', (WidgetTester tester) async {
      final List<List<ImgViewerStroke>> log = <List<ImgViewerStroke>>[];
      await _open(tester, onInk: log.add);
      await _pen(tester);
      await _stroke(tester, const Offset(400, 200), const Offset(450, 300));
      await _stroke(tester, const Offset(300, 100), const Offset(350, 150));
      await _eraser(tester);
      await _sweepErase(tester, _line(const Offset(400, 200), const Offset(450, 300)));
      await _esc(tester);
      expect(log.length, 1);
      final ImgViewerStroke s = log.single.single;
      print('INK survivor pts=${s.points}');
      expect(s.points.first.dx, closeTo(1 / 6, 1e-6));
      expect(s.points.first.dy, closeTo(1 / 6, 1e-6));
      expect(s.erased, isNull);
    });
  });

  group('压暗层未被涂鸦破坏', () {
    testWidgets('dim 0.18 时压暗层仍在，且不被笔迹层顶掉', (WidgetTester tester) async {
      await _open(tester, dim: 0.18);
      final ColoredBox dim = tester.widget<ColoredBox>(
        find.byKey(const Key('img-viewer-dim')),
      );
      print('INK dim a=${dim.color.a}');
      expect(dim.color.a, closeTo(0.18, 0.01));
      expect(find.byKey(const Key('img-viewer-ink')), findsOneWidget);
    });

    testWidgets('dim 0 时没有压暗层（与加涂鸦之前一致）', (WidgetTester tester) async {
      await _open(tester, dim: 0);
      expect(find.byKey(const Key('img-viewer-dim')), findsNothing);
      expect(find.byKey(const Key('img-viewer-ink')), findsOneWidget);
    });
  });

  // ── 原生栈接管后的四条硬判据 ───────────────────────────────────────────
  group('原生笔迹：压感 / 越界 / 旋转镜像 / 缩放', () {
    testWidgets('压力 0.2 与 0.9 真的进了笔迹（不是恒定线宽）',
        (WidgetTester tester) async {
      final List<List<ImgViewerStroke>> log = <List<ImgViewerStroke>>[];
      await _open(tester, onInk: log.add);
      await _pressureStroke(
        tester,
        const Offset(400, 150),
        const Offset(450, 150),
        pressure: 0.2,
        pointer: 41,
      );
      await _pressureStroke(
        tester,
        const Offset(400, 400),
        const Offset(450, 400),
        pressure: 0.9,
        pointer: 42,
      );
      await _esc(tester);
      final List<ImgViewerStroke> out = log.single;
      print('INK press light=${out.first.pressures} heavy=${out.last.pressures}');
      expect(out.length, 2);
      final List<double> light = out.first.pressures!;
      final List<double> heavy = out.last.pressures!;
      // 每点一个压力值：原生栈按它画粗细，丢了这个列表纸面就退回等宽折线。
      expect(light.length, out.first.points.length);
      expect(heavy.length, out.last.points.length);
      expect(light.reduce(math.max), lessThan(0.4));
      expect(heavy.reduce(math.max), greaterThan(0.8));
    });

    testWidgets('墨层只画在图片盒里：拖出盒子后点全部夹在 0..1',
        (WidgetTester tester) async {
      final List<List<ImgViewerStroke>> log = <List<ImgViewerStroke>>[];
      await _open(tester, onInk: log.add);
      final PagedInkLayer layer = tester.widget<PagedInkLayer>(
        find.byKey(const Key('img-viewer-ink')),
      );
      // 可视裁剪与数据夹取同一口径：盒子的纸张坐标就是 (0,0,300,600)。
      expect(layer.clipRect, Offset.zero & const Size(300, 600));
      await _stroke(tester, const Offset(300, 300), const Offset(900, 900));
      await _esc(tester);
      final ImgViewerStroke s = log.single.single;
      print('INK clip last=${s.points.last}');
      for (final Offset p in s.points) {
        expect(p.dx, inInclusiveRange(0.0, 1.0));
        expect(p.dy, inInclusiveRange(0.0, 1.0));
      }
      // 拖出右下角 ⟹ 每轴都夹到 1，不会回传 2.0 这种越界坐标。
      expect(s.points.last.dx, 1.0);
      expect(s.points.last.dy, 1.0);
    });

    testWidgets('旋转 90° + 镜像后，落笔仍回到图片盒里的同一点',
        (WidgetTester tester) async {
      final List<List<ImgViewerStroke>> log = <List<ImgViewerStroke>>[];
      await _open(tester, onInk: log.add);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.pumpAndSettle();
      // 落点必须同时满足两件事：落在**布局盒**里，且落在**转过来以后**画出来的
      // 图上。旋转是 Transform 画出来的，它不扩命中区（RenderBox 先判自己的
      // size），所以画到盒子外的部分收不到指针 —— 这是看图窗既有的边界，不是
      // 这次改动引入的。(260,375) 两条件都满足。
      final Matrix4 v = tester
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!
          .value;
      // 期望值来自文档口径（imgViewerStageToNorm = 视图逆变换 → 取消旋转/镜像
      // → 除以像素盒）。墨层要是没挂在 img-viewer-transform 里、或纸面原点/
      // 缩放跟盒子对不上，这里就会算到别的归一化点上去。
      final Offset want = _toNorm(const Offset(260, 375), v, q: 1, mir: true);
      await _stroke(tester, const Offset(260, 375), const Offset(300, 375));
      await _esc(tester);
      final ImgViewerStroke s = log.single.single;
      expect(s.points.first.dx, closeTo(want.dx, 1e-6));
      expect(s.points.first.dy, closeTo(want.dy, 1e-6));
      for (final Offset p in s.points) {
        expect(p.dx, inInclusiveRange(0.0, 1.0));
        expect(p.dy, inInclusiveRange(0.0, 1.0));
      }
    });

    testWidgets('图放大 3×：墨层屏幕尺寸跟着变，笔宽（纸面点）不变',
        (WidgetTester tester) async {
      await _open(tester);
      final InteractiveViewer iv = tester.widget<InteractiveViewer>(
        find.byType(InteractiveViewer),
      );
      final double atFit = tester
          .getRect(find.byKey(const Key('img-viewer-ink')))
          .width;
      iv.transformationController!.value = _m(3, 100, -300);
      await tester.pump();
      final double at3x = tester
          .getRect(find.byKey(const Key('img-viewer-ink')))
          .width;
      print('INK zoom layer fit=$atFit 3x=$at3x');
      expect(atFit, closeTo(300, 0.5));
      expect(at3x, closeTo(900, 0.5));
      // 原生口径是「墨在纸上」：笔宽存的是纸面点数（3），屏幕线宽 = 3 × 图缩放。
      // 看图窗的虚拟纸面是图片像素盒（scale 1）⟹ 3× 时屏幕线宽 9px。
      // 这条是**结构**上的保证：墨层在 img-viewer-transform 之内，放大由外层
      // 矩阵做；若把线宽改成「恒定屏幕像素」，就得反向补偿缩放，那正是自绘
      // 那套假笔的老路。
      expect(
        tester.widget<PagedInkLayer>(find.byKey(const Key('img-viewer-ink'))).penWidth,
        3.0,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('img-viewer-transform')),
          matching: find.byKey(const Key('img-viewer-ink')),
        ),
        findsOneWidget,
      );
    });
  });

  group('退出只回传一次', () {
    testWidgets('ESC 连按两次：只回传一组笔迹', (WidgetTester tester) async {
      final List<List<ImgViewerStroke>> log = <List<ImgViewerStroke>>[];
      await _open(tester, onInk: log.add);
      await _stroke(tester, const Offset(400, 200), const Offset(450, 300));
      // 按住 ESC 会走 KeyRepeatEvent；这里连发两次，中间**不等退场动画**。
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      print('INK emit count=${log.length}');
      expect(log.length, 1);
      expect(log.single.length, 1);
    });
  });
}