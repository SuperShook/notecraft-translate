// 块边框的绘制判据：靠 RecordingCanvas 把"发了什么指令"钉住。
//
// 为什么不用像素比对：边框错的地方恰恰是"看起来只差一点" —— 描边多伸出
// width/2 压在邻块上、dash 只画出一段、double 画成一条粗线，截图里都不明显。
// 这里断言的是指令本身：调了哪个方法、几次、线宽多少、几何落在哪。

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_block_border.dart';

/// 一次画布指令。
class BorderOp {
  BorderOp(this.method, this.paint, {this.rect, this.rrect, this.path});

  final String method;
  final Paint paint;
  final Rect? rect;
  final RRect? rrect;
  final Path? path;
}

/// 记录画布上出现过的全部调用。没有显式覆写的方法走 noSuchMethod 也记一笔，
/// 这样"一个绘制指令都不许发"才是可断言的（而不是靠没人调用就沉默通过）。
class RecordingCanvas implements Canvas {
  final List<BorderOp> ops = <BorderOp>[];

  List<BorderOp> get draws =>
      ops.where((o) => const <String>{'drawRect', 'drawRRect', 'drawPath'}.contains(o.method)).toList();

  @override
  void drawRect(Rect rect, Paint paint) => ops.add(BorderOp('drawRect', paint, rect: rect));

  @override
  void drawRRect(RRect rrect, Paint paint) =>
      ops.add(BorderOp('drawRRect', paint, rect: rrect.outerRect, rrect: rrect));

  @override
  void drawPath(Path path, Paint paint) => ops.add(BorderOp('drawPath', paint, rect: path.getBounds(), path: path));

  @override
  dynamic noSuchMethod(Invocation invocation) {
    ops.add(BorderOp(_symbolName(invocation.memberName), Paint()));
    return null;
  }
}

String _symbolName(Symbol symbol) {
  final text = symbol.toString();
  final open = text.indexOf('"');
  final close = text.lastIndexOf('"');
  return open >= 0 && close > open ? text.substring(open + 1, close) : text;
}

const Rect kRect = Rect.fromLTWH(10, 20, 100, 60);

RecordingCanvas record({
  String style = 'solid',
  double width = 2,
  double radius = 0,
  double dashLength = 4,
  double gapLength = 3,
}) {
  final canvas = RecordingCanvas();
  paintBlockBorder(
    canvas: canvas,
    rect: kRect,
    style: style,
    width: width,
    color: const Color(0xFF2F6FEB),
    radius: radius,
    dashLength: dashLength,
    gapLength: gapLength,
  );
  return canvas;
}

/// 描边以路径为中心向两侧各扩 strokeWidth/2；"不吃掉外侧像素"就是这段范围
/// 必须整个落在 rect 里（容差只是给浮点）。
void expectInsideBox(BorderOp op) {
  final grow = op.paint.strokeWidth / 2;
  final bounds = op.rect!;
  expect(bounds.left - grow, greaterThanOrEqualTo(kRect.left - 0.001), reason: op.method);
  expect(bounds.top - grow, greaterThanOrEqualTo(kRect.top - 0.001), reason: op.method);
  expect(bounds.right + grow, lessThanOrEqualTo(kRect.right + 0.001), reason: op.method);
  expect(bounds.bottom + grow, lessThanOrEqualTo(kRect.bottom + 0.001), reason: op.method);
}

