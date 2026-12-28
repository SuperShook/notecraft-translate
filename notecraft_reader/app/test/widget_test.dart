import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft/main.dart';
import 'package:notecraft/app_shell.dart';

void main() {
  testWidgets('外壳能构建出来，且默认落在开始页', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const NotecraftApp());
    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.takeException(), isNull);
    expect(find.text('Notecraft'), findsOneWidget);
    // 开始页就是落点：三个区的入口卡都得在
    expect(find.byType(HomeShell), findsOneWidget);
    expect(find.text('书架'), findsWidgets);
    expect(find.text('工作区'), findsWidgets);
    expect(find.text('复习卡片'), findsWidgets);
  });
}
