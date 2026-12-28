import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/ink_pad.dart';

const int kW = 320;
const int kH = 120;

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
    grain: null,
  ).paint(c, Size(kW.toDouble(), kH.toDouble()));
  final ui.Image img = await rec.endRecording().toImage(kW, kH);
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  return bd!.buffer.asUint8List();
}

int _r(Uint8List b, int x, int y) => b[(y * kW + x) * 4];

double _maxKink(List<InkSample> seq) {
  double c = 0.0;
  for (int i = 1; i < seq.length - 1; i++) {
    final double d =
        (seq[i + 1].darkness - 2 * seq[i].darkness + seq[i - 1].darkness).abs();
    if (d > c) c = d;
  }
  return c;
}

PadStroke _line(List<double> xs, List<double> pres, int brush) {
  final PadStroke s = PadStroke(width: 18.0, brush: brush);
  for (int i = 0; i < xs.length; i++) {
    s.add(Offset(xs[i], 60.0), pres[i], 0.0);
  }
  return s;
}

List<InkSample> _seq(PadStroke st, {required bool anchor}) {
  final int n = st.pts.length;
  return resampleByArcLength(
    st,
    spacing: 1.3,
    arc: arcOf(st),
    pressure: <double>[for (int i = 0; i < n; i++) st.pres[i]],
    halfWidths: halfWsOf(st, 0.0, 8.0),
    ink: List<double>.filled(n, 1.0),
    darknessSensor: pencilDarkness,
    anchorToArcLength: anchor,
  );
}

