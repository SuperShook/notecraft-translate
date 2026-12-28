import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

PagedInkPainter _p(List<Stroke> s) => PagedInkPainter(
      strokes: s, page: 0, pane: 1, scale: 1,
      inkColor: const Color(0xFF111111),
      highlightColor: const Color(0xFFFFD54F),
      accent: const Color(0xFFD97706),
      draft: null, draftTick: 0, revision: 0, useCache: false,
    );

Future<Uint8List> _raster(PagedInkPainter p) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final Canvas c = Canvas(rec);
  p.paint(c, const Size(300, 300));
  final ui.Image img = await rec.endRecording().toImage(300, 300);
  final ByteData? bd = await img.toByteData();
  return bd!.buffer.asUint8List();
}

int _a(Uint8List px, int x, int y) => px[(y * 300 + x) * 4 + 3];

FreehandStroke _ink() => FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 3,
      points: <ui.Offset>[for (int i = 0; i < 200; i++) ui.Offset(i * 1.5, 100)],
      pressures: <double>[for (int i = 0; i < 200; i++) 0.5],
    );

FreehandStroke _trace() => FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 14,
      points: <ui.Offset>[const ui.Offset(150, 50), const ui.Offset(150, 150)],
      pressures: <double>[1, 1],
      isEraserTrace: true,
    );

void main() {
  test('橡皮轨迹只裁它前面的墨', () async {
    final Uint8List cut = await _raster(_p(<Stroke>[_ink(), _trace()]));
    final Uint8List keep = await _raster(_p(<Stroke>[_trace(), _ink()]));
    // ignore: avoid_print
    print('TRACE cutCenter=' + _a(cut, 150, 100).toString() +
        ' keepCenter=' + _a(keep, 150, 100).toString() +
        ' cutFar=' + _a(cut, 30, 100).toString());
    expect(_a(cut, 150, 100), 0, reason: '轨迹之前的墨要被裁掉');
    expect(_a(keep, 150, 100), greaterThan(0), reason: '轨迹之后的墨不受影响');
    expect(_a(cut, 30, 100), greaterThan(0), reason: '远处仍要有墨');
  });
}
