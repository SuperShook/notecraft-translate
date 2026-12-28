// 冒烟测试：把四个页面都 pump 一遍，用来抓运行时异常（web release 的报错是压缩过的，
// 这里能给出准确的 Dart 堆栈，定位到具体文件行号）。
//
// 另外每个页面都在三档宽度下各跑一次 —— 自适应布局最容易在断点边缘炸。
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft_core/notecraft_core.dart'
    show kAllFolderId, kInboxFolderId, kRecentFolderId, kRecentLimit;

import 'package:notecraft/app_shell.dart';
import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft/demo/review_area.dart';
import 'package:notecraft/demo/shelf_area.dart';
import 'package:notecraft/demo/shell.dart';
import 'package:notecraft/demo/start_page.dart';
import 'package:notecraft/demo/tag_window.dart';
import 'package:notecraft/demo/tokens.dart';
import 'package:notecraft/demo/workspace_area.dart';

Widget host(Widget child) => MaterialApp(
      theme: noteTheme(NoteTokens.light, Brightness.light),
      darkTheme: noteTheme(NoteTokens.dark, Brightness.dark),
      home: Scaffold(body: child),
    );

/// 三档代表尺寸：手机竖屏 / 平板 / 桌面
const List<Size> kSizes = <Size>[
  Size(390, 844),
  Size(1024, 768),
  Size(1600, 1000),
];

