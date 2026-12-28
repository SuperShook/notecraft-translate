import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/widgets.dart' show CustomPaint, CustomPainter, SizedBox;
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/image_painter.dart';
import 'package:notecraft/reader/ink/image_stroke.dart';

/// 造一个元素：绘制层只吃 rect / px / relPath / bookKey，页号窗格号给默认值。
ImageElement el({
  required Rect rect,
  Size px = const Size(1000, 1000),
  String relPath = 'images/a.png',
  String bookKey = 'book1',
}) =>
    ImageElement(
      pane: 1,
      page: 0,
      bookKey: bookKey,
      rect: rect,
      relPath: relPath,
      px: px,
    );

/// 测试用位图：只为让 drawImageRect 拿到合法入参，不校验像素。
ui.Image makeSwatchImage({int w = 8, int h = 8}) {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final Canvas c = Canvas(rec);
  c.drawRect(
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Paint()..color = const Color(0xFF00FF00));
  final ui.Picture pic = rec.endRecording();
  final ui.Image img = pic.toImageSync(w, h);
  pic.dispose();
  return img;
}

/// recording canvas 上第一条名字含 [name] 的调用。
RecordedInvocation? findCall(TestRecordingCanvas canvas, String name) {
  for (final RecordedInvocation inv in canvas.invocations) {
    if (inv.invocation.memberName.toString().contains(name)) return inv;
  }
  return null;
}

int countCalls(TestRecordingCanvas canvas, String name) => canvas.invocations
    .where((i) => i.invocation.memberName.toString().contains(name))
    .length;

