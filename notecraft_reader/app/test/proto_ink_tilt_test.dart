import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/excerpt/excerpt_locator.dart' show kPageFrame;
import 'package:notecraft/proto/ink/ink_contract.dart';
import 'package:notecraft/proto/ink/ink_input.dart';
import 'package:notecraft/proto/ink/ink_painter.dart';

/// 倾斜 / 方位角这条链：**从指针事件到落盘**。
///
/// 这件事的难点不在搬运，在**语义**：Flutter 的 `PointerEvent.tilt` 是个非空 double，
/// 不支持倾斜的设备填 0 —— 与「笔垂直立着」数值完全一样。所以整条链的第一条规矩是：
/// `tilt == 0` 一律存成 null（不知道），**不许当成一次真实测量**。
/// 这条规矩没有测试兜着的话，将来做「越平越宽」的笔刷时，鼠标画出来的线会莫名其妙变宽。
void main() {
  group('tiltFromPointer：0 就是「不知道」', () {
    test('tilt = 0（不支持的设备 / 鼠标）-> 两个字段都是 null', () {
      const PointerDownEvent e = PointerDownEvent(
        pointer: 1, position: Offset(10, 10),
        kind: PointerDeviceKind.mouse, pressure: 0.5, tilt: 0, orientation: 1.2,
      );
      final ({double? tilt, double? azimuth}) got = tiltFromPointer(e);
      expect(got.tilt, isNull, reason: '0 不能当真值 —— 它是「没数据」');
      expect(got.azimuth, isNull, reason: '没有倾斜时方位角没有意义');
    });

    test('tilt > 0 -> 原样带出，方位角取 orientation', () {
      const PointerDownEvent e = PointerDownEvent(
        pointer: 1, position: Offset(10, 10),
        kind: PointerDeviceKind.stylus, pressure: 0.5, tilt: 0.7, orientation: -0.4,
      );
      final ({double? tilt, double? azimuth}) got = tiltFromPointer(e);
      expect(got.tilt, closeTo(0.7, 1e-9));
      expect(got.azimuth, closeTo(-0.4, 1e-9), reason: '屏幕平面内的角度就是方位角');
    });
  });

  testWidgets('整链：送一个带 tilt 的指针事件，落盘能读回来', (WidgetTester tester) async {
    final MemoryStore store = MemoryStore();
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox(
          width: 420,
          height: 630,
          child: InkInputLayer(
            brush: Brushes.pen,
            frame: kPageFrame,
            painter: InkPainter(
              page: store.page,
              draft: null,
              revision: 0,
              frame: kPageFrame,
              inkColor: const Color(0xFF17120C),
              highlightColor: const Color(0xFFFFD54F),
            ),
            onCommit: (InkStroke s) => store.committed = s,
          ),
        ),
      ),
    ));

    final Offset tl = tester.getTopLeft(find.byType(InkInputLayer));
    const Offset origin = Offset(60, 200);
    // flutter_test 的 startGesture 不支持指定 tilt，只能直接投事件。
    tester.binding.handlePointerEvent(PointerDownEvent(
      pointer: 7, position: tl + origin, kind: PointerDeviceKind.stylus,
      pressure: 0.4, tilt: 0.7, orientation: -0.4,
    ));
    // 走一段带起伏的轨迹：纯直线会被抽稀成 2 个点（端点），那样测不出
    // 「抽稀之后中间那些点还带不带 tilt」。
    for (int i = 1; i <= 12; i++) {
      final double dy = (i % 2 == 0) ? 0.0 : 6.0;
      tester.binding.handlePointerEvent(PointerMoveEvent(
        pointer: 7, position: tl + origin + Offset(12.0 * i, dy),
        kind: PointerDeviceKind.stylus, pressure: 0.4, tilt: 0.6, orientation: -0.4,
      ));
    }
    await tester.pump();
    tester.binding.handlePointerEvent(PointerUpEvent(
      pointer: 7, position: tl + origin + const Offset(144, 0),
      kind: PointerDeviceKind.stylus, tilt: 0.6, orientation: -0.4,
    ));
    await tester.pumpAndSettle();

    final InkStroke? s = store.committed;
    expect(s, isNotNull, reason: '应当落下一笔');
    expect(s!.points.first.tilt, closeTo(0.7, 1e-9));
    expect(s.points.first.azimuth, closeTo(-0.4, 1e-9));
    expect(s.points.length, greaterThan(2), reason: '起伏的轨迹抽稀后应当留下多于 2 个点');
    for (final InkPoint p in s.points) {
      expect(p.tilt, isNotNull, reason: '抽稀不许把倾斜丢掉');
    }

    // 落盘往返：'ti' / 'az' 两个键。
    final InkStroke back = InkStroke.fromJson(s.toJson());
    expect(back.points.first.tilt, closeTo(0.7, 1e-9));
    expect(back.points.first.azimuth, closeTo(-0.4, 1e-9));
  });

  testWidgets('鼠标画的一笔：tilt 是 null，不是 0', (WidgetTester tester) async {
    final MemoryStore store = MemoryStore();
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox(
          width: 420,
          height: 630,
          child: InkInputLayer(
            brush: Brushes.pen,
            frame: kPageFrame,
            painter: InkPainter(
              page: store.page,
              draft: null,
              revision: 0,
              frame: kPageFrame,
              inkColor: const Color(0xFF17120C),
              highlightColor: const Color(0xFFFFD54F),
            ),
            onCommit: (InkStroke s) => store.committed = s,
          ),
        ),
      ),
    ));

    final Offset tl = tester.getTopLeft(find.byType(InkInputLayer));
    const Offset origin = Offset(60, 300);
    tester.binding.handlePointerEvent(PointerDownEvent(
      pointer: 9, position: tl + origin, kind: PointerDeviceKind.mouse,
      pressure: 0.5, tilt: 0, orientation: 0,
    ));
    for (int i = 1; i <= 6; i++) {
      tester.binding.handlePointerEvent(PointerMoveEvent(
        pointer: 9, position: tl + origin + Offset(18.0 * i, 0),
        kind: PointerDeviceKind.mouse, pressure: 0.5, tilt: 0, orientation: 0,
      ));
    }
    await tester.pump();
    tester.binding.handlePointerEvent(PointerUpEvent(
      pointer: 9, position: tl + origin + const Offset(108, 0),
      kind: PointerDeviceKind.mouse,
    ));
    await tester.pumpAndSettle();

    final InkStroke? s = store.committed;
    expect(s, isNotNull);
    for (final InkPoint p in s!.points) {
      expect(p.tilt, isNull, reason: '鼠标没有倾斜数据，存 null 才对');
      expect(p.azimuth, isNull);
      expect(p.toJson().containsKey('ti'), isFalse, reason: 'null 不进 JSON');
    }
  });
}

/// 测试用的小仓库：只接住那一笔。
class MemoryStore {
  InkStroke? committed;
  InkPage get page => InkPage(pageId: 'p0');
}
