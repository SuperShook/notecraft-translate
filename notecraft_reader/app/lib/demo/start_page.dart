// Notecraft · 开始页（登录后的落点）
//
// 用户要求：「登录时时开始页，里面有书架区、工作区、复习区」。
// 所以这里是 App 起来的第一屏，也是点左上角 Notecraft 标识随时能回来的地方。
//
// 版面三块（自适应，见 tokens.dart 的 Layout）：
//   ① 问候 + 今日概览（待复习 / 在读 / 笔记）
//   ② 三个分区的大入口卡：书架 / 工作区 / 复习卡片 —— 点进去
//   ③ 继续阅读 + 今日待复习预告
//
// 空状态：没有任何书时给引导，不留白板。
//
// 现状：卡上的数字 / 缩略图 / 进度都来自静态演示常量，未接真实存储（见 demo_tag.dart）——
// 工作区与复习两张入口卡各挂了一枚 NDemoTag。

import 'package:flutter/material.dart';

import 'area_data.dart';
import 'demo_tag.dart';
import 'library_data.dart';
import 'review_stats.dart';
import 'shell.dart';
import 'tokens.dart';
import 'widgets.dart';

class StartPage extends StatelessWidget {
  const StartPage({super.key, required this.onGo, this.onOpenBook});

  /// 点区卡 → 切到对应区
  final ValueChanged<StartupArea> onGo;

  /// 点「继续阅读」里的一本 → 直接开阅读器。外壳接上；开始页自己不知道
  /// 阅读器长什么样，只把「用户点了哪一本」传出去。
  final ValueChanged<Nb>? onOpenBook;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final l = Layout.of(c);
        return Container(
          color: t.bg,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(l.pad, 18, l.pad, 28),
            child: Center(
              // 阅读舒适区：内容别拉满整个 4K 宽，否则一眼扫不过来
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1180),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _Greeting(layout: l),
                    SizedBox(height: l.isCompact ? 14 : 20),
                    _StatStrip(layout: l),
                    SizedBox(height: l.isCompact ? 16 : 22),
                    const _SectionTitle('分区', trailing: '点卡片进入'),
                    const SizedBox(height: 10),
                    _AreaCards(layout: l, onGo: onGo),
                    SizedBox(height: l.isCompact ? 18 : 26),
                    _SectionTitle(
                      '继续阅读',
                      trailing: '${kRecent.length} 本最近打开',
                    ),
                    const SizedBox(height: 10),
                    _Continue(layout: l, onOpen: onOpenBook),
                    SizedBox(height: l.isCompact ? 18 : 26),
                    _SectionTitle(
                      '今天该复习',
                      trailing: reviewDueLine(hub),
                    ),
                    const SizedBox(height: 10),
                    _ReviewTeaser(layout: l, onGo: onGo),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

String _greet() {
  final h = DateTime.now().hour;
  if (h < 6) return '夜深了';
  if (h < 12) return '早上好';
  if (h < 14) return '中午好';
  if (h < 19) return '下午好';
  return '晚上好';
}

class _Greeting extends StatelessWidget {
  const _Greeting({required this.layout});

  final Layout layout;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '${_greet()}，林深',
          style: TextStyle(
            fontSize: layout.isCompact ? 21 : 25,
            fontWeight: FontWeight.w600,
            color: t.text,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '今天有 ${reviewDueToday(hub)} 张卡片到期，'
          '$kReadingCount 本在读 —— 从哪一本继续都行。',
          style: TextStyle(fontSize: 13, color: t.muted, height: 1.5),
        ),
      ],
    );
  }
}

/// 一行四个统计。小屏折成两行。
class _StatStrip extends StatelessWidget {
  const _StatStrip({required this.layout});

  final Layout layout;

