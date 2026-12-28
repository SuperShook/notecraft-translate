import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/reader/paged/paged_stage.dart';
import 'package:pdfrx/pdfrx.dart' as pdfiv show InteractiveViewer;

/// 用户报的：「滚动条的页面跳转是没有效果的」。
///
/// 根因：连续档里 `currentPage` 变化**不能**驱动滚动（它同时是「用户滚到哪了」
/// 的上报，拿它驱动会形成 滚→改页→拽回→再滚 的死循环）。所以「主动跳页」
/// 必须有独立信号 —— 就是 `jumpToken`。这条测试钉住那个契约。
void main() {
  Widget host({
    required ScrollController? ctl,
    required int currentPage,
    required int jumpToken,
  }) =>
      MaterialApp(
        home: Scaffold(
          body: PagedScrollStage(
            paper: PageSize.ebook,
            zoom: 0.5,
            pageCount: 50,
            twoUp: false,
            currentPage: currentPage,
            jumpToken: jumpToken,
            pageAt: (int p) => SizedBox(
              width: PageSize.ebook.width * 0.5,
              height: PageSize.ebook.height * 0.5,
              child: Text('p$p'),
            ),
            onPage: (int _) {},
          ),
        ),
      );

  // ── IV 等价口径（连续档已从 ListView 换成 InteractiveViewer+矩阵）─────────
  //
  // 旧版读 ScrollableState.position.pixels；那层滚动容器已经不存在了，而且跳页
  // 之后第 0 行根本不在「只建可见行」的窗口里，按行 widget 量会直接找不到。
  // 这里读**矩阵的平移量**（= 舞台的位移真值，offY = -matrix[13]）：它与旧
  // pixels 同一个刻度，所以两条断言的方向与阈值一字未改 —— 「没被拽走」= offY 不动；
  // 「必须滚过去」= offY 真的往前走了。
  double offY(WidgetTester tester) =>
      -tester.widget<pdfiv.InteractiveViewer>(find.byType(pdfiv.InteractiveViewer))
           .transformationController!
           .value[13];

  testWidgets('jumpToken 变化 → 滚到那一页；currentPage 变化 → 不滚',
      (WidgetTester tester) async {
    // 第 0 屏起步。
    await tester.pumpWidget(host(ctl: null, currentPage: 0, jumpToken: 0));
    await tester.pumpAndSettle();

    final double before = offY(tester);

    // ① 只改 currentPage（模拟「用户滚动的被动上报」）→ 位置不该被拽走。
    await tester.pumpWidget(host(ctl: null, currentPage: 10, jumpToken: 0));
    await tester.pumpAndSettle();
    expect(offY(tester), closeTo(before, 1.0),
        reason: '被动上报不能驱动滚动（否则会滚→拽回→再滚 死循环）');

    // ② jumpToken 变化（模拟导轨跳页）→ 必须滚过去。
    await tester.pumpWidget(host(ctl: null, currentPage: 10, jumpToken: 1));
    await tester.pumpAndSettle();
    expect(offY(tester), greaterThan(before + 1),
        reason: '**主动跳页必须生效** —— 这就是「滚动条跳转没效果」的修复点');
  });
}