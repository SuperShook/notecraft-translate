// 搜索窗的验收测试。
//
// 这里钉住的是「界面能不能把索引里的东西翻译成人话」这一层 ——
// 索引本身的正确性在 packages/notecraft_core/test/search_test.dart 里已经钉过了。
//
// 四条必测：
//   1. 种子摘录真的进了库（否则后面全是空跑）；
//   2. 搜子块批注能回到父级卡片（索引只记 blockId，父级要自己找）；
//   3. 单字查询要说出「只查书名与标签」这句话（不说用户以为搜坏了）；
//   4. 防抖：连打几个字只跑最后一次。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft_core/notecraft_core.dart';

import 'package:notecraft/app_shell.dart';
import 'package:notecraft/demo/detail_window.dart';
import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft/demo/search_window.dart';
import 'package:notecraft/demo/tokens.dart';

Widget host(Widget child) => MaterialApp(
      theme: noteTheme(NoteTokens.light, Brightness.light),
      home: Scaffold(body: child),
    );

/// 打开搜索窗并等防抖过去。
Future<void> openSearch(WidgetTester tester, {String? query}) async {
  searchWindow.show(query: query);
  await tester.pumpWidget(host(const SearchLayer()));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUp(() {
    resetDemoState();
    searchWindow.hide();
    detailWindows.closeAll();
  });
  tearDown(() {
    searchWindow.hide();
    detailWindows.closeAll();
    resetDemoState();
  });

  group('种子摘录', () {
    test('装进了库里，且每张卡片都有自己的大纲节点', () {
      final List<Markup> all = hub.lib.allMarkups.toList();
      expect(all.length, 12);
      // addTextExcerpt 会顺带建大纲节点；节点数与摘录数必须对得上，
      // 否则详情窗的大纲会漏条目。
      final int nodes = hub.lib.notebooks.fold<int>(
          0, (int a, Notebook nb) => a + nb.outline.length);
      expect(nodes, 12);
    });

    test('时间戳是固定的 —— 同一份种子跑两遍，排序完全一致', () {
      List<DateTime> stamps() => hub.lib.allMarkups
          .map((Markup m) => m.updated)
          .toList()
        ..sort();
      final List<DateTime> a = stamps();
      resetDemoState();
      expect(stamps(), a);
    });
  });

  group('搜索窗', () {
    testWidgets('开着的时候画出来，关着的时候什么都不占', (WidgetTester tester) async {
      await tester.pumpWidget(host(const SearchLayer()));
      expect(find.text('搜索'), findsNothing);

      searchWindow.show();
      await tester.pump();
      expect(find.text('搜索'), findsOneWidget);

      searchWindow.hide();
      await tester.pump();
      expect(find.text('搜索'), findsNothing);
    });

    testWidgets('搜笔记本名能搜到，点它开详情窗并关掉搜索窗',
        (WidgetTester tester) async {
      await openSearch(tester, query: '量子力学');

      // 注意：搜索框里现在也是「量子力学」这几个字（EditableText 同样会被
      // find.text 命中），所以要点的是结果列表里那一个。
      final Finder hit = find.descendant(
        of: find.byType(ListView),
        matching: find.text('量子力学'),
      );
      expect(hit, findsOneWidget);
      expect(find.text('笔记本'), findsOneWidget);

      await tester.tap(hit);
      await tester.pump();

      expect(detailWindows.open.length, 1);
      expect(searchWindow.isOpen, isFalse);
    });

    testWidgets('搜子块批注能回到父级卡片，显示的是批注原文',
        (WidgetTester tester) async {
      // 「分权学说」只出现在子块批注里，父级原文没有这三个字。
      await openSearch(tester, query: '分权学说');

      // 命中在子块上，但标题必须是父级那张卡片所在的笔记本。
      expect(find.text('政治学导论'), findsOneWidget);
      expect(find.textContaining('谁最终解释'), findsOneWidget);
      expect(find.text('摘录原文'), findsOneWidget);
    });

    testWidgets('搜标签进「标签」组', (WidgetTester tester) async {
      await openSearch(tester, query: '重点');

      expect(find.text('标签'), findsOneWidget);
      expect(find.textContaining('在「'), findsWidgets);
    });

    testWidgets('文件夹自成一组建出来，不混在笔记本里', (WidgetTester tester) async {
      await openSearch(tester, query: '物理');

      // 文件夹的 meta 也是 SearchKind.meta，早先被塞进「笔记本」组，
      // 看起来像「文件夹是笔记本的一种」—— 现在它有自己的一组。
      expect(find.text('文件夹'), findsOneWidget);
      expect(find.text('物理教材'), findsOneWidget);
      // 副标题是里面有几本，而不是干巴巴的「文件夹」三个字。
      expect(find.text('2 本'), findsOneWidget);
    });

    testWidgets('单字查询要说出「只查书名与标签」', (WidgetTester tester) async {
      await openSearch(tester, query: '制');

      expect(find.text('单字搜索只查书名与标签'), findsOneWidget);
      // 单字不进摘录域：摘录原文里虽然有「制」，也不该冒出来。
      expect(find.text('摘录原文'), findsNothing);
    });

    testWidgets('搜不到时说清楚是没搜到', (WidgetTester tester) async {
      await openSearch(tester, query: '这本书根本不存在');

      expect(find.textContaining('没有找到'), findsOneWidget);
    });

    testWidgets('防抖：连打几个字只按最后一次查', (WidgetTester tester) async {
      await openSearch(tester);

      await tester.enterText(find.byType(TextField), '制');
      await tester.pump(const Duration(milliseconds: 100));
      // 100ms 时防抖还没到点，提示行不该已经出现。
      expect(find.text('单字搜索只查书名与标签'), findsNothing);

      await tester.enterText(find.byType(TextField), '制度执行力');
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('单字搜索只查书名与标签'), findsNothing);
      expect(find.textContaining('照样成立'), findsOneWidget);
    });

    testWidgets('顶栏那个搜索框点下去会真的打开搜索窗', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(const NotecraftApp());
      await tester.pump(const Duration(milliseconds: 400));
      expect(searchWindow.isOpen, isFalse);

      await tester.tap(find.text('搜索书籍、笔记、工作区…').first);
      await tester.pump(const Duration(milliseconds: 400));

      expect(searchWindow.isOpen, isTrue);
    });

    testWidgets('清空按钮把结果收回空态', (WidgetTester tester) async {
      await openSearch(tester, query: '合理估值');
      expect(find.text('摘录原文'), findsOneWidget);

      await tester.tap(find.byTooltip('清空'));
      await tester.pump();

      expect(find.text('摘录原文'), findsNothing);
      expect(find.text('搜笔记本、标签、摘录原文'), findsOneWidget);
    });
  });
}