/// 清掉演示期的可变状态（置顶 / 评分 / 标签 / 记忆位置 / 文件夹图标 / 删除）。
///
/// 这些状态活在 `library_data.dart` 的进程级单例 `hub` 里 —— 没有存储层，
/// 所以它**就是**「数据库」。代价是：一条测试改了星级，下一条测试读到的
/// 就是被改过的值，而失败信息只会说「期望 5 得到 4」，看不出是被上一条
/// 污染的。`hub.reset()` 重新装一遍种子，等价于把库退回初始状态。
void main() {
  setUp(resetDemoState);
  tearDown(resetDemoState);

  group('开始页', () {
    for (final s in kSizes) {
      testWidgets('能构建 ${s.width.toInt()}×${s.height.toInt()}', (
        WidgetTester tester,
      ) async {
        tester.view.physicalSize = s;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(host(StartPage(onGo: (_) {})));
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull);
        // 三个区都得在开始页上露脸
        expect(find.text('书架'), findsWidgets);
        expect(find.text('工作区'), findsWidgets);
        expect(find.text('复习卡片'), findsWidgets);
      });
    }
  });

  group('书架区', () {
    for (final s in kSizes) {
      testWidgets('能构建 ${s.width.toInt()}×${s.height.toInt()}', (
        WidgetTester tester,
      ) async {
        tester.view.physicalSize = s;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(host(ShelfArea(onGoArea: (_) {})));
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull);
        expect(find.text('文件夹'), findsWidgets);
      });
    }

    testWidgets('网格 ↔ 列表切换，再点开一个文件夹', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(host(ShelfArea(onGoArea: (_) {})));
      await tester.pump(const Duration(milliseconds: 400));

      // 切到列表视图（表头列名是列表视图独有的）。
      // 两格各有自己的切换开关，tooltip 带前缀区分，所以要点「书籍」那一个。
      await tester.tap(find.byTooltip('书籍列表排列').first);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(find.text('学习进度'), findsWidgets);

      // 点一个文件夹 → 面包屑多一节，筛选条上出现「清空筛选」
      await tester.tap(find.text('物理教材').first);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(find.text('清空筛选'), findsWidgets);

      // 清空筛选回到全部
      await tester.tap(find.text('清空筛选').first);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(find.text('清空筛选'), findsNothing);
    });
  });

  // ── 右键菜单与就地编辑（需求第 2、3 条）────────────────────────
  //
  // 这一组只能真点：菜单弹没弹出来、改完界面认不认新值，
  // 看截图是看不出来的（菜单在 Overlay 里，截图那一刻往往已经关了）。
  group('书架：右键菜单与就地编辑', () {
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

    testWidgets('文件夹右键能置顶，角标随之出现', (WidgetTester tester) async {
      await pumpShelf(tester);
      final NbFolder phys = kFolders.firstWhere((NbFolder f) => f.id == 'phys');
      expect(folderPinned(phys), isFalse);

      await tester.tap(find.text('物理教材').first, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('置顶'), findsOneWidget);

      await tester.tap(find.text('置顶'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(folderPinned(phys), isTrue);
      // 置顶后卡上要有图钉
      expect(find.byTooltip('已置顶'), findsWidgets);
      // 而且无视排序规则被挪进最前面那一撮置顶项里 ——
      // 种子里的「重点书目」本来就是置顶的，所以不能断言「排第一」，
      // 只能断言它落在置顶块内。
      //
      // 置顶块**不是**从第 0 个开始：三个系统文件夹（所有笔记本 / 未被收录 /
      // 最近使用的笔记本）固定压在最前，它们不是置顶、也不参与排序。所以先跳过
      // 系统项，再看紧跟着的那一撮。
      final List<NbFolder> sorted = sortedFolders(0);
      final int sysCount = sorted.where((NbFolder f) => f.isSystem).length;
      final List<NbFolder> pinnedBlock =
          sorted.skip(sysCount).takeWhile(folderPinned).toList();
      expect(pinnedBlock.map((NbFolder f) => f.id), contains('phys'));
    });

    testWidgets('书右键 → 修改星级，改完列表认新值', (WidgetTester tester) async {
      await pumpShelf(tester);
      final Nb book = kBooks.first;
      expect(ratingOf(book), 5);

      await tester.tap(find.text(book.title).first, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('修改星级…'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('给这本书打分'), findsOneWidget);

      await tester.tap(find.byTooltip('打 3 分'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(ratingOf(book), 3);
    });

    testWidgets('书右键 → 添加标签，标签进了当前值', (WidgetTester tester) async {
      await pumpShelf(tester);
      final Nb book = kBooks.first;

      await tester.tap(find.text(book.title).first, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加标签…'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.enterText(find.byType(TextField), '待验证');
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(tagsOf(book), contains('待验证'));
    });

    testWidgets('列表视图点星级那一格直接弹窗', (WidgetTester tester) async {
      await pumpShelf(tester);
      await tester.tap(find.byTooltip('书籍列表排列').first);
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('点一下修改评分').first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('给这本书打分'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('给这本书打分'), findsNothing);
    });

    testWidgets('列表视图点标签那一格直接弹窗；没标签的书也能点', (
      WidgetTester tester,
    ) async {
      // 「一个标签都没有」的那一类正是这条用例的重点：命中区盖满整列就是
      // 指它们也能点，只在标签胶囊上挂手势的话这些书没地方可点。
      // 种子照设计稿每个笔记本都带标签，所以先把第一个清空。
      //
      // 改数据要在 pump 之前 —— 这一层不是 ChangeNotifier，界面不会自己
      // 跟着数据变；在产品代码里每次改都由调用方 setState 兜住。
      final Nb bare = kBooks.first;
      setTags(bare, <String>[]);

      await pumpShelf(tester);
      await tester.tap(find.byTooltip('书籍列表排列').first);
      await tester.pumpAndSettle();
      expect(tagsOf(bare), isEmpty);
      expect(find.byTooltip('点一下添加标签'), findsWidgets);

      // 点那一格（此刻没有标签胶囊可点）就应当弹出标签编辑窗
      await tester.tap(find.byTooltip('点一下添加标签').first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('输入标签，回车添加'), findsOneWidget);
      expect(find.text('还没有标签'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('输入标签，回车添加'), findsNothing);
    });
  });

  // ── 需求第 1、3 条里能纯逻辑断言的部分 ────────────────────────
  group('书架：排序两方案与置顶', () {
    /// 把种子里的置顶全部取消。
    ///
    /// 种子（照设计稿）里有三个置顶笔记本，而**置顶永远压过排序规则** ——
    /// 不先清掉它们，测「A-Z 排序」时前面会横着三本跟字母序无关的书，
    /// 断言就变成了在测置顶而不是在测排序。
    void unpinAll() {
      for (final Nb b in kBooks) {
        if (bookPinned(b)) togglePinBook(b);
      }
    }

    test('A-Z 按书名排，记忆位置按自定义序号排', () {
      unpinAll();
      final List<Nb> byName = kBooks.toList()..sort(
        (Nb a, Nb b) => a.title.compareTo(b.title),
      );
      final List<Nb> shown = <Nb>[...kBooks];
      sortBooks(shown, 1);
      expect(shown.map((Nb b) => b.title).toList(), byName.map((Nb b) => b.title).toList());

      // 把最后一本一路挪到最前，记忆位置排序要认这个新位置。
      // 走 `moveBookIn` 而不是直接戳底层列表：它是「上移一位」这个用户
      // 动作的唯一入口，测试要覆盖的正是这条路。
      final Nb last = kBooks.last;
      for (int guard = 0; guard < kBooks.length; guard++) {
        if (bookOrderOf(kBooks.firstWhere((Nb b) => b.id == last.id)) == 0) break;
        moveBookIn(kBooks, kBooks.firstWhere((Nb b) => b.id == last.id), -1);
      }
      final List<Nb> remembered = <Nb>[...kBooks];
      sortBooks(remembered, 0);
      expect(remembered.first.id, last.id);
    });

    test('置顶无视排序规则排最前，且组内仍按规则有序', () {
      final List<Nb> target = kBooks.sublist(0, 4);
      // 先统一成「都没置顶」，这样「挑一个置顶」的因果是干净的：
      // 置顶前它不是第一个，置顶后它必须是第一个。
      for (final Nb b in target) {
        if (bookPinned(b)) togglePinBook(b);
      }
      expect(bookPinned(target[2]), isFalse);

      // 挑第三本置顶 —— 它不该只是「往前挪一位」，而是稳稳在最前
      togglePinBook(target[2]);
      final List<Nb> shown = <Nb>[...target];
      sortBooks(shown, 1);
      expect(shown.first.title, target[2].title);
      // 其余三本仍按 A-Z 有序，否则就是「置顶挑出来、剩下的没排」
      final List<String> rest = shown.skip(1).map((Nb b) => b.title).toList();
      final List<String> expectRest = target
          .where((Nb b) => b.title != target[2].title)
          .map((Nb b) => b.title)
          .toList()
        ..sort();
      expect(rest, expectRest);
    });

    test('上移一位会整份回写记忆位置', () {
      final List<Nb> shown = <Nb>[...kBooks.sublist(0, 3)];
      final int a = bookOrderOf(shown[1]);
      final int b = bookOrderOf(shown[2]);
      moveBookIn(shown, shown[2], -1);
      // 记忆位置是「在第几位」，挪完第 3 个应当换到第 2 个的位置上
      expect(bookOrderOf(shown[2]), a);
      expect(bookOrderOf(shown[1]), b);
    });

    test('已在两端时不动 —— 越界要原样返回而不是崩', () {
      final List<Nb> shown = <Nb>[...kBooks.sublist(0, 3)];
      final List<int> before = shown.map(bookOrderOf).toList();
      moveBookIn(shown, shown.first, -1);
      moveBookIn(shown, shown.last, 1);
      expect(shown.map(bookOrderOf).toList(), before);
    });
  });

  group('工作区', () {
    for (final s in kSizes) {
      testWidgets('能构建 ${s.width.toInt()}×${s.height.toInt()}', (
        WidgetTester tester,
      ) async {
        tester.view.physicalSize = s;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(host(const WorkspaceArea()));
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull);
        expect(find.text('工作区'), findsWidgets);
      });
    }
  });

  group('复习区', () {
    for (final s in kSizes) {
      testWidgets('能构建 ${s.width.toInt()}×${s.height.toInt()}', (
        WidgetTester tester,
      ) async {
        tester.view.physicalSize = s;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(host(const ReviewArea()));
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull);
        expect(find.text('答案'), findsWidgets);
      });
    }
  });

  group('外壳', () {
    for (final s in kSizes) {
      testWidgets('顶栏 + 导航 + 状态栏 ${s.width.toInt()}×${s.height.toInt()}', (
        WidgetTester tester,
      ) async {
        tester.view.physicalSize = s;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: noteTheme(NoteTokens.light, Brightness.light),
            home: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints c) {
                final l = Layout.of(c);
                return Scaffold(
                  body: Column(
                    children: <Widget>[
                      TopBar(
                        dark: false,
                        layout: l,
                        view: AppView.shelf,
                        onToggleTheme: () {},
                        onHome: () {},
                        onMenu: () {},
                        tabs: const <TopTab>[],
                      ),
                      Expanded(
                        child: Row(
                          children: <Widget>[
                            if (l.showSideNav)
                              SideNav(
                                view: AppView.shelf,
                                layout: l,
                                onNav: (_) {},
                              ),
                            Expanded(
                              child: ShelfArea(onGoArea: (_) {}),
                            ),
                          ],
                        ),
                      ),
                      if (!l.useBottomNav)
                        StatusBar(view: AppView.shelf, layout: l)
                      else
                        BottomNav(
                          view: AppView.shelf,
                          onNav: (_) {},
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull);
      });
    }
  });

  // 深色主题下「纸」仍是浅色：纸上的文字必须用 paper* 令牌，
  // 否则会变成浅字压浅纸，看不见。这条断言就是防这个回归。
  test('深色主题：纸上的墨色必须有足够对比度', () {
    double lum(Color c) {
      double ch(double v) {
        v = v / 255.0;
        return v <= 0.03928
            ? v / 12.92
            : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
      }

      return 0.2126 * ch(c.r * 255) +
          0.7152 * ch(c.g * 255) +
          0.0722 * ch(c.b * 255);
    }

    double ratio(Color a, Color b) {
      final la = lum(a), lb = lum(b);
      final hi = math.max(la, lb), lo = math.min(la, lb);
      return (hi + 0.05) / (lo + 0.05);
    }

    for (final t in <NoteTokens>[NoteTokens.light, NoteTokens.dark]) {
      // 正文：≥ 4.5:1
      expect(ratio(t.paperText, t.paper), greaterThanOrEqualTo(4.5),
          reason: '纸上正文对比度不足');
      // 次要文字：≥ 3:1
      expect(ratio(t.paperMuted, t.paper), greaterThanOrEqualTo(3.0),
          reason: '纸上次要文字对比度不足');
    }
  });

  // 正文/次要文字压页面底色的对比度也不能塌 —— 两个主题都要过。
  test('正文与次要文字在页面底色上的对比度', () {
    double lum(Color c) {
      double ch(double v) {
        v = v / 255.0;
        return v <= 0.03928
            ? v / 12.92
            : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
      }

      return 0.2126 * ch(c.r * 255) +
          0.7152 * ch(c.g * 255) +
          0.0722 * ch(c.b * 255);
    }

    double ratio(Color a, Color b) {
      final la = lum(a), lb = lum(b);
      final hi = math.max(la, lb), lo = math.min(la, lb);
      return (hi + 0.05) / (lo + 0.05);
    }

    for (final t in <NoteTokens>[NoteTokens.light, NoteTokens.dark]) {
      expect(ratio(t.text, t.bg), greaterThanOrEqualTo(7.0),
          reason: '正文对比度不足（目标 AAA）');
      expect(ratio(t.muted, t.bg), greaterThanOrEqualTo(4.5),
          reason: '次要文字对比度不足');
      // faint 是「很淡的提示」，放宽到 3:1，但不能再低
      expect(ratio(t.faint, t.bg), greaterThanOrEqualTo(3.0),
          reason: '最淡一级文字也得到 3:1');
    }
  });

  // 文件夹是**笔记本的索引**，不是目录：同一个笔记本可以同时出现在好几个
  // 文件夹里，删掉文件夹不动笔记本、更不动书。所以下面那一行列的永远是
  // 笔记本 —— 书根本没有一级入口，它只在书籍库里等被打开。
  group('书架：文件夹决定下面那一行显示什么', () {
    test('默认态没有额外筛选', () {
      const f = ShelfFilter(folderId: 'all');
      expect(f.atRoot, isTrue);
      expect(f.hasAny, isFalse);
    });

    test('任一筛选都会离开最外层', () {
      expect(const ShelfFilter(folderId: 'all', quick: 2).atRoot, isFalse);
      expect(const ShelfFilter(folderId: 'all', tag: '重点').atRoot, isFalse);
      expect(const ShelfFilter(folderId: 'all', stars: 4).atRoot, isFalse);
      expect(const ShelfFilter(folderId: 'phys').atRoot, isFalse);
    });

    test('「全部笔记本」返回整库', () {
      final all = const ShelfFilter(folderId: 'all').apply();
      expect(all.length, kBooks.length);
    });

    test('点开一个具体文件夹只看它里面的笔记本', () {
      final phys = const ShelfFilter(folderId: 'phys').apply();
      expect(phys, isNotEmpty);
      expect(phys.every((Nb b) => b.folderIds.contains('phys')), isTrue);
      // 而且确实比全库少 —— 否则「只给它里面的」这条恒真，等于没测
      expect(phys.length, lessThan(kBooks.length));
      // 一个笔记本可以同时挂好几个文件夹：归了 phys 的那个也能挂在别处
      expect(
        kBooks.where((Nb b) => b.folderIds.length > 1),
        isNotEmpty,
        reason: '多归属是这个模型的重点，测试数据里得真有',
      );
    });

    test('「最近使用的笔记本」按上次打开倒序，且不收空笔记本', () {
      final recent = const ShelfFilter(folderId: kRecentFolderId).apply();
      expect(recent, isNotEmpty);
      expect(recent.length, lessThanOrEqualTo(kRecentLimit));
      // 从未打开过的排不进来
      expect(recent.every((Nb b) => b.lastReadAt.isNotEmpty), isTrue);
      for (int i = 1; i < recent.length; i++) {
        expect(
          recent[i - 1].lastReadStamp,
          greaterThanOrEqualTo(recent[i].lastReadStamp),
          reason: '最近用的要排在前面',
        );
      }
    });

    test('筛选在全库范围内挑，不限于当前文件夹之外', () {
      final reading = const ShelfFilter(folderId: 'all', quick: 1).apply();
      expect(reading.length, kReadingCount);
      // 归进过文件夹的笔记本也该被挑进来
      expect(reading.any((Nb b) => b.folderIds.isNotEmpty), isTrue);
    });
  });

  // 只有用户自己建的文件夹能改名换图标；「最近使用的笔记本」是系统项。
  test('系统文件夹不给换图标', () {
    expect(
      kFolders.firstWhere((NbFolder f) => f.id == kRecentFolderId).editable,
      isFalse,
    );
    expect(kFolders.firstWhere((NbFolder f) => f.id == 'phys').editable, isTrue);
    expect(kFolders.firstWhere((NbFolder f) => f.id == 'key').editable, isTrue);
  });

  // 同一屏上「文件夹卡写 4 本」和「点进去只列出 3 本」会当面矛盾，
  // 所以文件夹计数必须是从库里算出来的。
  test('文件夹计数与库里的笔记本一致', () {
    for (final NbFolder f in kFolders) {
      // 三个系统文件夹按各自的规则现算，不能拿 folderIds 去对：
      //   · 所有笔记本 = 全库
      //   · 未被收录   = 一本书都没挂的
      //   · 最近使用   = 按上次打开倒序的那几个
      if (f.id == kAllFolderId) {
        expect(f.count, kBooks.length, reason: f.name);
        continue;
      }
      if (f.id == kInboxFolderId) {
        expect(
          f.count,
          kBooks.where((Nb b) => b.folderIds.isEmpty).length,
          reason: f.name,
        );
        continue;
      }
      if (f.id == kRecentFolderId) {
        expect(f.count, hub.lib.recentNotebooks().length, reason: f.name);
        continue;
      }
      expect(
        f.count,
        kBooks.where((Nb b) => b.folderIds.contains(f.id)).length,
        reason: f.name,
      );
    }
  });

  // ── 用户报过的三处「点了没反应」────────────────────────────────
  //
  // 这三条只能靠 widget test 兜：种子数据里 7 个文件夹每个都至少有一本
  // 笔记本，网址入参没办法把界面摆到「空文件夹」那一屏；新建笔记本要经过
  // 书籍库选书（Overlay 里的窗口，截图那一刻往往已经关掉）。
  // 网格里那张虚线加号卡是**只有图标**的方块，文案只在 tooltip 里 ——
  // 所以按 tooltip 认它。注意不能用「22px 的加号图标」当判据：文件夹那一行
  // 也有一张同形的「新建文件夹」卡，图标同样是 22px，会一次命中两个。

  group('书架：空文件夹、新建笔记本的归属、左栏放大镜', () {
    testWidgets('空文件夹里仍然有「新建笔记本」那张加号卡', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final NbFolder empty = createFolder('空文件夹');
      await tester.pumpWidget(
        host(ShelfArea(initialFolder: empty.id, onGoArea: (_) {})),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(
        ShelfFilter(folderId: empty.id).apply(),
        isEmpty,
        reason: '前提：新建的这个文件夹里一本笔记本都没有',
      );

      expect(
        find.byTooltip('新建笔记本'),
        findsOneWidget,
        reason: '空文件夹里那张虚线加号卡不见了',
      );
      // 空文件夹不是「筛出来是空的」。这条曾经是用户报的那个 bug 的判据：
      // 原来用 _filter.hasAny，选了文件夹就算「有筛选」，于是空文件夹渲染成
      // 「这个筛选下没有笔记本」，把加号卡整个吞掉。
      expect(
        find.text('这个筛选下没有笔记本'),
        findsNothing,
        reason: '空文件夹不该显示筛选空态',
      );
    });

    testWidgets('但空文件夹里点了快捷筛，就显示筛选空态而不是加号卡', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final NbFolder empty = createFolder('空文件夹');
      await tester.pumpWidget(
        host(ShelfArea(initialFolder: empty.id, onGoArea: (_) {})),
      );
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tap(find.textContaining(RegExp(r'^重点 \d+$')).first);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);

      expect(find.text('这个筛选下没有笔记本'), findsOneWidget);
      expect(
        find.byTooltip('新建笔记本'),
        findsNothing,
        reason: '筛选空态里不该再留加号卡',
      );
    });

    testWidgets('列表视图里空文件夹也有那一行虚线加号', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final NbFolder empty = createFolder('空文件夹');
      await tester.pumpWidget(
        host(ShelfArea(
          initialFolder: empty.id,
          initialGrid: false,
          onGoArea: (_) {},
        )),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(find.text('新建笔记本'), findsNWidgets(2));
    });

    test('新建笔记本归属当前文件夹后，那一屏立刻能看见它', () {
      final NbFolder f = createFolder('归属测试');
      final Nb nb = createNotebook(
        bookIds: <String>[kBooks.first.id],
        folderIds: <String>[f.id],
      );
      // 用户报的失败长这样：数量 +1 了，可点着的这一屏什么都没多出来，
      // 于是再点一次，于是多出两个看不见的本子。
      final List<Nb> visible = ShelfFilter(folderId: f.id).apply();
      expect(visible.map((Nb b) => b.id), contains(nb.id));
    });

    testWidgets('左栏那个放大镜点下去会真的打开标签窗', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      tagWindow.hide();

      await tester.pumpWidget(const NotecraftApp());
      await tester.pump(const Duration(milliseconds: 400));

      // 开始页 → 书架（左栏只在三个分区里出现）
      await tester.tap(find.text('书架').first);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(tagWindow.isOpen, isFalse);

      await tester.tap(find.byTooltip('搜索与整理标签').first);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(tagWindow.isOpen, isTrue, reason: '放大镜点了没开窗就是用户报的 bug');

      tagWindow.hide();
    });
  });
}
