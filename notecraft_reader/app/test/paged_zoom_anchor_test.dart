// 缩放锚点：有指针 ⟹ 指针下那一点纸面不动（PDF 同款手感）；
// 无指针（键盘）且一屏多行 ⟹ 回到原行顶部。
// 用户裁定 2026-11-04：EPUB 缩放不许再"固定缩放左上角"。
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart' show PageSize;
import 'package:notecraft/reader/paged/paged_stage.dart';
import 'package:notecraft/reader/paged/paged_stage.dart' show kPagedPad;
import 'package:pdfrx/pdfrx.dart' as pdfiv show InteractiveViewer;

void main() {
  const PageSize paper = PageSize(600, 800);
  test('一屏多行 + 有指针：按指针锚定，不回行顶', () {
    final r = pagedZoomedOffset(
      paper: paper,
      oldZoom: 0.5,
      newZoom: 1.0,
      viewportH: 1000,
      offset: 900,
      row: 2,
      pointerDy: 300,
    );
    expect(r.keepRow, isFalse);
    // 指针下纸面点不动：offset' = pad + (offset + p - pad)×k - p
    const double k = 2.0; // newZoom/oldZoom
    expect(r.offset,
        closeTo(kPagedPad + (900 + 300 - kPagedPad) * k - 300, 0.01));
  
});
  test('一屏多行 + 无指针（键盘缩放）：回原行顶部（旧行为）', () {
    final r = pagedZoomedOffset(
      paper: paper,
      oldZoom: 0.5,
      newZoom: 1.0,
      viewportH: 1000,
      offset: 900,
      row: 2,
      pointerDy: null,
    );
    expect(r.keepRow, isTrue);
    expect(
        r.offset,
        pagedRowOffset(paper: paper, zoom: 1.0, row: 2) +
            kPagedPad);
  });
  test("水平锚：超宽行指针下的纸点不动，放得下回居中", () {
    // 行 600pt × zoom：视口 400。1.0→1.5：旧 600 超宽（钉左缘），指针在 200。
    final double o1 = pagedZoomedHorizontalOffset(
        rowW: 600, oldZoom: 1.0, newZoom: 1.5,
        viewportW: 400, offset: 0, pointerDx: 200);
    // 旧行 600 溢出居中：leftEdge=(400-600)/2=-100；c=200-(-100)=300；
    // 新行 900：leftEdge'=200-300*1.5=-250；o'=(400-900)/2-(-250)=0。
    expect(o1, closeTo(0, 0.01));
    // 缩回放得下（1.5→0.6：360<400）→ 恒 0（居中）。
    final double o2 = pagedZoomedHorizontalOffset(
        rowW: 600, oldZoom: 1.5, newZoom: 0.6,
        viewportW: 400, offset: o1, pointerDx: 200);
    expect(o2, 0);
    // 无指针按视口中线锚。
    final double o3 = pagedZoomedHorizontalOffset(
        rowW: 600, oldZoom: 1.0, newZoom: 2.0,
        viewportW: 400, offset: 0, pointerDx: null);
    // 无指针=视口中线：c=200-(-100)=300→600；leftEdge'=200-600=-400；
    // o'=(400-1200)/2+400=0；±400 内。
    expect(o3, closeTo(0, 0.01));
    // 指针在右缘外（p=380）：c=380+100=480→960；leftEdge'=380-960=-580；
    // o'=-400+580=180（窗口右移看右边）。
    final double o4 = pagedZoomedHorizontalOffset(
        rowW: 600, oldZoom: 1.0, newZoom: 2.0,
        viewportW: 400, offset: 0, pointerDx: 380);
    expect(o4, closeTo(180, 0.01));
  });

  // ── 舞台接线（连续档已从 ListView 换成 InteractiveViewer + 矩阵）───────
  //
  // 上面三条钉的是**纯函数**；下面两条钉的是「舞台有没有真的按这两个纯函数落位」，
  // 以及宿主那条浮窗锚点契约还在不在。两条都不经过 jumpTo —— 那件东西已经没了。

  testWidgets('缩放：矩阵只做平移（scale 恒 1），落点 = pagedZoomedOffset',
      (WidgetTester tester) async {
    await tester.pumpWidget(_host(zoom: 0.5));
    await tester.pumpAndSettle();
    final double before = _offY(tester);
    // 指针停在视口 y=300：真实 hover 走 MouseRegion.onHover（舞台自己记的锚点）。
    final TestPointer p = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(p.hover(const Offset(300, 300)));
    await tester.pump();

    // 宿主把 Ctrl+滚轮换算成倍率变化（这里直接改 zoom，等价那条路）。
    await tester.pumpWidget(_host(zoom: 1.0));
    await tester.pumpAndSettle();

    expect(_maxScale(tester), closeTo(1.0, 1e-9),
        reason: '倍率烘在纸里：矩阵 scale 必须恒 1，否则纸被放大两次');
    // 期望值用**同一个纯函数**算：口径一变这里必然红。row 按旧倍率的 offY 反算
    // （与 _applyZoom 里的取法一字相同）。
    final ({double offset, bool keepRow}) at = pagedZoomedOffset(
      paper: paper,
      oldZoom: 0.5,
      newZoom: 1.0,
      viewportH: 600,
      offset: before,
      row: pagedRowAtExtent(
          paper: paper, zoom: 0.5, rows: 20, y: before - kPagedPad),
      pointerDy: 300,
    );
    expect(_offY(tester), closeTo(at.offset, 0.01),
        reason: '指针底下那一点纸面不许动（PDF 同款手感）');
  });

  testWidgets('每一次位移都冒一条 ScrollUpdateNotification（宿主浮窗锚点契约）',
      (WidgetTester tester) async {
    final List<ScrollMetrics> seen = <ScrollMetrics>[];
    await tester.pumpWidget(_host(zoom: 0.5, onNotify: seen.add));
    await tester.pumpAndSettle();
    seen.clear();

    // 滚轮一格 ⇒ offY 变了 ⇒ 必须有一条通知，且 metrics.pixels 就是新的 offY。
    final TestPointer p = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(p.hover(const Offset(400, 300)));
    await tester.sendEventToBinding(p.scroll(const Offset(0, 80)));
    await tester.pump();
    expect(seen, isNotEmpty,
        reason: '宿主 _pagedPaneShell 靠 NotificationListener<ScrollUpdateNotification> '
            '刷选中浮窗锚点；这条路上已经没有 Scrollable 会自动发通知了');
    expect(seen.last.pixels, closeTo(_offY(tester), 0.01),
        reason: '通知里的 pixels 必须与矩阵读出的位移一致（假像素不许漂）');
    // 夹取范围 = 内容高 - 视口高。行步进 = (纸高 + 间距) × 倍率。
    // 上下留白现在是 kPagedPad（=0，与 PDF 的 margin: 0 一致）。
    final double step = (800 + kPagedPaperGap) * 0.5;
    expect(seen.last.maxScrollExtent,
        closeTo(kPagedPad * 2 + 20 * step - 600, 0.01),
        reason: '夹取范围 = 内容高 - 视口高（20 行、上下各一圈 pad）');
  });
}

