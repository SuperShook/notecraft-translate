// withBookKey 只能换书键：其它字段（尤其擦除记录）必须原样带过去。
import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

void main() {
  test('withBookKey 保留擦除记录（丢它 = 擦过的墨会回来）', () {
    final FreehandStroke s = FreehandStroke(
      tool: InkTool.pen,
      pane: 1,
      page: 3,
      bookKey: '',
      points: const <Offset>[Offset(0, 0), Offset(10, 0), Offset(20, 0)],
      pressures: const <double>[0.2, 0.5, 0.8],
      erased: <EraseCircle>[EraseCircle(const Offset(10, 0), 4)],
    );

    final FreehandStroke moved = s.withBookKey('book-A') as FreehandStroke;
    expect(moved.bookKey, 'book-A');
    expect(moved.points.length, 3);
    expect(moved.erased.length, 1, reason: '擦除记录不许在换书键时消失');
    expect(moved.pressures?.length, 3);
  });
}
