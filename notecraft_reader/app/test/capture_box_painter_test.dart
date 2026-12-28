// 截图留痕框由笔记几何画（用户裁定 2026-11-06：『框是笔记类的，不是墨迹』）。
// 这里钉两条：画出来的矩形 = 笔记矩形 × 倍率；拖拽中的那一框按实时矩形替画。
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/capture_box.dart';

class _Probe implements Canvas {
  final List<ui.Rect> rects = <ui.Rect>[];
  final List<Paint> paints = <Paint>[];

  @override
  void drawRect(ui.Rect rect, Paint paint) {
    rects.add(rect);
    paints.add(paint);
  }

  @override
  void noSuchMethod(Invocation invocation) {}
}

CaptureBox box(String id, Rect r, {int page = 0}) => CaptureBox(
      noteId: id,
      relPath: 'captures/' + id + '.png',
      page: page,
      bookKey: 'b',
      rect: r,
    );

void main() {
  test('按笔记几何画：纸张矩形 × 倍率，页号不符的不画', () {
    final _Probe c = _Probe();
    CaptureBoxPainter(
      boxes: <CaptureBox>[
        box('a', const Rect.fromLTWH(20, 20, 100, 80)),
        box('b', const Rect.fromLTWH(0, 0, 10, 10), page: 3),
      ],
      page: 0,
      scale: 2,
      widthPt: 2,
    ).paint(c, const ui.Size(1000, 1000));
    expect(c.rects, <ui.Rect>[const ui.Rect.fromLTWH(40, 40, 200, 160)]);
    expect(c.paints.single.style, PaintingStyle.stroke);
    expect(c.paints.single.strokeWidth, 4, reason: '线宽也跟着倍率走');
  });

  test('拖拽中的那一框按实时矩形替画，别的框不动', () {
    final CaptureBoxRef ref = CaptureBoxRef(
        noteId: 'a', page: 0, bookKey: 'b', rect: const Rect.fromLTWH(20, 20, 100, 80));
    final _Probe c = _Probe();
    CaptureBoxPainter(
      boxes: <CaptureBox>[
        box('a', const Rect.fromLTWH(20, 20, 100, 80)),
        box('c', const Rect.fromLTWH(300, 20, 50, 50)),
      ],
      page: 0,
      scale: 1,
      widthPt: 2,
      liveRef: ref,
      liveRect: const Rect.fromLTWH(60, 50, 100, 80),
    ).paint(c, const ui.Size(1000, 1000));
    expect(c.rects, <ui.Rect>[
      const ui.Rect.fromLTWH(60, 50, 100, 80),
      const ui.Rect.fromLTWH(300, 20, 50, 50),
    ]);
  });

  test('还没落成笔记的框（noteId 为 null）不参与替画', () {
    final CaptureBoxRef ref =
        CaptureBoxRef(page: 0, bookKey: 'b', rect: const Rect.fromLTWH(20, 20, 100, 80));
    final _Probe c = _Probe();
    CaptureBoxPainter(
      boxes: <CaptureBox>[box('a', const Rect.fromLTWH(20, 20, 100, 80))],
      page: 0,
      scale: 1,
      widthPt: 2,
      liveRef: ref,
      liveRect: const Rect.fromLTWH(60, 50, 100, 80),
    ).paint(c, const ui.Size(1000, 1000));
    expect(c.rects, <ui.Rect>[const ui.Rect.fromLTWH(20, 20, 100, 80)]);
  });

  test('shouldRepaint 认得实时矩形与倍率变化', () {
    CaptureBoxPainter p(Rect? live, double s) => CaptureBoxPainter(
          boxes: const <CaptureBox>[],
          page: 0,
          scale: s,
          widthPt: 2,
          liveRect: live,
        );
    expect(p(null, 1).shouldRepaint(p(null, 1)), isFalse);
    expect(p(null, 2).shouldRepaint(p(null, 1)), isTrue);
    expect(p(const Rect.fromLTWH(0, 0, 1, 1), 1).shouldRepaint(p(null, 1)),
        isTrue);
  });
}
