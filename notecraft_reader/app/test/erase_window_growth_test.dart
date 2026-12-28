import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke loopStroke(int n) {
  final List<ui.Offset> pts = <ui.Offset>[];
  for (int i = 0; i < n; i++) {
    final double t = i * 0.25;
    pts.add(ui.Offset(100 + 40 * _cos(t * 3), 100 + 40 * _sin(t * 5)));
  }
  return FreehandStroke(
    tool: InkTool.pen,
    pane: 1,
    page: 0,
    bookKey: 'b',
    width: 3,
    points: pts,
    pressures: <double>[for (int i = 0; i < n; i++) 0.5],
  );
}

double _cos(double v) => ui.Offset.fromDirection(v).dx;
double _sin(double v) => ui.Offset.fromDirection(v).dy;

void main() {
  test('探针：一次拖动里窗口是否随 cut 数膨胀', () {
    final InkController c = InkController()..enabled = true;
    c.commit(loopStroke(400));
    for (int frame = 1; frame <= 10; frame++) {
      final ui.Offset at = ui.Offset(100.0 + frame * 3, 100);
      c.eraseMaskAlong(
        EraserSweep(pane: 1, points: <ui.Offset>[at]),
        tolerance: 12,
      );
      final FreehandStroke s = c.strokes.whereType<FreehandStroke>().first;
      final ui.Rect win = pagedLocalWindowOf(eraseCirclesOf(s), 3);
      // ignore: avoid_print
      print('WIN frame=' + frame.toString() +
          ' cuts=' + eraseCirclesOf(s).length.toString() +
          ' winW=' + win.width.toStringAsFixed(0) +
          ' winH=' + win.height.toStringAsFixed(0));
    }
  });
}
