import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/brush_lab.dart';
import 'package:notecraft/proto/ink_pad.dart';
import 'package:notecraft/proto/ink_pad_store.dart' as store;

Future<Uint8List> _shot(
  List<PadStroke> strokes, {
  ui.Image? grain,
  List<ui.Image?>? grains,
  int texture = 0,
  int grade = kPencilGradeHb,
}) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final Canvas canvas = Canvas(rec);
  InkPadPainter(
    multi: strokes,
    band: const <PadStroke>[],
    cur: null,
    curBand: false,
    tiltGain: 0.0,
    fibers: null,
    fiberAngle: 0.0,
    alpha: 1.0,
    taperPx: 0.0,
    compare: false,
    captionA: '',
    captionB: '',
    pencilGrade: grade,
    pencilTexture: texture,
    grains: grains,
    grain: grain,
  ).paint(canvas, const Size(320, 120));
  final ui.Image img = await rec.endRecording().toImage(320, 120);
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  img.dispose();
  return bd!.buffer.asUint8List();
}

/// 轻压为主的一条铅笔笔迹（第 2 个原始点压力 0.35，正好落在取样列上）。
List<PadStroke> _pencil() {
  final PadStroke s = PadStroke(width: 18.0, brush: 2);
  s.add(const Offset(40, 60), 0.30, 0.0);
  s.add(const Offset(120, 60), 0.35, 0.0);
  s.add(const Offset(200, 60), 0.35, 0.0);
  s.add(const Offset(280, 60), 0.85, 0.0);
  return <PadStroke>[s];
}

