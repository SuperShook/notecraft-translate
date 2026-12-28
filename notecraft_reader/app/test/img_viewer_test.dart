// EPUB 插图查看器的判据与交互回归。
//
// 钉住这几件「不报错也不会有人发现」的事：
//   1. 命中判据用的是**纸张坐标**，而 ImageItem 的 x/y 是正文区坐标 ——
//      少减 contentOrigin，整页的图都差一个页边距，点图永远点不中。
//   2. 容差 1pt 之内算命中、之外不算（否则紧挨着图的正文行会被吞掉）。
//   3. 多图重叠取面积小的那张（上层），面积相同取后画的。
//   4. 旋转/镜像真的改了矩阵（Matrix4 的数字，不是「看起来变了」）。
//   5. 弹窗真的透明（barrier 与 Material 都是 0x00000000，舞台上没有黑块）。
//   6. 舞台是整窗的 InteractiveViewer + 原始像素尺寸的 child，初始矩阵 = fit
//      并居中；旋转 90° 时 fit 基准跟着宽高互换。百分比是**相对 fit** 的倍数。

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/reader/img_viewer.dart';

/// 1x1 PNG（Pillow 生成）。查看器只做布局与矩阵，这 70 字节足够让 Image 走完
/// 一次真实解码，且不引入资源文件。
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/'
  'iZk9HQAAAABJRU5ErkJggg==',
);

/// 纸面矩形恒为 200×100（保证宿主点击点 (400,300) 一定落在图上）；
/// 原始像素尺寸可换 —— 查看器的舞台与 fit 只看它。
ImageItem _img({
  double x = 10,
  double y = 10,
  double w = 100,
  double h = 60,
  String path = 'images/a.png',
  int naturalWidth = 300,
  int naturalHeight = 600,
}) => ImageItem(
  x: x,
  y: y,
  path: path,
  naturalWidth: naturalWidth.toDouble(),
  naturalHeight: naturalHeight.toDouble(),
  width: w,
  height: h,
);

LaidOutPage _page(List<PageItem> items, {Offset origin = Offset.zero}) =>
    LaidOutPage(size: PageSize.ebook, items: items, contentOrigin: origin);

// ── 宿主侧的一个最小替身 ────────────────────────────────────────────────
// 与 hybrid_main 的接线同形：抬起 → showImgViewerIfHit（命中就吞掉点击）。
class _Host extends StatelessWidget {
  const _Host({required this.page});

  final LaidOutPage page;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const Key('host'),
      behavior: HitTestBehavior.opaque,
      onTapUp: (TapUpDetails d) {
        final bool swallowed = showImgViewerIfHit(
          context,
          page,
          d.localPosition,
          imageOf: (ImageItem _) => MemoryImage(_png),
        );
        print(
          'HOST-TAP at ${d.localPosition.dx.toStringAsFixed(1)},'
          '${d.localPosition.dy.toStringAsFixed(1)} swallowed=$swallowed',
        );
      },
      // 必须 expand：ColoredBox 没有 child，父约束一松就缩成 0x0 ⟹ 点不中。
      child: const SizedBox.expand(child: ColoredBox(color: Colors.white)),
    );
  }
}

Future<void> _openViewer(
  WidgetTester tester, {
  int px = 300,
  int py = 600,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: _Host(
          page: _page(<PageItem>[
            _img(
              x: 300,
              y: 250,
              w: 200,
              h: 100,
              naturalWidth: px,
              naturalHeight: py,
            ),
          ]),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const Key('host')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('img-viewer')), findsOneWidget);
}

/// 里层 Transform（旋转/镜像）的矩阵。
List<double> _viewMatrix(WidgetTester tester) => tester
    .widget<Transform>(find.byKey(const Key('img-viewer-transform')))
    .transform
    .storage
    .toList();

/// InteractiveViewer 真正在用的那个矩阵（缩放/平移）。
Matrix4 _viewerMatrix(WidgetTester tester) => tester
    .widget<InteractiveViewer>(find.byType(InteractiveViewer))
    .transformationController!
    .value;

/// 舞台尺寸 = 查看器铺满的那个窗口。
Size _stage(WidgetTester tester) =>
    tester.getSize(find.byType(InteractiveViewer));

double _fitOf(Size stage, double w, double h) =>
    math.min(stage.width / w, stage.height / h);

