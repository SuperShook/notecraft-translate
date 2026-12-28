// 笔刷纹理可行性对照图：同一组笔迹点，五种笔尖画出来各是什么样。
//   flutter test tool/ink_brush.dart  -> design/ink-brush-preview.png
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter/rendering.dart' show RSTransform;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

const double kScale = 3.2;
const double kPageW = 420;
const double kRowH = 150;

const ui.Color kPaper = ui.Color(0xFFF8F4ED);
const ui.Color kInk = ui.Color(0xFF17120C);
const ui.Color kLabel = ui.Color(0xFF7C6F5F);

class Dab {
  Dab(this.x0, this.y0, this.amp, this.phase);
  final double x0, y0, amp, phase;
  final List<ui.Offset> pts = <ui.Offset>[];
  final List<double> prs = <double>[];
  void gen() {
    const int n = 110;
    for (int i = 0; i < n; i++) {
      final double t = i / (n - 1);
      pts.add(ui.Offset(x0 + t * 86,
          y0 + math.sin(t * math.pi * 2.2 + phase) * amp));
      final double env = math.sin(t * math.pi);
      final double dip = 1 - 0.5 * math.exp(-math.pow((t - 0.6) / 0.06, 2));
      prs.add((0.08 + 0.92 * math.pow(env, 0.42) * dip).clamp(0.0, 1.0));
    }
  }
}

// ---------- 笔尖纹理 ----------
ui.Image tipSoftRound(int n) {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  c.drawCircle(ui.Offset(n / 2, n / 2), n / 2, ui.Paint()
    ..shader = ui.Gradient.radial(ui.Offset(n / 2, n / 2), n / 2,
        <ui.Color>[const ui.Color(0xFF000000), const ui.Color(0x00000000)],
        <double>[0.0, 1.0]));
  return rec.endRecording().toImageSync(n, n);
}

ui.Image tipHardRound(int n) {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  c.drawCircle(ui.Offset(n / 2, n / 2), n / 2 - 0.5,
      ui.Paint()..color = const ui.Color(0xFF000000));
  return rec.endRecording().toImageSync(n, n);
}

ui.Image tipGrain(int n) {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  final rnd = math.Random(11);
  c.saveLayer(const ui.Rect.fromLTWH(0, 0, 128, 128), ui.Paint());
  c.drawCircle(ui.Offset(n / 2, n / 2), n / 2 - 1,
      ui.Paint()..color = const ui.Color(0xFF000000));
  final hole = ui.Paint()..blendMode = ui.BlendMode.dstOut;
  for (int i = 0; i < 260; i++) {
    final double a = rnd.nextDouble() * math.pi * 2;
    final double r = math.sqrt(rnd.nextDouble()) * (n / 2 - 2);
    hole.color = ui.Color.fromRGBO(0, 0, 0, 0.25 + rnd.nextDouble() * 0.7);
    c.drawCircle(ui.Offset(n / 2 + math.cos(a) * r, n / 2 + math.sin(a) * r),
        0.6 + rnd.nextDouble() * 1.6, hole);
  }
  c.restore();
  return rec.endRecording().toImageSync(n, n);
}

ui.Image tipBristle(int n) {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  final rnd = math.Random(23);
  c.saveLayer(const ui.Rect.fromLTWH(0, 0, 128, 128), ui.Paint());
  c.drawCircle(ui.Offset(n / 2, n / 2), n / 2 - 1,
      ui.Paint()..color = const ui.Color(0x66000000));
  for (int i = 0; i < 26; i++) {
    final double dx = n / 2 + (rnd.nextDouble() - 0.5) * (n - 8);
    final double dy = n / 2 + (rnd.nextDouble() - 0.5) * (n - 8);
    final double len = 3 + rnd.nextDouble() * 9;
    final double a = rnd.nextDouble() * math.pi;
    final ui.Paint p = ui.Paint()
      ..color = ui.Color.fromRGBO(0, 0, 0, 0.35 + rnd.nextDouble() * 0.65)
      ..strokeWidth = 0.8 + rnd.nextDouble() * 1.4
      ..strokeCap = ui.StrokeCap.round;
    c.drawLine(ui.Offset(dx, dy),
        ui.Offset(dx + math.cos(a) * len, dy + math.sin(a) * len), p);
  }
  c.restore();
  return rec.endRecording().toImageSync(n, n);
}

