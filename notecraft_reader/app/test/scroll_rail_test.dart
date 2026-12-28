// PageScrollRail 的控件测试：锁接口契约，不锁像素。
//
// 只验证三件在宿主里看不见却会直接坏掉的事：页数未知时不出标签、
// 标签点开能输入并 clamp 后回调、点轨道下半部把页号交出去。
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/shell/shell_chrome.dart';

/// 收集回调，避免每个用例自己写一个列表。
class Jumps {
  final List<int> values = <int>[];

  void call(int page) => values.add(page);

  int? get last => values.isEmpty ? null : values.last;
}

Widget host({
  required int? currentPage,
  required int? totalPages,
  required Jumps jumps,
  double? viewportFraction,
}) {
  return MaterialApp(
    home: Scaffold(
      body: SizedBox(
        height: 600,
        child: Row(
          children: <Widget>[
            const Expanded(child: SizedBox()),
            PageScrollRail(
              width: 22,
              currentPage: currentPage,
              totalPages: totalPages,
              onJumpPage: jumps.call,
              track: const Color(0xFFE0D8C8),
              thumb: const Color(0xFFB0A184),
              labelBg: const Color(0xFF2B2B2B),
              labelFg: const Color(0xFFFFFFFF),
              accent: const Color(0xFFB4762A),
              viewportFraction: viewportFraction,
            ),
          ],
        ),
      ),
    ),
  );
}

/// 把指针悬停到 rail 那一列。
///
/// 页码牌**只在悬停时浮出**（用户裁定 2026-11-02：右缘不许有恒定的视觉带），
/// 所以凡是要点/量标签的用例都得先走这一步 —— 它同时也是那条契约的验证。
Future<TestGesture> hoverRail(WidgetTester tester) async {
  final Rect rail = tester.getRect(find.byType(PageScrollRail));
  // 鼠标指针的进入 = hover：createGesture(mouse) + addPointer 才会发
  // PointerEnterEvent（tester.sendEvent 在这个 Flutter 版本上不存在）。
  final TestGesture g = await tester.createGesture(
    kind: PointerDeviceKind.mouse,
  );
  await g.addPointer(location: rail.center);
  await tester.pumpAndSettle();
  return g;
}