/// 矩阵的**平面**缩放。不要用 getMaxScaleOnAxis()：它把 m22（恒为 1）也算进
/// max，fit 比例一小于 1 就顶成 1.0，断言会看不出 fit 到底落没落。
double _matScale(Matrix4 m) {
  final List<double> s = m.storage;
  return math.sqrt(s[0] * s[0] + s[1] * s[1]);
}

String _zoomText(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('img-viewer-zoom-pct'))).data!;

void main() {
  group('epubImageHitAt', () {
    test('命中：点在插图矩形内', () {
      final ImageItem? hit = epubImageHitAt(
        _page(<PageItem>[_img()]),
        const Offset(50, 30),
      );
      print('HIT path=${hit?.path}');
      expect(hit, isNotNull);
      expect(hit!.path, 'images/a.png');
    });

    test('未命中：矩形外（页面上别处）返回 null', () {
      final LaidOutPage page = _page(<PageItem>[_img()]);
      expect(epubImageHitAt(page, const Offset(400, 400)), isNull);
      // 恰好越过右下角 1.5pt：容差之外。
      expect(epubImageHitAt(page, const Offset(111.5, 71.5)), isNull);
    });

    test('1pt 容差：边缘外 0.8pt 算命中，1.5pt 不算', () {
      final LaidOutPage page = _page(<PageItem>[_img()]);
      final ImageItem? near = epubImageHitAt(page, const Offset(9.2, 9.2));
      final ImageItem? far = epubImageHitAt(page, const Offset(8.5, 8.5));
      print(
        'TOL near=${near?.path} far=${far?.path} '
        'zeroTol=${epubImageHitAt(page, const Offset(9.2, 9.2), tolerance: 0)?.path}',
      );
      expect(near, isNotNull);
      expect(far, isNull);
      expect(
        epubImageHitAt(page, const Offset(9.2, 9.2), tolerance: 0),
        isNull,
      );
    });

    test('重叠取面积小的（上层）；面积相同取后画的', () {
      final LaidOutPage overlapped = _page(<PageItem>[
        _img(path: 'images/big.png', x: 0, y: 0, w: 300, h: 300),
        _img(path: 'images/small.png', x: 10, y: 10, w: 60, h: 60),
      ]);
      final ImageItem? hit = epubImageHitAt(overlapped, const Offset(30, 30));
      print('OVERLAP path=${hit?.path} area=${hit?.width}x${hit?.height}');
      expect(hit!.path, 'images/small.png');

      final LaidOutPage tie = _page(<PageItem>[
        _img(path: 'images/first.png', x: 0, y: 0, w: 100, h: 100),
        _img(path: 'images/second.png', x: 20, y: 20, w: 100, h: 100),
      ]);
      expect(
        epubImageHitAt(tie, const Offset(50, 50))!.path,
        'images/second.png',
      );
    });

    test('contentOrigin 偏移：正文区坐标 vs 纸张坐标', () {
      // 正文区从纸张 (20,30) 开始 ⟹ 图在纸张上的矩形是 (30,40)-(130,100)。
      final LaidOutPage page = _page(<PageItem>[
        _img(),
      ], origin: const Offset(20, 30));
      print(
        'ORIGIN in=${epubImageHitAt(page, const Offset(50, 60))?.path} '
        'out=${epubImageHitAt(page, const Offset(15, 15))?.path}',
      );
      expect(epubImageHitAt(page, const Offset(50, 60)), isNotNull);
      expect(epubImageHitAt(page, const Offset(15, 15)), isNull);
    });
  });

  group('ImgViewer', () {
    testWidgets('点图打开弹窗：文件名 / 原始尺寸 / fit 后 100%', (WidgetTester tester) async {
      await _openViewer(tester);
      expect(find.byKey(const Key('img-viewer')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('img-viewer-name'))).data,
        'a.png',
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('img-viewer-pixels'))).data,
        '300 × 600 px',
      );
      // 百分比是相对 fit 的倍数：装进窗口那一刻就是 100%。
      expect(_zoomText(tester), '100%');
    });

    testWidgets('透明：barrier 与 Material 都是 0x00000000，舞台上没有黑块', (
      WidgetTester tester,
    ) async {
      await _openViewer(tester);
      final BuildContext ctx = tester.element(
        find.byKey(const Key('img-viewer')),
      );
      final ModalRoute<dynamic>? route = ModalRoute.of(ctx);
      expect(route, isNotNull);
      final Color? barrier = route!.barrierColor;
      expect(barrier, const Color(0x00000000));

      final Material material = tester.widget<Material>(
        find.byKey(const Key('img-viewer')),
      );
      expect(material.color, const Color(0x00000000));

      // 原来的黑底 ColoredBox(0xFF000000) 必须没了：整块黑板会把读者页盖住。
      final List<ColoredBox> blacks = tester
          .widgetList<ColoredBox>(find.byType(ColoredBox))
          .where((ColoredBox b) => b.color == const Color(0xFF000000))
          .toList();
      expect(blacks, isEmpty);

      print(
        'TRANSPARENT barrier=$barrier material=${material.color} '
        'blackBoxes=${blacks.length}',
      );
    });

    testWidgets('舞台：整窗 InteractiveViewer + constrained=false + 原始像素 child', (
      WidgetTester tester,
    ) async {
      await _openViewer(tester);
      final InteractiveViewer iv = tester.widget<InteractiveViewer>(
        find.byType(InteractiveViewer),
      );
      expect(iv.constrained, isFalse);
      expect(iv.minScale, 0.1);
      expect(iv.maxScale, 20);
      expect(iv.boundaryMargin.left.isInfinite, isTrue);
      expect(iv.boundaryMargin.top.isInfinite, isTrue);

      // child 就是按原始像素尺寸摆的那块 SizedBox。
      final SizedBox box = iv.child! as SizedBox;
      expect(box.width, 300);
      expect(box.height, 600);
      // 渲染出来也是 300×600：1px = 1px，没有按 contain 缩过的基准尺寸。
      expect(
        tester.getSize(find.byKey(const Key('img-viewer-transform'))),
        const Size(300, 600),
      );

      // 占满整个窗口：0.94 的框与 16pt 的 Padding 都不在了。
      final Size stage = _stage(tester);
      expect(tester.getSize(find.byKey(const Key('img-viewer'))), stage);
      expect(
        stage.width,
        closeTo(
          tester.view.physicalSize.width / tester.view.devicePixelRatio,
          0.5,
        ),
      );
      expect(
        stage.height,
        closeTo(
          tester.view.physicalSize.height / tester.view.devicePixelRatio,
          0.5,
        ),
      );
      print('STAGE size=$stage child=${box.width}x${box.height}');
    });

    testWidgets('首帧后矩阵 = fit 且居中（1600×2400 大图不顶左上角）', (
      WidgetTester tester,
    ) async {
      await _openViewer(tester, px: 1600, py: 2400);
      const double w = 1600;
      const double h = 2400;
      final Size stage = _stage(tester);
      final double fit = _fitOf(stage, w, h);
      final Matrix4 m = _viewerMatrix(tester);
      final double tx = (stage.width - w * fit) / 2;
      final double ty = (stage.height - h * fit) / 2;

      expect(fit, lessThan(1)); // 大图：fit 必然小于 1:1
      expect(_matScale(m), closeTo(fit, 1e-9));
      expect(m.storage[12], closeTo(tx, 1e-9));
      expect(m.storage[13], closeTo(ty, 1e-9));

      // 图整张都在窗口内，且正中对齐（不是顶在左上角）。
      final Rect onScreen = Rect.fromLTWH(tx, ty, w * fit, h * fit);
      expect(onScreen.center, Offset(stage.width / 2, stage.height / 2));
      expect(onScreen.left, greaterThanOrEqualTo(-1e-9));
      expect(onScreen.top, greaterThanOrEqualTo(-1e-9));
      expect(onScreen.right, lessThanOrEqualTo(stage.width + 1e-9));
      expect(onScreen.bottom, lessThanOrEqualTo(stage.height + 1e-9));

      // 装进窗口 = 100%：绝对矩阵缩放是 0.25，但显示不能是 25%。
      expect(_zoomText(tester), '100%');
      print(
        'FIT stage=$stage fit(min(${stage.width}/$w, ${stage.height}/$h))=$fit '
        'scale=${_matScale(m)} tx=$tx ty=$ty rect=$onScreen '
        'zoom=${_zoomText(tester)}',
      );
    });

    testWidgets('旋转 90°：矩阵 m00/m10/m01/m11 = 0/1/-1/0', (
      WidgetTester tester,
    ) async {
      await _openViewer(tester);
      final List<double> before = _viewMatrix(tester);
      print(
        'MATRIX before m00=${before[0]} m10=${before[1]} '
        'm01=${before[4]} m11=${before[5]}',
      );

      await tester.tap(find.byKey(const Key('img-viewer-rotate')));
      await tester.pump();

      final List<double> after = _viewMatrix(tester);
      print(
        'MATRIX rotate90 m00=${after[0]} m10=${after[1]} '
        'm01=${after[4]} m11=${after[5]}',
      );
      expect(after[0], closeTo(0, 1e-9));
      expect(after[1], closeTo(1, 1e-9));
      expect(after[4], closeTo(-1, 1e-9));
      expect(after[5], closeTo(0, 1e-9));
    });

    testWidgets('旋转 90° 后 fit 基准互换：宽高对调，仍居中整张可见', (WidgetTester tester) async {
      await _openViewer(tester); // 300×600
      const double w = 300;
      const double h = 600;
      final Size stage = _stage(tester);
      final double fitBefore = _fitOf(stage, w, h);
      expect(_matScale(_viewerMatrix(tester)), closeTo(fitBefore, 1e-9));

      await tester.tap(find.byKey(const Key('img-viewer-rotate')));
      await tester.pumpAndSettle();

      // 转完屏上占的是 600×300 ⟹ fit 按宽高互换算。
      final double fitAfter = _fitOf(stage, h, w);
      final Matrix4 m = _viewerMatrix(tester);
      expect(fitAfter, isNot(closeTo(fitBefore, 1e-9)));
      expect(_matScale(m), closeTo(fitAfter, 1e-9));

      // 盒子中心 = 窗口中心；旋转后的外接矩形仍在窗口内。
      final Rect box = Rect.fromLTWH(
        m.storage[12],
        m.storage[13],
        w * fitAfter,
        h * fitAfter,
      );
      expect(box.center, Offset(stage.width / 2, stage.height / 2));
      final Rect content = Rect.fromCenter(
        center: box.center,
        width: h * fitAfter,
        height: w * fitAfter,
      );
      expect(content.width, lessThanOrEqualTo(stage.width + 1e-9));
      expect(content.height, lessThanOrEqualTo(stage.height + 1e-9));
      expect(content.center, Offset(stage.width / 2, stage.height / 2));

      // 重新 fit 之后仍是 100%（不是 133% 也不是 100% × 旧 fit）。
      expect(_zoomText(tester), '100%');
      print(
        'ROTATE-FIT before=$fitBefore after=$fitAfter '
        'scale=${_matScale(m)} tx=${m.storage[12]} '
        'ty=${m.storage[13]} content=$content',
      );
    });

    testWidgets('镜像：矩阵 m00 翻成 -1，m11 保持 1', (WidgetTester tester) async {
      await _openViewer(tester);
      await tester.tap(find.byKey(const Key('img-viewer-mirror')));
      await tester.pump();

      final List<double> m = _viewMatrix(tester);
      print(
        'MATRIX mirror m00=${m[0]} m10=${m[1]} '
        'm01=${m[4]} m11=${m[5]}',
      );
      expect(m[0], -1);
      expect(m[1], closeTo(0, 1e-9));
      expect(m[4], closeTo(0, 1e-9));
      expect(m[5], 1);

      // 再点一次回到不镜像 —— 开关是幂等的来回，不是「只能翻一次」。
      await tester.tap(find.byKey(const Key('img-viewer-mirror')));
      await tester.pump();
      expect(_viewMatrix(tester)[0], 1);
    });

    testWidgets('旋转 + 镜像同时开：m01 与 m10 都变 1（S·R 不是 R·S）', (
      WidgetTester tester,
    ) async {
      await _openViewer(tester);
      await tester.tap(find.byKey(const Key('img-viewer-rotate')));
      await tester.tap(find.byKey(const Key('img-viewer-mirror')));
      await tester.pump();

      final List<double> m = _viewMatrix(tester);
      print(
        'MATRIX rot90+mirror m00=${m[0]} m10=${m[1]} '
        'm01=${m[4]} m11=${m[5]}',
      );
      expect(m[0], closeTo(0, 1e-9));
      expect(m[1], closeTo(1, 1e-9));
      expect(m[4], closeTo(1, 1e-9));
      expect(m[5], closeTo(0, 1e-9));
    });

    testWidgets('缩放百分比相对 fit：捏合放大后是倍数，不是绝对缩放', (WidgetTester tester) async {
      await _openViewer(tester, px: 1600, py: 2400);
      const double w = 1600;
      const double h = 2400;
      final Size stage = _stage(tester);
      final double fit = _fitOf(stage, w, h);
      expect(fit, lessThan(0.5)); // 绝对矩阵缩放大约只有 0.25

      // 图在 x 200..600、y 0..600（fit 之后）。
      // 先迈一小步把 tap 挤出竞技场（否则 ScaleGestureRecognizer 要到第一次
      // 大位移之后才拿到基线，details.scale 会少算一大截），再拉开。
      final TestGesture a = await tester.startGesture(const Offset(340, 300));
      final TestGesture b = await tester.startGesture(const Offset(460, 300));
      await tester.pump();
      await a.moveBy(const Offset(-20, 0));
      await b.moveBy(const Offset(20, 0));
      await tester.pump();
      await a.moveTo(const Offset(60, 300));
      await b.moveTo(const Offset(740, 300));
      await tester.pump();
      await a.up();
      await b.up();
      await tester.pumpAndSettle();

      final Matrix4 m = _viewerMatrix(tester);
      final double ratio = _matScale(m) / fit;
      expect(ratio, greaterThan(1.5)); // 确实被放大了
      expect(_zoomText(tester), '${(ratio * 100).round()}%');
      expect(_zoomText(tester), isNot('${(_matScale(m) * 100).round()}%'));
      print(
        'PINCH fit=$fit matrixScale=${_matScale(m)} '
        'ratio=${ratio.toStringAsFixed(3)} zoom=${_zoomText(tester)}',
      );
    });

    testWidgets('快捷键 ESC / R / M：ESC 关、R 转、M 镜像', (WidgetTester tester) async {
      await _openViewer(tester);
      final double fitScale = _matScale(_viewerMatrix(tester));

      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pumpAndSettle();
      expect(_viewMatrix(tester)[1], closeTo(1, 1e-9)); // 转了 90°
      // R 与按钮同一效果：<= 1 倍时重新 fit。
      expect(
        _matScale(_viewerMatrix(tester)),
        closeTo(_fitOf(_stage(tester), 600, 300), 1e-9),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.pump();
      expect(_viewMatrix(tester)[4], closeTo(1, 1e-9)); // 又镜像了
      // 镜像不动外接尺寸 ⟹ 矩阵缩放不该变。
      expect(
        _matScale(_viewerMatrix(tester)),
        closeTo(_fitOf(_stage(tester), 600, 300), 1e-9),
      );
      expect(fitScale, isNot(closeTo(0, 1e-9)));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('img-viewer')), findsNothing);
    });

    testWidgets('点空白不打开弹窗（判据未命中不吞点击）', (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: _Host(page: _page(<PageItem>[_img()]))),
        ),
      );
      await tester.tap(find.byKey(const Key('host')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('img-viewer')), findsNothing);
    });

    testWidgets('点图外阅读器区域不关闭，X关闭', (WidgetTester tester) async {
      await _openViewer(tester);
      await tester.tapAt(const Offset(60, 300));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('img-viewer')), findsOneWidget);
      await tester.tap(find.byKey(const Key('img-viewer-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('img-viewer')), findsNothing);
    });

    testWidgets('点阅读器边框不关闭图片弹窗', (WidgetTester tester) async {
      await _openViewer(tester);
      await tester.tapAt(const Offset(4, 300));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('img-viewer')), findsOneWidget);
      await tester.tap(find.byKey(const Key('img-viewer-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('img-viewer')), findsNothing);
    });

    testWidgets('点阅读器底层区域不关闭，X关闭', (WidgetTester tester) async {
      await _openViewer(tester);
      await tester.tapAt(const Offset(60, 300));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('img-viewer')), findsOneWidget);
      await tester.tap(find.byKey(const Key('img-viewer-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('img-viewer')), findsNothing);
    });

    testWidgets('右下胶囊的 X 关闭', (WidgetTester tester) async {
      await _openViewer(tester);
      await tester.tap(find.byKey(const Key('img-viewer-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('img-viewer')), findsNothing);
    });

    // 超大扫描件（8000×12000 放进 800×600）fit 只有 0.05：缩放下限若硬写 0.1，
    // 用户一放大就再也缩不回「整张可见」。
    testWidgets('超大图：minScale 跟着 fit 走，首帧仍整张可见', (WidgetTester tester) async {
      await _openViewer(tester, px: 8000, py: 12000);
      final InteractiveViewer iv = tester.widget<InteractiveViewer>(
        find.byType(InteractiveViewer),
      );
      final Size stage = _stage(tester);
      final double fit = _fitOf(stage, 8000, 12000);
      expect(fit, lessThan(0.1), reason: '前提：fit 真的比默认下限还小');
      expect(iv.minScale, closeTo(fit, 1e-9));
      expect(_matScale(_viewerMatrix(tester)), closeTo(fit, 1e-9));
      print(
        'MINSCALE stage=' +
            stage.toString() +
            ' fit=' +
            fit.toString() +
            ' minScale=' +
            iv.minScale.toString() +
            ' scale=' +
            _matScale(_viewerMatrix(tester)).toString(),
      );
    });
  });

  // 用户裁定 2026-11-05：图片不能高过阅读区（压住顶栏很难受），
  // 弹窗背景要「稍微变暗」。两条都能从设置面板调，所以判据必须可测。
  group('阅读区边界与背景压暗', () {
    Future<void> pumpRaw(WidgetTester tester, ImgViewer viewer) async {
      await tester.pumpWidget(MaterialApp(home: Material(child: viewer)));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('confine 生效：舞台正好是那块矩形，横向/纵向都不越界', (WidgetTester tester) async {
      const Rect area = Rect.fromLTWH(40, 120, 600, 400);
      await pumpRaw(
        tester,
        ImgViewer(
          image: MemoryImage(_png),
          name: 'a.png',
          pixelWidth: 400,
          pixelHeight: 400,
          confine: area,
          dim: 0.2,
        ),
      );
      final Rect stage = tester.getRect(find.byType(InteractiveViewer));
      expect(stage.left, closeTo(area.left, 0.01));
      expect(stage.top, closeTo(area.top, 0.01));
      expect(stage.width, closeTo(area.width, 0.01));
      expect(stage.height, closeTo(area.height, 0.01));
      // fit 按阅读区算 ⟹ 打开时正好装进这块，不会顶到区外。
      final double fit = _matScale(_viewerMatrix(tester));
      expect(fit, closeTo(math.min(600 / 400, 400 / 400), 1e-9));
      print('CONFINE stage=' + stage.toString() + ' fit=' + fit.toString());
    });

    testWidgets('confine 为空 ⟹ 舞台退回整窗（旧行为）', (WidgetTester tester) async {
      await pumpRaw(
        tester,
        ImgViewer(
          image: MemoryImage(_png),
          name: 'a.png',
          pixelWidth: 400,
          pixelHeight: 400,
        ),
      );
      final Rect stage = tester.getRect(find.byType(InteractiveViewer));
      final Size window =
          tester.view.physicalSize / tester.view.devicePixelRatio;
      expect(stage.width, closeTo(window.width, 0.01));
      expect(stage.height, closeTo(window.height, 0.01));
    });

    testWidgets('背景压暗：dim>0 才铺黑，透明度等于设定值', (WidgetTester tester) async {
      await pumpRaw(
        tester,
        ImgViewer(
          image: MemoryImage(_png),
          name: 'a.png',
          pixelWidth: 100,
          pixelHeight: 100,
          dim: 0.25,
        ),
      );
      final ColoredBox dimBox = tester.widget<ColoredBox>(
        find.byKey(const Key('img-viewer-dim')),
      );
      expect(dimBox.color.a, closeTo(0.25, 0.001));

      await pumpRaw(
        tester,
        ImgViewer(
          image: MemoryImage(_png),
          name: 'a.png',
          pixelWidth: 100,
          pixelHeight: 100,
          dim: 0,
        ),
      );
      expect(
        find.byKey(const Key('img-viewer-dim')),
        findsNothing,
        reason: '0 = 全透，不许留黑块',
      );
    });
  });
}
