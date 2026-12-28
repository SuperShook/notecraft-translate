import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/ink_pad.dart';

/// 「点一下就闪退」的回归锁。
///
/// 根因链：二级菜单展开后自然高度把 Scaffold 的 Column 撑爆
/// （widget 测试实测 RenderFlex overflowed 242px）→ 画布 Expanded 被挤成
/// 0 高 → 0 尺寸喂给原生光栅化 → flutter_windows.dll+0x1e220 c0000005
/// 崩溃（11-09 19:41 与 11-03 整批同一偏移）。
/// 修法：顶部控制区 ConstrainedBox(maxHeight: 280) + SingleChildScrollView。
void main() {
  // 命名说明：boot() 用 setSurfaceSize 起真实窗口尺寸，
  // 默认 800x600 的测试窗口下按钮会被限高 280 的滚动控制区裁掉，
  // 那不是布局 bug。
  Future<void> boot(WidgetTester wt, {double w = 1400, double h = 900}) async {
    await wt.binding.setSurfaceSize(Size(w, h));
    kUseStylet = false;
    await wt.pumpWidget(MaterialApp(home: InkPadPage()));
    await wt.pumpAndSettle();
  }

  testWidgets('展开二级菜单后画布仍有高度（崩溃回归锁）', (WidgetTester wt) async {
    await boot(wt, w: 1000, h: 620);
    await wt.tap(find.byIcon(Icons.tune));
    await wt.pumpAndSettle();
    expect(find.text('速度变细'), findsOneWidget);
    final RenderBox box =
        wt.renderObject(find.byType(Listener).first) as RenderBox;
    expect(box.size.height, greaterThan(100),
        reason: '画布被挤到 0 高就是这次原生闪退的直接输入');
  }, timeout: const Timeout(Duration(seconds: 90)));

  testWidgets('极小窗口 + 展开面板：控制区滚动、画布仍有高度', (WidgetTester wt) async {
    await boot(wt, w: 800, h: 500);
    await wt.tap(find.byIcon(Icons.tune));
    await wt.pumpAndSettle();
    final RenderBox box =
        wt.renderObject(find.byType(Listener).first) as RenderBox;
    expect(box.size.height, greaterThan(60));
  }, timeout: const Timeout(Duration(seconds: 90)));

  testWidgets('笔刷参数按钮展开/收起', (WidgetTester wt) async {
    await boot(wt);
    await wt.tap(find.byIcon(Icons.tune));
    await wt.pumpAndSettle();
    expect(find.text('速度变细'), findsOneWidget);
    await wt.tap(find.byIcon(Icons.tune));
    await wt.pumpAndSettle();
    expect(find.text('速度变细'), findsNothing);
  }, timeout: const Timeout(Duration(seconds: 90)));

  testWidgets('还原默认值 + 压感曲线直达按钮', (WidgetTester wt) async {
    await boot(wt);
    await wt.tap(find.byIcon(Icons.restore));
    await wt.pumpAndSettle();
    await wt.tap(find.textContaining('压感曲线'));
    await wt.pumpAndSettle();
    expect(find.text('速度变细'), findsOneWidget);
  }, timeout: const Timeout(Duration(seconds: 90)));

  testWidgets('WinTab 默认通道下画一笔不崩', (WidgetTester wt) async {
    await boot(wt);
    kInkInputApi = InkInputApi.winTab;
    final TestGesture g = await wt.startGesture(const Offset(300, 500));
    await g.moveTo(const Offset(380, 560));
    await g.moveTo(const Offset(460, 620));
    await g.up();
    await wt.pumpAndSettle();
    await wt.tapAt(const Offset(600, 500));
    await wt.pumpAndSettle();
  }, timeout: const Timeout(Duration(seconds: 90)));

  testWidgets('反复开合面板 20 次', (WidgetTester wt) async {
    await boot(wt);
    for (int i = 0; i < 20; i++) {
      await wt.tap(find.byIcon(Icons.tune));
      await wt.pump();
      await wt.tap(find.byIcon(Icons.tune));
      await wt.pump();
    }
    await wt.pumpAndSettle();
  }, timeout: const Timeout(Duration(seconds: 120)));
}
