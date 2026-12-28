import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';

void main() {
  /// 用户报的「下第一笔的一刹那有实时显示，但很快就没了」+「第二笔根本没反应」。
  /// 根因：Windows 给同一支笔同时发 stylus 与合成的 mouse 两个 PointerDown，
  /// 无条件清草稿的话第二下把刚建立的那一笔清掉。
  test('stylus 与合成 mouse 的提升事件不得清掉草稿', () {
    // 同一支笔的两条通道：保留。
    expect(pagedShouldDropDraftOnDown(
            PointerDeviceKind.stylus, PointerDeviceKind.mouse),
        isFalse);
    expect(pagedShouldDropDraftOnDown(
            PointerDeviceKind.mouse, PointerDeviceKind.stylus),
        isFalse);
  });

  test('同一设备又按下 = 上一笔没收尾就重按：可以丢', () {
    expect(pagedShouldDropDraftOnDown(
            PointerDeviceKind.stylus, PointerDeviceKind.stylus),
        isTrue);
  });

  test('没有旧草稿时不清', () {
    expect(pagedShouldDropDraftOnDown(null, PointerDeviceKind.stylus), isFalse);
  });

  test('换真设备（如手指）算重按', () {
    expect(pagedShouldDropDraftOnDown(
            PointerDeviceKind.stylus, PointerDeviceKind.touch),
        isTrue);
  });

  /// 防抖必须真的压掉抖动，且首尾不动。
  test('pagedSmoothByTime 压掉抖动、首尾保持精确', () {
    final List<Offset> raw = <Offset>[
      for (int i = 0; i < 40; i++) Offset(i * 3.0, i.isEven ? 1.5 : -1.5),
    ];
    final List<double> ps = List<double>.filled(raw.length, 0.5);
    final List<Offset> out = pagedSmoothByTime(raw, ps);
    expect(out.length, raw.length);
    expect(out.first, raw.first, reason: '起笔位置必须精确');
    expect(out.last, raw.last, reason: '收笔位置必须精确');
    double zig(List<Offset> p) {
      double s = 0;
      for (int i = 1; i < p.length - 1; i++) {
        final a = p[i] - p[i - 1], b = p[i + 1] - p[i];
        if (a.distance < 1e-9 || b.distance < 1e-9) continue;
        final cos = (a.dx * b.dx + a.dy * b.dy) / (a.distance * b.distance);
        s += math.acos(cos.clamp(-1.0, 1.0));
      }
      return s;
    }
    expect(zig(out), lessThan(zig(raw) * 0.75), reason: '抖动要真的被压掉');
  });

  test('强度 0 时原样返回（可整体关掉）', () {
    final List<Offset> raw = <Offset>[
      const Offset(0, 0), const Offset(10, 5), const Offset(20, 0),
    ];
    expect(
      identical(pagedSmoothByTime(raw, const <double>[], strength: 0), raw),
      isTrue,
    );
  });
}