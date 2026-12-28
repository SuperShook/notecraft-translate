import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

/// 抓「实时不显示」这类回归：**widget 不重建**时，painter 也必须画出当前草稿。
///
/// 这是一个真实踩过的坑：为了提速把 setState 换成 repaint 通道后，painter 的
/// draft 是构造参数，而 widget 不重建 ⇒ 它永远是 null ⇒ 屏幕上空白一片，
/// 直到抬笔把草稿变成 strokes 才显示。用户原话：「笔迹只有我的笔离开数位板
/// 的时候才显示」。
void main() {
  test('painter 每次 paint 都取实时草稿，而不是构造时那份', () {
    final PagedInkDraft draft = PagedInkDraft(
      tool: InkTool.pen,
      points: <Offset>[const Offset(10, 10), const Offset(60, 10)],
      isEraser: false,
      eraserMode: EraserMode.stroke,
    );
    draft.pressures.addAll(<double>[0.2, 0.9]);

    // 构造时给的是 null（真实情形：widget 那一帧还没草稿）。
    bool live = false;
    final PagedInkPainter painter = PagedInkPainter(
      strokes: const <Stroke>[],
      page: 0,
      pane: 1,
      scale: 1,
      inkColor: const Color(0xFF000000),
      highlightColor: const Color(0xFFFFEB3B),
      accent: const Color(0xFFD97706),
      draft: null,
      draftTick: 0,
      revision: 0,
      // 实时来源：模拟「widget 没重建，但草稿已经有了」。
      draftSource: () => live ? draft : null,
    );

    int countPainted() {
      // 必须把 **counter 自己**当画布传进去 —— 先前这里错误地传了另一个
      // Canvas(rec)，于是数的一直是空对象（0 个 path），把测试变成了假绿。
      final _Counter counter = _Counter();
      painter.paint(counter, const ui.Size(400, 600));
      return counter.paths;
    }

    // 还没草稿：画不出笔画（0 个 path）。
    expect(countPainted(), 0);

    // 草稿出现了，但**没有重建 painter** —— 这正是线上那条路径。
    live = true;
    expect(countPainted(), greaterThan(0),
        reason: 'widget 不重建时也必须画出草稿，否则就是「抬笔才显示」');
  });
}

/// 只数 drawPath（平滑笔迹走 drawPath）。
class _Counter implements Canvas {
  int paths = 0;
  @override
  void drawPath(ui.Path path, Paint paint) => paths++;
  @override
  void noSuchMethod(Invocation invocation) {}
}