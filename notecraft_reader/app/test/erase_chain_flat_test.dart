import 'dart:math' as math;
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
      useCache: false,
    );

Future<Uint8List> _raster(PagedInkPainter p) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final Canvas c = Canvas(rec);
  p.paint(c, const Size(300, 300));
  final ui.Image img = await rec.endRecording().toImage(300, 300);
  final ByteData? bd = await img.toByteData();
  return bd!.buffer.asUint8List();
}

/// 真正的乱麻：绕中心画 8 个圈，半径 40。
FreehandStroke _loop(int n) {
  final List<ui.Offset> pts = <ui.Offset>[];
  for (int i = 0; i < n; i++) {
    final double t = i * 0.06;
    final double r = 40 * math.sin(t * 9);
    pts.add(ui.Offset(150 + r * math.cos(t * 3), 150 + r * math.sin(t * 3)));
  }
  return FreehandStroke(
    tool: InkTool.pen, pane: 1, page: 0, bookKey: 'b', width: 3,
    points: pts,
    pressures: <double>[for (int i = 0; i < n; i++) 0.5],
  );
}

void main() {
  test('夹具自检：点列半径必须在 30~45 之间（防止又写成 ±1pt）', () {
    final FreehandStroke s = _loop(400);
    double maxR = 0;
    for (final ui.Offset p in s.points) {
      final double r = (p - const ui.Offset(150, 150)).distance;
      if (r > maxR) maxR = r;
    }
    // ignore: avoid_print
    print('FIXTURE maxRadius=' + maxR.toStringAsFixed(1));
    expect(maxR, greaterThan(30));
    expect(maxR, lessThan(46));
  });

  test('链压平：连擦 20 帧后段不得明显变慢', () async {
    final InkController c = InkController()..enabled = true;
    c.commit(_loop(400));
    final List<int> frames = <int>[];
    for (int f = 1; f <= 20; f++) {
      c.eraseMaskAlong(
        EraserSweep(pane: 1, points: <ui.Offset>[ui.Offset(120.0 + f * 3, 150)]),
        tolerance: 12,
      );
      final Stopwatch sw = Stopwatch()..start();
      await _raster(_p(c.strokes));
      sw.stop();
      frames.add(sw.elapsedMicroseconds);
    }
    // ignore: avoid_print
    print('CHAIN f2=' + frames[1].toString() + 'us f20=' + frames[19].toString() +
        'us cuts=' + c.strokes.whereType<FreehandStroke>().first.trim.length.toString());
    expect(frames[19], lessThan(frames[1] * 3 + 3000));
  });
}
