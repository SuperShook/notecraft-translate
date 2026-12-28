// 设置面板的两种行：步进器的边界、滑轨的百分比显示。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/settings/settings_rows.dart';
import 'package:notecraft/reader/theme/reader_chrome.dart';

const Chrome _c = Chrome(false);

Widget _host(Widget child) => MaterialApp(
      home: Scaffold(body: SizedBox(width: 400, child: child)),
    );

void main() {
  testWidgets('zeroOff 且值为 0 时显示「关闭」，不是 0 ms', (WidgetTester t) async {
    await t.pumpWidget(_host(DwellStepRow(
      chrome: _c,
      label: '停留',
      hint: '说明',
      value: 0,
      minMs: 300,
      maxMs: 2000,
      zeroOff: true,
      onChange: (_) {},
    )));
    expect(find.text('关闭'), findsOneWidget);
    expect(find.text('0 ms'), findsNothing);
  });

  testWidgets('到下限时减号禁用', (WidgetTester t) async {
    await t.pumpWidget(_host(DwellStepRow(
      chrome: _c,
      label: '停留',
      hint: '说明',
      value: 300,
      minMs: 300,
      maxMs: 2000,
      zeroOff: false,
      onChange: (_) {},
    )));
    final IconButton minus = t.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.remove_circle_outline));
    expect(minus.onPressed, isNull);
  });

  testWidgets('到上限时加号禁用', (WidgetTester t) async {
    await t.pumpWidget(_host(DwellStepRow(
      chrome: _c,
      label: '停留',
      hint: '说明',
      value: 2000,
      minMs: 300,
      maxMs: 2000,
      zeroOff: false,
      onChange: (_) {},
    )));
    final IconButton plus = t.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.add_circle_outline));
    expect(plus.onPressed, isNull);
  });

  testWidgets('从「关闭」往上加直接跳到下限，不停在 0 与下限之间', (WidgetTester t) async {
    int got = -1;
    await t.pumpWidget(_host(DwellStepRow(
      chrome: _c,
      label: '停留',
      hint: '说明',
      value: 0,
      minMs: 300,
      maxMs: 2000,
      zeroOff: true,
      onChange: (int v) => got = v,
    )));
    await t.tap(find.widgetWithIcon(IconButton, Icons.add_circle_outline));
    expect(got, 300);
  });

  testWidgets('滑轨 0 显示「不压暗」，非 0 显示百分比', (WidgetTester t) async {
    await t.pumpWidget(_host(PercentSliderRow(
        chrome: _c, value: 0, onChange: (_) {})));
    expect(find.text('不压暗'), findsOneWidget);
    await t.pumpWidget(_host(PercentSliderRow(
        chrome: _c, value: 0.3, onChange: (_) {})));
    expect(find.text('30%'), findsWidgets);
  });
}