import 'dart:ui' show Rect;

import '../../engines/book_locator.dart';
import '../anchor/anchor.dart';
import '../ink/ink_contract.dart' show InkPageFrame;
import 'excerpt_contract.dart';

/// 摘录与书之间的适配层。所有「把 locator 变成能画的东西」的事都在这里。
///
/// 设计约束来自 design/DECISIONS-ink-v1.md 与 DECISIONS-anchor-v1.md：
///   * §A1 位置只存 BookLocator，不存页码；
///   * §A2 派生量只存一份 —— 所以这里算出来的矩形**不写回** Excerpt；
///   * §A4 宁可不画也不画错 —— 定位不了就进未定位列表，不要画到大概位置；
///   * §I1 校验三步：先用 locator 直接取，取不到按文本指纹在 ±N 内模糊搜，
///     搜到了就地自愈，还不行才判这一段丢失；
///   * §E3-2 定位**下沉到 run 级**：3 段里丢 1 段，照画那 2 段，整条状态是 partial；
///   * §E3-1 矩形绝不并框：每个 run 独立问书要矩形，只画自己的。
///
/// 为什么校验要发生在「读」而不是「写」：locator 在写入那一刻一定是准的，
/// 变的是书（换了版本、换了排版、换了字号）。所以校验的时机只能是读。
class ExcerptLocator {
  ExcerptLocator({required this.book, this.searchRadius = 400});

  final LocatableBook book;

  /// 模糊搜的窗口：以原 locator 的 block 为中心，前后各多少行（EPUB 是块，PDF 是页）。
  /// 400 大致是「一部中篇的一章」，再大就是在库里乱撞了。
  final int searchRadius;

  /// 把一条摘录定位到当前排版：**每一段各自判定**，再由段的结果汇总成整条的状态。
  Future<ExcerptPlacement> place(Excerpt e) async {
    final List<ExcerptRunPlacement> runs = <ExcerptRunPlacement>[
      for (final ExcerptRun r in e.runs) await _placeRun(r),
    ];

    final int live = runs.where((ExcerptRunPlacement r) => r.isDrawable).length;
    if (live == 0) {
      return ExcerptPlacement(
        excerpt: e,
        state: PlacementState.unlocated,
        runs: runs,
        note: '找不到对应位置',
      );
    }

    // 有丢有留 -> partial（优先于 repaired：用户最需要知道的是「丢了一段」）；
    // 全中但有一段是自愈回来的 -> repaired；全中且都是直接命中 -> exact。
    final bool anyLost = live < runs.length;
    final bool anyRepaired =
        runs.any((ExcerptRunPlacement r) => r.state == PlacementState.repaired);
    final PlacementState state = anyLost
        ? PlacementState.partial
        : anyRepaired
            ? PlacementState.repaired
            : PlacementState.exact;

    return ExcerptPlacement(
      excerpt: e,
      state: state,
      runs: runs,
      note: anyLost ? '丢了 ${runs.length - live} 段' : null,
    );
  }

  /// 一段的定位：直接取 -> 指纹模糊搜 -> 都取不到就是这一段落空。
  Future<ExcerptRunPlacement> _placeRun(ExcerptRun run) async {
    final String? direct = await _textAt(run.start, run.end);
    // 没有指纹的段（手工造出来的、或旧数据）只能按位置信一次，它没法自愈。
    final bool hit = direct != null && direct.isNotEmpty && (!run.hasFingerprint || direct == run.text);
    if (hit) {
      return ExcerptRunPlacement(
        run: run,
        state: PlacementState.exact,
        resolvedStart: run.start,
        resolvedEnd: run.end,
      );
    }

    final ({BookLocator? hit, bool ambiguous}) found = await _search(run);
    if (found.hit != null) {
      return ExcerptRunPlacement(
        run: run,
        state: PlacementState.repaired,
        resolvedStart: found.hit,
        resolvedEnd: _shift(found.hit!, run.visibleLength),
        note: direct == null ? '原文已不在此位置' : '原文已变化',
      );
    }

    return ExcerptRunPlacement(
      run: run,
      state: PlacementState.unlocated,
      note: found.ambiguous
          ? '这一句在本章不止一处，无法判定是原来那处'
          : (direct == null ? '越界或取不到' : '文字已变化且窗口内无匹配'),
    );
  }

