// 原生 IV 捏合（R100）：两档 EPUB 都走 pdfrx fork InteractiveViewer 的 scale 手势，
// 预览期间矩阵 scale 由 IV 管，结束回调把 (factor, focal) 交给宿主提交纸倍率。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart' as pdfiv show InteractiveViewer;
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/reader/paged/paged_stage.dart';

Future<void> _pinch(WidgetTester tester, Offset center) async {
  final TestGesture a = await tester.startGesture(center + const Offset(-30, 0), pointer: 11);
  final TestGesture b = await tester.startGesture(center + const Offset(30, 0), pointer: 12);
  await tester.pump(const Duration(milliseconds: 20));
  await a.moveTo(center + const Offset(-90, 0));
  await tester.pump(const Duration(milliseconds: 20));
  await b.moveTo(center + const Offset(90, 0));
  await tester.pump(const Duration(milliseconds: 20));
  await a.up();
  await tester.pump(const Duration(milliseconds: 20));
  await b.up();
  await tester.pumpAndSettle();
}

Future<void> _pinchIn(WidgetTester tester, Offset center) async {
  final TestGesture a =
      await tester.startGesture(center + const Offset(-90, 0), pointer: 21);
  final TestGesture b =
      await tester.startGesture(center + const Offset(90, 0), pointer: 22);
  await tester.pump(const Duration(milliseconds: 20));
  await a.moveTo(center + const Offset(-30, 0));
  await tester.pump(const Duration(milliseconds: 20));
  await b.moveTo(center + const Offset(30, 0));
  await tester.pump(const Duration(milliseconds: 20));
  await a.up();
  await tester.pump(const Duration(milliseconds: 20));
  await b.up();
  await tester.pumpAndSettle();
}

class _PageZoomHost extends StatefulWidget {
  const _PageZoomHost({super.key});
  @override
  State<_PageZoomHost> createState() => _PageZoomHostState();
}

class _PageZoomHostState extends State<_PageZoomHost> {
  final GlobalKey<PagedPageStageState> stageKey = GlobalKey<PagedPageStageState>();
  double zoom = 1;
  int calls = 0;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 600,
            height: 400,
            child: PagedPageStage(
              key: stageKey,
              zoom: zoom,
              onNativeZoom: (double f, Offset focal) {
                calls++;
                // 与宿主 _zoomBy(focalGlobal:) 同一顺序：先记焦点纸面坐标再改 zoom。
                stageKey.currentState!.setZoomAnchorGlobal(focal);
                setState(() => zoom = (zoom * f).clamp(0.2, 8.0));
              },
              child: const SizedBox(width: 400, height: 800),
            ),
          ),
        ),
      ),
    );
  }
}

class _ScrollZoomHost extends StatefulWidget {
  const _ScrollZoomHost({super.key});
  @override
  State<_ScrollZoomHost> createState() => _ScrollZoomHostState();
}

class _ScrollZoomHostState extends State<_ScrollZoomHost> {
  final GlobalKey<PagedScrollStageState> stageKey = GlobalKey<PagedScrollStageState>();
  double zoom = 0.5;
  int calls = 0;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 600,
          height: 400,
          child: PagedScrollStage(
            key: stageKey,
            paper: const PageSize(600, 800),
            zoom: zoom,
            pageCount: 3,
            twoUp: false,
            currentPage: 0,
            onPage: (_) {},
            pageAt: (int page) => SizedBox(
              width: 300,
              height: 400,
              child: ColoredBox(color: Color(0xFF000000 + page)),
            ),
            onNativeZoom: (double f, Offset focal) {
              calls++;
              stageKey.currentState!.setZoomAnchorGlobal(focal);
              setState(() => zoom = (zoom * f).clamp(0.2, 8.0));
            },
          ),
        ),
      ),
    );
  }
}

