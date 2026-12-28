import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/ink_pad.dart';

const int kW = 320;
const int kH = 120;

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

int _r(Uint8List b, int x, int y) => b[(y * kW + x) * 4];

PadStroke _pencil() => PadStroke(width: 18.0, brush: 2)
  ..add(const Offset(40, 60), 0.30, 0)
  ..add(const Offset(120, 60), 0.90, 0)
  ..add(const Offset(200, 60), 0.35, 0)
  ..add(const Offset(280, 60), 0.85, 0);

PadStroke _ballpoint() => PadStroke(width: 18.0, brush: 0)
  ..add(const Offset(40, 60), 0.30, 0)
  ..add(const Offset(120, 60), 0.90, 0)
  ..add(const Offset(200, 60), 0.35, 0)
  ..add(const Offset(280, 60), 0.85, 0);

double _maxKink(List<InkSample> seq) {
  double c = 0.0;
  for (int i = 1; i < seq.length - 1; i++) {
    final double d =
        (seq[i + 1].darkness - 2 * seq[i].darkness + seq[i - 1].darkness).abs();
    if (d > c) c = d;
  }
  return c;
}

List<InkSample> _kinkedSeq() {
  final List<InkSample> seq = <InkSample>[];
  for (int k = 0; k <= 200; k++) {
    final double x = k.toDouble();
    // 分段线性压力在 k=100 处斜率从 +0.006 翻到 -0.006：
    // 正是旧路径「先 pow(press,1.15) 再事后平滑浓淡」留下的一段段缓坡拐点。
    final double press = k < 100 ? 0.30 + 0.006 * k : 0.90 - 0.006 * (k - 100);
    seq.add(InkSample(Offset(x, 60), x, press, 9.0, pencilDarkness(press), 1.0));
  }
  return seq;
}

void main() {
  test('橡皮开关：遮罩模式只挂遮罩，整笔模式删掉全部命中的笔迹', () {
    List<PadStroke> build() => <PadStroke>[
      _pencil(),
      _pencil(),
      PadStroke(width: 18.0, brush: 2)
        ..add(const Offset(40, 110), 0.6, 0)
        ..add(const Offset(280, 110), 0.6, 0),
    ];

    final List<PadStroke> masked = build();
    padApplyErase(masked, const Offset(160, 60), 9.0, mask: true);
    expect(masked.length, 3, reason: '遮罩模式不改变列表长度');
    expect(masked[0].erased.length, 1);
    expect(masked[1].erased.length, 1, reason: '倒序遍历，重叠的笔都要挂上');
    expect(masked[2].erased.length, 0, reason: '没被擦到的笔迹不受影响');

    final List<PadStroke> whole = build();
    padApplyErase(whole, const Offset(160, 60), 9.0, mask: false);
    expect(whole.length, 1, reason: '整笔模式删掉两条命中的笔');
    expect(whole.single.pts.first.dy, 110);
    expect(whole.single.erased, isEmpty);
  });

  test('铅笔浓淡：先平滑压力再过非线性曲线，拐点峰值塌下去', () {
    final List<InkSample> before = _kinkedSeq();
    final List<InkSample> after = _kinkedSeq();
    final double k0 = _maxKink(before);
    smoothPencilDarknessByPressure(after, kPencilDarknessSigmaPx);
    final double k1 = _maxKink(after);
    expect(k0, greaterThan(0.001), reason: '构造的压力折线确实有拐点');
    expect(k1, lessThan(k0 * 0.5),
        reason: '先平滑压力再算浓淡，单点曲率峰值必须显著低于旧路径');
    for (int k = 0; k < after.length; k++) {
      expect(after[k].pressure, before[k].pressure,
          reason: '只改绘制期临时样本的 darkness，不回写压力');
      expect(after[k].darkness, greaterThanOrEqualTo(0.28 - 1e-9));
      expect(after[k].darkness, lessThanOrEqualTo(1.0 + 1e-9));
    }
  });

  testWidgets('铅笔纹理：层内 dstIn 啃出麻点，纸不擦穿，其它笔不受影响',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      final ui.Image grain = await makeGrainMask();
      final Uint8List plain = await _shot(<PadStroke>[_pencil()]);
      final Uint8List textured =
          await _shot(<PadStroke>[_pencil()], grain: grain);

      int lighter = 0;
      int darker = 0;
      for (int y = 46; y <= 74; y++) {
        for (int x = 30; x <= 290; x++) {
          final int d = _r(textured, x, y) - _r(plain, x, y);
          if (d > 2) lighter++;
          if (d < -2) darker++;
        }
      }
      expect(lighter, greaterThan(100),
          reason: '贴图必须在笔迹内部啃出可见的细颗粒，而不是均匀的灰雾');
      expect(darker, 0, reason: 'dstIn 只会减淡墨，不会加深');

      int changedOutside = 0;
      for (int y = 0; y < 40; y++) {
        for (int x = 0; x < kW; x++) {
          if (_r(textured, x, y) != _r(plain, x, y)) changedOutside++;
        }
      }
      expect(changedOutside, 0, reason: '笔迹外的纸面必须逐像素不变');

      int transparent = 0;
      for (int i = 3; i < textured.length; i += 4) {
        if (textured[i] != 255) transparent++;
      }
      expect(transparent, 0, reason: '层内 dstIn 不能连纸一起擦掉');

      final Uint8List b0 = await _shot(<PadStroke>[_ballpoint()]);
      final Uint8List b1 =
          await _shot(<PadStroke>[_ballpoint()], grain: grain);
      int diff = 0;
      for (int i = 0; i < b0.length; i++) {
        if (b0[i] != b1[i]) diff++;
      }
      expect(diff, 0, reason: '纹理只对铅笔生效，圆珠笔逐字节不变');
    });
  });
}
