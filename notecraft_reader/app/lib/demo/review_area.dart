// Notecraft · 复习区
//
// 照 design/18-ui-06-复习回忆.png 还原：
//   * 顶：进度条 18 / 30 + 「今日进度」开关
//   * 中：一张挖空卡（书 / 章节 / 页码 → 题干带 ____ → 答案 → 我的批注）
//   * 底：评价按钮「重新学 / 有点难 / 记住了 / 太简单」+ 下次间隔
//   * 右：今日进度环 + 未来 7 天柱状图 + 掌握度 + 筛选项
//
// 键盘约定也照稿子：空格显示答案、1-4 评分。
//
// 现状：卡片来自库里的摘录（当前是库自带的种子摘录），到期数 / 未来 7 天 / 掌握度
// 全部由 core 的 SRS 现算（packages/notecraft_core/lib/src/srs.dart），点评分真的
// 落库并排出下一次；顶栏下面那枚 NDemoTag 说的是「数据源还是假的」这件事。

import 'package:flutter/material.dart';
import 'package:notecraft_core/notecraft_core.dart';

import 'demo_tag.dart';
import 'library_data.dart';
import 'review_stats.dart';
import 'tokens.dart';
import 'widgets.dart';

class ReviewArea extends StatefulWidget {
  const ReviewArea({super.key});

  @override
  State<ReviewArea> createState() => _ReviewAreaState();
}

class _ReviewAreaState extends State<ReviewArea> {
  bool _revealed = false;
  int _grade = -1;

  /// 本次会话评过几张（顶部进度与右栏都读它；重启后从 0 起）。
  int _graded = 0;

  /// 当前这张在 [_data].queue 里的位置。
  int _i = 0;

  /// 右栏三条筛选项 + 顶行类型分段的当前选择（口径在 review_stats.dart）。
  ReviewFilter _filter = ReviewFilter.initial;

  /// 当前队列与统计。进来时算一次，评分后与换筛选时各重算一次。
  ///
  /// 重算安全的前提：gradeCard 会把刚评过那张的 due 排到将来（最短也是 1 天），
  /// 它自然离开队列，所以 _i 归 0 之后指向的正是「下一张」，不会原地打转。
  /// 统计（掌握度 / 新卡数 / 未来 7 天）也跟着一起变新，不至于评完了还写着
  /// 「未开始 100%」。
  late _ReviewData _data;

  /// 分母 = **当前筛选下**「今天该复习多少张」（新卡 + 已到期）。
  ///
  /// 评分后不重算 —— 不然每评一张分母就少一，进度条会一直停在一格上；换筛选
  /// 必须重算，不然分母还是旧筛选的张数，队列里明明只剩 3 张却写着 5 / 12。
  late int _total;

  @override
  void initState() {
    super.initState();
    _data = _ReviewData.of(hub, _filter);
    _total = _data.queue.length;
  }

  /// 评分按钮：label 是按钮字，grade 是 core 的枚举，颜色沿用设计稿的四档。
  static const List<({String label, ReviewGrade grade, Color color})> _grades =
      <({String label, ReviewGrade grade, Color color})>[
        (label: '重新学', grade: ReviewGrade.again, color: Color(0xFFE11D48)),
        (label: '有点难', grade: ReviewGrade.hard, color: Color(0xFFD97706)),
        (label: '记住了', grade: ReviewGrade.good, color: Color(0xFF15803D)),
        (label: '太简单', grade: ReviewGrade.easy, color: Color(0xFF2563EB)),
      ];

  /// 当前这张卡；队列走完就是 null（收尾空态由 _card 处理）。
  _ReviewCard? get _current => _i < _data.queue.length ? _data.queue[_i] : null;

  /// 点评分：真的写库（gradeCard 会建 / 更新那条 reviewState 记录，不用再存一次），
  /// 然后翻到下一张。
  void _rate(int i) {
    final _ReviewCard? card = _current;
    if (card != null) hub.svc.gradeCard(card.id, _grades[i].grade);
    setState(() {
      _graded++;
      _data = _ReviewData.of(hub, _filter);
      _i = 0;
      _grade = -1;
      _revealed = false;
    });
  }

