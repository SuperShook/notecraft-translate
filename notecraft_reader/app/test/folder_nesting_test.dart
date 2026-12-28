// Notecraft · 文件夹嵌套（parentId）在书架界面这一侧。
//
// 数据层（core 的 parentId / setFolderParent / moveFolderInto）早就有了，这一层钉的
// 是界面真的接上了它：进得去、退得回、拖得进、建在当前层。
//
// 覆盖：
// ① 进到子文件夹后，文件夹格列的是**这一层的子文件夹**（不是根层那批），非根层里
//    也没有系统文件夹；
// ② 面包屑画整条链，点中间那一节真的回到中间那层（嵌套之后「第几节」没有稳定含义）；
// ③ 文件夹拖到文件夹卡**中间** = 放进去：parentId 变了、它从当前层消失；
// ④ 拖到两侧**窄边** = 只换位，parentId 不许动（最容易写错的一条）；
// ⑤ 笔记本拖到文件夹卡上 = **移动**（先移出旧归属，结果 = 只属于这一格）；
// ⑤b 按住 Ctrl 拖 = 复制归属（旧的一条都不动，两处都有）；
// ⑤c 拖到「未被收录的笔记本」那张卡 = 移出全部归属；
// ⑥ 拖到自己 / 拖到「拖过去不会改变任何东西」的文件夹 → 判无效，一个字节都不改；
// ⑦ 在子文件夹里点「新建文件夹」→ 新文件夹就建在这一层里；
// ⑧ 已经在目标文件夹里的笔记本连高亮都不亮；拖进去之后那一格的「N 本」当场就变；
// ⑨ 列表视图那一行的「N 本」同样当场就变（网格那条在 ⑤ 里）。
//
// ⚠️ 拖拽手势与 shelf_reorder_test.dart 用同一套配方（产品代码用 LongPressDraggable，
// 起拖延时 220ms）：startGesture → pump(320ms) → 移 14px → moveTo → up。
// 这份脚手架是刻意重复的：两个文件各自要能单跑。
import 'package:flutter/material.dart';
// LogicalKeyboardKey：按住 Ctrl 拖 = 复制归属那一条要真的按下修饰键。
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft/demo/shelf_area.dart';
import 'package:notecraft/demo/tokens.dart';
import 'package:notecraft_core/notecraft_core.dart';

Widget host(Widget child) => MaterialApp(
  theme: noteTheme(NoteTokens.light, Brightness.light),
  darkTheme: noteTheme(NoteTokens.dark, Brightness.dark),
  home: Scaffold(body: child),
);

/// 产品代码里那两种落点标记（shelf_area.dart 的 _DragTile._mark）的 key：
/// 两侧 = 那条 2px 插入线，中间 = 整张卡高亮。两者必须能分开认。
const ValueKey<String> kDragMarkKey = ValueKey<String>('drag-insert-mark');
const ValueKey<String> kIntoMarkKey = ValueKey<String>('drag-into-mark');

/// 某一格（文件夹卡 / 文件夹行 / 书本卡 / 书本行）的外框抓手。
///
/// 名字在别处也出现时（子文件夹的名字会同时出现在面包屑上），要挑出真的包着
/// DragTarget 的那一格。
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

Finder draggableTileOf(String label) => find.ancestor(
  of: find.text(label).first,
  matching: find.byWidgetPredicate((Widget w) => w is LongPressDraggable),
);

/// 这一层里有没有这张卡片（找不到就是不在这一层）。
bool hasCard(String label) {
  try {
    return tileOf(label).evaluate().isNotEmpty;
  } on StateError {
    return false;
  }
}

/// 文件夹卡的落点：两侧各 22% 宽算换位，中间 56% 算「放进去」。
Offset leftBand(Rect r) => Offset(r.left + 6, r.center.dy);
Offset rightBand(Rect r) => Offset(r.right - 6, r.center.dy);
Offset midOf(Rect r) => r.center;

/// 文件夹列表行同理，只是换成上下两个窄边。
Offset topBand(Rect r) => Offset(r.center.dx, r.top + 4);
Offset bottomBand(Rect r) => Offset(r.center.dx, r.bottom - 4);

