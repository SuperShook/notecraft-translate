// Notecraft · 书架：文件夹与笔记本的拖拽排序（用户嘴里的「记忆位置」）
//
// 用户原话：「都说是记忆位置了，可我不能拖拽元素排序啊？文件夹和笔记本都是这样」。
// 「记忆位置」在数据上就是 hub.lib.folders / hub.lib.notebooks 这两张表的**下标顺序**
// —— folderOrderOf / bookOrderOf 直接读它，排序方案里的「记忆位置」就是 sort == 0。
// 所以下面断言的全是库里的顺序，不是屏幕像素。
//
// 覆盖：
// ① 文件夹 / 笔记本在网格里拖到目标卡片的右半边 → 排在它后面；左半边 → 排在它前面；
// ② 落位按「相对目标卡片」算，不是绝对下标 —— 当前按别的方案排着时也插得对，
//    并且一落位就把排序切回「记忆位置」（否则拖完看不出变化，用户会以为又坏了）；
// ③ 三个系统文件夹不能拖、也不当插入点（拖到它们身上 = 排到系统块之后）；
// ④ 列表视图（文件夹列表 / 书籍列表）里也能拖；
// ⑤ 新顺序能存能读（LibraryCodec.encode → decode）；
// ⑥ 包上拖拽层之后，点一下仍然是点（回归）；
// ⑦ 两格中间那条 bar：两枚按钮是放大的胶囊、右边缘与书籍格头部那排按钮对齐，
//    换上下 / 双击复位比例这两个行为还在；
// ⑧ 置顶项只在置顶组内换位：落到**任何**非置顶目标（含系统文件夹）上一律判无效 ——
//    _sortPinnedFirst 会把置顶项钉回组首，收了这一拖用户也看不出变化。
//
// ⚠️ 测试里怎么「拖」：产品代码用的是 LongPressDraggable（Draggable 本身没有
// delay 参数），起拖延时 220ms，所以只能 startGesture → pump(320ms) → moveTo → up；
// tester.drag 一按就动，还没到 220ms 就松手了，永远拖不起来。
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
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

/// 两格头部那两枚排序图标的抓手（与 shelf_sort_test 用同一对 key）。
const ValueKey<String> kFolderSortHeadKey = ValueKey<String>('folders-sort-head');
const ValueKey<String> kBooksSortHeadKey = ValueKey<String>('books-sort-head');

Finder folderSortHead() => find.byKey(kFolderSortHeadKey);
Finder booksSortHead() => find.byKey(kBooksSortHeadKey);

/// 产品代码里那条 2px 插入线（shelf_area.dart 的 _DragTile._mark）的 key。
/// 无效落点必须**不画**它 —— 屏幕上看不到任何「要从这里插进去」的样子。
const ValueKey<String> kDragMarkKey = ValueKey<String>('drag-insert-mark');

/// 落在文件夹卡**中间**时的那种标记（整张卡高亮）。文件夹卡现在分三段：
/// 两侧窄边 = 插到前/后（上面那条线），中间 = 放进去（这个）。
const ValueKey<String> kIntoMarkKey = ValueKey<String>('drag-into-mark');

/// 头部那枚按钮现在的 tooltip —— 当前方案名在这里。
String headTip(WidgetTester tester, Finder head) => tester
    .widget<Tooltip>(find.descendant(of: head, matching: find.byType(Tooltip)))
    .message!;

/// 某一格（文件夹卡 / 文件夹行 / 书本卡 / 书本行）的外框抓手。
///
/// 每格最外层都是 DragTarget —— **包括拖不动的系统文件夹**（它收得到拖拽，
/// 只是表示「排到系统块之后」），所以「有没有 DragTarget」判断不了能不能拖；
/// 能不能拖看有没有 Draggable。
/// 名字在侧栏里也出现时（「所有笔记本」就是），要挑出真的包着 DragTarget 的那一格。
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

