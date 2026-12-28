// 目录面板：三种目录共用同一套壳与行，长相必须一致。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/theme/reader_chrome.dart';
import 'package:notecraft/reader/toc/toc_panel.dart';

Widget _host(Widget child) => MaterialApp(
      home: Scaffold(
        body: Row(children: <Widget>[child, const Expanded(child: SizedBox())]),
      ),
    );

void main() {
  const Chrome c = Chrome(false);

  testWidgets('面板定宽 272（开关目录时舞台不横向跳）', (WidgetTester t) async {
    await t.pumpWidget(_host(TocPanelShell(
      chrome: c,
      header: '目录 · 3 条',
      onClose: () {},
      child: const SizedBox(),
    )));
    expect(t.getSize(find.byType(TocPanelShell)).width, kTocPanelWidth);
  });

  testWidgets('目录为空时不给「导入到笔记」按钮', (WidgetTester t) async {
    await t.pumpWidget(_host(TocPanelShell(
      chrome: c,
      header: '目录',
      onClose: () {},
      child: const SizedBox(),
    )));
    expect(find.byIcon(Icons.playlist_add), findsNothing);
  });

  testWidgets('有目录时给「导入到笔记」，点了真的回调', (WidgetTester t) async {
    int n = 0;
    await t.pumpWidget(_host(TocPanelShell(
      chrome: c,
      header: '目录 · 3 条',
      onClose: () {},
      onImport: () => n++,
      child: const SizedBox(),
    )));
    await t.tap(find.byIcon(Icons.playlist_add));
    expect(n, 1);
  });

  testWidgets('关闭按钮走回调，面板不自己改宿主状态', (WidgetTester t) async {
    int closed = 0;
    await t.pumpWidget(_host(TocPanelShell(
      chrome: c,
      header: '目录',
      onClose: () => closed++,
      child: const SizedBox(),
    )));
    await t.tap(find.byIcon(Icons.close));
    expect(closed, 1);
  });

  testWidgets('当前项用强调色加粗，非当前项用墨色常规', (WidgetTester t) async {
    await t.pumpWidget(_host(Column(children: <Widget>[
      TocRow(chrome: c, label: '第一章', level: 0, current: true, onTap: () {}),
      TocRow(chrome: c, label: '第二章', level: 0, current: false, onTap: () {}),
    ])));
    final Text cur = t.widget<Text>(find.text('第一章'));
    final Text other = t.widget<Text>(find.text('第二章'));
    expect(cur.style?.color, c.accent);
    expect(cur.style?.fontWeight, FontWeight.w700);
    expect(other.style?.color, c.ink);
    expect(other.style?.fontWeight, FontWeight.w400);
  });

  testWidgets('层级越深缩进越大（14 + level*13）', (WidgetTester t) async {
    // **必须给一个定宽**：Column 默认居中，而 TocRow 的 Container 宽度按内容撑，
    // 居中会把「更宽的那一行」往左推，正好抵消掉一半缩进（实测差 13 而非 26）。
    // 真实使用里 TocRow 在 ListView 里是撑满面板宽度的，定宽 + stretch 才还原那个条件。
    await t.pumpWidget(_host(SizedBox(
      width: kTocPanelWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TocRow(chrome: c, label: 'L0', level: 0, current: false, onTap: () {}),
          TocRow(chrome: c, label: 'L2', level: 2, current: false, onTap: () {}),
        ],
      ),
    )));
    // 量 Text 的左边界：padding 在 Container 上，Text 从 padding 之后开始，
    // 所以两个 Text 的 dx 之差就是缩进之差。
    final double x0 = t.getTopLeft(find.text('L0')).dx;
    final double x2 = t.getTopLeft(find.text('L2')).dx;
    expect(x2 - x0, 26.0);
  });
}