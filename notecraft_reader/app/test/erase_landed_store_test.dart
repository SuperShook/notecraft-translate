import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/ink/page_ink_store.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke _line(double y) => FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 3,
      points: <ui.Offset>[for (int i = 0; i < 40; i++) ui.Offset(i * 2.0, y)],
      pressures: <double>[for (int i = 0; i < 40; i++) 0.5],
    );

Future<Uint8List> _raster(List<Stroke> s) async {
  final PagedInkPainter p = PagedInkPainter(
    strokes: s, page: 0, pane: 1, scale: 1,
    inkColor: const Color(0xFF111111),
    highlightColor: const Color(0xFFFFD54F),
    accent: const Color(0xFFD97706),
    draft: null, draftTick: 0, revision: 0, useCache: false,
  );
  final ui.PictureRecorder rec = ui.PictureRecorder();
  p.paint(Canvas(rec), const Size(200, 200));
  final ui.Image img = await rec.endRecording().toImage(200, 200);
  return (await img.toByteData())!.buffer.asUint8List();
}

int _diff(Uint8List a, Uint8List b) {
  int n = 0;
  for (int i = 0; i < a.length; i += 4) {
    if (a[i + 3] != b[i + 3]) n++;
  }
  return n;
}

void main() {
  test('落定：擦光并删除后存盘 → 重读 → 像素一致，且不残留那条笔迹', () async {
    final InkController c = InkController()..enabled = true;
    c.commit(_line(50));
    c.commit(_line(120));
    final FreehandStroke dead = c.strokes.first as FreehandStroke;
    c.beginEraseBatch();
    c.eraseMaskAlong(
      EraserSweep(pane: 1, page: 0, points: <ui.Offset>[const ui.Offset(20, 50)]),
      tolerance: 40,
      blotAt: (ui.Offset o) => EraseCircle(const ui.Offset(20, 50), 40),
    );
    c.endEraseBatch(drop: <Stroke>{c.eraseBatchStrokes.single});
    final Uint8List before = await _raster(c.strokes);

    final Directory dir = Directory.systemTemp.createTempSync('inkland');
    final PageInkStore st = PageInkStore(dir);
    await st.save('b', c.strokes);
    final List<Stroke> back = await st.load('b');
    final Uint8List after = await _raster(back);
    final int diff = _diff(before, after);
    // ignore: avoid_print
    print('LANDED strokes=' + c.strokes.length.toString() +
        ' reloaded=' + back.length.toString() +
        ' deadPoints=' + dead.points.length.toString() +
        ' diff=' + diff.toString());
    expect(c.strokes.length, 1);
    expect(back.length, 1, reason: '被擦光的那条不许活过存盘');
    expect(diff, 0, reason: '存取一轮后像素必须逐字节一致');
    dir.deleteSync(recursive: true);
  });
}
