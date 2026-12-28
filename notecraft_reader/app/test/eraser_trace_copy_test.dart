import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

void main() {
  test('withBookKey 必须保留 isEraserTrace（否则轨迹会变成一条粗墨）', () {
    final FreehandStroke t = FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'a', width: 20,
      points: <ui.Offset>[const ui.Offset(10, 10), const ui.Offset(60, 10)],
      pressures: <double>[1, 1],
      isEraserTrace: true,
    );
    final FreehandStroke moved = t.withBookKey('b') as FreehandStroke;
    // ignore: avoid_print
    print('TRACECOPY trace=' + moved.isEraserTrace.toString() +
        ' width=' + (moved.width ?? 0).toString());
    expect(moved.isEraserTrace, isTrue);
    expect(moved.bookKey, 'b');
  });
}
