/// Notecraft 数据层 · 间隔复习调度（SRS）
///
/// ## 这一层为什么写成纯函数
///
/// 调度算法要能被测试直接钉住，而「读时钟」「写库」这两件事一旦混进来，
/// 测试就只能靠等时间或改系统时间。所以 [schedule] 不读时钟、不碰库：
/// now 由调用方传进来，进一个 [ReviewState]、出一个 [ReviewState]。
/// 落盘那半边在 store.dart 的 gradeCard / reviewStateOf / allReviewStates。
///
/// ## 算法口径：SM-2 变体（四档）
///
/// 界面上那四个按钮（重新学 / 有点难 / 记住了 / 太简单）对应 [ReviewGrade]：
///
/// | 按钮 | interval | ease | 其它 |
/// |---|---|---|---|
/// | again 重新学 | 归 1 天 | −0.2 | lapses +1、reps 归 0 |
/// | hard 有点难 | ×1.2（四舍五入，下限 1 天） | −0.15 | reps +1 |
/// | good 记住了 | 首次 1 天、第二次 3 天，之后 ×ease | 不变 | reps +1 |
/// | easy 太简单 | ×ease×1.3（四舍五入，下限 1 天） | +0.15 | reps +1 |
///
/// 三条不许违反的不变量（测试里单列）：
///   1) [ReviewState.intervalDays] 永远 ≥ 1 —— 连点十次「重新学」也不会
///      变成 0 或负数；
///   2) [ReviewState.ease] 永远夹在 [kMinEase, kMaxEase]（1.3–2.8）；
///   3) [ReviewState.due] 永远晚于传入的 now —— 不会出现「刚复习完还是到期」。
///
/// 字段语义（别按字面猜）：
///   * [ReviewState.reps] 是**连续成功**次数（again 归零），good 的
///     「首次 / 第二次」就是按它判的；
///   * [ReviewState.intervalDays] 在新卡上是 0，表示「还没排过期」：
///     第一次评分时按 1 天起算（见 _baseInterval），所以 0 不是「今天到期」；
///   * [ReviewState.lapses] 只统计 again，给界面上的「难点卡」用。
library;

/// 复习状态的存储类目 id。落盘契约：只增不改（见 kind_registry.dart 的约定）。
///
/// 这里刻意**不**把它注册进 noteKinds：注册表是显示层用来查中文名的，
/// 而这个类目记录的是「状态」不是「笔记」，界面列表不该把它列出来。
const String kReviewStateKind = 'reviewState';

/// ease 下限。低于 1.3 的卡会变成「怎么学都记不住」，那不该是算法造成的。
const double kMinEase = 1.3;

/// ease 上限。高于 2.8 会让间隔涨得过快，一周内就飞出复习窗口。
const double kMaxEase = 2.8;

/// 新卡的初始 ease（SM-2 的经典取值）。
const double kInitialEase = 2.5;

/// 复习评分四档，与界面上四个按钮一一对应。
enum ReviewGrade {
  /// 重新学（界面：重新学）。答错了才点。
  again,

  /// 有点难（界面：有点难）。想起来了，但很吃力。
  hard,

  /// 记住了（界面：记住了）。默认的一档。
  good,

  /// 太简单（界面：太简单）。间隔要明显拉长。
  easy,
}

/// 一张卡的复习状态。不可变 —— 每次评分产出一个新对象，
/// 这样「谁在什么时候把它改了」这种问题在类型上就不存在。
class ReviewState {
  const ReviewState({
    required this.cardId,
    required this.ease,
    required this.intervalDays,
    required this.reps,
    required this.lapses,
    required this.due,
    this.lastReviewedAt,
  });

  /// 卡片 id。**不是**记录 id：卡片来自摘录，状态是挂在卡片上的一条记录。
  final String cardId;

  /// 难度因子，夹在 [kMinEase]–[kMaxEase]。
  final double ease;

