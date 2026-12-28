// 目录页码序列的单调性分析 + 粘连行切分（纯函数：不 OCR、不开 PDF、不看版面几何）。
//
// 老板的原话：页码是只增不减的，所以一条条目的印刷页码必须 >= 前一条。这个事实
// 不要钱（不 OCR、不做版面几何），却能同时干三件事：
//   1. 判掉不可能的页码 —— 低于「当前最大值」的读数多半是 OCR 数字误读，标成
//      suspicious 并写明原因，**不**直接信它，也**不**直接丢掉这条；
//   2. 切开粘连行 —— 一行里出现两个页码样 token 时，靠单调性判定谁属于哪条
//      （见 [splitStickyLine]），不做任何栏/沟槽检测；
//   3. 决定要不要去正文页补标题 —— 序列可信就整批跳过，零额外成本。
//
// 必须容忍的三类例外（都体现在 [TocSeqRestart.tolerated] 上）：
//   * 书末索引/附录重新起编（P1、A1、A-1）或按字母排；
//   * 一卷一套编号的合订本；
//   * 前置页罗马数字 + 正文阿拉伯数字（罗马数字在 [TocNode.printPage] 里是
//     null，压根不进入本分析，所以不会误判成回退）。
// 判据概括成一句话：**容忍一整段连续重启，对插在递增序列里的单个回退点敏感。**
// 区分二者的关键不是「落差不小」（两者落差不小），而是新段开头几条会不会马上
// 爬回旧段的最大值：爬回去了 = 那个低读数是个孤立的错digit，不是重新起编。
//
// 本文件刻意不做的事：
//   * 不改绝对页码 —— 印刷页 -> 物理页的换算仍然只由 toc_page_map.dart 的
//     页脚/锚点标定给出（老板的「monotonicity 是置信信号/过滤器，不是最终权威」）；
//   * 不用页码去「丢条目」—— toc_add.dart 的 _dropOutOfRangePages 已经用真书记
//     录过这条教训（按回跳整树否决把 book1/book3/b2 的正常页码也清空了）。这里
//     唯一的 drop 是「相邻两条标题与页码完全一样」，那是切分产物的确定性重复。
library;

import 'dart:math' as math;

/// 一条待分析的条目：标题 + 书上印的页码（null = 这一条没有页码）。
///
/// 罗马数字/字母页码在树上就是 null，按「没有编号」处理，不参与序列分析。
class TocSeqEntry {
  const TocSeqEntry(this.title, this.printPage);

  final String title;
  final int? printPage;

  @override
  String toString() => printPage == null ? title : title + ' -> ' + printPage.toString();
}

/// 单条条目的处置结论。
enum TocSeqAction {
  /// 在这个位置上是合法的（含「没有页码」的条目）。
  keep,

  /// 可疑：按原因标注，调用方可以据此去正文页补标题；**不**因此丢弃。
  suspicious,

  /// 丢弃：只有「与前一条完全重复」这一种原因（切分产物的确定性重复）。
  drop,
}

/// 可疑/丢弃的原因。每个值都带一个稳定的短码，便于日志与测试断言。
enum TocSeqReason {
  /// 不是问题。
  none,

  /// 页码低于当前最大值（回退），多半是 OCR 数字误读。
  belowRunningMax,

  /// 与紧邻的前一条标题和页码完全一样。
  duplicateOfPrevious,
}

extension TocSeqReasonCode on TocSeqReason {
  /// 稳定短码（日志/测试用，不随中文文案变化）。
  String get code {
    switch (this) {
      case TocSeqReason.none:
        return 'none';
      case TocSeqReason.belowRunningMax:
        return 'below_running_max';
      case TocSeqReason.duplicateOfPrevious:
        return 'duplicate_of_previous';
    }
  }

  /// 中文说明。
  String get label {
    switch (this) {
      case TocSeqReason.none:
        return '正常';
      case TocSeqReason.belowRunningMax:
        return '页码回退（可能是 OCR 数字误读）';
      case TocSeqReason.duplicateOfPrevious:
        return '与前一条完全重复';
    }
  }
}

