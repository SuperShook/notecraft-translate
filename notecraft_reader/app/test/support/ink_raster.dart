import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

/// 把一组笔迹光栅化成 RGBA 像素（与墨层同一个填充口径，**不走缓存**）。
///
/// 为什么要它：碎片独立之后「擦掉了没有」不能再靠 strokes.length 判断
/// （2 点直线被擦掉一半，剩下的仍是 1 条）。判据必须落到**屏幕上看得见的东西**：
/// 切口处 alpha=0、未命中处 alpha>0。
Future<Uint8List> rasterStrokes(
  List<Stroke> strokes, {
  int size = 400,
  int page = 0,
  int pane = 1,
}) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final Canvas cv = Canvas(rec);
  PagedInkPainter(
    strokes: strokes,
    page: page,
    pane: pane,
    scale: 1,
    inkColor: const Color(0xFF111111),
    highlightColor: const Color(0xFFFFD54F),
    accent: const Color(0xFFD97706),
    draft: null,
    draftTick: 0,
    revision: 0,
    useCache: false,
  ).paint(cv, ui.Size(size * 1.0, size * 1.0));
  final ui.Picture pic = rec.endRecording();
  final ui.Image img = pic.toImageSync(size, size);
  final ByteData? b = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  img.dispose();
  pic.dispose();
  return b!.buffer.asUint8List();
}

/// 某个像素点的 alpha（0~255）。
int alphaAt(Uint8List d, int size, int x, int y) => d[(y * size + x) * 4 + 3];
/// **控件测试里专用**：testWidgets 的假异步区不会推进引擎的 Future，
/// 直接 await [toByteData] 会永久挂住 —— 必须走 tester.runAsync。
Future<Uint8List> rasterStrokesIn(
  WidgetTester tester,
  List<Stroke> strokes, {
  int size = 400,
  int page = 0,
  int pane = 1,
}) async {
  final Uint8List? px = await tester.runAsync(
      () => rasterStrokes(strokes, size: size, page: page, pane: pane));
  return px!;
}