  /// 换筛选 = 换一批卡：队列、分母、看到第几张、翻没翻答案全部重来。
  ///
  /// 分母在这里重算是关键：不重算的话进度条写着「5 / 12」，队列里却只剩 3 张。
  void _applyFilter(ReviewFilter next) {
    if (next == _filter) return;
    final _ReviewData data = _ReviewData.of(hub, next);
    setState(() {
      _filter = next;
      _data = data;
      _total = data.queue.length;
      _i = 0;
      _grade = -1;
      _revealed = false;
    });
  }

  /// 这一档评完会排到几天后 —— 用 core 的 schedule 现算（新卡也能算），
  /// 所以按钮下面那行「N 天」是这张卡真实的下一间隔，不是常量。
  String _whenLabel(int i) {
    final _ReviewCard? card = _current;
    if (card == null) return '';
    final DateTime now = DateTime.now();
    final ReviewState base = hub.svc.reviewStateOf(card.id) ??
        initialReviewState(card.id, now: now);
    final int days = schedule(base, _grades[i].grade, now: now).intervalDays;
    if (days <= 0) return '今天';
    return days == 1 ? '1 天' : '$days 天';
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final l = Layout.of(c);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(child: _card(l)),
            // 右栏统计只有展开档放得下：窄屏窗口本身就不宽，
            // 再抽 280 出来卡面就没地方了，这些统计在窄屏不是必需信息。
            if (l.isExpanded)
              SizedBox(
                width: 280,
                child: _SideStats(
                  data: _data,
                  graded: _graded,
                  total: _total,
                  filter: _filter,
                  onFilter: _applyFilter,
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _card(Layout l) {
    final t = context.tok;
    final _ReviewCard? card = _current;
    // 没卡片可看：库里一条摘录都没有，或者今天的都评完了 —— 走空态，不摆假卡片。
    if (card == null) return _emptyCard(l);

    // 结构照设计稿：顶部进度条固定在上，中间「卡面 + 评分」在剩余空间里垂直居中。
    // 用 LayoutBuilder 拿到有界高度（本组件在 Expanded 里），再在滚动视图内撑出至少一屏高。
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints vc) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: vc.maxHeight),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: EdgeInsets.fromLTRB(l.pad, 14, l.pad, 0),
                // 标记单独占一行挂在顶栏下面：顶栏横向本来就很紧（窄屏会折两行），
                // 不再往那一行里塞东西。只加这一行，_topbar 本身一个字没动。
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    _topbar(t, l),
                    const SizedBox(height: 8),
                    const NDemoTag(
                      label: kDemoTagLabelReview,
                      tip: kDemoTipReview,
                    ),
                  ],
                ),
              ),
              // 中间块：吃掉剩余高度并把卡面居中
              // 中间块：让卡面在剩余空间里垂直居中。
              // 注意这里是滚动视图内部，高度无界，不能用 Expanded，
              // 所以用 LayoutBuilder 量到的高度算出固定最小高度。
              ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (vc.maxHeight - 90).clamp(200.0, 4000.0),
                ),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(l.pad, 20, l.pad, 28),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      // 卡面
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 660),
                          child: AnimatedContainer(
                            duration: NMotion.base,
                            padding: const EdgeInsets.fromLTRB(26, 22, 26, 22),
                            decoration: BoxDecoration(
                              color: t.paper,
                              border: Border.all(color: t.paperLine),
                              borderRadius: NRadius.r12,
                              boxShadow: NShadow.sh2,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                // 出处
                                Text(
                                  card.source,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: t.paperFaint,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                // 题干（无衬线正文，行长受控）
                                _Cloze(
                                  front: card.front,
                                  fill: card.back,
                                  revealed: _revealed,
                                ),
                                const SizedBox(height: 22),
                                // 答案
                                Text(
                                  '答案',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: t.paperFaint,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                AnimatedOpacity(
                                  duration: NMotion.base,
                                  opacity: _revealed ? 1 : 0,
                                  child: Text(
                                    card.back,
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: t.accent2,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                if (card.note != null) ...<Widget>[
                                  const SizedBox(height: 16),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 9,
                                    ),
                                    decoration: BoxDecoration(
                                      color: t.paperPanel,
                                      borderRadius: NRadius.r8,
                                    ),
                                    child: Text(
                                      card.note!,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: t.paperMuted,
                                        height: 1.5,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 26),

                      // 评分按钮
                      Center(child: _gradesRow(l)),
                      const SizedBox(height: 20),
                      // 键盘提示
                      Center(
                        child: Wrap(
                          spacing: 14,
                          children: <Widget>[
                            _kbd(context, '空格', '显示答案'),
                            _kbd(context, '1 - 4', '评分'),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Center(
                        child: TextButton(
                          onPressed: () =>
                              setState(() => _revealed = !_revealed),
                          child: Text(
                            _revealed ? '收起答案' : '显示答案',
                            style: TextStyle(fontSize: 12, color: t.accent2),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 空态：库里一条摘录都没有 / 当前筛选没留下卡 / 今天的都评完了。
  ///
  /// 还套同一副骨架（顶栏 + 标记 + 中间一块），免得空白态让版面跳一下。
  Widget _emptyCard(Layout l) {
    final t = context.tok;
    final bool noCards = _data.stats.all == 0;
    // 今天确实还有该复习的卡，队列却是空的 → 是筛选把它们全挡住了。
    // 这时候说「复习完了」是假话，用户会以为卡丢了。
    final bool filterHid = _data.openCount > 0;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: EdgeInsets.fromLTRB(l.pad, 14, l.pad, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _topbar(t, l),
                const SizedBox(height: 8),
                const NDemoTag(
                  label: kDemoTagLabelReview,
                  tip: kDemoTipReview,
                ),
              ],
            ),
          ),
          SizedBox(
            height: 360,
            child: noCards
                ? const NEmpty(
                    ic: NIc.card,
                    title: '还没有可复习的摘录',
                    hint: '在阅读器里划一段文字就会生成摘录，摘录就是这里的卡片。',
                  )
                : filterHid
                    ? const NEmpty(
                        ic: NIc.filter,
                        title: '这个筛选下没有卡片',
                        hint: '取消一个筛选项，或把卡片类型换回「卡片」试试。',
                      )
                    : NEmpty(
                        ic: NIc.check,
                        title: '今天的卡片都复习完了',
                        hint: _nextDueLabel(),
                      ),
          ),
        ],
      ),
    );
  }

  /// 下一张什么时候到期（收尾空态里给用户一句实话）。
  String _nextDueLabel() {
    DateTime? next;
    for (final ReviewState s in hub.svc.allReviewStates()) {
      if (next == null || s.due.isBefore(next)) next = s.due;
    }
    if (next == null) return '库里还没有排过期的卡片。';
    final int days = next.difference(DateTime.now()).inDays;
    if (days <= 0) return '下一张已经到期了。';
    return '下一张在 $days 天后到期。';
  }

  /// 顶行：卡片类型 + 今日进度 + 收藏/更多。
  /// 窄屏放不下一行，就折成「标签行 / 进度行」两行 —— 不横向滚动、不溢出。
  Widget _topbar(NoteTokens t, Layout l) {
    final seg = _TypeSeg(
      type: _filter.type,
      onType: (ReviewCardType next) =>
          _applyFilter(_filter.copyWith(type: next)),
    );
    final acts = <Widget>[
      const NIconButton(ic: NIc.star, tooltip: '收藏卡片', size: 26),
      const NIconButton(ic: NIc.more, tooltip: '更多', size: 26),
    ];
    // 分母 = 当前筛选下「今天该复习的」张数（新卡 + 已到期）。core 的 dueCount
    // 只算已到期的，新卡还没排期，所以队列是两者相加攒出来的。
    //
    // 分子是本次会话累计评过的张数、分母是当前筛选下的量，所以换到更窄的筛选后
    // 分子可能比分母大（评过 5 张 → 切到只剩 3 张的筛选）：这是两条不同的账，
    // 不硬凑；比例由 NProgress 自己 clamp 到 1。
    final int total = _total;
    final prog = NProgress(
      value: total == 0 ? 0 : _graded / total,
      color: t.accent,
      height: 5,
    );
    final count = Text(
      '$_graded / $total',
      style: TextStyle(fontSize: 11.5, color: t.muted),
    );

    if (l.isCompact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(children: <Widget>[seg, const Spacer(), ...acts]),
          const SizedBox(height: 10),
          Row(children: <Widget>[Expanded(child: prog), const SizedBox(width: 10), count]),
        ],
      );
    }
    return Row(
      children: <Widget>[
        seg,
        const SizedBox(width: 16),
        SizedBox(width: l.isExpanded ? 220 : 140, child: prog),
        const SizedBox(width: 10),
        count,
        const Spacer(),
        ...acts,
      ],
    );
  }

  /// 评分按钮组：每格是「按钮 + 下次间隔」上下叠，
  /// 窄屏四格一行放不下（≥4×92+间距），折成 2×2。
  Widget _gradesRow(Layout l) {
    final cells = <Widget>[
      for (int i = 0; i < _grades.length; i++) _gradeCell(i, l),
    ];
    if (!l.isCompact) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (int i = 0; i < cells.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: 10),
            cells[i],
          ],
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            cells[0],
            const SizedBox(width: 10),
            cells[1],
          ],
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            cells[2],
            const SizedBox(width: 10),
            cells[3],
          ],
        ),
      ],
    );
  }

  Widget _gradeCell(int i, Layout l) {
    final t = context.tok;
    return SizedBox(
      width: l.isCompact ? 108 : 92,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            width: double.infinity,
            child: _GradeButton(
              label: _grades[i].label,
              color: _grades[i].color,
              selected: _grade == i,
              onTap: () => _rate(i),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _whenLabel(i),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 10.5, color: t.faint),
          ),
        ],
      ),
    );
  }

  Widget _kbd(BuildContext context, String key, String desc) {
    final t = context.tok;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            border: Border.all(color: t.line2),
            borderRadius: NRadius.r5,
            color: t.bg,
          ),
          child: Text(key, style: TextStyle(fontSize: 10.5, color: t.muted)),
        ),
        const SizedBox(width: 5),
        Text(desc, style: TextStyle(fontSize: 11, color: t.faint)),
      ],
    );
  }
}

