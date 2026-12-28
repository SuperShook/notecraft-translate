// 书籍库的列表：列头正倒排序、任意词条搜索、左下角「书的标签」栏。
//
// 每条用例都断言**屏幕上行的顺序数组**（从每行自己的 key 里取书 id），而不是
// 「某个文字在不在」—— 排序的产出就是顺序，顺序错了文字照样一个字都不少。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft_core/notecraft_core.dart';
import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft/demo/library_fab.dart';
import 'package:notecraft/demo/library_window.dart';
import 'package:notecraft/demo/tokens.dart';

Widget host(Widget child) => MaterialApp(
  theme: noteTheme(NoteTokens.light, Brightness.light),
  darkTheme: noteTheme(NoteTokens.dark, Brightness.dark),
  home: Scaffold(body: child),
);

/// 屏幕上**实际渲染出来**的行，从上到下，值 = 书 id。
List<String> rowIds(WidgetTester tester) {
  final Iterable<Container> rows = tester.widgetList<Container>(
    find.byWidgetPredicate(
      (Widget w) =>
          w is Container &&
          w.key is ValueKey<String> &&
          (w.key as ValueKey<String>).value.startsWith('librow:'),
    ),
  );
  return <String>[for (final Container c in rows) (c.key as ValueKey<String>).value.substring(7)];
}

/// 左下角标签栏里**实际渲染出来**的标签名，从上到下。
List<String> tagNames(WidgetTester tester) {
  final Iterable<GestureDetector> rows = tester.widgetList<GestureDetector>(
    find.byWidgetPredicate(
      (Widget w) =>
          w is GestureDetector &&
          w.key is ValueKey<String> &&
          (w.key as ValueKey<String>).value.startsWith('libtag:'),
    ),
  );
  return <String>[for (final GestureDetector g in rows) (g.key as ValueKey<String>).value.substring(7)];
}

Map<String, Book> books() =>
    <String, Book>{for (final Book b in hub.lib.books) b.id: b};

Future<void> openWindow(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    host(const Stack(children: <Widget>[Positioned.fill(child: LibraryLayer())])),
  );
  libraryWindow.show(title: '书籍库');
  await tester.pumpAndSettle();
}

/// 点某一列的列头。
Future<void> tapHead(WidgetTester tester, String col) async {
  await tester.tap(find.byKey(ValueKey<String>('libhead:$col')));
  await tester.pump();
}

/// 期望顺序：测试自己再算一遍 —— 空值恒最后（翻方向也不动），其余按升/降，
/// 同值保持库里原有的先后（稳定）。
List<String> expected(Comparable<dynamic>? Function(Book) key, bool desc) {
  final List<Book> src = hub.lib.books;
  final Map<String, int> at = <String, int>{
    for (int i = 0; i < src.length; i++) src[i].id: i,
  };
  final List<Book> list = List<Book>.of(src);
  list.sort((Book a, Book b) {
    final Comparable<dynamic>? ka = key(a);
    final Comparable<dynamic>? kb = key(b);
    if (ka == null || kb == null) {
      if (ka == null && kb == null) {
        return at[a.id]!.compareTo(at[b.id]!);
      }
      return ka == null ? 1 : -1;
    }
    final int d = ka.compareTo(kb);
    if (d != 0) return desc ? -d : d;
    return at[a.id]!.compareTo(at[b.id]!);
  });
  return <String>[for (final Book b in list) b.id];
}

/// 屏幕上渲染出来的这一段必须等于期望顺序的同一前缀。
void expectPrefix(WidgetTester tester, List<String> exp) {
  final List<String> got = rowIds(tester);
  expect(got, isNotEmpty, reason: '一行都没渲染出来，顺序就无从谈起');
  expect(got, exp.take(got.length).toList());
}

void expectMonotone(List<num> got, {required bool desc}) {
  final List<num> want = List<num>.of(got)..sort();
  expect(got, desc ? want.reversed.toList() : want);
}

