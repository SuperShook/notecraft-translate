// PDF 页上的橡皮：**页面不许被拖走**（pdfrx 的 pagePan 必须是 (0,0)）。
//
// 用户实测（老 bug，两轮没修掉）：PDF 里拿橡皮擦一下，页面跟着被拖着平移。
//
// 上一轮只改了宿主门（`ignoring: !_pagedRouting.ink` 改读 effectiveTool）。
// 那是**必要但不充分**的：宿主门只决定「墨层接不接指针」，它不认领手势。
// 日志实证（demo/notecraft-demo/logs，08:12~08:17）：
//   · 笔尾 invertedStylus 拖动 36 次 GHOST-UP、擦除真的发生了；
//   · 同一段时间里 panStart 只出现在 mouse/stylus（22 + 12 次），
//     **invertedStylus 一次都没有** ⟹ 没有一个识别器赢下这一拖，
//     InteractiveViewer 自然把页面拖走。
// 所以判据要落到 pdfrx 自己那个旋钮上：墨层独占指针时 `panEnabled = false`。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

FreehandStroke _line() => FreehandStroke(
      tool: InkTool.pen,
      pane: 1,
      page: 0,
      points: <ui.Offset>[
        for (int i = 0; i <= 60; i++) ui.Offset(20 + i * 4.0, 100),
      ],
      pressures: <double>[for (int i = 0; i <= 60; i++) 0.6],
      width: 6,
    );

