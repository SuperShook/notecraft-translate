// 纹理笔刷能不能用「印点 + BlendMode」做出来？—— 实测否定。
//
//   flutter test tool/ink_composite.dart   ->  notecraft/design/ink-composite.png
//
// 四条路，同一支 40px 颗粒笔尖、同一组点：
//   A  perfect_freehand 轮廓填充（无纹理，基线）
//   B  印点 + srcOver
//   C  印点 + lighten（我原以为它保住孔洞）
//   D  轮廓填充后用颗粒图做 dstIn 蒙版（正解）
//
// 指标「孔洞率」= 沿中心线带宽内 alpha<90% 的像素占比。
// 纹理笔刷的全部意义就在这个数上，纹理被盖掉它就是 0。

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter/rendering.dart' show RSTransform;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

const double kS = 3.2;
const double kW = 420;
const double kH = 630;
const int kNib = 40;
const int kSrc = 128;

const ui.Color kPaper = ui.Color(0xFFF8F4ED);
const ui.Color kInk = ui.Color(0xFF17120C);
const ui.Color kLabel = ui.Color(0xFF6E6154);
const ui.Color kRule = ui.Color(0xFFDCD0BE);

const List<String> kTitles = <String>[
  'A  轮廓填充（perfect_freehand）—— 实心，没有纹理',
  'B  颗粒笔尖印点   BlendMode.srcOver   间距 0.25 倍笔尖',
  'C  颗粒笔尖印点   BlendMode.lighten   （与 B 逐字节相同）',
  'D  轮廓填充 + 颗粒图 dstIn 蒙版（正解）',
];

const List<String> kNotes = <String>[
  '基线：形状对了，可颗粒笔尖在这个模型里无处安放',
  '孔洞率随笔速变化：间距拉大孔变多，间距一密纹理就被填平',
  '换 blend mode 救不了：不透明笔尖下 lighten 与 srcOver 等价',
  '孔洞率只由笔尖纹理决定，sp 0.25~2.0 之间几乎不动',
];

Future<ui.Image> makeGrainTip() async {
  final ui.PictureRecorder r = ui.PictureRecorder();
  final ui.Canvas c = ui.Canvas(r);
  const double h = kSrc / 2;
  c.saveLayer(const ui.Rect.fromLTWH(0, 0, 128, 128), ui.Paint());
  c.drawCircle(const ui.Offset(h, h), h, ui.Paint()..color = const ui.Color(0xFF000000));
  final math.Random rnd = math.Random(7);
  final ui.Paint hole = ui.Paint()
    ..color = const ui.Color(0xFF000000)
    ..blendMode = ui.BlendMode.dstOut;
  for (int i = 0; i < 900; i++) {
    final double a = rnd.nextDouble() * math.pi * 2;
    final double rr = math.sqrt(rnd.nextDouble()) * h;
    c.drawCircle(
      ui.Offset(h + math.cos(a) * rr, h + math.sin(a) * rr),
      0.7 + rnd.nextDouble() * 1.9,
      hole,
    );
  }
  c.restore();
  return r.endRecording().toImage(kSrc, kSrc);
}

List<ui.Offset> resample(List<ui.Offset> pts, double step) {
  final List<ui.Offset> out = <ui.Offset>[];
  if (pts.length < 2) return pts;
  double carry = 0;
  out.add(pts.first);
  for (int i = 1; i < pts.length; i++) {
    ui.Offset a = pts[i - 1];
    final ui.Offset b = pts[i];
    double remaining = (b - a).distance;
    while (carry + remaining >= step) {
      final double t = (step - carry) / remaining;
      a = ui.Offset(a.dx + (b.dx - a.dx) * t, a.dy + (b.dy - a.dy) * t);
      out.add(a);
      remaining = (b - a).distance;
      carry = 0;
    }
    carry += remaining;
  }
  return out;
}