/// 真的能拖起来的格子（系统文件夹那三格找不到）。
Finder draggableTileOf(String label) => find.ancestor(
  of: find.text(label).first,
  matching: find.byWidgetPredicate((Widget w) => w is LongPressDraggable),
);

/// 网格里的落点：目标卡片的右半边（= 排在它后面）／左半边（= 排在它前面）。
Offset rightHalf(Rect r) => Offset(r.right - 6, r.center.dy);
Offset leftHalf(Rect r) => Offset(r.left + 6, r.center.dy);

/// 列表里的落点：目标行的下四分之一（= 排在它后面）／上四分之一（= 排在它前面）。
Offset bottomQuarter(Rect r) => Offset(r.center.dx, r.bottom - r.height * 0.12);
Offset topQuarter(Rect r) => Offset(r.center.dx, r.top + r.height * 0.12);

/// 把 [src] 拖到 [target] 格上的 [at] 落点并松手。
///
/// 第一小步移动（14px）是让跟手卡先出现，同时也越过产品代码里 8px 的抖动阈值；
/// 第二步才移到真正的落点。
Future<void> dragTile(
  WidgetTester tester,
  Finder src,
  Finder target,
  Offset Function(Rect rect) at,
) async {
  final Offset from = tester.getCenter(src);
  final Offset to = at(tester.getRect(target));
  final TestGesture g = await tester.startGesture(from);
  await tester.pump(const Duration(milliseconds: 320));
  await g.moveTo(from + const Offset(14, 0));
  await tester.pump();
  await g.moveTo(to);
  await tester.pump();
  await g.up();
  await tester.pumpAndSettle();
}

List<String> folderIds() =>
    hub.lib.folders.map((BookFolder f) => f.id).toList();
List<String> bookIds() =>
    hub.lib.notebooks.map((Notebook n) => n.id).toList();

NbFolder folder(String id) => kFolders.firstWhere((NbFolder f) => f.id == id);
Nb book(String title) => kBooks.firstWhere((Nb b) => b.title == title);

