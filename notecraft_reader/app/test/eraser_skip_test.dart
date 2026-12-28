// 截图留痕框不是墨：橡皮的任何一档都不许碰它。
//
// 用户 2026-11-06：『这个框已经是笔记类的了，它不会被橡皮擦除，也不是墨迹！』
// 判据由宿主提供（InkController.eraserSkip → hybrid_main 的 _isCaptureBoxStroke），
// 这里只锁 eraserTargets 真的会问这个判据。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

void main() {
  ShapeStroke box() => ShapeStroke(
        tool: InkTool.rect,
        pane: 1,
        start: const Offset(20, 20),
        end: const Offset(120, 100),
        page: 0,
        bookKey: 'b',
        color: const Color(0xFF2F6FEB),
        width: 2,
      );

  FreehandStroke ink() => FreehandStroke(
        tool: InkTool.pen,
        pane: 1,
        page: 0,
        bookKey: 'b',
        points: const <Offset>[Offset(40, 40), Offset(60, 60)],
        color: const Color(0xFF111111),
        width: 2,
      );

  test('skip 判据命中时，擦不到的笔画不进候选', () {
    final ShapeStroke b = box();
    final FreehandStroke p = ink();
    final EraserSweep sweep = EraserSweep(
        pane: 1, page: 0, bookKey: 'b', points: const <Offset>[Offset(40, 40)]);
    final List<Stroke> all = eraserTargets(
        sweep: sweep,
        candidates: <Stroke>[b, p],
        mode: EraserMode.stroke,
        tolerance: 8);
    expect(all, containsAll(<Stroke>[b, p]), reason: '没有判据时两者都会被扫到');
    final List<Stroke> kept = eraserTargets(
        sweep: sweep,
        candidates: <Stroke>[b, p],
        mode: EraserMode.stroke,
        tolerance: 8,
        skip: (Stroke s) => s is ShapeStroke);
    expect(kept, <Stroke>[p]);
  });

  test('控制器接上 eraserSkip 后，框还在、墨被擦掉', () {
    final InkController c = InkController()..eraserSkip = (Stroke s) => s is ShapeStroke;
    final ShapeStroke b = box();
    final FreehandStroke p = ink();
    c.commit(b);
    c.commit(p);
    c.erasePartialAlong(EraserSweep(
        pane: 1,
        page: 0,
        bookKey: 'b',
        points: const <Offset>[Offset(40, 40), Offset(60, 60)]));
    final List<Stroke> left = c.strokes.toList();
    expect(left.any((Stroke s) => s is ShapeStroke && s.tool == InkTool.rect),
        isTrue, reason: '框是笔记的几何，橡皮不许碰');
  });
}
