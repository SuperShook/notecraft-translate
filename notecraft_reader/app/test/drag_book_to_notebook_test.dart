// 书籍库拖一本书到书架的笔记本卡上 = 把这本书加进那个笔记本。
//
// 载荷走 drag_bus.dart 的 ShelfDragData（kind: book），落点是笔记本卡外面那层
// DragTarget<ShelfDragData>。钉四件事：
//   ① 拖过去真的加进去了，并且有一句提示；
//   ② 再拖一次不重复、数量不变（只多一句「已经在里面了」）；
//   ③ 「会不会加进去」与「收不收」分开：已经在里面时卡**不亮**，但书仍被接住
//      —— 接住才有那句提示，不然用户在卡上松手只会得到一片沉默；
//   ④ 列表视图那一行同样接得住（网格与列表两种形态都要）。
//
// 书库那一侧单独一条：每一行都是可拖的、载荷是书本身，而且**拖动不会把书库
// 关掉 / 最小化** —— 用户就是一边看着它，一边把书往书架卡片上放。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft/demo/drag_bus.dart';
import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft/demo/library_window.dart';
import 'package:notecraft/demo/shelf_area.dart';
import 'package:notecraft/demo/tokens.dart';

/// 高亮那一层（shelf_area 的 _BookDropTarget）的 key。
const ValueKey<String> kLitKey = ValueKey<String>('book-drop-lit');

const String kInto = '尼采研究';

Widget host(Widget child) => MaterialApp(
  theme: noteTheme(NoteTokens.light, Brightness.light),
  darkTheme: noteTheme(NoteTokens.dark, Brightness.dark),
  home: Scaffold(body: child),
);

/// 某一格上「接书」的那个落点（笔记本卡外面那层）。
Finder bookTargetOf(String title) => find.ancestor(
  of: find.text(title).first,
  matching: find.byWidgetPredicate((Widget w) => w is DragTarget<ShelfDragData>),
);

/// 测试用的一本书：一张能拖的小方块，载荷就是 [data]。
Widget dragSource(ShelfDragData data, String label) => Draggable<ShelfDragData>(
  data: data,
  feedback: const SizedBox(width: 60, height: 20),
  child: SizedBox(width: 110, height: 28, child: Center(child: Text(label))),
);

