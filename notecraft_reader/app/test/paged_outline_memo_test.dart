import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';

void main() {
  test('轮廓缓存：同一个列表原地增长时必须重新生成（草稿必须实时）', () {
    final List<ui.Offset> pts = <ui.Offset>[
      const ui.Offset(0, 0),
      const ui.Offset(20, 0),
      const ui.Offset(40, 0),
      const ui.Offset(60, 0),
    ];
    final List<double> prs = <double>[0.5, 0.5, 0.5, 0.5];
    final List<ui.Offset> a = pagedStrokeOutline(
        points: pts, pressures: prs, nominalWidth: 3);
    // 模拟画的过程：同一个列表继续 append
    pts.add(const ui.Offset(80, 0));
    prs.add(0.5);
    final List<ui.Offset> b = pagedStrokeOutline(
        points: pts, pressures: prs, nominalWidth: 3);
    expect(b.length, greaterThan(a.length),
        reason: '点数变多后轮廓必须变长，否则草稿只有开头一小段');
  });
}
