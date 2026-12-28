// Notecraft · 书架：两格头部的排序入口（+ 系统文件夹在界面上的表现）
//
// 上下两格各有一枚排序图标（在各自的视图切换按钮左边），点开都是下拉选择：
//   · 书籍那一格：五套方案（kSortLabels）；
//   · 文件夹那一格：只有两路可排（sortedFolders：sort==1 按名字，其余手动顺序），
//     所以只列「记忆位置 / 名称」——列出来点了不会有反应的项是在骗用户。
// 两枚和工具条上的 _SortChip 写的是**同一份状态**（filter.copyWith(sortMode:
// 'chip', sort: i)），所以点哪边、另一边都跟着变，不需要谁通知谁。
//
// 用例盯：① 选完真的按那个规则排；② 按钮只有一枚图标、当前方案名在 tooltip 里，
// 工具条那枚仍然带文字；③ 文件夹那枚只列两项；④ 视图切换格子够大；
// ⑤ 置顶压过排序规则（这条是「坑」，见下）；⑥ 系统文件夹不给上移/下移。
//
// ⚠️ 种子（照设计稿）里有三个置顶笔记本，而**置顶永远压过排序规则**。先把它们
// 清掉再去断言「第一本是字母序第一个」，否则那是在测置顶、不是在测排序 ——
// 同一条坑 demo_smoke_test.dart 里也踩过。
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft/demo/shelf_area.dart';
import 'package:notecraft/demo/tokens.dart';
import 'package:notecraft/demo/widgets.dart';

Widget host(Widget child) => MaterialApp(
  theme: noteTheme(NoteTokens.light, Brightness.light),
  darkTheme: noteTheme(NoteTokens.dark, Brightness.dark),
  home: Scaffold(body: child),
);

/// 书籍那一格头部那枚排序图标的抓手（产品代码里挂在 _SortIconButton 上）。
///
/// 不能只靠 tooltip 找：两格头部 + 工具条现在各有一枚「排序方式…」，
/// 按 tooltip 找会同时命中好几个 —— 所以给每一枚各一个 ValueKey。
const ValueKey<String> kSortHeadKey = ValueKey<String>('books-sort-head');
const ValueKey<String> kFolderSortHeadKey = ValueKey<String>('folders-sort-head');

Finder sortHead() => find.byKey(kSortHeadKey);
Finder folderSortHead() => find.byKey(kFolderSortHeadKey);

/// 头部那枚按钮现在的 tooltip —— 按钮自己只剩一枚图标，当前方案名在这里。
String headTip(WidgetTester tester, Finder head) => tester
    .widget<Tooltip>(find.descendant(of: head, matching: find.byType(Tooltip)))
    .message!;

/// 把种子里所有置顶书都取消置顶。
void unpinAllBooks() {
  for (final Nb b in kBooks) {
    if (bookPinned(b)) togglePinBook(b);
  }
}

/// 某本书在书架上那一格的位置。
///
/// 左侧「最近」栏里也印着书名，所以同一串字会有好几个 Text；书架上那一个
/// 永远是**最靠右**的那个（左栏贴着窗口左边）。
Offset bookCardAt(WidgetTester tester, String title) {
  final Finder f = find.text(title);
  Offset best = tester.getTopLeft(f.first);
  for (int i = 1; i < f.evaluate().length; i++) {
    final Offset o = tester.getTopLeft(f.at(i));
    if (o.dx > best.dx) best = o;
  }
  return best;
}

/// 书架上**当前真实渲染出来**的书名，按「先上下、再左右」排。
///
/// 只收渲染出来的那些：格子是懒建的，视口外的书本来就没有 widget。
List<String> shownBookOrder(WidgetTester tester) {
  final List<(String, Offset)> seen = <(String, Offset)>[];
  for (final String title in kBooks.map((Nb b) => b.title).toSet()) {
    if (find.text(title).evaluate().isEmpty) continue;
    seen.add((title, bookCardAt(tester, title)));
  }
  seen.sort(
    ((String, Offset) a, (String, Offset) b) => a.$2.dy != b.$2.dy
        ? a.$2.dy.compareTo(b.$2.dy)
        : a.$2.dx.compareTo(b.$2.dx),
  );
  return seen.map(((String, Offset) e) => e.$1).toList();
}

