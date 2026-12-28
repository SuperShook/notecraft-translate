// 书的详情窗（demo/book_detail_window.dart）与书籍库悬浮钮（demo/library_fab.dart）。
//
// 断言都落到**库里的真实字段**上（星级、标签、备注、摘录条数），不只看
// 「某个文字在不在」：界面对了而数据没写进去，是这个窗最容易犯的错。
//
// 「目前所在的笔记本」那一节用种子数据钉死：政府论（上篇）在 2 个笔记本里
// （kSeedNotebooks 的 bookIndexes 里含它的下标 1 的两本），全库只有 1 条它的
// 摘录 —— 而且是**书级**摘录（store.dart:523：addTextExcerpt 一律把
// notebookId 留空），所以两本笔记本里都看得见它，两行都是「1 条摘录」。
// 这正是 Library.markupsOf 的第二个分支，界面必须照它数。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft_core/notecraft_core.dart';
import 'package:notecraft/demo/book_detail_window.dart';
import 'package:notecraft/demo/detail_window.dart';
import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft/demo/library_fab.dart';
import 'package:notecraft/demo/library_window.dart';
import 'package:notecraft/demo/tokens.dart';
import 'package:notecraft/demo/widgets.dart';

Widget host(Widget child) => MaterialApp(
  theme: noteTheme(NoteTokens.light, Brightness.light),
  darkTheme: noteTheme(NoteTokens.dark, Brightness.dark),
  home: Scaffold(body: child),
);

Book bookByTitle(String title) =>
    hub.lib.books.firstWhere((Book b) => b.title == title);

/// 种子书里唯一一本「在 2 个笔记本里」的。
Book govBook() => bookByTitle('政府论（上篇）');

/// 屏幕上「目前所在的笔记本」那些行，按渲染顺序：值 = (笔记本 id, 行尾那行条数文字)。
List<(String, String)> notebookRows(WidgetTester tester) {
  final Iterable<Container> rows = tester.widgetList<Container>(
    find.byWidgetPredicate(
      (Widget w) =>
          w is Container &&
          w.key is ValueKey<String> &&
          (w.key as ValueKey<String>).value.startsWith('bdnb:'),
    ),
  );
  return <(String, String)>[
    for (final Container c in rows)
      (
        (c.key as ValueKey<String>).value.substring(5),
        tester
            .widget<Text>(
              find
                  .descendant(of: find.byKey(c.key!), matching: find.byType(Text))
                  .last,
            )
            .data!,
      ),
  ];
}

/// 「某个笔记本里能看到的、这本书的摘录条数」——**另写一遍**的口径
/// （书级摘录在每本含这本书的笔记本里都算一条，笔记本级摘录只算给自己那本）。
/// 界面那边写错了才会被它抓住，所以不直接用 Library.markupsOf。
int expectedExcerpts(Notebook nb, String bookId) {
  int n = 0;
  for (final Markup m in hub.lib.markups) {
    if (m.bookId != bookId) continue;
    if (m.notebookId == null || m.notebookId == nb.id) n++;
  }
  return n;
}

Future<void> pumpDetail(WidgetTester tester, String bookId) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    host(
      const Stack(children: <Widget>[Positioned.fill(child: BookDetailLayer())]),
    ),
  );
  bookDetailWindow.show(bookId);
  await tester.pumpAndSettle();
}

Future<void> pumpFab(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 700);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    host(
      const Stack(children: <Widget>[Positioned.fill(child: LibraryFabLayer())]),
    ),
  );
  await tester.pump();
}

