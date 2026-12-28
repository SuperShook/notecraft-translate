// 设备策略表的**契约测试**：把「什么设备能做什么」钉住。
//
// 为什么需要：这些判据以前散在 8 个文件里、各写一遍字面量，谁也不知道
// 真实契约是什么。现在集中到 pointer_policy.dart，用测试把契约写死。
//
// 设备类型可以合成，不需要真机（tester/TestPointer 都能指定 kind）。

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/pointer_policy.dart';

void main() {
  test('压感：只有笔算，手指/鼠标/触控板一律不算', () {
    expect(pagedDeviceReportsPressure(PointerDeviceKind.stylus), isTrue);
    expect(
      pagedDeviceReportsPressure(PointerDeviceKind.invertedStylus),
      isTrue,
    );
    expect(pagedDeviceReportsPressure(PointerDeviceKind.mouse), isFalse);
    expect(
      pagedDeviceReportsPressure(PointerDeviceKind.touch),
      isFalse,
      reason: '手指压感是接触面积估算，成熟产品（BookxNote）连笔压感都不用',
    );
    expect(pagedDeviceReportsPressure(PointerDeviceKind.trackpad), isFalse);
    expect(
      pagedDeviceReportsPressure(PointerDeviceKind.unknown),
      isTrue,
      reason: 'unknown 我们无法判断，沿用既有行为走归一化（不是笔也不是明确不报）',
    );
  });

  test('笔：橡皮端也算笔（Windows PT_PEN / Android TOOL_TYPE_ERASER）', () {
    expect(pagedDeviceIsPen(PointerDeviceKind.stylus), isTrue);
    expect(pagedDeviceIsPen(PointerDeviceKind.invertedStylus), isTrue);
    for (final PointerDeviceKind k in <PointerDeviceKind>[
      PointerDeviceKind.mouse,
      PointerDeviceKind.touch,
      PointerDeviceKind.trackpad,
      PointerDeviceKind.unknown,
    ]) {
      expect(pagedDeviceIsPen(k), isFalse, reason: '$k 不是笔');
    }
  });

  test('精确指针：只有鼠标（SDK computeHitSlop 的口径）', () {
    expect(pagedDeviceIsPrecise(PointerDeviceKind.mouse), isTrue);
    for (final PointerDeviceKind k in <PointerDeviceKind>[
      PointerDeviceKind.touch,
      PointerDeviceKind.stylus,
      PointerDeviceKind.invertedStylus,
      PointerDeviceKind.trackpad,
      PointerDeviceKind.unknown,
    ]) {
      expect(pagedDeviceIsPrecise(k), isFalse, reason: '$k 走触摸容差');
    }
  });

  test('点空白关闭：鼠标/手指关，笔不关（产品决定 2026-12-02）', () {
    expect(pagedPointerClosesPopup(PointerDeviceKind.mouse), isTrue);
    expect(
      pagedPointerClosesPopup(PointerDeviceKind.touch),
      isTrue,
      reason: '手指点空白就是关闭意图',
    );
    expect(pagedPointerClosesPopup(PointerDeviceKind.trackpad), isTrue);
    expect(pagedPointerClosesPopup(PointerDeviceKind.unknown), isTrue);
    expect(
      pagedPointerClosesPopup(PointerDeviceKind.stylus),
      isFalse,
      reason: '笔尖点空白是起笔/收笔/换行，不是关闭',
    );
    expect(pagedPointerClosesPopup(PointerDeviceKind.invertedStylus), isFalse);
  });

  test('touch-like：含 unknown（无障碍会发 unknown）', () {
    expect(
      pagedDeviceIsTouchLike(PointerDeviceKind.unknown),
      isTrue,
      reason: 'SDK _kTouchLikeDeviceTypes 明确包含 unknown',
    );
    expect(pagedDeviceIsTouchLike(PointerDeviceKind.trackpad), isTrue);
    expect(
      pagedDeviceIsTouchLike(PointerDeviceKind.mouse),
      isFalse,
      reason: '鼠标默认不参与拖拽滚动（官方 dragDevices 不含 mouse）',
    );
  });

  test('中键拖页：只认鼠标（笔的侧键与中键是同一位）', () {
    expect(pagedDevicePansWithMiddleButton(PointerDeviceKind.mouse), isTrue);
    expect(
      pagedDevicePansWithMiddleButton(PointerDeviceKind.stylus),
      isFalse,
      reason:
          'kMiddleMouseButton == kSecondaryStylusButton == 0x04，只判按键会让笔侧键变成拖页',
    );
    expect(pagedDevicePansWithMiddleButton(PointerDeviceKind.touch), isFalse);
    expect(
      pagedDevicePansWithMiddleButton(PointerDeviceKind.trackpad),
      isFalse,
    );
  });

  test('穷举：每个设备类型都被明确表态（不许有漏网的）', () {
    for (final PointerDeviceKind k in PointerDeviceKind.values) {
      // 四个判据都必须能对任意设备返回确定结果（switch 已穷举，这里防回归）。
      pagedDeviceReportsPressure(k);
      pagedDeviceIsPen(k);
      pagedDeviceIsPrecise(k);
      pagedPointerClosesPopup(k);
      pagedDeviceIsTouchLike(k);
    }
    expect(PointerDeviceKind.values.length, greaterThanOrEqualTo(6));
  });
}
