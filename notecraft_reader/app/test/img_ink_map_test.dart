// 看图窗涂鸦 → 页内墨迹的换算回归。
//
// 钉住四件「改坏了不会报错」的事：
//   1. 归一化 (0..1) 落在图在纸上的矩形里，且 0/1 恰好是四条边（浮点不外溢）；
//   2. 线宽按图片宽等比缩小并夹在 0.6..40pt（太细看不见、太粗糊一页）；
//   3. 退化矩形不产出任何点（NaN / 0 宽不许进笔迹）；
//   4. onInk 交出来的 paperRect 就是 epubImageRect 那一个矩形 —— 宿主拿它做
//      一次乘法，矩形错了整组墨都会错位。

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/reader/img_ink_map.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/img_viewer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

/// 1x1 PNG（与 img_viewer_test.dart 同一份）。
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/'
  'iZk9HQAAAABJRU5ErkJggg==',
);

const ImageItem _item = ImageItem(
  x: 300,
  y: 250,
  path: 'images/a.png',
  naturalWidth: 300,
  naturalHeight: 600,
  width: 200,
  height: 100,
);

/// contentOrigin 故意非零：判据与矩形都要 shift 一次，忘了就会差一个页边距。
LaidOutPage get _page => LaidOutPage(
  size: PageSize.ebook,
  contentOrigin: const Offset(40, 60),
  items: <PageItem>[_item],
);

class _RectHost extends StatelessWidget {
  const _RectHost({required this.onInk});

