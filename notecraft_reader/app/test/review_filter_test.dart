// 复习区筛选：右栏三条筛选项 + 顶行三个类型分段真的改变队列，分母跟着筛选走。
//
// 期望张数一律从 hub 现算（复用 review_stats.dart 的判定函数），不写死 —— 
// 种子摘录是别处维护的，写死了过几天就红，还看不出红在哪。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft_core/notecraft_core.dart';

import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft/demo/review_area.dart';
import 'package:notecraft/demo/review_stats.dart';
import 'package:notecraft/demo/tokens.dart';

Widget host(Widget child) => MaterialApp(
      theme: noteTheme(NoteTokens.light, Brightness.light),
      home: Scaffold(body: child),
    );

/// 今天会进队列的摘录：正文非空，且要么是新卡、要么已经到期。
///
/// 这一段是 _ReviewData.of 的私有遍历规则的复述（测试看不到私有类），只用来算
/// 期望张数与挑卡；筛选本身走 review_stats.dart 的 ReviewFilter.accepts，不是
/// 这里重写一遍的口径。
List<Markup> openMarkups({ReviewFilter? filter}) {
  final DateTime now = DateTime.now();
  final List<Markup> out = <Markup>[];
  final Set<String> seen = <String>{};
  for (final Notebook nb in hub.lib.notebooks) {
    for (final Markup m in hub.lib.markupsOf(nb)) {
      if (m.text.trim().isEmpty) continue;
      final ReviewState? s = hub.svc.reviewStateOf(m.id);
      if (s != null && s.due.isAfter(now)) continue;
      if (!seen.add(m.id)) continue;
      if (filter != null && !filter.accepts(m, s, from: nb)) continue;
      out.add(m);
    }
  }
  return out;
}

/// 尽量往过去评，due 就落在过去 → 这张卡还在今天的队列里，但已经「评过」。
DateTime get kPast => DateTime.now().subtract(const Duration(days: 30));

/// 一条「不可能出现在屏上」的摘录：正文不是屏上任何一段正文的子串。
Markup absentFrom(List<Markup> pool, List<Markup> shown) => pool.firstWhere(
      (Markup m) => !shown.any((Markup s) => s.text.contains(m.text.trim())),
    );

/// 题干是挖空卡，用 RichText 画的，find.text 认不出来，得开 findRichText。
Finder frontFinder(String text) =>
    find.textContaining(text, findRichText: true);

Future<void> pumpReview(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(host(const ReviewArea()));
  await tester.pump(const Duration(milliseconds: 400));
  expect(tester.takeException(), isNull);
}