void main() {
  test('none / hidden / width<=0 一个指令都不发', () {
    for (final style in <String>['none', 'hidden', ' NONE ', 'Hidden']) {
      final canvas = record(style: style, width: 3, radius: 8);
      expect(canvas.ops, isEmpty, reason: 'style=$style');
    }
    for (final width in <double>[0, -1]) {
      final canvas = record(width: width, radius: 8);
      expect(canvas.ops, isEmpty, reason: 'width=$width');
    }
  });

  test('solid 发 1 次 drawRRect，stroke、线宽=width、颜色=color', () {
    final canvas = record(width: 3, radius: 8);
    expect(canvas.draws.length, 1);
    final op = canvas.draws.single;
    expect(op.method, 'drawRRect');
    expect(op.paint.style, PaintingStyle.stroke);
    expect(op.paint.strokeWidth, 3);
    expect(op.paint.color.toARGB32(), const Color(0xFF2F6FEB).toARGB32());
    // radius 是盒子外侧的圆角；路径内缩 width/2 后中线的半径同步缩 width/2。
    expect(op.rrect!.tlRadiusX, closeTo(8 - 3 / 2, 0.001));
    expectInsideBox(op);
  });

  test('radius<=0 用 drawRect，不发 drawRRect，且路径内缩 width/2', () {
    final canvas = record(width: 4, radius: 0);
    expect(canvas.draws.length, 1);
    final op = canvas.draws.single;
    expect(op.method, 'drawRect');
    expect(canvas.draws.where((o) => o.method == 'drawRRect'), isEmpty);
    // 内缩 width/2：描边正好铺满 [left, left+width]，外侧一个像素都不越界。
    expect(op.rect!.left, closeTo(kRect.left + 2, 0.001));
    expect(op.rect!.top, closeTo(kRect.top + 2, 0.001));
    expect(op.rect!.right, closeTo(kRect.right - 2, 0.001));
    expect(op.rect!.bottom, closeTo(kRect.bottom - 2, 0.001));
    expectInsideBox(op);
  });

  test('radius<=0 时 dashed 也不用圆角路径', () {
    final canvas = record(style: 'dashed', radius: 0);
    expect(canvas.draws.where((o) => o.method == 'drawRRect'), isEmpty);
    expect(canvas.draws.length, greaterThan(1));
  });

  test('dashed 分段：多次 drawPath，段数 > 1，每段都是 stroke', () {
    final canvas = record(style: 'dashed', width: 2, radius: 6, dashLength: 4, gapLength: 3);
    final paths = canvas.draws.where((o) => o.method == 'drawPath').toList();
    expect(canvas.draws.every((o) => o.method == 'drawPath'), isTrue);
    expect(paths.length, greaterThan(1));
    for (final op in paths) {
      expect(op.paint.style, PaintingStyle.stroke);
      expect(op.paint.strokeWidth, 2);
      final b = op.path!.getBounds();
      expect(b.width + b.height, greaterThan(0));
      expectInsideBox(op);
    }
    // 每段长度不超过 dashLength（末段可能被周长截短）。
    for (final op in paths) {
      final b = op.path!.getBounds();
      expect(b.width <= 4.001 || b.height <= 4.001, isTrue, reason: '段太长：${b.width}x${b.height}');
    }
  });

  test('dotted 也是分段 drawPath，且段数 > 1', () {
    final canvas = record(style: 'dotted', width: 2, radius: 0);
    final paths = canvas.draws.where((o) => o.method == 'drawPath').toList();
    expect(paths.length, greaterThan(1));
    for (final op in paths) {
      expect(op.paint.style, PaintingStyle.stroke);
      expect(op.paint.strokeWidth, 2);
      expectInsideBox(op);
    }
  });

  test('double 发 2 次描边，两条同心细线都在框内', () {
    final canvas = record(style: 'double', width: 6, radius: 0);
    expect(canvas.draws.length, 2);
    for (final op in canvas.draws) {
      expect(op.paint.style, PaintingStyle.stroke);
      expect(op.paint.color.toARGB32(), const Color(0xFF2F6FEB).toARGB32());
      expect(op.paint.strokeWidth, closeTo(2, 0.001)); // 6/3
      expectInsideBox(op);
    }
    final sorted = canvas.draws.map((o) => o.rect!.left).toList()..sort();
    expect(sorted[0], lessThan(sorted[1]), reason: '两条线不重合');
    expect(sorted[1] - sorted[0], greaterThan(2), reason: '中间要留空隙');
  });

  test('solid 的圆角半径不超过短边一半', () {
    final canvas = record(width: 2, radius: 999);
    final op = canvas.draws.single;
    // 内缩 1 后盒子 98x58，短边一半 = 29。
    expect(op.rrect!.tlRadiusX, closeTo((kRect.height - 2) / 2, 0.001));
  });

  group('独立边 paintBlockBorderSides', () {
    const Color blue = Color(0xFF2F6FEB);
    test('只画左边：一条实心填充矩形，贴盒内侧，不碰其他三边', () {
      final RecordingCanvas canvas = RecordingCanvas();
      paintBlockBorderSides(
        canvas: canvas,
        rect: kRect,
        left: const BlockBorderSide(width: 4, style: 'solid', color: blue),
      );
      expect(canvas.draws.length, 1);
      final op = canvas.draws.single;
      expect(op.method, 'drawRect');
      expect(op.paint.style, PaintingStyle.fill);
      expect(op.paint.color.toARGB32(), blue.toARGB32());
      expect(op.rect, const Rect.fromLTWH(10, 20, 4, 60));
    });

    test('四边不同宽度各画一条，top/right/bottom/left 各就各位', () {
      final RecordingCanvas canvas = RecordingCanvas();
      paintBlockBorderSides(
        canvas: canvas,
        rect: kRect,
        top: const BlockBorderSide(width: 2, style: 'solid', color: Color(0xFF111111)),
        right: const BlockBorderSide(width: 3, style: 'solid', color: Color(0xFF222222)),
        bottom: const BlockBorderSide(width: 4, style: 'solid', color: Color(0xFF333333)),
        left: const BlockBorderSide(width: 5, style: 'solid', color: Color(0xFF444444)),
      );
      expect(canvas.draws.length, 4);
      final byColor = <int, Rect>{for (final op in canvas.draws) op.paint.color.toARGB32() & 0xFFFFFF: op.rect!};
      expect(byColor[0x111111], const Rect.fromLTRB(10, 20, 110, 22));
      expect(byColor[0x222222], const Rect.fromLTRB(107, 20, 110, 80));
      expect(byColor[0x333333], const Rect.fromLTRB(10, 76, 110, 80));
      expect(byColor[0x444444], const Rect.fromLTRB(10, 20, 15, 80));
    });

    test('none / hidden / width<=0 不发绘制指令', () {
      final RecordingCanvas canvas = RecordingCanvas();
      paintBlockBorderSides(
        canvas: canvas,
        rect: kRect,
        top: const BlockBorderSide(width: 2, style: 'none', color: blue),
        right: const BlockBorderSide(width: 2, style: 'Hidden', color: blue),
        bottom: const BlockBorderSide(width: 0, style: 'solid', color: blue),
        left: const BlockBorderSide(width: -3, style: 'solid', color: blue),
      );
      expect(canvas.ops, isEmpty);
    });

    test('double 在指定边上发两条等宽细带，中间留缝', () {
      final RecordingCanvas canvas = RecordingCanvas();
      paintBlockBorderSides(
        canvas: canvas,
        rect: kRect,
        bottom: const BlockBorderSide(width: 6, style: 'double', color: blue),
      );
      expect(canvas.draws.length, 2);
      final List<Rect> rs = canvas.draws.map((op) => op.rect!).toList();
      expect(rs[0].height, closeTo(2, 0.001));
      expect(rs[1].height, closeTo(2, 0.001));
      expect(rs[0].bottom, 80);
      expect(rs[1].top, lessThan(rs[0].top));
      expect(rs[0].top - rs[1].bottom, closeTo(2, 0.001));
      for (final Rect r in rs) {
        expect(r.left, kRect.left);
        expect(r.right, kRect.right);
      }
    });

    test('dashed 单边沿该边分段 stroke，不出 drawRect', () {
      final RecordingCanvas canvas = RecordingCanvas();
      paintBlockBorderSides(
        canvas: canvas,
        rect: kRect,
        right: const BlockBorderSide(width: 2, style: 'dashed', color: blue),
      );
      final paths = canvas.draws.where((op) => op.method == 'drawPath').toList();
      expect(paths.length, greaterThan(1));
      expect(canvas.draws.every((op) => op.method == 'drawPath'), isTrue);
      for (final op in paths) {
        expect(op.paint.style, PaintingStyle.stroke);
        expect(op.paint.strokeWidth, 2);
        final Rect b = op.path!.getBounds();
        expect(b.left, closeTo(kRect.right - 1, 0.001), reason: '中心线在边框带中线');
        expect(b.right, closeTo(kRect.right - 1, 0.001));
        expect(b.top, greaterThanOrEqualTo(kRect.top + 1 - 0.001));
        expect(b.bottom, lessThanOrEqualTo(kRect.bottom - 1 + 0.001));
      }
    });
  });
}
