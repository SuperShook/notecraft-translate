/// 数据层 · 复习调度（SRS）的测试。
///
/// 这一组守四件事：
///   1) 四档评分的推进口径（间隔 / ease / reps / lapses）——改算法先红这里；
///   2) 三条不变量：interval ≥ 1、ease 夹在 [1.3, 2.8]、due 永远晚于 now；
///   3) 到期统计的口径（dueCount / forecast 的窗口两端 / mastery）；
///   4) 状态真的能落库、读回、往返 encode/decode 不丢。
///
/// 时间全部用固定值传入：schedule 是纯函数，测试不该依赖墙上时钟。
import 'dart:convert';

import 'package:notecraft_core/notecraft_core.dart';
import 'package:test/test.dart';

/// 所有测试共用的「现在」。
final DateTime t0 = DateTime(2026, 3, 1, 9, 30);

/// 往后 [d] 天的同一个时刻。
DateTime plus(int d, {int hours = 0}) => t0.add(Duration(days: d, hours: hours));

/// 手搓一个带指定到期时间的状态（算 dueCount / forecast 用）。
ReviewState at(String id, DateTime due) => ReviewState(
      cardId: id,
      ease: 2.5,
      intervalDays: 1,
      reps: 1,
      lapses: 0,
      due: due,
    );

