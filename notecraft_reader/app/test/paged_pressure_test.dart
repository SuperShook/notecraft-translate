import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';

PointerMoveEvent _move({
  required PointerDeviceKind kind,
  required double pressure,
  double min = 0.0,
  double max = 1.0,
}) =>
    PointerMoveEvent(
      pointer: 1,
      position: const Offset(10, 10),
      kind: kind,
      pressure: pressure,
      pressureMin: min,
      pressureMax: max,
    );

void main() {
  test('设备量程 0..1024 的压力要归一化到 0..1（实测 XP-Pen 报的就是这个量程）', () {
    // 实测日志：pressure=91 / 431 / 1024，min=0 max=1024。
    // 早先直接 clamp(0,1) 会把这三种全变成 1.0 —— 压感看起来完全没生效。
    final double light = pagedNormalizedPressure(
        _move(kind: PointerDeviceKind.stylus, pressure: 91, min: 0, max: 1024));
    final double mid = pagedNormalizedPressure(
        _move(kind: PointerDeviceKind.stylus, pressure: 431, min: 0, max: 1024));
    final double heavy = pagedNormalizedPressure(
        _move(kind: PointerDeviceKind.stylus, pressure: 1024, min: 0, max: 1024));

    expect(light, closeTo(91 / 1024, 1e-6));
    expect(mid, closeTo(431 / 1024, 1e-6));
    expect(heavy, closeTo(1.0, 1e-6));
    expect(light, lessThan(mid), reason: '轻按必须比中按细');
    expect(mid, lessThan(heavy), reason: '中按必须比重按细');
  });

  test('非零 pressureMin 也要按量程折算（不是直接除以 max）', () {
    final double p = pagedNormalizedPressure(
        _move(kind: PointerDeviceKind.stylus, pressure: 600, min: 400, max: 800));
    expect(p, closeTo(0.5, 1e-6));
  });

  test('量程退化（鼠标）恒 1.0 —— 观感与加压感之前逐像素一致', () {
    // trackpad 不能出现在 PointerMoveEvent 里（框架 events.dart:1639 直接断言
    // 拒绝），所以这里只测鼠标与触摸；代码里那条 trackpad 分支保留无害。
    for (final PointerDeviceKind k in <PointerDeviceKind>[
      PointerDeviceKind.mouse,
      PointerDeviceKind.touch,
    ]) {
      expect(pagedPressureOf(_move(kind: k, pressure: 1.0)), 1.0);
      // 即便设备报了怪量程，鼠标也必须恒 1.0。
      expect(
        pagedPressureOf(_move(kind: k, pressure: 700, min: 0, max: 1024)),
        1.0,
      );
    }
  });

  test('压力 → 线宽：轻比重细，且 1.0 时不变宽', () {
    expect(pagedPressureWidthFactor(1.0), closeTo(1.0, 1e-9));
    expect(
      pagedPressureWidthFactor(0.089),
      lessThan(pagedPressureWidthFactor(1.0)),
    );
  });
}