import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/ink_pad.dart';

const int kW = 320;
const int kH = 120;
const List<int> kPaperRgba = <int>[250, 248, 243, 255];

Future<Uint8List> _shot(List<PadStroke> strokes, {ui.Image? grain}) async {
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
    grain: grain,
  ).paint(c, Size(kW.toDouble(), kH.toDouble()));
  final ui.Image img = await rec.endRecording().toImage(kW, kH);
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  return bd!.buffer.asUint8List();
}

List<int> _px(Uint8List b, int x, int y) {
  final int i = (y * kW + x) * 4;
  return <int>[b[i], b[i + 1], b[i + 2], b[i + 3]];
}

PadStroke _line(int brush) {
  final PadStroke s = PadStroke(width: 18.0, brush: brush);
  for (final double x in <double>[40, 100, 160, 220, 280]) {
    s.add(Offset(x, 60), 0.8, 0.0);
  }
  return s;
}

/// 复刻 _compositeStroke 里钢笔 3 的 widthSensor：把 nib 角度投影成半宽。
List<InkSample> _penSeq(PadStroke st, {required bool anchor}) {
  final int n = st.pts.length;
  const double spacing = 1.5;
  final double total = st.totalLength;
  return resampleByArcLength(
    st,
    spacing: spacing,
    arc: arcOf(st),
    pressure: <double>[for (int i = 0; i < n; i++) st.pres[i]],
    halfWidths: halfWsOf(st, 0.0, (kBaseWidth[3] * kTaperRatio[3])),
    ink: List<double>.filled(n, 1.0),
    darknessSensor: (double _) => 1.0,
    widthSensor: (InkSample q) => st.width *
        0.5 *
        brushWidthFactor(3, q.pressure, q.angle) *
        taperAtArc(q.s, total, (kBaseWidth[3] * kTaperRatio[3])),
    anchorToArcLength: anchor,
  );
}

PadStroke _penStroke(List<Offset> pts) {
  final PadStroke s = PadStroke(width: 18.0, brush: 3);
  for (int i = 0; i < pts.length; i++) {
    s.add(pts[i], 0.35 + 0.05 * (i % 5), 0.0);
  }
  return s;
}

/// 只记关心的 Canvas 原语，其余转发给真实 Canvas。
class _OpCanvas implements ui.Canvas {
  _OpCanvas(this._inner);

  final ui.Canvas _inner;
  final List<String> ops = <String>[];
  int layerDepth = 0;
  int clearInLayer = 0;

  late final Map<Symbol, Function> _forward = <Symbol, Function>{
    #restoreToCount: _inner.restoreToCount,
    #getSaveCount: _inner.getSaveCount,
    #translate: _inner.translate,
    #scale: _inner.scale,
    #rotate: _inner.rotate,
    #skew: _inner.skew,
    #transform: _inner.transform,
    #getTransform: _inner.getTransform,
    #clipRRect: _inner.clipRRect,
    #clipRSuperellipse: _inner.clipRSuperellipse,
    #clipPath: _inner.clipPath,
    #getLocalClipBounds: _inner.getLocalClipBounds,
    #getDestinationClipBounds: _inner.getDestinationClipBounds,
    #drawLine: _inner.drawLine,
    #drawPaint: _inner.drawPaint,
    #drawRect: _inner.drawRect,
    #drawRRect: _inner.drawRRect,
    #drawDRRect: _inner.drawDRRect,
    #drawRSuperellipse: _inner.drawRSuperellipse,
    #drawOval: _inner.drawOval,
    #drawCircle: _inner.drawCircle,
    #drawArc: _inner.drawArc,
    #drawPath: _inner.drawPath,
    #drawImage: _inner.drawImage,
    #drawImageRect: _inner.drawImageRect,
    #drawImageNine: _inner.drawImageNine,
    #drawPicture: _inner.drawPicture,
    #drawParagraph: _inner.drawParagraph,
    #drawPoints: _inner.drawPoints,
    #drawRawPoints: _inner.drawRawPoints,
    #drawAtlas: _inner.drawAtlas,
    #drawRawAtlas: _inner.drawRawAtlas,
    #drawShadow: _inner.drawShadow,
    #clipRect: _inner.clipRect,
    #drawColor: _inner.drawColor,
    #save: _inner.save,
    #restore: _inner.restore,
    #saveLayer: _inner.saveLayer,
    #drawVertices: _inner.drawVertices,
  };

  @override
  dynamic noSuchMethod(Invocation i) {
    final Symbol m = i.memberName;
    if (m == #saveLayer) {
      layerDepth++;
      ops.add('saveLayer');
    } else if (m == #restore) {
      if (layerDepth > 0) layerDepth--;
      ops.add('restore');
    } else if (m == #drawCircle) {
      final ui.Paint p = i.positionalArguments[2] as ui.Paint;
      if (p.blendMode == BlendMode.clear && layerDepth > 0) clearInLayer++;
      ops.add('drawCircle');
    } else if (m == #clipRect) {
      ops.add('clipRect');
    } else if (m == #clipPath) {
      ops.add('clipPath');
    }
    final Function? fn = _forward[m];
    if (fn == null) return super.noSuchMethod(i);
    return Function.apply(fn, i.positionalArguments, i.namedArguments);
  }
}