void main() {
  test('HB 档与旧 pencilDarkness 逐值相等，档位强度 -1..+1', () {
    for (int i = 0; i <= 40; i++) {
      final double p = i / 40.0;
      expect(pencilDarknessOf(kPencilGradeHb, p), pencilDarkness(p));
    }
    expect(kPencilGrades[kPencilGradeHb], 'HB');
    expect(pencilGradeStrength(0), -1.0);
    expect(pencilGradeStrength(kPencilGrades.length - 1), 1.0);
    expect(pencilGradeStrength(kPencilGradeHb), 0.0);
  });

  test('铅笔档位不再动不透明度：所有档位都等于旧 pencilDarkness', () {
    // 用户 m05448 要求把「B 档越软越黑」退回去：档位不再参与出墨量。
    for (int g = 0; g < kPencilGrades.length; g++) {
      for (int i = 0; i <= 20; i++) {
        final double p = i / 20.0;
        expect(pencilDarknessOf(g, p), pencilDarkness(p));
      }
    }
  });

  test('颗粒纹理已回退：任何序号都是同一张旧噪点（196..255）', () {
    const int n = 32;
    final Uint8List a = pencilGrainPixels(0, n: n);
    for (int i = 0; i < n * n; i++) {
      expect(a[i * 4 + 3], inInclusiveRange(196, 255));
    }
    for (int t = 1; t < kPencilTextureNames.length; t++) {
      expect(pencilGrainPixels(t, n: n), a);
    }
  });

  test('飞白矩阵锚在世界坐标：只有缩放、没有平移与相位', () {
    final Float64List m = continuousBristleMatrix(10.0);
    // 纤维贴图按 1:1 贴上去：横向压缩 1/14 会把噪点拉成 14px 竖条（一段段的根因）。
    expect(m[0], closeTo(1.0, 1e-9));
    expect(m[5], closeTo(1.0, 1e-12));
    expect(m[10], 1.0);
    expect(m[15], 1.0);
    expect(m[12], 0.0);
    expect(m[13], 0.0);
    expect(m[1], 0.0);
    expect(m[3], 0.0);
  });

  test('弧长平滑：σ<=0 原样返回，σ>0 抹平锯齿又不改量级', () {
    final List<double> cum = <double>[for (int i = 0; i < 20; i++) i * 2.0];
    final List<double> hw = <double>[
      for (int i = 0; i < 20; i++) i.isEven ? 6.0 : 14.0,
    ];
    expect(identical(smoothHalfWidthsByArcLength(cum, hw, 0.0), hw), isTrue);
    double jag(List<double> v) {
      double m = 0;
      for (int i = 1; i < v.length; i++) {
        m = math.max(m, (v[i] - v[i - 1]).abs());
      }
      return m;
    }

    final List<double> sm = smoothHalfWidthsByArcLength(cum, hw, 6.0);
    expect(jag(sm), lessThan(jag(hw) * 0.5));
    for (final double v in sm) {
      expect(v, inInclusiveRange(5.5, 14.5));
    }
  });

  test('halfWsOf 的 smoothPx 传 0 与不传完全一致', () {
    final PadStroke st = PadStroke(width: 18.0, brush: 4);
    for (int i = 0; i < 9; i++) {
      st.add(
        Offset(20.0 + i * 24.0, 40.0 + (i.isEven ? 0.0 : 12.0)),
        i.isEven ? 0.20 : 0.95,
        0.0,
      );
    }
    final List<double> plain = halfWsOf(st, 1.2, 6.0);
    expect(halfWsOf(st, 1.2, 6.0, smoothPx: 0.0), plain);
    // 原生点间距 ~27px，σ 必须大于 spacing/3 才会真正吃到邻居。
    final List<double> smooth = halfWsOf(st, 1.2, 6.0, smoothPx: 40.0);
    expect(smooth.length, plain.length);
    expect(smooth, isNot(plain));
  });

  test('快照新增三项可往返，老 JSON 缺键取默认值', () {
    final store.PadBrushSnapshot s = store.PadBrushSnapshot.now(
      lo: 0.1,
      hi: 0.9,
      gamma: 1.2,
      alpha: 0.7,
      taperPx: 5.0,
      tiltGain: 1.1,
      bandSmoothPx: 7.5,
      pencilGrade: 10,
      pencilTexture: 2,
    );
    final store.PadBrushSnapshot? back =
        store.PadBrushSnapshot.fromJson(jsonDecode(jsonEncode(s.toJson())));
    expect(back, isNotNull);
    expect(back!.bandSmoothPx, 7.5);
    expect(back.pencilGrade, 10);
    expect(back.pencilTexture, 2);
    expect(back.signature, s.signature);

    final Map<String, Object?> legacy = <String, Object?>{
      'lo': 0.0,
      'hi': 1.0,
      'gamma': 1.0,
      'alpha': 1.0,
      'taper': 0.0,
      'tilt': 0.0,
      'ink': 0xFF202020,
    };
    final store.PadBrushSnapshot? old =
        store.PadBrushSnapshot.fromJson(legacy);
    expect(old!.bandSmoothPx, 0.0);
    expect(old.pencilGrade, kPencilGradeHb);
    expect(old.pencilTexture, 0);
  });

  testWidgets('铅笔档位不改像素：6B 与 HB 渲染逐字节相同', (WidgetTester tester) async {
    final Uint8List hb = (await tester.runAsync<Uint8List>(
      () => _shot(_pencil(), grade: kPencilGradeHb),
    ))!;
    final Uint8List b = (await tester.runAsync<Uint8List>(
      () => _shot(_pencil(), grade: kPencilGrades.length - 1),
    ))!;
    expect(hb, b);
  });

  testWidgets('颗粒换序号像素不变，0 号仍等价于单张 grain', (WidgetTester tester) async {
    await tester.runAsync(() async {
      final ui.Image g0 = await makePencilGrainMask(0);
      final ui.Image g3 =
          await makePencilGrainMask(kPencilTextureNames.length - 1);
      final List<ui.Image?> table = <ui.Image?>[g0, null, null, g3];
      final Uint8List single = await _shot(_pencil(), grain: g0);
      final Uint8List via0 = await _shot(_pencil(), grains: table, texture: 0);
      final Uint8List via3 = await _shot(_pencil(), grains: table, texture: 3);
      expect(via0, single);
      expect(via3, single);
    });
  });
}