/// 一条条目的结论。
class TocSeqVerdict {
  const TocSeqVerdict({
    this.action = TocSeqAction.keep,
    this.reason = TocSeqReason.none,
    this.expectedAtLeast,
    this.note,
  });

  final TocSeqAction action;
  final TocSeqReason reason;

  /// 判可疑时，这条本该 >= 的下界（当前最大页码）。
  final int? expectedAtLeast;

  /// 给人看的一句话（可空）。
  final String? note;

  bool get isSuspicious => action == TocSeqAction.suspicious;
  bool get isDrop => action == TocSeqAction.drop;

  @override
  String toString() =>
      action.name + (reason == TocSeqReason.none ? '' : '(' + reason.code + ')');
}

/// 一处编号重启：第 [startEntry]..[endEntry] 条开始用新的一套页码。
class TocSeqRestart {
  const TocSeqRestart({
    required this.startEntry,
    required this.endEntry,
    required this.fromPage,
    required this.toPage,
    required this.entryCount,
    required this.tolerated,
  });

  /// 重启段在条目列表里的首/末下标（含）。
  final int startEntry;
  final int endEntry;

  /// 重启段的首个页码与段内最大页码。
  final int fromPage;
  final int toPage;

  final int entryCount;

  /// true = 认定是合法重启（索引/附录/合订本）；false = 只是断点，段内条目按回退处理。
  final bool tolerated;

  @override
  String toString() =>
      'restart@' + startEntry.toString() + '-' + endEntry.toString() +
      ' ' + fromPage.toString() + '..' + toPage.toString() +
      (tolerated ? ' (legit)' : ' (break)');
}

/// 分析参数。默认值都是「真书实测后选的保守值」，见各字段注释。
class TocSequenceConfig {
  const TocSequenceConfig({
    this.noiseTolerance = 2,
    this.restartMargin = 10,
    this.minRestartRun = 3,
    this.restartProbe = 3,
    this.trustSuspiciousRatio = 0.0,
    this.trustMinAllowance = 0,
    this.applyDrops = true,
  });

  /// 允许的回退幅度：页码比当前最大值小不超过这么多，算 OCR 噪声，不算回退。
  ///
  /// 2 的依据是「一位数字误读」的量级（5<->6、8<->3 这类邻居）以及真书里目录
  /// 相邻两页之间的正常抖动；再大就会把真正的错读数放过去。
  final int noiseTolerance;

  /// 判「重新起编」要求的最小落差：新段开头的读数必须比旧段最大值低这么多。
  ///
  /// 10 的作用是把「低几个数字」（OCR 误读）和「换一套编号」（从 1 重新起）分开。
  final int restartMargin;

  /// 合法重启段至少要这么长。太短的重启段更像孤立的错读数。
  final int minRestartRun;

  /// 合法重启段的**开头**多少条必须仍落在旧最大值之下（爬回去就不是重启）。
  final int restartProbe;

  /// 全书判定阈值：可疑条数 <= max([trustMinAllowance], 编号条目数 * 本比例)
  /// 时，认为「序列本质单调」，整批跳过正文页补救。
  ///
  /// **默认 0**：小噪声（回退 <= [noiseTolerance] 页）在 Step 1 就已经不算可疑了，
  /// 再给一层比例豁免等于把「一次明确的断点」也放过去 —— 而补一条断点的成本就是
  /// 读一页正文（有上限、有超时），不值得我们为此放过真正错的那条。需要「差不多
  /// 单调就行」的调用方可以调大这两个值。
  final double trustSuspiciousRatio;

  /// 阈值的绝对下限（默认 0，理由同上）。
  final int trustMinAllowance;

  /// 是否执行 [TocSeqAction.drop]（只针对「与前一条完全重复」）。
  final bool applyDrops;
}

