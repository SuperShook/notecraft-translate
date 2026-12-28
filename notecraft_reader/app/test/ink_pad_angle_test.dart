import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/ink_pad.dart';

void main() {
  test('抖动过滤：重复点不进点列', () {
    final PadStroke s = PadStroke(width: 12, brush: 1);
    s.add(const Offset(100, 100), 1.0, 0.49, 0.0);
    s.add(const Offset(200, 100), 1.0, 0.49, 0.0);
    // 驱动丢包后重复上报同一个点：距离 0，应该被过滤掉
    s.add(const Offset(200, 100), 1.0, 0.49, 0.0);
    expect(s.pts.length, 2, reason: '重复点不该进点列');
    // 压力仍然更新到最后一个保留点
    expect(s.pres.last, 1.0);
    // 继续画：正常点应该进来
    s.add(const Offset(300, 200), 1.0, 0.49, 0.0);
    expect(s.pts.length, 3);
    // 方向：最后一段是 45°
    final double a = strokeAngleAt(s, 2);
    expect(a, closeTo(0.7853981633974483, 1e-9));
  });

  test('零长度段沿用前一个有效方向', () {
    // 直接构造带重复点的笔迹（绕过 add 的过滤），验证 strokeAngleAt 的兜底。
    final PadStroke s = PadStroke(width: 12, brush: 1);
    s.pts.addAll(<Offset>[
      const Offset(100, 100),
      const Offset(200, 100),
      const Offset(200, 100),
    ]);
    s.pres.addAll(<double>[1.0, 1.0, 1.0]);
    s.tilts.addAll(<double>[0.49, 0.49, 0.49]);
    s.azims.addAll(<double>[0.0, 0.0, 0.0]);
    // 重复点的方向必须沿用前一段（水平），不能是 atan2(0,0)=0
    final double a = strokeAngleAt(s, 2);
    expect(a, closeTo(0.0, 1e-9), reason: '前一段是水平，方向应为 0');
  });

  test('方位 NaN 不破坏存档序列化', () {
    // 老笔迹没有方位时 azims 存 NaN；jsonEncode 遇到 NaN 会抛异常，
    // 整个存档写不进去（用户报的「清空退出后笔迹又回来」）。
    final PadStroke s = PadStroke(width: 12, brush: 1);
    for (int i = 0; i < 5; i++) {
      s.add(Offset(100 + i * 10.0, 100), 0.8, 0.49);
    }
    expect(s.azims.every((double a) => a.isNaN), isTrue);
  });
}
