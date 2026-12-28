// 设置窗（app/lib/demo/settings_window.dart）的验收测试。
//
// 这里钉住三件事：
// ① 没有落盘能力时（网页版 stub，或桌面版探测不到可写目录）这扇窗照样能开，
//    显示「未启用 / 未知」而不是抛异常 —— 用户看的就是这个状态；
// ② 有库文件时把真实路径显示出来，写盘状态（次数/时间/错误）看得见；
// ③ 「立即保存」真的写盘、「重新载入」真的把盘上的内容读回来盖掉内存。
//
// 所有用例都在临时目录里跑：LibraryFile 的默认位置是用户真实的库文件，
// 测试绝不能碰到它。

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft/data/library_file.dart';
import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft/demo/settings_window.dart';
import 'package:notecraft/demo/tokens.dart';

Directory? tmp;

Widget host(Widget child) => MaterialApp(
  theme: noteTheme(NoteTokens.light, Brightness.light),
  home: Scaffold(body: child),
);

/// 窗里的值是 SelectableText（方便用户复制路径），按内容找它。
Finder textPart(String part) => find.byWidgetPredicate((Widget w) {
  if (w is Text) return (w.data ?? '').contains(part);
  if (w is SelectableText) return (w.data ?? '').contains(part);
  return false;
});

void main() {
  setUp(() {
    settingsWindow.hide();
    LibraryFile.detachForTest();
    LibraryFile.overrideDirectoryForTest(null);
    LibraryFile.resetWriteCountForTest();
    resetDemoState();
  });

  tearDown(() {
    settingsWindow.hide();
    LibraryFile.failWritesForTest(false);
    LibraryFile.detachForTest();
    LibraryFile.overrideDirectoryForTest(null);
    final Directory? d = tmp;
    if (d != null && d.existsSync()) d.deleteSync(recursive: true);
    tmp = null;
  });

  testWidgets('没有库文件时：显示未启用与错误，不抛异常、窄窗口也不炸', (
    WidgetTester tester,
  ) async {
    tmp = Directory.systemTemp.createTempSync('notecraft-set-');
    // 把「一个已存在的文件」当库目录交进去 —— 探测必然失败，
    // 局面和网页版 stub、以及桌面版找不到可写目录时完全一样。
    final File blocker = File(
      '${tmp!.path}${Platform.pathSeparator}not-a-dir.txt',
    )..writeAsStringSync('x');
    LibraryFile.overrideDirectoryForTest(blocker.path);

    expect(LibraryFile.path, isNull);

    // 顺便压一个比最小窗口还小的视口，证明这扇窗挤得下。
    tester.view.physicalSize = const Size(400, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(host(const Stack(children: <Widget>[SettingsLayer()])));
    settingsWindow.show();
    await tester.pumpAndSettle();

    expect(settingsWindow.isOpen, isTrue);
    expect(textPart('设置'), findsWidgets);
    expect(textPart('未启用'), findsWidgets); // 「库文件」与「自动落盘」两行
    expect(textPart('还没写过盘'), findsOneWidget); // 本次运行确实一次都没写
    expect(textPart('不可写'), findsOneWidget); // 探测失败的原因看得见
    expect(tester.takeException(), isNull);
  });

  testWidgets('有库文件时：显示路径，「立即保存」写盘、「重新载入」读回来', (
    WidgetTester tester,
  ) async {
    tmp = Directory.systemTemp.createTempSync('notecraft-set-');
    LibraryFile.overrideDirectoryForTest(tmp!.path);
    // 先 attach 干净库当基线，再改库 —— 顺序反了 flush 会正确地什么都不做。
    LibraryFile.attach(() => hub.lib);
    LibraryFile.resetWriteCountForTest();

    expect(LibraryFile.path, isNotNull);
    final String path = LibraryFile.path!;

    setRating(kBooks.first, 4); // 内存里改一处没写盘的改动

    await tester.pumpWidget(host(const Stack(children: <Widget>[SettingsLayer()])));
    settingsWindow.show();
    await tester.pumpAndSettle();

    expect(textPart(path), findsOneWidget);
    expect(textPart('已接上'), findsOneWidget);
    expect(textPart('本次运行还没写过盘'), findsOneWidget);

    // ① 立即保存：真的落盘
    await tester.tap(find.text('立即保存'));
    await tester.pumpAndSettle();

    expect(textPart('已写入库文件'), findsOneWidget);
    expect(LibraryFile.writeCount, 1);
    final File disk = File(path);
    expect(disk.existsSync(), isTrue);
    expect(disk.readAsStringSync(), contains('"version"'));

    // ② 重新载入：盘上的内容把内存盖回去（刚才存的是 4 星）
    setRating(kBooks.first, 2);
    expect(kBooks.first.rating, 2);

    await tester.tap(find.text('重新载入'));
    await tester.pumpAndSettle();

    expect(textPart('已从磁盘重新载入'), findsOneWidget);
    expect(kBooks.first.rating, 4);
    expect(tester.takeException(), isNull);

    // attach 会起一条 1200ms 的周期定时器；它在 fake async 里不会自己停，
    // 留着它 testWidgets 收尾会报「A Timer is still pending」。测试结束前掐掉。
    LibraryFile.detachForTest();
  });

  testWidgets('写盘失败时：窗口显示失败原因，不抛异常', (WidgetTester tester) async {
    tmp = Directory.systemTemp.createTempSync('notecraft-set-');
    LibraryFile.overrideDirectoryForTest(tmp!.path);
    LibraryFile.attach(() => hub.lib);
    LibraryFile.resetWriteCountForTest();
    setRating(kBooks.first, 3);
    LibraryFile.failWritesForTest(true); // 模拟磁盘写不进去

    await tester.pumpWidget(host(const Stack(children: <Widget>[SettingsLayer()])));
    settingsWindow.show();
    await tester.pumpAndSettle();

    await tester.tap(find.text('立即保存'));
    await tester.pumpAndSettle();

    // 按钮下面那行反馈以「写盘失败：」开头；「上次错误」那一行的正文是
    // '写 <路径> 失败：…'，两者的前缀不同，所以这里能精确挑出反馈行。
    expect(textPart('写盘失败：'), findsOneWidget);
    // 「上次错误」一行要显示的是这条真实原因，而不是本来的「无」。
    expect(textPart('测试注入的写盘失败'), findsWidgets);
    expect(LibraryFile.lastError, isNotNull);
    expect(tester.takeException(), isNull);

    LibraryFile.detachForTest(); // 同上：别把周期定时器留给收尾检查
  });
}