/// [analyzeTocSequence] 的结果。
class TocSeqResult {
  const TocSeqResult({
    required this.verdicts,
    required this.restarts,
    required this.trustworthy,
    required this.numberedCount,
    required this.suspiciousCount,
    required this.droppedCount,
    required this.threshold,
    required this.summary,
  });

  final List<TocSeqVerdict> verdicts;
  final List<TocSeqRestart> restarts;

  /// 全书判定：页码序列本质单调 -> 目录解析可信 -> 不要去动正文页。
  final bool trustworthy;

  final int numberedCount;
  final int suspiciousCount;
  final int droppedCount;

  /// 判可信用的阈值（可疑条数 <= 它）。
  final int threshold;

  /// 中文一句话结论（给 warnings / 日志用）。
  final String summary;

  int get entryCount => verdicts.length;

  List<int> get suspiciousIndexes => <int>[
    for (var i = 0; i < verdicts.length; i++)
      if (verdicts[i].isSuspicious) i,
  ];

  List<int> get dropIndexes => <int>[
    for (var i = 0; i < verdicts.length; i++)
      if (verdicts[i].isDrop) i,
  ];

  /// 可疑条目的原因分布（报告用）。
  Map<TocSeqReason, int> get reasonCounts {
    final out = <TocSeqReason, int>{};
    for (final v in verdicts) {
      if (v.action == TocSeqAction.keep) continue;
      out[v.reason] = (out[v.reason] ?? 0) + 1;
    }
    return out;
  }
}

