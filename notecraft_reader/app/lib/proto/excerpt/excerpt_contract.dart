import 'package:flutter/foundation.dart';

import '../../engines/book_locator.dart';

/// 摘录的种类。与界面上那排按钮一一对应，**只是显示样式**，不改变存储结构。
enum ExcerptKind { highlight, underline, wavy, strike, note }

/// 一段**连续**的文字区间，左闭右开。
///
/// 存在的理由：按住 Ctrl 可以点出多段不连续选区（甚至跨页），一条摘录因此不是
/// 一段而是一串。旧结构只有 start/end 两个点，中间那条「从第一段开头到最后一段
/// 结尾」的假区间会把没选中的正文也涂上色 —— 多选高亮最常见的 bug。
@immutable
class ExcerptRun {
  const ExcerptRun({
    required this.start,
    required this.end,
    this.text = '',
    this.head = '',
    this.tail = '',
  });

  /// 起点（含）。
  final BookLocator start;

  /// 终点（**不含**）。end 与 start 同块时 charOffset 大于它；跨块时指向下一块。
  final BookLocator end;

  /// 这一段从书里取到的原文，兼作这一段的定位指纹。
  ///
  /// 为什么必须细化到段：整条的 text 是多段拼接，拿它去比对单段永远不相等 ——
  /// 那样每条多段摘录一重排就整条报废，§E3-2「丢一段只算 partial」直接失效。
  /// 它同样**不存几何**，只是一串字符。
  final String text;

  /// 这一段**前面**紧挨着的若干字（默认 32），以及后面紧挨着的若干字。
  ///
  /// 它们不是为了显示，是为了**当同一句话在本章出现好几次时判出是哪一处**：
  /// 只比段文本的话，两处候选完全一样、无法决断，只能拒收（宁可留着不画）；
  /// 加上前后文，通常只有真正的原处对得上 —— 段落被改动时，前后文先变。
  ///
  /// 空串 = 没有上下文（旧数据、或这一段的开头/结尾本来就贴着块边界）。
  /// 那时退回「唯一命中才认领」的老规矩，绝不靠猜。
  final String head;
  final String tail;

  /// 有没有可用的上下文。没有就只能靠「唯一命中」。
  bool get hasContext => head.isNotEmpty || tail.isNotEmpty;

  /// 指纹的比对长度（不含换行符）。
  ///
  /// 换行是段落接缝，不是文字本身：比对和「往后挪多少字」都不该把它算进去。
  int get visibleLength => text.replaceAll('\n', '').length;

  /// 有没有指纹。没有就只能按位置信一次 —— 那种摘录没法自愈。
  bool get hasFingerprint => text.isNotEmpty;

  /// 方向反了也能自己正过来 —— 调用方不该被要求记得处理方向。
  static ExcerptRun normalized(BookLocator a, BookLocator b,
          {String text = '', String head = '', String tail = ''}) =>
      a.compareTo(b) <= 0
          ? ExcerptRun(start: a, end: b, text: text, head: head, tail: tail)
          : ExcerptRun(start: b, end: a, text: text, head: head, tail: tail);

  /// 零长度区间不是一段，是「什么都没选」。
  bool get isValid => start.compareTo(end) < 0;

  /// 两段是否重叠、或恰好相接。规范化时用它决定「要不要合并」。
  bool intersectsOrTouches(ExcerptRun other) =>
      start.compareTo(other.end) <= 0 && other.start.compareTo(end) <= 0;

