import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke _s(double y) => FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 4,
      points: <ui.Offset>[for (int i = 0; i < 40; i++) ui.Offset(10 + i * 2.0, y)],
      pressures: <double>[for (int i = 0; i < 40; i++) 0.8],
    );

EraseTrace _cover(double y, double x0, double x1) =>
    EraseTrace(<ui.Offset>[ui.Offset(x0, y), ui.Offset(x1, y)], 30);

void main() {
  test('多条同时擦光：一次抬笔全判死、一步删完、一次撤销全回来', () async {
    final FreehandStroke a = _s(40).withTraces(<EraseTrace>[_cover(40, 0, 120)]);
    final FreehandStroke b = _s(80).withTraces(<EraseTrace>[_cover(80, 0, 120)]);
    final FreehandStroke keep = _s(120).withTraces(<EraseTrace>[_cover(120, 0, 40)]);
    final List<bool> judged = <bool>[
      for (final FreehandStroke s in <FreehandStroke>[a, b, keep])
        await pagedStrokeIsInvisible(s, const Color(0xFF111111)),
    ];
    final InkController c = InkController();
    c.commit(a);
    c.commit(b);
    c.commit(keep);
    c.eraseStrokes(<Stroke>[
      c.strokes.whereType<FreehandStroke>().firstWhere(
          (FreehandStroke s) => s.traces.isNotEmpty && s.points.first.dy == 40),
      c.strokes.whereType<FreehandStroke>().firstWhere(
          (FreehandStroke s) => s.traces.isNotEmpty && s.points.first.dy == 80),
    ]);
    final int afterDelete = c.strokeCount;
    c.undo();
    final int afterUndo = c.strokeCount;
    // ignore: avoid_print
    print('MULTI judged=' + judged.toString() + ' afterDelete=' +
        afterDelete.toString() + ' afterUndo=' + afterUndo.toString());
    expect(judged, <bool>[true, true, false]);
    expect(afterDelete, 1, reason: '两条判死的应当一起消失');
    expect(afterUndo, 3, reason: '一次撤销三条全回来');
  });
}
