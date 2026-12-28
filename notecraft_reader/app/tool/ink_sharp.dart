// 直角损失到底是谁造成的：笔头是圆的（不可逆），还是我们的参数把它抹圆了（可调）？
//
//   flutter test tool/ink_sharp.dart  ->  notecraft/design/ink-sharp.png
//
// 四条：
//   A 圆头笔 + 我们的默认参数（smoothing 0.45 / streamline 0.3）
//   B 圆头笔 + 参数全关（smoothing 0 / streamline 0）—— 只剩笔头半径的影响
//   C Skia miter 硬角 —— 理论极限，圆头笔永远到不了
//   D 把 B 的中心线 RDP 抽稀到 0.15px 再画 —— 存盘精度的影响

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

const double kW = 340;
const double kScale = 3.6;
const ui.Color kPaper = ui.Color(0xFFF8F4ED);
const ui.Color kInk = ui.Color(0xFF17120C);
const ui.Color kRule = ui.Color(0xFFDCD0BE);
const ui.Color kRed = ui.Color(0xFFB03A2E);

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

/// 折线：每段长度 len，转 ±90 度，共 turns 个折 —— 模拟汉字短笔画多转折。
List<ui.Offset> zigzag(double x0, double y0, double len, int turns) {
  final List<ui.Offset> raw = <ui.Offset>[ui.Offset(x0, y0)];
  double x = x0;
  double y = y0;
  for (int i = 0; i < turns; i++) {
    if (i.isEven) {
      x += len;
    } else {
      y += len;
    }
    raw.add(ui.Offset(x, y));
  }
  return densify(raw, 1.0);
}

List<ui.Offset> strokeOf(List<ui.Offset> p, double size,
    {required double smoothing, required double streamline}) =>
    getStroke(
      <PointVector>[for (final ui.Offset o in p) PointVector(o.dx, o.dy)],
      options: StrokeOptions(
        size: size,
        thinning: 0.0,
        smoothing: smoothing,
        streamline: streamline,
        simulatePressure: false,
        isComplete: true,
      ),
    );

/// 道格拉斯-普克：只按几何距离，不理会压感。
List<ui.Offset> rdp(List<ui.Offset> pts, double eps) {
  if (pts.length < 3) return pts;
  double maxD = 0;
  int idx = 0;
  final ui.Offset a = pts.first;
  final ui.Offset b = pts.last;
  final double dx = b.dx - a.dx;
  final double dy = b.dy - a.dy;
  final double len = (dx * dx + dy * dy);
  for (int i = 1; i < pts.length - 1; i++) {
    final ui.Offset p = pts[i];
    double d;
    if (len == 0) {
      d = (p - a).distance;
    } else {
      final double t = (((p.dx - a.dx) * dx + (p.dy - a.dy) * dy) / len)
          .clamp(0.0, 1.0);
      d = (p - ui.Offset(a.dx + dx * t, a.dy + dy * t)).distance;
    }
    if (d > maxD) {
      maxD = d;
      idx = i;
    }
  }
  if (maxD <= eps) return <ui.Offset>[a, b];
  return <ui.Offset>[
    ...rdp(pts.sublist(0, idx + 1), eps).sublist(0, rdp(pts.sublist(0, idx + 1), eps).length - 1),
    ...rdp(pts.sublist(idx), eps),
  ];
}

ui.Path poly(List<ui.Offset> p) {
  final ui.Path path = ui.Path()..moveTo(p.first.dx, p.first.dy);
  for (int i = 1; i < p.length; i++) {
    path.lineTo(p[i].dx, p[i].dy);
  }
  return path;
}

ui.Paint fill() => ui.Paint()
  ..color = kInk
  ..style = ui.PaintingStyle.fill
  ..isAntiAlias = false;

ui.Paint hard(double w) => ui.Paint()
  ..color = kInk
  ..style = ui.PaintingStyle.stroke
  ..strokeWidth = w
  ..strokeCap = ui.StrokeCap.round
  ..strokeJoin = ui.StrokeJoin.miter
  ..isAntiAlias = false;

Future<Uint8List> raster(void Function(ui.Canvas) d) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas c = ui.Canvas(rec);
  c.scale(kScale);
  d(c);
  final ui.Image img = await rec.endRecording()
      .toImage((kW * kScale).round(), (240 * kScale).round());
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  return bd!.buffer.asUint8List();
}

bool on(Uint8List r, int i) => r[i * 4 + 3] > 127;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('直角损失归因：笔头 vs 参数 vs 抽稀', () async {
    const double size = 6.0;
    final StringBuffer b = StringBuffer('直角墨迹相对 miter 硬角（C）的缺失比例');
    for (final double seg in <double>[60, 30, 15]) {
      b.write('\n  段长 ' + seg.toStringAsFixed(0) + 'px（汉字短笔画）');
      for (final String label in <String>['A 默认参数', 'B 参数全关', 'D B+RDP0.15']) {
        final List<ui.Offset> zz = zigzag(60, 60, seg, 4);
        List<ui.Offset> pts = zz;
        if (label.startsWith('A')) {
          pts = <ui.Offset>[];
        }
        final List<ui.Offset> pen = label.startsWith('A')
            ? strokeOf(zz, size, smoothing: 0.45, streamline: 0.3)
            : strokeOf(
                label.startsWith('D') ? rdp(zz, 0.15) : zz,
                size,
                smoothing: 0.0,
                streamline: 0.0,
              );
        final Uint8List pa = await raster((ui.Canvas c) =>
            c.drawPath(ui.Path()..addPolygon(pen, true), fill()));
        final Uint8List pc = await raster((ui.Canvas c) =>
            c.drawPath(poly(zz), hard(size)));
        int tot = 0;
        int miss = 0;
        for (int i = 0; i < pa.length ~/ 4; i++) {
          if (on(pc, i)) {
            tot++;
            if (!on(pa, i)) miss++;
          }
        }
        b.write('\n    ' + label.padRight(14) + ' 缺 ' +
            (miss * 100 / tot).toStringAsFixed(2) + '%' +
            '   笔迹点数 ' + pen.length.toString());
      }
    }
    // ignore: avoid_print
    print(b.toString());
    expect(true, isTrue);
  });
}