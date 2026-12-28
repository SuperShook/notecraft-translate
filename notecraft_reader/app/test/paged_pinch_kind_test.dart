import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/hybrid_main.dart' show pagedPinchPointerKind;

void main() {
  test('只有触摸屏的手指能参与捏合缩放', () {
    expect(pagedPinchPointerKind(PointerDeviceKind.touch), isTrue);
  });

  test('数位笔绝不能进捏合表 —— 否则每一笔都在缩放页面', () {
    // Windows 给一支笔同时发 stylus + 合成的 mouse；两个指针进表 = 双指捏合。
    // 用户实测「一用笔画一点页面就卡死并自动放大」就是这个。
    for (final PointerDeviceKind k in <PointerDeviceKind>[
      PointerDeviceKind.stylus,
      PointerDeviceKind.invertedStylus,
    ]) {
      expect(pagedPinchPointerKind(k), isFalse, reason: '笔不能捏合（$k）');
    }
  });

  test('鼠标与轨道板也不进捏合表', () {
    expect(pagedPinchPointerKind(PointerDeviceKind.mouse), isFalse);
    expect(pagedPinchPointerKind(PointerDeviceKind.trackpad), isFalse);
    expect(pagedPinchPointerKind(PointerDeviceKind.unknown), isFalse);
  });
}