/// 一页 PDF 的**真实结构**：pdfrx 的 InteractiveViewer（页面自己会平移）在
/// 下面，我们的页覆盖层（墨层）在它上面 —— 与 pdfrx 的 Stack 同序。
Widget _pdfPage(InkController c, TransformationController tx,
    {required bool withInk}) {
  final List<Widget> kids = <Widget>[
    Positioned.fill(
      child: InteractiveViewer(
        transformationController: tx,
        constrained: false,
        boundaryMargin: const EdgeInsets.all(double.infinity),
        minScale: 0.1,
        maxScale: 8,
        // pdfrx 的默认：页面自己可以平移。**宿主不再碰这个旋钮**
        // （关掉它连页外空白都拖不动 —— 用户实测的第二轮 bug）。
        // 页内为什么不动：墨层盖在显示页面的矩形上，落笔即认领指针。
        child: const SizedBox(
          width: 3000,
          height: 3000,
          child: ColoredBox(color: Color(0xFFFFFFFF)),
        ),
      ),
    ),
  ];
  if (withInk) {
    kids.add(
      Positioned.fill(
        child: IgnorePointer(
          ignoring: !pagedPointerRouting(c.effectiveTool).ink,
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
    );
  }
  return Stack(children: kids);
}

Future<({ui.Offset pan, int pts})> _drag(WidgetTester tester, InkController c,
    TransformationController tx, PointerDeviceKind kind,
    {required bool withInk}) async {
  await tester.pumpWidget(MaterialApp(home: _pdfPage(c, tx, withInk: withInk)));
  await tester.pump();
  final TestGesture g =
      await tester.startGesture(const Offset(100, 100), kind: kind);
  for (int i = 1; i <= 8; i++) {
    await g.moveTo(Offset(100.0 + i * 8, 100 + i * 2.0));
    await tester.pump();
  }
  await g.up();
  await tester.pumpAndSettle();
  return (
    pan: ui.Offset(tx.value.getRow(0)[3], tx.value.getRow(1)[3]),
    pts: c.strokes.fold<int>(0, (int a, Stroke s) => a + s.points.length),
  );
}

InkController _eraserCtrl() => InkController()
  // 用户现场：工具条停在「选择」，橡皮是笔尾换过来的；笔模式开关是关的。
  ..tool = InkTool.select
  ..enabled = false
  ..deviceEraser = true
  ..eraserMode = EraserMode.block
  ..commit(_line());

void main() {
  test('1. 判据收口：没有「全局关平移」这个旋钮了，路由判据仍是唯一那一个', () {
    // 用户裁定：禁用范围是**显示页面的矩形**，不是整幅 viewer。
    // pagedPagePanEnabled 已经删掉（它就是那个全局开关）。
    expect(File('lib/reader/paged/paged_ink_layer.dart')
        .readAsStringSync()
        .contains('pagedPagePanEnabled'), isFalse);
    // 墨层该不该接指针仍只有一处判据。
    expect(pagedPointerRouting(InkTool.eraser).ink, isTrue);
    expect(pagedPointerRouting(InkTool.select).ink, isFalse);
  });

  for (final PointerDeviceKind kind in <PointerDeviceKind>[
    PointerDeviceKind.invertedStylus,
    PointerDeviceKind.stylus,
    PointerDeviceKind.mouse,
  ]) {
    testWidgets('2. 真实拖动 ' + kind.name + '：pagePan 必须是 (0,0)，且墨真的被擦掉',
        (WidgetTester tester) async {
      final InkController c = _eraserCtrl();
      final TransformationController tx = TransformationController();
      final ({ui.Offset pan, int pts}) r =
          await _drag(tester, c, tx, kind, withInk: true);
      // ignore: avoid_print
      print('PDFPAGE kind=' + kind.name + ' pan=' + r.pan.toString() +
          ' pts=' + r.pts.toString());
      expect(r.pan, ui.Offset.zero,
          reason: kind.name + '：页面被拖走了（橡皮在擦，不是在平移页面）');
      // 单条 61 点的笔迹，被扫过的那一段必须真的被抠掉 ⟹ 点数一定减少。
      expect(r.pts, lessThan(61), reason: '这一拖必须真的把墨抠掉一段（点数减少）');
    });
  }

  testWidgets('3. 对照组：页面允许平移时，这条拖动手势确实能把页面拖走',
      (WidgetTester tester) async {
    // 没有墨层 = 没人认领这一拖 = pdfrx 的 InteractiveViewer 直接平移。
    // 这条用例证明上面那条断言**看得见平移**，不是恒真。
    final InkController c = _eraserCtrl();
    final TransformationController tx = TransformationController();
    await tester.pumpWidget(MaterialApp(
      home: Stack(children: <Widget>[
        Positioned.fill(
          child: InteractiveViewer(
            transformationController: tx,
            constrained: false,
            boundaryMargin: const EdgeInsets.all(double.infinity),
            minScale: 0.1,
            maxScale: 8,
            child: const SizedBox(
              width: 3000,
              height: 3000,
              child: ColoredBox(color: Color(0xFFFFFFFF)),
            ),
          ),
        ),
      ]),
    ));
    await tester.pump();
    final TestGesture g = await tester.startGesture(
      const Offset(100, 100),
      kind: PointerDeviceKind.stylus,
    );
    for (int i = 1; i <= 8; i++) {
      await g.moveTo(Offset(100.0 + i * 8, 100 + i * 2.0));
      await tester.pump();
    }
    await g.up();
    await tester.pumpAndSettle();
    final ui.Offset pan = ui.Offset(tx.value.getRow(0)[3], tx.value.getRow(1)[3]);
    // ignore: avoid_print
    print('PDFPAGE control pan=' + pan.toString());
    expect(pan, isNot(ui.Offset.zero),
      reason: '对照组没动 ⟹ 上面那条断言恒真，测不出任何东西');
  });

  test('4. 静态守卫：宿主把同一个判据交给 pdfrx，并在工具变化时重建', () {
    final File f = File('lib/hybrid_main.dart');
    expect(f.existsSync(), isTrue, reason: '在 app/ 目录下跑');
    final String body = f.readAsStringSync();
    // ① 宿主**不许**再关 pdfrx 的页面平移（那是整幅 viewer 的开关）。
    expect(body.contains('panEnabled:'), isFalse,
        reason: '又全局关掉页面平移 ⟹ 页外空白也拖不动（用户实测）');
    // ② 判据变化必须重建：这两个宿主门与缓存的 PdfViewerParams 只在重建时重算。
    final int onInk = body.indexOf('void _onInkChanged() {');
    expect(onInk, greaterThan(0), reason: '_onInkChanged 不见了');
    final String hook = body.substring(onInk, onInk + 1200);
    expect(hook.contains('effectiveTool'), isTrue,
        reason: '工具变化时没重建 ⟹ 门停在旧判据上（笔尾一翻面就漏）');
    expect(hook.contains('_pdfParams.clear()'), isTrue,
        reason: 'PdfViewerParams 是按窗格缓存的，不清就是旧 panEnabled');
  });

  testWidgets('5. 页外空白：拖动落在「显示页面」的矩形之外 ⟹ 页面照常平移',
      (WidgetTester tester) async {
    final InkController c = InkController()
      ..tool = InkTool.eraser
      ..enabled = true;
    final TransformationController tx = TransformationController();
    await tester.pumpWidget(MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 800,
          height: 800,
          child: Stack(children: <Widget>[
            Positioned.fill(
              child: InteractiveViewer(
                transformationController: tx,
                constrained: false,
                boundaryMargin: const EdgeInsets.all(double.infinity),
                minScale: 0.1,
                maxScale: 8,
                child: const SizedBox(
                  width: 3000,
                  height: 3000,
                  child: ColoredBox(color: Color(0xFFFFFFFF)),
                ),
              ),
            ),
            // 墨层只盖住**显示出来的那一页**（左上 300×300），其余是舞台留白。
            Positioned(
              left: 0,
              top: 0,
              width: 300,
              height: 300,
              child: PagedInkLayer(
                controller: c,
                pageIndex: 0,
                pane: 1,
                scale: 1,
                inkColor: const Color(0xFF111111),
                accent: const Color(0xFFD97706),
              ),
            ),
          ]),
        ),
      ),
    ));
    await tester.pump();
    final TestGesture g = await tester.startGesture(const Offset(500, 500),
        kind: PointerDeviceKind.stylus);
    for (int i = 1; i <= 8; i++) {
      await g.moveTo(Offset(500.0 + i * 10, 500));
      await tester.pump();
    }
    await g.up();
    await tester.pumpAndSettle();
    final ui.Offset pan =
        ui.Offset(tx.value.getRow(0)[3], tx.value.getRow(1)[3]);
    // ignore: avoid_print
    print('PDFPAGE outside pan=' + pan.toString());
    expect(pan, isNot(ui.Offset.zero),
        reason: '页外空白也拖不动 ⟹ 又回到「全局关掉平移」那个错');
  });
}
