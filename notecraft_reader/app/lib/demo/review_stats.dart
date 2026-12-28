// Notecraft · 复习统计的唯一出处
//
// 「今日待复习」「未来 7 天」「掌握度」这三个数在复习区、开始页、左栏角标、
// 状态栏都要用。以前它们各读 area_data.dart 里的静态常量 —— 同一个应用里
// 同一个数有两种说法。现在统一从这里算，口径只在这一处定义：
//
//   * 今日待复习 dueToday = **新卡 + 已到期**。core 的 dueCount() 只算
//     due <= now 的，不含还没排期的新卡（intervalDays == 0），所以要自己加上。
//   * 未来 7 天 bars = core 的 forecast()：第 0 格是「今天这一天」（含已过期）；
//     还没排期的新卡不在里面（复习区界面上有一行小字说明这件事）。
//   * 掌握度三档：已掌握 = 有状态且 cardMastery(s) >= kMasteredThreshold；
//     学习中 = 有状态但低于阈值；未开始 = 一条复习状态都没有（从没评过）。
//
// 卡片口径与复习区一致：库里所有 text 非空的摘录（手写、纯图的摘录做不了题干）。

import 'package:flutter/material.dart';
import 'package:notecraft_core/notecraft_core.dart';

import 'library_data.dart';

/// cardMastery 到这个值算「已掌握」。阈值只有这一处。
const double kMasteredThreshold = 0.7;

/// 一次算好的复习统计。调用方按需取字段，别自己再算一遍。
class ReviewStats {
  const ReviewStats({
    required this.all,
    required this.newCount,
    required this.dueNow,
    required this.bars,
    required this.dayLabels,
    required this.masteryRows,
  });

  /// 库里能当题干的摘录总数。
  final int all;

  /// 从没评过的张数（新卡）。
  final int newCount;

  /// 此刻已到期（core 的 dueCount；不含新卡）。
  final int dueNow;

  /// **今日待复习** = 新卡 + 已到期。界面上「今日待复习 N 张」都用它。
  int get dueToday => newCount + dueNow;

  /// 未来 7 天每天到期多少张（bars[0] = 今天这一天，含已过期）。
  final List<int> bars;

  /// 柱状图下面那排标签（今 / 一 / 二 …）。
  final List<String> dayLabels;

  /// 掌握度三档（已掌握 / 学习中 / 未开始）的占比。
  final List<({String label, int pct, Color color})> masteryRows;

  /// 柱状图最高的那天，用来定高度比例（至少 1，免得除零）。
  int get barsMax {
    int m = 1;
    for (final int n in bars) {
      if (n > m) m = n;
    }
    return m;
  }

  /// 到期最多的那天在 [bars] 里的下标；整周都是 0 时返回 -1。
  int get busiestIndex {
    int best = -1;
    for (int i = 0; i < bars.length; i++) {
      if (bars[i] > 0 && (best < 0 || bars[i] > bars[best])) best = i;
    }
    return best;
  }

  static ReviewStats of(LibraryHub hub, {DateTime? now}) {
    final DateTime at = now ?? DateTime.now();
    final Map<String, ReviewState> states = <String, ReviewState>{
      for (final ReviewState s in hub.svc.allReviewStates()) s.cardId: s,
    };
    int all = 0;
    int newCount = 0;
    // 按 id 去重：一条书级摘录会出现在所有含这本书的笔记本里。
    for (final Markup m in visibleMarkups(hub.lib)) {
      if (m.text.trim().isEmpty) continue;
      all++;
      if (!states.containsKey(m.id)) newCount++;
    }
    int mastered = 0;
    for (final ReviewState s in states.values) {
      if (cardMastery(s) >= kMasteredThreshold) mastered++;
    }
    final int learned = states.length;
    int pct(int n) => all == 0 ? 0 : (n * 100 / all).round();
    // 三档颜色沿用设计稿（与 area_data.dart 里那三个同色）。
    final List<({String label, int pct, Color color})> rows =
        <({String label, int pct, Color color})>[
      (label: '已掌握', pct: pct(mastered), color: const Color(0xFF15803D)),
      (
        label: '学习中',
        pct: pct(learned - mastered),
        color: const Color(0xFFD97706),
      ),
      (label: '未开始', pct: pct(newCount), color: const Color(0xFF94A3B8)),
    ];
    const List<String> wk = <String>['一', '二', '三', '四', '五', '六', '日'];
    final List<String> labels = <String>[
      for (int i = 0; i < 7; i++) i == 0 ? '今' : wk[(at.weekday - 1 + i) % 7],
    ];
    return ReviewStats(
      all: all,
      newCount: newCount,
      dueNow: dueCount(states.values, now: at),
      bars: forecast(states.values, now: at),
      dayLabels: labels,
      masteryRows: rows,
    );
  }
}

