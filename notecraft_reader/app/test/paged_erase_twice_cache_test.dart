import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

PagedInkPainter _p(List<Stroke> s) => PagedInkPainter(
      strokes: s, page: 0, pane: 1, scale: 1,
      inkColor: const Color(0xFF111111),
      highlightColor: const Color(0xFFFFD54F),
      accent: const Color(0xFFD97706),
      draft: null, draftTick: 0, revision: 0,
      useCache: true,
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

void _erase(InkController c, double x) => c.eraseMaskAlong(
      EraserSweep(pane: 1, page: 0, points: <ui.Offset>[ui.Offset(x, 100)]),
      tolerance: 12,
      blotAt: (ui.Offset o) => EraseCircle(ui.Offset(x, 100), 12),
    );

void main() {
  test('缓存开着连擦两刀：两处切口都必须消失（防缓存复用旧图）', () async {
    final InkController c = InkController()..enabled = true;
    c.commit(FreehandStroke(
      tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 3,
      points: <ui.Offset>[for (int i = 0; i < 200; i++) ui.Offset(i * 1.5, 100)],
      pressures: <double>[for (int i = 0; i < 200; i++) 0.5],
    ));
    await _raster(_p(c.strokes)); // 先录一张未擦的图
    _erase(c, 100);
    final Uint8List once = await _raster(_p(c.strokes));
    _erase(c, 200);
    final Uint8List twice = await _raster(_p(c.strokes));
    // ignore: avoid_print
    print('TWO x1a=' + _a(once, 100, 100).toString() +
        ' x2a=' + _a(twice, 100, 100).toString() +
        ' x2b=' + _a(twice, 200, 100).toString() +
        ' keep=' + _a(twice, 30, 100).toString());
    expect(_a(once, 100, 100), 0, reason: '第一刀必须消失');
    expect(_a(twice, 100, 100), 0, reason: '第二刀之后第一刀仍必须消失');
    expect(_a(twice, 200, 100), 0, reason: '第二刀必须消失');
    expect(_a(twice, 30, 100), greaterThan(0), reason: '没被擦的地方要有墨');
  });
}
