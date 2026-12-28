import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

PagedInkPainter _painter(List<Stroke> s) => PagedInkPainter(
      strokes: s,
      page: 0,
      pane: 1,
      scale: 1,
      inkColor: const Color(0xFF111111),
      highlightColor: const Color(0xFFFFD54F),
      accent: const Color(0xFFD97706),
      draft: null,
      draftTick: 0,
      revision: 0,
      // **关键**：走真机那条路（Picture 缓存开着）。
      useCache: true,
    );

Future<Uint8List> _raster(PagedInkPainter p) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final Canvas c = Canvas(rec);
  // 不铺不透明白底：alpha 通道要用来看「有没有墨」。
  p.paint(c, const Size(300, 300));
  final ui.Image img = await rec.endRecording().toImage(300, 300);
  final ByteData? bd = await img.toByteData();
  return bd!.buffer.asUint8List();
}

int _alphaAt(Uint8List px, int x, int y) => px[(y * 300 + x) * 4 + 3];

void main() {
  test('缓存开着（真机路径）：擦一刀必须真的看不见那段墨', () async {
    final InkController c = InkController()..enabled = true;
    c.commit(FreehandStroke(
      tool: InkTool.pen,
      pane: 1,
      page: 0,
      bookKey: 'b',
      width: 3,
      points: <ui.Offset>[for (int i = 0; i < 200; i++) ui.Offset(i * 1.5, 100)],
      pressures: <double>[for (int i = 0; i < 200; i++) 0.5],
    ));
    // 先画一帧（把未擦的那张图录进缓存 —— 这正是出过事故的顺序）。
    await _raster(_painter(c.strokes));
    c.eraseMaskAlong(
      EraserSweep(pane: 1, page: 0, points: <ui.Offset>[const ui.Offset(150, 100)]),
      tolerance: 12,
      blotAt: (ui.Offset o) => EraseCircle(const ui.Offset(150, 100), 12),
    );
    final int cuts = (c.strokes.first as FreehandStroke).erased.length;
    print('CACHEON-CUTS ' + cuts.toString());
    final Uint8List px = await _raster(_painter(c.strokes));
    final int cutAlpha = _alphaAt(px, 150, 100);
    final int farAlpha = _alphaAt(px, 30, 100);
    // ignore: avoid_print
    print('CACHEON cutAlpha=' + cutAlpha.toString() + ' farAlpha=' + farAlpha.toString());
    expect(cutAlpha, 0, reason: '缓存开着的时候，被擦的位置必须透明（这条曾经是绿的假象）');
    expect(farAlpha, greaterThan(0), reason: '没被擦的地方必须还有墨');
  });
}