/// 期望顺序：把 [src] 从完整列表里拿掉，再插到 [dst] 的前 / 后。
///
/// 期望值现算而不是写死一份清单 —— 种子改了这份清单就会撒谎。
List<String> moved(List<String> all, String src, String dst, {bool before = true}) {
  final List<String> out = <String>[...all]..remove(src);
  final int at = out.indexOf(dst);
  out.insert(before ? at : at + 1, src);
  return out;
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

  /// 点文件夹格头部那枚排序图标，再点菜单里某一项。
  Future<void> pickSort(
    WidgetTester tester,
    String label, {
    required Finder head,
  }) async {
    await tester.tap(head);
    await tester.pumpAndSettle();
    // 菜单在浮层里，比页面后建 —— 同一串字取最后一个才是菜单里那一项。
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  group('书架：文件夹拖拽换位', () {
    testWidgets('文件夹网格：拖到目标卡片的右半边 → 排在它后面', (WidgetTester tester) async {
      await pumpShelf(tester);
      final List<String> before = folderIds();

      await dragTile(tester, draggableTileOf('政治 / 历史'), tileOf('计算机'), rightHalf);

      expect(folderIds(), moved(before, 'pol', 'cs', before: false));
      expect(folderIds().indexOf('pol'), folderIds().indexOf('cs') + 1);
      expect(folderOrderOf(folder('pol')), folderOrderOf(folder('cs')) + 1);
    });

    testWidgets('文件夹网格：拖到目标卡片的左半边 → 排在它前面', (WidgetTester tester) async {
      await pumpShelf(tester);
      final List<String> before = folderIds();

      await dragTile(tester, draggableTileOf('计算机'), tileOf('经济 · 金融'), leftHalf);

      expect(folderIds(), moved(before, 'cs', 'econ'));
      expect(folderOrderOf(folder('cs')), folderOrderOf(folder('econ')) - 1);
    });

    testWidgets('按名称排着的时候拖一下：排序切回「记忆位置」，顺序也真的变了', (WidgetTester tester) async {
      await pumpShelf(tester);
      await pickSort(tester, '名称', head: folderSortHead());
      expect(headTip(tester, folderSortHead()), '排序方式：名称');
      final List<String> before = folderIds();

      await dragTile(tester, draggableTileOf('政治 / 历史'), tileOf('计算机'), rightHalf);

      expect(headTip(tester, folderSortHead()), '排序方式：记忆位置');
      expect(folderIds(), moved(before, 'pol', 'cs', before: false));
    });

    testWidgets('三个系统文件夹不能拖、也不当插入点：拖到它身上 = 排到系统块之后', (WidgetTester tester) async {
      await pumpShelf(tester);
      const String sys = '最近使用的笔记本';
      expect(tileOf(sys), findsOneWidget);
      expect(draggableTileOf(sys), findsNothing);
      final List<String> before = folderIds();

      // 去拖它：按住越过起拖延时再动，什么也不该发生（它不是 Draggable）。
      final TestGesture g = await tester.startGesture(tester.getCenter(tileOf(sys)));
      await tester.pump(const Duration(milliseconds: 320));
      await g.moveTo(tester.getCenter(tileOf('物理教材')));
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      expect(folderIds(), before);

      // 拖到它身上：排到全部系统文件夹之后。
      await dragTile(tester, draggableTileOf('哲学 · 思想'), tileOf(sys), (Rect r) => r.center);
      final int sysCount = hub.lib.folders.where((BookFolder f) => f.system).length;
      expect(sysCount, 3);
      expect(folderIds().indexOf('phil'), sysCount);
      expect(folderIds().length, before.length);
    });

    testWidgets('文件夹列表视图里也能拖：落在目标行的下四分之一 = 排在它后面', (WidgetTester tester) async {
      await pumpShelf(tester);
      await tester.tap(find.byTooltip('文件夹列表排列'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('文件夹网格排列'), findsOneWidget);
      final List<String> before = folderIds();

      await dragTile(tester, draggableTileOf('政治 / 历史'), draggableTileOf('计算机'), bottomQuarter);

      expect(folderIds(), moved(before, 'pol', 'cs', before: false));
    });

    testWidgets('列表里拖到上四分之一 = 排在它前面', (WidgetTester tester) async {
      await pumpShelf(tester);
      await tester.tap(find.byTooltip('文件夹列表排列'));
      await tester.pumpAndSettle();
      final List<String> before = folderIds();

      await dragTile(tester, draggableTileOf('哲学 · 思想'), draggableTileOf('物理教材'), topQuarter);

      expect(folderIds(), moved(before, 'phil', 'phys'));
    });
  });

  group('书架：笔记本拖拽换位', () {
    testWidgets('书网格：拖到目标卡片的右半边 → 排在它后面', (WidgetTester tester) async {
      await pumpShelf(tester);
      final List<String> before = bookIds();

      await dragTile(tester, draggableTileOf('编程基本功'), tileOf('投资与周期'), rightHalf);

      expect(
        bookIds(),
        moved(before, book('编程基本功').id, book('投资与周期').id, before: false),
      );
      expect(
        bookOrderOf(book('编程基本功')),
        bookOrderOf(book('投资与周期')) + 1,
      );
    });

    testWidgets('书籍列表视图里也能拖（落在目标行的下四分之一）', (WidgetTester tester) async {
      await pumpShelf(tester);
      await tester.tap(find.byTooltip('书籍列表排列'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('书籍网格排列'), findsOneWidget);
      final List<String> before = bookIds();

      await dragTile(tester, draggableTileOf('尼采研究'), draggableTileOf('投资与周期'), bottomQuarter);

      expect(
        bookIds(),
        moved(before, book('尼采研究').id, book('投资与周期').id, before: false),
      );
    });

    testWidgets('回归：包上拖拽层之后，点一下仍然是点（文件夹被选中，面包屑多一节）', (
      WidgetTester tester,
    ) async {
      await pumpShelf(tester);
      final int before = find.text('计算机').evaluate().length;

      await tester.tap(tileOf('计算机'));
      await tester.pumpAndSettle();

      expect(find.text('计算机').evaluate().length, greaterThan(before));
    });

    testWidgets('回归：右键菜单还在（拖拽层没有吃掉副键）', (WidgetTester tester) async {
      await pumpShelf(tester);
      await tester.tap(tileOf('计算机'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('打开'), findsWidgets);
    });
  });

  group('书架：新顺序能存能读', () {
    test('LibraryCodec.encode → decode 之后两张表的 id 顺序逐项相等', () {
      final List<String> f0 = folderIds();
      final List<String> b0 = bookIds();

      // 落位是「相对目标项」的：拖到 cs 的右半边 = 排到它后面。
      expect(moveFolderTo('phil', 'cs', before: false), isTrue);
      expect(moveNotebookTo(book('编程基本功').id, book('数学物理方法').id), isTrue);
      expect(folderIds(), isNot(f0));
      expect(bookIds(), isNot(b0));
      expect(folderIds().indexOf('phil'), folderIds().indexOf('cs') + 1);

      final String json = jsonEncode(LibraryCodec.encode(hub.lib));
      final Library back =
          LibraryCodec.decode(jsonDecode(json) as Map<String, dynamic>);

      expect(back.folders.map((BookFolder f) => f.id).toList(), folderIds());
      expect(back.notebooks.map((Notebook n) => n.id).toList(), bookIds());
    });
  });

  group('书架：两格中间那条 bar', () {
    /// 中间那条 bar：既是分割线，也是拖拽把手。
    Finder midBar() => find.byWidgetPredicate(
      (Widget w) => w is MouseRegion && w.cursor == SystemMouseCursors.resizeRow,
    );

    /// 靠右那枚胶囊（复位）—— 它的 tooltip 是固定的那句。
    Finder resetPill() => find.byTooltip('双击这条 bar 也能恢复默认比例');

    /// 换上下那枚胶囊的 tooltip 随两格顺序变，所以两种都认。
    Finder swapPill() => find.byWidgetPredicate(
      (Widget w) =>
          w is Tooltip &&
          (w.message == '把书籍换到上面去' || w.message == '把文件夹换到上面去'),
    );

    testWidgets('两枚按钮是放大的胶囊，右边缘与书籍格头部那排按钮齐平（宽屏与窄屏各验一次）', (
      WidgetTester tester,
    ) async {
      for (final Size size in const <Size>[Size(1600, 1000), Size(760, 900)]) {
        await pumpShelf(tester, size: size);

        final Rect pill = tester.getRect(resetPill());
        expect(pill.width, greaterThanOrEqualTo(28), reason: '$size：格子太小，pad 上点不中');
        expect(pill.width, pill.height);
        expect(pill.height, greaterThanOrEqualTo(30));

        // 半圆角胶囊：圆角半径 = 高度的一半。
        final Container box = tester.widget<Container>(
          find.descendant(of: resetPill(), matching: find.byType(Container)).first,
        );
        final BorderRadius radius =
            (box.decoration! as BoxDecoration).borderRadius! as BorderRadius;
        expect(radius.topLeft.x, closeTo(pill.height / 2, 1.5));

        // 右边缘对齐书籍格头部那一排的最后一个：视图切换那枚 _ViewSeg 的外框
        // （它自己还有 2px 内边距 + 1px 描边，所以不能拿里面那枚 seg 来比）。
        final Rect seg = tester.getRect(
          find
              .ancestor(
                of: find.byTooltip('书籍网格排列'),
                matching: find.byWidgetPredicate((Widget w) => w is Container),
              )
              .first,
        );
        expect(
          (pill.right - seg.right).abs(),
          lessThanOrEqualTo(1.0),
          reason: '$size：胶囊右边缘没跟书籍格头部那排按钮对齐',
        );

        expect(swapPill(), findsOneWidget);
      }
    });

    testWidgets('行为没丢：点「换上下」两格真的换了；拖一下改比例，双击复位', (
      WidgetTester tester,
    ) async {
      await pumpShelf(tester);
      // 两格谁在上面：比较两格头部那两枚排序图标的 y（key 唯一，比按文案找稳）。
      expect(
        tester.getRect(folderSortHead()).center.dy,
        lessThan(tester.getRect(booksSortHead()).center.dy),
      );

      await tester.tap(swapPill());
      await tester.pumpAndSettle();
      expect(
        tester.getRect(folderSortHead()).center.dy,
        greaterThan(tester.getRect(booksSortHead()).center.dy),
      );

      final double y0 = tester.getCenter(midBar()).dy;
      await tester.drag(midBar(), const Offset(0, 60));
      await tester.pumpAndSettle();
      expect(tester.getCenter(midBar()).dy, greaterThan(y0 + 30));

      await tester.tap(midBar());
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(midBar());
      await tester.pumpAndSettle();
      expect(tester.getCenter(midBar()).dy, closeTo(y0, 2));
    });
  });

  // 置顶项只在置顶组内换位（library_data 的 _sortPinnedFirst 把置顶固定在各组最前）。
  // 所以「用置顶项去拖非置顶项」在数据上会改下标、在屏幕上却纹丝不动 ——
  // 用户看到的仍然是「拖了没反应」。这一组盯住「这种落点必须判为无效」。
  group('书架：置顶项的落点判据', () {
    /// 拖到一半（还没松手）时，屏幕上那条 2px 插入线在不在。
    Finder insertMark() => find.byKey(kDragMarkKey);

    /// 只做「按住 → 起拖 → 移到落点」，**不松手**，留给调用方先检查画面。
    Future<TestGesture> hoverTile(
      WidgetTester tester,
      Finder src,
      Finder target,
      Offset Function(Rect rect) at,
    ) async {
      final Offset from = tester.getCenter(src);
      final Offset to = at(tester.getRect(target));
      final TestGesture g = await tester.startGesture(from);
      await tester.pump(const Duration(milliseconds: 320));
      await g.moveTo(from + const Offset(14, 0));
      await tester.pump();
      await g.moveTo(to);
      await tester.pump();
      return g;
    }

    testWidgets('置顶的「重点书目」拖到非置顶的「物理教材」上：判无效 —— 顺序不变、也不画插入线', (
      WidgetTester tester,
    ) async {
      await pumpShelf(tester);
      // 前提：一个置顶、一个不置顶。种子改了这条测试就该响，而不是悄悄放过。
      expect(folderPinned(folder('key')), isTrue);
      expect(folderPinned(folder('phys')), isFalse);
      final List<String> before = folderIds();
      final int keyAt = before.indexOf('key');

      final TestGesture g = await hoverTile(
        tester,
        draggableTileOf('重点书目'),
        tileOf('物理教材'),
        rightHalf,
      );
      expect(insertMark(), findsNothing, reason: '无效落点不该亮插入线');
      await g.up();
      await tester.pumpAndSettle();

      expect(folderIds(), before, reason: '这一拖在屏幕上看不出变化，就该什么都不发生');
      expect(folderOrderOf(folder('key')), keyAt);
    });

    testWidgets('非置顶的「物理教材」拖到置顶的「重点书目」上：有效 —— 插到非置顶组最前', (
      WidgetTester tester,
    ) async {
      await pumpShelf(tester);
      final List<String> before = folderIds();

      // 正对照：有效落点必须画那条线。否则上一条的 findsNothing 可能只是因为
      // 这条线在这个窗口里压根不出现。
      final TestGesture g = await hoverTile(
        tester,
        draggableTileOf('物理教材'),
        tileOf('重点书目'),
        rightHalf,
      );
      expect(insertMark(), findsOneWidget);
      await g.up();
      await tester.pumpAndSettle();

      expect(folderIds(), moved(before, 'phys', 'key', before: false));
      expect(folderOrderOf(folder('phys')), lessThan(folderOrderOf(folder('pol'))));
    });

    testWidgets('置顶的「重点书目」拖到系统文件夹「所有笔记本」上：同样判无效', (WidgetTester tester) async {
      await pumpShelf(tester);
      expect(folderPinned(folder('key')), isTrue);
      // 前提：这一格真的是系统文件夹（名字就是屏幕上那格的字，别写死 id）。
      expect(
        hub.lib.folders.firstWhere((BookFolder f) => f.name == '所有笔记本').system,
        isTrue,
      );
      final List<String> before = folderIds();
      final int keyAt = before.indexOf('key');

      // 这条落点以前是收的（onSink 把下标排到系统块之后），可置顶项的显示位置
      // 被 _sortPinnedFirst 钉在组首 —— 收下它等于假装落位成功。
      final TestGesture g = await hoverTile(
        tester,
        draggableTileOf('重点书目'),
        tileOf('所有笔记本'),
        rightHalf,
      );
      expect(insertMark(), findsNothing, reason: '系统文件夹不是置顶项，置顶项落上去一样不该亮线');
      await g.up();
      await tester.pumpAndSettle();

      expect(folderIds(), before);
      expect(folderOrderOf(folder('key')), keyAt);
    });
  });

  // 用户原话：「拖拽后移动位置的判定大一点，不要只能鼠标移到那个位置左右几个像素
  // 的距离才行」+「点卡片右下角的『更多操作』，菜单弹在整个窗口的左上角」。
  //
  // 旧规则：列表按上/下四分位 —— 中间整整一半判 none（不动作、不画线）；网格里
  // 必须精准落在卡片矩形内部，卡片之间的 12px 缝完全收不到指针。新规则：格子盒子
  // 把缝也算进去（spacing 变 0、缝并进每格的内边距），列表只留中线 ±6px 当缓冲。
  group('书架：落点判定区与菜单锚点', () {
    /// 拖到一半（还没松手）时，屏幕上那条 2px 插入线在不在。
    Finder insertMark() => find.byKey(kDragMarkKey);

    /// 按住 → 起拖 → 移到绝对坐标 [at]，**不松手**。
    Future<TestGesture> hoverAt(
      WidgetTester tester,
      Finder src,
      Offset at,
    ) async {
      final Offset from = tester.getCenter(src);
      final TestGesture g = await tester.startGesture(from);
      await tester.pump(const Duration(milliseconds: 320));
      await g.moveTo(from + const Offset(14, 0));
      await tester.pump();
      await g.moveTo(at);
      await tester.pump();
      return g;
    }

    /// 把鼠标指针移到某处：悬停才会露出「更多操作」那枚小按钮（触摸端靠长按）。
    Future<void> hoverWithMouse(WidgetTester tester, Offset at) async {
      final TestGesture mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(at);
      await tester.pumpAndSettle();
    }

    testWidgets('点文件夹卡片上那枚「更多操作」：菜单贴着卡片弹，不再跑到窗口左上角', (
      WidgetTester tester,
    ) async {
      await pumpShelf(tester);
      final Finder card = tileOf('计算机');
      final Rect cardRect = tester.getRect(card);
      await hoverWithMouse(tester, cardRect.center);

      await tester.tap(
        find.descendant(of: card, matching: find.byTooltip('更多操作')),
      );
      await tester.pumpAndSettle();

      // 菜单第一项就是「打开」（item_menu.dart:66）。用 raw 泛型找，免得为了一个
      // 类型去 import 产品文件。
      final Rect first = tester.getRect(
        find.byWidgetPredicate((Widget w) => w is PopupMenuItem).first,
      );
      expect(
        first.top,
        greaterThan(100),
        reason: '老 bug：锚点传的是 Offset.zero，菜单弹到整个窗口的左上角去了',
      );
      expect(first.left, greaterThan(cardRect.left), reason: '菜单该贴着自己那张卡片');
      expect(
        first.top,
        greaterThan(cardRect.center.dy),
        reason: '锚点取的是按钮左下角 ⇒ 菜单往下展开',
      );
    });

    testWidgets('书籍卡片：「更多操作」挪到封面右下角，图钉仍在右上角', (WidgetTester tester) async {
      await pumpShelf(tester);
      final Finder card = tileOf('政治学导论'); // 种子里的置顶书
      final Rect r = tester.getRect(card);
      await hoverWithMouse(tester, Offset(r.center.dx, r.top + 20));

      final Rect more = tester.getRect(
        find.descendant(of: card, matching: find.byTooltip('更多操作')),
      );
      final Rect pin = tester.getRect(
        find.descendant(of: card, matching: find.byTooltip('已置顶')),
      );
      expect(more.center.dx, greaterThan(r.center.dx), reason: '更多操作在右半边');
      expect(more.center.dy, greaterThan(r.center.dy), reason: '更多操作在下半边 = 右下角');
      expect(pin.center.dy, lessThan(r.center.dy), reason: '图钉留在右上角');
      expect(pin.center.dy, lessThan(more.center.dy), reason: '两枚不该挤在一起');
    });

    testWidgets('文件夹列表：行的中间 = 放进去（那一半不再是死区），两侧窄边才换位', (
      WidgetTester tester,
    ) async {
      await pumpShelf(tester);
      await tester.tap(find.byTooltip('文件夹列表排列'));
      await tester.pumpAndSettle();

      // 行的正中：旧规则按上/下四分位判，这里离上下边都远，落在「不动作」的
      // 那一半里；现在它是「把被拖的放进这一格」。
      final Finder target = tileOf('计算机');
      final Rect r = tester.getRect(target);
      final TestGesture g = await hoverAt(
        tester,
        draggableTileOf('哲学 · 思想'),
        r.center,
      );
      expect(insertMark(), findsNothing, reason: '中间不是「插到某一侧」');
      expect(find.byKey(kIntoMarkKey), findsOneWidget, reason: '中间是「放进去」');
      await g.up();
      await tester.pumpAndSettle();
      expect(folder('phil').parentId, 'cs');

      // 下窄边仍然是「排在它后面」，而且不许动 parentId。
      final List<String> before = folderIds();
      final Rect row = tester.getRect(tileOf('经济 · 金融'));
      final TestGesture g2 = await hoverAt(
        tester,
        draggableTileOf('政治 / 历史'),
        Offset(row.center.dx, row.bottom - 4),
      );
      expect(insertMark(), findsOneWidget, reason: '下窄边还是「排在它后面」');
      await g2.up();
      await tester.pumpAndSettle();
      expect(folderIds(), moved(before, 'pol', 'econ', before: false));
      expect(folder('pol').parentId, isNull, reason: '窄边只换位，不动归属');
    });

    testWidgets('文件夹网格：指针停在两格之间的缝里 → 也算落点（缝公摊给相邻两格）', (
      WidgetTester tester,
    ) async {
      await pumpShelf(tester);
      final Rect a = tester.getRect(tileOf('政治 / 历史'));
      final Rect b = tester.getRect(tileOf('物理教材'));
      // 格子盒子（DragTarget 的外框）现在把原来那 12px 的缝也算进去 ⇒ 两格正好相接。
      expect(a.right, closeTo(b.left, 0.001), reason: '缝归格子，格与格之间不该再留空隙');

      final List<String> before = folderIds();
      // 卡片宽 = 格子宽 - 12（左右各 6 的内边距），所以 a.right - 2 落在卡片右边
      // 外面 4px —— 从前那里什么都没有。
      final TestGesture g = await hoverAt(
        tester,
        draggableTileOf('计算机'),
        Offset(a.right - 2, a.center.dy),
      );
      expect(insertMark(), findsOneWidget, reason: '缝里也该亮插入线');
      await g.up();
      await tester.pumpAndSettle();

      expect(folderIds(), moved(before, 'cs', 'pol', before: false));
    });
  });
}