/// 题干：把 ____ 渲染成一个下划线空位；揭示后填上答案高亮。
class _Cloze extends StatelessWidget {
  const _Cloze({
    required this.front,
    required this.fill,
    required this.revealed,
  });

  final String front;

  /// 揭示后往空位里填什么。真实卡片这里就是这条摘录的批注（子块文本）；
  /// 空位比批注多时循环取用。
  final String fill;
  final bool revealed;

  /// 第 i 个空位填哪一段：批注按「；/ 、/ 换行」拆开，去空后循环取。
  String _fillPart(int i) {
    final List<String> parts = fill
        .split(RegExp(r'[；;、\n]'))
        .map((String s) => s.trim())
        .where((String s) => s.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '';
    return parts[i % parts.length];
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final parts = front.split('____');

    final spans = <TextSpan>[];
    for (int i = 0; i < parts.length; i++) {
      spans.add(TextSpan(text: parts[i]));
      if (i < parts.length - 1) {
        spans.add(
          TextSpan(
            text: revealed ? '　${_fillPart(i)}　' : '　　　　',
            style: TextStyle(
              color: revealed ? t.accent2 : Colors.transparent,
              fontWeight: revealed ? FontWeight.w600 : FontWeight.w400,
              decoration: revealed
                  ? TextDecoration.none
                  : TextDecoration.underline,
              decorationColor: t.paperLine,
            ),
          ),
        );
      }
    }

    return RichText(
      text: TextSpan(
        // 题干写在「纸」上，所以用纸上的墨色（深色主题下纸仍是浅色）
        style: TextStyle(fontSize: 15, height: 1.9, color: t.paperText),
        children: spans,
      ),
    );
  }
}

class _GradeButton extends StatefulWidget {
  const _GradeButton({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_GradeButton> createState() => _GradeButtonState();
}

class _GradeButtonState extends State<_GradeButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: NMotion.fast,
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            decoration: BoxDecoration(
              color: widget.selected ? widget.color : t.bg,
              border: Border.all(
                color: widget.selected
                    ? widget.color
                    : (_hover ? widget.color : t.line2),
              ),
              borderRadius: NRadius.r8,
            ),
            alignment: Alignment.center,
            child: Text(
              widget.label,
              style: TextStyle(
                fontSize: 12.5,
                color: widget.selected
                    ? Colors.white
                    : (_hover ? widget.color : t.muted),
                fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── 右侧统计 ────────────────────────────────────────────────────
/// 卡片类型分段：卡片 / 选择题 / 填空。
///
/// 视觉照书架那枚视图切换（底槽 + 选中那格浮起来），但那边格子里是图标、这里是
/// 三个字，所以单独写一个小的，不去复用别人的私有实现。
class _TypeSeg extends StatelessWidget {
  const _TypeSeg({required this.type, required this.onType});

  final ReviewCardType type;
  final ValueChanged<ReviewCardType> onType;

  static const List<(ReviewCardType, String)> _cells =
      <(ReviewCardType, String)>[
    (ReviewCardType.card, '卡片'),
    (ReviewCardType.choice, '选择题'),
    (ReviewCardType.fill, '填空'),
  ];

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: t.panel2,
        border: Border.all(color: t.line),
        borderRadius: NRadius.r7,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (final (ReviewCardType value, String label) in _cells)
            _cell(context, value, label),
        ],
      ),
    );
  }

