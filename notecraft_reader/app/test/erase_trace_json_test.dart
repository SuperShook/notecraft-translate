import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

void main() {
  test('橡皮轨迹：JSON 往返不变形', () {
    final EraseTrace t = EraseTrace(<ui.Offset>[
      const ui.Offset(10, 20),
      const ui.Offset(30.5, 20),
      const ui.Offset(30.5, 44),
    ], 26);
    final EraseTrace back = EraseTrace.fromJson(t.toJson());
    // ignore: avoid_print
    print('TRACEJSON pts=' + back.points.length.toString() +
        ' w=' + back.width.toString() +
        ' circles=' + back.toCircles().length.toString());
    expect(back.points.length, 3);
    expect(back.width, 26);
    expect(back.points[1].dx, 30.5);
  });
}