  /// 一条摘录在当前排版下占的矩形（页内坐标）。跨页时每页一组。
  /// 注意返回的是 page -> rects，**不是**扁平列表：调用方按页取用。
  ///
  /// **每个 run 独立问书要矩形，绝不并框**（§E3-1）。把几段并成一个大矩形会把
  /// 中间没选中的正文也涂上色 —— 这正是多段摘录最容易出的 bug。
  /// 丢掉的段不参与：它们没有位置，硬画就是画错（§A4）。
  Future<Map<int, List<Rect>>> rectsFor(ExcerptPlacement p) async {
    final Map<int, List<Rect>> out = <int, List<Rect>>{};
    for (final ExcerptRunPlacement rp in p.liveRuns) {
      final Map<int, List<Rect>> one = await rectsForRun(rp.resolvedRun);
      for (final MapEntry<int, List<Rect>> e in one.entries) {
        out.putIfAbsent(e.key, () => <Rect>[]).addAll(e.value);
      }
    }
    return out;
  }

  /// 单独一段 run 的矩形，按页分组。跨页的段在每一页上各得一组。
  ///
  /// 委托给 [TextRangeAnchor.resolve]：**「锚 → 矩形」只允许有一份实现**。
  /// 这里再抄一遍的话，两处的「跨页归页」「逐段不并框」迟早会走岔，
  /// 而走岔的表现是「有的笔记跟着排版走、有的不跟」，最难查。
  Future<Map<int, List<Rect>>> rectsForRun(ExcerptRun run) =>
      TextRangeAnchor(
        docId: '',
        runs: <TextRange>[TextRange(start: run.start, end: run.end)],
        fingerprint: '',
      ).resolve(AnchorContext(book: book));

  /// 从一次拖选造一条摘录（单段）。方向由归一化统一，调用方不用管。
  Future<Excerpt?> makeExcerpt({
    required String id,
    required String docId,
    required BookLocator a,
    required BookLocator b,
    required ExcerptKind kind,
    required int color,
    required int now,
  }) =>
      makeExcerptFromRuns(
        id: id,
        docId: docId,
        runs: <ExcerptRun>[ExcerptRun.normalized(a, b)],
        kind: kind,
        color: color,
        now: now,
      );

  /// 从**多段**选区（Ctrl 多选）造一条摘录。这是「一条摘录 = 多个 run」的唯一入口。
  ///
  /// 每一段各自按书里的真实边界取文本：段文本就是这一段的定位指纹。
  /// 取不到文字的段直接不进来 —— 造一条带空洞的摘录，用户看到的东西会缺一块。
  Future<Excerpt?> makeExcerptFromRuns({
    required String id,
    required String docId,
    required List<ExcerptRun> runs,
    required ExcerptKind kind,
    required int color,
    required int now,
  }) async {
    final List<ExcerptRun> kept = <ExcerptRun>[];
    final StringBuffer sb = StringBuffer();
    for (final ExcerptRun raw in runs) {
      final BookSelection? sel = await _select(raw.start, raw.end);
      if (sel == null || sel.text.trim().isEmpty) continue;
      final ({String head, String tail}) ctx = await _contextOf(sel.start, sel.end);
      kept.add(ExcerptRun(
        start: sel.start,
        end: sel.end,
        text: sel.text,
        head: ctx.head,
        tail: ctx.tail,
      ));
      sb.write(sel.text);
    }
    if (kept.isEmpty) return null;
    return Excerpt.fromRuns(
      id: id,
      docId: docId,
      runs: kept,
      text: sb.toString(),
      kind: kind,
      color: color,
      createdAt: now,
    );
  }

  /// 书给的选区。书自己越界时可能抛（实现不一定都做了钳制），这里当成
  /// 「取不到」让它走模糊搜，而不是把异常冒到界面上。
  Future<BookSelection?> _select(BookLocator s, BookLocator e) async {
    try {
      return await book.selectionBetween(s, e);
    } catch (_) {
      return null;
    }
  }

  Future<String?> _textAt(BookLocator s, BookLocator e) async =>
      (await _select(s, e))?.text;

  /// 上下文窗口的长度。
  ///
  /// 32 与真阅读器那条链一致：`app/web/reader-bridge.js` 给选区发的
  /// `quote.head/tail` 也是各 32 字（`ReaderSelection.head/tail`）。
  /// 两边同值不是巧合 —— 同一条判据只该有一个长度。
  static const int contextWindow = 32;

  /// 取一段文字前后紧挨着的若干字。取不到就是空串（不猜、不补）。
  Future<({String head, String tail})> _contextOf(BookLocator from, BookLocator to) async {
    final int back = from.charOffset < contextWindow ? from.charOffset : contextWindow;
    final String head = back <= 0
        ? ''
        : (await _textAt(from.copyWith(charOffset: from.charOffset - back), from) ?? '');
    final String tail =
        await _textAt(to, to.copyWith(charOffset: to.charOffset + contextWindow)) ?? '';
    return (head: head, tail: tail);
  }