  @override
  Widget build(BuildContext context) {
    final items = <({NIc ic, String label, String value, Color color})>[
      (
        ic: NIc.card,
        label: '今日待复习',
        value: '${reviewDueToday(hub)}',
        color: context.tok.accent2,
      ),
      (
        ic: NIc.book,
        label: '在读',
        value: '$kReadingCount',
        color: context.tok.teal,
      ),
      (
        ic: NIc.pen,
        label: '有笔记的书',
        value: '$kNotedCount',
        color: context.tok.violet,
      ),
      (
        ic: NIc.check,
        label: '已读完',
        value: '$kFinishedCount',
        color: context.tok.ok,
      ),
    ];

    // 小屏两列、中屏四列 —— 用同一条 Wrap 实现，卡片宽度按档位算
    final perRow = layout.isCompact ? 2 : 4;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        const gap = 10.0;
        final w = (c.maxWidth - gap * (perRow - 1)) / perRow;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: <Widget>[
            for (final it in items)
              SizedBox(
                width: w,
                child: _StatCard(
                  ic: it.ic,
                  label: it.label,
                  value: it.value,
                  color: it.color,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.ic,
    required this.label,
    required this.value,
    required this.color,
  });

  final NIc ic;
  final String label, value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
      decoration: BoxDecoration(
        color: t.panel,
        border: Border.all(color: t.line),
        borderRadius: NRadius.r9,
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: NRadius.r8,
            ),
            alignment: Alignment.center,
            child: NIcon(ic, size: 16, color: color),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w600,
                    color: t.text,
                    height: 1.1,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(fontSize: 11, color: t.muted),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title, {this.trailing});

  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Row(
      children: <Widget>[
        Text(
          title,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: t.text,
          ),
        ),
        const Spacer(),
        if (trailing != null)
          Text(trailing!, style: TextStyle(fontSize: 11.5, color: t.faint)),
      ],
    );
  }
}

// ── 三个分区的大入口卡 ──────────────────────────────────────────
class _AreaCards extends StatelessWidget {
  const _AreaCards({required this.layout, required this.onGo});

  final Layout layout;
  final ValueChanged<StartupArea> onGo;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    // 每张卡的内容 —— 数字全部来自 mock 数据，不是写死的装饰
    final cards = <Widget>[
      _AreaCard(
        ic: NIc.shelf,
        title: '书架',
        sub: '读的书都在这儿',
        big: '$kBookCount',
        unit: '本',
        color: t.accent,
        soft: t.accentSoft,
        fg: t.accent2,
        progress: 0.42,
        thumbs: kRecent.take(3).map((r) => (r.c1, r.c2)).toList(),
        onTap: () => onGo(StartupArea.shelf),
      ),
      _AreaCard(
        ic: NIc.work,
        title: '工作区',
        sub: '从草稿纸提纯的成品',
        big: '${kWorkSpaces.length}',
        unit: '个',
        color: t.teal,
        soft: t.teal.withValues(alpha: 0.12),
        fg: t.teal,
        progress: 0.66,
        thumbs: kWorkSpaces.map((w) => (w.color, w.color)).toList(),
        demoTip: kDemoTipWorkspace,
        onTap: () => onGo(StartupArea.workspace),
      ),
      _AreaCard(
        ic: NIc.card,
        title: '复习卡片',
        sub: '今天该复习的',
        big: '${reviewDueToday(hub)}',
        unit: '张',
        color: t.violet,
        soft: t.violet.withValues(alpha: 0.12),
        fg: t.violet,
        progress: 0.28,
        thumbs: const <(Color, Color)>[
          (Color(0xFF7C3AED), Color(0xFF5B21B6)),
          (Color(0xFF1D4ED8), Color(0xFF1E3A8A)),
          (Color(0xFFB91C1C), Color(0xFF7F1D1D)),
        ],
        demoTip: kDemoTipReview,
        onTap: () => onGo(StartupArea.review),
      ),
    ];

    if (layout.isCompact) {
      return Column(
        children: <Widget>[
          for (int i = 0; i < cards.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(height: 10),
            cards[i],
          ],
        ],
      );
    }
    // 三张卡要等高才好看，但这里是滚动容器内部（高度无界），
    // stretch 会拿到无限高 —— 用 IntrinsicHeight 把高度先算出来。
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (int i = 0; i < cards.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: 12),
            Expanded(child: cards[i]),
          ],
        ],
      ),
    );
  }
}