void main() {
  setUp(resetDemoState);
  tearDown(() {
    libraryWindow.hide();
    resetDemoState();
  });

  /// 按名字取笔记本。书架上的「书」其实是笔记本（见 library_data 的 kBooks）。
  Nb book(String title) => kBooks.firstWhere((Nb b) => b.title == title);

  /// 书库里挑一本**还没进过**目标笔记本的书。
  String aBookOutside(String notebookTitle) {
    final nb = hub.lib.notebookById(book(notebookTitle).id)!;
    return hub.lib.books.firstWhere((b) => !nb.bookIds.contains(b.id)).id;
  }

  int copiesIn(String notebookTitle, String bookId) {
    final nb = hub.lib.notebookById(book(notebookTitle).id)!;
    return nb.bookIds.where((String id) => id == bookId).length;
  }

  String titleOf(String bookId) => hub.lib.bookById(bookId)!.title;

  Future<void> pumpShelfWithSource(WidgetTester tester, ShelfDragData data) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      host(
        Stack(
          children: <Widget>[
            Positioned.fill(child: ShelfArea(onGoArea: (_) {})),
            Positioned(left: 8, top: 8, child: dragSource(data, '拖我')),
          ],
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 按住那张小方块 → 越过起拖阈值 → 移到笔记本卡上，**不松手**。
  Future<TestGesture> hoverBook(WidgetTester tester, String notebookTitle) async {
    final Offset from = tester.getCenter(find.text('拖我'));
    final Offset to = tester.getCenter(bookTargetOf(notebookTitle));
    final TestGesture g = await tester.startGesture(from);
    await tester.pump();
    await g.moveTo(from + const Offset(30, 10));
    await tester.pump();
    await g.moveTo(to);
    await tester.pump();
    return g;
  }

  Future<void> dropBook(WidgetTester tester, String notebookTitle) async {
    final TestGesture g = await hoverBook(tester, notebookTitle);
    await g.up();
    await tester.pumpAndSettle();
  }

  testWidgets('拖一本书到笔记本卡上：真的加进那个笔记本', (WidgetTester tester) async {
    final String bookId = aBookOutside(kInto);
    await pumpShelfWithSource(tester, ShelfDragData(kind: ShelfDragKind.book, id: bookId));
    expect(copiesIn(kInto, bookId), 0);

    // 会加进去的时候，卡要亮：亮起来 = 松手真的会改变什么。
    final TestGesture g = await hoverBook(tester, kInto);
    expect(find.byKey(kLitKey), findsOneWidget);
    await g.up();
    await tester.pumpAndSettle();

    expect(copiesIn(kInto, bookId), 1);
    expect(find.textContaining('加进「$kInto」'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('再拖一次：不重复、数量不变，卡也不再亮', (WidgetTester tester) async {
    final String bookId = aBookOutside(kInto);
    final String title = titleOf(bookId);
    await pumpShelfWithSource(tester, ShelfDragData(kind: ShelfDragKind.book, id: bookId));
    await dropBook(tester, kInto);
    await tester.pump(const Duration(seconds: 3));
    expect(copiesIn(kInto, bookId), 1);

    // 第二次：它已经在这一格里了 —— 不亮，但仍然要接住并说一句。
    final TestGesture g = await hoverBook(tester, kInto);
    expect(find.byKey(kLitKey), findsNothing, reason: '再亮一次就是许一个空的愿');
    await g.up();
    await tester.pumpAndSettle();

    expect(copiesIn(kInto, bookId), 1, reason: '不该加第二遍');
    expect(find.textContaining('《$title》已经在「$kInto」里了'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('列表视图那一行同样接得住', (WidgetTester tester) async {
    final String bookId = aBookOutside(kInto);
    await pumpShelfWithSource(tester, ShelfDragData(kind: ShelfDragKind.book, id: bookId));
    await tester.tap(find.byTooltip('书籍列表排列'));
    await tester.pumpAndSettle();
    // 先证明确实换成了列表：行比网格卡矮得多。
    expect(tester.getRect(bookTargetOf(kInto)).height, lessThan(80));

    await dropBook(tester, kInto);

    expect(copiesIn(kInto, bookId), 1);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('书库那一侧：每行都可拖、载荷是书，拖动不关窗也不最小化', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      host(const Stack(children: <Widget>[Positioned.fill(child: LibraryLayer())])),
    );
    libraryWindow.show(title: '书籍库');
    await tester.pumpAndSettle();

    final Finder rows = find.byWidgetPredicate(
      (Widget w) => w is LongPressDraggable<ShelfDragData>,
    );
    expect(rows, findsWidgets, reason: '书库里每一行都该是拖拽源');
    final LongPressDraggable<ShelfDragData> src = tester.widget<LongPressDraggable<ShelfDragData>>(
      rows.first,
    );
    final ShelfDragData payload = src.data!;
    expect(payload.kind, ShelfDragKind.book);
    expect(hub.lib.bookById(payload.id), isNotNull, reason: '载荷里的 id 得是真的书');

    final Offset from = tester.getCenter(rows.first);
    final TestGesture g = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 320)); // 起拖延时
    await g.moveTo(from + const Offset(80, 120));
    await tester.pump();
    expect(dragBus.isDragging, isTrue, reason: '起拖时把载荷放进 dragBus');
    await g.up();
    await tester.pumpAndSettle();

    expect(dragBus.current, isNull, reason: '松手要清掉，别让下一轮沿用上一轮');
    expect(libraryWindow.isOpen, isTrue, reason: '拖一本书不许把书籍库关掉或最小化 —— 用户要一边看着它一边放');
  });
}