/// 按住 → 越过 220ms 起拖延时 → 移到落点，**不松手**（留给调用方先查画面）。
Future<TestGesture> hoverTile(WidgetTester tester, Finder src, Offset at) async {
  final Offset from = tester.getCenter(src);
  final TestGesture g = await tester.startGesture(from);
  await tester.pump(const Duration(milliseconds: 320));
  await g.moveTo(from + const Offset(14, 0));
  await tester.pump();
  await g.moveTo(at);
  await tester.pump();
  return g;
}

/// 拖到 [target] 格上的 [at] 落点并松手。
Future<void> dragTile(
  WidgetTester tester,
  Finder src,
  Finder target,
  Offset Function(Rect rect) at,
) async {
  final TestGesture g = await hoverTile(tester, src, at(tester.getRect(target)));
  await g.up();
  await tester.pumpAndSettle();
}

List<String> folderIds() => hub.lib.folders.map((BookFolder f) => f.id).toList();

/// 根层 / 某一层的文件夹（和界面上陈列的是同一份取数）。
List<String> rootLayerIds() => sortedFolders(0).map((NbFolder f) => f.id).toList();
List<String> layerIds(String parentId) =>
    sortedFolders(0, parentId: parentId).map((NbFolder f) => f.id).toList();

NbFolder folder(String id) => kFolders.firstWhere((NbFolder f) => f.id == id);
Nb book(String title) => kBooks.firstWhere((Nb b) => b.title == title);

/// 期望顺序：把 [src] 从完整列表里拿掉，再插到 [dst] 的前 / 后。
List<String> moved(List<String> all, String src, String dst, {bool before = true}) {
  final List<String> out = <String>[...all]..remove(src);
  final int at = out.indexOf(dst);
  out.insert(before ? at : at + 1, src);
  return out;
}

