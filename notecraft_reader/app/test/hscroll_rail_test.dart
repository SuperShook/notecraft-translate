import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/shell/shell_chrome.dart';

Widget _host({
  int? cur,
  int? total,
  ValueChanged<int>? onJump,
  VoidCallback? onDialog,
  RailLabelMode mode = RailLabelMode.always,
}) =>
    MaterialApp(
      home: Scaffold(
        body: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            const Expanded(child: ColoredBox(color: Color(0xFFF7F4EE))),
            HorizontalScrollRail(
              currentPage: cur,
              totalPages: total,
              onJumpPage: onJump ?? (int p) {},
              onJumpDialog: onDialog,
              track: const Color(0xFF999999),
              thumb: const Color(0xFF666666),
              accent: const Color(0xFFD98B2B),
              labelBg: const Color(0xFF222222),
              labelFg: Colors.white,
              labelMode: mode,
            ),
          ],
        ),
      ),
    );

void main() {
  group('横向滚动条（照竖条做）', () {
    testWidgets('页数未知时只画轨道，不崩', (WidgetTester tester) async {
      await tester.pumpWidget(_host(cur: null, total: null));
      expect(find.byType(HorizontalScrollRail), findsOneWidget);
      expect(find.text('1'), findsNothing);
    });

    testWidgets('点最左 = 第 1 页，点最右 = 最后一页', (WidgetTester tester) async {
      final List<int> jumps = <int>[];
      await tester.pumpWidget(_host(cur: 1, total: 101, onJump: jumps.add));
      final Rect r = tester.getRect(find.byType(HorizontalScrollRail));
      // 点在**轨道那条带**上（底部 14px）
      final double y = r.bottom - 3;
      await tester.tapAt(Offset(r.left + 2, y));
      await tester.pumpAndSettle();
      await tester.tapAt(Offset(r.right - 2, y));
      await tester.pumpAndSettle();
      expect(jumps.first, 1);
      expect(jumps.last, 101);
    });

    testWidgets('点中间 = 中间那一页（线性映射）', (WidgetTester tester) async {
      final List<int> jumps = <int>[];
      await tester.pumpWidget(_host(cur: 1, total: 101, onJump: jumps.add));
      final Rect r = tester.getRect(find.byType(HorizontalScrollRail));
      await tester.tapAt(Offset(r.center.dx, r.bottom - 3));
      await tester.pumpAndSettle();
      expect(jumps.last, closeTo(51, 3));
    });

    testWidgets('页码牌：always 模式下一开始就在', (WidgetTester tester) async {
      await tester.pumpWidget(_host(cur: 38, total: 540));
      expect(find.text('38'), findsOneWidget);
    });

    testWidgets('页码牌：onHover 模式下悬停轨道才出现', (WidgetTester tester) async {
      await tester.pumpWidget(
          _host(cur: 38, total: 540, mode: RailLabelMode.onHover));
      expect(find.text('38'), findsNothing, reason: '未悬停不该有标签');

      final TestGesture g = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await g.addPointer(location: Offset.zero);
      final Rect r = tester.getRect(find.byType(HorizontalScrollRail));
      await g.moveTo(Offset(r.center.dx, r.bottom - 3));
      await tester.pumpAndSettle();
      expect(find.text('38'), findsOneWidget);
      await g.removePointer();
    });

    testWidgets('**鼠标移到页码牌上，标签不许消失**（用户 2026-11-16 的核心抱怨）',
        (WidgetTester tester) async {
      await tester.pumpWidget(
          _host(cur: 38, total: 540, mode: RailLabelMode.onHover));
      final Rect r = tester.getRect(find.byType(HorizontalScrollRail));

      final TestGesture g = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await g.addPointer(location: Offset.zero);
      // 先悬停轨道 → 标签出现
      await g.moveTo(Offset(r.center.dx, r.bottom - 3));
      await tester.pumpAndSettle();
      expect(find.text('38'), findsOneWidget);

      // 再**移到标签自己身上**（标签在带内、轨道上方）→ 必须还在
      final Rect label = tester.getRect(find.text('38'));
      await g.moveTo(label.center);
      await tester.pumpAndSettle();
      expect(find.text('38'), findsOneWidget, reason: '标签必须能落鼠标');
      await g.removePointer();
    });

    testWidgets('点页码牌 → 弹跳页框回调', (WidgetTester tester) async {
      int opened = 0;
      await tester.pumpWidget(
          _host(cur: 38, total: 540, onDialog: () => opened++));
      await tester.tap(find.text('38'));
      await tester.pumpAndSettle();
      expect(opened, 1);
    });

    testWidgets('拖页码牌 → 连续跳页（累计位移，且同页去重）',
        (WidgetTester tester) async {
      final List<int> jumps = <int>[];
      await tester.pumpWidget(_host(cur: 1, total: 101, onJump: jumps.add));
      final Rect r = tester.getRect(find.byType(HorizontalScrollRail));
      final Rect label = tester.getRect(find.text('1'));
      final TestGesture g = await tester.startGesture(label.center);
      await tester.pump();
      // 分多步移动：手势竞技场要先判定为横向拖动才会回调。
      final double step = (r.width - 28) / 20;
      for (int i = 0; i < 10; i++) {
        await g.moveBy(Offset(step, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await tester.pumpAndSettle();
      expect(jumps, isNotEmpty);
      // 手势竞技场要先吃掉起手那几个像素，所以落点会略小于"几何一半"。
      // 这里只钉"确实按累计位移翻了半本书"，不钉像素级精度。
      expect(jumps.last, greaterThan(30));
      expect(jumps.last, lessThan(70));
      // 单调不减（累计位移换算不会来回跳）
      for (int i = 1; i < jumps.length; i++) {
        expect(jumps[i], greaterThanOrEqualTo(jumps[i - 1]));
      }
    });
  });

  group('标签与滑块同轴（用户 2026-11-16 报的 bug）', () {
    testWidgets('页码 1（最窄）时标签中心仍与滑块中心对齐',
        (WidgetTester tester) async {
      await tester.pumpWidget(_host(cur: 1, total: 540));
      final Rect rail = tester.getRect(find.byType(HorizontalScrollRail));
      final Rect label = tester.getRect(find.text('1'));
      // 第 1 页时滑块贴左端：中心 = 左留白 + 滑块半宽
      final double thumbCenter = rail.left + 14 + 44 / 2;
      expect(label.center.dx, closeTo(thumbCenter, 1.5),
          reason: '标签必须与滑块同轴，不能因为页码窄就偏左');
    });

    testWidgets('页码 540（最宽）时也同轴', (WidgetTester tester) async {
      await tester.pumpWidget(_host(cur: 540, total: 540));
      final Rect rail = tester.getRect(find.byType(HorizontalScrollRail));
      final Rect label = tester.getRect(find.text('540'));
      final double thumbCenter = rail.right - 14 - 44 / 2;
      expect(label.center.dx, closeTo(thumbCenter, 1.5));
    });

    testWidgets('中间页也同轴', (WidgetTester tester) async {
      await tester.pumpWidget(_host(cur: 270, total: 540));
      final Rect rail = tester.getRect(find.byType(HorizontalScrollRail));
      final Rect label = tester.getRect(find.text('270'));
      // 中间页：滑块中心 ≈ 轨道中点
      expect(label.center.dx, closeTo(rail.center.dx, 2.0));
    });
  });

  group('标签宽度随位数自适应（与竖条一致）', () {
    testWidgets('一位数比四位数窄', (WidgetTester tester) async {
      await tester.pumpWidget(_host(cur: 1, total: 5400));
      final double w1 = tester.getRect(find.text('1')).width;

      await tester.pumpWidget(_host(cur: 1234, total: 5400));
      await tester.pumpAndSettle();
      final double w4 = tester.getRect(find.text('1234')).width;

      expect(w4, greaterThan(w1),
          reason: '四位数必须比一位数宽（竖条就是这样）');
    });

    testWidgets('四位数不会被撑烂：仍在轨道范围内', (WidgetTester tester) async {
      await tester.pumpWidget(_host(cur: 5400, total: 5400));
      final Rect rail = tester.getRect(find.byType(HorizontalScrollRail));
      final Rect label = tester.getRect(find.text('5400'));
      expect(label.width, lessThan(rail.width * 0.2),
          reason: '标签不该占掉轨道的一大截');
      expect(label.left, greaterThanOrEqualTo(rail.left - 1));
      expect(label.right, lessThanOrEqualTo(rail.right + 1));
    });

    testWidgets('四位数时仍然同轴', (WidgetTester tester) async {
      await tester.pumpWidget(_host(cur: 5400, total: 5400));
      final Rect rail = tester.getRect(find.byType(HorizontalScrollRail));
      final Rect label = tester.getRect(find.text('5400'));
      final double thumbCenter = rail.right - 14 - 44 / 2;
      expect(label.center.dx, closeTo(thumbCenter, 1.5));
    });
  });
}