/// 分析一串条目（**按目录顺序**）的页码单调性。
///
/// 纯函数：给定同样的条目与配置，结果逐字节一致。不做 OCR、不开 PDF、不看 bbox。
TocSeqResult analyzeTocSequence(
  List<TocSeqEntry> entries, {
  TocSequenceConfig config = const TocSequenceConfig(),
}) {
  final n = entries.length;
  final verdicts = List<TocSeqVerdict>.generate(n, (_) => const TocSeqVerdict());

  // ---- Step 1：把有页码的条目切成「单调段」。段内允许 noiseTolerance 的抖动。
  final runs = <_Run>[];
  for (var i = 0; i < n; i++) {
    final v = entries[i].printPage;
    if (v == null) continue;
    if (runs.isEmpty) {
      runs.add(_Run()..add(i, v));
    } else if (v >= runs.last.max - config.noiseTolerance) {
      runs.last.add(i, v);
    } else {
      runs.add(_Run()..add(i, v));
    }
  }

  // ---- Step 2：判定每个段边界是「合法重启」还是「单个回退点」。
  final tolerated = List<bool>.generate(runs.length, (_) => false);
  for (var k = 1; k < runs.length; k++) {
    tolerated[k] = _isLegitRestart(runs, k, config);
  }

  // ---- Step 3：逐条判定。合法重启清空下界；非法边界等于把该段并回前一段。
  var suspicious = 0;
  int? anchor;
  for (var k = 0; k < runs.length; k++) {
    if (k > 0 && tolerated[k]) anchor = null;
    for (final pos in runs[k].positions) {
      final v = entries[pos].printPage!;
      if (anchor != null && v < anchor - config.noiseTolerance) {
        verdicts[pos] = TocSeqVerdict(
          action: TocSeqAction.suspicious,
          reason: TocSeqReason.belowRunningMax,
          expectedAtLeast: anchor,
          note: '页码 ' + v.toString() + ' 低于已达最大值 ' + anchor.toString() +
              '，疑似 OCR 数字误读',
        );
        suspicious++;
      } else if (anchor == null || v > anchor) {
        anchor = v;
      }
    }
  }

  // ---- Step 4：确定性重复（切分/续页产生的同标题同页码相邻两条）。
  var dropped = 0;
  if (config.applyDrops) {
    int? prevKept;
    for (var i = 0; i < n; i++) {
      if (verdicts[i].action == TocSeqAction.suspicious) continue;
      if (prevKept != null &&
          _normTitle(entries[i].title) == _normTitle(entries[prevKept].title) &&
          entries[i].printPage != null &&
          entries[i].printPage == entries[prevKept].printPage) {
        verdicts[i] = const TocSeqVerdict(
          action: TocSeqAction.drop,
          reason: TocSeqReason.duplicateOfPrevious,
          note: '与前一条标题、页码完全一致（切分/续页产物）',
        );
        dropped++;
        continue;
      }
      prevKept = i;
    }
  }

  // ---- Step 5：全书判定 + 重启段清单。
  final restarts = <TocSeqRestart>[];
  for (var k = 1; k < runs.length; k++) {
    final r = runs[k];
    restarts.add(
      TocSeqRestart(
        startEntry: r.positions.first,
        endEntry: r.positions.last,
        fromPage: r.values.first,
        toPage: r.max,
        entryCount: r.positions.length,
        tolerated: tolerated[k],
      ),
    );
  }

  final numbered = runs.fold<int>(0, (a, r) => a + r.positions.length);
  final threshold = math.max(
    config.trustMinAllowance,
    (numbered * config.trustSuspiciousRatio).floor(),
  );
  // 一个页码都没有时**不是**「可信」，而是「无从验证」：单调性此刻什么都没证明，
  // 报 true 会让调用方以为已经核对过。实测 big_01（25 条全无页码）与
  // text_bm_04（56 条全无页码）都曾因此被判 trustworthy=true。
  final trustworthy = numbered > 0 && suspicious <= threshold;

  final sb = StringBuffer();
  sb.write(trustworthy ? '页码序列可信' : '页码序列有断点');
  sb.write('：编号条目 ');
  sb.write(runs.fold<int>(0, (a, r) => a + r.positions.length));
  sb.write(' 条，可疑 ');
  sb.write(suspicious);
  sb.write(' 条（阈值 ');
  sb.write(threshold);
  sb.write('）');
  if (restarts.isEmpty) {
    sb.write('，无重启段');
  } else {
    final legit = restarts.where((r) => r.tolerated).length;
    sb.write('，重启段 ');
    sb.write(restarts.length);
    sb.write(' 处（已容忍 ');
    sb.write(legit);
    sb.write('，断点 ');
    sb.write(restarts.length - legit);
    sb.write('）');
  }
  if (dropped > 0) {
    sb.write('，重复条目已丢弃 ');
    sb.write(dropped);
  }

  return TocSeqResult(
    verdicts: verdicts,
    restarts: restarts,
    trustworthy: trustworthy,
    numberedCount: numbered,
    suspiciousCount: suspicious,
    droppedCount: dropped,
    threshold: threshold,
    summary: sb.toString(),
  );
}

/// 合法重启 vs 单个回退点的判据（见文件头）。
bool _isLegitRestart(List<_Run> runs, int k, TocSequenceConfig c) {
  final run = runs[k];
  final prev = runs[k - 1];
  if (run.positions.length < c.minRestartRun) return false;
  // 段内自己必须也是递增的（容噪）：能进来说明分段时是递增的，这里兜一遍。
  for (var i = 1; i < run.values.length; i++) {
    if (run.values[i] < _prefixMax(run.values, i) - c.noiseTolerance) return false;
  }
  // 开头几条必须仍明显低于旧段最大值：一旦爬回去，这个低读数就是孤立错读数。
  final ceiling = prev.max - c.restartMargin;
  final probe = math.min(c.restartProbe, run.values.length);
  for (var i = 0; i < probe; i++) {
    if (run.values[i] > ceiling) return false;
  }
  return true;
}

int _prefixMax(List<int> vs, int endExclusive) {
  var m = vs[0];
  for (var i = 1; i < endExclusive; i++) {
    if (vs[i] > m) m = vs[i];
  }
  return m;
}

String _normTitle(String s) => s.replaceAll(RegExp(r'\s+'), '').trim();

class _Run {
  final List<int> positions = <int>[];
  final List<int> values = <int>[];
  int max = -1 << 30;