  Widget _cell(BuildContext context, ReviewCardType value, String label) {
    final t = context.tok;
    final bool on = value == type;
    return Semantics(
      button: true,
      selected: on,
      label: label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () => onType(value),
          child: AnimatedContainer(
            duration: NMotion.fast,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: on ? t.bg : Colors.transparent,
              borderRadius: NRadius.r5,
              boxShadow: on ? NShadow.sh1 : null,
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: on ? t.accent2 : t.muted,
                fontWeight: on ? FontWeight.w500 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 复习区要用的全部真实数据：卡片队列 + 今日到期 + 未来 7 天 + 掌握度分档。
///
/// 只在需要时算（进来 / 评分后 / 换筛选，见 _ReviewAreaState._data 的注释）：
/// 评分会立刻改掉 due，每帧重算会把刚评过的那张又排回队首。
class _ReviewData {
  const _ReviewData({
    required this.queue,
    required this.openCount,
    required this.stats,
  });

  /// 今天要复习的、且过得去当前筛选的：从没评过的（新卡）+ 已经到期的。
  final List<_ReviewCard> queue;

  /// 不筛的话今天会看到几张。队列空了而它不是 0，就说明是筛选把卡挡住了 ——
  /// 空态该说「复习完了」还是「换个筛选」全靠它。
  final int openCount;

  /// 统计（今日待复习 / 未来 7 天 / 掌握度）—— 算法只有一处，在 review_stats.dart。
  final ReviewStats stats;

  static _ReviewData of(LibraryHub hub, ReviewFilter filter) {
    final ReviewStats stats = ReviewStats.of(hub);
    final DateTime now = DateTime.now();
    final List<_ReviewCard> queue = <_ReviewCard>[];
    int open = 0;
    // 按 id 去重：书级摘录会出现在所有含这本书的笔记本里，不去重队列里
    // 就会出现同一张卡好几次。出处那一行取第一个看到它的笔记本。
    for (final Markup m in visibleMarkups(hub.lib)) {
      final String text = m.text.trim();
      // 空文本的摘录（手写、纯图）做不成题干，跳过。
      if (text.isEmpty) continue;
      final ReviewState? s = hub.svc.reviewStateOf(m.id);
      // 有状态且还没到期 → 今天不用看它；其余（新卡 / 已到期）都进队列。
      if (s != null && s.due.isAfter(now)) continue;
      open++;
      final Notebook? nb = markupNotebookOf(hub.lib, m.id);
      if (nb == null) continue;
      if (!filter.accepts(m, s, from: nb)) continue;
      final List<String> notes = <String>[
        for (final MarkupBlock b in m.sortedBlocks)
          if (b.text.trim().isNotEmpty) b.text.trim(),
      ];
      final String? bid = m.bookId;
      final Book? book = bid == null ? null : hub.lib.bookById(bid);
      // 出处那一行：书名（书被移走就省略）+ 笔记本名 + 页码（库里 0 基，给人看 +1）。
      final String where = '${book == null ? '' : '《${book.title}》 · '}'
          '${nb.name} · 第 ${m.page + 1} 页';
      final _ReviewCard card = _ReviewCard(
        id: m.id,
        source: where,
        front: text,
        back: notes.isEmpty ? '这条摘录还没有批注' : notes.join('\n'),
        note: (m.comment ?? '').trim().isEmpty ? null : m.comment!.trim(),
      );
      queue.add(card);
    }
    return _ReviewData(queue: queue, openCount: open, stats: stats);
  }
}

/// 一张复习卡：库里一条摘录算出来的。卡片 id 就是 Markup.id。
class _ReviewCard {
  const _ReviewCard({
    required this.id,
    required this.source,
    required this.front,
    required this.back,
    required this.note,
  });

  final String id;

  /// 出处那一行：「《书名》· 笔记本名 · 第 N 页」。
  final String source;

  /// 题干 = 摘录原文。
  final String front;

  /// 答案 / 批注 = 子块文本；没有子块时是一句说明。
  final String back;

  /// 摘录自己的批注（没有就是 null）。
  final String? note;
}

class _SideStats extends StatelessWidget {
  const _SideStats({
    required this.data,
    required this.graded,
    required this.total,
    required this.filter,
    required this.onFilter,
  });

  final _ReviewData data;
  final int graded;
  final int total;

  /// 当前筛选 + 改筛选的回调：筛选项就画在右栏底部，所以这两个要传下来。
  final ReviewFilter filter;
  final ValueChanged<ReviewFilter> onFilter;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Container(
      decoration: BoxDecoration(
        color: t.panel,
        border: Border(left: BorderSide(color: t.line)),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // 今日进度
            Row(
              children: <Widget>[
                Text(
                  '今日进度',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: t.text,
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: t.accentSoft,
                    borderRadius: NRadius.r5,
                  ),
                  child: Text(
                    // 「连续 N 天」没有数据源（状态里只有 due / lastReviewedAt），
                    // 换成真正算得出来的新卡张数。
                    '新卡 ${data.stats.newCount} 张',
                    style: TextStyle(fontSize: 10, color: t.accent2),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: <Widget>[
                Text(
                  '$graded',
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    color: t.text,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  '/ $total 张',
                  style: TextStyle(fontSize: 11.5, color: t.muted),
                ),
              ],
            ),
            const SizedBox(height: 8),
            NProgress(
              value: total == 0 ? 0 : graded / total,
              color: t.accent,
              height: 5,
            ),
            const SizedBox(height: 6),
            Text(
              // dueCount 与「今天该做的」不是一回事：前者不含还没排期的新卡。
              '此刻已到期 ${data.stats.dueNow} 张；新卡 ${data.stats.newCount} 张',
              style: TextStyle(fontSize: 10, height: 1.4, color: t.faint),
            ),
            const SizedBox(height: 22),

            // 未来 7 天
            Text('未来 7 天待复习', style: TextStyle(fontSize: 12, color: t.muted)),
            const SizedBox(height: 10),
            SizedBox(
              height: 84,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  for (int i = 0; i < data.stats.bars.length; i++) ...<Widget>[
                    if (i > 0) const SizedBox(width: 5),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: <Widget>[
                          // 今天用实色，其余用淡色（颜色不是唯一信息：下面有星期文字）
                          Container(
                            // 高度按最高的那天等比缩，最高那天满格 56。
                            height: (data.stats.bars[i] / data.stats.barsMax * 56)
                                .clamp(6, 56),
                            decoration: BoxDecoration(
                              color: i == 0
                                  ? t.accent
                                  : t.accent.withValues(alpha: 0.22),
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(3),
                              ),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            data.stats.dayLabels[i],
                            style: TextStyle(
                              fontSize: 9.5,
                              color: i == 0 ? t.text : t.faint,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 22),

            // 掌握度
            Text('掌握度（全库）', style: TextStyle(fontSize: 12, color: t.muted)),
            const SizedBox(height: 10),
            for (final m in data.stats.masteryRows) ...<Widget>[
              Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: Row(
                  children: <Widget>[
                    SizedBox(
                      width: 50,
                      child: Text(
                        m.label,
                        style: TextStyle(fontSize: 11, color: t.muted),
                      ),
                    ),
                    Expanded(
                      child: NProgress(
                        value: m.pct / 100,
                        color: m.color,
                        height: 5,
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 34,
                      child: Text(
                        '${m.pct}%',
                        textAlign: TextAlign.right,
                        style: TextStyle(fontSize: 10.5, color: t.faint),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),

            // 筛选项
            Text('筛选项', style: TextStyle(fontSize: 12, color: t.muted)),
            const SizedBox(height: 9),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                NChip(
                  label: '只复习笔记本',
                  on: filter.notebook,
                  onTap: () =>
                      onFilter(filter.copyWith(notebook: !filter.notebook)),
                ),
                NChip(
                  label: '只复习有批注的',
                  on: filter.annotated,
                  onTap: () =>
                      onFilter(filter.copyWith(annotated: !filter.annotated)),
                ),
                NChip(
                  label: '只复习高频',
                  on: filter.frequent,
                  onTap: () =>
                      onFilter(filter.copyWith(frequent: !filter.frequent)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
