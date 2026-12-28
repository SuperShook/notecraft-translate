// 底栏是纯展示组件：只读传入的值，动作全走回调。
//
// 这个测试存在的理由就是「它能脱机泵起来」—— 宿主泵不起来（initState 就开
// WebView2 / pdfrx），所以「页码没数据时显示 —」「点翻页真的回调了」
// 这两条只能在组件这一层钉住。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/shell/bottom_bar.dart';
import 'package:notecraft/reader/theme/reader_chrome.dart';

Widget _host(Widget child) => MaterialApp(
      home: Scaffold(body: SizedBox(width: 600, child: child)),
    );

void main() {
  const Chrome c = Chrome(false);

  testWidgets('有页码时显示「当前 / 总数」', (WidgetTester t) async {
    await t.pumpWidget(_host(ReaderBottomBar(
      chrome: c,
      currentPage: 7,
      totalPages: 42,
      hint: '分页',
      onPrev: () {},
      onNext: () {},
      onJump: () {},
    )));
    expect(find.text('7 / 42'), findsOneWidget);
  });

  testWidgets('没有页码时显示破折号，不显示 0 / 0', (WidgetTester t) async {
    await t.pumpWidget(_host(ReaderBottomBar(
      chrome: c,
      currentPage: null,
      totalPages: null,
      hint: '连续流',
      onPrev: () {},
      onNext: () {},
      onJump: () {},
    )));
    expect(find.text('—'), findsOneWidget);
    expect(find.text('0 / 0'), findsNothing);
  });

  testWidgets('点翻页与跳转都真的回调', (WidgetTester t) async {
    int prev = 0, next = 0, jump = 0;
    await t.pumpWidget(_host(ReaderBottomBar(
      chrome: c,
      currentPage: 1,
      totalPages: 10,
      hint: '分页',
      onPrev: () => prev++,
      onNext: () => next++,
      onJump: () => jump++,
    )));
    await t.tap(find.byIcon(Icons.chevron_left));
    await t.tap(find.byIcon(Icons.chevron_right));
    await t.tap(find.text('跳转到页…'));
    expect(prev, 1);
    expect(next, 1);
    expect(jump, 1);
  });

  testWidgets('视图提示原样显示（双书两格档可以不同）', (WidgetTester t) async {
    await t.pumpWidget(_host(ReaderBottomBar(
      chrome: c,
      currentPage: 3,
      totalPages: 9,
      hint: '左右拆分',
      onPrev: () {},
      onNext: () {},
      onJump: () {},
    )));
    expect(find.text('左右拆分'), findsOneWidget);
  });

  testWidgets('ReaderIconButton 点亮时用强调色，否则用墨色', (WidgetTester t) async {
    await t.pumpWidget(_host(Column(children: <Widget>[
      ReaderIconButton(
          chrome: c, icon: Icons.star, tooltip: 'off', onTap: () {}),
      ReaderIconButton(
          chrome: c,
          icon: Icons.star,
          tooltip: 'on',
          onTap: () {},
          active: true),
    ])));
    final Iterable<Icon> icons = t.widgetList<Icon>(find.byIcon(Icons.star));
    expect(icons.length, 2);
    expect(icons.first.color, c.ink);
    expect(icons.last.color, c.accent);
  });
}