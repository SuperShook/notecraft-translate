import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toc_app/toc_page.dart';
import 'package:flutter_ocr/toc/toc_full_pipeline.dart' show QuickScanQuality;

/// 扫描质量档的回归测试。
///
/// 为什么不再有「更快」档：实测 dpi 60 与 dpi 100 耗时几乎相同
/// （80s vs 82s —— 检测器 limit_type=min 会把短边统一放大到 736，
/// 耗时由扫描页数决定、与渲染 dpi 无关），但 dpi 60 有 6/28 处形近字错误
/// （义→文、浪→演、哲→暂、剖→副）。一个既不快又更不准的选项只会让用户选错，
/// 所以界面上固定 dpi 100、不再提供选择器。
void main() {
  testWidgets('界面不再提供扫描质量选择器，固定 dpi 100', (WidgetTester tester) async {
    // 按真实窗口尺寸跑（应用是 1100x820）；默认 800x600 会触发布局溢出，
    // 那是测试环境尺寸问题，不是产品缺陷。
    await tester.binding.setSurfaceSize(const Size(1100, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const MaterialApp(home: TocPage()));
    await tester.pumpAndSettle();

    expect(find.byType(DropdownButton<QuickScanQuality>), findsNothing,
        reason: '质量档已被实测证伪，不应再出现在界面上');
    expect(find.text('更快（约 1 分钟）'), findsNothing);
    expect(find.textContaining('dpi 100'), findsWidgets);
  });
}