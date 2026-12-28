// 搜索窗的键盘操作测试。
//
// 这里钉住的是「搜索 → 打开结果」全程不用鼠标这条链路：
//   1. 开窗后光标已经在输入框里（不用先点一下）；
//   2. ↓ / ↑ 在结果里移动，选中行真的画出来了（底色 t.active）；
//   3. 回车 = 打开当前选中那一条，走的是和鼠标点击同一个 _open()，
//      参数必须一模一样（摘录 → (nb, page, markupId)，笔记本 → 详情窗）；
//   4. Esc 关窗；上下都不越界；列表长时选中行会被滚进可视区（连按也不会丢）。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft_core/notecraft_core.dart';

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

/// 屏幕上**已经建出来**的结果行数。
int rowCount(WidgetTester tester) => tester
    .widgetList<GestureDetector>(find.descendant(
      of: find.byType(ListView),
      matching: find.byType(GestureDetector),
    ))
    .length;

/// 结果行的**总数**。ListView(children:) 是懒构建的 —— 直接数树上的行只能
/// 数到屏幕上那几条，所以这里问 delegate 要完整的 children 清单。
/// 组标题是没 key 的 Padding，结果行都带 _rowKeys 里那个 GlobalKey。
int rowTotal(WidgetTester tester) {
  final ListView lv = tester.widget<ListView>(find.byType(ListView));
  final SliverChildListDelegate d =
      lv.childrenDelegate as SliverChildListDelegate;
  return d.children.where((Widget w) => w.key is GlobalKey).length;
}

/// 当前选中的那一行。_ResultRow 用底色 t.active 标它，所以「谁是选中行」
/// 是从画出来的东西上看出来的，不是只信内部下标。
Finder selectedRow() => find.descendant(
      of: find.byType(ListView),
      matching: find.byWidgetPredicate((Widget w) {
        if (w is! AnimatedContainer) return false;
        final Decoration? d = w.decoration;
        return d is BoxDecoration && d.color == NoteTokens.light.active;
      }),
    );

/// 结果列表的滚动状态（别用裸的 find.byType(Scrollable)：搜索框里也有一个）。
ScrollableState listScroll(WidgetTester tester) => tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    );

Future<void> press(WidgetTester tester, LogicalKeyboardKey k) async {
  await tester.sendKeyEvent(k);
  await tester.pumpAndSettle();
}

/// 库里真实查询最多只命中 4 条，撑不满一屏 —— 想测「滚进可视区」就得自己
/// 塞满四十条都含「滚动」的摘录。
void seedScrollable() {
  final Notebook nb = hub.lib.notebooks
      .firstWhere((Notebook n) => n.bookIds.isNotEmpty);
  for (int i = 0; i < 40; i++) {
    hub.svc.addTextExcerpt(
      notebookId: nb.id,
      bookId: nb.bookIds.first,
      page: i + 1,
      text: '滚动测试第 $i 条摘录',
      rects: <Rect4>[const Rect4(72, 120, 420, 18)],
      blocks: <String>['滚动测试子块 $i'],
    );
  }
}

