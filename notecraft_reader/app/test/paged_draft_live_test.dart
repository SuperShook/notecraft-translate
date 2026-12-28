import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

/// 用户报的「笔按住不放时看不到任何笔迹」。
///
/// 只验证**状态与绘制入口**，不做 GPU 光栅化：`toImageSync` + `toByteData` 在
/// flutter test 的 headless 环境会等 GPU 同步而卡死（实测把整套测试挂住）。
/// 像素级验证留给 [paged_ink_realcanvas_test]（那里只 toByteData 不上屏）。
void main() {
  testWidgets('笔按住不放（草稿态）→ 有草稿、无异常；抬手 → 落成一条',
      (WidgetTester tester) async {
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

    const int pointer = 3;
    tester.binding.handlePointerEvent(PointerDownEvent(
      pointer: pointer,
      position: const Offset(80, 120),
      kind: PointerDeviceKind.stylus,
      pressure: 100,
      pressureMin: 0,
      pressureMax: 1024,
    ));
    await tester.pump();

    final List<double> pressures = <double>[200, 400, 600, 800, 1000];
    for (int i = 0; i < pressures.length; i++) {
      tester.binding.handlePointerEvent(PointerMoveEvent(
        pointer: pointer,
        position: Offset(80 + 12.0 * (i + 1), 120),
        delta: const Offset(12, 0),
        kind: PointerDeviceKind.stylus,
        pressure: pressures[i],
        pressureMin: 0,
        pressureMax: 1024,
      ));
      await tester.pump();
    }

    // 还没抬笔：没有已提交笔画，也不该有异常。
    expect(c.strokeCount, 0, reason: '还没抬笔，不该有已提交笔画');
    expect(tester.takeException(), isNull, reason: '草稿绘制不能抛');

    tester.binding.handlePointerEvent(PointerUpEvent(
      pointer: pointer,
      position: const Offset(140, 120),
      kind: PointerDeviceKind.stylus,
    ));
    await tester.pumpAndSettle();

    expect(c.strokeCount, 1, reason: '抬手后落成一条');
    final Stroke s = c.strokes.single;
    expect(s.pressures, isNotNull, reason: '压力必须存进笔画');
    final double lo = s.pressures!.reduce((double a, double b) => a < b ? a : b);
    final double hi = s.pressures!.reduce((double a, double b) => a > b ? a : b);
    expect(hi, greaterThan(lo), reason: '一笔内压力必须不同');
  });
}