void main() {
  group('调度算法（SM-2 变体）', () {
    test('四档各推进一步：间隔 / ease / reps / lapses 都对得上', () {
      final ReviewState start = initialReviewState('c1', now: t0);
      expect(start.ease, kInitialEase);
      expect(start.intervalDays, 0, reason: '新卡还没排过期');
      expect(start.due, t0, reason: '新卡立刻到期');
      expect(start.reps, 0);
      expect(start.lapses, 0);
      expect(start.lastReviewedAt, isNull);

      final ReviewState a = schedule(start, ReviewGrade.again, now: t0);
      expect(a.intervalDays, 1);
      expect(a.ease, closeTo(2.3, 1e-9));
      expect(a.lapses, 1);
      expect(a.reps, 0, reason: 'again 把连续成功清零');
      expect(a.lastReviewedAt, t0);

      final ReviewState h = schedule(start, ReviewGrade.hard, now: t0);
      expect(h.intervalDays, 1, reason: '1 × 1.2 四舍五入还是 1');
      expect(h.ease, closeTo(2.35, 1e-9));
      expect(h.reps, 1);
      expect(h.lapses, 0);

      final ReviewState g = schedule(start, ReviewGrade.good, now: t0);
      expect(g.intervalDays, 1);
      expect(g.ease, closeTo(2.5, 1e-9), reason: 'good 不动 ease');
      expect(g.reps, 1);

      final ReviewState e = schedule(start, ReviewGrade.easy, now: t0);
      expect(e.intervalDays, 3, reason: '1 × 2.5 × 1.3 = 3.25 → 3');
      expect(e.ease, closeTo(2.65, 1e-9));
      expect(e.reps, 1);
    });

    test('good 的间隔：1 → 3 → ×ease（8 → 20 → 50）', () {
      final List<int> got = <int>[];
      ReviewState s = initialReviewState('c1', now: t0);
      for (int i = 0; i < 5; i++) {
        s = schedule(s, ReviewGrade.good, now: t0);
        got.add(s.intervalDays);
      }
      expect(got, <int>[1, 3, 8, 20, 50]);
    });

    test('hard 的间隔 ×1.2，且从已有间隔上算而不是从 1 天算', () {
      final ReviewState base = ReviewState(
        cardId: 'c1',
        ease: 2.5,
        intervalDays: 10,
        reps: 3,
        lapses: 0,
        due: t0,
      );
      final ReviewState h = schedule(base, ReviewGrade.hard, now: t0);
      expect(h.intervalDays, 12);
      expect(h.reps, 4);
    });

    test('ease 永远夹在 [1.3, 2.8]：连点 again 20 次 / easy 20 次都不越界', () {
      ReviewState down = initialReviewState('c1', now: t0);
      for (int i = 0; i < 20; i++) {
        down = schedule(down, ReviewGrade.again, now: t0);
        expect(down.ease, greaterThanOrEqualTo(kMinEase));
        expect(down.ease, lessThanOrEqualTo(kMaxEase));
      }
      expect(down.ease, kMinEase, reason: '一路扣到底就停在 1.3');

      ReviewState up = initialReviewState('c2', now: t0);
      for (int i = 0; i < 20; i++) {
        up = schedule(up, ReviewGrade.easy, now: t0);
        expect(up.ease, greaterThanOrEqualTo(kMinEase));
        expect(up.ease, lessThanOrEqualTo(kMaxEase));
      }
      expect(up.ease, kMaxEase, reason: '一路加到顶就停在 2.8');
    });

    test('同一张卡连点 again 十次：间隔不会变成 0 或负数', () {
      ReviewState s = initialReviewState('c1', now: t0);
      for (int i = 1; i <= 10; i++) {
        s = schedule(s, ReviewGrade.again, now: t0);
        expect(s.intervalDays, 1, reason: '第 ' + i.toString() + ' 次 again 后应回到 1 天');
        expect(s.intervalDays, greaterThan(0));
        expect(s.lapses, i);
      }
    });

    test('good 的间隔单调不减（连点 12 次）', () {
      ReviewState s = initialReviewState('c1', now: t0);
      int last = 0;
      for (int i = 0; i < 12; i++) {
        s = schedule(s, ReviewGrade.good, now: t0);
        expect(s.intervalDays, greaterThanOrEqualTo(last));
        last = s.intervalDays;
      }
      expect(last, greaterThan(100), reason: '12 次都答对，间隔该涨到很远');
    });

    test('due 永远晚于 now，且与 interval 一致（四档 + 连点 again）', () {
      final List<ReviewGrade> grades = <ReviewGrade>[
        ReviewGrade.again,
        ReviewGrade.hard,
        ReviewGrade.good,
        ReviewGrade.easy,
      ];
      for (final ReviewGrade g in grades) {
        final ReviewState s = schedule(initialReviewState('c1', now: t0), g, now: t0);
        expect(s.due.isAfter(t0), isTrue, reason: g.name + ' 之后 due 必须晚于 now');
        expect(s.due.difference(t0).inDays, s.intervalDays);
      }
      ReviewState s = initialReviewState('c2', now: t0);
      for (int i = 0; i < 10; i++) {
        s = schedule(s, ReviewGrade.again, now: t0);
        expect(s.due.isAfter(t0), isTrue);
      }
    });

    test('schedule 不改传入的那个状态（纯函数）', () {
      final ReviewState s = initialReviewState('c1', now: t0);
      schedule(s, ReviewGrade.easy, now: t0);
      expect(s.intervalDays, 0);
      expect(s.ease, kInitialEase);
      expect(s.reps, 0);
    });
  });

  group('到期统计与掌握度', () {
    test('dueCount：已过期与此刻到期都算，今天晚些到期的不算', () {
      final List<ReviewState> states = <ReviewState>[
        at('over', plus(-3)),
        at('now', t0),
        at('later', plus(0, hours: 2)),
        at('tmr', plus(1)),
        at('d7', plus(7)),
      ];
      expect(dueCount(states, now: t0), 2);
      expect(dueCount(<ReviewState>[], now: t0), 0);
    });

    test('forecast：第 0 格是今天（含已过期），第 6 格是第 7 天，第 7 天不进窗口', () {
      final List<ReviewState> states = <ReviewState>[
        at('over', plus(-3)),
        at('today-late', plus(0, hours: 2)),
        at('d1', plus(1, hours: 1)),
        at('d6', plus(6, hours: 1)),
        at('d7', plus(7, hours: 1)),
      ];
      expect(forecast(states, now: t0), <int>[2, 1, 0, 0, 0, 0, 1]);
    });

    test('forecast 的窗口长度就是 days，0 天返回空表', () {
      final List<ReviewState> states = <ReviewState>[at('today', t0), at('d1', plus(1))];
      expect(forecast(states, now: t0).length, 7);
      expect(forecast(states, now: t0, days: 3), <int>[1, 1, 0]);
      expect(forecast(states, now: t0, days: 1), <int>[1]);
      expect(forecast(states, now: t0, days: 0), isEmpty);
      expect(forecast(states, now: t0, days: -5), isEmpty);
    });

    test('mastery：新卡 0.4，练满 1.0，空集合为 0', () {
      final ReviewState fresh = initialReviewState('c1', now: t0);
      // ease 2.5 → 归一 (2.5-1.3)/1.5 = 0.8，reps 0 → 0，各占一半。
      expect(cardMastery(fresh), closeTo(0.4, 1e-9));

      ReviewState trained = initialReviewState('c2', now: t0);
      for (int i = 0; i < 20; i++) {
        trained = schedule(trained, ReviewGrade.easy, now: t0);
      }
      expect(cardMastery(trained), closeTo(1.0, 1e-9));

      expect(averageMastery(<ReviewState>[]), 0);
      expect(averageMastery(<ReviewState>[fresh, trained]), closeTo(0.7, 1e-9));
      expect(mastery(<ReviewState>[fresh]), <String, double>{'c1': cardMastery(fresh)});
    });
  });

  group('状态落库（store 的 reviewStateOf / gradeCard / allReviewStates）', () {
    test('第一次评分：建一条 kind=reviewState 的记录，data 里带 cardId', () {
      final Library lib = Library();
      final LibraryService svc = LibraryService(lib);
      final ReviewState s = svc.gradeCard('mk_1', ReviewGrade.good, now: t0);

      expect(lib.records.length, 1);
      final GenericNoteRecord rec = lib.records.single;
      expect(rec.kind, kReviewStateKind);
      expect(rec.kind, 'reviewState');
      expect(rec.data['cardId'], 'mk_1');
      expect(rec.updatedAt, t0, reason: '用传入的 now，不是墙上时钟');

      final ReviewState? back = svc.reviewStateOf('mk_1');
      expect(back, isNotNull);
      expect(back!.cardId, s.cardId);
      expect(back.ease, s.ease);
      expect(back.intervalDays, s.intervalDays);
      expect(back.reps, s.reps);
      expect(back.lapses, s.lapses);
      expect(back.due, s.due);
      expect(back.lastReviewedAt, t0);
    });

    test('第二次评分是原地推进：due 更晚、reps 加一，且不会多出一条记录', () {
      final Library lib = Library();
      final LibraryService svc = LibraryService(lib);
      final ReviewState first = svc.gradeCard('mk_1', ReviewGrade.good, now: t0);
      final DateTime t1 = plus(1);
      final ReviewState second = svc.gradeCard('mk_1', ReviewGrade.good, now: t1);

      expect(lib.records.length, 1, reason: '每张卡只占一条记录');
      expect(second.reps, first.reps + 1);
      expect(second.due.isAfter(first.due), isTrue);
      expect(lib.records.single.updatedAt, t1);
      expect(svc.reviewStateOf('mk_1')!.due, second.due);
    });

    test('没复习过的卡返回 null；allReviewStates 只收 reviewState 类目', () {
      final Library lib = Library();
      final LibraryService svc = LibraryService(lib);
      expect(svc.reviewStateOf('mk_404'), isNull);
      expect(svc.allReviewStates(), isEmpty);

      svc.addRecord('flashcard', title: '不是复习状态');
      svc.gradeCard('mk_1', ReviewGrade.hard, now: t0);

      expect(svc.allReviewStates().length, 1);
      expect(svc.allReviewStates().single.cardId, 'mk_1');
      expect(svc.reviewStateOf('mk_404'), isNull);
    });

    test('两张卡各一条状态，dueCount / forecast 算得对', () {
      final Library lib = Library();
      final LibraryService svc = LibraryService(lib);
      svc.gradeCard('mk_1', ReviewGrade.good, now: t0); // 1 天后到期
      svc.gradeCard('mk_2', ReviewGrade.easy, now: t0); // 3 天后到期

      final List<ReviewState> all = svc.allReviewStates();
      expect(dueCount(all, now: t0), 0, reason: '两张卡都被推到了未来');
      expect(forecast(all, now: t0), <int>[0, 1, 0, 1, 0, 0, 0]);
      expect(dueCount(all, now: plus(3)), 2);
    });

    test('往返：encode → decode 之后状态还在（data 是嵌套 JSON）', () {
      final Library lib = Library();
      final LibraryService svc = LibraryService(lib);
      final ReviewState s = svc.gradeCard('mk_1', ReviewGrade.easy, now: t0);

      final Map<String, dynamic> encoded = LibraryCodec.encode(lib);
      final Library back = LibraryCodec.decode(
        jsonDecode(jsonEncode(encoded)) as Map<String, dynamic>,
      );
      final LibraryService svc2 = LibraryService(back);
      final ReviewState? read = svc2.reviewStateOf('mk_1');

      expect(read, isNotNull);
      expect(read!.cardId, s.cardId);
      expect(read.ease, closeTo(s.ease, 1e-9));
      expect(read.intervalDays, s.intervalDays);
      expect(read.reps, s.reps);
      expect(read.lapses, s.lapses);
      expect(read.due, s.due);
      expect(read.lastReviewedAt, t0, reason: 'lastReviewedAt 也要能往返');
      expect(svc2.allReviewStates().length, 1);
      // 往返之后还能接着评分，且是**从读回来的状态**接着走：easy 已经让
      // reps 到 1，再 good 应该是 reps 2（新卡走 good 只会到 1），间隔按
      // good 的第二次规则取 3 天。
      final ReviewState next = svc2.gradeCard('mk_1', ReviewGrade.good, now: plus(3));
      expect(next.reps, s.reps + 1);
      expect(next.reps, 2, reason: '用的是读回来的状态，不是又从新卡起步');
      expect(next.intervalDays, 3);
    });

    test('坏数据不炸：缺字段的 reviewState 记录读成「早就到期」的新卡', () {
      final Library lib = Library();
      final LibraryService svc = LibraryService(lib);
      svc.addRecord(kReviewStateKind, data: <String, dynamic>{'cardId': 'mk_9'});

      final ReviewState? s = svc.reviewStateOf('mk_9');
      expect(s, isNotNull);
      expect(s!.cardId, 'mk_9');
      expect(s.ease, kInitialEase);
      expect(s.intervalDays, 0);
      expect(dueCount(<ReviewState>[s], now: t0), 1, reason: '缺 due 当成已到期，宁可多复习一次');
    });
  });
}
