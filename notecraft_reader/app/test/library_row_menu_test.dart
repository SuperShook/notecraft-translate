// 书籍行 / 书籍卡的右键菜单。
//
// 断言都落在「点下去之后发生了什么」：菜单的价值不在文字在不在，而在打开详情
// 真的开了详情窗、复制路径真的把 b.filePath 送进了剪贴板、加入笔记本走的是页脚
// 那枚按钮的同一条路（而不是另写一套）。所以每一例都盯住那个副作用。
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft_core/notecraft_core.dart';
import 'package:notecraft/demo/book_detail_window.dart';
import 'package:notecraft/demo/library_data.dart';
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

Book bookOf(String id) => hub.lib.books.firstWhere((Book b) => b.id == id);

/// 这本书在磁盘上的完整路径 —— 实现里那一套规则的写法（见 _diskPath）。
String diskPath(Book b) =>
    b.path.isNotEmpty ? b.path : '$kLibraryRoot\\${b.fileName}';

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

Finder rowOf(String id) => find.byKey(ValueKey<String>('librow:$id'));

/// 在 [target] 的位置按右键，等菜单弹出来。
///
/// 手势必须显式带 kSecondaryButton：行上的 InkWell 是靠 onSecondaryTapUp 接右键的，
/// tester.tap() 发的是左键，走的是 onTap —— 那一下是「勾选」，菜单根本不会弹。
Future<void> rightClick(WidgetTester tester, Finder target) async {
  await tester.tapAt(tester.getCenter(target), buttons: kSecondaryButton);
  await tester.pumpAndSettle();
}

/// 右键 → 点菜单里的某一项。
Future<void> useMenu(WidgetTester tester, Finder target, String label) async {
  await rightClick(tester, target);
  expect(find.text(label), findsOneWidget, reason: '菜单里没有「$label」，后面那一步就无从谈起');
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

/// 把 showToast 那个 1.8 秒的定时器走完。
///
/// 不这么做，用例结束时 flutter_test 会抛
/// 「A Timer is still pending even after the widget tree was disposed.」
/// —— 提示条自己是有寿命的，测试得让它寿终正寝。
Future<void> drainToast(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 1900));
}

int menuItemCount(WidgetTester tester) => tester
    .widgetList<Widget>(find.byWidgetPredicate((Widget w) => w is PopupMenuItem))
    .length;

