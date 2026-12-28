import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/ink/ink_contract.dart';

/// 「点一下」这一笔的尺寸与可见性。
///
/// 用户实测报的 bug：单点笔迹比笔刷正常宽度细（鼠标点一下变小、数位笔更小，
/// 有时干脆看不见）。根因是单点分支用 `widthAt(压力)` 算直径，而一次点击**没有
/// 可信的力度**：鼠标走模拟压感（初值 0.3），数位笔落笔那一瞬常报 0。
void main() {
  test('单点直径 = 笔的名义宽度（三支笔都是）', () {
    for (final Brush b in Brushes.all) {
      expect(b.dotDiameter, b.nominalWidth, reason: '${b.name} 的点应当就是它的正常宽度');
      expect(b.dotDiameter, greaterThan(1.0), reason: '${b.name} 的点不该细到看不见');
    }
  });

  test('回归：旧算法下鼠标点一下只有名义宽度的 60%，数位笔落笔压力 0 时是 0', () {
    final Brush pen = Brushes.pen;
    // 鼠标：模拟压感初值 0.3（ink_capture 里的 _simulatedPressure）。
    expect(pen.widthAt(0.3), closeTo(pen.nominalWidth * 0.6, 1e-9));
    expect(pen.widthAt(0.3), lessThan(pen.dotDiameter), reason: '这就是「点变小」的量');
    // 数位笔：驱动在落笔瞬间报 0。线性基准笔的地板也是 0 ⟹ 线宽 0。
    expect(pen.widthAt(0), 0);
  });

  test('看不见的墨：全 0 压力在线性笔上确实会消失，笔刷要能自己报出来', () {
    expect(Brushes.pen.inkVanishesAt(<double>[0, 0, 0]), isTrue);
    expect(Brushes.pen.inkVanishesAt(<double>[0, 0.4, 0]), isFalse, reason: '只要有一个点有厚度就照常画轮廓');
    expect(Brushes.pen.inkVanishesAt(<double>[]), isFalse, reason: '空集合不触发兜底');
    // 荧光笔的曲线是常量 1，压力对它毫无影响，永远不该触发兜底。
    expect(Brushes.highlighter.inkVanishesAt(<double>[0, 0, 0]), isFalse);
  });

  test('落盘的这一笔仍然是「一个点」——只改渲染尺码，不改数据', () {
    final InkStroke dot = InkStroke(
      id: 'd1',
      pageId: 'p0',
      brush: Brushes.pen,
      points: <InkPoint>[const InkPoint(x: 100, y: 200, pressure: 0.3, t: 0)],
      createdAt: 1,
    );
    expect(dot.length, 1);
    expect(InkStroke.fromJson(dot.toJson()).length, 1, reason: '一个点的笔迹能存能读');
    expect(dot.vectors.single.pressure, closeTo(0.3, 1e-9));
  });
}