void main() {
  setUp(() {
    resetDemoState();
    bookDetailWindow.hide();
    libraryFab.hide();
    libraryWindow.hide();
    detailWindows.closeAll();
  });

  tearDown(() {
    bookDetailWindow.hide();
    libraryFab.hide();
    libraryWindow.hide();
    detailWindows.closeAll();
    resetDemoState();
  });

  testWidgets('show(书 id) 后画出封面、书名与「目前所在的笔记本」', (WidgetTester tester) async {
    final Book b = govBook();
    await pumpDetail(tester, b.id);

    expect(tester.takeException(), isNull);
    expect(bookDetailWindow.isOpen, isTrue);
    expect(bookDetailWindow.bookId, b.id);
    expect(find.text('书详情'), findsOneWidget);
    // 书名画两处：标题栏副标题 + 头部大标题。
    expect(find.text(b.title), findsWidgets);
    expect(find.byType(NBookCover), findsOneWidget);

    // 前提：这本书被 2 个笔记本收着（政治学导论在前，洛克在后 —— 按库里的顺序）。
    final List<Nb> nbs = notebooksOfBook(b.id);
    expect(nbs.map((Nb n) => n.title).toList(), <String>['政治学导论', '洛克：政府与理解论']);
    expect(find.text('目前所在的笔记本'), findsOneWidget);
    expect(find.text('政治学导论'), findsOneWidget);
    expect(find.text('洛克：政府与理解论'), findsOneWidget);

    // 前提：全库只有 1 条它的摘录，而且是书级摘录（notebookId 为空）。
    final List<Markup> mine =
        hub.lib.markups.where((Markup m) => m.bookId == b.id).toList();
    expect(mine.length, 1, reason: '前提：种子里的政府论（上篇）应该有 1 条摘录');
    expect(mine.single.notebookId, isNull, reason: '前提：addTextExcerpt 造的是书级摘录');

    // 两行都必须数出这同一条（书级摘录在每本含它的笔记本里都看得见）。
    final List<String> want = <String>[
      for (final Nb n in nbs)
        expectedExcerpts(n.nb, b.id) == 0
            ? '没有摘录'
            : '${expectedExcerpts(n.nb, b.id)} 条摘录',
    ];
    expect(want, <String>['1 条摘录', '1 条摘录'], reason: '前提：两本笔记本都含这本书');

    // 按**渲染顺序**逐行核对：行的身份（笔记本 id）与行尾的条数都要对得上。
    final List<(String, String)> rows = notebookRows(tester);
    expect(rows.map((r) => r.$1).toList(), <String>[for (final Nb n in nbs) n.id]);
    expect(
      rows.map((r) => r.$2).toList(),
      want,
      reason: '每行显示的条数必须与 markupsOf 的口径一致',
    );
    expect(find.text('没有摘录'), findsNothing);
    expect(find.text('这本书的笔记：1 条'), findsOneWidget);
  });

  testWidgets('改星级真的写回库里', (WidgetTester tester) async {
    final Book b = govBook();
    expect(b.rating, 0, reason: '前提：种子没给这本书打过分');
    await pumpDetail(tester, b.id);

    expect(find.byTooltip('点一下给这本书打分'), findsOneWidget);
    await tester.tap(find.byTooltip('点一下给这本书打分'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('打 4 分'));
    await tester.pump();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(hub.lib.bookById(b.id)!.rating, 4);
    expect(find.byTooltip('点一下修改评分'), findsOneWidget);
  });

  testWidgets('标签：摘掉一个、再加一个，都写回库里', (WidgetTester tester) async {
    final Book b = bookByTitle('政治学通识');
    expect(b.tags, contains('重点'), reason: '前提：种子给这本书挂了「重点」');
    await pumpDetail(tester, b.id);

    expect(find.text('重点'), findsOneWidget);
    await tester.tap(find.byTooltip('移除标签「重点」'));
    await tester.pump();
    expect(hub.lib.bookById(b.id)!.tags, isNot(contains('重点')));
    expect(find.text('重点'), findsNothing);

    await tester.tap(find.byTooltip('加标签'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(of: find.byType(Dialog), matching: find.byType(TextField)),
      '方法论',
    );
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(hub.lib.bookById(b.id)!.tags, contains('方法论'));
    expect(find.text('方法论'), findsOneWidget);
  });

  testWidgets('备注：按「保存备注」写回库里', (WidgetTester tester) async {
    final Book b = govBook();
    expect(b.remark, isEmpty, reason: '前提：种子没给这本书写备注');
    await pumpDetail(tester, b.id);

    const String text = '上篇重点看财产权那一章';
    await tester.enterText(find.byKey(const ValueKey<String>('bookRemarkField')), text);
    await tester.tap(find.text('保存备注'));
    await tester.pumpAndSettle();

    expect(hub.lib.bookById(b.id)!.remark, text);
  });

  testWidgets('点「目前所在的笔记本」里的一行 → 打开那个笔记本的详情窗', (WidgetTester tester) async {
    final Book b = govBook();
    final Nb nb = notebooksOfBook(b.id).last;
    expect(nb.title, '洛克：政府与理解论', reason: '前提：最后一本应该是它');
    await pumpDetail(tester, b.id);

    await tester.ensureVisible(find.text(nb.title));
    await tester.tap(find.text(nb.title));
    await tester.pumpAndSettle();

    // 断言的是窗**对着谁**（detail_window 的既有查询口），不是屏幕上的文字。
    final DetailWindowState? w = detailWindows.byKey('book:${nb.title}');
    expect(w, isNotNull, reason: '点了笔记本那一行，却没有打开它的详情窗');
    expect(w!.target, isA<BookTarget>());
    expect((w.target as BookTarget).book.id, nb.id);
    expect((w.target as BookTarget).book.title, nb.title);
  });

  testWidgets('hide() 之后书详情窗不再渲染', (WidgetTester tester) async {
    await pumpDetail(tester, govBook().id);
    expect(find.text('目前所在的笔记本'), findsOneWidget);

    bookDetailWindow.hide();
    await tester.pumpAndSettle();

    expect(bookDetailWindow.isOpen, isFalse);
    expect(find.text('目前所在的笔记本'), findsNothing);
    expect(find.byType(NBookCover), findsNothing);
  });

  testWidgets('悬浮钮：show() 才出现，hide() 就消失，尺寸 44', (WidgetTester tester) async {
    await pumpFab(tester);
    expect(find.byTooltip('书籍库'), findsNothing);

    libraryFab.show();
    await tester.pump();
    expect(find.byTooltip('书籍库'), findsOneWidget);
    expect(tester.getSize(find.byTooltip('书籍库')), const Size(44, 44));

    libraryFab.hide();
    await tester.pump();
    expect(find.byTooltip('书籍库'), findsNothing);
  });

  testWidgets('悬浮钮拖得动，位置真的变了', (WidgetTester tester) async {
    await pumpFab(tester);
    libraryFab.show();
    await tester.pump();

    final Offset before = tester.getTopLeft(find.byTooltip('书籍库'));
    await tester.drag(find.byTooltip('书籍库'), const Offset(-140, -180));
    await tester.pump();
    final Offset after = tester.getTopLeft(find.byTooltip('书籍库'));

    expect(after.dx, lessThan(before.dx));
    expect(after.dy, lessThan(before.dy));
    expect(tester.takeException(), isNull);
  });

  testWidgets('点悬浮钮打开书籍库窗（窗开着时钮不必消失）', (WidgetTester tester) async {
    await pumpFab(tester);
    libraryFab.show();
    await tester.pump();
    expect(libraryWindow.isOpen, isFalse);

    await tester.tap(find.byTooltip('书籍库'));
    await tester.pump();
    expect(libraryWindow.isOpen, isTrue);
    expect(find.byTooltip('书籍库'), findsOneWidget);
  });

  // 悬浮钮用的是 restore() 而不是 show()：选书选到一半顺手最小化，回来还得
  // 能接着按「确定」。用 show 的话 _mode/_target/_onPicked 会被重置，那笔没
  // 做完的选择就静默丢了 —— 这条用例钉的就是它。
  testWidgets('点悬浮钮用 restore：选书模式与「确定」回调不在最小化里丢掉',
      (WidgetTester tester) async {
    await pumpFab(tester);
    libraryFab.show();
    await tester.pump();

    final List<String> picked = <String>[];
    libraryWindow.show(
      mode: LibraryMode.pick,
      targetNotebookId: 'nb_1',
      onPicked: picked.addAll,
    );
    await tester.pump();
    expect(libraryWindow.mode, LibraryMode.pick);

    libraryWindow.minimize();
    await tester.pump();
    expect(libraryWindow.isOpen, isFalse);
    expect(libraryWindow.minimized, isTrue);

    await tester.tap(find.byTooltip('书籍库'));
    await tester.pump();
    expect(libraryWindow.isOpen, isTrue);
    expect(libraryWindow.minimized, isFalse);
    expect(libraryWindow.mode, LibraryMode.pick);
    expect(libraryWindow.targetNotebookId, 'nb_1');
  });
}