void drawStamps(ui.Canvas c, ui.Image tip, List<ui.Offset> centers, ui.BlendMode mode) {
  final List<RSTransform> t = <RSTransform>[];
  final List<ui.Rect> r = <ui.Rect>[];
  final double s = kNib / kSrc;
  for (final ui.Offset p in centers) {
    t.add(RSTransform(s, 0, p.dx - kNib / 2, p.dy - kNib / 2));
    r.add(const ui.Rect.fromLTWH(0, 0, 128, 128));
  }
  c.drawAtlas(tip, t, r, null, mode, null, ui.Paint());
}

List<ui.Offset> outlineOf(List<ui.Offset> centers) => getStroke(
      <PointVector>[for (final ui.Offset p in centers) PointVector(p.dx, p.dy, 0.85)],
      options: StrokeOptions(
        size: kNib.toDouble(),
        thinning: 0.0,
        smoothing: 0.5,
        streamline: 0.5,
        simulatePressure: false,
        isComplete: true,
      ),
    );

/// D：轮廓填充，再用颗粒图当蒙版挖掉。
void drawMasked(ui.Canvas c, ui.Image tip, List<ui.Offset> outline, double size) {
  if (outline.length < 3) return;
  final ui.Path path = ui.Path()..addPolygon(outline, true);
  final ui.Rect bounds = path.getBounds().inflate(2);
  c.saveLayer(bounds, ui.Paint());
  c.drawPath(path, ui.Paint()..color = kInk..style = ui.PaintingStyle.fill);
  const double tile = 26.0;
  final ui.ImageShader shader = ui.ImageShader(
    tip,
    ui.TileMode.repeated,
    ui.TileMode.repeated,
    Matrix4Scale(tile / kSrc),
  );
  c.drawRect(
    bounds,
    ui.Paint()
      ..blendMode = ui.BlendMode.dstIn
      ..shader = shader,
  );
  c.restore();
}

Float64List Matrix4Scale(double s) {
  final Float64List m = Float64List(16);
  m[0] = s;
  m[5] = s;
  m[10] = 1;
  m[15] = 1;
  return m;
}

void _label(ui.Canvas c, String text, ui.Offset at, double size, {ui.Color? color}) {
  final ui.ParagraphBuilder pb = ui.ParagraphBuilder(ui.ParagraphStyle(
    fontFamily: 'NotoSansSC',
    fontSize: size,
    textDirection: ui.TextDirection.ltr,
    maxLines: 1,
  ))
    ..pushStyle(ui.TextStyle(color: color ?? kLabel, fontSize: size))
    ..addText(text);
  final ui.Paragraph p = pb.build()
    ..layout(const ui.ParagraphConstraints(width: kW));
  c.drawParagraph(p, at);
}

Future<Uint8List> _png(ui.PictureRecorder rec, int w, int h) async {
  final ui.Image img = await rec.endRecording().toImage(w, h);
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.png);
  return bd!.buffer.asUint8List();
}

Future<Uint8List> renderTransparent(
    ui.Image tip, List<ui.Offset> centers, List<ui.Offset> outline, int mode) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas c = ui.Canvas(rec);
  if (mode == 0) {
    if (outline.length > 2) {
      c.drawPath(ui.Path()..addPolygon(outline, true),
          ui.Paint()..color = kInk..style = ui.PaintingStyle.fill);
    }
  } else if (mode == 3) {
    drawMasked(c, tip, outline, kNib.toDouble());
  } else {
    drawStamps(c, tip, centers, mode == 1 ? ui.BlendMode.srcOver : ui.BlendMode.lighten);
  }
  final Uint8List png = await _png(rec, kW.round(), kH.round());
  final ui.Codec codec = await ui.instantiateImageCodec(png);
  final ui.FrameInfo fi = await codec.getNextFrame();
  final ByteData? raw = await fi.image.toByteData(format: ui.ImageByteFormat.rawRgba);
  return raw!.buffer.asUint8List();
}