void main() {
  setUp(resetDemoState);
  tearDown(() {
    // 一律「关闭」而不是「最小化」：这样每一例都从「窗口不在树上、悬浮钮也
    // 不在屏幕上」收场，下一例不会接到上一例留下的那个 State。
    libraryWindow.hide();
    libraryFab.hide();
    resetDemoState();
  });

  testWidgets('点「大小」列头：按字节数升序，首位就是最小的那本', (WidgetTester tester) async {
    await openWindow(tester);
    expect(rowIds(tester).length, greaterThan(10), reason: '窗口里该有十几行书');

    await tapHead(tester, 'size');
    expectPrefix(tester, expected((Book b) => b.sizeBytes, false));

    final List<String> got = rowIds(tester);
    final List<int> sizes = <int>[for (final String id in got) books()[id]!.sizeBytes];
    expectMonotone(sizes, desc: false);
    final int minBytes = hub.lib.books
        .map((Book b) => b.sizeBytes)
        .reduce((int a, int b) => a < b ? a : b);
    expect(books()[got.first]!.sizeBytes, minBytes);
  });

  testWidgets('再点一次同一列：翻成正倒，首位换成最大的那本', (WidgetTester tester) async {
    await openWindow(tester);
    await tapHead(tester, 'size');
    final String ascFirst = rowIds(tester).first;

    await tapHead(tester, 'size');
    expectPrefix(tester, expected((Book b) => b.sizeBytes, true));

    final List<String> got = rowIds(tester);
    expect(got.first, isNot(ascFirst));
    final List<int> sizes = <int>[for (final String id in got) books()[id]!.sizeBytes];
    expectMonotone(sizes, desc: true);
    final int maxBytes = hub.lib.books
        .map((Book b) => b.sizeBytes)
        .reduce((int a, int b) => a > b ? a : b);
    expect(books()[got.first]!.sizeBytes, maxBytes);
  });

  testWidgets('换一列回落升序；书名列按文本比', (WidgetTester tester) async {
    await openWindow(tester);
    await tapHead(tester, 'size');
    await tapHead(tester, 'size');
    await tapHead(tester, 'title');

    expectPrefix(tester, expected((Book b) => b.title, false));
    // '2' 的码位比所有汉字都小，所以书名升序的头一本是它。
    expect(books()[rowIds(tester).first]!.title, '21世纪货币政策');
  });

  testWidgets('作者列按文本比（不是按长度、也不是按库里的顺序）', (WidgetTester tester) async {
    await openWindow(tester);
    await tapHead(tester, 'author');

    final List<String> got = rowIds(tester);
    expectPrefix(tester, expected((Book b) => b.author.isEmpty ? null : b.author, false));

    final int firstEmpty = got.indexWhere((String id) => books()[id]!.author.isEmpty);
    if (firstEmpty >= 0) {
      for (int i = firstEmpty; i < got.length; i++) {
        expect(books()[got[i]]!.author, isEmpty, reason: '没作者的不该夹在有作者的中间');
      }
    }
  });

  testWidgets('星级列：未评分（0）两个方向都排最后', (WidgetTester tester) async {
    await openWindow(tester);
    await tapHead(tester, 'rating');

    List<String> got = rowIds(tester);
    expectPrefix(tester, expected((Book b) => b.rating == 0 ? null : b.rating, false));
    int firstZero = got.indexWhere((String id) => books()[id]!.rating == 0);
    expect(firstZero, greaterThan(0), reason: '全部 0 分就说明种子数据没生效');
    for (int i = firstZero; i < got.length; i++) {
      expect(books()[got[i]]!.rating, 0);
    }
    final int minStar = hub.lib.books
        .where((Book b) => b.rating > 0)
        .map((Book b) => b.rating)
        .reduce((int a, int b) => a < b ? a : b);
    expect(books()[got.first]!.rating, minStar);

    await tapHead(tester, 'rating');
    got = rowIds(tester);
    expectPrefix(tester, expected((Book b) => b.rating == 0 ? null : b.rating, true));
    final int maxStar = hub.lib.books
        .where((Book b) => b.rating > 0)
        .map((Book b) => b.rating)
        .reduce((int a, int b) => a > b ? a : b);
    expect(books()[got.first]!.rating, maxStar);
    firstZero = got.indexWhere((String id) => books()[id]!.rating == 0);
    expect(firstZero, greaterThan(0), reason: '翻成降序之后 0 分也还在后面');
    for (int i = firstZero; i < got.length; i++) {
      expect(books()[got[i]]!.rating, 0);
    }
  });

  testWidgets('备注列：空备注恒最后，有备注的按文本比', (WidgetTester tester) async {
    await openWindow(tester);
    await tapHead(tester, 'remark');

    final List<String> got = rowIds(tester);
    expectPrefix(tester, expected((Book b) => b.remark.isEmpty ? null : b.remark, false));

    final int named = hub.lib.books.where((Book b) => b.remark.isNotEmpty).length;
    expect(named, greaterThan(0));
    for (int i = 0; i < named && i < got.length; i++) {
      expect(books()[got[i]]!.remark, isNotEmpty);
    }
    final int firstEmpty = got.indexWhere((String id) => books()[id]!.remark.isEmpty);
    expect(firstEmpty, named, reason: '空备注要刚好从有备注的后面开始');
    for (int i = firstEmpty; i < got.length; i++) {
      expect(books()[got[i]]!.remark, isEmpty);
    }
  });

  testWidgets('搜索命中作者', (WidgetTester tester) async {
    await openWindow(tester);
    final String id = hub.lib.books
        .firstWhere((Book b) => b.title == '正则表达式必知必会（修订版）')
        .id;
    await tester.enterText(find.byKey(const ValueKey<String>('libq')), 'Ben Forta');
    await tester.pump();
    expect(rowIds(tester), <String>[id]);
  });

  testWidgets('搜索命中备注', (WidgetTester tester) async {
    await openWindow(tester);
    final String id = hub.lib.books.firstWhere((Book b) => b.title == '代码大全（第2版）').id;
    await tester.enterText(find.byKey(const ValueKey<String>('libq')), '案头常备');
    await tester.pump();
    expect(rowIds(tester), <String>[id]);
  });

  testWidgets('搜索命中所在笔记本名', (WidgetTester tester) async {
    await openWindow(tester);
    final List<String> ids = hub.lib.notebooks
        .firstWhere((Notebook n) => n.name == '注意力与学习')
        .bookIds;
    await tester.enterText(find.byKey(const ValueKey<String>('libq')), '注意力与学习');
    await tester.pump();
    expect(rowIds(tester), unorderedEquals(ids));
  });

  testWidgets('搜索命中标签名', (WidgetTester tester) async {
    await openWindow(tester);
    final String id = hub.lib.books.firstWhere((Book b) => b.title == '没有内容的人').id;
    await tester.enterText(find.byKey(const ValueKey<String>('libq')), '哲学');
    await tester.pump();
    expect(rowIds(tester), <String>[id]);
  });

  testWidgets('搜索不区分大小写、忽略首尾空白', (WidgetTester tester) async {
    await openWindow(tester);
    final String id = hub.lib.books
        .firstWhere((Book b) => b.title == '正则表达式必知必会（修订版）')
        .id;
    await tester.enterText(find.byKey(const ValueKey<String>('libq')), '   ben forta   ');
    await tester.pump();
    expect(rowIds(tester), <String>[id]);
  });

  testWidgets('标签过滤 + 搜索 + 排序三者叠加，谁也不吞掉谁', (WidgetTester tester) async {
    await openWindow(tester);
    final List<String> tagged = <String>[
      for (final Book b in hub.lib.books)
        if (b.tags.contains('待读')) b.id,
    ];
    expect(tagged.length, greaterThan(1));

    await tester.tap(find.byKey(const ValueKey<String>('libtag:待读')));
    await tester.pump();
    expect(rowIds(tester), unorderedEquals(tagged));

    final String sec = hub.lib.books.firstWhere((Book b) => b.title == '证券分析：原书第 6 版').id;
    await tester.enterText(find.byKey(const ValueKey<String>('libq')), '证券');
    await tester.pump();
    expect(rowIds(tester), <String>[sec], reason: '搜索要落在标签过滤之内');

    await tapHead(tester, 'size');
    expect(rowIds(tester), <String>[sec], reason: '排序不该把过滤和搜索冲掉');

    await tester.enterText(find.byKey(const ValueKey<String>('libq')), '');
    await tester.pump();
    final List<String> got = rowIds(tester);
    expect(got, unorderedEquals(tagged), reason: '清掉搜索词，标签过滤还在');
    expect(books()[got.first]!.title, '没有内容的人', reason: '剩下的两本按大小升序');
  });

  testWidgets('左下角标签栏：列出被书用过的标签，点一个只剩它、再点回来', (WidgetTester tester) async {
    await openWindow(tester);
    expect(tagNames(tester).length, 8);
    expect(tagNames(tester).first, '已读完', reason: '挂得最多的排最前');
    expect(find.byKey(const ValueKey<String>('libtagclear')), findsNothing);

    final String id = hub.lib.books.firstWhere((Book b) => b.title == '没有内容的人').id;
    await tester.tap(find.byKey(const ValueKey<String>('libtag:哲学')));
    await tester.pump();
    expect(rowIds(tester), <String>[id]);
    expect(find.byKey(const ValueKey<String>('libtagclear')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('libtag:哲学')));
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('libtagclear')), findsNothing);
    expect(rowIds(tester).length, greaterThan(10));
  });

  testWidgets('标签栏自带的小搜索框过滤标签名', (WidgetTester tester) async {
    await openWindow(tester);
    await tester.enterText(find.byKey(const ValueKey<String>('libtq')), '哲学');
    await tester.pump();
    expect(tagNames(tester), <String>['哲学']);

    await tester.enterText(find.byKey(const ValueKey<String>('libtq')), 'zzz');
    await tester.pump();
    expect(tagNames(tester), isEmpty);
    expect(find.text('没有匹配的标签'), findsOneWidget);
  });

  testWidgets('写书级星级 / 备注之后，列表里那一行立刻跟着变', (WidgetTester tester) async {
    await openWindow(tester);
    final Book b = hub.lib.books.firstWhere((Book x) => x.title == '实用量子力学教程');
    expect(b.rating, 0, reason: '这本种子数据里没有备注也没有星级');
    final Finder row = find.byKey(ValueKey<String>('librow:${b.id}'));
    expect(row, findsOneWidget);

    setBookRating(b, 5);
    setBookRemark(b, '测试备注');
    await tester.pump();

    expect(find.descendant(of: row, matching: find.text('★★★★★')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('测试备注')), findsOneWidget);
  });

  testWidgets('右上那枚排序下拉的箭头是真的：点它翻正倒', (WidgetTester tester) async {
    await openWindow(tester);
    final String firstAsc = rowIds(tester).first;

    await tester.tap(find.byKey(const ValueKey<String>('libsortdir')));
    await tester.pump();
    final List<String> got = rowIds(tester);
    expect(got, expected((Book b) => b.title, true).take(got.length).toList());
    expect(got.first, isNot(firstAsc));

    await tester.tap(find.byKey(const ValueKey<String>('libsortdir')));
    await tester.pump();
    expect(rowIds(tester).first, firstAsc);
  });

  testWidgets('一本书在三个笔记本里：所在笔记本列写成「A、B 等 3 个」', (WidgetTester tester) async {
    final Book b = hub.lib.books.firstWhere((Book x) => x.title == '政府论（上篇）');
    final String q = hub.lib.notebooks.firstWhere((Notebook n) => n.name == '量子力学').id;
    expect(hub.svc.addBookToNotebook(q, b.id), isTrue, reason: '先把它加进第三个笔记本');

    await openWindow(tester);
    // 它在名字升序里排第 16，滚出了可见区（列表只渲染 15 行），先把它搜出来。
    await tester.enterText(find.byKey(const ValueKey<String>('libq')), '政府论（上篇）');
    await tester.pump();
    final Finder row = find.byKey(ValueKey<String>('librow:${b.id}'));
    expect(row, findsOneWidget);
    expect(
      find.descendant(of: row, matching: find.text('政治学导论、量子力学 等 3 个')),
      findsOneWidget,
    );
  });

  testWidgets('窗口窄下来不溢出：列一起收窄、标签栏还在', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 300);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      host(const Stack(children: <Widget>[Positioned.fill(child: LibraryLayer())])),
    );
    libraryWindow.show(title: '书籍库');
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull, reason: 'RenderFlex overflow 会在这里炸出来');
    expect(rowIds(tester), isNotEmpty);
    expect(find.byKey(const ValueKey<String>('libhead:size')), findsOneWidget);
    expect(tagNames(tester).length, 8);

    // 列被压到几个像素宽时还得点得了：排序箭头挤不下就该不画，而不是溢出。
    await tester.tap(find.byKey(const ValueKey<String>('libhead:rating')), warnIfMissed: false);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
  testWidgets('点标题栏「最小化」：窗口从屏幕上收走，悬浮钮顶上来', (WidgetTester tester) async {
    await openWindow(tester);
    expect(rowIds(tester), isNotEmpty);
    expect(libraryFab.visible, isFalse, reason: '还没最小化，悬浮钮不该自己先冒出来');

    await tester.tap(find.byTooltip('最小化'));
    await tester.pump();

    expect(libraryWindow.isOpen, isFalse);
    expect(libraryWindow.minimized, isTrue);
    expect(rowIds(tester), isEmpty, reason: '窗口都收起来了，行不该还留在屏幕上');
    expect(find.byKey(const ValueKey<String>('libq')), findsNothing, reason: '搜索框跟着窗口一起走');
    expect(libraryFab.visible, isTrue, reason: '最小化留给用户的唯一抓手就是那个钮');
  });

  testWidgets('最小化再接回来：位置 / 搜索词 / 排序原样还在（收窗不是重开）', (WidgetTester tester) async {
    await openWindow(tester);
    // 先把窗口拖离中间：位置是「最小化要保留的东西」里最看得见的那一项，
    // 不拖这一下，接回来就算被重新居中，眼睛也未必分得出来。
    await tester.drag(find.text('书籍库'), const Offset(60, 40));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey<String>('libq')), '哲学');
    await tester.pump();
    await tapHead(tester, 'size');

    final Offset where = tester.getTopLeft(find.byKey(const ValueKey<String>('libq')));
    final List<String> filtered = rowIds(tester);
    expect(filtered, isNotEmpty, reason: '搜索词没起作用的话，这一例就白测了');

    await tester.tap(find.byTooltip('最小化'));
    await tester.pump();
    expect(rowIds(tester), isEmpty);

    // 悬浮钮那一下：把窗口带回来（钮本身由 LibraryFabLayer 画，不归这一例）。
    libraryWindow.show(title: '书籍库');
    await tester.pump();

    expect(rowIds(tester), filtered, reason: '搜索词、标签/格式筛选、排序方向都得还在');
    expect(
      tester.getTopLeft(find.byKey(const ValueKey<String>('libq'))),
      where,
      reason: '窗口位置也得还在：接回来的是原来那扇窗，不是重新开的一扇',
    );
  });
}
