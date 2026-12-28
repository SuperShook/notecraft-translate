// 「页面上自己矩形截图」那块图的双击入口：判据（纯函数）+ 看图窗字节入口。
//
// 钉住这几件「改坏了也不会报错」的事：
//   1. 命中判据**含右/下边**（Rect.contains 排掉它们 ⟹ 贴着图边的那一下会漏点）。
//   2. 两层截图重叠取面积最小的那块；面积相等取列表里靠后的（后画的在上）。
//   3. 页号不符 / 空列表一律不命中 —— 别的书同一页号那块图不该被点开。
//   4. body 的 img:/rect: 两行缺一不可，宽高 ≤ 0 也没有可点的矩形。
//   5. 字节入口真的能用字节开窗，且**尺寸由调用方给**（不异步解码去猜）；
//      paperRect 原样回传给宿主（涂鸦按它写回页面），onInk == null 与纯看图一致。

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/capture_hit.dart';
import 'package:notecraft/reader/img_viewer.dart';

/// 1x1 PNG（与 img_viewer_test.dart 同一份）：只求 Image 走完一次真实解码。
/// 它的 IHDR 写的是 1x1 —— 与下面传给查看器的 300×600 刻意不同，用来说明
/// 舞台尺寸来自**调用方给的值**，不是从字节里解出来的。
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/'
  'iZk9HQAAAABJRU5ErkJggg==',
);

const Rect _paper = Rect.fromLTWH(340, 310, 200, 100);

CaptureRegion _reg(double l, double t, double w, double h,
        {int page = 0, String rel = 'captures/a.png'}) =>
    CaptureRegion(
      page: page,
      paperRect: Rect.fromLTWH(l, t, w, h),
      relPath: rel,
    );

/// 宿主侧替身：与 hybrid_main 的接线同形（先拿字节，再交给字节入口）。
class _BytesHost extends StatelessWidget {
  const _BytesHost({required this.onInk, this.paperRect});

  final void Function(List<ImgViewerStroke> strokes, Rect paperRect)? onInk;
  final Rect? paperRect;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const Key('host'),
      behavior: HitTestBehavior.opaque,
      onTapUp: (TapUpDetails _) {
        final bool opened = showImgViewerBytes(
          context,
          _png,
          // 300×600：窗口 800×600 时 fit=1.0、偏移 (250,0)，换算能手算。
          pixelWidth: 300,
          pixelHeight: 600,
          paperRect: paperRect,
          onInk: onInk,
        );
        print('HOST-TAP opened=$opened');
      },
      child: const SizedBox.expand(child: ColoredBox(color: Colors.white)),
    );
  }
}

Future<void> _openBytes(
  WidgetTester tester, {
  void Function(List<ImgViewerStroke> strokes, Rect paperRect)? onInk,
  Rect? paperRect,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: _BytesHost(onInk: onInk, paperRect: paperRect)),
    ),
  );
  await tester.tap(find.byKey(const Key('host')));
  await tester.pumpAndSettle();
}

Future<void> _stroke(WidgetTester tester, Offset from, Offset to) async {
  final TestGesture g = await tester.startGesture(
    from,
    kind: PointerDeviceKind.stylus,
    buttons: kPrimaryButton,
  );
  await tester.pump();
  await g.moveTo(to);
  await tester.pump();
  await g.up();
  await tester.pump();
}

