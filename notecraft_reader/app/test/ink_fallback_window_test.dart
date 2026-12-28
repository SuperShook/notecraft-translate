import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke open(int n) => FreehandStroke(
      tool: InkTool.pen,
      pane: 1,
      page: 0,
      bookKey: 'b',
      width: 3,
      points: <Offset>[for (int i = 0; i < n; i++) Offset(i * 2.0, 0)],
      pressures: <double>[for (int i = 0; i < n; i++) 0.5],
    );

FreehandStroke ring(int n) {
  const double r = 100;
  final List<Offset> pts = <Offset>[
    for (int i = 0; i <= n; i++)
      Offset(r + r * _cos(i * 2 * 3.141592653589793 / n),
          r + r * _sin(i * 2 * 3.141592653589793 / n)),
  ];
  return FreehandStroke(
    tool: InkTool.pen,
    pane: 1,
    page: 0,
    bookKey: 'b',
    width: 3,
    points: pts,
    pressures: <double>[for (int i = 0; i < pts.length; i++) 0.5],
  );
}

double _cos(double v) => Offset.fromDirection(v).dx;
double _sin(double v) => Offset.fromDirection(v).dy;

void main() {
  test('普通开放笔迹、窗口只命中中段 ⟹ 不回退', () {
    final FreehandStroke s = open(200);
    final List<EraseCircle> cuts = <EraseCircle>[
      EraseCircle(const Offset(200, 0), 6),
    ];
    expect(shouldFallbackToWholeStroke(s, cuts), isFalse);
  });

  test('窗口覆盖几乎整条 ⟹ 回退', () {
    final FreehandStroke s = open(40);
    final List<EraseCircle> cuts = <EraseCircle>[
      for (int i = 0; i < 40; i++) EraseCircle(Offset(i * 2.0, 0), 8),
    ];
    expect(shouldFallbackToWholeStroke(s, cuts), isTrue);
  });

  test('笔迹太短（上下文不足）⟹ 回退', () {
    final FreehandStroke s = open(6);
    final List<EraseCircle> cuts = <EraseCircle>[
      EraseCircle(const Offset(4, 0), 3),
    ];
    expect(shouldFallbackToWholeStroke(s, cuts), isTrue);
  });

  test('闭合圈被擦在 seam 附近 ⟹ 回退', () {
    final FreehandStroke s = ring(200);
    final List<EraseCircle> cuts = <EraseCircle>[
      EraseCircle(s.points.first, 6),
    ];
    expect(shouldFallbackToWholeStroke(s, cuts), isTrue);
  });

  test('闭合圈被擦在远处（不在 seam）⟹ 不回退', () {
    final FreehandStroke s = ring(200);
    final List<EraseCircle> cuts = <EraseCircle>[
      EraseCircle(s.points[60], 6),
    ];
    expect(shouldFallbackToWholeStroke(s, cuts), isFalse);
  });
}