ui.Image tipChalk(int n) {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  final rnd = math.Random(37);
  c.saveLayer(const ui.Rect.fromLTWH(0, 0, 128, 128), ui.Paint());
  c.drawCircle(ui.Offset(n / 2, n / 2), n / 2 - 1,
      ui.Paint()..color = const ui.Color(0xFF000000));
  final hole = ui.Paint()..blendMode = ui.BlendMode.dstOut;
  for (int i = 0; i < 90; i++) {
    final double a = rnd.nextDouble() * math.pi * 2;
    final double r = math.sqrt(rnd.nextDouble()) * (n / 2);
    hole.color = ui.Color.fromRGBO(0, 0, 0, 0.8);
    c.drawCircle(ui.Offset(n / 2 + math.cos(a) * r, n / 2 + math.sin(a) * r),
        1.2 + rnd.nextDouble() * 3.4, hole);
  }
  c.restore();
  return rec.endRecording().toImageSync(n, n);
}

// ---------- 通用印点渲染 ----------
// 沿折线按 spacing 重采样，每点印一次纹理，尺寸随压力变化。
int stampStroke(ui.Canvas c, ui.Image tip, List<ui.Offset> pts,
    List<double> prs, double baseSize, double spacing, ui.Color color,
    {double minScale = 0.25, bool jitterRotate = false}) {
  const double tipN = 128;
  final List<ui.Offset> path = <ui.Offset>[];
  final List<double> pathP = <double>[];
  for (int i = 1; i < pts.length; i++) {
    final double seg = (pts[i] - pts[i - 1]).distance;
    final int steps = math.max(1, (seg / spacing).ceil());
    for (int s = 0; s < steps; s++) {
      final double t = s / steps;
      path.add(ui.Offset.lerp(pts[i - 1], pts[i], t)!);
      pathP.add(prs[i - 1] + (prs[i] - prs[i - 1]) * t);
    }
  }
  final List<RSTransform> xf = <RSTransform>[];
  final List<ui.Rect> rects = <ui.Rect>[];
  final rnd = math.Random(5);
  for (int i = 0; i < path.length; i++) {
    final double sc = (minScale + (1 - minScale) * pathP[i]) * baseSize / tipN;
    final double rot = jitterRotate ? rnd.nextDouble() * math.pi * 2 : 0;
    xf.add(RSTransform.fromComponents(
      rotation: rot, scale: sc, anchorX: 0, anchorY: 0,
      translateX: path[i].dx - tipN * sc / 2,
      translateY: path[i].dy - tipN * sc / 2));
    rects.add(const ui.Rect.fromLTWH(0, 0, tipN, tipN));
  }
  c.drawAtlas(tip, xf, rects, <ui.Color>[], null, null,
      ui.Paint()..color = color);
  return path.length;
}

List<ui.Offset> pfh(ui.Canvas c, List<ui.Offset> pts, List<double> prs,
    double size, double thinning, ui.Color color) {
  final List<PointVector> v = <PointVector>[];
  for (int i = 0; i < pts.length; i++) {
    v.add(PointVector(pts[i].dx, pts[i].dy, prs[i]));
  }
  final List<ui.Offset> out = getStroke(v, options: StrokeOptions(
    size: size, thinning: thinning, smoothing: 0.45, streamline: 0.5,
    simulatePressure: false, isComplete: true,
    start: StrokeEndOptions.start(taperEnabled: true, customTaper: 4),
    end: StrokeEndOptions.end(taperEnabled: true, customTaper: 4),
  ));
  if (out.isNotEmpty) {
    c.drawPath(ui.Path()..addPolygon(out, true),
        ui.Paint()..color = color);
  }
  return out;
}