void main() {
  setUp(() {
    resetDemoState();
    searchWindow.hide();
    detailWindows.closeAll();
    openExcerpt = null;
  });
  tearDown(() {
    openExcerpt = null;
    searchWindow.hide();
    detailWindows.closeAll();
    resetDemoState();
  });

  testWidgets('一打开光标就在输入框里，直接打字就能搜', (WidgetTester tester) async {
    await openSearch(tester);
    final TextField field = tester.widget<TextField>(find.byType(TextField));
    expect(field.focusNode, isNotNull);
    expect(field.focusNode!.hasFocus, isTrue,
        reason: '开窗后没人点过输入框，焦点就该已经在里面');

    // 不看内部状态、只看结果：不碰鼠标直接打字，列表要跟着出来。
    await tester.enterText(find.byType(TextField), '制度');
    await tester.pump(const Duration(milliseconds: 400));
    expect(rowCount(tester), 2, reason: '制度 → 1 个笔记本 + 1 条摘录');
  });

  testWidgets('↓ 一次 + 回车 = 打开第二条（摘录），参数与鼠标点那行一致',
      (WidgetTester tester) async {
    final List<(String, int, String, String?)> opened =
        <(String, int, String, String?)>[];
    // 第 4 个参数是**摘录所属那本书**（不是笔记本的主力书）—— 打开哪份正文靠它。
    openExcerpt = (Nb nb, int page, String markupId, String? bookId) {
      opened.add((nb.id, page, markupId, bookId));
    };

    // 独立地从库里找那条摘录：不靠结果列表的顺序反推期望值。
    final Markup m = hub.lib.allMarkups
        .firstWhere((Markup x) => x.page == 14 && x.text.contains('含水量'));
    final Notebook nb = hub.lib.notebooks
        .firstWhere((Notebook n) => n.bookIds.contains(m.bookId));
    expect(nb.name, '制度与治理');

    await openSearch(tester, query: '制度');
    expect(rowCount(tester), 2);
    expect(selectedRow(), findsOneWidget, reason: '结果一出来就选中第一条');

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(selectedRow(), findsOneWidget, reason: '选中行只能有一条');
    expect(opened, isEmpty, reason: '↓ 只移动，不该打开任何东西');

    await press(tester, LogicalKeyboardKey.enter);
    expect(opened, <(String, int, String, String?)>[(nb.id, 14, m.id, m.bookId)],
        reason: '回车打开的必须正是第二条那条摘录');
    expect(searchWindow.isOpen, isFalse, reason: '打开结果后搜索窗自己收起来');
  });

  testWidgets('↓ 按到底不越界：回车开的还是最后一条', (WidgetTester tester) async {
    final List<String> opened = <String>[];
    openExcerpt = (Nb nb, int page, String markupId, String? bookId) =>
        opened.add(markupId);
    final Markup m = hub.lib.allMarkups
        .firstWhere((Markup x) => x.page == 14 && x.text.contains('含水量'));

    await openSearch(tester, query: '制度');
    for (int i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.enter);
    expect(opened, <String>[m.id], reason: '按到底之后开的仍是最后一条摘录');
  });

  testWidgets('↑ 按到顶不越界：回车开的是第一条（笔记本 → 详情窗）',
      (WidgetTester tester) async {
    final List<String> opened = <String>[];
    openExcerpt = (Nb nb, int page, String markupId, String? bookId) =>
        opened.add(markupId);

    await openSearch(tester, query: '制度');
    for (int i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.enter);
    expect(opened, isEmpty, reason: '顶上是笔记本行，不该走摘录回调');
    expect(detailWindows.open.length, 1, reason: '笔记本行走的是详情窗');
  });

  testWidgets('Esc 关窗', (WidgetTester tester) async {
    await openSearch(tester);
    expect(searchWindow.isOpen, isTrue);
    await press(tester, LogicalKeyboardKey.escape);
    expect(searchWindow.isOpen, isFalse);
    expect(find.byType(ListView), findsNothing, reason: '窗真的从树上撤掉了');
  });

  testWidgets('列表长的时候，↓ 移动会把选中行滚进可视区', (WidgetTester tester) async {
    seedScrollable();
    await openSearch(tester, query: '滚动');
    expect(rowTotal(tester), 40);
    expect(listScroll(tester).position.pixels, 0, reason: '一开始在顶部');

    for (int i = 0; i < 30; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      // 每次移动都让滚动动画走完（人手速度）。
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();

    expect(listScroll(tester).position.pixels, greaterThan(200),
        reason: '第 31 行远远在一屏之外，列表必须真的滚下去');
    final Rect list = tester.getRect(find.byType(ListView));
    final Rect row = tester.getRect(selectedRow());
    expect(row.top, greaterThanOrEqualTo(list.top - 1.0));
    expect(row.bottom, lessThanOrEqualTo(list.bottom + 1.0));
  });

  testWidgets('连按很快（滚动还没走完）时，选中行也不会跑出可视区',
      (WidgetTester tester) async {
    seedScrollable();
    await openSearch(tester, query: '滚动');
    expect(rowTotal(tester), 40);

    // 每帧只给 8ms —— 远快于人手，滚动动画来不及走完，选中行会跑到
    // 懒构建的那一段外面去。
    for (int i = 0; i < 25; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 8));
    }
    await tester.pumpAndSettle();

    expect(selectedRow(), findsOneWidget,
        reason: '选中行必须还在树里（没被甩到建不出来的地方）');
    final Rect list = tester.getRect(find.byType(ListView));
    final Rect row = tester.getRect(selectedRow());
    expect(row.top, greaterThanOrEqualTo(list.top - 1.0));
    expect(row.bottom, lessThanOrEqualTo(list.bottom + 1.0));
  });
}