void main() {
  group('captureHitAt（纸面命中）', () {
    test('矩形内部命中', () {
      final CaptureRegion? hit = captureHitAt(
        <CaptureRegion>[_reg(340, 310, 200, 100)],
        0,
        const Offset(400, 350),
      );
      expect(hit, isNotNull);
      expect(hit!.relPath, 'captures/a.png');
      expect(hit.paperRect, _paper);
    });

    test('四条边都算命中（含右/下边），外面一点不算', () {
      final List<CaptureRegion> one = <CaptureRegion>[_reg(340, 310, 200, 100)];
      for (final Offset p in <Offset>[
        const Offset(340, 310), // 左上角
        const Offset(540, 310), // 右边界
        const Offset(340, 410), // 下边界
        const Offset(540, 410), // 右下角
        const Offset(440, 310), // 上边界中点
      ]) {
        print('HIT boundary $p');
        expect(captureHitAt(one, 0, p), isNotNull, reason: '$p 应该命中');
      }
      for (final Offset p in <Offset>[
        const Offset(339.9, 350),
        const Offset(540.1, 350),
        const Offset(440, 309.9),
        const Offset(440, 410.1),
      ]) {
        expect(captureHitAt(one, 0, p), isNull, reason: '$p 不该命中');
      }
    });

    test('嵌套：取面积最小的那块（上层小图）', () {
      final CaptureRegion big = _reg(0, 0, 400, 400, rel: 'captures/big.png');
      final CaptureRegion small =
          _reg(100, 100, 50, 50, rel: 'captures/small.png');
      // 列表顺序：先大后小。
      expect(
        captureHitAt(<CaptureRegion>[big, small], 0, const Offset(120, 120))!
            .relPath,
        'captures/small.png',
      );
      // 反过来也取小的：与顺序无关。
      expect(
        captureHitAt(<CaptureRegion>[small, big], 0, const Offset(120, 120))!
            .relPath,
        'captures/small.png',
      );
      // 只落在大图里 → 大图。
      expect(
        captureHitAt(<CaptureRegion>[big, small], 0, const Offset(10, 10))!
            .relPath,
        'captures/big.png',
      );
    });

    test('面积相同时取列表里靠后的（后画的在上）', () {
      final CaptureRegion first = _reg(0, 0, 100, 100, rel: 'captures/1.png');
      final CaptureRegion second = _reg(50, 50, 100, 100, rel: 'captures/2.png');
      expect(
        captureHitAt(<CaptureRegion>[first, second], 0, const Offset(75, 75))!
            .relPath,
        'captures/2.png',
      );
    });

    test('页号不符 → null', () {
      expect(
        captureHitAt(
          <CaptureRegion>[_reg(0, 0, 400, 400, page: 2)],
          1,
          const Offset(10, 10),
        ),
        isNull,
      );
    });

    test('空列表 → null', () {
      expect(captureHitAt(<CaptureRegion>[], 0, const Offset(10, 10)), isNull);
    });
  });

  group('captureFromBody（笔记 body → 矩形）', () {
    test('正常解析：img 相对路径 + 纸张矩形', () {
      final CaptureRegion? r = captureFromBody(
        page: 7,
        body: 'img:captures/cap-20261104-021530.png\n'
            'rect:340.00,310.00,200.00,100.00\n',
      );
      expect(r, isNotNull);
      expect(r!.page, 7);
      expect(r.relPath, 'captures/cap-20261104-021530.png');
      expect(r.paperRect, _paper);
    });

    test('数字带空格照样解析', () {
      final CaptureRegion? r = captureFromBody(
        page: 0,
        body: 'img:captures/a.png\nrect: 340 , 310 , 200 , 100 \n',
      );
      expect(r, isNotNull);
      expect(r!.paperRect, _paper);
    });

    test('缺 img 行 → null', () {
      expect(
        captureFromBody(page: 0, body: 'rect:0,0,10,10\n'),
        isNull,
      );
    });

    test('缺 rect 行 → null（旧数据）', () {
      expect(
        captureFromBody(page: 0, body: 'img:captures/a.png\n'),
        isNull,
      );
    });

    test('宽或高为 0 → null', () {
      expect(
        captureFromBody(page: 0, body: 'img:captures/a.png\nrect:0,0,0,10\n'),
        isNull,
      );
      expect(
        captureFromBody(page: 0, body: 'img:captures/a.png\nrect:0,0,10,0\n'),
        isNull,
      );
    });

    test('rect 不是 4 个数字 → null', () {
      expect(
        captureFromBody(
          page: 0,
          body: 'img:captures/a.png\nrect:0,0,10\n',
        ),
        isNull,
      );
      expect(
        captureFromBody(
          page: 0,
          body: 'img:captures/a.png\nrect:0,0,x,10\n',
        ),
        isNull,
      );
    });
  });

  group('pngPixelSize（读 IHDR）', () {
    test('1x1 PNG → 1x1', () {
      final ({int width, int height})? px = pngPixelSize(_png);
      expect(px, isNotNull);
      expect(px!.width, 1);
      expect(px.height, 1);
    });

    test('不是 PNG / 太短 → null', () {
      expect(pngPixelSize(Uint8List.fromList(<int>[1, 2, 3])), isNull);
      expect(
        pngPixelSize(Uint8List.fromList(List<int>.filled(40, 0))),
        isNull,
      );
    });
  });

  group('showImgViewerBytes（字节入口）', () {
    testWidgets('用字节就能打开看图窗，尺寸走调用方给的值', (WidgetTester tester) async {
      await _openBytes(tester, paperRect: _paper);
      expect(find.byKey(const Key('img-viewer')), findsOneWidget);
      final ImgViewer v = tester.widget<ImgViewer>(find.byType(ImgViewer));
      expect(v.pixelWidth, 300);
      expect(v.pixelHeight, 600);
      expect(v.image, isA<MemoryImage>());
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('img-viewer')), findsNothing);
    });

    testWidgets('涂鸦关窗时把 paperRect 原样回传', (WidgetTester tester) async {
      Rect? gotRect;
      int gotStrokes = -1;
      await _openBytes(
        tester,
        paperRect: _paper,
        onInk: (List<ImgViewerStroke> strokes, Rect paperRect) {
          gotStrokes = strokes.length;
          gotRect = paperRect;
        },
      );
      // 舞台 800×600，图 300×600 时 fit=1.0、盒子在 x 250..550 ⟹ 这两点都在图上。
      await _stroke(tester, const Offset(300, 300), const Offset(400, 400));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      print('BYTES ink strokes=$gotStrokes rect=$gotRect');
      expect(gotStrokes, 1);
      expect(gotRect, _paper);
    });

    testWidgets('onInk == null：画了也不崩、关窗无回调', (WidgetTester tester) async {
      await _openBytes(tester, paperRect: _paper);
      await _stroke(tester, const Offset(300, 300), const Offset(400, 400));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('img-viewer')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