class _AreaCard extends StatefulWidget {
  const _AreaCard({
    required this.ic,
    required this.title,
    required this.sub,
    this.demoTip,
    required this.big,
    required this.unit,
    required this.color,
    required this.soft,
    required this.fg,
    required this.progress,
    required this.thumbs,
    required this.onTap,
  });

  final NIc ic;
  final String title, sub, big, unit;

  /// 「哪里没做」标记的 tooltip 正文；给定就在副标题下面挂一枚 NDemoTag。
  ///
  /// 只有工作区 / 复习这两张给：它们背后的数据全是静态演示常量
  /// （书架那张的数字也是演示值，但这一批只标用户点名的两块）。
  final String? demoTip;
  final Color color, soft, fg;
  final double progress;
  final List<(Color, Color)> thumbs;
  final VoidCallback onTap;

  @override
  State<_AreaCard> createState() => _AreaCardState();
}

class _AreaCardState extends State<_AreaCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final hover = _hover;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Semantics(
        button: true,
        label: '进入${widget.title}',
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: NMotion.base,
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: t.panel,
              border: Border.all(color: hover ? widget.color : t.line),
              borderRadius: NRadius.r9,
              boxShadow: hover ? NShadow.sh2 : NShadow.sh1,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: widget.soft,
                        borderRadius: NRadius.r8,
                      ),
                      alignment: Alignment.center,
                      child: NIcon(widget.ic, size: 16, color: widget.fg),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            widget.title,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: t.text,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            widget.sub,
                            style: TextStyle(fontSize: 11, color: t.faint),
                            overflow: TextOverflow.ellipsis,
                          ),
                          // 「哪里没做」标记：跟着副标题走，不改卡面结构。
                          if (widget.demoTip != null) ...<Widget>[
                            const SizedBox(height: 4),
                            NDemoTag(tip: widget.demoTip),
                          ],
                        ],
                      ),
                    ),
                    AnimatedSlide(
                      duration: NMotion.fast,
                      offset: Offset(hover ? 0.18 : 0, 0),
                      child: NIcon(
                        NIc.right,
                        size: 15,
                        color: hover ? widget.fg : t.faint,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                // 大数字 + 单位：用 RichText 而不是 baseline 对齐的 Row ——
                // 同一段文字里不同字号天生共用基线，而且 IntrinsicHeight
                // 量intrinsic 尺寸时 baseline 对齐会撞上 DecoratedBox 没实现
                // computeDryBaseline 的断言。
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Text.rich(
                      TextSpan(
                        children: <InlineSpan>[
                          TextSpan(
                            text: widget.big,
                            style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w600,
                              color: t.text,
                              height: 1,
                            ),
                          ),
                          const TextSpan(text: ' '),
                          TextSpan(
                            text: widget.unit,
                            style: TextStyle(fontSize: 12, color: t.muted),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    // 缩略封面 —— 直观说明这个区里有什么
                    SizedBox(
                      width: widget.thumbs.length * 13 + 8,
                      height: 26,
                      child: Stack(
                        children: <Widget>[
                          for (int i = 0; i < widget.thumbs.length; i++)
                            Positioned(
                              left: i * 13,
                              top: 0,
                              // Positioned 只给 left/top 时高度仍是无界的，
                              // 里面的 Stack 会报 size.isFinite，必须显式给死尺寸
                              width: 18,
                              height: 26,
                              child: NBookCover(
                                c1: widget.thumbs[i].$1,
                                c2: widget.thumbs[i].$2,
                                kind: '',
                                showText: false,
                                radius: 3,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                NProgress(
                  value: widget.progress,
                  color: widget.color,
                  height: 4,
                ),
                const SizedBox(height: 7),
                Text(
                  switch (widget.title) {
                    '书架' => '在读 $kReadingCount · 未读 $kUnreadCount',
                    '工作区' => '共 ${kWorkSpaces.length} 个 · 最近「建国史」',
                    _ => reviewMasteryLine(hub),
                  },
                  style: TextStyle(fontSize: 10.5, color: t.faint),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── 继续阅读 ──────────────────────────────────────────────────
class _Continue extends StatelessWidget {
  const _Continue({required this.layout, this.onOpen});

  final Layout layout;
  final ValueChanged<Nb>? onOpen;

  @override
  Widget build(BuildContext context) {
    final books = kRecent.take(layout.isCompact ? 2 : 4).toList();
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        const gap = 12.0;
        final cols = layout.isCompact ? 2 : 4;
        final w = (c.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: <Widget>[
            for (final r in books)
              SizedBox(
                width: w,
                child: _ContinueCard(
                  book: _bookOf(r.title),
                  display: r.title,
                  c1: r.c1,
                  c2: r.c2,
                  page: r.page,
                  compact: layout.isCompact,
                  // 点这张卡 = 从上次读到的那页接着读
                  onTap: onOpen == null
                      ? null
                      : () => onOpen!(_bookOf(r.title)),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 「最近打开」是从库里现算出来的（见 library_data.dart 的 `kRecent`），
/// 每一项本来就带着能打开的那本笔记本，所以这里只需要按名字找回来。
/// 找不到就退回第一本 —— 宁可开错一本，也不能点了没反应。
Nb _bookOf(String title) => kBooks.firstWhere(
  (Nb b) => b.title == title,
  orElse: () => kBooks.first,
);

class _ContinueCard extends StatefulWidget {
  const _ContinueCard({
    required this.book,
    required this.display,
    required this.c1,
    required this.c2,
    required this.page,
    this.compact = false,
    this.onTap,
  });

  /// 真要打开的那本（库里的笔记本）。
  final Nb book;

  /// 显示用的书名 —— 「最近打开」里记的那一串。
  final String display;

  final Color c1, c2;
  final int page;
  final bool compact;
  final VoidCallback? onTap;

  @override
  State<_ContinueCard> createState() => _ContinueCardState();
}

class _ContinueCardState extends State<_ContinueCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final book = widget.book;
    final coverW = widget.compact ? 46.0 : 54.0;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
        duration: NMotion.base,
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: t.panel,
          border: Border.all(color: _hover ? t.line2 : t.line),
          borderRadius: NRadius.r9,
          boxShadow: _hover ? NShadow.sh2 : null,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: coverW,
              height: coverW / 0.7,
              child: NBookCover(
                c1: widget.c1,
                c2: widget.c2,
                kind: book.kind,
                showText: false,
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    widget.display,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: t.text,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '读到第 ${widget.page} 页',
                    style: TextStyle(fontSize: 10.5, color: t.faint),
                  ),
                  const SizedBox(height: 8),
                  if (book.total > 0) ...<Widget>[
                    NProgress(
                      value: book.progress,
                      color: t.accent,
                      height: 3,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '${book.progressLabel} · 共 ${book.total} 页',
                      style: TextStyle(fontSize: 10, color: t.faint),
                    ),
                  ] else
                    Text(
                      '还没开始读',
                      style: TextStyle(fontSize: 10, color: t.faint),
                    ),
                  if (!widget.compact) ...<Widget>[
                    const SizedBox(height: 8),
                    Row(
                      children: <Widget>[
                        NIcon(NIc.clock, size: 11, color: t.faint),
                        const SizedBox(width: 4),
                        Text(
                          // 开始页要的是相对时间（「上次 2 小时前」比日期好读），
                          // 书架列表那一列才显示日期。
                          '上次 ${book.lastReadAgo}',
                          style: TextStyle(fontSize: 10, color: t.faint),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }
}

// ── 今天该复习 ────────────────────────────────────────────────
class _ReviewTeaser extends StatelessWidget {
  const _ReviewTeaser({required this.layout, required this.onGo});

  final Layout layout;
  final ValueChanged<StartupArea> onGo;

  @override
  Widget build(BuildContext context) {
    final card = _TeaserCard(layout: layout, onGo: onGo);

    if (layout.isCompact) return card;

    // 宽屏：左边卡面预告，右边七日预测，一眼看清「今天要花多久」。
    // 用 IntrinsicHeight 让两栏等高 —— 光靠 stretch 在滚动容器里会拿到无限高。
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(flex: 3, child: card),
          const SizedBox(width: 12),
          Expanded(flex: 2, child: _Forecast(layout: layout)),
        ],
      ),
    );
  }
}

class _TeaserCard extends StatefulWidget {
  const _TeaserCard({required this.layout, required this.onGo});

  final Layout layout;
  final ValueChanged<StartupArea> onGo;

  @override
  State<_TeaserCard> createState() => _TeaserCardState();
}

class _TeaserCardState extends State<_TeaserCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    // 预览的就是「今天第一张该复习的」——和复习区同一口径（review_stats.dart）。
    final ReviewPreview? c = reviewPreview(hub);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: () => widget.onGo(StartupArea.review),
        child: AnimatedContainer(
          duration: NMotion.base,
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: t.panel,
            border: Border.all(color: _hover ? t.violet : t.line),
            borderRadius: NRadius.r9,
            boxShadow: _hover ? NShadow.sh2 : NShadow.sh1,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  NDot(t.violet, size: 7),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      c?.source ?? '今天没有到期的卡片',
                      style: TextStyle(fontSize: 11.5, color: t.muted),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (c != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: t.panel2,
                        border: Border.all(color: t.line),
                        borderRadius: NRadius.r5,
                      ),
                      child: Text(
                        '第 ${c.page} 页',
                        style: TextStyle(fontSize: 10, color: t.muted),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 11),
              Text(
                c?.front ?? '明天再来看看，或者先去书架翻一本。',
                maxLines: widget.layout.isCompact ? 3 : 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: t.text,
                  height: 1.62,
                ),
              ),
              const SizedBox(height: 12),
              // 卡面下面不直接给答案，给「去复习」—— 答案留在复习区揭晓
              Row(
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: t.violet.withValues(alpha: 0.12),
                      borderRadius: NRadius.r5,
                    ),
                    child: Text(
                      '填空',
                      style: TextStyle(
                        fontSize: 10,
                        color: t.violet,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '答案在复习区揭晓',
                    style: TextStyle(fontSize: 10.5, color: t.faint),
                  ),
                  const Spacer(),
                  Text(
                    '开始复习',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: t.violet,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 3),
                  NIcon(NIc.right, size: 13, color: t.violet),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 七日到期预测。
class _Forecast extends StatelessWidget {
  const _Forecast({required this.layout});

  final Layout layout;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final ReviewStats rs = ReviewStats.of(hub);
    // 「周三最多」这句以前是写死的，现在按真实柱子推。
    final int busiest = rs.busiestIndex;
    final String hint = busiest < 0
        ? '这七天暂时没有到期的卡片'
        : (busiest == 0
            ? '今天最多，先清今天这批'
            : '周${rs.dayLabels[busiest]}最多，建议今天先清一批');
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: t.panel,
        border: Border.all(color: t.line),
        borderRadius: NRadius.r9,
        boxShadow: NShadow.sh1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            '未来七天到期',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: t.text,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            hint,
            style: TextStyle(fontSize: 10.5, color: t.faint),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                for (int i = 0; i < rs.bars.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        Text(
                          '${rs.bars[i]}',
                          style: TextStyle(
                            fontSize: 10,
                            color: i == 0 ? t.accent2 : t.faint,
                            fontWeight: i == 0 ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                        const SizedBox(height: 4),
                        // 柱高按数值比例，不是随意画的
                        TweenAnimationBuilder<double>(
                          tween: Tween<double>(
                            begin: 0,
                            end: rs.bars[i] / rs.barsMax,
                          ),
                          duration: NMotion.slow,
                          curve: Curves.easeOut,
                          builder: (BuildContext _, double v, Widget? _) =>
                              Container(
                            height: 46 * v,
                            decoration: BoxDecoration(
                              color: i == 0
                                  ? t.accent
                                  : t.accent.withValues(alpha: 0.28),
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(3),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          rs.dayLabels[i],
                          style: TextStyle(
                            fontSize: 10,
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
        ],
      ),
    );
  }
}