/// 点一枚胶囊或一格分段：右栏那一列比视口高，先滚到它再点。
Future<void> tapLabel(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label));
  await tester.pump();
  await tester.tap(find.text(label));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUp(resetDemoState);
  tearDown(resetDemoState);

  testWidgets('只复习有批注的：队列只剩有批注（有子块）的卡，屏上那张也在其中', (
    WidgetTester tester,
  ) async {
    await pumpReview(tester);
    final List<Markup> all = openMarkups();
    final List<Markup> annotated =
        all.where((Markup m) => markupIsAnnotated(m)).toList();
    final List<Markup> plain =
        all.where((Markup m) => !markupIsAnnotated(m)).toList();
    expect(plain, isNotEmpty, reason: '种子数据里得有没批注的卡，这条才有意义');
    expect(annotated.length, lessThan(all.length));
    expect(find.text('0 / ${all.length}'), findsOneWidget);

    await tapLabel(tester, '只复习有批注的');

    expect(find.text('0 / ${annotated.length}'), findsOneWidget);
    expect(frontFinder(annotated.first.text.trim()), findsWidgets);
    final Markup hidden = absentFrom(plain, annotated);
    expect(frontFinder(hidden.text.trim()), findsNothing);
  });

  testWidgets('只复习高频：队列只剩评过的卡，答错过（reps 归零）的也算', (
    WidgetTester tester,
  ) async {
    final List<Markup> all = openMarkups();
    final Markup good = all[0];
    final Markup wrong = all[1];
    final Markup untouched = absentFrom(all, <Markup>[good, wrong]);
    hub.svc.gradeCard(good.id, ReviewGrade.good, now: kPast);
    hub.svc.gradeCard(wrong.id, ReviewGrade.again, now: kPast);
    final ReviewState goodState = hub.svc.reviewStateOf(good.id)!;
    final ReviewState wrongState = hub.svc.reviewStateOf(wrong.id)!;
    expect(goodState.reps, greaterThan(0));
    expect(wrongState.reps, 0, reason: 'again 档会把 reps 归零');
    expect(wrongState.lastReviewedAt, isNotNull);
    expect(markupIsFrequent(wrongState), isTrue);
    expect(hub.svc.reviewStateOf(untouched.id), isNull);

    await pumpReview(tester);
    await tapLabel(tester, '只复习高频');

    // 分母也跟着变：队列里只剩评过的那两张。
    expect(find.text('0 / 2'), findsOneWidget);
    expect(frontFinder(good.text.trim()), findsWidgets);
    expect(frontFinder(wrong.text.trim()), findsNothing);
    expect(frontFinder(untouched.text.trim()), findsNothing);
  });

  testWidgets('只复习有批注的 + 只复习高频：两条同时选 = 交集', (
    WidgetTester tester,
  ) async {
    final List<Markup> all = openMarkups();
    final Markup annotatedGraded =
        all.firstWhere((Markup m) => markupIsAnnotated(m));
    final Markup plainGraded =
        all.firstWhere((Markup m) => !markupIsAnnotated(m));
    hub.svc.gradeCard(annotatedGraded.id, ReviewGrade.good, now: kPast);
    hub.svc.gradeCard(plainGraded.id, ReviewGrade.good, now: kPast);
    final int nAnnotated =
        all.where((Markup m) => markupIsAnnotated(m)).length;

    await pumpReview(tester);
    await tapLabel(tester, '只复习有批注的');
    expect(find.text('0 / $nAnnotated'), findsOneWidget);

    await tapLabel(tester, '只复习高频');

    expect(find.text('0 / 1'), findsOneWidget);
    expect(frontFinder(annotatedGraded.text.trim()), findsWidgets);
    expect(frontFinder(plainGraded.text.trim()), findsNothing);
  });

  testWidgets('三条全选筛空了 → 出空态说法；取消一个筛选卡就回来', (
    WidgetTester tester,
  ) async {
    final List<Markup> all = openMarkups();
    final Markup plain =
        all.firstWhere((Markup m) => !markupIsAnnotated(m));
    hub.svc.gradeCard(plain.id, ReviewGrade.good, now: kPast);
    final int nAnnotated =
        all.where((Markup m) => markupIsAnnotated(m)).length;

    await pumpReview(tester);
    await tapLabel(tester, '只复习有批注的');
    await tapLabel(tester, '只复习高频');

    expect(find.text('这个筛选下没有卡片'), findsOneWidget);
    expect(find.text('今天的卡片都复习完了'), findsNothing);
    expect(frontFinder(plain.text.trim()), findsNothing);

    await tapLabel(tester, '只复习高频');
    expect(find.text('这个筛选下没有卡片'), findsNothing);
    expect(find.text('0 / $nAnnotated'), findsOneWidget);
  });

  testWidgets('类型分段切到「选择题」/「填空」：库里没这类卡 → 空态，切回卡片又有卡', (
    WidgetTester tester,
  ) async {
    await pumpReview(tester);
    final int nAll = openMarkups().length;
    expect(find.text('0 / $nAll'), findsOneWidget);

    await tapLabel(tester, '选择题');
    expect(find.text('这个筛选下没有卡片'), findsOneWidget);
    expect(find.text('0 / 0'), findsOneWidget);

    await tapLabel(tester, '填空');
    expect(find.text('这个筛选下没有卡片'), findsOneWidget);

    await tapLabel(tester, '卡片');
    expect(find.text('这个筛选下没有卡片'), findsNothing);
    expect(find.text('0 / $nAll'), findsOneWidget);
  });

  testWidgets('分母跟着筛选变：切换筛选后分母就是新队列的长度', (
    WidgetTester tester,
  ) async {
    final List<Markup> all = openMarkups();
    final Markup annotatedGraded =
        all.firstWhere((Markup m) => markupIsAnnotated(m));
    hub.svc.gradeCard(annotatedGraded.id, ReviewGrade.good, now: kPast);
    final int nAll = all.length;
    final int nAnnotated =
        all.where((Markup m) => markupIsAnnotated(m)).length;
    final int nBoth = all
        .where((Markup m) =>
            markupIsAnnotated(m) && markupIsFrequent(hub.svc.reviewStateOf(m.id)))
        .length;
    expect(nAnnotated, lessThan(nAll));
    expect(nBoth, lessThan(nAnnotated));

    await pumpReview(tester);
    expect(find.text('0 / $nAll'), findsOneWidget);

    await tapLabel(tester, '只复习有批注的');
    expect(find.text('0 / $nAnnotated'), findsOneWidget);

    await tapLabel(tester, '只复习高频');
    expect(find.text('0 / $nBoth'), findsOneWidget);
    expect(find.text('0 / $nAnnotated'), findsNothing);
  });

  testWidgets('分母不随评分缩水：筛选之后评一张，分母仍是筛选后的张数', (
    WidgetTester tester,
  ) async {
    final List<Markup> all = openMarkups();
    final int nAnnotated =
        all.where((Markup m) => markupIsAnnotated(m)).length;
    await pumpReview(tester);

    await tapLabel(tester, '只复习有批注的');
    expect(find.text('0 / $nAnnotated'), findsOneWidget);

    final Markup shown = openMarkups(filter: const ReviewFilter(notebook: false,
        annotated: true)).first;
    await tapLabel(tester, '记住了');

    expect(hub.svc.reviewStateOf(shown.id), isNotNull, reason: '评分真的落库');
    expect(find.text('1 / $nAnnotated'), findsOneWidget);
    expect(
      find.text('1 / ${nAnnotated - 1}'),
      findsNothing,
      reason: '分母是「这批一共几张」的账，不跟着评分缩水',
    );
  });

  test('口径：高频认 lastReviewedAt；选择题 / 填空认不出任何摘录类别', () {
    final DateTime now = DateTime.now();
    final ReviewState fresh = initialReviewState('c1', now: now);
    expect(markupIsFrequent(fresh), isFalse, reason: '没评过的不是高频');
    expect(markupIsFrequent(null), isFalse);
    final ReviewState wrong = schedule(fresh, ReviewGrade.again, now: now);
    expect(wrong.reps, 0);
    expect(markupIsFrequent(wrong), isTrue, reason: '评过就算高频，哪怕答错');
    expect(
      markupIsFrequent(schedule(fresh, ReviewGrade.good, now: now)),
      isTrue,
    );
    for (final MarkupKind kind in MarkupKind.values) {
      expect(reviewTypeAccepts(ReviewCardType.card, kind), kind != MarkupKind.ink);
      expect(reviewTypeAccepts(ReviewCardType.choice, kind), isFalse);
      expect(reviewTypeAccepts(ReviewCardType.fill, kind), isFalse);
    }
    expect(ReviewFilter.initial.notebook, isTrue, reason: '「只复习笔记本」默认选中');
    expect(ReviewFilter.initial.annotated, isFalse);
    expect(ReviewFilter.initial.frequent, isFalse);
    expect(ReviewFilter.initial.type, ReviewCardType.card);
    const ReviewFilter all = ReviewFilter(
      notebook: false,
      annotated: true,
      frequent: true,
    );
    expect(all.annotated && all.frequent, isTrue, reason: '三条能同时选中');
  });
}
