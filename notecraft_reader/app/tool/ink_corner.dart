// 直角会被磨圆多少？—— 拿 Skia 自己的 join 当参照物量。
//
//   flutter test tool/ink_corner.dart  ->  notecraft/design/ink-corner.png
//
// A 圆头笔 = perfect_freehand 轮廓填充，thinning=0（等宽，排除压感干扰）
// B 圆角参照 = Skia drawPath(strokeWidth, join.round) = 两段胶囊的并集
// C 硬角参照 = 同一个 path，join.miter
//
// 圆角 join 是 miter join 的子集，所以 C 比 A 多出来的那块，
// 就是「被磨掉的直角」。缺角面积 / 笔画截面积 = 直角的损失。

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

const double kW = 300;
const double kH = 300;
const double kScale = 4.0;
const ui.Color kPaper = ui.Color(0xFFF8F4ED);
const ui.Color kInk = ui.Color(0xFF17120C);
const ui.Color kLabel = ui.Color(0xFF6E6154);
const ui.Color kRule = ui.Color(0xFFDCD0BE);

const List<double> kSizes = <double>[4.0, 10.0, 20.0];

/// 把折线加密到 1px 一段：perfect_freehand 不做插值，稀疏点会给粗轮廓。
List<ui.Offset> densify(List<ui.Offset> poly, double step) {
  final List<ui.Offset> out = <ui.Offset>[poly.first];
  for (int i = 1; i < poly.length; i++) {
    final ui.Offset a = poly[i - 1];
    final ui.Offset b = poly[i];
    final double d = (b - a).distance;
    final int n = (d / step).ceil();
    for (int k = 1; k <= n; k++) {
      final double t = k / n;
      out.add(ui.Offset(a.dx + (b.dx - a.dx) * t, a.dy + (b.dy - a.dy) * t));
    }
  }
  return out;
}

/// 口：起笔左上 → 右上 → 右下 → 左下。三个直角。
List<ui.Offset> kou(double cx, double cy, double s) => densify(<ui.Offset>[
      ui.Offset(cx - s / 2, cy - s / 2),
      ui.Offset(cx + s / 2, cy - s / 2),
      ui.Offset(cx + s / 2, cy + s / 2),
      ui.Offset(cx - s / 2, cy + s / 2),
    ], 1.0);

/// L：英文里最刚硬的一个直角。
List<ui.Offset> ell(double cx, double cy, double s) => densify(<ui.Offset>[
      ui.Offset(cx - s / 2, cy - s / 2),
      ui.Offset(cx - s / 2, cy + s / 2),
      ui.Offset(cx + s / 2, cy + s / 2),
    ], 1.0);

ui.Path poly(List<ui.Offset> p) {
  final ui.Path path = ui.Path()..moveTo(p.first.dx, p.first.dy);
  for (int i = 1; i < p.length; i++) {
    path.lineTo(p[i].dx, p[i].dy);
  }
  return path;
}

ui.Path roundPen(List<ui.Offset> p, double size) => ui.Path()..addPolygon(
      getStroke(
        <PointVector>[for (final ui.Offset o in p) PointVector(o.dx, o.dy)],
        options: StrokeOptions(
          size: size,
          thinning: 0.0,
          smoothing: 0.45,
          streamline: 0.0,
          simulatePressure: false,
          isComplete: true,
        ),
      ),
      true,
    );

ui.Paint inkFill() => ui.Paint()
  ..color = kInk
  ..style = ui.PaintingStyle.fill
  ..isAntiAlias = false;

ui.Paint inkStroke(double size, ui.StrokeJoin join) => ui.Paint()
  ..color = kInk
  ..style = ui.PaintingStyle.stroke
  ..strokeWidth = size
  ..strokeCap = ui.StrokeCap.round
  ..strokeJoin = join
  ..isAntiAlias = false;

Future<Uint8List> raster(void Function(ui.Canvas) draw) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas c = ui.Canvas(rec);
  c.scale(kScale);
  draw(c);
  final ui.Image img = await rec.endRecording().toImage(
      (kW * kScale).round(), (kH * kScale).round());
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  return bd!.buffer.asUint8List();
}

