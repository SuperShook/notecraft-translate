import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/ink_pad.dart';

const int kW = 300;
const int kH = 200;

Future<Uint8List> _shot(List<PadStroke> strokes) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final Canvas c = Canvas(rec);
  InkPadPainter(
    multi: strokes,
    band: <PadStroke>[],
    cur: null,
    curBand: false,
    tiltGain: 0.0,
    fibers: null,
    fiberAngle: 0.0,
    compare: false,
    alpha: 1.0,
    taperPx: 0.0,
    captionA: '',
    captionB: '',
  ).paint(c, const Size(300, 200));
  final ui.Image img = await rec.endRecording().toImage(kW, kH);
  final ByteData? bd =
      await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  return bd!.buffer.asUint8List();
}

List<int> _px(Uint8List b, int x, int y) {
  final int i = (y * kW + x) * 4;
  return <int>[b[i], b[i + 1], b[i + 2], b[i + 3]];
}

PadStroke _line({double y = 100, int brush = 0}) {
  return PadStroke(width: 12.0, brush: brush)
    ..add(Offset(40, y), 0.8, 0)
    ..add(Offset(150, y), 0.8, 0)
    ..add(Offset(260, y), 0.8, 0);
}

bool _isPaper(List<int> p) => p[0] > 235 && p[1] > 230 && p[2] > 225;
bool _isInk(List<int> p) => p[0] < 100 && p[1] < 100 && p[2] < 100;

void main() {
  testWidgets('遮罩橡皮只擦被擦到的那一段，不再整笔删',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      final PadStroke plain = _line();
      final ui.PictureRecorder r0 = ui.PictureRecorder();
      InkPadPainter(
        multi: <PadStroke>[plain],
        band: <PadStroke>[],
        cur: null,
        curBand: false,
        tiltGain: 0,
        fibers: null,
        fiberAngle: 0,
        compare: false,
        alpha: 1.0,
        taperPx: 0.0,
        captionA: '',
        captionB: '',
      ).paint(Canvas(r0), const Size(300, 200));
      final ui.Image i0 = await r0.endRecording().toImage(kW, kH);
      final ByteData? d0 =
          await i0.toByteData(format: ui.ImageByteFormat.rawRgba);
      final Uint8List base = d0!.buffer.asUint8List();
      expect(_isInk(_px(base, 100, 100)), isTrue, reason: 'baseline ink');

      final PadStroke masked = _line()
        ..erased.add(const PadEraseBlot(Offset(100, 100), 12.0));
      final Uint8List after = await _shot(<PadStroke>[masked]);
      expect(_isPaper(_px(after, 100, 100)), isTrue,
          reason: '擦除圆内应该露出纸');
      expect(_isInk(_px(after, 220, 100)), isTrue,
          reason: '圆外的同一笔必须还在（逐笔删会整条消失）');
    });
  });

  testWidgets('两个重叠遮罩不能被 evenOdd XOR 抵消',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      final PadStroke s = _line()
        ..erased.add(const PadEraseBlot(Offset(100, 100), 12.0))
        ..erased.add(const PadEraseBlot(Offset(110, 100), 12.0));
      final Uint8List b = await _shot(<PadStroke>[s]);
      expect(_isPaper(_px(b, 105, 100)), isTrue,
          reason: '两圆交叠处仍应是擦掉的');
      expect(_isInk(_px(b, 220, 100)), isTrue);
    });
  });

  testWidgets('遮罩只属于当时的笔迹，后写的笔不受影响',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      final PadStroke old = _line()
        ..erased.add(const PadEraseBlot(Offset(100, 100), 12.0));
      final PadStroke fresh = _line(y: 140);
      final Uint8List b = await _shot(<PadStroke>[old, fresh]);
      expect(_isPaper(_px(b, 100, 100)), isTrue);
      expect(_isInk(_px(b, 100, 140)), isTrue,
          reason: '之后新写的笔迹不带遮罩');
    });
  });

  test('擦除命中判据覆盖原始点之间的空隙', () {
    final PadStroke s = _line();
    expect(padStrokeTouchesBlot(s, const Offset(90, 100), 9.0), isTrue);
    expect(padStrokeTouchesBlot(s, const Offset(90, 180), 9.0), isFalse);
  });

  test('铅笔噪点连续：不再有阶跃色块', () {
    double maxJump = 0.0;
    double lo = 2.0;
    double hi = -1.0;
    for (int k = 0; k < 8000; k++) {
      final double s = k * 0.025;
      final double g = arcGrain(s, 0);
      lo = g < lo ? g : lo;
      hi = g > hi ? g : hi;
      final double jump = (arcGrain(s + 0.025, 0) - g).abs();
      if (jump > maxJump) maxJump = jump;
    }
    expect(lo, greaterThanOrEqualTo(0.90 - 1e-9));
    expect(hi, lessThanOrEqualTo(1.0 + 1e-9));
    expect(maxJump, lessThan(0.01),
        reason: '0.025px 步进的 alpha 跳变必须远小于旧版 26% 阶跃');
  });

  test('浓淡弧长平滑降低折线拐点的曲率', () {
    final List<InkSample> seq = <InkSample>[];
    for (int k = 0; k <= 200; k++) {
      final double x = k.toDouble();
      final double dark = k < 100 ? 0.3 + 0.007 * k : 1.0 - 0.007 * (k - 100);
      seq.add(InkSample(Offset(x, 100), x, 0.5, 1.5, dark, 1.0));
    }
    // 拐点强度看「单点最大斜率突变」：折线在 k=100 有一个 0.014 的尖峰，
    // 高斯卷积把它摊成几十个像素的缓坡，总和会变大但峰值必须塌下去。
    double curvature(List<InkSample> v) {
      double c = 0.0;
      for (int i = 1; i < v.length - 1; i++) {
        final double d =
            (v[i + 1].darkness - 2 * v[i].darkness + v[i - 1].darkness).abs();
        if (d > c) c = d;
      }
      return c;
    }
    final double before = curvature(seq);
    smoothDarknessByArcLength(seq, kPencilDarknessSigmaPx);
    final double after = curvature(seq);
    expect(after, lessThan(before * 0.5),
        reason: '高斯平滑必须显著削掉分段线性的斜率拐点');
  });
}