_OpCanvas _record(PadStroke st) {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final _OpCanvas spy = _OpCanvas(Canvas(rec));
  InkPadPainter(
    multi: <PadStroke>[st],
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
  ).paint(spy, Size(kW.toDouble(), kH.toDouble()));
  rec.endRecording();
  return spy;
}

void main() {
  test('① 五支笔全部锚定绝对弧长：前缀网格不随 total 重排', () {
    for (final int brush in <int>[0, 1, 2, 3, 4]) {
      expect(padAnchorsToArcLength(brush), isTrue,
          reason: 'ds=total/steps 会让整条前缀的顶点法线随笔画变长一起抖');
    }
  });

  test('① 钢笔追加新点：锚定后前缀位置/角度/半宽逐值不变', () {
    const List<Offset> shared = <Offset>[
      Offset(20, 60),
      Offset(60, 44),
      Offset(100, 76),
      Offset(140, 46),
      Offset(180, 74),
      Offset(220, 50),
    ];
    final List<Offset> extended = <Offset>[
      ...shared,
      const Offset(260, 78),
      const Offset(300, 48),
      const Offset(340, 72),
    ];
    final PadStroke shortS = _penStroke(shared);
    final PadStroke longS = _penStroke(extended);
    const int prefix = 140;

    final List<InkSample> a = _penSeq(shortS, anchor: true);
    final List<InkSample> b = _penSeq(longS, anchor: true);
    expect(a.length, greaterThan(prefix + 2));
    expect(b.length, greaterThan(prefix + 2));
    for (int k = 0; k < prefix; k++) {
      expect(b[k].s, closeTo(a[k].s, 1e-9));
      expect(b[k].p.dx, closeTo(a[k].p.dx, 1e-9),
          reason: '锚定后同一弧长处必须是同一个屏幕点');
      expect(b[k].p.dy, closeTo(a[k].p.dy, 1e-9));
      expect(b[k].angle, closeTo(a[k].angle, 1e-9));
      expect(b[k].halfWidth, closeTo(a[k].halfWidth, 1e-9),
          reason: '钢笔 nib 宽度由角度投影，旧点不能随整笔变长而抖');
    }

    final List<InkSample> ua = _penSeq(shortS, anchor: false);
    final List<InkSample> ub = _penSeq(longS, anchor: false);
    double maxShift = 0.0;
    for (int k = 0; k < prefix; k++) {
      final double d = (ub[k].p - ua[k].p).distance;
      if (d > maxShift) maxShift = d;
    }
    expect(maxShift, greaterThan(1e-6),
        reason: '对照组：旧 ds=total/steps 时前缀网格确实会整体重排');
  });

  test('② 毛笔笔毫尾距按绝对弧长固定，不随整笔变长而拖远', () {
    final List<double> shortCum =
        <double>[for (int i = 0; i <= 50; i++) i * 2.0];
    final List<double> longCum =
        <double>[for (int i = 0; i <= 200; i++) i * 2.0];
    const double tail = 12.0;
    final int a = padHairStopCount(shortCum, tail);
    final int b = padHairStopCount(longCum, tail);
    expect(a, 45);
    expect(b, 195);
    expect(b, greaterThan(a), reason: '笔尖前伸，笔毫必须实时跟上而不是固定比例');
    expect(shortCum.last - shortCum[a - 1], closeTo(tail, 1e-9));
    expect(longCum.last - longCum[b - 1], closeTo(tail, 1e-9),
        reason: '旧实现用 pts.length 百分比，尾距会随 total 线性增长');
    expect(padHairStopCount(shortCum, 0.0), shortCum.length);
    expect(padHairStopCount(<double>[0.0], 30.0), 1);
    expect(padHairStopCount(<double>[], 30.0), 0);
  });

  test('③ 铅笔遮罩只走层内 clear；其它笔仍走层外 clip', () {
    final PadStroke pencil = _line(2)
      ..erased.add(const PadEraseBlot(Offset(160, 60), 9.0))
      ..erased.add(const PadEraseBlot(Offset(170, 60), 9.0));
    final _OpCanvas p = _record(pencil);
    expect(p.clearInLayer, 2,
        reason: 'BlendMode.clear 必须在 saveLayer(multiply) 层内，只擦本层 alpha');
    expect(p.ops.where((String o) => o == 'clipRect').length, 1,
        reason: '只有整页 clipRect，铅笔不再叠 _strokeBox 层外 clip');
    expect(p.ops.where((String o) => o == 'clipPath').length, 0);

    final PadStroke ball = _line(0)
      ..erased.add(const PadEraseBlot(Offset(160, 60), 9.0));
    final _OpCanvas q = _record(ball);
    expect(q.clearInLayer, 0);
    expect(q.ops.where((String o) => o == 'clipRect').length, 2);
    expect(q.ops.where((String o) => o == 'clipPath').length, 1,
        reason: '圆珠笔的层外 evenOdd 遮罩不能被本次修复改坏');
  });

  testWidgets('③ 铅笔擦除像素：真 grain 下圆内是纸、圆外仍是墨，重叠不 XOR',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      final ui.Image grain = await makeGrainMask();
      final Uint8List plain = await _shot(<PadStroke>[_line(2)], grain: grain);
      expect(_px(plain, 160, 60), isNot(equals(kPaperRgba)),
          reason: '未擦前这一笔确实有墨');

      final PadStroke one = _line(2)
        ..erased.add(const PadEraseBlot(Offset(160, 60), 9.0));
      final Uint8List cut = await _shot(<PadStroke>[one], grain: grain);
      expect(_px(cut, 160, 60), equals(kPaperRgba),
          reason: '擦除圆内必须露出纸，不能因 multiply 层留残影');
      expect(_px(cut, 100, 60), isNot(equals(kPaperRgba)),
          reason: '圆外的同一笔必须还在');

      final PadStroke two = _line(2)
        ..erased.add(const PadEraseBlot(Offset(160, 60), 9.0))
        ..erased.add(const PadEraseBlot(Offset(170, 60), 9.0));
      final Uint8List both = await _shot(<PadStroke>[two], grain: grain);
      expect(_px(both, 165, 60), equals(kPaperRgba),
          reason: '两圆交叠处仍是纸，不能被 evenOdd XOR 抵消');
      expect(_px(both, 100, 60), isNot(equals(kPaperRgba)));

      final PadStroke ball = _line(0)
        ..erased.add(const PadEraseBlot(Offset(160, 60), 9.0));
      final Uint8List ballCut = await _shot(<PadStroke>[ball], grain: grain);
      expect(_px(ballCut, 160, 60), equals(kPaperRgba),
          reason: '圆珠笔仍走层外 clip，像素不能退化');
      expect(_px(ballCut, 100, 60), isNot(equals(kPaperRgba)));
    });
  });

  test('①② B 区追加新点：五支笔旧点宽度/方向逐值不变，笔尖按压力且不再针尖', () {
    const List<Offset> base = <Offset>[
      Offset(20, 60),
      Offset(60, 74),
      Offset(100, 52),
      Offset(140, 78),
      Offset(180, 56),
    ];
    PadStroke make(int brush) {
      final PadStroke s = PadStroke(width: 18.0, brush: brush);
      for (int i = 0; i < base.length; i++) {
        s.add(base[i], 0.35 + 0.09 * (i % 5), 0.0);
      }
      return s..add(const Offset(220, 70), 0.85, 0.0);
    }
    for (final int brush in <int>[0, 1, 2, 3, 4]) {
      final PadStroke st = make(brush);
      final List<double> w0 = halfWsOf(st, 1.2, (kBaseWidth[brush] * kTaperRatio[brush]));
      final List<double> a0 = <double>[
        for (int i = 0; i < st.pts.length; i++) strokeAngleAt(st, i),
      ];
      st.add(const Offset(260, 64), 0.85, 0.0);
      final List<double> w1 = halfWsOf(st, 1.2, (kBaseWidth[brush] * kTaperRatio[brush]));
      for (int i = 0; i < w0.length; i++) {
        expect(w1[i], closeTo(w0[i], 1e-9),
            reason: 'brush=$brush 旧点 $i 宽度随追加新点改变＝蠕动');
        expect(strokeAngleAt(st, i), closeTo(a0[i], 1e-9),
            reason: 'brush=$brush 旧点 $i 方向被未来点改写');
      }
    }
    // 收笔端不再被几何 taper 压成针尖：与关闭 taper 时同宽。
    for (final int brush in <int>[2, 4]) {
      final PadStroke st = make(brush);
      expect(halfWsOf(st, 1.2, (kBaseWidth[brush] * kTaperRatio[brush])).last,
          closeTo(halfWsOf(st, 1.2, 0.0).last, 1e-9),
          reason: 'brush=$brush 收笔端不得被 taper 压成针尖');
    }
    // 软头笔：末点压力直接进宽度，重按明显粗于轻按（按压力实时显示）。
    double tip(double press) {
      final PadStroke s = PadStroke(width: 18.0, brush: 1)
        ..add(const Offset(20, 60), 0.6, 0.0)
        ..add(const Offset(120, 60), 0.6, 0.0)
        ..add(const Offset(220, 60), press, 0.0);
      return halfWsOf(s, 1.2, (kBaseWidth[1] * kTaperRatio[1])).last;
    }
    // 最小出墨（inkFloor）给轻压留了底线，所以重压/轻压的比例不再是 5 倍。
    // 软头笔 floor=0.30：轻压 0.10 时宽度约 30%+，重压 0.95 时接近 100%。
    // 断言改成「重压明显粗于轻压」，不再要求固定倍数。
    expect(tip(0.95), greaterThan(tip(0.10) * 1.8),
        reason: '笔尖必须按实时压力显示，不能恒为针尖');
  });
}