bool on(Uint8List rgba, int i) => rgba[i * 4 + 3] > 127;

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('量直角被磨掉多少', () async {
    final FontLoader loader = FontLoader('NotoSansSC');
    loader.addFont(rootBundle.load('assets/fonts/NotoSansSC-VF.ttf'));
    await loader.load();

    final StringBuffer b = StringBuffer(
        '直角损失：圆头笔(A) 相对硬角(C) 少掉的墨迹像素，占 C 的百分比');
    for (final double size in kSizes) {
      for (final String which in <String>['口', 'L']) {
        final List<ui.Offset> p = which == '口'
            ? kou(150, 150, 44)
            : ell(150, 150, 44);
        final Uint8List pa = await raster((ui.Canvas c) =>
            c.drawPath(roundPen(p, size), inkFill()));
        final Uint8List pc = await raster((ui.Canvas c) =>
            c.drawPath(poly(p), inkStroke(size, ui.StrokeJoin.miter)));
        final Uint8List pb = await raster((ui.Canvas c) =>
            c.drawPath(poly(p), inkStroke(size, ui.StrokeJoin.round)));
        int onlyC = 0;
        int totC = 0;
        int onlyB = 0;
        int totB = 0;
        int aVsB = 0;
        for (int i = 0; i < pa.length ~/ 4; i++) {
          final bool a = on(pa, i);
          final bool bb = on(pb, i);
          final bool cc = on(pc, i);
          if (cc) totC++;
          if (bb) totB++;
          if (cc && !a) onlyC++;
          if (bb && !a) onlyB++;
          if (a != bb) aVsB++;
        }
        b.write('\n  size=' + size.toStringAsFixed(0).padLeft(2) +
            '  ' + which + '   硬角多出 ' +
            (onlyC * 100 / totC).toStringAsFixed(2) + '%   ' +
            '轮廓笔相对 Skia 圆角偏差 ' + (aVsB * 100 / totB).toStringAsFixed(2) + '%');
      }
    }
    // ignore: avoid_print
    print(b.toString());

    // ── 出图：口 与 L，size=10，圆头笔 vs 硬角 ────────────────────
    const double rowH = 75.0;
    final List<String> titles = <String>[
      '口  圆头笔（perfect_freehand）   size=10',
      '口  硬角（Skia miter join）        同一条中线',
      'L  圆头笔（perfect_freehand）   size=10',
      'L  硬角（Skia miter join）        同一条中线',
    ];
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas c = ui.Canvas(rec);
    c.scale(kScale);
    c.drawRect(const ui.Rect.fromLTWH(0, 0, kW, rowH * 4),
        ui.Paint()..color = kPaper);
    for (int i = 0; i < 4; i++) {
      final double top = i * rowH;
      if (i > 0) {
        c.drawLine(ui.Offset(0, top), ui.Offset(kW, top),
            ui.Paint()..color = kRule..strokeWidth = 0.5);
      }
      _label(c, titles[i], ui.Offset(10, top + 4), 5.6,
          color: const ui.Color(0xFF4A4036));
      final bool kouShape = i < 2;
      final double cx = 80;
      final double cy = top + 42;
      final List<ui.Offset> p =
          kouShape ? kou(cx, cy, 44) : ell(cx, cy, 44);
      final bool hard = i.isOdd;
      if (hard) {
        c.drawPath(poly(p), inkStroke(10, ui.StrokeJoin.miter));
      } else {
        c.drawPath(roundPen(p, 10), inkFill());
      }
      // 放大镜：拐角处 26x26 逻辑像素，画到右侧
      const double mag = 2.6;
      const double box = 26;
      final double boxCx = kouShape ? cx + 22 : cx;
      final double boxCy = kouShape ? cy - 22 : cy + 22;
      c.save();
      c.translate(i.isOdd ? 210 : 210,
          top + 46 - box * mag / 2);
      c.scale(mag);
      c.translate(-(boxCx - box / 2), -(boxCy - box / 2));
      c.clipRect(ui.Rect.fromLTWH(boxCx - box / 2, boxCy - box / 2, box, box));
      if (hard) {
        c.drawPath(poly(p), inkStroke(10, ui.StrokeJoin.miter));
      } else {
        c.drawPath(roundPen(p, 10), inkFill());
      }
      c.restore();
      c.drawRect(
        ui.Rect.fromLTWH(210, top + 46 - box * mag / 2, box * mag, box * mag),
        ui.Paint()
          ..color = kRule
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 0.5,
      );
      _label(c, i == 0 ? '拐角放大' : '', ui.Offset(212, top + 46 - box * mag / 2 - 8),
          5.0);
    }
    final ui.Image img = await rec.endRecording().toImage(
        (kW * kScale).round(), (rowH * 4 * kScale).round());
    final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.png);
    final Directory out = Directory('../design');
    out.createSync(recursive: true);
    File(out.path + '/ink-corner.png').writeAsBytesSync(bd!.buffer.asUint8List());
    // ignore: avoid_print
    print('png ' + (bd.buffer.lengthInBytes).toString() + 'B');

    expect(true, isTrue);
  });
}