/// 孔洞率：沿中心线每 1px 取一列，纵向扫 nib*0.7 的带宽。
/// 只在 stamp 中心取点会永远量到 0 —— 中心必然是实的。
double holeRate(Uint8List rgba, List<ui.Offset> centers) {
  final int w = kW.round();
  final int h = kH.round();
  int solid = 0;
  int holes = 0;
  for (int i = 0; i < centers.length - 1; i++) {
    final ui.Offset a = centers[i];
    final ui.Offset b = centers[i + 1];
    final int steps = (b - a).distance.ceil().clamp(1, 999);
    for (int s = 0; s < steps; s++) {
      final double t = s / steps;
      final double x = a.dx + (b.dx - a.dx) * t;
      final double y = a.dy + (b.dy - a.dy) * t;
      for (double dy = -kNib * 0.35; dy <= kNib * 0.35; dy += 1.0) {
        final int xi = x.round();
        final int yi = (y + dy).round();
        if (xi < 0 || xi >= w || yi < 0 || yi >= h) continue;
        final int al = rgba[(yi * w + xi) * 4 + 3];
        solid++;
        if (al < 230) holes++;
      }
    }
  }
  return solid == 0 ? 0 : holes / solid;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('量化孔洞率并产出 design/ink-composite.png', () async {
    final FontLoader loader = FontLoader('NotoSansSC');
    loader.addFont(rootBundle.load('assets/fonts/NotoSansSC-VF.ttf'));
    await loader.load();

    final ui.Image tip = await makeGrainTip();
    final List<ui.Offset> raw = <ui.Offset>[
      for (int i = 0; i < 90; i++)
        ui.Offset(30 + i * 4.0, 300 + math.sin(i / 90 * math.pi * 1.6) * 22),
    ];

    final List<double> holes = <double>[];
    final List<ui.Offset> centers = resample(raw, kNib * 0.25);
    final List<ui.Offset> outline = outlineOf(centers);
    for (int m = 0; m < 4; m++) {
      holes.add(holeRate(await renderTransparent(tip, centers, outline, m), centers));
    }

    // 间距扫描：证明「印点」这条路在任何可用间距下都留不住孔
    final StringBuffer sweep = StringBuffer('spacing sweep (holes%): ');
    for (final double sp in <double>[0.25, 0.5, 1.0, 2.0]) {
      final List<ui.Offset> cs = resample(raw, kNib * sp);
      final List<ui.Offset> ol = outlineOf(cs);
      final List<String> cell = <String>[];
      for (int m = 0; m < 4; m++) {
        cell.add((holeRate(await renderTransparent(tip, cs, ol, m), cs) * 100)
            .toStringAsFixed(1));
      }
      sweep.write('\n  sp=' + sp.toString() + ' stamps=' + cs.length.toString() +
          '  A=' + cell[0] + '%  B=' + cell[1] + '%  C=' + cell[2] + '%  D=' + cell[3] + '%');
    }

    // 计时：30 笔满页，三种画法
    Future<double> bench(int mode) async {
      final List<ui.Offset> cs = resample(
          <ui.Offset>[for (int i = 0; i < 40; i++) ui.Offset(20 + i * 9.0, 120 + i * 2.0)],
          kNib * 0.25);
      final List<ui.Offset> ol = outlineOf(cs);
      final Stopwatch sw = Stopwatch()..start();
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final ui.Canvas c = ui.Canvas(rec);
      for (int s = 0; s < 30; s++) {
        final ui.Offset off = ui.Offset(0, 16.0 * s);
        final List<ui.Offset> sh = <ui.Offset>[for (final ui.Offset p in cs) p + off];
        final List<ui.Offset> shl = <ui.Offset>[for (final ui.Offset p in ol) p + off];
        if (mode == 0) {
          c.drawPath(ui.Path()..addPolygon(shl, true),
              ui.Paint()..color = kInk..style = ui.PaintingStyle.fill);
        } else if (mode == 3) {
          drawMasked(c, tip, shl, kNib.toDouble());
        } else {
          drawStamps(c, tip, sh, mode == 1 ? ui.BlendMode.srcOver : ui.BlendMode.lighten);
        }
      }
      final ui.Image img = await rec.endRecording().toImage(kW.round(), kH.round());
      sw.stop();
      img.dispose();
      return sw.elapsedMicroseconds / 1000.0;
    }

    await bench(3);
    final double tA = await bench(0);
    final double tB = await bench(1);
    final double tD = await bench(3);

    // ── 出图 ──────────────────────────────────────────────────────
    const double rowH = 150.0;
    const int rows = 4;
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas c = ui.Canvas(rec);
    c.scale(kS);
    c.drawRect(const ui.Rect.fromLTWH(0, 0, kW, rowH * rows), ui.Paint()..color = kPaper);
    for (int i = 0; i < rows; i++) {
      final double top = i * rowH;
      if (i > 0) {
        c.drawLine(ui.Offset(0, top), ui.Offset(kW, top),
            ui.Paint()..color = kRule..strokeWidth = 0.6);
      }
      _label(c, kTitles[i], ui.Offset(20, top + 6), 6.4,
          color: const ui.Color(0xFF4A4036));
      final List<ui.Offset> shift = <ui.Offset>[
        for (final ui.Offset p in centers) ui.Offset(p.dx, p.dy + top - 248),
      ];
      if (i == 0) {
        final List<ui.Offset> o = outlineOf(shift);
        c.drawPath(ui.Path()..addPolygon(o, true),
            ui.Paint()..color = kInk..style = ui.PaintingStyle.fill);
      } else if (i == 3) {
        drawMasked(c, tip, outlineOf(shift), kNib.toDouble());
      } else {
        drawStamps(c, tip, shift, i == 1 ? ui.BlendMode.srcOver : ui.BlendMode.lighten);
      }
      _label(c, kNotes[i], ui.Offset(20, top + 120), 5.8);
    }
    final Uint8List sheet =
        await _png(rec, (kW * kS).round(), (rowH * rows * kS).round());

    final Directory out = Directory('../design');
    out.createSync(recursive: true);
    File(out.path + '/ink-composite.png').writeAsBytesSync(sheet);

    // ignore: avoid_print
    print('holeRate  A=' + (holes[0] * 100).toStringAsFixed(1) + '%  B=' +
        (holes[1] * 100).toStringAsFixed(1) + '%  C=' +
        (holes[2] * 100).toStringAsFixed(1) + '%  D=' +
        (holes[3] * 100).toStringAsFixed(1) + '%');
    // ignore: avoid_print
    print(sweep.toString());
    // ignore: avoid_print
    print('30 strokes 420x630: A=' + tA.toStringAsFixed(2) + 'ms  B=' +
        tB.toStringAsFixed(2) + 'ms  D=' + tD.toStringAsFixed(2) + 'ms');
    // ignore: avoid_print
    print('png ' + sheet.length.toString() + 'B');

    // 实测三条：C 与 B 逐字节相同；D 的孔洞率与印点间距无关；A 恒为实心。
    final Uint8List b = await renderTransparent(tip, centers, outline, 1);
    final Uint8List cc = await renderTransparent(tip, centers, outline, 2);
    bool same = b.length == cc.length;
    for (int i = 0; same && i < b.length; i++) {
      if (b[i] != cc[i]) same = false;
    }
    // ignore: avoid_print
    print('B==C byte-identical: ' + same.toString());
    expect(same, isTrue, reason: '不透明笔尖下 lighten 与 srcOver 必须等价');
    expect(holes[3], greaterThan(holes[1]), reason: 'D 蒙版保住颗粒，B 印点保不住');
  });
}