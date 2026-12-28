import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';

void main() {
  test('bench: 轮廓生成耗时（布尔的前置成本）', () {
    for (final int n in <int>[200, 1000, 2000]) {
      final List<ui.Offset> pts = <ui.Offset>[
        for (int i = 0; i < n; i++) ui.Offset(i * 1.5, 40 * (i % 7 == 0 ? 1 : 0.2)),
      ];
      final List<double> prs = <double>[for (int i = 0; i < n; i++) 0.5];
      // 预热
      pagedStrokeOutline(points: pts, pressures: prs, nominalWidth: 3);
      final Stopwatch sw = Stopwatch()..start();
      for (int k = 0; k < 5; k++) {
        pagedStrokeOutline(points: pts, pressures: prs, nominalWidth: 3);
      }
      sw.stop();
      print('BENCH n=' + n.toString() +
          ' outlineUs=' + (sw.elapsedMicroseconds ~/ 5).toString());
    }
  });
}
