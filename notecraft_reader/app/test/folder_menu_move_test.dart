// 「移动到文件夹…」「复制到文件夹…」两条右键动作的接线测试。
//
// 钉三件事：
//   ① 这两项只在**笔记本**的菜单里。文件夹的「在哪一层」是 parentId，没有
//      「同时属于两个文件夹」这回事，复制一项无从谈起；
//   ② 选完文件夹之后归属真的变了（数据层那三个函数真被接上了）；
//   ③ 「不放进任何文件夹」只在移动那一档 —— 复制到「哪儿都不放」是空动作。
//
// 菜单挂在 overlay 上：同一个用例里连着右键两次，第二次会打在遮罩上，
// 所以每次都要先关掉菜单（点外面）再开下一个。
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft/demo/shelf_area.dart';
import 'package:notecraft/demo/tokens.dart';

Widget host(Widget child) => MaterialApp(
  theme: noteTheme(NoteTokens.light, Brightness.light),
  darkTheme: noteTheme(NoteTokens.dark, Brightness.dark),
  home: Scaffold(body: child),
);

/// 某一格的外框（标签文本的 DragTarget 祖先）—— 与 folder_nesting_test 同款。
Finder tileOf(String label) {
  for (final Element e in find.text(label).evaluate()) {
    final Finder hit = find.ancestor(
      of: find.byElementPredicate((Element x) => x == e),
      matching: find.byWidgetPredicate((Widget w) => w is DragTarget),
    );
    if (hit.evaluate().isNotEmpty) return hit.first;
  }
  throw StateError('这一格不是落点：$label');
}

/// 按名字取笔记本。书架上的「书」其实是笔记本（见 library_data 的 kBooks）。
Nb book(String title) => kBooks.firstWhere((Nb b) => b.title == title);

/// 选择器里的那一行：书架背后也有同名文字，必须限定在对话框里找。
Finder pickRow(String name) => find.descendant(of: find.byType(Dialog), matching: find.text(name));

void main() {
  setUp(resetDemoState);
  tearDown(resetDemoState);

  Future<void> pumpShelf(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host(ShelfArea(onGoArea: (_) {})));
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 右键点某一格，把菜单弹出来。
  Future<void> openMenu(WidgetTester tester, String label) async {
    await tester.tap(tileOf(label), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
  }

  Future<void> closeMenu(WidgetTester tester) async {
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
  }

  /// 右键 → 点某一项 → 在选择器里选一行。
  Future<void> pickInMenu(WidgetTester tester, String label, String action, String row) async {
    await openMenu(tester, label);
    await tester.tap(find.text(action));
    await tester.pumpAndSettle();
    await tester.tap(pickRow(row));
    await tester.pumpAndSettle();
  }

  /// 让提示条自己超时消失：留着没触发的 Timer，testWidgets 收尾会报错。
  Future<void> flushToast(WidgetTester tester) => tester.pump(const Duration(seconds: 3));

  testWidgets('笔记本的右键菜单里有这两项，文件夹的菜单里没有', (WidgetTester tester) async {
    await pumpShelf(tester);

    await openMenu(tester, '尼采研究');
    expect(find.text('打开'), findsOneWidget, reason: '先确认菜单真弹出来了');
    expect(find.text('移动到文件夹…'), findsOneWidget);
    expect(find.text('复制到文件夹…'), findsOneWidget);
    await closeMenu(tester);

    await openMenu(tester, '物理教材');
    expect(find.text('打开'), findsOneWidget, reason: '先确认菜单真弹出来了');
    expect(find.text('移动到文件夹…'), findsNothing);
    expect(find.text('复制到文件夹…'), findsNothing);
    await closeMenu(tester);
  });

  testWidgets('移动到文件夹…：选一个文件夹 → 只属于它', (WidgetTester tester) async {
    await pumpShelf(tester);
    expect(book('尼采研究').folderIds, <String>['phil']);

    await pickInMenu(tester, '尼采研究', '移动到文件夹…', '物理教材');

    expect(book('尼采研究').folderIds, <String>['phys']);
    expect(find.textContaining('已移动到「物理教材」'), findsOneWidget);
    expect(
      find.descendant(of: tileOf('物理教材'), matching: find.text('3 本')),
      findsOneWidget,
      reason: '界面上那一格的计数当场就变',
    );
    await flushToast(tester);
  });

  testWidgets('移动到文件夹…：已经在里面了 → 一个字节都不改，但要说一句', (WidgetTester tester) async {
    await pumpShelf(tester);
    // 量子力学只属于物理教材：再往那儿移一次不会改变任何东西。
    expect(book('量子力学').folderIds, <String>['phys']);

    await pickInMenu(tester, '量子力学', '移动到文件夹…', '物理教材');

    expect(book('量子力学').folderIds, <String>['phys']);
    expect(find.textContaining('已经在「物理教材」里了'), findsOneWidget);
    await flushToast(tester);
  });

  testWidgets('移动到文件夹…：选「不放进任何文件夹」→ 归属清空', (WidgetTester tester) async {
    await pumpShelf(tester);
    expect(book('尼采研究').folderIds, <String>['phil']);

    await pickInMenu(tester, '尼采研究', '移动到文件夹…', '不放进任何文件夹');

    expect(book('尼采研究').folderIds, isEmpty);
    expect(find.textContaining('移出所有文件夹'), findsOneWidget);
    await flushToast(tester);
  });

  testWidgets('复制到文件夹…：两处都有，且没有「不放进任何文件夹」那一档', (WidgetTester tester) async {
    await pumpShelf(tester);
    expect(book('尼采研究').folderIds, <String>['phil']);

    await openMenu(tester, '尼采研究');
    await tester.tap(find.text('复制到文件夹…'));
    await tester.pumpAndSettle();
    // 复制到「哪儿都不放」是个空动作：这一档根本不该出现。
    expect(find.text('不放进任何文件夹'), findsNothing);
    expect(pickRow('物理教材'), findsOneWidget);

    await tester.tap(pickRow('物理教材'));
    await tester.pumpAndSettle();

    expect(book('尼采研究').folderIds.length, 2);
    expect(book('尼采研究').folderIds, containsAll(<String>['phil', 'phys']));
    expect(find.textContaining('已复制到「物理教材」'), findsOneWidget);
    await flushToast(tester);
  });

  testWidgets('选择器里点「取消」→ 归属不变、也不提示', (WidgetTester tester) async {
    await pumpShelf(tester);

    await openMenu(tester, '尼采研究');
    await tester.tap(find.text('移动到文件夹…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(book('尼采研究').folderIds, <String>['phil']);
    expect(find.textContaining('已移动到'), findsNothing);
    expect(find.textContaining('已经在'), findsNothing);
  });
}
