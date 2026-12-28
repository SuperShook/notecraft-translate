// 「选文件夹」浮层的验收测试。
//
// 这里钉的是这一层的契约：**列出哪些文件夹、每条长什么样、点完交回什么**。
// 三条容易写错、且错了没人立刻发现的：
//   1. 系统文件夹混进来（它们不是容器，「放进最近使用的笔记本」明天就没了）；
//   2. 副标题只写父名（平铺列表里两个不同的「笔记」就分不出来了）；
//   3. 取消与「不放进任何文件夹」都拿 null 表示（调用方必然写错其中一个）。
//
// 为什么每个断言都要用 rowName / rowSub 两种找法，而不是 find.text：
//   子文件夹那一行左右两栏都可能有名字（主文本 = 它自己，右侧 = 从根算起的链），
//   find.text('甲之一') 会同时命中两个 Text。用 textAlign 区分左右两栏，断言
//   才不会因为「碰巧有两处同名文字」而变松或变脆。
//   根层文件夹的链只有它自己，右侧**不再**写名字（写了就是两栏同一个名字的噪声），
//   所以根层那一行的右侧必须是空的。
//
// 拿 hub 的方式与 folder_tree_test.dart 一致：直接改进程内的种子库，
// setUp / tearDown 各复位一次，用例之间不串味。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft/demo/folder_picker.dart';
import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft/demo/tokens.dart';

/// 浮层交回来的结果。null = 还没答完（测试里就是失败信号的来源）。
FolderPick? got;

/// 行主文本（左栏，文件夹名）。
Finder rowName(String s) => find.byWidgetPredicate(
  (Widget w) => w is Text && w.data == s && w.textAlign != TextAlign.right,
);

/// 行副标题（右栏，从根算起的完整路径）。
Finder rowSub(String s) => find.byWidgetPredicate(
  (Widget w) => w is Text && w.data == s && w.textAlign == TextAlign.right,
);

/// 列表里的一行（行的 Container 用自己的内边距认出来：上下 7、右 12；
/// 表头/表尾的内边距不是这三个数）。
Finder rowBoxes() => find.byWidgetPredicate((Widget w) {
  if (w is! Container) return false;
  final EdgeInsetsGeometry? p = w.padding;
  return p is EdgeInsets && p.top == 7 && p.bottom == 7 && p.right == 12;
});

/// 宿主：一个按钮，点开浮层。按钮压在底部 —— 左上角那块空地留给「点外面」。
Widget host({required String title, bool allowNone = false}) => MaterialApp(
  theme: noteTheme(NoteTokens.light, Brightness.light),
  home: Scaffold(
    body: Align(
      alignment: Alignment.bottomCenter,
      child: Builder(
        builder: (BuildContext c) => TextButton(
          onPressed: () async {
            got = await showFolderPicker(c, title: title, allowNone: allowNone);
          },
          child: const Text('打开选文件夹'),
        ),
      ),
    ),
  ),
);