  void add(int pos, int v) {
    positions.add(pos);
    values.add(v);
    if (v > max) max = v;
  }
}

// -------------------------------------------------------------- 按页码排序

/// 兄弟条目按页码**稳定**排序。目录的印刷顺序本来就是页码顺序。
///
/// 为什么需要它（实测，不是推断）：两栏目录按行主序合并后，条目顺序变成左右
/// 交错，页码序列看起来到处回退 —— big_03 67 条里 30 条、big_05 268 条里 123 条
/// 被判「页码倒退」，而按页码稳定排序后 **两本都掉到 0**，说明它们的页码一个都
/// 没错，错的只是顺序。
///
/// 唯一需要保护的合法倒退：书末附录/索引重新起编（页码回到 1 起）。这类条目
/// 在原文里就排在末尾，排序会把它们甩到最前。判据是 [restartMargin]：从尾部
/// 找「内部递增、且整段都明显低于前面最大值、且长度 >= [minRestartRun]」的后缀，
/// 找到了就整段留在末尾不参与排序。
///
/// 没有页码的条目不能凭空定位：按前面最近一个有页码条目的页码当排序键（稳定），
/// 绝不丢弃、绝不乱序甩到最前。
List<T> sortSiblingsByPage<T>(
  List<T> items,
  int? Function(T) pageOf, {
  int restartMargin = 10,
  int minRestartRun = 3,
}) {
  if (items.length < 2) return items;
  final values = <int?>[for (final T it in items) pageOf(it)];
  final numbered = <int>[
    for (var i = 0; i < items.length; i++)
      if (values[i] != null) i,
  ];
  if (numbered.length < 2) return items;

  bool nonDecreasing(List<int> seq) {
    for (var i = 1; i < seq.length; i++) {
      if (seq[i] < seq[i - 1]) return false;
    }
    return true;
  }

  final asIs = <int>[for (final int i in numbered) values[i]!];
  if (nonDecreasing(asIs)) return items;

  // 尾部合法重启段（附录/索引重新起编）：整段留末尾。
  //
  // 从最长的候选后缀往短里试，第一个成立的就用它。容差要按页码量级缩放：
  // 一本页码只到 5 的书，固定容差 10 会把「5 之后重新从 1 起编」判成噪声；
  // 而 443 之后跳到 30 才是真的重新起编。所以取 min(restartMargin, 前缀最大值/2)。
  var tailStart = numbered.length;
  for (var k = numbered.length - minRestartRun; k >= 1; k--) {
    final suffix = <int>[for (var j = k; j < numbered.length; j++) asIs[j]];
    if (!nonDecreasing(suffix)) continue;
    final prefixMax = asIs.sublist(0, k).reduce(math.max);
    final margin = restartMargin < prefixMax ~/ 2
        ? restartMargin
        : prefixMax ~/ 2;
    if (suffix.first >= prefixMax - margin) continue;
    tailStart = k;
    break;
  }
  final tailIdx = numbered.sublist(tailStart).toSet();

  // 稳定排序键：有页码用自己的，没有就用前面最近一个有页码的。
  final keys = List<int>.filled(items.length, 0);
  var carried = -1;
  for (var i = 0; i < items.length; i++) {
    final v = values[i];
    if (v != null) carried = v;
    keys[i] = carried;
  }
  final head = <int>[
    for (var i = 0; i < items.length; i++)
      if (!tailIdx.contains(i)) i,
  ];
  final sortedHead = <int>[...head]
    ..sort((int a, int b) {
      final c = keys[a].compareTo(keys[b]);
      return c != 0 ? c : a.compareTo(b);
    });
  final tail = <int>[
    for (var i = 0; i < items.length; i++)
      if (tailIdx.contains(i)) i,
  ];
  return <T>[
    for (final int i in sortedHead) items[i],
    for (final int i in tail) items[i],
  ];
}

// ------------------------------------------------------------ 交错页号还原