/// 连续档的位移真值：offY = -矩阵的平移量（scale 恒 1，见 scaleEnabled=false）。
double _offY(WidgetTester tester) => -tester
    .widget<pdfiv.InteractiveViewer>(find.byType(pdfiv.InteractiveViewer))
    .transformationController!
    .value[13];

double _maxScale(WidgetTester tester) => tester
    .widget<pdfiv.InteractiveViewer>(find.byType(pdfiv.InteractiveViewer))
    .transformationController!
    .value
    .getMaxScaleOnAxis();


Widget _host({
  required double zoom,
  void Function(ScrollMetrics metrics)? onNotify,
}) {
  final Widget stage = PagedScrollStage(
    paper: const PageSize(600, 800),
    zoom: zoom,
    pageCount: 20,
    twoUp: false,
    currentPage: 0,
    pageAt: (int i) => SizedBox(
      width: 600 * zoom,
      height: 800 * zoom,
      child: Text('p$i'),
    ),
    onPage: (int _) {},
  );
  if (onNotify == null) {
    return MaterialApp(
      home: Scaffold(body: SizedBox(width: 800, height: 600, child: stage)),
    );
  }
  return MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: 800,
        height: 600,
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: (ScrollUpdateNotification n) {
            onNotify(n.metrics);
            return false;
          },
          child: stage,
        ),
      ),
    ),
  );
}
