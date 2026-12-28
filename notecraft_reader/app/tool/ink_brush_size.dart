// 笔尖尺寸 vs 纹理可见性：同一张颗粒贴图，笔尖 3/6/12/24/48/96px 印出来。
//   flutter test tool/ink_brush_size.dart -> design/ink-brush-size.png
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RSTransform;
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';

const double kScale = 3.0;
const double kW = 360;
const double kRowH = 74;
const ui.Color kPaper = ui.Color(0xFFF8F4ED);
const ui.Color kInk = ui.Color(0xFF17120C);
const ui.Color kLabel = ui.Color(0xFF7C6F5F);

const double kTip = 256;

/// 颗粒笔尖：在 256px 上打 1.5-5px 的孔。
ui.Image grainTip(int n) {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  final rnd = math.Random(11);
  c.saveLayer(const ui.Rect.fromLTWH(0, 0, 256, 256), ui.Paint());
  c.drawCircle(ui.Offset(n / 2, n / 2), n / 2 - 1,
      ui.Paint()..color = const ui.Color(0xFF000000));
  final hole = ui.Paint()..blendMode = ui.BlendMode.dstOut;
  for (int i = 0; i < 420; i++) {
    final double a = rnd.nextDouble() * math.pi * 2;
    final double r = math.sqrt(rnd.nextDouble()) * (n / 2 - 2);
    hole.color = ui.Color.fromRGBO(0, 0, 0, 0.85);
    c.drawCircle(ui.Offset(n / 2 + math.cos(a) * r, n / 2 + math.sin(a) * r),
        1.5 + rnd.nextDouble() * 3.5, hole);
  }
  c.restore();
  return rec.endRecording().toImageSync(n, n);
}

void stamp(ui.Canvas c, ui.Image tip, double x0, double y, double size,
    double length) {
  final List<RSTransform> xf = <RSTransform>[];
  final List<ui.Rect> rects = <ui.Rect>[];
  final double spacing = size * 0.08;
  for (double x = x0; x <= x0 + length; x += spacing) {
    final double sc = size / kTip;
    final double wob = math.sin((x - x0) * 0.05) * 3.0;
    xf.add(RSTransform.fromComponents(rotation: 0, scale: sc,
        anchorX: 0, anchorY: 0,
        translateX: x - kTip * sc / 2,
        translateY: y + wob - kTip * sc / 2));
    rects.add(const ui.Rect.fromLTWH(0, 0, kTip, kTip));
  }
  c.drawAtlas(tip, xf, rects, <ui.Color>[], null, null, ui.Paint()..color = kInk);
}

void label(ui.Canvas c, String t, ui.Offset at, double s) {
  final ui.ParagraphBuilder pb = ui.ParagraphBuilder(ui.ParagraphStyle(
    fontFamily: 'NotoSansSC', fontSize: s,
    textDirection: ui.TextDirection.ltr, maxLines: 1,
  ))
    ..pushStyle(ui.TextStyle(color: kLabel, fontSize: s))
    ..addText(t);
  c.drawParagraph(pb.build()..layout(const ui.ParagraphConstraints(width: 360)), at);
}

Future<Uint8List> enc(ui.PictureRecorder r, int w, int h) async {
  final ui.Image img = await r.endRecording().toImage(w, h);
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.png);
  return bd!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('brush size', () async {
    final FontLoader fl = FontLoader('NotoSansSC');
    fl.addFont(rootBundle.load('assets/fonts/NotoSansSC-VF.ttf'));
    await fl.load();

    final ui.Image tip = grainTip(256);
    final List<double> sizes = <double>[3, 6, 12, 24, 48, 96];
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas c = ui.Canvas(rec);
    c.scale(kScale);
    c.drawRect(ui.Rect.fromLTWH(0, 0, kW, kRowH * sizes.length),
        ui.Paint()..color = kPaper);
    for (int i = 0; i < sizes.length; i++) {
      final double top = i * kRowH;
      final double sz = sizes[i];
      label(c, 'nib ' + sz.toStringAsFixed(0) + ' px', ui.Offset(16, top + 10), 7.0);
      stamp(c, tip, 24, top + 46, sz, 300);
    }
    final Uint8List png =
        await enc(rec, (kW * kScale).round(), (kRowH * sizes.length * kScale).round());
    final Directory out = Directory('../design');
    out.createSync(recursive: true);
    File(out.path + '/ink-brush-size.png').writeAsBytesSync(png);
    print('png=' + png.length.toString() + 'B');
  });
}