  /// 候选处的上下文与落笔时对得上多少。
  ///
  /// 头比**后缀**、尾比**前缀**：锚是紧贴着这一段的，所以越靠近锚的那几个字
  /// 越可信；块的起始位置因为前面插了字而整体挪动时，后缀/前缀这种比法仍然成立。
  Future<int> _contextScore(ExcerptRun run, BookLocator cand) async {
    final ({String head, String tail}) now =
        await _contextOf(cand, _shift(cand, run.visibleLength));
    return _commonSuffix(run.head, now.head) + _commonPrefix(run.tail, now.tail);
  }

  static int _commonPrefix(String a, String b) {
    final int n = a.length < b.length ? a.length : b.length;
    int i = 0;
    while (i < n && a.codeUnitAt(i) == b.codeUnitAt(i)) {
      i++;
    }
    return i;
  }

  static int _commonSuffix(String a, String b) {
    final int n = a.length < b.length ? a.length : b.length;
    int i = 0;
    while (i < n && a.codeUnitAt(a.length - 1 - i) == b.codeUnitAt(b.length - 1 - i)) {
      i++;
    }
    return i;
  }

  /// 以原位置为中心，向前后各 [searchRadius] 个块，找回这一段。
  ///
  /// 判据分两级，顺序不能反：
  ///
  /// 1. **段文本 + 同一个偏移 + 同一个长度**都对上 —— 这一级只筛出候选；
  /// 2. **前后文**决定是哪一处。候选有好几个时（页眉、每章开头的同一句套话，
  ///    都会让第 1 级同时成立），比 `head/tail` 的共同后缀/前缀长度：
  ///    唯一最高分才认领，并列或全为 0 就**拒收**。
  ///
  /// 为什么距离不再是判据：距离只是先验，不是证据。原先「取最近的一个」会在
  /// 两处同文时静默贴错行 —— 状态显示已自愈、画面看着也对，用户没有任何办法
  /// 发现（§A4「宁可不画也不画错」）。
  ///
  /// 没有上下文的老数据（`head`/`tail` 都空）退回老规矩：只有唯一候选才认领。
  Future<({BookLocator? hit, bool ambiguous})> _search(ExcerptRun run) async {
    final String needle = run.text;
    if (needle.isEmpty) return (hit: null, ambiguous: false);

    final List<BookLocator> hits = <BookLocator>[];
    for (int d = 1; d <= searchRadius; d++) {
      for (final int dir in <int>[-1, 1]) {
        final int block = run.start.block + d * dir;
        if (block < 0) continue;
        final BookLocator cand = BookLocator(
          chapter: run.start.chapter,
          block: block,
          charOffset: run.start.charOffset,
        );
        final String? got = await _textAt(cand, _shift(cand, run.visibleLength));
        if (got == needle) hits.add(cand);
      }
    }
    if (hits.isEmpty) return (hit: null, ambiguous: false);
    if (hits.length == 1) return (hit: hits.first, ambiguous: false);
    if (!run.hasContext) return (hit: null, ambiguous: true);

    int bestAt = -1;
    int bestScore = -1;
    bool tie = false;
    for (int i = 0; i < hits.length; i++) {
      final int score = await _contextScore(run, hits[i]);
      if (score > bestScore) {
        bestScore = score;
        bestAt = i;
        tie = false;
      } else if (score == bestScore) {
        tie = true;
      }
    }
    // 全 0 分也是「判不出来」：没有任何一个字能支持某个候选。
    if (tie || bestScore <= 0 || bestAt < 0) return (hit: null, ambiguous: true);
    return (hit: hits[bestAt], ambiguous: false);
  }

  /// 同块内偏移。跨块的模糊搜原型阶段不做 —— 跨块的「同一段文字」几乎无法在
  /// 不解析全书的前提下判定，这是有意留的接口边界，不是遗漏。
  BookLocator _shift(BookLocator from, int delta) => BookLocator(
        chapter: from.chapter,
        block: from.block,
        charOffset: from.charOffset + delta,
      );
}

/// 笔迹与摘录共用的「这一页在哪」。
///
/// 页框是常量 [kPageFrame]（420×630，与 PageSize.ebook 一致），
/// **不是**「屏幕上这一页显示多大」。所有落盘坐标都以它为基准，
/// 这样换窗口大小、换 DPI、换设备都不影响已有笔迹。
const InkPageFrame kPageFrame = InkPageFrame.ebook;