void main() {
  setUp(resetDemoState);
  tearDown(resetDemoState);

  Future<void> pumpShelf(WidgetTester tester, {Size size = const Size(1600, 1000)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host(ShelfArea(onGoArea: (_) {})));
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 点一下文件夹卡 = 进到它那一层（_DragTile 的 onStillTap → onOpen）。
  Future<void> openFolder(WidgetTester tester, String name) async {
    await tester.tap(tileOf(name));
    await tester.pumpAndSettle();
  }

  /// 甲 → 甲之一 → 甲之一的儿子；外加同层的「甲之二」。
  ({NbFolder a, NbFolder a1, NbFolder a2, NbFolder deep}) nest() {
    final NbFolder a = createFolder('甲');
    final NbFolder a1 = createFolder('甲之一');
    final NbFolder a2 = createFolder('甲之二');
    final NbFolder deep = createFolder('甲之一的儿子');
    expect(moveFolderInto(a1.id, a.id), isTrue);
    expect(moveFolderInto(a2.id, a.id), isTrue);
    expect(moveFolderInto(deep.id, a1.id), isTrue);
    return (a: a, a1: a1, a2: a2, deep: deep);
  }

  testWidgets('进到子文件夹后，文件夹格列的是这一层的子文件夹（不是根层那批）', (WidgetTester tester) async {
    final ({NbFolder a, NbFolder a1, NbFolder a2, NbFolder deep}) t = nest();
    await pumpShelf(tester);
    expect(hasCard('甲'), isTrue, reason: '根层里它是一张卡');

    await openFolder(tester, '甲');
    expect(hasCard('甲之一'), isTrue);
    expect(hasCard('甲之二'), isTrue);
    expect(hasCard('物理教材'), isFalse, reason: '根层那批不该出现在这一层');
    expect(hasCard('甲'), isFalse, reason: '自己不是自己的子项');
    expect(hasCard('甲之一的儿子'), isFalse, reason: '孙辈不平铺上来');

    await openFolder(tester, '甲之一');
    expect(hasCard('甲之一的儿子'), isTrue);
    expect(hasCard('甲之二'), isFalse);
    expect(t.deep.parentId, t.a1.id);
  });

  testWidgets('面包屑是完整链（三级），点中间那一节真的回到中间那层', (WidgetTester tester) async {
    final ({NbFolder a, NbFolder a1, NbFolder a2, NbFolder deep}) t = nest();
    await pumpShelf(tester);
    await openFolder(tester, '甲');
    await openFolder(tester, '甲之一');

    // 书架 › 甲 › 甲之一：中间那一节「甲」在屏幕上只有面包屑这一处。
    expect(find.text('书架'), findsOneWidget);
    expect(find.text('甲'), findsOneWidget, reason: '中间那一节');
    expect(hasCard('甲之一的儿子'), isTrue, reason: '现在在甲之一这一层');

    await tester.tap(find.text('甲'));
    await tester.pumpAndSettle();

    expect(hasCard('甲之一'), isTrue, reason: '回到甲那一层，看到的是它的子文件夹');
    expect(hasCard('甲之一的儿子'), isFalse);
    expect(find.text('甲之一的儿子'), findsNothing);
    expect(t.a1.parentId, t.a.id, reason: '点面包屑不改任何归属');
  });

  testWidgets('文件夹拖到文件夹卡的中间 = 放进去：parentId 变了、它从当前层消失', (WidgetTester tester) async {
    await pumpShelf(tester);
    expect(folder('pol').parentId, isNull);

    await dragTile(tester, draggableTileOf('政治 / 历史'), tileOf('物理教材'), midOf);

    expect(folder('pol').parentId, 'phys');
    expect(layerIds('phys'), contains('pol'));
    expect(rootLayerIds(), isNot(contains('pol')));
    expect(hasCard('政治 / 历史'), isFalse, reason: '它已经不在这一层了');
    expect(hasCard('物理教材'), isTrue);
  });

  testWidgets('文件夹拖到窄边 = 只换位，parentId 不许动', (WidgetTester tester) async {
    await pumpShelf(tester);
    final List<String> before = folderIds();

    await dragTile(tester, draggableTileOf('哲学 · 思想'), tileOf('计算机'), rightBand);

    expect(folderIds(), moved(before, 'phil', 'cs', before: false));
    expect(folder('phil').parentId, isNull, reason: '换位不动归属');
    expect(folder('cs').parentId, isNull);
  });

  testWidgets('笔记本拖到文件夹卡上 = 移动到它（原文件夹不再有它）', (WidgetTester tester) async {
    await pumpShelf(tester);
    expect(book('尼采研究').folderIds, <String>['phil']);
    // 「N 本」只算直属笔记本 —— 这一格现在是物理教材的两本。
    expect(find.descendant(of: tileOf('物理教材'), matching: find.text('2 本')), findsOneWidget);

    await dragTile(tester, tileOf('尼采研究'), tileOf('物理教材'), midOf);

    expect(book('尼采研究').folderIds, <String>['phys'], reason: '拖过去是移动：只属于这一格');
    expect(book('尼采研究').folderIds, isNot(contains('phil')), reason: '旧归属被摘掉了');
    expect(
      find.descendant(of: tileOf('哲学 · 思想'), matching: find.text('1 本')),
      findsOneWidget,
      reason: '原来那一格只剩阿甘本（尼采研究走了）',
    );
    expect(
      find.descendant(of: tileOf('物理教材'), matching: find.text('3 本')),
      findsOneWidget,
      reason: '界面上这一格的「N 本」当场就变了',
    );
    expect(
      find.descendant(of: tileOf('物理教材'), matching: find.text('2 本')),
      findsNothing,
      reason: '拖之前的那个数字不该还留着',
    );

    // 落在文件夹卡的**边上**同样算「放进去」：笔记本本来就不在这一格里排队。
    await dragTile(tester, tileOf('阿甘本'), tileOf('计算机'), leftBand);
    expect(book('阿甘本').folderIds, contains('cs'));
  });

  testWidgets('列表视图：拖一本进去后那一行的「N 本」也当场变', (WidgetTester tester) async {
    await pumpShelf(tester);
    await tester.tap(find.byTooltip('文件夹列表排列'));
    await tester.pumpAndSettle();
    // 先证明确实换成了列表：行高 36，卡片高 82。
    expect(tester.getRect(tileOf('物理教材')).height, lessThan(60));

    expect(find.descendant(of: tileOf('物理教材'), matching: find.text('2 本')), findsOneWidget);
    expect(book('尼采研究').folderIds, isNot(contains('phys')));

    // 笔记本落在行上不分上下窄边 —— 笔记本之间没有顺序，整行都是「放进去」。
    await dragTile(tester, tileOf('尼采研究'), tileOf('物理教材'), midOf);

    expect(book('尼采研究').folderIds, contains('phys'));
    expect(
      find.descendant(of: tileOf('物理教材'), matching: find.text('3 本')),
      findsOneWidget,
      reason: '列表那一行的计数也要当场变',
    );
    expect(find.descendant(of: tileOf('物理教材'), matching: find.text('2 本')), findsNothing);
  });

  testWidgets('拖到自己 / 拖到已经属于自己的文件夹：什么都不发生', (WidgetTester tester) async {
    final ({NbFolder a, NbFolder a1, NbFolder a2, NbFolder deep}) t = nest();
    await pumpShelf(tester);
    final List<String> before = folderIds();

    // 拖到自己身上：整张卡都不收，连中间那一档也不收。
    final Finder self = tileOf('甲');
    final TestGesture g = await hoverTile(
      tester,
      draggableTileOf('甲'),
      midOf(tester.getRect(self)),
    );
    expect(find.byKey(kIntoMarkKey), findsNothing);
    expect(find.byKey(kDragMarkKey), findsNothing);
    await g.up();
    await tester.pumpAndSettle();
    expect(folderIds(), before);
    expect(folder(t.a.id).parentId, isNull);
    expect(t.a1.parentId, t.a.id);

    // 「拖进自己的子孙」在界面里造不出来：子孙只出现在更深的层里，和它的祖先
    // 不可能同屏。那条防线在数据层（见 folder_tree_test.dart 的环用例），这里
    // 只钉住界面这一侧真造得出来的两种无效落点。
    expect(moveFolderInto(t.a.id, t.a1.id), isFalse, reason: '祖先进子孙 = 环');
    expect(folder(t.a.id).parentId, isNull);
  });

  testWidgets('笔记本拖到它已经属于的文件夹上：不亮高亮、也不加第二遍', (WidgetTester tester) async {
    await pumpShelf(tester);
    expect(book('量子力学').folderIds, contains('phys'));

    final TestGesture g = await hoverTile(
      tester,
      tileOf('量子力学'),
      midOf(tester.getRect(tileOf('物理教材'))),
    );
    expect(find.byKey(kIntoMarkKey), findsNothing, reason: '已经在里面了，亮起来只会骗用户');
    await g.up();
    await tester.pumpAndSettle();

    expect(book('量子力学').folderIds.where((String id) => id == 'phys').length, 1, reason: '不该加第二遍');
    expect(
      find.descendant(of: tileOf('物理教材'), matching: find.text('2 本')),
      findsOneWidget,
      reason: '本数也不该动',
    );
  });

  testWidgets('在子文件夹里点「新建文件夹」→ 建在这一层里', (WidgetTester tester) async {
    final ({NbFolder a, NbFolder a1, NbFolder a2, NbFolder deep}) t = nest();
    await pumpShelf(tester);
    await openFolder(tester, '甲');

    await tester.tap(find.text('新建文件夹'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '甲之三');
    await tester.tap(find.text('新建'));
    await tester.pumpAndSettle();

    final NbFolder created = kFolders.firstWhere((NbFolder f) => f.name == '甲之三');
    expect(created.parentId, t.a.id);
    expect(layerIds(t.a.id), contains(created.id));
    expect(rootLayerIds(), isNot(contains(created.id)));
  });

  testWidgets('非根层没有系统文件夹，也没有「排到系统项之后」的落点', (WidgetTester tester) async {
    final ({NbFolder a, NbFolder a1, NbFolder a2, NbFolder deep}) t = nest();
    await pumpShelf(tester);
    await openFolder(tester, '甲');

    for (final String name in <String>['所有笔记本', '未被收录的笔记本', '最近使用的笔记本']) {
      expect(hasCard(name), isFalse, reason: '子层里不该有 $name');
      expect(find.text(name), findsNothing);
    }
    expect(layerIds(t.a.id).any((String id) => kSystemFolderOrder.contains(id)), isFalse);

    // 这一层只剩两种落点：两侧窄边换位、中间放进去（文件夹卡默认是网格）。
    final List<String> before = folderIds();
    final Rect r = tester.getRect(tileOf('甲之一'));
    final TestGesture g = await hoverTile(tester, draggableTileOf('甲之二'), leftBand(r));
    expect(find.byKey(kDragMarkKey), findsOneWidget);
    expect(find.byKey(kIntoMarkKey), findsNothing);
    await g.up();
    await tester.pumpAndSettle();

    expect(folderIds(), moved(before, t.a2.id, t.a1.id));
    expect(folder(t.a1.id).parentId, t.a.id, reason: '窄边只换位');
  });

  testWidgets('按住 Ctrl 拖到文件夹卡上 = 复制归属（两处都有）', (WidgetTester tester) async {
    await pumpShelf(tester);
    expect(book('尼采研究').folderIds, <String>['phil']);

    // 修饰键在**起拖之前**按下：落点亮不亮、松手做什么，两处读的都是它。
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);

    final TestGesture g = await hoverTile(
      tester,
      tileOf('尼采研究'),
      midOf(tester.getRect(tileOf('物理教材'))),
    );
    expect(find.byKey(kIntoMarkKey), findsOneWidget, reason: '复制是有效操作，这一格要亮');
    await g.up();
    await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

    expect(book('尼采研究').folderIds, contains('phil'), reason: '复制一条旧归属都不动');
    expect(book('尼采研究').folderIds, contains('phys'), reason: '目标那一条加上了');
    expect(book('尼采研究').folderIds.length, 2, reason: '两处都有，不是搬家');
    expect(find.descendant(of: tileOf('物理教材'), matching: find.text('3 本')), findsOneWidget);
    expect(
      find.descendant(of: tileOf('哲学 · 思想'), matching: find.text('2 本')),
      findsOneWidget,
      reason: '原文件夹还要留着它',
    );
  });

  testWidgets('拖到「未被收录的笔记本」那张卡 = 移出全部文件夹', (WidgetTester tester) async {
    await pumpShelf(tester);
    expect(book('尼采研究').folderIds, <String>['phil']);

    final TestGesture g = await hoverTile(
      tester,
      tileOf('尼采研究'),
      midOf(tester.getRect(tileOf('未被收录的笔记本'))),
    );
    // 别的系统文件夹都不收东西，这一格收 —— 而且走「放进去」那一档：整卡亮，
    // 不是「排到系统块之后」那条插入线。
    expect(find.byKey(kIntoMarkKey), findsOneWidget);
    expect(find.byKey(kDragMarkKey), findsNothing);
    await g.up();
    await tester.pumpAndSettle();

    expect(book('尼采研究').folderIds, isEmpty, reason: '一个文件夹都不剩');
    expect(
      find.descendant(of: tileOf('哲学 · 思想'), matching: find.text('1 本')),
      findsOneWidget,
      reason: '那一格当场少了一本',
    );

    // 它已经没有任何归属了：再拖一次不会改变任何东西，连高亮都不亮。
    final TestGesture again = await hoverTile(
      tester,
      tileOf('尼采研究'),
      midOf(tester.getRect(tileOf('未被收录的笔记本'))),
    );
    expect(find.byKey(kIntoMarkKey), findsNothing);
    await again.up();
    await tester.pumpAndSettle();
    expect(book('尼采研究').folderIds, isEmpty);
  });

  testWidgets('它还属于别的文件夹时，拖到已经属于的那一格仍然有效（结果 = 只归这一格）', (WidgetTester tester) async {
    await pumpShelf(tester);
    // 政治学导论同时属于「重点书目」与「政治 / 历史」。
    expect(book('政治学导论').folderIds, <String>['key', 'pol']);

    await dragTile(tester, tileOf('政治学导论'), tileOf('政治 / 历史'), midOf);

    expect(book('政治学导论').folderIds, <String>['pol'], reason: '它本来就在这一格里，但把另一条归属摘掉确实是改变');
  });
}