  final void Function(List<ImgViewerStroke> strokes, Rect rect)? onInk;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const Key('host'),
      behavior: HitTestBehavior.opaque,
      onTapUp: (TapUpDetails _) {
        // 纸张点 (400,350) 落在图内（x 340..540, y 310..410）。
        showImgViewerIfHit(
          context,
          _page,
          const Offset(400, 350),
          imageOf: (ImageItem _) => MemoryImage(_png),
          onInk: onInk,
        );
      },
      child: const SizedBox.expand(child: ColoredBox(color: Colors.white)),
    );
  }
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
  group('imgInkNormToPaper（归一化 → 纸张点）', () {
    const Rect r = Rect.fromLTWH(100, 200, 200, 100);

    test('0/1 四个角恰好落在矩形四角', () {
      expect(imgInkNormToPaper(Offset.zero, r), const Offset(100, 200));
      expect(imgInkNormToPaper(const Offset(1, 0), r), const Offset(300, 200));
      expect(imgInkNormToPaper(const Offset(0, 1), r), const Offset(100, 300));
      expect(imgInkNormToPaper(const Offset(1, 1), r), const Offset(300, 300));
    });

    test('非方形矩形按宽高各自缩放，中点在中点', () {
      final Offset p = imgInkNormToPaper(const Offset(0.5, 0.5), r);
      print('INK mid=${p.dx},${p.dy}');
      expect(p.dx, closeTo(200, 1e-9));
      expect(p.dy, closeTo(250, 1e-9));
      final Offset q = imgInkNormToPaper(const Offset(0.25, 0.75), r);
      expect(q.dx, closeTo(150, 1e-9));
      expect(q.dy, closeTo(275, 1e-9));
    });

    test('越界归一化值夹回矩形（浮点不外溢一个纸外点）', () {
      final Offset lo = imgInkNormToPaper(const Offset(-0.2, -0.2), r);
      final Offset hi = imgInkNormToPaper(const Offset(1.4, 1.4), r);
      print('INK clamp lo=$lo hi=$hi');
      expect(lo, const Offset(100, 200));
      expect(hi, const Offset(300, 300));
    });

    test('退化矩形：返回左上角，绝不产出 NaN', () {
      const Rect zeroW = Rect.fromLTWH(10, 20, 0, 50);
      const Rect zeroH = Rect.fromLTWH(10, 20, 50, 0);
      const Rect nan = Rect.fromLTWH(double.nan, 0, 10, 10);
      expect(imgInkRectDegenerate(zeroW), isTrue);
      expect(imgInkRectDegenerate(nan), isTrue);
      expect(imgInkNormToPaper(const Offset(0.5, 0.5), zeroW), const Offset(10, 20));
      expect(imgInkNormToPaper(const Offset(0.5, 0.5), zeroH), const Offset(10, 20));
      expect(imgInkNormToPaper(const Offset(0.5, 0.5), nan).dx.isFinite, isTrue);
    });
  });

  group('imgInkWidthToPaper（线宽 clamp）', () {
    const Rect r = Rect.fromLTWH(0, 0, 200, 100);

    test('正常换算 = widthNorm × 矩形宽', () {
      expect(imgInkWidthToPaper(0.01, r), closeTo(2.0, 1e-9));
      expect(imgInkWidthToPaper(0.1, r), closeTo(20.0, 1e-9));
    });

    test('下限 0.6pt：太细的笔不缩成亚像素', () {
      print('INK w-min=${imgInkWidthToPaper(0.001, r)}');
      expect(imgInkWidthToPaper(0.001, r), kImgInkMinWidthPt);
      expect(imgInkWidthToPaper(0, r), kImgInkMinWidthPt);
      expect(kImgInkMinWidthPt, 0.6);
    });

    test('上限 40pt：极端放大不糊满一页', () {
      print('INK w-max=${imgInkWidthToPaper(5.0, r)}');
      expect(imgInkWidthToPaper(5.0, r), kImgInkMaxWidthPt);
      expect(kImgInkMaxWidthPt, 40.0);
    });

    test('退化矩形给下限（0 宽的墨等于不存在）', () {
      expect(imgInkWidthToPaper(0.01, const Rect.fromLTWH(0, 0, 0, 0)),
          kImgInkMinWidthPt);
    });
  });

  group('imgInkPointsToPaper（换算 + 去重）', () {
    const Rect r = Rect.fromLTWH(0, 0, 100, 50);

    test('相邻 < 0.05pt 的点删掉，>= 0.05pt 保留', () {
      // 宽 100 ⟹ 归一化 0.0004 = 0.04pt（删）、0.0006 = 0.06pt（留）。
      final List<Offset> out = imgInkPointsToPaper(const <Offset>[
        Offset.zero,
        Offset(0.0004, 0),
        Offset(0.01, 0),
        Offset(0.0102, 0),
        Offset(0.5, 0.5),
      ], r);
      print('INK dedup n=${out.length} $out');
      expect(out.length, 3);
      expect(out.first, Offset.zero);
      expect(out[1].dx, closeTo(1.0, 1e-9));
      expect(out[2], const Offset(50, 25));
    });

    test('首点永远保留，空列表仍然是空列表', () {
      expect(imgInkPointsToPaper(const <Offset>[], r), isEmpty);
      expect(imgInkPointsToPaper(const <Offset>[Offset(0.5, 0.5)], r).length, 1);
    });

    test('退化矩形 ⟹ 空列表（不留纸角一堆点墨）', () {
      expect(imgInkPointsToPaper(const <Offset>[Offset.zero], Rect.zero), isEmpty);
    });
  });

  group('imgInkToStrokes（宿主那一步的纯函数）', () {
    const Rect r = Rect.fromLTWH(340, 310, 200, 100);

    test('字段正确：tool / pane / page / bookKey / color / width / points', () {
      final List<FreehandStroke> made = imgInkToStrokes(
        strokes: const <ImgViewerStroke>[
          ImgViewerStroke(
            points: <Offset>[Offset.zero, Offset(1, 1)],
            widthNorm: 0.02,
            color: Color(0xFF112233),
          ),
        ],
        paperRect: r,
        pane: 2,
        page: 7,
        bookKey: 'book#1',
      );
      expect(made.length, 1);
      final FreehandStroke s = made.single;
      print('INK stroke pane=${s.pane} page=${s.page} w=${s.width} '
          'p0=${s.points.first} p1=${s.points.last}');
      expect(s.tool, InkTool.pen);
      expect(s.pane, 2);
      expect(s.page, 7);
      expect(s.bookKey, 'book#1');
      expect(s.color, const Color(0xFF112233));
      expect(s.width, closeTo(4.0, 1e-9)); // 0.02 × 200
      expect(s.points.length, 2);
      expect(s.points.first, const Offset(340, 310));
      expect(s.points.last, const Offset(540, 410));
    });

    test('橡皮轨迹不回写、退化矩形整组不产出', () {
      expect(
        imgInkToStrokes(
          strokes: const <ImgViewerStroke>[
            ImgViewerStroke(
              points: <Offset>[Offset.zero],
              widthNorm: 0.01,
              color: Color(0xFF000000),
              eraserApplied: true,
            ),
          ],
          paperRect: r,
          pane: 1,
          page: 0,
          bookKey: 'b',
        ),
        isEmpty,
      );
      expect(
        imgInkToStrokes(
          strokes: const <ImgViewerStroke>[
            ImgViewerStroke(
              points: <Offset>[Offset.zero, Offset(1, 1)],
              widthNorm: 0.01,
              color: Color(0xFF000000),
            ),
          ],
          paperRect: Rect.zero,
          pane: 1,
          page: 0,
          bookKey: 'b',
        ),
        isEmpty,
      );
    });

    test('pane 必须 1 基（0 会触发 Stroke 的断言）', () {
      expect(
        () => imgInkToStrokes(
          strokes: const <ImgViewerStroke>[
            ImgViewerStroke(
              points: <Offset>[Offset.zero],
              widthNorm: 0.01,
              color: Color(0xFF000000),
            ),
          ],
          paperRect: r,
          pane: 0,
          page: 0,
          bookKey: 'b',
        ),
        throwsA(isA<AssertionError>()),
      );
    });
  });

  group('撤销粒度（commitGroup）', () {
    test('一组笔迹只占一步撤销：撤一次整组消失', () {
      final InkController c = InkController();
      Stroke mk(int i) => FreehandStroke(
        tool: InkTool.pen,
        pane: 1,
        page: 0,
        bookKey: 'b',
        points: <Offset>[Offset(i.toDouble(), 0)],
        width: 1,
      );
      c.commitGroup(<Stroke>[mk(0), mk(1), mk(2)]);
      print('INK group depth=${c.history.undoDepth} n=${c.strokes.length}');
      expect(c.strokes.length, 3);
      expect(c.history.undoDepth, 1);
      c.undo();
      expect(c.strokes, isEmpty);
      expect(c.history.undoDepth, 0);
    });

    test('空列表不进栈（不产生空步）', () {
      final InkController c = InkController();
      c.commitGroup(const <Stroke>[]);
      expect(c.history.undoDepth, 0);
    });
  });

  group('宿主接线：onInk 交出的 paperRect', () {
    testWidgets('paperRect == epubImageRect(hit, contentOrigin: page.contentOrigin)',
        (WidgetTester tester) async {
      Rect? got;
      List<ImgViewerStroke>? gotStrokes;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: _RectHost(
              onInk: (List<ImgViewerStroke> s, Rect rect) {
                gotStrokes = s;
                got = rect;
              },
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('host')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('img-viewer')), findsOneWidget);

      // 窗口 800×600、图 300×600 ⟹ fit=1、盒子 x 250..550；手写笔直接落墨。
      await tester.tap(find.byKey(const Key('img-viewer-ink-pen')));
      await tester.pump();
      await _stroke(tester, const Offset(350, 200), const Offset(450, 400));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      print('INK rect=$got n=${gotStrokes?.length}');
      expect(got, isNotNull);
      expect(got!.left, closeTo(340, 1e-6));
      expect(got!.top, closeTo(310, 1e-6));
      expect(got!.width, closeTo(200, 1e-6));
      expect(got!.height, closeTo(100, 1e-6));
      expect(got, epubImageRect(_item, contentOrigin: _page.contentOrigin));
      expect(gotStrokes, isNotEmpty);
      // 归一化点经同一个矩形换算后必须落在矩形内。
      for (final Offset n in gotStrokes!.first.points) {
        final Offset p = imgInkNormToPaper(n, got!);
        expect(got!.inflate(0.001).contains(p), isTrue);
      }
    });

    testWidgets('onInk == null：只画一笔再关，不崩、正常关窗', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: _RectHost(onInk: null))),
      );
      await tester.tap(find.byKey(const Key('host')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('img-viewer-ink-pen')));
      await tester.pump();
      await _stroke(tester, const Offset(350, 200), const Offset(450, 400));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('img-viewer')), findsNothing);
    });
  });
}