void main() {
  setUp(resetDemoState);
  tearDown(() {
    libraryWindow.hide();
    bookDetailWindow.hide();
    resetDemoState();
  });

  testWidgets('右键一行：三项入口都在，且没有重复页脚那些不可逆的按钮', (WidgetTester tester) async {
    await openWindow(tester);
    final Book b = bookOf(rowIds(tester).first);

    await rightClick(tester, rowOf(b.id));

    expect(find.text('打开详情'), findsOneWidget);
    expect(find.text('加入笔记本…'), findsOneWidget);
    expect(find.text('复制文件路径'), findsOneWidget);
    // 「移除」页脚已经有了，而且不可逆：这一层再来一个，右键就从「看看这本」
    // 变成了一个手滑就丢书的入口。
    expect(menuItemCount(tester), 3, reason: '右键这一层就三项');
  });

  testWidgets('「打开详情」把这一行交给详情窗：开的确实是右键的那一本', (WidgetTester tester) async {
    await openWindow(tester);
    final Book b = bookOf(rowIds(tester)[2]);
    expect(bookDetailWindow.isOpen, isFalse, reason: '还没点，详情窗不该自己开着');

    await useMenu(tester, rowOf(b.id), '打开详情');

    expect(bookDetailWindow.isOpen, isTrue);
    expect(bookDetailWindow.bookId, b.id, reason: '右键的是哪一行，开的就得是哪一本');
  });

  testWidgets('「复制文件路径」把这一本的 filePath 原样送进剪贴板', (WidgetTester tester) async {
    final List<MethodCall> calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (MethodCall call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await openWindow(tester);
    final Book b = bookOf(rowIds(tester).first);
    expect(diskPath(b), isNotEmpty, reason: '没有路径可复制的话这一例是空转');

    await useMenu(tester, rowOf(b.id), '复制文件路径');

    final MethodCall set = calls.firstWhere((MethodCall c) => c.method == 'Clipboard.setData');
    final Map<Object?, Object?> args = set.arguments as Map<Object?, Object?>;
    expect(args['text'], diskPath(b), reason: '剪贴板里落的是这本自己的路径');
    await drainToast(tester);
  });

  testWidgets('「加入笔记本…」走的是页脚那条路：挑中的笔记本真的收下这本书', (WidgetTester tester) async {
    await openWindow(tester);
    // 挑一本还没在任何笔记本里的：已经在里面的书，加进去看不出任何区别。
    Book? fresh;
    for (final String id in rowIds(tester)) {
      final Book x = bookOf(id);
      if (!hub.lib.notebooks.any((Notebook n) => n.bookIds.contains(x.id))) {
        fresh = x;
        break;
      }
    }
    expect(fresh, isNotNull, reason: '屏幕上连一本没进过笔记本的书都没有，这一例没法测');
    final Book b = fresh!;
    final Notebook nb = hub.lib.notebooks.first;
    expect(hub.lib.notebookById(nb.id)!.bookIds, isNot(contains(b.id)));

    await useMenu(tester, rowOf(b.id), '加入笔记本…');

    // 弹的必须是笔记本清单本身（页脚那枚按钮用的同一个 showMenu），第一项就能点。
    final Finder pick = find.byWidgetPredicate(
      (Widget w) => w is PopupMenuItem<String> && w.value == nb.id,
    );
    expect(pick, findsOneWidget, reason: '清单里一册笔记本一项');
    await tester.tap(pick);
    await tester.pumpAndSettle();

    expect(hub.lib.notebookById(nb.id)!.bookIds, contains(b.id), reason: '点了就该真收进去');
    await drainToast(tester);
  });

  testWidgets('右键只是「对这本做点什么」：不会顺手改选择集', (WidgetTester tester) async {
    await openWindow(tester);
    final Book a = bookOf(rowIds(tester)[0]);
    final Book b = bookOf(rowIds(tester)[1]);

    await tester.tap(rowOf(a.id));
    await tester.pump();
    expect(find.textContaining('选中 1 本'), findsOneWidget, reason: '先勾一本，作为基准');

    await rightClick(tester, rowOf(b.id));
    expect(find.textContaining('选中 1 本'), findsOneWidget, reason: '右键不该把 b 也勾上，也不该把 a 取消');
  });

  testWidgets('封面视图里的卡片同样接右键', (WidgetTester tester) async {
    await openWindow(tester);
    // 卡片没有 librow: 那个 key（rowIds 只在列表视图里作数），所以先按列表的
    // 顺序认定一本，再切到封面视图去点它。
    final Book b = bookOf(rowIds(tester).first);
    await tester.tap(find.byTooltip('封面视图'));
    await tester.pump();

    // 卡片把书名画了两遍（封面上那行 + 封面下方那行），取下面那行来右键。
    await rightClick(tester, find.text(b.title).last);

    expect(menuItemCount(tester), 3, reason: '卡片和列表行共用同一份菜单');
    expect(find.text('打开详情'), findsOneWidget);
  });

  testWidgets('选书模式：右键里的「加入笔记本…」是灰的（这一模式下页脚本来就没有它）', (WidgetTester tester) async {
    await openWindow(tester);
    libraryWindow.show(mode: LibraryMode.pick, title: '选择书籍');
    await tester.pump();
    final Book b = bookOf(rowIds(tester).first);

    await rightClick(tester, rowOf(b.id));

    final Finder grey = find.ancestor(
      of: find.text('加入笔记本…'),
      matching: find.byWidgetPredicate(
        (Widget w) => w is PopupMenuItem && w.enabled == false,
      ),
    );
    expect(grey, findsOneWidget, reason: '这一模式下没有收书的地方，就不该留一个能点的入口');
  });
}