void label(ui.Canvas c, String text, ui.Offset at, double size,
    {ui.Color? color}) {
  final ui.ParagraphBuilder pb = ui.ParagraphBuilder(ui.ParagraphStyle(
    fontFamily: 'NotoSansSC', fontSize: size,
    textDirection: ui.TextDirection.ltr, maxLines: 1,
  ))
    ..pushStyle(ui.TextStyle(color: color ?? kLabel, fontSize: size))
    ..addText(text);
  final ui.Paragraph p = pb.build()
    ..layout(const ui.ParagraphConstraints(width: 420));
  c.drawParagraph(p, at);
}

Future<Uint8List> enc(ui.PictureRecorder r, int w, int h) async {
  final ui.Image img = await r.endRecording().toImage(w, h);
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.png);
  return bd!.buffer.asUint8List();
}

String f3(double v) => v.toStringAsFixed(3);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final FontLoader fl = FontLoader('NotoSansSC');
    fl.addFont(rootBundle.load('assets/fonts/NotoSansSC-VF.ttf'));
    await fl.load();
  });

  test('brush preview', () async {
    final List<Dab> dabs = <Dab>[
      Dab(26, 60, 14, 0.0),
      Dab(140, 58, 17, 1.1),
      Dab(254, 62, 12, 2.3),
    ];
    for (final Dab d in dabs) {
      d.gen();
    }

    final ui.Image soft = tipSoftRound(128);
    final ui.Image hard = tipHardRound(128);
    final ui.Image grain = tipGrain(128);
    final ui.Image bristle = tipBristle(128);
    final ui.Image chalk = tipChalk(128);

    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas c = ui.Canvas(rec);
    c.scale(kScale);
    c.drawRect(const ui.Rect.fromLTWH(0, 0, kPageW, kRowH * 5),
        ui.Paint()..color = kPaper);

    final List<String> caps = <String>[
      'A  perfect_freehand 轮廓填充（当前方案，无纹理）',
      'B  软圆笔尖  drawAtlas 印点（PS/Krita 基础圆笔）',
      'C  颗粒笔尖（铅笔 / 炭笔质感）',
      'D  鬃毛笔尖（Krita bristle 风格）',
      'E  硬圆笔尖 + 随机旋转（粉笔 / 干笔触）',
    ];

    int stamps = 0;
    final Stopwatch sw = Stopwatch()..start();
    for (int r = 0; r < 5; r++) {
      final double top = r * kRowH + 4;
      label(c, caps[r], ui.Offset(18, top), 6.8,
          color: const ui.Color(0xFF4A4036));
      c.save();
      c.translate(0, top + 26);
      for (final Dab d in dabs) {
        if (r == 0) {
          pfh(c, d.pts, d.prs, 4.2, 0.75, kInk);
        } else if (r == 1) {
          stamps += stampStroke(c, soft, d.pts, d.prs, 9.0, 0.7, kInk);
        } else if (r == 2) {
          stamps += stampStroke(c, grain, d.pts, d.prs, 8.0, 0.6, kInk);
        } else if (r == 3) {
          stamps += stampStroke(c, bristle, d.pts, d.prs, 14.0, 0.9,
              const ui.Color(0xE017120C));
        } else {
          stamps += stampStroke(c, hard, d.pts, d.prs, 7.0, 0.8, kInk,
              minScale: 0.35, jitterRotate: true);
        }
      }
      c.restore();
    }
    sw.stop();
    final int recordUs = sw.elapsedMicroseconds;

    final Uint8List png = await enc(
        rec, (kPageW * kScale).round(), (kRowH * 5 * kScale).round());
    final Directory out = Directory('../design');
    out.createSync(recursive: true);
    File(out.path + '/ink-brush-preview.png').writeAsBytesSync(png);
    print('stamps=' + stamps.toString() +
        '  record=' + f3(recordUs / 1000) + ' ms' +
        '  png=' + png.length.toString() + 'B');
  });
}
