import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';

void main() {
  const ui.Rect win = ui.Rect.fromLTRB(0, 0, 10, 10);

  test('方框被窗口裁掉一半：顶点数变化、全部落在窗口内', () {
    final List<ui.Offset> poly = <ui.Offset>[
      const ui.Offset(-5, -5),
      const ui.Offset(5, -5),
      const ui.Offset(5, 5),
      const ui.Offset(-5, 5),
    ];
    final List<ui.Offset> out = pagedRectClipPolygon(poly, win);
    expect(out.length, greaterThanOrEqualTo(3));
    for (final ui.Offset p in out) {
      expect(p.dx, greaterThanOrEqualTo(-0.01));
      expect(p.dy, greaterThanOrEqualTo(-0.01));
      expect(p.dx, lessThanOrEqualTo(10.01));
      expect(p.dy, lessThanOrEqualTo(10.01));
    }
  });

  test('完全在窗口内：形状不被改坏', () {
    final List<ui.Offset> poly = <ui.Offset>[
      const ui.Offset(1, 1),
      const ui.Offset(9, 1),
      const ui.Offset(9, 9),
      const ui.Offset(1, 9),
    ];
    final List<ui.Offset> out = pagedRectClipPolygon(poly, win);
    expect(out.length, 4);
  });

  test('完全在窗口外：返回空（<3 点）', () {
    final List<ui.Offset> poly = <ui.Offset>[
      const ui.Offset(20, 20),
      const ui.Offset(30, 20),
      const ui.Offset(30, 30),
    ];
    expect(pagedRectClipPolygon(poly, win), isEmpty);
  });

  test('窗口里有密集自交轮廓：顶点数被压到窗口内那一片', () {
    final List<ui.Offset> poly = <ui.Offset>[
      for (int i = 0; i < 400; i++)
        ui.Offset(5 + 3 * (i % 2 == 0 ? 1 : -1) + i * 0.2,
            5 + 3 * (i % 3 == 0 ? 1 : -1)),
    ];
    final List<ui.Offset> out = pagedRectClipPolygon(poly, const ui.Rect.fromLTRB(4, 4, 7, 7));
    expect(out.length, lessThan(400));
  });
}
