import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

/// 用**真实指针事件**走一遍：数位笔、量程 0..1024、压力从轻到重再到轻。
///
/// 这条测试要回答的问题只有一个：**画出来那条 Stroke 有没有带着不同大小的
/// 压力值**。全是同一个数 = 用户看到的「一点反应都没有」。
///
/// 为什么手工派发 PointerEvent 而不用 TestGesture：TestGesture 没有 pressure
/// 参数，而压感恰恰只能在原始 PointerEvent 上设置 —— 用 TestGesture 就永远
/// 测不到这条链。
void main() {
  testWidgets('数位笔 0..1024：一笔内压力不同，且折算到 0..1', (WidgetTester tester) async {
    final InkController c = InkController()
      ..enabled = true
      ..tool = InkTool.pen;

    await tester.pumpWidget(MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 400,
          height: 600,
          child: PagedInkLayer(
            controller: c,
            pageIndex: 0,
            pane: 1,
            scale: 1,
            inkColor: const Color(0xFF111111),
            accent: const Color(0xFFD97706),
          ),
        ),
      ),
    ));
    await tester.pump();

    const int pointer = 7;
    const Offset start = Offset(60, 100);

    tester.binding.handlePointerEvent(PointerDownEvent(
      pointer: pointer,
      position: start,
      kind: PointerDeviceKind.stylus,
      pressure: 91,
      pressureMin: 0,
      pressureMax: 1024,
    ));
    await tester.pump();

    // 与用户实测日志同一条曲线：91 → 431 → 1024 → 600 → 157。
    const List<double> samples = <double>[431, 800, 1024, 600, 157];
    for (int i = 0; i < samples.length; i++) {
      final double p = samples[i];
      tester.binding.handlePointerEvent(PointerMoveEvent(
        pointer: pointer,
        position: Offset(60 + 12.0 * (i + 1), 100),
        delta: const Offset(12, 0),
        kind: PointerDeviceKind.stylus,
        pressure: p,
        pressureMin: 0,
        pressureMax: 1024,
      ));
      await tester.pump();
    }

    tester.binding.handlePointerEvent(PointerUpEvent(
      pointer: pointer,
      position: const Offset(120, 100),
      kind: PointerDeviceKind.stylus,
      pressure: 157,
      pressureMin: 0,
      pressureMax: 1024,
    ));
    await tester.pumpAndSettle();

    expect(c.strokeCount, 1, reason: '一笔就是一条');
    final Stroke s = c.strokes.single;
    expect(s.pressures, isNotNull,
        reason: '压力表必须存进 Stroke —— 为 null 就说明整条链没接上');
    expect(s.pressures!.length, s.points.length,
        reason: '压力与点必须等长，否则绘制侧退回单一宽度');

    final List<double> ps = s.pressures!;
    final double lo = ps.reduce((double a, double b) => a < b ? a : b);
    final double hi = ps.reduce((double a, double b) => a > b ? a : b);
    expect(hi, greaterThan(lo),
        reason: '一笔里必须有不同压力；同一个数就是「一点反应都没有」');
    expect(lo, lessThan(0.5), reason: '轻按落在 0..1 低段（91/1024≈0.089）');
    expect(hi, greaterThan(0.5), reason: '重按落在 0..1 高段（1024/1024=1.0）');

    expect(
      pagedPressureWidthFactor(lo),
      lessThan(pagedPressureWidthFactor(hi)),
      reason: '轻按画出来的线必须比重按细',
    );
  });
}