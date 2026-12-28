// 拖拽中的留痕框：墨层必须按宿主递来的矩形画，而不是等松手后换笔画。
//
// 用户 2026-11-06 两次报「拖框时只有蓝框动、纸上的框钉在原地」；这里的探针
// 断言「画出来的矩形 = 递给它的矩形 × 倍率」，把这条口径钉死。

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

/// 记录画布上出现过的矩形（含 canvas.scale 变换过的）。
class _Probe implements Canvas {
  final List<ui.Rect> rects = <ui.Rect>[];
  double k = 1;

  @override
  void save() {}

  @override
  void restore() {
    k = 1;
  }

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
  void drawPath(ui.Path path, Paint paint) => rects.add(_t(path.getBounds()));

  @override
  void noSuchMethod(Invocation invocation) {}
}

void main() {
  ShapeStroke makeBox() => ShapeStroke(
        tool: InkTool.rect,
        pane: 1,
        start: const Offset(20, 20),
        end: const Offset(120, 100),
        page: 0,
        bookKey: 'b',
        color: const Color(0xFF2F6FEB),
        width: 2,
      );

  PagedInkPainter painter({
    required ShapeStroke box,
    Object? liveStroke,
    Rect? liveBox,
    double scale = 1,
  }) =>
      PagedInkPainter(
        strokes: <Stroke>[box],
        page: 0,
        pane: 1,
        bookKey: 'b',
        scale: scale,
        inkColor: const Color(0xFF111111),
        highlightColor: const Color(0xFFFFF176),
        accent: const Color(0xFFD97706),
        draft: null,
        draftTick: 0,
        revision: 1,
        useCache: false, // 缓存会录成 Picture，探针就看不到内层几何了
        liveRectStroke: liveStroke,
        liveRectBox: liveBox,
      );

  List<ui.Rect> paintRects(PagedInkPainter p) {
    final _Probe probe = _Probe();
    p.paint(probe, const Size(600, 900));
    return probe.rects;
  }

  test('没有实时几何时按存档矩形画', () {
    final ShapeStroke box = makeBox();
    final List<ui.Rect> rects = paintRects(painter(box: box));
    expect(rects, isNotEmpty);
    final Rect r = rects.first;
    expect(r.left, closeTo(20, 4));
    expect(r.top, closeTo(20, 4));
    expect(r.width, closeTo(100, 8));
    expect(r.height, closeTo(80, 8));
  });

  test('递给实时矩形时按那个矩形画（身份相同才替画）', () {
    final ShapeStroke box = makeBox();
    const Rect live = Rect.fromLTWH(120, 80, 60, 50);
    final List<ui.Rect> rects = paintRects(
        painter(box: box, liveStroke: box, liveBox: live, scale: 2));
    expect(rects, isNotEmpty);
    final Rect r = rects.first;
    expect(r.left, closeTo(240, 8));
    expect(r.top, closeTo(160, 8));
    expect(r.width, closeTo(120, 16));
    expect(r.height, closeTo(100, 16));
  });

  test('身份不同就不替画（不会张冠李戴画到别的框上）', () {
    final ShapeStroke box = makeBox();
    final ShapeStroke other = makeBox();
    final List<ui.Rect> rects = paintRects(painter(
        box: box,
        liveStroke: other,
        liveBox: const Rect.fromLTWH(200, 200, 10, 10)));
    expect(rects.first.left, closeTo(20, 4));
  });

  test('shouldRepaint 认得实时几何的变化（同 Map 就地改也得重画）', () {
    final ShapeStroke box = makeBox();
    final PagedInkPainter a = painter(
        box: box, liveStroke: box, liveBox: const Rect.fromLTWH(1, 1, 10, 10));
    final PagedInkPainter b = painter(
        box: box, liveStroke: box, liveBox: const Rect.fromLTWH(2, 1, 10, 10));
    expect(b.shouldRepaint(a), isTrue);
    final PagedInkPainter c = painter(
        box: box, liveStroke: box, liveBox: const Rect.fromLTWH(1, 1, 10, 10));
    expect(c.shouldRepaint(a), isFalse);
  });
}