void main() {
  testWidgets('一屏档：双指捏合走 IV 原生 scale 并回调 factor/focal；单指拖不报',
      (WidgetTester tester) async {
    final List<(double, Offset)> calls = <(double, Offset)>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 600,
            height: 400,
            child: PagedPageStage(
              zoom: 1,
              onNativeZoom: (double f, Offset focal) => calls.add((f, focal)),
              child: const SizedBox(width: 400, height: 800),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final Offset c = tester.getCenter(find.byType(PagedPageStage));
    // 单指拖：只走平移，不能报原生缩放。
    final TestGesture one = await tester.startGesture(c, pointer: 7);
    await one.moveBy(const Offset(-70, -40));
    await tester.pump();
    await one.up();
    await tester.pumpAndSettle();
    expect(calls, isEmpty, reason: '单指拖动不是捏合');
    await _pinch(tester, c);
    expect(calls, isNotEmpty, reason: '双指捏合必须由 IV 原生 scale 结束回调提交');
    final (double factor, Offset focal) = calls.first;
    expect(factor, greaterThan(1.5), reason: '两指从 60 拉到 180，scale 应约 3 倍');
    expect(focal.dx, closeTo(c.dx, 8));
    expect(focal.dy, closeTo(c.dy, 8));
  });

  testWidgets('连续档：双指捏合同样走 IV 原生 scale 回调', (WidgetTester tester) async {
    final List<(double, Offset)> calls = <(double, Offset)>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 600,
          height: 400,
          child: PagedScrollStage(
            paper: const PageSize(600, 800),
            zoom: 0.5,
            pageCount: 3,
            twoUp: false,
            currentPage: 0,
            onPage: (_) {},
            pageAt: (int page) => SizedBox(
              width: 300,
              height: 400,
              child: ColoredBox(color: Color(0xFF000000 + page)),
            ),
            onNativeZoom: (double f, Offset focal) => calls.add((f, focal)),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final Offset c = tester.getCenter(find.byType(PagedScrollStage));
    await _pinch(tester, c);
    expect(calls, isNotEmpty);
    expect(calls.first.$1, greaterThan(1.5));
    expect(calls.first.$2.dx, closeTo(c.dx, 8));
  });

  testWidgets('宿主提交后：zoom 改新倍率、IV 矩阵清回 scale=1、只提交一次',
      (WidgetTester tester) async {
    final GlobalKey<_PageZoomHostState> hostKey = GlobalKey<_PageZoomHostState>();
    await tester.pumpWidget(_PageZoomHost(key: hostKey));
    await tester.pumpAndSettle();
    final Offset c = tester.getCenter(find.byType(PagedPageStage));
    await _pinch(tester, c);
    await tester.pumpAndSettle();
    final _PageZoomHostState h = hostKey.currentState!;
    expect(h.calls, 1, reason: '一次捏合只提交一次纸倍率');
    expect(h.zoom, greaterThan(1.5));
    final pdfiv.InteractiveViewer iv =
        tester.widget(find.byType(pdfiv.InteractiveViewer));
    expect(iv.transformationController!.value.getMaxScaleOnAxis(), closeTo(1.0, 1e-6),
        reason: '新纸按新 zoom 布局后矩阵必须回到纯平移');
    expect(tester.takeException(), isNull);
  });

  testWidgets('连续档宿主提交：zoom 改新倍率，矩阵 scale 清回 1，只提交一次',
      (WidgetTester tester) async {
    final GlobalKey<_ScrollZoomHostState> hostKey = GlobalKey<_ScrollZoomHostState>();
    await tester.pumpWidget(_ScrollZoomHost(key: hostKey));
    await tester.pumpAndSettle();
    final Offset c = tester.getCenter(find.byType(PagedScrollStage));
    await _pinch(tester, c);
    await tester.pumpAndSettle();
    final _ScrollZoomHostState h = hostKey.currentState!;
    expect(h.calls, 1, reason: '一次捏合只提交一次');
    expect(h.zoom, greaterThan(0.8));
    final pdfiv.InteractiveViewer iv =
        tester.widget(find.byType(pdfiv.InteractiveViewer));
    expect(iv.transformationController!.value.getMaxScaleOnAxis(), closeTo(1.0, 1e-6),
        reason: '新纸按新 zoom 布局后矩阵回到纯平移');
    expect(tester.takeException(), isNull);
  });

  testWidgets('连续档页顶缩小捏合：偏移夹回不变也必须清矩阵 scale（R100 验收缺陷）',
      (WidgetTester tester) async {
    final GlobalKey<_ScrollZoomHostState> hostKey = GlobalKey<_ScrollZoomHostState>();
    await tester.pumpWidget(_ScrollZoomHost(key: hostKey));
    await tester.pumpAndSettle();
    final _ScrollZoomHostState h = hostKey.currentState!;
    final pdfiv.InteractiveViewer before =
        tester.widget(find.byType(pdfiv.InteractiveViewer));
    expect(before.transformationController!.value[13], 0,
        reason: '从页顶/无位移可变的偏移开始');
    final Offset c = tester.getCenter(find.byType(PagedScrollStage));
    await _pinchIn(tester, c);
    await tester.pumpAndSettle();
    expect(h.calls, 1);
    expect(h.zoom, lessThan(0.5), reason: '缩小捏合提交为更小纸倍率');
    final pdfiv.InteractiveViewer iv =
        tester.widget(find.byType(pdfiv.InteractiveViewer));
    expect(iv.transformationController!.value.getMaxScaleOnAxis(), closeTo(1.0, 1e-6),
        reason: '偏移夹回 0 不变时，矩阵也必须由 didUpdateWidget 无条件清回纯平移；'
            '否则残留 preview scale 会与新 zoom 叠成二次缩放');
    expect(tester.takeException(), isNull);
  });
}
