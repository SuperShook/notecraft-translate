// 真实手写尺度下，圆头笔把汉字折角磨掉多少 —— 让眼睛自己判断。
//
//   flutter test tool/ink_hanzi.dart  ->  notecraft/design/ink-hanzi.png
//
// 同一个「日」字（手写笔顺，四条笔画），四支笔：
//   size=2.0 / 4.2（当前默认 _freehandWidth）/ 6.0 / miter 硬角参照

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

const double kW = 420;
const double kScale = 3.2;
const ui.Color kPaper = ui.Color(0xFFF8F4ED);
const ui.Color kInk = ui.Color(0xFF17120C);
const ui.Color kLabel = ui.Color(0xFF6E6154);
const ui.Color kRule = ui.Color(0xFFDCD0BE);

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

/// 一段笔画：从 a 到 b，再可选转折到 c（模拟「横折」）。
List<ui.Offset> seg(List<ui.Offset> pts) => densify(pts, 1.0);

ui.Path poly(List<ui.Offset> p) {
  final ui.Path path = ui.Path()..moveTo(p.first.dx, p.first.dy);
  for (int i = 1; i < p.length; i++) {
    path.lineTo(p[i].dx, p[i].dy);
  }
  return path;
}

ui.Path nib(List<ui.Offset> p, double size) => ui.Path()..addPolygon(
      getStroke(
        <PointVector>[for (final ui.Offset o in p) PointVector(o.dx, o.dy)],
        options: StrokeOptions(
          size: size,
          thinning: 0.0,
          smoothing: 0.45,
          streamline: 0.0,
          simulatePressure: false,
          isComplete: true,
          start: StrokeEndOptions.start(taperEnabled: false),
          end: StrokeEndOptions.end(taperEnabled: false),
        ),
      ),
      true,
    );

ui.Paint inkFill() => ui.Paint()
  ..color = kInk
  ..style = ui.PaintingStyle.fill
  ..isAntiAlias = true;

ui.Paint inkHard(double w) => ui.Paint()
  ..color = kInk
  ..style = ui.PaintingStyle.stroke
  ..strokeWidth = w
  ..strokeCap = ui.StrokeCap.round
  ..strokeJoin = ui.StrokeJoin.miter
  ..isAntiAlias = true;

/// 「日」：四条笔画，每条纹丝不动地按手写习惯。
List<List<ui.Offset>> ri(int cx, int cy, double s) {
  final double x0 = cx - s / 2;
  final double x1 = cx + s / 2;
  final double y0 = cy - s / 2;
  final double y1 = cy + s / 2;
  final double ym = cy - s * 0.05;
  return <List<ui.Offset>>[
    // 左竖：略向右下斜
    seg(<ui.Offset>[ui.Offset(x0 + 1, y0), ui.Offset(x0, y1)]),
    // 横折：上横 + 右竖（一个 90 度折）
    seg(<ui.Offset>[
      ui.Offset(x0 + 1, y0),
      ui.Offset(x1, y0 + 0.5),
      ui.Offset(x1 - 0.5, y1),
    ]),
    // 中横
    seg(<ui.Offset>[ui.Offset(x0 + 1, ym), ui.Offset(x1 - 1, ym + 0.5)]),
    // 底横
    seg(<ui.Offset>[ui.Offset(x0, y1 - 1), ui.Offset(x1 - 1, y1)]),
  ];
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('产出 design/ink-hanzi.png', () async {
    final FontLoader loader = FontLoader('NotoSansSC');
    loader.addFont(rootBundle.load('assets/fonts/NotoSansSC-VF.ttf'));
    await loader.load();

    const double rowH = 150;
    const int rows = 4;
    final List<String> caps = <String>[
      'size = 2.0   （细笔）',
      'size = 4.2   （当前默认 _freehandWidth）',
      'size = 6.0   （粗笔）',
      'miter 硬角   （理论极限，圆头笔到不了）',
    ];

    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas c = ui.Canvas(rec);
    c.scale(kScale);
    c.drawRect(const ui.Rect.fromLTWH(0, 0, kW, rowH * rows),
        ui.Paint()..color = kPaper);

    for (int i = 0; i < rows; i++) {
      final double top = i * rowH;
      if (i > 0) {
        c.drawLine(ui.Offset(0, top), ui.Offset(kW, top),
            ui.Paint()..color = kRule..strokeWidth = 0.5);
      }
      _label(c, caps[i], ui.Offset(14, top + 5), 6.0,
          color: const ui.Color(0xFF4A4036));

      // 左边：整字；右边：横折那个角放大 3 倍
      final int cx = 76;
      final int cy = (top + 62).round();
      const double s = 74;
      final List<List<ui.Offset>> strokes = ri(cx, cy, s);
      final bool hard = i == 3;
      if (hard) {
        for (final List<ui.Offset> st in strokes) {
          c.drawPath(poly(st), inkHard(6.0));
        }
      } else {
        final double sz = <double>[2.0, 4.2, 6.0][i];
        for (final List<ui.Offset> st in strokes) {
          c.drawPath(nib(st, sz), inkFill());
        }
      }

      // 放大镜：横折角（第二条笔画的折点）
      const double mag = 3.0;
      const double box = 24;
      final double bx = cx + s / 2;
      final double by = cy - s / 2;
      c.save();
      c.translate(270, top + 58 - box * mag / 2);
      c.scale(mag);
      c.translate(-(bx - box / 2), -(by - box / 2));
      c.clipRect(ui.Rect.fromLTWH(bx - box / 2, by - box / 2, box, box));
      if (hard) {
        for (final List<ui.Offset> st in strokes) {
          c.drawPath(poly(st), inkHard(6.0));
        }
      } else {
        final double sz = <double>[2.0, 4.2, 6.0][i];
        for (final List<ui.Offset> st in strokes) {
          c.drawPath(nib(st, sz), inkFill());
        }
      }
      c.restore();
      c.drawRect(
        ui.Rect.fromLTWH(270, top + 58 - box * mag / 2, box * mag, box * mag),
        ui.Paint()
          ..color = kRule
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 0.5,
      );
      _label(c, '横折角 ×3', ui.Offset(272, top + 58 - box * mag / 2 - 9), 5.0);
    }

    final ui.Image img = await rec.endRecording().toImage(
        (kW * kScale).round(), (rowH * rows * kScale).round());
    final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.png);
    final Directory out = Directory('../design');
    out.createSync(recursive: true);
    File(out.path + '/ink-hanzi.png').writeAsBytesSync(bd!.buffer.asUint8List());
    // ignore: avoid_print
    print('png ' + bd.buffer.lengthInBytes.toString() + 'B');
  });
}