/// 打开浮层并等入场动画走完。用 pump(400ms) 不用 pumpAndSettle：
/// 浮层里若有持续动效，pumpAndSettle 会一直等下去。
Future<void> open(WidgetTester tester, {String title = '移动到文件夹', bool allowNone = false}) async {
  got = null;
  await tester.pumpWidget(host(title: title, allowNone: allowNone));
  await tester.tap(find.text('打开选文件夹'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// 一个动作之后：等退场动画走完，并让 showFolderPicker 的续体跑完。
Future<void> settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

/// 点一行之前必须先确保它在视口里（列表会滚），否则 tap 会打空。
Future<void> tapRow(WidgetTester tester, Finder row) async {
  await tester.ensureVisible(row);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.tap(row);
  await settle(tester);
}

void main() {
  setUp(resetDemoState);
  tearDown(resetDemoState);

  testWidgets('列出全部非系统文件夹，副标题是从根算起的完整路径', (WidgetTester tester) async {
    final NbFolder a = createFolder('甲');
    final NbFolder a1 = createFolder('甲之一');
    expect(moveFolderInto(a1.id, a.id), isTrue);

    await open(tester);

    final List<NbFolder> want = kFolders.where((NbFolder f) => !f.isSystem).toList();
    expect(want.length, 8); // 6 个种子 + 甲 + 甲之一
    for (final NbFolder f in want) {
      expect(rowName(f.name), findsOneWidget, reason: '缺了「${f.name}」');
      if (f.path.length > 1) {
        expect(
          rowSub(f.path.map((NbFolder x) => x.name).join(' › ')),
          findsOneWidget,
          reason: '「${f.name}」的副标题不是从根算起的完整链',
        );
      } else {
        // 根层：链就是它自己，右侧再写一遍等于把同一个名字并排显示两次。
        expect(rowSub(f.name), findsNothing, reason: '「${f.name}」在根层，副标题该是空的');
      }
    }
    // 只写父名的话这两句会变成 '甲之一' 与 '—'，而不是带根的那条链。
    expect(rowSub('甲 › 甲之一'), findsOneWidget);
    expect(rowName('甲'), findsOneWidget);
    // 行数 = 文件夹数（每条一行，没有多出来的行）。认的是行自己的内边距。
    expect(rowBoxes(), findsNWidgets(want.length));
    // allowNone 默认关：不该出现那一项。
    expect(find.text('不放进任何文件夹'), findsNothing);
  });

  testWidgets('三个系统文件夹一条都不出现（副标题里也没有）', (WidgetTester tester) async {
    expect(kFolders.where((NbFolder f) => f.isSystem).length, 3);
    await open(tester);

    const List<String> sys = <String>['所有笔记本', '未被收录的笔记本', '最近使用的笔记本'];
    for (final String n in sys) {
      expect(find.text(n), findsNothing, reason: '不该列出系统文件夹「$n」');
      expect(find.textContaining(n), findsNothing, reason: '副标题里也不该出现「$n」');
    }
    // 非系统的必须在，否则上面三条是空跑。
    expect(rowName('政治 / 历史'), findsOneWidget);
  });

  testWidgets('三级嵌套里最深的缩进最大，每层正好多 16', (WidgetTester tester) async {
    final NbFolder l1 = createFolder('层一');
    final NbFolder l2 = createFolder('层二');
    final NbFolder l3 = createFolder('层三');
    expect(moveFolderInto(l2.id, l1.id), isTrue);
    expect(moveFolderInto(l3.id, l2.id), isTrue);
    // 先确认它们真是同一棵树里的祖孙，而不是三行碰巧同名。
    expect(l3.path.map((NbFolder f) => f.id).toList(), <String>[l1.id, l2.id, l3.id]);

    await open(tester);
    final double d1 = tester.getTopLeft(rowName('层一')).dx;
    final double d2 = tester.getTopLeft(rowName('层二')).dx;
    final double d3 = tester.getTopLeft(rowName('层三')).dx;
    expect(d2 - d1, 16);
    expect(d3 - d2, 16);
    expect(d3, greaterThan(d1));
  });

  testWidgets('点某一行 -> picked=true 且 id 是它，然后关掉', (WidgetTester tester) async {
    final NbFolder a = createFolder('要选中的文件夹');
    await open(tester);
    expect(rowName('要选中的文件夹'), findsOneWidget);

    await tapRow(tester, rowName('要选中的文件夹'));

    expect(got, isNotNull);
    expect(got!.picked, isTrue);
    expect(got!.folderId, a.id);
    expect(find.text('要选中的文件夹'), findsNothing); // 选完就关
  });

  testWidgets('选中的是子文件夹时交回的是子文件夹自己的 id', (WidgetTester tester) async {
    final NbFolder a = createFolder('父');
    final NbFolder a1 = createFolder('子');
    expect(moveFolderInto(a1.id, a.id), isTrue);
    await open(tester);

    await tapRow(tester, rowName('子'));

    expect(got, isNotNull);
    expect(got!.picked, isTrue);
    expect(got!.folderId, a1.id);
    expect(got!.folderId, isNot(a.id));
  });

  testWidgets('allowNone：第一项是「不放进任何文件夹」，点它得 picked(true)/null', (WidgetTester tester) async {
    final NbFolder a = createFolder('甲');
    await open(tester, allowNone: true);

    final Finder none = find.text('不放进任何文件夹');
    expect(none, findsOneWidget);
    // 它在第一项：比所有文件夹行都靠上。
    expect(tester.getTopLeft(rowName(a.name)).dy, greaterThan(tester.getTopLeft(none).dy));

    await tapRow(tester, none);

    expect(got, isNotNull);
    expect(got!.picked, isTrue);
    expect(got!.folderId, isNull);
  });

  testWidgets('点外面 -> picked=false', (WidgetTester tester) async {
    await open(tester);
    await tester.tapAt(const Offset(5, 5)); // 左上角，压在挡板上
    await settle(tester);

    expect(got, isNotNull);
    expect(got!.picked, isFalse);
    expect(got!.folderId, isNull);
  });

  testWidgets('Esc -> picked=false', (WidgetTester tester) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);

    expect(got, isNotNull);
    expect(got!.picked, isFalse);
    expect(got!.folderId, isNull);
  });

  testWidgets('点「取消」-> picked=false', (WidgetTester tester) async {
    await open(tester);
    await tester.tap(find.text('取消'));
    await settle(tester);

    expect(got, isNotNull);
    expect(got!.picked, isFalse);
  });

  testWidgets('一个非系统文件夹都没有时给空态一句', (WidgetTester tester) async {
    for (final NbFolder f in kFolders.where((NbFolder f) => !f.isSystem).toList()) {
      expect(removeFolder(f), isTrue);
    }
    expect(kFolders.any((NbFolder f) => !f.isSystem), isFalse);

    await open(tester);
    expect(find.text('还没有文件夹，先去书架建一个'), findsOneWidget);
    // 系统文件夹不许冒出来充数。
    expect(find.text('政治 / 历史'), findsNothing);
  });

  testWidgets('面板宽 360、最高 420，装不下就让列表滚', (WidgetTester tester) async {
    for (int i = 0; i < 30; i++) {
      createFolder('文件夹 $i');
    }
    await open(tester);

    final Size panel = tester.getSize(find.byType(SingleChildScrollView));
    expect(panel.width, 360);
    expect(panel.height, lessThan(420));
    // 滚得动：最后一个在视口下面，但确实已经建出来了（不是被懒加载省掉）。
    expect(rowName('文件夹 29'), findsOneWidget);
    expect(tester.getTopLeft(rowName('文件夹 29')).dy, greaterThan(420));
  });
}