/// 今天第一张该复习的卡的摘要（开始页那张「继续复习」预览卡用）。
class ReviewPreview {
  const ReviewPreview({
    required this.source,
    required this.front,
    required this.page,
  });

  /// 「《书名》· 笔记本名」。
  final String source;

  /// 摘录原文。
  final String front;

  /// 1 起的页码。
  final int page;
}

/// 今天第一张该复习的卡；今天没有要复习的就返回 null。
///
/// 顺序与复习区队列一致：按库里的笔记本 / 摘录顺序取第一张「新卡或已到期」。
ReviewPreview? reviewPreview(LibraryHub hub, {DateTime? now}) {
  final DateTime at = now ?? DateTime.now();
  for (final Markup m in visibleMarkups(hub.lib)) {
    final String text = m.text.trim();
    if (text.isEmpty) continue;
    final ReviewState? s = hub.svc.reviewStateOf(m.id);
    if (s != null && s.due.isAfter(at)) continue;
    final Notebook? nb = markupNotebookOf(hub.lib, m.id);
    if (nb == null) continue;
    final String? bid = m.bookId;
    final Book? book = bid == null ? null : hub.lib.bookById(bid);
    final String head =
        '${book == null ? '' : '《${book.title}》 · '}${nb.name}';
    return ReviewPreview(source: head, front: text, page: m.page + 1);
  }
  return null;
}

/// 估时用：一张卡大约多少秒（设计稿 30 张 → 12 分钟，也就是 24 秒一张）。
const int kReviewSecondsPerCard = 24;

/// 「12 张到期 · 预计 5 分钟」这类估时行（开始页「今天该复习」标题右边用）。
String reviewDueLine(LibraryHub hub, {DateTime? now}) {
  final int n = reviewDueToday(hub, now: now);
  final int minutes = (n * kReviewSecondsPerCard / 60).ceil();
  return '$n 张到期 · 预计 ${minutes < 1 ? 1 : minutes} 分钟';
}

/// 只要「今日待复习」一个数的调用方（左栏角标、状态栏、开始页文案）用它。
///
/// 它内部算的是整份统计：库里只有几十张卡，这点开销换「口径只有一个出处」
/// 是划算的。
int reviewDueToday(LibraryHub hub, {DateTime? now}) =>
    ReviewStats.of(hub, now: now).dueToday;

/// 开始页那张复习卡下面那行：'已掌握 12% · 学习中 88%'。
String reviewMasteryLine(LibraryHub hub, {DateTime? now}) {
  final List<({String label, int pct, Color color})> rows =
      ReviewStats.of(hub, now: now).masteryRows;
  if (rows.length < 2) return '';
  return '已掌握 ${rows[0].pct}% · 学习中 ${rows[1].pct}%';
}
// ── 复习区的筛选 ─────────────────────────────────────────────────
//
// 右栏三条筛选项与顶行三个类型分段的口径都在这一节：界面只负责把选择画出来、
// 把结果摆出来，不重写第二遍判定。
//
// 这里只做纯判定（给一条摘录 + 它的复习状态，回一个布尔），不碰库、不碰界面，
// 所以能单独测。三条筛选项**可以同时选中**：每选中一条就是加一层收窄，全不选
// 等于不筛。