  /// 两段的并集。只在 [intersectsOrTouches] 为真时有意义。
  /// 两段合起来（相接或重叠时规范化会用到），指纹也拼起来。
  ExcerptRun union(ExcerptRun other) {
    final bool selfFirst = start.compareTo(other.start) <= 0;
    return ExcerptRun(
      start: selfFirst ? start : other.start,
      end: end.compareTo(other.end) >= 0 ? end : other.end,
      text: selfFirst ? text + other.text : other.text + text,
      // 并集的上下文取**外圈**：头用更早那一段的，尾用更晚那一段的。
      head: selfFirst ? head : other.head,
      tail: selfFirst ? other.tail : tail,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        's': <String, Object?>{
          'c': start.chapter,
          'b': start.block,
          'o': start.charOffset,
        },
        'e': <String, Object?>{
          'c': end.chapter,
          'b': end.block,
          'o': end.charOffset,
        },
        't': text,
        if (head.isNotEmpty) 'qh': head,
        if (tail.isNotEmpty) 'qt': tail,
      };

  static ExcerptRun fromJson(Map<String, Object?> json) {
    BookLocator loc(Object? raw) {
      final Map<String, Object?> j = raw! as Map<String, Object?>;
      return BookLocator(
        chapter: (j['c']! as num).toInt(),
        block: (j['b']! as num).toInt(),
        charOffset: (j['o']! as num).toInt(),
      );
    }

    return ExcerptRun(
      start: loc(json['s']),
      end: loc(json['e']),
      text: (json['t'] as String?) ?? '',
      head: (json['qh'] as String?) ?? '',
      tail: (json['qt'] as String?) ?? '',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ExcerptRun && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'RUN';
}
/// 一条摘录。
///
/// 三条不变量，来自 design/DECISIONS-ink-v1.md 与 DECISIONS-anchor-v1.md §E：
///
/// 1. **不存矩形，不存页码。** 位置就是 [runs] 里的 BookLocator。矩形是「这本书在这个
///    字号、这个窗宽、这个主题下长什么样」的派生量，一旦落盘就必然过期（换一次字号
///    全错）。需要画的时候由书自己算出来。
///
/// 2. **不存冗余文本。** [text] 只是为了让「未定位列表」有东西可显示、以及作为重定位
///    时的指纹。真值永远在书里 —— 校验不过就是校验不过。
///
/// 3. **矩形绝不并框**（§E3-1）。多段各画各的，中间没选中的正文不许出现色块。
///    所以这里没有、也永远不该有能表达「整条一个包围盒」的字段。
@immutable
class Excerpt {
  const Excerpt({
    required this.id,
    required this.docId,
    required this.runs,
    required this.text,
    required this.kind,
    required this.color,
    required this.createdAt,
  }) : assert(runs.length > 0, '一条摘录至少一段'); // ignore: prefer_is_empty

  /// 规范化 + 构造的唯一入口。调用方**不可能**造出乱序、重叠、该合并没合并的摘录。
  ///
  /// 规范化三步（§E2）：
  ///   1. 按文档序升序排 —— BookLocator.compareTo 是全序，跨页只是 block 不同；
  ///   2. 去重叠 —— 交叠的两段并起来，重叠区只保留一份；
  ///   3. 相接则合并 —— 前一段的 end == 后一段的 start 时合成一段，
  ///      否则「按住 Ctrl 沿着一行字点两下」会留下两段本该是一段的东西。
  factory Excerpt.fromRuns({
    required String id,
    required String docId,
    required List<ExcerptRun> runs,
    required String text,
    required ExcerptKind kind,
    required int color,
    required int createdAt,
  }) {
    // 方向反了要能自己正过来；零长度段直接不算（那是「没选」，不是一段）。
    final List<ExcerptRun> sorted = <ExcerptRun>[
      for (final ExcerptRun r in runs)
        ExcerptRun.normalized(r.start, r.end, text: r.text, head: r.head, tail: r.tail),
    ].where((ExcerptRun r) => r.isValid).toList()
      ..sort((ExcerptRun a, ExcerptRun b) => a.start.compareTo(b.start));

    final List<ExcerptRun> merged = <ExcerptRun>[];
    for (final ExcerptRun r in sorted) {
      if (merged.isNotEmpty && merged.last.intersectsOrTouches(r)) {
        merged[merged.length - 1] = merged.last.union(r);
      } else {
        merged.add(r);
      }
    }

    return Excerpt(
      id: id,
      docId: docId,
      runs: merged,
      text: text.isEmpty ? _joinRunText(merged) : text,
      kind: kind,
      color: color,
      createdAt: createdAt,
    );
  }

  /// 各段原文的拼接。发送方没给 text 时的兜底（未定位列表靠它显示）。
  static String _joinRunText(List<ExcerptRun> runs) =>
      runs.map((ExcerptRun r) => r.text).join();

  final String id;

  /// 属于哪本书。BookLocator 自身不含「哪一本」，所以必须由外面带上。
  final String docId;

  /// 文档序升序、互不重叠、相接已合并的若干段。至少一段。
  final List<ExcerptRun> runs;

  /// 摘下来的纯文本，兼作重定位指纹。
  ///
  /// 多段时它是各段文本的拼接（未定位列表靠它显示）。它**不是**位置，也不能
  /// 用来反推区间 —— 「取第一段的 start、最后一段的 end」正是本结构要消灭的行为。
  final String text;

  final ExcerptKind kind;

  /// ARGB。颜色不是结构的一部分，但它是用户改过的数据，不能从 kind 推出来。
  final int color;

  final int createdAt;

  /// 有几段。左栏文案与验收断言都读它。
  int get runCount => runs.length;

  /// 每一段都必须是「起点严格早于终点」。
  bool get isValid => runs.every((ExcerptRun r) => r.isValid);

  /// 第一段的起点。排序、比较、显示用 —— **不要**拿它跟最后一段的 end 拼成一个区间。
  BookLocator get firstRunStart => runs.first.start;
  Excerpt copyWith({
    List<ExcerptRun>? runs,
    String? text,
    ExcerptKind? kind,
    int? color,
  }) =>
      Excerpt.fromRuns(
        id: id,
        docId: docId,
        runs: runs ?? this.runs,
        text: text ?? this.text,
        kind: kind ?? this.kind,
        color: color ?? this.color,
        createdAt: createdAt,
      );

  /// 落盘的只有锚。**没有 page，没有 rects，没有任何屏幕坐标**（§A 硬规矩）。
  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'doc': docId,
        'runs': <Object?>[for (final ExcerptRun r in runs) r.toJson()],
        'txt': text,
        'k': kind.name,
        'c': color,
        't': createdAt,
      };

  static Excerpt fromJson(Map<String, Object?> json) => Excerpt.fromRuns(
        id: json['id']! as String,
        docId: json['doc']! as String,
        runs: <ExcerptRun>[
          for (final Object? r in (json['runs'] as List<Object?>?) ?? const <Object?>[])
            ExcerptRun.fromJson(r! as Map<String, Object?>),
        ],
        text: json['txt']! as String,
        kind: ExcerptKind.values.firstWhere(
          (ExcerptKind k) => k.name == json['k'],
          orElse: () => ExcerptKind.highlight,
        ),
        color: (json['c']! as num).toInt(),
        createdAt: (json['t']! as num).toInt(),
      );

  @override
  String toString() => 'Excerpt($id, $docId, $runCount, ${kind.name})';
}
/// 一条摘录「现在能不能画出来」的判定结果。
///
/// 这个类型存在的意义：DECISIONS §A4「宁可不画也不画错」。定位失败的摘录必须在界面上
/// 单独列出来（未定位列表），而不是画到大概的位置上 —— 画错比不画糟得多，
/// 因为用户没法定性地发现它错了。
enum PlacementState {
  /// 每一段都能解析回真实内容，可以画。
  exact,

  /// 某段 locator 越界了，但按文本指纹在附近找到了唯一匹配，已自愈回写。
  repaired,

  /// **部分命中**：至少一段解析得到、至少一段解析不到（DECISIONS-anchor-v1 §E3-2）。
  ///
  /// 定位状态挂在整条摘录上，但一段丢不等于整条报废 —— 活着的那几段照画。
  /// 界面上必须与 exact 可见地区别开，否则用户无法判断「我这条笔记是不是还准」。
  partial,

  /// 一段都找不到。**不画**，进未定位列表。
  unlocated,
}

/// 单个 run 的解析结果。「哪几段还活着」就是这一串。
@immutable
class ExcerptRunPlacement {
  const ExcerptRunPlacement({
    required this.run,
    required this.state,
    this.resolvedStart,
    this.resolvedEnd,
    this.note,
  });

  final ExcerptRun run;
  final PlacementState state;

  /// 只有解析得到时才有值：直接命中时就是 [run] 自己的两个点，自愈时是找到的新位置。
  final BookLocator? resolvedStart;
  final BookLocator? resolvedEnd;

  /// 这一段的失败原因（只有丢失时非空）。
  final String? note;

  /// 这一段能不能画。整条的 [ExcerptPlacement.isDrawable] 是它的「至少一段」。
  bool get isDrawable => resolvedStart != null && resolvedEnd != null;

  /// 自愈后的这一段（用它去问书要矩形）。
  ExcerptRun get resolvedRun => ExcerptRun(start: resolvedStart!, end: resolvedEnd!);

  @override
  String toString() => 'RunPlacement($state)';
}

/// 一条摘录在当前排版下的整体判定 + 每一段各自的判定。
@immutable
class ExcerptPlacement {
  const ExcerptPlacement({
    required this.excerpt,
    required this.state,
    this.runs = const <ExcerptRunPlacement>[],
    this.note,
  });

  final Excerpt excerpt;

  /// 整条的状态。全部命中 = exact，部分命中 = partial，全丢 = unlocated。
  final PlacementState state;

  /// 与 excerpt.runs 一一对应，顺序相同。
  final List<ExcerptRunPlacement> runs;

  /// 定位器没给出判定结果的段。**必须算作丢失**，不能因为「没提」就当它还在 ——
  /// 那等于默认画出来，而 §A4 要求宁可不画也不画错。
  List<ExcerptRun> get unplaced => <ExcerptRun>[
        for (final ExcerptRun r in excerpt.runs)
          if (!runs.any((ExcerptRunPlacement p) => p.run == r)) r,
      ];

  /// 给未定位列表显示的原因。
  final String? note;

  /// 至少还有一段能画 —— **不是**「整条都准」。画面只认它。
  bool get isDrawable => state != PlacementState.unlocated;

  /// 还活着的段。画家、命中测试、矩形计算都只看这一串。
  List<ExcerptRunPlacement> get liveRuns =>
      <ExcerptRunPlacement>[for (final ExcerptRunPlacement r in runs) if (r.isDrawable) r];

  /// 丢掉的段数（含没有判定结果的）。左栏文案「其中 M 段未定位」读它。
  int get lostCount => excerpt.runCount - liveRuns.length;

  /// 整条的状态文本。partial 与 exact 在这里**可见地区别开**（§E4）——
  /// 用户必须能判断「我这条笔记是不是还准」，光看颜色不够。
  String get statusLabel => switch (state) {
        PlacementState.exact => '精确',
        PlacementState.repaired => '已自愈',
        PlacementState.partial => '部分未定位',
        PlacementState.unlocated => '未定位',
      };
}