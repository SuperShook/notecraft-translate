import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke line(int n) => FreehandStroke(
      tool: InkTool.pen,
      pane: 1,
      page: 0,
      bookKey: 'b',
      points: <Offset>[for (int i = 0; i < n; i++) Offset(i * 2.0, 0)],
      pressures: <double>[for (int i = 0; i < n; i++) 0.5],
    );

void main() {
  test('splitRuns：只切区间，不复制 points、不新建对象', () {
    final FreehandStroke s = line(100);
    final List<Run>? runs = splitRuns(s, EraseCircle(const Offset(100, 0), 6));
    expect(runs, isNotNull);
    expect(runs!.length, 2, reason: '中间被擦断应得到两个可见区间');
    expect(s.points.length, 100, reason: 'points 一份都不能少（不复制也不删）');
    expect(s.pressures!.length, 100);
  });

  test('splitRuns：幂等（同一刀再来一次结果不变）', () {
    final FreehandStroke s = line(100);
    final EraseCircle blot = EraseCircle(const Offset(100, 0), 6);
    final List<Run>? a = splitRuns(s, blot);
    final List<Run>? b = splitRuns(s, blot);
    expect(a, b);
  });

  test('splitRuns：没碰到就原样返回（null = 快路径）', () {
    final FreehandStroke s = line(100);
    expect(splitRuns(s, EraseCircle(const Offset(-999, 0), 6)), isNull);
  });
}
