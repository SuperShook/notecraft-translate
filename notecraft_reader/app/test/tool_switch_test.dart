// 工具条底部开关：开关状态只靠颜色表达，尺寸位置不变（用户裁定）。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/shell/tool_switch.dart';
import 'package:notecraft/reader/theme/reader_chrome.dart';

Widget _host(Widget child) =>
    MaterialApp(home: Scaffold(body: Column(children: <Widget>[child])));

void main() {
  const Chrome c = Chrome(false);

  testWidgets('关：图标用次要色；开：图标用强调色', (WidgetTester t) async {
    await t.pumpWidget(_host(ReaderToolSwitch(
        chrome: c, icon: Icons.touch_app, tooltip: 'off', active: false, onTap: () {})));
    expect(t.widget<Icon>(find.byIcon(Icons.touch_app)).color, c.muted);
    await t.pumpWidget(_host(ReaderToolSwitch(
        chrome: c, icon: Icons.touch_app, tooltip: 'on', active: true, onTap: () {})));
    expect(t.widget<Icon>(find.byIcon(Icons.touch_app)).color, c.accent);
  });

  testWidgets('开与关的点击区尺寸一致（只有颜色变）', (WidgetTester t) async {
    await t.pumpWidget(_host(ReaderToolSwitch(
        chrome: c, icon: Icons.touch_app, tooltip: 'a', active: false, onTap: () {})));
    final Size off = t.getSize(find.byType(SizedBox).last);
    await t.pumpWidget(_host(ReaderToolSwitch(
        chrome: c, icon: Icons.touch_app, tooltip: 'a', active: true, onTap: () {})));
    final Size on = t.getSize(find.byType(SizedBox).last);
    expect(off, on);
  });

  testWidgets('点一下真的回调', (WidgetTester t) async {
    int n = 0;
    await t.pumpWidget(_host(ReaderToolSwitch(
        chrome: c, icon: Icons.touch_app, tooltip: 'a', active: false, onTap: () => n++)));
    await t.tap(find.byIcon(Icons.touch_app));
    expect(n, 1);
  });
}