/// 把「两栏目录按行主序读出」造成的交错页码解回顺序（几何零依赖）。
///
/// 两栏目录用行主序合并时，条目顺序变成「左栏第 1 条、右栏第 1 条、左栏第 2 条
/// 右栏第 2 条……」，于是页码序列看起来到处回退。实测：big_03 67 条里 30 条被
/// 判「页码倒退」、big_05 268 条里 123 条，而它们**没有一个页码是错的** ——
/// 是顺序错，不是读数错。
///
/// 判据完全来自页码，不看任何版面几何：
///  1. 整串页码不是非递减；
///  2. 偶数位子序列、奇数位子序列**各自**都是非递减。
/// 两条同时成立，说明页码是两条各自递增的链交错排列 —— 这正是两栏被按行合并的
/// 排法。任何一条不成立就原样返回，不做任何猜测。
///
/// 没有页码的条目不能凭空定位，统一缀在末尾（绝不丢弃）。
List<T> deinterleaveByPage<T>(List<T> items, int? Function(T) pageOf) {
  final n = items.length;
  if (n < 4) return items;
  final values = <int?>[for (final T it in items) pageOf(it)];
  final idx = <int>[
    for (var i = 0; i < n; i++)
      if (values[i] != null) i,
  ];
  if (idx.length < 4) return items;

  bool nonDecreasing(List<int> seq) {
    for (var i = 1; i < seq.length; i++) {
      if (seq[i] < seq[i - 1]) return false;
    }
    return true;
  }

  if (nonDecreasing(<int>[for (final int i in idx) values[i]!])) return items;
  final evens = <int>[];
  final odds = <int>[];
  for (var k = 0; k < idx.length; k++) {
    (k.isEven ? evens : odds).add(values[idx[k]]!);
  }
  if (!nonDecreasing(evens) || !nonDecreasing(odds)) return items;

  final out = <T>[];
  for (var k = 0; k < idx.length; k += 2) {
    out.add(items[idx[k]]);
  }
  for (var k = 1; k < idx.length; k += 2) {
    out.add(items[idx[k]]);
  }
  for (var i = 0; i < n; i++) {
    if (values[i] == null) out.add(items[i]);
  }
  return out;
}

// ---------------------------------------------------------------- 粘连行切分

/// 一次粘连行切分的结果：把一行文本切成 texts[0..splitAt) 与 texts[splitAt..)。
class TocStickySplit {
  const TocStickySplit({
    required this.splitAt,
    required this.leftPage,
    required this.rightPage,
  });

  /// 左段之后的分界下标。
  final int splitAt;

  /// 左条的页码（切分点左边那个页码样 token）。
  final int leftPage;

  /// 右条的页码（行尾那个）。
  final int rightPage;

  @override
  String toString() =>
      'split@' + splitAt.toString() + ' ' + leftPage.toString() + '/' + rightPage.toString();
}

/// 切分统计（给日志/报告用，纯计数器）。
class TocParseStats {
  /// 候选（一行里有两个页码样 token）数。
  int stickyCandidates = 0;

  /// 真的切开了的行数。
  int stickySplits = 0;

  /// 单调性否决而没切的行数。
  int stickyVetoes = 0;

  @override
  String toString() =>
      'candidates=' + stickyCandidates.toString() +
      ' splits=' + stickySplits.toString() +
      ' vetoes=' + stickyVetoes.toString();
}

/// 一行全是页码/点号线页码的判定：块尾是不是一个「页码样」数字。
///
/// 注意：\\p{Nd} 只有配上 unicode: true 才生效；漏了它不会报错，而是**永不匹配**
/// （非 unicode 模式下 \\p 被当成字面量 p）。三个正则都必须带这个标志。
final RegExp _numOnlyPat = RegExp(r'^\p{Nd}{1,4}$', unicode: true);
final RegExp _dotLeaderTailPat =
    RegExp(r'[.．…·]{2,}\s*\p{Nd}{1,4}$', unicode: true);
final RegExp _trailingDigitsPat = RegExp(r'\p{Nd}{1,4}$', unicode: true);

