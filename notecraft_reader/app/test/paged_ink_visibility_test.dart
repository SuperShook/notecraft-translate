// 「墨一定看得见」：全 0 压力的兜底 + 单点固定口径（纯函数 + 真画布两条腿）。
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';

void main() {
  group('pagedVisiblePressures（判据与兜底）', () {
    test('全 0 压力 → 整体抬到 0.5（中等力度）', () {
      final List<double> out =
          pagedVisiblePressures(<double>[0, 0, 0, 0], 3.2);
      expect(out, everyElement(0.5));
      expect(out, hasLength(4));
    });

    test('近 0 压力（0.01）同样会消失，同样兜底', () {
      final List<double> out =
          pagedVisiblePressures(<double>[0.01, 0.005, 0.01], 3.2);
      expect(out, everyElement(0.5));
    });

    test('有一点像样的压力就不干预（部分薄段落是轻笔的观感）', () {
      const List<double> ps = <double>[0, 0, 0.3, 0];
      expect(identical(pagedVisiblePressures(ps, 3.2), ps), isTrue);
    });

    test('正常压力（鼠标恒 1.0）原样返回', () {
      final List<double> ps = List<double>.filled(40, 1.0);
      expect(identical(pagedVisiblePressures(ps, 3.2), ps), isTrue);
    });

    test('空表不炸，返回空表', () {
      expect(pagedVisiblePressures(const <double>[], 3.2), isEmpty);
    });
  });

  group('真实画布', () {
    test('全 0 压力的多点笔迹必须有像素（回归：修复前 drawPath 什么都不画）', () async {
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final Canvas canvas = Canvas(rec);
      final List<Offset> pts = <Offset>[
        for (int i = 0; i < 12; i++) Offset(30 + i * 10.0, 100 + (i.isEven ? 2 : -2)),
      ];
      paintPagedSmoothStroke(
        canvas,
        points: pts,
        pressures: List<double>.filled(12, 0),
        color: const Color(0xFF000000),
        nominalWidth: 3.2,
      );
      final ui.Picture pic = rec.endRecording();
      final ui.Image img = pic.toImageSync(200, 200);
      final ByteData? bytes =
          await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      int opaque = 0;
      final Uint8List data = bytes!.buffer.asUint8List();
      for (int i = 3; i < data.length; i += 4) {
        if (data[i] != 0) opaque++;
      }
      expect(opaque, greaterThan(100),
          reason: '全 0 压力兜底后必须有可见墨迹（实得 $opaque px）');
      img.dispose();
      pic.dispose();
    });

    test('单点跟随压力（用户裁定：渲染什么样落到纸上就什么样）', () async {
      Future<int> dotPixels(double pressure) async {
        final ui.PictureRecorder rec = ui.PictureRecorder();
        paintPagedSmoothStroke(
          Canvas(rec),
          points: const <Offset>[Offset(100, 100)],
          pressures: <double>[pressure],
          color: const Color(0xFF000000),
          nominalWidth: 3.2,
        );
        final ui.Picture pic = rec.endRecording();
        final ui.Image img = pic.toImageSync(200, 200);
        final ByteData? bytes =
            await img.toByteData(format: ui.ImageByteFormat.rawRgba);
        int opaque = 0;
        final Uint8List data = bytes!.buffer.asUint8List();
        for (int i = 3; i < data.length; i += 4) {
          if (data[i] != 0) opaque++;
        }
        img.dispose();
        pic.dispose();
        return opaque;
      }

      // 满压（鼠标）的点必须明显大于轻压（stylus 落笔 ~0.2）的点 ——
      // 压力是设备真实输入，忠实呈现（用户明确要求保留这个差别）。
      final int light = await dotPixels(0.2);
      final int full = await dotPixels(1.0);
      expect(full, greaterThan(light * 2),
          reason: '满压点应显著大于轻压点：light=$light full=$full');
      // 可见性下限：0.2 压力的点（直径 2×3.2×0.2≈1.3pt）也必须有像素。
      expect(light, greaterThan(0), reason: '轻压点也必须可见（实得 $light px）');
      expect(full, greaterThan(12), reason: '满压点直径 6.4pt（实得 $full px）');
    });
  });
}