/// 文件夹格里**当前渲染出来**的文件夹名，按「先上下、再左右」排。
///
/// 每个文件夹名在整棵树里只渲染一次（实测：左栏不印文件夹名，书籍格的表头
/// 在默认筛选下是「全部笔记本」），所以直接取第一个就是格子里的那一个。
List<String> shownFolderOrder(WidgetTester tester) {
  final List<(String, Offset)> seen = <(String, Offset)>[];
  for (final String name in kFolders.map((NbFolder f) => f.name).toSet()) {
    final Finder f = find.text(name);
    if (f.evaluate().isEmpty) continue;
    seen.add((name, tester.getTopLeft(f.first)));
  }
  seen.sort(
    ((String, Offset) a, (String, Offset) b) => a.$2.dy != b.$2.dy
        ? a.$2.dy.compareTo(b.$2.dy)
        : a.$2.dx.compareTo(b.$2.dx),
  );
  return seen.map(((String, Offset) e) => e.$1).toList();
}

void main() {
  setUp(resetDemoState);

  Future<void> pumpShelf(
    WidgetTester tester, {
    Size size = const Size(1600, 1000),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host(ShelfArea(onGoArea: (_) {})));
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 点某一格头部那枚图标，再点菜单里某一项。
  Future<void> pickSort(
    WidgetTester tester,
    String label, {
    Finder? head,
  }) async {
    await tester.tap(head ?? sortHead());
    await tester.pumpAndSettle();
    // 菜单在浮层里，比页面后建 —— 同一串字取最后一个才是菜单里那一项。
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  group('书架：书籍区头部的排序入口', () {
    testWidgets('选「名称」后，书架从上到下就是按书名排的', (WidgetTester tester) async {
      unpinAllBooks();
      await pumpShelf(tester);
      expect(sortHead(), findsOneWidget);
      expect(headTip(tester, sortHead()), '排序方式：${kSortLabels[0]}');

      await pickSort(tester, '名称');

      final List<String> shown = shownBookOrder(tester);
      expect(shown.length, greaterThanOrEqualTo(6)); // 得有货可排，否则下面的断言是空的
      final List<String> byName = kBooks.map((Nb b) => b.title).toSet().toList()
        ..sort();
      expect(shown, byName.where(shown.contains).toList());
    });

    testWidgets('头部只剩一枚图标、方案名进 tooltip，工具条那枚仍然带文字', (
      WidgetTester tester,
    ) async {
      await pumpShelf(tester);
      // 按钮自己不再画字：字进了 tooltip。
      expect(
        find.descendant(of: sortHead(), matching: find.byType(Text)),
        findsNothing,
      );
      expect(headTip(tester, sortHead()), '排序方式：记忆位置');

      await pickSort(tester, '名称');
      expect(headTip(tester, sortHead()), '排序方式：名称');
      // 工具条那枚（左栏旁边那一条）仍然把方案名写在脸上 —— 现在屏幕上
      // 只剩它一处写着「名称」。
      expect(find.text('名称'), findsOneWidget);

      // 菜单里当前项前面有勾（勾是 NIcon(NIc.check) 画的，不是 Icon）。
      await tester.tap(sortHead());
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate((Widget w) => w is NIcon && w.ic == NIc.check),
        findsOneWidget,
      );
      await tester.tap(find.text('名称').last);
      await tester.pumpAndSettle();
      expect(headTip(tester, sortHead()), '排序方式：名称');
    });

    testWidgets('书籍头部那枚菜单是完整五项', (WidgetTester tester) async {
      await pumpShelf(tester);
      await tester.tap(sortHead());
      await tester.pumpAndSettle();
      for (final String label in kSortLabels) {
        expect(find.text(label), findsWidgets, reason: '菜单里少了「$label」');
      }
      await tester.tapAt(const Offset(20, 20)); // 关掉菜单
      await tester.pumpAndSettle();
    });

    testWidgets('置顶压过排序：按名称排之后，置顶的仍然在最前', (WidgetTester tester) async {
      await pumpShelf(tester);
      final Set<String> pinned = kBooks
          .where(bookPinned)
          .map((Nb b) => b.title)
          .toSet();
      expect(pinned, isNotEmpty); // 种子照设计稿有三个置顶；空了说明种子变了

      await pickSort(tester, '名称');

      final List<String> shown = shownBookOrder(tester);
      final int pinnedShown = shown.where(pinned.contains).length;
      expect(pinnedShown, greaterThanOrEqualTo(1));
      // 最前面那一撮就是置顶的（组内顺序由它们自己的规则定，这里不假设）
      expect(shown.take(pinnedShown).toSet(), pinned.where(shown.contains).toSet());
      // 置顶块之后的第一本，才是按书名排的第一个。
      final List<String> rest = shown.skip(pinnedShown).toList();
      expect(rest, isNotEmpty);
      final List<String> byName = kBooks
          .where((Nb b) => !bookPinned(b))
          .map((Nb b) => b.title)
          .toSet()
          .toList()
        ..sort();
      expect(rest.first, byName.first);
    });
  });

  group('书架：文件夹区头部的排序入口', () {
    testWidgets('头部有一枚排序图标，只列「记忆位置 / 名称」两项', (
      WidgetTester tester,
    ) async {
      await pumpShelf(tester);
      expect(folderSortHead(), findsOneWidget);
      expect(
        find.descendant(of: folderSortHead(), matching: find.byType(Text)),
        findsNothing,
      );
      expect(headTip(tester, folderSortHead()), '排序方式：记忆位置');

      await tester.tap(folderSortHead());
      await tester.pumpAndSettle();
      expect(find.text('记忆位置'), findsWidgets);
      expect(find.text('名称'), findsWidgets);
      // 文件夹那一路点了不会有反应的三项不能列出来。
      expect(find.text('加入时间'), findsNothing);
      expect(find.text('上次阅读'), findsNothing);
      expect(find.text('星级'), findsNothing);
      expect(find.text('系统文件夹与置顶的始终最前'), findsOneWidget);
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
    });

    testWidgets('在文件夹那枚上选「名称」→ 文件夹顺序就是 sortedFolders(1)', (
      WidgetTester tester,
    ) async {
      await pumpShelf(tester);
      await pickSort(tester, '名称', head: folderSortHead());

      final List<String> shown = shownFolderOrder(tester);
      expect(shown.length, greaterThanOrEqualTo(3)); // 得有货可排
      final List<String> byName = sortedFolders(1)
          .map((NbFolder f) => f.name)
          .where(shown.contains)
          .toList();
      expect(shown, byName);
      // 两枚各写各的？不，是同一份状态：换到文件夹那枚也一样。
      expect(headTip(tester, sortHead()), '排序方式：名称');
    });

    testWidgets('视图切换格子放大了（pad 点击）', (WidgetTester tester) async {
      await pumpShelf(tester);
      final Size seg = tester.getSize(find.byTooltip('文件夹网格排列'));
      expect(seg.width, greaterThanOrEqualTo(32));
      expect(seg.height, greaterThanOrEqualTo(26));
    });
  });

  group('书架：系统文件夹在界面上的表现', () {
    // 这两条拆成两个用例、而不是一个用例里翻两次：菜单挂在 overlay 上，
    // 同一个用例里再 pumpWidget 一次并不会把它收掉（树一样、就地更新），
    // 第二次右键会打在模态遮罩上。拆开之后每条都是干净的一棵树。
    testWidgets('普通文件夹的右键菜单里有「上移一位 / 下移一位」', (WidgetTester tester) async {
      final NbFolder plain = kFolders.firstWhere((NbFolder f) => !f.isSystem);
      await pumpShelf(tester);
      await tester.tap(find.text(plain.name).first, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('打开'), findsOneWidget);
      expect(find.text('上移一位'), findsOneWidget);
      expect(find.text('下移一位'), findsOneWidget);
    });

    testWidgets('系统文件夹的右键菜单里没有「上移一位 / 下移一位」', (WidgetTester tester) async {
      // 拿一个普通文件夹就地改成系统文件夹 —— 不依赖种子里「恰好有一个系统
      // 文件夹」（那一块另一个执行者正在并行改）。
      final NbFolder plain = kFolders.firstWhere((NbFolder f) => !f.isSystem);
      final model = hub.lib.folders.firstWhere((f) => f.id == plain.id);
      model.system = true;
      addTearDown(() => model.system = false);

      await pumpShelf(tester);
      await tester.tap(find.text(plain.name).first, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      // 先确认菜单真弹出来了 —— 否则下面两条会因为「根本没弹」而假通过。
      expect(find.text('打开'), findsOneWidget);
      expect(find.text('上移一位'), findsNothing);
      expect(find.text('下移一位'), findsNothing);
    });
  });
}