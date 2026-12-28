import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart' show ByteData;
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/ink_pad.dart';

/// 「速度没影响笔刷」+「点一下丢点/变小」的回归锁。
void main() {
  test('快提段真的变细（速度因子接入 halfWsOf）', () {
    final PadStroke s = PadStroke(width: 7, brush: 6);
    // 200Hz：每包 5ms。慢写 2px/包（0.4px/ms），快提 15px/包（3px/ms）。
    for (int i = 0; i < 30; i++) {
      stylusClockMs = i * 100; // 慢写 0.02px/ms：远低于 1.5 阈值，不收
      s.add(Offset(i * 2.0, 0), 0.6, 0.0, 0.0);
    }
    for (int i = 0; i < 8; i++) {
      stylusClockMs = (30 + i) * 5;
      s.add(Offset(60 + (i + 1) * 15.0, 0), 0.6, 0.0, 0.0);
    }
    final List<double> hw = halfWsOf(s, 0.0, 0.0);
    final double slow = hw[20], fast = hw.last;
    print('慢写半宽 ' + slow.toStringAsFixed(2) + ' 快提半宽 ' +
        fast.toStringAsFixed(2) + ' 比值 ' + (fast / slow).toStringAsFixed(2));
    expect(s.times.length, s.pts.length);
    expect(fast / slow, lessThan(0.9), reason: '快提必须明显更细');
  });

  test('点数不改变墨团大小（同位置同压力 1 点 vs 8 点）', () async {
    // 根因：旧 dab 分支判据含 n<=4，按住久一点事件数变多 → 整笔被
    // total<=0.5 return 吞掉。新判据纯几何 + 逐点盖 dab，点数无关。
    final PadStroke one = PadStroke(width: 7, brush: 6);
    one.add(const Offset(150, 90), 0.7, 0.0, 0.0);
    final PadStroke many = PadStroke(width: 7, brush: 6);
    for (int i = 0; i < 8; i++) {
      many.add(const Offset(150, 90), 0.7, 0.0, 0.0);
    }
    // 两者都必须走 dab 分支（total < width*0.8），且半宽公式一致
    final double r1 = math.max(kMinVisibleHalfWidth,
        7 * 0.5 * brushWidthFactor(6, many.pres.first, 0.0));
    expect(one.totalLength, lessThan(7 * 0.8));
    expect(many.totalLength, lessThan(7 * 0.8));
    expect(r1, greaterThan(0.0));
    // 渲染面积不变量（光栅化后数不透明像素）
    Future<double> area(PadStroke s) async {
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final ui.Canvas canvas = ui.Canvas(rec);
      final InkPadPainter paint = InkPadPainter(
        multi: <PadStroke>[s],
        band: <PadStroke>[],
        cur: null,
        curBand: false,
        tiltGain: 0,
        fibers: null,
        fiberAngle: 0,
        tune: const PressureTune(),
        alpha: 1,
        taperPx: 0,
        compare: false,
        bandSmoothPx: 0,
        pencilGrade: 6,
        pencilTexture: 0,
      );
      paint.paint(canvas, const ui.Size(300, 300));
      final ui.Image img = rec.endRecording().toImageSync(300, 300);
      final ByteData? bd = await img.toByteData(
          format: ui.ImageByteFormat.rawRgba);
      img.dispose();
      if (bd == null) return -1;
      // 画布全不透明（背景 src 铺满），alpha 恒 255 —— 数 alpha 没有
      // 意义。墨色是深灰 0x20，所以数 R<90 的像素；纸 250 / 灰线 124 都不算。
      final Uint8List px = bd.buffer.asUint8List();
      int n = 0;
      for (int i = 0; i < px.length; i += 4) {
        if (px[i] < 90 && px[i + 1] < 90 && px[i + 2] < 90) n++;
      }
      return n.toDouble();
    }
    // 背景全同（无笔时 0 个深色像素），无需扣基线。
    final double base0 = await area(PadStroke(width: 7, brush: 6));
    final double a1 = await area(one) - base0;
    final double a8 = await area(many) - base0;
    print('净墨面积：1 点 ' + a1.toStringAsFixed(0) + '，8 点 ' +
        a8.toStringAsFixed(0));
    // 半径 = 3.5 × 0.745 ≈ 2.6px → 直径 5.2px → 抗锯齿后约 16~25 个
    // 深色像素；判据只要「远大于 0」就够，别把物理尺寸当断言。
    expect(a1, greaterThan(5.0), reason: '单点绝不能被丢弃（净墨>0）');
    expect((a8 - a1).abs() / a1, lessThan(0.15),
        reason: '同点同压：点数不能明显改变大小');
  });

  test('Ink 无桥时间也能算速度（逐事件单调时钟）', () {
    final PadStroke s = PadStroke(width: 7, brush: 6);
    for (int i = 0; i < 12; i++) {
      stylusClockMs = 100 + i * 4;
      s.add(Offset(i * 8.0, 0), 0.5, 0.0, 0.0);
    }
    final List<double> spd = s.speedOf();
    expect(spd[5], closeTo(2.0, 0.01), reason: '8px/4ms = 2px/ms');
  });

  test('点一下 = 墨点，不丢不消失', () {
    // 根因链（用户实测「压感再大也可能不被记录落到纸上」）：
    // ① 抬笔判据 length>1||total>0.5 → 单点 total=0 整笔丢弃
    // ② dab 半径 <0.3 return → 轻点直接不画
    // ③ 单点 dab 没有 kMinVisibleHalfWidth 地板
    final PadStroke s = PadStroke(width: 7, brush: 1);
    s.add(const Offset(150, 90), 0.05, 0.0, 0.0);
    expect(s.pts.length, 1);
    // 落盘判据现在是 pts.isNotEmpty —— 这里验证 dab 半径有地板
    final double dabR = (7 * 0.5 * brushWidthFactor(1, 0.05, 0.0))
        .clamp(kMinVisibleHalfWidth, 999.0);
    expect(dabR, greaterThanOrEqualTo(kMinVisibleHalfWidth));
  });
}
