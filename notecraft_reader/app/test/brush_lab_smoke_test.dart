import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/brush_lab.dart';

void main() {
  testWidgets('实验台能构建并绘制，不抛异常', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: BrushLabPage()));
    // 噪声纹理是异步生成的，给它机会完成再画一次。
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();

    expect(find.text('笔刷实验台 · 阶段 0'), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);

    // 切一次纹理开关，确保重绘路径也不炸。
    await tester.tap(find.byType(Switch).last);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
