// PDF 页上的橡皮：**墨层认领指针**，页面矩阵不许动。
//
// 用户实测：「PDF 里橡皮擦会把页面拖走」。根因（宿主门写错了判据）：
//   ignoring: !(_pagedRouting.ink && _ink.enabled)
// 而 _ink.enabled = penLayerActive(tool) = tool.drawsInk —— **橡皮 drawsInk 为 false**
// ⟹ 拿橡皮时整个墨层被 IgnorePointer，指针落到下面的 pdfrx InteractiveViewer 上，
// 于是一边擦、一边把页面拖着平移。
//
// 历史修复（e7b9f4d / 5dcdf3d）：两个宿主门都读 pagedPointerRouting(_ink.effectiveTool).ink，
// 且去掉 _ink.enabled 这一项。第一个用例是静态守卫，防止再退回旧写法。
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
      points: <ui.Offset>[for (int i = 0; i <= 60; i++) ui.Offset(20 + i * 4.0, 100)],
      pressures: <double>[for (int i = 0; i <= 60; i++) 0.6],
      width: 6,
    );

void main() {
  test('1. 静态守卫：PDF 两个宿主门读 effectiveTool，不许再看 _ink.enabled', () {
    final File f = File('lib/hybrid_main.dart');
    expect(f.existsSync(), isTrue, reason: '在 app/ 目录下跑');
    final List<String> lines = f.readAsLinesSync();
    bool isComment(String s) =>
        s.trimLeft().startsWith('//') || s.trimLeft().startsWith('///');

    // ① 判据本身必须从 effectiveTool 派生（橡皮态才算得进去）。
    final int getter = lines.indexWhere((String l) =>
        l.contains('PagedPointerRouting get _pagedRouting'));
    expect(getter, greaterThan(0), reason: '_pagedRouting 这个唯一判据不见了');
    final String getterBody = lines
        .skip(getter)
        .take(3)
        .where((String l) => !isComment(l))
        .join(' ');
    // ignore: avoid_print
    print('PDFCLAIM getter=$getterBody');
    expect(getterBody, contains('_ink.effectiveTool'),
        reason: '按工具栏的 tool 判 ⟹ 设备橡皮态下墨层被让开，拖动落到 viewer 上');

    // ② 所有 ignoring 表达式里不许再出现 _ink.enabled（正是那个把橡皮门关掉的项）。
    final List<int> stale = <int>[];
    for (int i = 0; i < lines.length; i++) {
      if (isComment(lines[i])) continue;
      if (!lines[i].contains('_pagedRouting')) continue;
      if (lines[i].contains('_ink.enabled')) stale.add(i + 1);
    }
    expect(stale, isEmpty,
        reason: '这些行的宿主门还带着 _ink.enabled（橡皮时整层被忽略）：$stale');

    // ③ PDF 墨层与标记层的门必须是互补的一对（同一判据的两个方向）。
    expect(lines.any((String l) => l.contains('ignoring: !_pagedRouting.ink')),
        isTrue, reason: 'PDF 墨层门');
    expect(lines.any((String l) => l.contains('ignoring: _pagedRouting.ink')),
        isTrue, reason: 'PDF 标记层门');
  });

  test('2. 判据：橡皮吃指针，与笔模式开关无关', () {
    // 橡皮：即使笔模式关着（鼠标/选择档），墨层也必须接指针。
    expect(pagedPointerRouting(InkTool.eraser).ink, isTrue);
    expect(pagedPointerRouting(InkTool.eraser).selection, isFalse);
    // 选择类工具相反：它接，墨层让开。
    expect(pagedPointerRouting(InkTool.select).ink, isFalse);
    expect(pagedPointerRouting(InkTool.select).selection, isTrue);
    // 产墨工具：墨层接。
    expect(pagedPointerRouting(InkTool.pen).ink, isTrue);
  });

  testWidgets('3. PDF 页上 stylus 按下拖动：墨层认领指针，页面矩阵不变', (WidgetTester tester) async {
    final InkController c = InkController()
      // 用户现场：工具条还停在「选择」，橡皮是笔尾换过来的；笔模式开关是关的。
      ..tool = InkTool.select
      ..enabled = false
      ..deviceEraser = true
      ..eraserMode = EraserMode.block;
    c.commit(_line());

    ui.Offset pagePan = ui.Offset.zero;
    await tester.pumpWidget(MaterialApp(
      home: Stack(children: <Widget>[
        // 页面本身（pdfrx 的 InteractiveViewer 在这里）：自己平移。
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanUpdate: (DragUpdateDetails d) => pagePan += d.delta,
            child: const ColoredBox(color: Color(0xFFFFFFFF)),
          ),
        ),
        // 墨层。宿主门与 hybrid_main 里那条**同一个表达式**。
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
      ]),
    ));
    await tester.pump();

    // stylus 按下 → 横拖过那条墨 → 抬起。
    final TestGesture g = await tester.startGesture(
      const Offset(100, 100),
      kind: PointerDeviceKind.stylus,
    );
    for (int i = 1; i <= 6; i++) {
      await g.moveTo(Offset(100.0 + i * 8, 100));
      await tester.pump();
    }
    await g.up();
    await tester.pumpAndSettle();

    // ignore: avoid_print
    print('PDFCLAIM pagePan=$pagePan strokes=${c.strokes.length} '
        'tool=${c.tool.name} effective=${c.effectiveTool.name} enabled=${c.enabled}');
    expect(pagePan, ui.Offset.zero,
        reason: '页面的平移量必须一动不动（橡皮在擦，不是在拖页面）');
    // 单条 61 点的笔迹：被扫到的点必须真的没了（点数减少），而不是「挂了形状」。
    expect(c.strokes.fold<int>(0, (int a, Stroke s) => a + s.points.length),
        lessThan(61), reason: '这一拖必须真的把墨抠掉一段（墨层认领到了指针）');
  });
}