void main() {
  group('planForImage：交集与 src 对齐', () {
    test('1. 完全在页内：dst 就是 rect 本身，src 是整张位图', () {
      final ImagePaintPlan? p = planForImage(
        el(rect: const Rect.fromLTWH(10, 20, 100, 50), px: const Size(200, 100)),
        pageSize: const Size(400, 600),
      );
      expect(p, isNotNull);
      expect(p!.dst, const Rect.fromLTWH(10, 20, 100, 50));
      expect(p.src, const Rect.fromLTWH(0, 0, 200, 100));
    });

    test('2. 右下越界：dst=交集，src=位图左上那块（数值钉死）', () {
      // rect(100,50,300x200)，位图 600x400（线性 2px/pt），页 250x150。
      final ImagePaintPlan? p = planForImage(
        el(rect: const Rect.fromLTWH(100, 50, 300, 200), px: const Size(600, 400)),
        pageSize: const Size(250, 150),
      );
      expect(p, isNotNull);
      expect(p!.dst, const Rect.fromLTWH(100, 50, 150, 100));
      // 可见的是 rect 左上 150x100pt -> 位图左上 300x200px，起点仍是 (0,0)。
      expect(p.src, const Rect.fromLTWH(0, 0, 300, 200));
    });

    test('3. 左上越界：src 起点推进到被裁掉的那一块（数值钉死）', () {
      // rect(-100,-50,400x320)，位图 800x640（2px/pt），页 200x200。
      final ImagePaintPlan? p = planForImage(
        el(rect: const Rect.fromLTWH(-100, -50, 400, 320), px: const Size(800, 640)),
        pageSize: const Size(200, 200),
      );
      expect(p, isNotNull);
      expect(p!.dst, const Rect.fromLTWH(0, 0, 200, 200));
      // 页左沿落在 rect 内 100pt 处 -> 位图 200px；上沿 50pt -> 100px。
      expect(p.src, const Rect.fromLTWH(200, 100, 400, 400));
    });

    test('4. src 与 dst 同一个均匀缩放（不拉伸），可见内容才对得上', () {
      final ImageElement e =
          el(rect: const Rect.fromLTWH(-100, -50, 400, 320), px: const Size(800, 640));
      final ImagePaintPlan p = planForImage(e, pageSize: const Size(200, 200))!;
      final double kx = p.src.width / p.dst.width;
      final double ky = p.src.height / p.dst.height;
      expect(kx, closeTo(e.px.width / e.rect.width, 1e-9));
      expect(ky, closeTo(e.px.height / e.rect.height, 1e-9));
      expect(kx, closeTo(ky, 1e-9));
      // src 不许越出位图。
      expect(p.src.right <= e.px.width + 1e-9, isTrue);
      expect(p.src.bottom <= e.px.height + 1e-9, isTrue);
    });

    test('5. 完全在页外（整张在右边）：null，不画', () {
      expect(
        planForImage(el(rect: const Rect.fromLTWH(500, 10, 50, 50)),
            pageSize: const Size(400, 600)),
        isNull,
      );
    });

    test('6. 完全在页外（整张在上边）：null，不画', () {
      expect(
        planForImage(el(rect: const Rect.fromLTWH(10, -200, 50, 50)),
            pageSize: const Size(400, 600)),
        isNull,
      );
    });

    test('7. 恰贴边：交集 0 面积 => 不画（本切片裁定严格 >0 才画）', () {
      // 裁定写在 planForImage 注释里：0 面积交集画出来是 0 像素，而 src 会退化成
      // 宽/高 0 的矩形，后端对此行为不一致，所以宁可不画。
      expect(
        planForImage(el(rect: const Rect.fromLTWH(400, 10, 100, 50)),
            pageSize: const Size(400, 600)), // rect.left == 页右沿：交集宽 0
        isNull,
      );
      expect(
        planForImage(el(rect: const Rect.fromLTWH(-50, 10, 50, 40)),
            pageSize: const Size(400, 600)), // rect.right == 页左沿：交集宽 0
        isNull,
      );
      expect(
        planForImage(el(rect: const Rect.fromLTWH(10, 600, 50, 40)),
            pageSize: const Size(400, 600)), // rect.top == 页下沿：交集高 0
        isNull,
      );
      // 对照组：「右边缘正好落在页右沿上」仍有满面积，照画不误 ——
      // 贴边（零交集）与压过边界是两回事。
      final ImagePaintPlan p = planForImage(
        el(rect: const Rect.fromLTWH(300, 10, 100, 50), px: const Size(200, 100)),
        pageSize: const Size(400, 600),
      )!;
      expect(p.dst, const Rect.fromLTWH(300, 10, 100, 50));
      expect(p.src, const Rect.fromLTWH(0, 0, 200, 100));
    });

    test('8. 图比页大（四边都越界）：dst=整页，src 取中间那块', () {
      final ImagePaintPlan? p = planForImage(
        el(rect: const Rect.fromLTWH(-50, -50, 500, 700), px: const Size(500, 700)),
        pageSize: const Size(400, 600),
      );
      expect(p!.dst, const Rect.fromLTWH(0, 0, 400, 600));
      expect(p.src.left, closeTo(50, 1e-9));
      expect(p.src.top, closeTo(50, 1e-9));
      expect(p.src.size, const Size(400, 600));
    });

    test('9. clipPage 生效：按子矩形裁，而不是整页', () {
      final ImagePaintPlan? p = planForImage(
        el(rect: const Rect.fromLTWH(100, 100, 200, 100), px: const Size(400, 200)),
        pageSize: const Size(600, 600),
        clipPage: const Rect.fromLTWH(0, 0, 150, 150),
      );
      expect(p!.dst, const Rect.fromLTWH(100, 100, 50, 50));
      // 交集左上角正好是 rect 自己的左上角 (100,100)：src 从位图原点起算，
      // 取 50x50pt 对应的 100x100px（2px/pt）。
      expect(p.src, const Rect.fromLTWH(0, 0, 100, 100));
    });

    test('10. pageSize 非法一律 null（零宽 / 负 / NaN / Infinity）', () {
      final ImageElement e = el(rect: const Rect.fromLTWH(0, 0, 50, 50));
      for (final Size bad in <Size>[
        Size.zero,
        const Size(0, 100),
        const Size(100, 0),
        const Size(-400, 600),
        const Size(double.nan, 600),
        const Size(400, double.infinity),
      ]) {
        expect(planForImage(e, pageSize: bad), isNull, reason: '$bad');
      }
    });

    test('11. clipPage 非法（零面积 / NaN）=> null', () {
      final ImageElement e = el(rect: const Rect.fromLTWH(0, 0, 50, 50));
      expect(
        planForImage(e,
            pageSize: const Size(400, 400), clipPage: const Rect.fromLTWH(0, 0, 0, 10)),
        isNull,
      );
      expect(
        planForImage(e,
            pageSize: const Size(400, 400),
            clipPage: const Rect.fromLTWH(0, 0, double.nan, 10)),
        isNull,
      );
    });

    test('12. relPath 原样带出；plan 可按值相等比较', () {
      final ImagePaintPlan p = planForImage(
        el(rect: const Rect.fromLTWH(1, 1, 10, 10), relPath: 'images/x.png'),
        pageSize: const Size(100, 100),
      )!;
      expect(p.relPath, 'images/x.png');
      expect(
        p,
        planForImage(
          el(rect: const Rect.fromLTWH(1, 1, 10, 10), relPath: 'images/x.png'),
          pageSize: const Size(100, 100),
        ),
      );
      expect(p.toString(), contains('images/x.png'));
    });
  });

  group('imageCacheKey：同图跨页共享位图', () {
    test('13. 同 relPath、不同 rect / 不同页 => 同键', () {
      final ImageElement a =
          el(rect: const Rect.fromLTWH(0, 0, 100, 100), relPath: 'images/a.png');
      final ImageElement b =
          el(rect: const Rect.fromLTWH(30, 40, 12, 7), relPath: 'images/a.png');
      expect(imageCacheKey(a), imageCacheKey(b));
    });

    test('14. 不同 bookKey => 不同键（relPath 只相对书目录，跨书会重名）', () {
      final ImageElement a = el(rect: const Rect.fromLTWH(0, 0, 10, 10));
      final ImageElement b =
          el(rect: const Rect.fromLTWH(0, 0, 10, 10), bookKey: 'book2');
      expect(imageCacheKey(a), isNot(imageCacheKey(b)));
    });

    test('15. 键的形状就是 \'<bookKey>|<relPath>\'，不同 relPath 不同键', () {
      final ImageElement a = el(
          rect: const Rect.fromLTWH(0, 0, 10, 10),
          relPath: 'images/a.png',
          bookKey: 'bk');
      final ImageElement b = el(
          rect: const Rect.fromLTWH(0, 0, 10, 10),
          relPath: 'images/b.png',
          bookKey: 'bk');
      expect(imageCacheKey(a), 'bk|images/a.png');
      expect(imageCacheKey(a), isNot(imageCacheKey(b)));
    });
  });

  group('绘制层：只画，不抛', () {
    test('16. paintImageElement：发一条 drawImageRect，src/dst 照抄 plan', () {
      final TestRecordingCanvas canvas = TestRecordingCanvas();
      final ui.Image img = makeSwatchImage();
      addTearDown(img.dispose);
      const ImagePaintPlan p = ImagePaintPlan(
        dst: Rect.fromLTWH(5, 6, 70, 80),
        src: Rect.fromLTWH(1, 2, 300, 400),
        relPath: 'images/a.png',
      );
      expect(() => paintImageElement(canvas, p, img), returnsNormally);
      final RecordedInvocation? inv = findCall(canvas, 'drawImageRect');
      expect(inv, isNotNull, reason: '应当只走 drawImageRect 一条路径');
      final List<dynamic> args = inv!.invocation.positionalArguments;
      expect(args[1], p.src);
      expect(args[2], p.dst);
      expect((args[3] as Paint).filterQuality, FilterQuality.low);
      expect(countCalls(canvas, 'drawImageRect'), 1);
      expect(countCalls(canvas, 'clipRect'), 0); // 不裁：裁切已在 plan 里算好
      expect(countCalls(canvas, 'save'), 0);
      // 整张画布只有这一条调用：不裁、不改色、不加变换。
      expect(canvas.invocations.length, 1);
    });

    test('17. paintMissingPlaceholder：正常矩形不抛，4 条虚线边 + 1 条右上角杠', () {
      final TestRecordingCanvas canvas = TestRecordingCanvas();
      const Rect dst = Rect.fromLTWH(0, 0, 120, 90);
      expect(() => paintMissingPlaceholder(canvas, dst), returnsNormally);
      expect(countCalls(canvas, 'drawPath'), 4);
      final RecordedInvocation? bar = findCall(canvas, 'drawRect');
      expect(bar, isNotNull);
      // 宽 min(120, 60) = 60，高 10，贴在右上角。
      expect(bar!.invocation.positionalArguments.first,
          const Rect.fromLTWH(60, 0, 60, 10));
    });

    test('18. paintMissingPlaceholder：dst 比 60 窄时杠被夹到 dst 宽', () {
      final TestRecordingCanvas canvas = TestRecordingCanvas();
      expect(
        () => paintMissingPlaceholder(canvas, const Rect.fromLTWH(10, 10, 20, 8)),
        returnsNormally,
      );
      expect(findCall(canvas, 'drawRect')!.invocation.positionalArguments.first,
          const Rect.fromLTWH(10, 10, 20, 8));
    });

    test('19. paintMissingPlaceholder：退化矩形一律静默返回（零/负/NaN/Inf）', () {
      final TestRecordingCanvas canvas = TestRecordingCanvas();
      for (final Rect bad in <Rect>[
        Rect.zero,
        const Rect.fromLTWH(0, 0, 0, 10),
        const Rect.fromLTWH(0, 0, -5, 10),
        const Rect.fromLTWH(0, 0, double.nan, 10),
        const Rect.fromLTWH(double.infinity, 0, 10, 10),
      ]) {
        expect(() => paintMissingPlaceholder(canvas, bad), returnsNormally,
            reason: '$bad');
      }
      expect(canvas.invocations, isEmpty);
    });

    testWidgets('20. 经真 CustomPaint 跑一遍两张路径：不抛（宿主接线就是这个形状）',
        (WidgetTester tester) async {
      final ui.Image img = makeSwatchImage();
      addTearDown(img.dispose);
      final ImagePaintPlan plan = planForImage(
        el(rect: const Rect.fromLTWH(100, 50, 300, 200), px: const Size(600, 400)),
        pageSize: const Size(250, 150),
      )!;
      // 同一条 plan 顺手验一下可画性：宿主接线时就是拿这个判据决定画还是画占位。
      expect(plan.dst.width > 0 && plan.dst.height > 0, isTrue);
      final _Painter painter = _Painter((Canvas canvas) {
        paintImageElement(canvas, plan, img);
        paintMissingPlaceholder(canvas, const Rect.fromLTWH(4, 4, 80, 40));
      });
      await tester.pumpWidget(SizedBox(
        width: 300,
        height: 200,
        child: CustomPaint(painter: painter, size: const Size(300, 200)),
      ));
      expect(painter.called, isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}

/// 把 [onPaint] 塞进一次真绘制回调：框架给的是真 Canvas（不栅格化到字节，
/// 但走的是生产同一条 paint 路径），只用例「不抛」。
class _Painter extends CustomPainter {
  _Painter(this.onPaint);
  final void Function(Canvas canvas) onPaint;
  bool called = false;
  @override
  void paint(Canvas canvas, Size size) {
    called = true;
    onPaint(canvas);
  }

  @override
  bool shouldRepaint(covariant _Painter old) => true;
}