void main() {
  testWidgets('总页数未知时只画轨道，不出现页码文字', (WidgetTester tester) async {
    final Jumps jumps = Jumps();
    await tester.pumpWidget(
      host(currentPage: 60, totalPages: null, jumps: jumps),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PageScrollRail), findsOneWidget);
    expect(find.text('60'), findsNothing);
  });

  testWidgets('页码已知：不悬停零痕迹，悬停才浮出当前页牌', (WidgetTester tester) async {
    final Jumps jumps = Jumps();
    await tester.pumpWidget(
      host(currentPage: 60, totalPages: 515, jumps: jumps),
    );
    await tester.pumpAndSettle();

    // 不悬停：右缘什么都不画（「恒定空白条」被消掉后的新契约）。
    expect(find.text('60'), findsNothing);
    await hoverRail(tester);
    expect(find.text('60'), findsOneWidget);
  });

  testWidgets('三位页码在窄 rail 里不溢出，末页标签夹在 rail 内', (WidgetTester tester) async {
    final Jumps jumps = Jumps();
    await tester.pumpWidget(
      host(currentPage: 515, totalPages: 515, jumps: jumps),
    );
    await tester.pumpAndSettle();
    await hoverRail(tester);

    expect(find.text('515'), findsOneWidget);
    expect(tester.takeException(), isNull);

    final Rect rail = tester.getRect(find.byType(PageScrollRail));
    final Rect label = tester.getRect(find.text('515'));
    expect(label.top >= rail.top, isTrue);
    expect(label.bottom <= rail.bottom, isTrue);
  });

  testWidgets('点标签弹出跳页框', (WidgetTester tester) async {
    final Jumps jumps = Jumps();
    await tester.pumpWidget(
      host(currentPage: 60, totalPages: 515, jumps: jumps),
    );
    await tester.pumpAndSettle();
    await hoverRail(tester);

    await tester.tap(find.text('60'));
    await tester.pumpAndSettle();

    expect(find.text('跳到第几页'), findsOneWidget);
    expect(find.text('共 515 页'), findsOneWidget);
    expect(jumps.values, isEmpty);
  });

  testWidgets('输入越界页码回车后 clamp 到总页数', (WidgetTester tester) async {
    final Jumps jumps = Jumps();
    await tester.pumpWidget(
      host(currentPage: 60, totalPages: 515, jumps: jumps),
    );
    await tester.pumpAndSettle();
    await hoverRail(tester);

    await tester.tap(find.text('60'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '999');
    // Enter 在真机上被引擎翻成 done action，sendKeyEvent 不会触发 onSubmitted。
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(jumps.values, <int>[515]);
    expect(find.text('跳到第几页'), findsNothing);
  });

  testWidgets('Esc 关掉跳页框且不回调', (WidgetTester tester) async {
    final Jumps jumps = Jumps();
    await tester.pumpWidget(
      host(currentPage: 60, totalPages: 515, jumps: jumps),
    );
    await tester.pumpAndSettle();
    await hoverRail(tester);

    await tester.tap(find.text('60'));
    await tester.pumpAndSettle();
    expect(find.text('跳到第几页'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.text('跳到第几页'), findsNothing);
    expect(jumps.values, isEmpty);
  });

  testWidgets('点轨道 → 直接跳到该位置对应的页，不弹窗', (WidgetTester tester) async {
    // **语义已改**（用户最新要求）：轨道本身要像真滚动条 ——
    //   点 = 跳到那个位置对应的页；拖 = 跟着手指连续翻页。
    // 跳页框仍然在**页码标签**上弹（见上面几个用例），那部分没动。
    //
    // 上一版把两者对调了（点=弹窗、拖=跳页），用户的原话是
    // 「滚动条本身只有滚动条该有的功能」。
    final Jumps jumps = Jumps();
    await tester.pumpWidget(
      host(currentPage: 60, totalPages: 515, jumps: jumps),
    );
    await tester.pumpAndSettle();
    // 不悬停时只有 6px 轨道可点（新契约）：先悬停再点整列。
    await hoverRail(tester);

    final Rect rail = tester.getRect(find.byType(PageScrollRail));
    // 只有 rail 右缘那 [kRailTapWidth] 一段可点（见该常量的注释）。
    await tester.tapAt(
      Offset(rail.right - kRailTapWidth / 2, rail.bottom - 20),
    );
    await tester.pumpAndSettle();

    expect(find.text('跳到第几页'), findsNothing, reason: '点轨道不该弹跳页框');
    // 点在离底部 20px 处，按纵向比例算出来接近末页而不是正好末页 ——
    // 这里断的是「跳到了那个位置附近」，不是某一页的精确值。
    expect(jumps.last, greaterThan(500), reason: '点靠底部应当跳到接近末页的位置');
  });

  testWidgets('拖轨道连续回调且不弹窗', (WidgetTester tester) async {
    final Jumps jumps = Jumps();
    await tester.pumpWidget(
      host(currentPage: 60, totalPages: 515, jumps: jumps),
    );
    await tester.pumpAndSettle();
    // 不悬停时只有 6px 轨道可点（新契约）：先悬停再点整列。
    await hoverRail(tester);

    final Rect rail = tester.getRect(find.byType(PageScrollRail));
    final TestGesture gesture = await tester.startGesture(
      Offset(rail.right - kRailTapWidth / 2, rail.top + 40),
    );
    await tester.pump();
    await gesture.moveTo(
      Offset(rail.right - kRailTapWidth / 2, rail.top + 240),
    );
    await tester.pump();
    await gesture.moveTo(
      Offset(rail.right - kRailTapWidth / 2, rail.top + 460),
    );
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(jumps.values.length >= 2, isTrue);
    expect(find.text('跳到第几页'), findsNothing);
  });

  testWidgets('滑块长度随页数自适应：2 页约半条轨道，200 页落到下限 18', (WidgetTester tester) async {
    // 判据抄官方 ScrollbarPainter._setThumbExtent：thumb = 轨道 × 可视比例，
    // 下限 18。缺省可视比例 = 1 / 总页数。轨道 = 600 - 留白 14×2 = 572。
    Future<double> thumbHeight(int total) async {
      await tester.pumpWidget(
        host(currentPage: 1, totalPages: total, jumps: Jumps()),
      );
      await tester.pump();
      double? found;
      for (final Element e
          in find
              .descendant(
                of: find.byType(PageScrollRail),
                matching: find.byType(Container),
              )
              .evaluate()) {
        final RenderBox? box = e.renderObject as RenderBox?;
        if (box == null || !box.hasSize) continue;
        if (box.size.width > 6) continue; // 只看 3px 轨道与 5px 滑块这一列
        final double h = box.size.height;
        if (h <= 0) continue;
        found = found == null ? h : (h < found ? h : found);
      }
      return found ?? -1;
    }

    final double two = await thumbHeight(2);
    final double many = await thumbHeight(200);
    // ignore: avoid_print
    print(
      'RAIL| total=2 thumb=' +
          two.toStringAsFixed(1) +
          ' total=200 thumb=' +
          many.toStringAsFixed(1),
    );

    expect(two, closeTo(572 / 2, 2), reason: '两页的书滑块应约占半个轨道');
    expect(many, closeTo(18, 1), reason: '页数很多时落到官方最小值 18');
  });
}
