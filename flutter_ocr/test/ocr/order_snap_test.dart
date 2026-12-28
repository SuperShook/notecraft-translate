// test/ocr/order_snap_test.dart
// 排序用「墨迹收紧矩形」的坐标系契约（纯函数）。
//
// 回归背景（地狱书 p43 ratio 0.8913 → 0.0821）：收紧矩形曾经留在**封顶坐标系**，
// 而输出的 bbox 已经乘过 plan.ratioW/ratioH 还原到原图。大页（maxSide > 2000）
// 被 cap 后 ratioW≈1.44，两套尺度混在 x 投影里，栏间空隙消失，双栏页退化成
// 「左右逐行交错」。英文教材页没被 cap（ratioW=1），所以同一个 bug 在那里不显形。
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/onnx_ocr.dart';
import 'package:flutter_ocr/ocr/span_split.dart';

void main() {
  test('未封顶（ratioW=1）时只把边界收到墨迹，不改变尺度', () {
    final r = orderSnapRect(
      <double>[617, 478, 1246, 515],
      inkFirst: 5,
      inkLast: 629,
      ratioW: 1.0,
      ratioH: 1.0,
    );
    expect(r, isNotNull);
    expect(r![0], 622); // 617 + 5
    expect(r[1], 478);
    expect(r[2], 1246); // 右沿本来就贴着墨迹
    expect(r[3], 515);
  });

  test('封顶页（ratioW/ratioH > 1）必须还原到原图坐标', () {
    const rw = 1.4375;
    const rh = 1.4451;
    final r = orderSnapRect(
      <double>[429, 331, 867, 356],
      inkFirst: 5,
      inkLast: 629,
      ratioW: rw,
      ratioH: rh,
    );
    expect(r, isNotNull);
    expect(r![0], closeTo(434 * rw, 1e-9));
    expect(r[1], closeTo(331 * rh, 1e-9));
    expect(r[2], closeTo(867 * rw, 1e-9));
    expect(r[3], closeTo(356 * rh, 1e-9));
    // 契约：排序矩形与输出的 bbox 同尺度——封顶页上右沿会被放大到原图，
    // 不会缩在 cap 坐标系里（这就是 p43 栏间空隙消失的直接原因）。
    expect(r[2], greaterThan(867));
  });

  test('收紧永不放宽（x0 只右移、x1 只左移）', () {
    final r = orderSnapRect(
      <double>[100, 10, 200, 30],
      inkFirst: 4,
      inkLast: 96,
      ratioW: 1.0,
      ratioH: 1.0,
    );
    expect(r![0], greaterThanOrEqualTo(100));
    expect(r[2], lessThanOrEqualTo(200));
  });

  test('墨迹占满整框时不收紧（返回 null，保持 det 原框）', () {
    expect(
      orderSnapRect(
        <double>[100, 10, 200, 30],
        inkFirst: 0,
        inkLast: 100,
        ratioW: 1.4375,
        ratioH: 1.4451,
      ),
      isNull,
    );
  });

  gateTests();
}

// 栏线宽度门槛：收紧只能「揭示」排序器本来就信任的栏线。
//
// 回归背景（地狱书 p7 ratio 0.9081 → 0.8543）：该页是三栏目录，数字栏与菜名栏
// 之间只隔 9.5px（封顶坐标）= 1.60% 内容宽。旧逻辑对「压住空隙」的框一律收紧，
// 空隙被榨成空白后 XY-Cut 在页顶切一刀，整页退化成「先读完 21,22,23… 再读菜名」。
// 门槛取 reading_order.dart 的 trustedGapFrac（2%），即排序器自己认栏线的下限。
PageGutters _g(List<List<double>> pairs, {List<int>? support}) => PageGutters(
      Float64List.fromList(<double>[for (final p in pairs) p[0]]),
      Float64List.fromList(<double>[for (final p in pairs) p[1]]),
      Int32List.fromList(support ?? List<int>.filled(pairs.length, 3)),
    );

void gateTests() {
  // 地狱书 p7 的实测几何：栏线 (706.55, 716.06)，内容宽 596 → 门槛 11.92px。
  const minW = 0.02 * 596.0;
  final p7 = _g(<List<double>>[
    <double>[706.55, 716.06]
  ]);

  test('窄于门槛的栏线不解锁收紧（p7：9.5px < 11.92px）', () {
    expect(snapGutterOverlaps(p7, 714, 1240, minW), isFalse);
    expect(snapGutterOverlaps(p7, 709, 721, minW), isFalse);
  });

  test('门槛以下的历史行为可完整复现（minWidth 0 等价 overlapsAny）', () {
    expect(snapGutterOverlaps(p7, 714, 1240, 0), isTrue);
    expect(snapGutterOverlaps(p7, 709, 721, 0), isTrue);
    expect(p7.overlapsAny(714, 1240), isTrue);
    expect(p7.overlapsAny(709, 721), isTrue);
  });

  test('宽栏线照旧解锁收紧（双栏正文：26px 空隙，门槛 11.92px）', () {
    final wide = _g(<List<double>>[
      <double>[700, 726]
    ]);
    expect(snapGutterOverlaps(wide, 690, 705, minW), isTrue);
    expect(snapGutterOverlaps(wide, 720, 900, minW), isTrue);
  });

  test('窄栏线与宽栏线共存时，只有宽的那条能解锁', () {
    final both = _g(<List<double>>[
      <double>[100, 104],
      <double>[600, 626],
    ]);
    expect(snapGutterOverlaps(both, 98, 106, minW), isFalse); // 只压住窄的
    expect(snapGutterOverlaps(both, 598, 606, minW), isTrue); // 压住宽的
  });

  test('与栏线相切（不含交叠）不算压住', () {
    final g = _g(<List<double>>[
      <double>[500, 526]
    ]);
    expect(snapGutterOverlaps(g, 400, 500, minW), isFalse);
    expect(snapGutterOverlaps(g, 526, 600, minW), isFalse);
    expect(snapGutterOverlaps(g, 400, 501, minW), isTrue);
  });

  test('无栏线的页面上收紧从不发生', () {
    final none = _g(<List<double>>[]);
    expect(snapGutterOverlaps(none, 0, 1000, 0), isFalse);
    expect(snapGutterOverlaps(none, 0, 1000, minW), isFalse);
  });
}