/// 卡片类型分段：卡片 / 选择题 / 填空。
///
/// 库里的卡只有「摘录」这一类；[MarkupKind] 的七个取值全是「这条摘录怎么画的」，
/// 数据模型里没有**题目**这个概念。所以 [choice] / [fill] 认不出任何一张卡 ——
/// 界面上留着这两档可点，点进去走空态把「没有」说清楚，而不是为了看起来能用
/// 去编数据。
enum ReviewCardType { card, choice, fill }

/// 一张摘录算不算当前类型分段的卡。
bool reviewTypeAccepts(ReviewCardType type, MarkupKind kind) => switch (type) {
      // 手写墨迹没有正文，做不出题干，不算「卡片」（其余摘录类都算）。
      ReviewCardType.card => kind != MarkupKind.ink,
      ReviewCardType.choice => false,
      ReviewCardType.fill => false,
    };

/// 「只复习有批注的」：摘录自己有批注，或者它下面挂着子块。
///
/// 子块就是答案栏里那些文字（_ReviewData 拿它当 back），挂上了就说明用户对着
/// 这条摘录写过东西。
bool markupIsAnnotated(Markup m) =>
    (m.comment ?? '').trim().isNotEmpty || m.blocks.isNotEmpty;

/// 「只复习高频」的口径：**评过至少一次**。
///
/// 库里没有任何「来过几次 / 复习过几遍」的计数 —— SRS 状态里只有 reps（连续
/// 成功次数）、lapses（答错次数）、lastReviewedAt（上次评分时刻）。而「高频」在
/// 复习这件事上唯一说得通的定义是「这张卡已经反复出现过、被反复排过期」，进这个
/// 状态的前提就是评过一次。所以取 `reps > 0 || lastReviewedAt != null`：后半截
/// 兜住「评过但答错」那种 —— schedule() 在 again 档会把 reps 归零，只看 reps
/// 会把这些卡判成没评过。
bool markupIsFrequent(ReviewState? state) =>
    state != null && (state.reps > 0 || state.lastReviewedAt != null);

/// 复习区当前的筛选选择：四条互相独立、同时生效（交集）。
class ReviewFilter {
  const ReviewFilter({
    this.notebook = true,
    this.annotated = false,
    this.frequent = false,
    this.type = ReviewCardType.card,
  });

  /// 进来的样子：设计稿上「只复习笔记本」是选中的。
  static const ReviewFilter initial = ReviewFilter();

  /// 只复习笔记本（相对别的来源；库里目前只有摘录这一类，所以它选中时拦不掉谁）。
  final bool notebook;

  /// 只复习有批注的（见 [markupIsAnnotated]）。
  final bool annotated;

  /// 只复习高频（见 [markupIsFrequent]）。
  final bool frequent;

  /// 卡片类型分段。
  final ReviewCardType type;

  ReviewFilter copyWith({
    bool? notebook,
    bool? annotated,
    bool? frequent,
    ReviewCardType? type,
  }) =>
      ReviewFilter(
        notebook: notebook ?? this.notebook,
        annotated: annotated ?? this.annotated,
        frequent: frequent ?? this.frequent,
        type: type ?? this.type,
      );

  /// 这条摘录能不能进当前筛选。[from] 是它挂在哪个笔记本上 —— 队列本来就是按
  /// 笔记本遍历攒出来的，所以「只复习笔记本」在现在的数据里拦不掉谁；留着这一条
  /// 是为了来源真的多起来（导入的题、别的插件）时不用改调用方。
  bool accepts(Markup m, ReviewState? state, {Notebook? from}) {
    if (notebook && from == null) return false;
    if (annotated && !markupIsAnnotated(m)) return false;
    if (frequent && !markupIsFrequent(state)) return false;
    return reviewTypeAccepts(type, m.kind);
  }

  @override
  bool operator ==(Object other) =>
      other is ReviewFilter &&
      other.notebook == notebook &&
      other.annotated == annotated &&
      other.frequent == frequent &&
      other.type == type;

  @override
  int get hashCode => Object.hash(notebook, annotated, frequent, type);
}