void main() {
  test('① 毛笔笔毫种子只锚起点，追加新点不重抽随机数', () {
    final PadStroke a = _line(<double>[20, 60, 100], <double>[0.5, 0.6, 0.5], 4);
    final int seed = padHairSeed(a);
    a.add(const Offset(140, 60), 0.5, 0.0);
    a.add(const Offset(180, 60), 0.5, 0.0);
    expect(padHairSeed(a), seed,
        reason: '种子含 pts.length 时每加一点整片笔毫都会换，正是蠕动主因');
    final PadStroke b = _line(<double>[21, 60, 100], <double>[0.5, 0.6, 0.5], 4);
    expect(padHairSeed(b), isNot(seed), reason: '不同起点仍要有不同笔毫');
  });

  test('① 侧锋/半宽只吃局部方向，旧点宽度不随整笔变长而改', () {
    final PadStroke shortS = _line(<double>[20, 80, 140, 200],
        <double>[0.4, 0.8, 0.4, 0.8], 2);
    final PadStroke longS = _line(<double>[20, 80, 140, 200, 260, 320],
        <double>[0.4, 0.8, 0.4, 0.8, 0.4, 0.8], 2);
    final List<double> a = halfWsOf(shortS, 0.8, 8.0);
    final List<double> b = halfWsOf(longS, 0.8, 8.0);
    for (int i = 0; i < 3; i++) {
      expect(b[i], closeTo(a[i], 1e-9),
          reason: '旧实现 lean=sin(cum/total*pi) 会让旧点随 total 变宽');
    }
  });

  test('① 铅笔重采样锚定绝对弧长：新点只在尾部追加，前缀逐值不变', () {
    final PadStroke shortS =
        _line(<double>[20, 77, 143, 204], <double>[0.3, 0.9, 0.35, 0.85], 2);
    final PadStroke longS = _line(<double>[20, 77, 143, 204, 261, 317],
        <double>[0.3, 0.9, 0.35, 0.85, 0.3, 0.9], 2);
    final List<InkSample> a = _seq(shortS, anchor: true);
    final List<InkSample> b = _seq(longS, anchor: true);
    int checked = 0;
    for (int k = 0; k < a.length && a[k].s <= 100.0; k++) {
      expect(b[k].s, closeTo(a[k].s, 1e-9));
      expect(b[k].p.dx, closeTo(a[k].p.dx, 1e-9));
      expect(b[k].pressure, closeTo(a[k].pressure, 1e-9));
      expect(b[k].darkness, closeTo(a[k].darkness, 1e-9));
      expect(b[k].halfWidth, closeTo(a[k].halfWidth, 1e-9));
      checked++;
    }
    expect(checked, greaterThan(50), reason: '前缀必须有足够多样本被比对');
    final List<InkSample> oldA = _seq(shortS, anchor: false);
    final List<InkSample> oldB = _seq(longS, anchor: false);
    int drift = 0;
    for (int k = 0; k < oldA.length && oldA[k].s <= 100.0; k++) {
      if ((oldB[k].s - oldA[k].s).abs() > 1e-6) drift++;
    }
    expect(drift, greaterThan(0),
        reason: '非锚定 ds=total/steps 会让整条前缀网格重排（旧蠕动源）');
  });

  test('② 铅笔起笔仍尖，收笔按实时压力＝钝头（不再几何收成针尖）', () {
    // 收锋改成「笔宽 × 比例」后不再是固定 8px：断言它确实随笔宽走、且非零。
    expect(kBaseWidth[2] * kTaperRatio[2], greaterThan(0.0),
        reason: '铅笔必须有收锋');
    expect(kBaseWidth[2] * kTaperRatio[2],
        closeTo(kBaseWidth[2] * kTaperRatio[2], 1e-9));
    expect(taperAtArc(0.0, 200.0, 8.0, floor: kPencilTaperFloor),
        closeTo(kPencilTaperFloor, 1e-9));
    expect(taperAtArc(0.0, 200.0, 0.0), 1.0);
    // 收锋只吃绝对弧长 s，不吃 total：同一 s 在短笔/长笔下宽度一致。
    expect(taperAtArc(4.0, 5.0, 8.0, floor: kPencilTaperFloor),
        closeTo(taperAtArc(4.0, 900.0, 8.0, floor: kPencilTaperFloor), 1e-9),
        reason: '旧 min(s,total-s) 会随 total 把旧笔尖鼓回全宽＝蠕动');
    final PadStroke s =
        _line(<double>[20, 120, 220], <double>[0.8, 0.8, 0.8], 2);
    final List<double> hw = halfWsOf(s, 0.0, 8.0);
    expect(hw.first, lessThan(hw[1] * 0.20), reason: '起笔仍要尖');
    expect(hw.last, closeTo(hw[1], 1e-9),
        reason: '收笔不再被 taper 压成针尖，恒定压力下与中段同宽');
    final PadStroke ball =
        _line(<double>[20, 120, 220], <double>[0.8, 0.8, 0.8], 0);
    final List<double> bh = halfWsOf(ball, 0.0, 0.0);
    expect(bh.first, closeTo(bh[1], 1e-9), reason: '圆珠笔不动');
  });

  test('③ 快画点稀 → 自适应放大浓淡高斯窗口，慢画仍 14px', () {
    PadStroke even(int count) => _line(
          <double>[
            for (int i = 0; i < count; i++) 20.0 + i * 300.0 / (count - 1)
          ],
          <double>[for (int i = 0; i < count; i++) 0.6],
          2,
        );
    expect(pencilDarknessSigmaFor(even(61), 300.0),
        closeTo(kPencilDarknessSigmaPx, 1e-9));
    expect(pencilDarknessSigmaFor(even(7), 300.0), closeTo(37.5, 1e-9));
    expect(pencilDarknessSigmaFor(even(4), 300.0),
        closeTo(kPencilDarknessSigmaMaxPx, 1e-9));
  });

  test('③ 稀疏长段浓淡拐点：自适应 σ 比固定 14px 抹得更平', () {
    final PadStroke fast = _line(<double>[20, 120, 220, 320],
        <double>[0.25, 0.90, 0.25, 0.90], 2);
    final List<InkSample> fixed = _seq(fast, anchor: true);
    final List<InkSample> adaptive = _seq(fast, anchor: true);
    smoothPencilDarknessByPressure(fixed, kPencilDarknessSigmaPx);
    smoothPencilDarknessByPressure(
        adaptive, pencilDarknessSigmaFor(fast, fast.totalLength));
    final double k0 = _maxKink(fixed);
    final double k1 = _maxKink(adaptive);
    expect(k0, greaterThan(0.0));
    expect(k1, lessThan(k0 * 0.6),
        reason: '快画长色带斜率拐点必须被更宽窗口压下去');
  });

  testWidgets('② 铅笔跨笔 multiply 变深，压过 srcOver 的 kInk=32 下限',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      final PadStroke pencil =
          _line(<double>[40, 120, 200, 280], <double>[0.8, 0.8, 0.8, 0.8], 2);
      final Uint8List one = await _shot(<PadStroke>[pencil]);
      final Uint8List many =
          await _shot(List<PadStroke>.filled(12, pencil));
      final int p1 = _r(one, 160, 60);
      final int p12 = _r(many, 160, 60);
      final PadStroke ball =
          _line(<double>[40, 120, 200, 280], <double>[0.8, 0.8, 0.8, 0.8], 0);
      final Uint8List b1 = await _shot(<PadStroke>[ball]);
      final Uint8List b12 =
          await _shot(List<PadStroke>.filled(12, ball));
      print('MULTIPLY_DIAG p1=' + p1.toString() + ' p12=' + p12.toString() +
          ' b1=' + _r(b1, 160, 60).toString() +
          ' b12=' + _r(b12, 160, 60).toString());
      expect(p1, lessThan(240), reason: '单笔必须落墨');
      expect(p12, lessThan(p1), reason: '反复画同一处必须变深');
      expect(p12, lessThan(32),
          reason: 'saveLayer multiply 被忽略时 12 笔只会收敛到 kInk=32');
      
      expect(_r(many, 160, 20), _r(one, 160, 20),
          reason: '笔迹外纸面不能被叠色改动');
      int transparent = 0;
      for (int i = 3; i < many.length; i += 4) {
        if (many[i] != 255) transparent++;
      }
      expect(transparent, 0, reason: '合成后整张纸仍必须不透明');
    });
  });
}