/// 把「一条目粘成一行」的行按页码切开，**不用任何版面几何**。
///
/// 输入是一行内的文本块（已按 x 从左到右排好，跟解析器看到的一样）。只有下面
/// 这种形状才会被切：
///
///     [左标题][左页码][右标题][右页码]      -> 切在左页码之后
///     [左标题…15][右标题…32]               -> 同上（点号线页码长在块尾）
///
/// 判定条件（全部是顺序条件，没有一条几何条件）：
///   1. 恰有 2 个「页码样」块，且最后一个块就是行尾那个；
///   2. 第一个候选前面有非空文本（左标题），两个候选之间有非空文本（右标题）；
///   3. 单调性：右页码 >= 左页码；给了 [prevMax] 时还要求 左页码 >= prevMax。
///
/// 条件 3 是老板的核心判据：页码只增不减，所以左边那条的页码不可能比上一条还小。
/// 不满足就**不切**（返回 null），把那行留给现有解析器，绝不猜。
TocStickySplit? splitStickyLine(
  List<String> texts, {
  int? prevMax,
  TocSequenceConfig config = const TocSequenceConfig(),
  TocParseStats? stats,
}) {
  final trimmed = <String>[for (final t in texts) t.trim()];
  final candidates = <int>[];
  for (var i = 0; i < trimmed.length; i++) {
    if (_isNumberLikeTail(trimmed[i])) candidates.add(i);
  }
  if (candidates.length != 2) return null;
  stats?.stickyCandidates++;
  final c1 = candidates[0];
  final c2 = candidates[1];
  // 行尾必须是页码（否则这一行的「第二个数字」可能是别的东西）。
  if (c2 != trimmed.length - 1) return null;
  // 左标题：第一个候选之前得有东西，或者候选块本身就是「标题+点号线页码」。
  if (!_hasText(trimmed, 0, c1) && !_blockHasTitle(trimmed[c1])) return null;
  // 右标题：两个候选之间得有东西，或者行尾候选块本身带标题。
  if (!_hasText(trimmed, c1 + 1, c2) && !_blockHasTitle(trimmed[c2])) {
    return null;
  }

  final leftPage = _tailNumber(trimmed[c1]);
  final rightPage = _tailNumber(trimmed[c2]);
  if (leftPage == null || rightPage == null) return null;
  if (leftPage <= 0 || rightPage < leftPage) {
    stats?.stickyVetoes++;
    return null;
  }
  if (prevMax != null && leftPage < prevMax) {
    stats?.stickyVetoes++;
    return null;
  }
  return TocStickySplit(
    splitAt: c1 + 1,
    leftPage: leftPage,
    rightPage: rightPage,
  );
}

bool _isNumberLikeTail(String t) {
  if (t.isEmpty) return false;
  if (_numOnlyPat.hasMatch(t)) return true;
  return _dotLeaderTailPat.hasMatch(t);
}

bool _hasText(List<String> texts, int from, int to) {
  for (var i = from; i < to; i++) {
    final t = texts[i];
    if (t.isEmpty) continue;
    if (_isNumberLikeTail(t)) continue;
    if (RegExp(r'[.．…·]{2,}$').hasMatch(t)) continue;
    return true;
  }
  return false;
}

/// 这个块自己是不是「标题正文 + 点号线 + 页码」：去掉尾部页码和点线之后还剩字。
bool _blockHasTitle(String t) {
  final stripped = t
      .replaceFirst(RegExp(r'[.．…·\s]*\p{Nd}{1,4}$', unicode: true), '')
      .replaceFirst(RegExp(r'[.．…·\s]+$'), '')
      .trim();
  if (stripped.isEmpty) return false;
  if (_isNumberLikeTail(stripped)) return false;
  return true;
}

int? _tailNumber(String t) {
  final m = _trailingDigitsPat.firstMatch(t);
  if (m == null) return null;
  return int.tryParse(m.group(0)!);
}
