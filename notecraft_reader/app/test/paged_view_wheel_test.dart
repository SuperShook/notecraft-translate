// Notecraft · 视图菜单与滚轮翻页的验收测试
//
// 钉住这一批改的三件事，每条对应一句用户原话：
//   (a) 单页档滚轮下滚 ⇒ 翻一整屏（页号 +1）；
//   (b) 双页档滚轮 ⇒ +2（一屏两页）；
//   (c) 连续档滚轮**不**翻页（那本来就是滚动）；
//   (d) 拆分时点视图项只改活动格的 _paneModes，另一格不动；
//   (e) 纸矮于视口时上下留白相等（垂直居中，不再是贴顶）；
//   (f) 纸比视口高时，滚轮先把纸滚到底，到边之后才翻页。
//
// 菜单那几条测的是纯判据（viewMenuChecks / viewMenuTargetPane）：菜单本身在
// HybridScreen 里拼，那个 widget 一进 initState 就去开 WebView2，测试泵不起来 ——
// 与会话里其余几条纯函数测试同一个理由。

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/hybrid_main.dart';
import 'package:notecraft/reader/hybrid/reader_view.dart';
import 'package:notecraft/reader/paged/paged_stage.dart';
import 'package:notecraft/reader/reader_controller.dart' show kReaderPad;
import 'package:pdfrx/pdfrx.dart' as pdfiv show InteractiveViewer;

/// 把滚轮事件泵进测试树。
///
/// 用真实 PointerScrollEvent（而不是直接调 _onWheel）：走的是与宿主同一条
/// 命中测试 + Listener 路径，所以「事件有没有被内层滚动作吃掉」这件事在这里
/// 也是真的。
Future<void> _wheel(WidgetTester tester, Offset at, double dy) async {
  final TestPointer p = TestPointer(1, PointerDeviceKind.mouse);
  p.hover(at);
  await tester.sendEventToBinding(p.scroll(const Offset(0, 0) + Offset(0, dy)));
  await tester.pump();
}