  /// 距上次复习排定的间隔天数，永远 ≥ 1；新卡上是 0（未排期）。
  final int intervalDays;

  /// 连续成功次数（again 归零）。
  final int reps;

  /// 累计答错次数。
  final int lapses;

  /// 下次到期时刻。**永远晚于评分那一刻的 now**。
  final DateTime due;

  /// 上次评分时刻；新卡是 null（从没复习过）。
  final DateTime? lastReviewedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'cardId': cardId,
        'ease': ease,
        'intervalDays': intervalDays,
        'reps': reps,
        'lapses': lapses,
        'due': due.toIso8601String(),
        'lastReviewedAt': lastReviewedAt?.toIso8601String(),
      };

  /// 从落盘的 data 读回来。
  ///
  /// **不抛异常**：一条坏记录不该把整个库变成打不开。缺字段就按能用的
  /// 默认值补（ease 缺了按 2.5、due 缺了当成「早就到期」），这样用户的
  /// 卡片最多是「今天又要复习一次」，而不是彻底消失。
  static ReviewState fromJson(Map<String, dynamic> j) {
    final int interval = _atLeastZero((j['intervalDays'] as num?)?.toInt() ?? 0);
    final double ease = _clampEase((j['ease'] as num?)?.toDouble() ?? kInitialEase);
    final DateTime? due = DateTime.tryParse(j['due'] as String? ?? '');
    return ReviewState(
      cardId: j['cardId'] as String? ?? '',
      ease: ease,
      intervalDays: interval,
      reps: _atLeastZero((j['reps'] as num?)?.toInt() ?? 0),
      lapses: _atLeastZero((j['lapses'] as num?)?.toInt() ?? 0),
      // 缺 due：当成 1970 年就到期，宁可让用户多复习一次。
      due: due ?? DateTime.fromMillisecondsSinceEpoch(0),
      lastReviewedAt: DateTime.tryParse(j['lastReviewedAt'] as String? ?? ''),
    );
  }

  @override
  String toString() => 'ReviewState(' +
      cardId +
      ', ease=' +
      ease.toString() +
      ', interval=' +
      intervalDays.toString() +
      ', reps=' +
      reps.toString() +
      ', lapses=' +
      lapses.toString() +
      ', due=' +
      due.toIso8601String() +
      ')';
}

/// 新卡：今天到期、还没排过期。
///
/// due 直接给 now，所以它立刻会进 [dueCount] —— 用户点开复习区就能看到
/// 新卡在「今天该复习」里，而不是要等到明天。
ReviewState initialReviewState(String cardId, {required DateTime now}) => ReviewState(
      cardId: cardId,
      ease: kInitialEase,
      intervalDays: 0,
      reps: 0,
      lapses: 0,
      due: now,
      lastReviewedAt: null,
    );

/// 按评分推进一张卡的状态。纯函数：不读时钟、不碰库、不改传入的对象。
ReviewState schedule(ReviewState s, ReviewGrade g, {required DateTime now}) {
  final int base = _baseInterval(s.intervalDays);
  int interval;
  int reps = s.reps;
  int lapses = s.lapses;
  double ease = s.ease;

  switch (g) {
    case ReviewGrade.again:
      // 答错：不管之前排到多少天，都退回 1 天重来；连续成功清零。
      interval = 1;
      lapses = s.lapses + 1;
      reps = 0;
      ease = s.ease - 0.2;
    case ReviewGrade.hard:
      // 想起来了但很吃力：间隔只涨一点点，ease 往下调。
      interval = _roundDays(base * 1.2);
      reps = s.reps + 1;
      ease = s.ease - 0.15;
    case ReviewGrade.good:
      // 前三档的间隔是手写的起点：1 天 → 3 天，之后才交给 ease 指数涨。
      if (s.reps <= 0) {
        interval = 1;
      } else if (s.reps == 1) {
        interval = 3;
      } else {
        interval = _roundDays(base * s.ease);
      }
      reps = s.reps + 1;
    case ReviewGrade.easy:
      // 太简单：在正常间隔上再乘 1.3，ease 也往上调。
      interval = _roundDays(base * s.ease * 1.3);
      reps = s.reps + 1;
      ease = s.ease + 0.15;
  }

  return ReviewState(
    cardId: s.cardId,
    ease: _clampEase(ease),
    intervalDays: interval,
    reps: reps,
    lapses: lapses,
    // interval 恒 ≥ 1，所以 due 一定晚于 now。
    due: now.add(Duration(days: interval)),
    lastReviewedAt: now,
  );
}