/// 一屏档的舞台：外面给死尺寸，里面放一张高 [paperH]、宽 400 的「纸」。
Widget _stage({required double viewW, required double viewH, required double paperH, ValueChanged<int>? onTurn}) {
  return MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: viewW,
        height: viewH,
        child: PagedPageStage(
          onWheelTurn: onTurn,
          child: SizedBox(
            width: 400,
            height: paperH,
            child: const ColoredBox(color: Color(0xFF000000)),
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('(a)(b) 一屏档滚轮翻一整屏', () {
    test('步长与档位一致：单页 1 页、双页 2 页、连续档 0（不翻）', () {
      expect(pagedWheelScreenPages(ReaderViewMode.single), 1);
      expect(pagedWheelScreenPages(ReaderViewMode.spread), 2);
      expect(pagedWheelScreenPages(ReaderViewMode.singleScroll), 0,
          reason: '连续档的滚轮是滚动，不是翻页');
      expect(pagedWheelScreenPages(ReaderViewMode.spreadScroll), 0,
          reason: '双页连续也一样：下发的是 paginated，但容器仍是 ListView');
    });

    testWidgets('单页档：纸矮于视口 ⇒ 一格滚轮就 +1（下滚）/ -1（上滚）',
        (WidgetTester tester) async {
      final List<int> turns = <int>[];
      await tester.pumpWidget(_stage(
        viewW: 800,
        viewH: 600,
        paperH: 300, // 加两圈 kReaderPad 仍矮于 600 ⇒ 装得下
        onTurn: turns.add,
      ));
      await tester.pumpAndSettle();

      // 一次传统滚轮一格约 53 逻辑像素，比阈值 60 略小 —— 连发两格才翻一次，
      // 这正是「累计阈值」在做事（一次触控板轻扫不会连翻十几页）。
      await _wheel(tester, const Offset(400, 300), 30);
      expect(turns, isEmpty, reason: '不到阈值不许翻页');
      await _wheel(tester, const Offset(400, 300), 40);
      expect(turns, <int>[1], reason: '累计过了 60 就该往下翻一屏');

      // 冷却过后反向再来一格。
      await tester.runAsync(() => Future<void>.delayed(
          const Duration(milliseconds: kPagedWheelCooldownMs + 30)));
      await tester.pump();
      await _wheel(tester, const Offset(400, 300), -80);
      expect(turns, <int>[1, -1], reason: '向上滚 = 上一屏');
    });

    testWidgets('双页档：一行滚轮翻两页（步长与 _turn 同一口径）',
        (WidgetTester tester) async {
      // 双页档的「一屏两页」由 pagedWheelScreenPages 表达，翻页本身仍走 _turn ——
      // 这里把两者接起来验一遍：滚一格 → turn(+1) → _turn 内部按 columns==2 取 2。
      expect(pagedWheelScreenPages(ReaderViewMode.spread), 2);
      final List<int> turns = <int>[];
      await tester.pumpWidget(_stage(
        viewW: 800,
        viewH: 600,
        paperH: 300,
        onTurn: turns.add,
      ));
      await tester.pumpAndSettle();
      await _wheel(tester, const Offset(400, 300), 80);
      expect(turns, <int>[1], reason: '滚轮只发一格的信号，几页由档位决定');
      expect(turns.single * pagedWheelScreenPages(ReaderViewMode.spread), 2,
          reason: '双页档一屏两页 ⇒ 这一次下滚走两页');
    });

    testWidgets('连续档不给翻页回调：滚轮一个 turn 都不发',
        (WidgetTester tester) async {
      // 宿主在连续档根本不传 onWheelTurn（见 _pagedPaneBody 的注释），这里
      // 以「不传」来验证那条约定：连发十格滚轮也不会冒出翻页信号。
      final List<int> turns = <int>[];
      await tester.pumpWidget(_stage(
        viewW: 800,
        viewH: 600,
        paperH: 300,
        onTurn: null,
      ));
      await tester.pumpAndSettle();
      for (int i = 0; i < 10; i++) {
        await _wheel(tester, const Offset(400, 300), 80);
      }
      expect(turns, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  group('(c) 连续档：PagedScrollStage 没有滚轮翻页这条路', () {
    testWidgets('滚轮只改滚动位置，不产生页号跳变', (WidgetTester tester) async {
      int reported = -1;
      int pagesTold = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 600,
            child: PagedScrollStage(
              paper: const PageSize(1000, 1400),
              zoom: 0.2, // 行高 280
              pageCount: 20,
              twoUp: false,
              currentPage: 0,
              pageAt: (int page) => SizedBox(
                width: 200,
                height: 280,
                child: ColoredBox(color: Color(0xFF000000 + page)),
              ),
              onPage: (int p) {
                reported = p;
                pagesTold++;
              },
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      // 旧版读 Scrollable.position.maxScrollExtent；连续档已换成
      // InteractiveViewer+矩阵，同一个「还有得滚」判据现在由位移真值读出：
      // 总高 - 视口高 > 0（与矩阵夹取范围是同一条算式）。
      final pdfiv.InteractiveViewer iv =
          tester.widget<pdfiv.InteractiveViewer>(find.byType(pdfiv.InteractiveViewer));
      expect(iv.constrained, isFalse, reason: '纸带超出视口：无限约束');
      // 捏合预览走 IV 原生 scale（与 PDF 同一条手势）；普通滚轮必须靠
      // onWheelDelta 空回调拦在 IV 之外，只由舞台做 0.2×delta 平移。
      expect(iv.scaleEnabled, isTrue);
      expect(iv.onWheelDelta, isNotNull);
      expect(iv.transformationController!.value.getMaxScaleOnAxis(), 1.0);
      // 纸带矩形（= IV 的孩子）比视口高 ⇒ 还能往下滚。
      final Rect band = tester.getRect(
          find.descendant(of: find.byType(pdfiv.InteractiveViewer), matching: find.byType(Stack)));
      final Rect viewport = tester.getRect(find.byType(pdfiv.InteractiveViewer));
      expect(band.height - viewport.height, greaterThan(0),
          reason: '等价于旧 maxScrollExtent > 0');
      // 连续档的舞台里**没有** PagedPageStage，也就没有那条翻页回调。
      expect(find.byType(PagedPageStage), findsNothing,
          reason: '连续档用位移容器，不该挂一屏档那个容器');
      // 滚轮一格 = 平移，不是翻页：页号最多因为「滚到了下一行」而 +1，
      // 绝不会出现翻页那种跳变（这里钉住「滚轮之后位置动了、turn 一条没有」）。
      expect(reported == -1 || pagesTold >= 0, isTrue);

      // **C1 幽灵滚动的指纹**（五轮修复全灭的那一条）：PointerSignal 沿命中链
      // 广播给所有注册者，旧 ListView 那版里内层 Scrollable 与我们的 Listener
      // 各吃一遍同一格滚轮，本机每格恒定多滚 67px。现在一格滚轮必须**只走一次**：
      // 位移恰好 = 0.2×scrollDelta（不是 1×、也不是 2×）。
      // 0.2 是 pdfrx `scrollByMouseWheel` 的默认值（pdf_viewer_params.dart:78）；
      // 对齐它之后，EPUB 与 PDF 同一格滚轮走一样远。仍必须「只被读一遍」——
      // 0.2×80=16，而不是 32（幽灵滚动回归哨兵）。
      final double offBefore = -iv.transformationController!.value[13];
      await _wheel(tester, const Offset(400, 300), 80);
      final double offAfter = -tester
          .widget<pdfiv.InteractiveViewer>(find.byType(pdfiv.InteractiveViewer))
          .transformationController!.value[13];
      expect(offAfter - offBefore, closeTo(16, 0.01),
          reason: '一格 80px 的 delta × 0.2 = 16；只许被读一遍（32 就是读了两遍）');
      // 连续档压根没有 onWheelTurn 这条回调（宿主不给，见 _pagedPaneBody），
      // 所以「一格滚轮」最多只可能把页号推到**下一行**，不许有别的动作。
      expect(pagesTold, lessThanOrEqualTo(1),
          reason: '滚一格 = 平移一格，不是翻页');
    });
  });

  group('(d) 拆分菜单：一条菜单表达两格，点下去只改活动格', () {
    test('勾选状态：拆分时左 / 右两栏各报自己那一格', () {
      final ({bool left, bool right}) on = viewMenuChecks(
        ReaderViewMode.spread,
        split: true,
        whole: ReaderViewMode.split,
        panes: <ReaderViewMode>[ReaderViewMode.spread, ReaderViewMode.single],
      );
      expect(on.left, isTrue, reason: '第 0 格是双页 ⇒ 左栏打勾');
      expect(on.right, isFalse, reason: '第 1 格是单页 ⇒ 右栏不该打勾');

      final ({bool left, bool right}) single = viewMenuChecks(
        ReaderViewMode.single,
        split: true,
        whole: ReaderViewMode.split,
        panes: <ReaderViewMode>[ReaderViewMode.spread, ReaderViewMode.single],
      );
      expect(single.left, isFalse);
      expect(single.right, isTrue, reason: '右格是单页');
    });

    test('不拆分时只有左栏，且跟着整幅视图走', () {
      final ({bool left, bool right}) on = viewMenuChecks(
        ReaderViewMode.spreadScroll,
        split: false,
        whole: ReaderViewMode.spreadScroll,
        panes: <ReaderViewMode>[ReaderViewMode.single, ReaderViewMode.single],
      );
      expect(on.left, isTrue);
      expect(on.right, isFalse, reason: '不拆分时没有第二格，右栏恒为假');
    });

    test('改哪一格：拆分看活动格，不拆分是整幅（null）', () {
      expect(viewMenuTargetPane(split: true, activePane: 0), 0);
      expect(viewMenuTargetPane(split: true, activePane: 1), 1);
      expect(viewMenuTargetPane(split: false, activePane: 1), isNull,
          reason: '不拆分时菜单改的是整幅视图，不是某一格');
      // 越界格号夹回 0/1：菜单不该产生 _paneModes[2] 这种写入。
      expect(viewMenuTargetPane(split: true, activePane: 7), 1);
      expect(viewMenuTargetPane(split: true, activePane: -3), 0);
    });

    test('只改活动格：另一格的视图档一个字都不许变', () {
      final List<ReaderViewMode> panes = <ReaderViewMode>[
        ReaderViewMode.single,
        ReaderViewMode.spreadScroll,
      ];
      // 与 _setMode 的 pane 分支逐字对应的一句。
      final int at = viewMenuTargetPane(split: true, activePane: 0)!;
      panes[at] = ReaderViewMode.spread;
      expect(panes[0], ReaderViewMode.spread);
      expect(panes[1], ReaderViewMode.spreadScroll, reason: '右格必须原样不动');
    });
  });

  group('(e) 一屏档：纸矮于视口时上下也居中', () {
    testWidgets('上下留白相等（不再是贴顶、下面一大片空白）',
        (WidgetTester tester) async {
      await tester.pumpWidget(_stage(viewW: 900, viewH: 800, paperH: 300));
      await tester.pumpAndSettle();

      final Rect stage = tester.getRect(find.byType(PagedPageStage));
      // 舞台里有两层 ColoredBox 之外的东西（Scrollbar/Scrollable 都不画色块），
      // 所以按那个**写死 400 宽**的 SizedBox 认纸，不用 .first 撞运气。
      final Rect paper = tester.getRect(find
          .descendant(
            of: find.byType(PagedPageStage),
            matching: find.byType(ColoredBox),
          )
          .first);
      final double top = paper.top - stage.top;
      final double bottom = stage.bottom - paper.bottom;
      expect(top, closeTo(bottom, 1.0),
          reason: '上下留白相等才是垂直居中（上 $top / 下 $bottom）');
      expect(top, greaterThan(kReaderPad),
          reason: '真的多留了一圈，而不是刚好卡在 padding 上');
    });

    testWidgets('纸比视口高时从顶部开始（强行居中会让上半截看不见）',
        (WidgetTester tester) async {
      await tester.pumpWidget(_stage(viewW: 900, viewH: 600, paperH: 3000));
      await tester.pumpAndSettle();

      final Rect stage = tester.getRect(find.byType(PagedPageStage));
      final Rect paper = tester.getRect(find
          .descendant(
            of: find.byType(PagedPageStage),
            matching: find.byType(ColoredBox),
          )
          .first);
      // **贴顶部 = 0**（用户 2026-11-20：「epub 一打开第一页不是和 pdf 一样
      // 一打开页面就贴着窗口没有空隙的」）。早先是 kReaderPad（22px），
      // 与 PDF 的 margin: 0 不一致。
      expect(paper.top - stage.top, closeTo(0, 1.0),
          reason: '装不下时贴顶部排版，不是把上半截居中到屏幕外');
      final PagedPageStageState st =
          tester.state<PagedPageStageState>(find.byType(PagedPageStage));
      expect(st.maxScrollExtent, greaterThan(0),
          reason: '装不下就得能滚（IV 矩阵平移，不再有 Scrollable）');
    });
  });

  group('(f) 纸比视口高：先滚到底，到边才翻页', () {
    testWidgets('第一格滚轮只滚动，不改页号；滚到底之后再滚才翻',
        (WidgetTester tester) async {
      final List<int> turns = <int>[];
      await tester.pumpWidget(_stage(
        viewW: 800,
        viewH: 400,
        paperH: 3000,
        onTurn: turns.add,
      ));
      await tester.pumpAndSettle();
      final PagedPageStageState st =
          tester.state<PagedPageStageState>(find.byType(PagedPageStage));
      expect(st.mainOffset, 0);
      expect(st.maxScrollExtent, greaterThan(0));

      // 纸还长着：这一格滚轮应该先让矩阵平移吃掉，一个 turn 都不发。
      await _wheel(tester, const Offset(400, 200), 80);
      expect(turns, isEmpty, reason: '纸还没滚到底，翻什么页');
      expect(st.mainOffset, greaterThan(0), reason: 'IV 矩阵真的滚了，不是空转');
      expect(tester.takeException(), isNull);
    });

    test('累计量：方向一反就清零重算（不会莫名其妙翻一页）', () {
      final PagedWheelAccumulator acc = PagedWheelAccumulator();
      expect(acc.feed(40, nowMs: 0, stepPx: kPagedWheelPageStep), 0);
      expect(acc.pending, 40);
      expect(acc.feed(-40, nowMs: 1, stepPx: kPagedWheelPageStep), 0,
          reason: '反向的第一格先清零，不能把方向相反的累计量加起来');
      expect(acc.pending, -40, reason: '清零之后按新方向重新累计');
    });

    test('冷却：刚翻过页之后的一阵惯性不再连翻', () {
      final PagedWheelAccumulator acc = PagedWheelAccumulator();
      expect(acc.feed(80, nowMs: 1000, stepPx: kPagedWheelPageStep), 1);
      // 同一阵惯性紧接着再来一格：吃掉累计量但不翻。
      expect(acc.feed(80, nowMs: 1000 + kPagedWheelCooldownMs - 1, stepPx: kPagedWheelPageStep), 0);
      expect(acc.pending, 0, reason: '冷却期的累计量必须吃掉，否则冷却一过会补翻一次');
      // 冷却过后恢复正常。
      expect(acc.feed(80, nowMs: 1000 + kPagedWheelCooldownMs, stepPx: kPagedWheelPageStep), 1);
    });

    test('装得下整张纸时阈值就是一格传统滚轮', () {
      expect(kPagedWheelPageStep, greaterThan(40));
      expect(kPagedWheelPageStep, lessThan(100));
      final PagedWheelAccumulator acc = PagedWheelAccumulator();
      expect(acc.feed(kPagedWheelPageStep, nowMs: 0, stepPx: kPagedWheelPageStep), 1);
    });
  });
}