/// 现在这一刻就该复习的卡片数（due ≤ now，含已过期很久的）。
int dueCount(Iterable<ReviewState> states, {required DateTime now}) {
  int n = 0;
  for (final ReviewState s in states) {
    if (!s.due.isAfter(now)) n++;
  }
  return n;
}

/// 未来 [days] 天每天到期的卡片数：第 0 格是**今天**（含已经过期的），
/// 第 1 格是明天，第 days-1 格是第 days 天。窗口之外的卡片不计数。
///
/// 与 [dueCount] 的区别：dueCount 是「此刻就该复习的」，所以今天 23:00
/// 到期的卡不在里面；而 forecast[0] 是「今天这一天里到期的」，它在里面。
/// 这两个数都摆在界面上（左栏今日进度 / 右栏柱状图），口径必须说清。
List<int> forecast(Iterable<ReviewState> states, {required DateTime now, int days = 7}) {
  final List<int> out = List<int>.filled(days < 0 ? 0 : days, 0);
  if (out.isEmpty) return out;
  final int today = _dayNumber(now);
  for (final ReviewState s in states) {
    final int idx = _dayNumber(s.due) - today;
    if (idx <= 0) {
      out[0]++;
    } else if (idx < out.length) {
      out[idx]++;
    }
  }
  return out;
}

/// 单张卡的掌握度 0..1（界面上那个进度条的原料）。
///
/// 只用两个已有的量算，不引入第三种状态：ease 占一半（难度是不是降下来了），
/// 连续成功次数占一半（reps 到 8 次就算「稳定记住」）。这只是**显示用的
/// 启发式**，不参与调度 —— 调度永远只看 [schedule] 的四档规则。
double cardMastery(ReviewState s) {
  final double easePart = ((s.ease - kMinEase) / (kMaxEase - kMinEase)).clamp(0.0, 1.0);
  final double repsPart = (s.reps / 8.0).clamp(0.0, 1.0);
  return 0.5 * easePart + 0.5 * repsPart;
}

/// 每张卡的掌握度，键是 cardId。
Map<String, double> mastery(Iterable<ReviewState> states) =>
    <String, double>{for (final ReviewState s in states) s.cardId: cardMastery(s)};

/// 整组卡的掌握度 0..1（界面右栏那一个数）。空集合返回 0。
double averageMastery(Iterable<ReviewState> states) {
  double sum = 0;
  int n = 0;
  for (final ReviewState s in states) {
    sum += cardMastery(s);
    n++;
  }
  return n == 0 ? 0 : sum / n;
}

// ── 内部 ──────────────────────────────────────────────────────────────────

/// 排期用的基数：新卡（0）按 1 天算，免得 ×1.2 / ×ease 之后还是 0。
int _baseInterval(int intervalDays) => intervalDays < 1 ? 1 : intervalDays;

/// 四舍五入到天，并守住「至少 1 天」。
int _roundDays(double days) {
  final int r = days.round();
  return r < 1 ? 1 : r;
}

double _clampEase(double ease) => ease < kMinEase ? kMinEase : (ease > kMaxEase ? kMaxEase : ease);

int _atLeastZero(int n) => n < 0 ? 0 : n;

/// 把时刻压成「第几天」的整数（用 UTC 构造，避开夏令时把一天算成 23 小时）。
int _dayNumber(DateTime d) => DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/ 86400000;
