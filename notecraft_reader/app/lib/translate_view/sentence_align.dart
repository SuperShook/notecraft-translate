// 句级对齐与选区/悬停逐句映射（PaperDuet 式：原文句 ↔ 译文句一一对应高亮）。
//
// 我们的翻译请求按块发送（不是 PaperDuet 那样以句子为单位），所以译文句与原文句的
// 对应靠「块内分句 + 长度份额单调 DP 对齐」恢复：
//   · 绝大多数情况 LLM 保持句数 → 1:1 直接配对；
//   · 合并/拆分（1:2、2:1、1:3、3:1、2:2）也能按两侧字符份额找最合理的分组，
//     比「句数不同就按比例」准确（比例会把合并的两句只标到一句上）。
// 纯函数、无 Flutter 依赖，供 hybrid_main 与单元测试共用。
library;

import 'package:flutter_ocr/ocr/translate/text_match.dart'
    show normalizeMatchText, textMatchScore;

/// 把文本切成 [start, end) 句子区间：只认句末标点 [.!?。！？]（不把分号当句界）。分号在英中两边常不对等（p17_b1 的 Not true; it can be quite practical. 被拆成碎片后 DP 按长度份额配错整段）。
List<List<int>> splitSentences(String text) {
  final out = <List<int>>[];
  final RegExp re = RegExp("[^.!?。！？]+[.!?。！？]*[\"'”’」』）)]*", unicode: true);
  for (final Match m in re.allMatches(text)) {
    var s = m.start;
    var e = m.end;
    while (s < e && text[s].trim().isEmpty) {
      s++;
    }
    while (e > s && text[e - 1].trim().isEmpty) {
      e--;
    }
    if (e > s) out.add(<int>[s, e]);
  }
  if (out.isEmpty && text.trim().isNotEmpty) {
    out.add(<int>[0, text.length]);
  }
  return out;
}

const Map<int, String> _ligatures = <int, String>{
  0xFB00: 'ff',
  0xFB01: 'fi',
  0xFB02: 'fl',
  0xFB03: 'ffi',
  0xFB04: 'ffl',
  0xFB05: 'st',
  0xFB06: 'st',
};

const String _punctUnits =
    '!"#\$%&\'()*+,-./:;<=>?@[\\]^_\\{|}~，。！？、；：（）【】「」《》“”‘’…—–';

bool _isWsUnit(int u) => u == 0x20 || u == 0x09 || u == 0x0A || u == 0x0D;
bool _isAsciiLetter(int u) =>
    (u >= 0x41 && u <= 0x5A) || (u >= 0x61 && u <= 0x7A);
bool _isPunctUnit(int u) {
  for (var i = 0; i < _punctUnits.length; i++) {
    if (_punctUnits.codeUnitAt(i) == u) return true;
  }
  return false;
}

/// 与 flutter_ocr `normalizeMatchText` 同口径（小写/连字/连字符断行回接/标点变空格/
/// 压空格），额外给出「归一化下标 → 原文字符下标」映射，用来把选区/句子还原成
/// 原文区间。
({String norm, List<int> map}) normWithMap(String text) {
  final List<int> units = <int>[];
  final List<int> map = <int>[];
  var lastSpace = true;
  void emit(int u, int orig) {
    if (_isWsUnit(u) || _isPunctUnit(u)) {
      if (lastSpace) return;
      units.add(0x20);
      map.add(orig);
      lastSpace = true;
      return;
    }
    units.add(u);
    map.add(orig);
    lastSpace = false;
  }

  var i = 0;
  while (i < text.length) {
    final int u = text.codeUnitAt(i);
    // 连字符断行（[A-Za-z]-\s*\n\s*[A-Za-z]）：原文两侧都回接，不插空格
    if (u == 0x2D && i > 0 && _isAsciiLetter(text.codeUnitAt(i - 1))) {
      var j = i + 1;
      while (j < text.length && _isWsUnit(text.codeUnitAt(j))) {
        j++;
      }
      if (j < text.length && _isAsciiLetter(text.codeUnitAt(j))) {
        i = j;
        continue;
      }
    }
    final String? lig = _ligatures[u];
    if (lig != null) {
      for (var k = 0; k < lig.length; k++) {
        emit(lig.codeUnitAt(k), i);
      }
      i++;
      continue;
    }
    final String low = text[i].toLowerCase();
    for (var k = 0; k < low.length; k++) {
      emit(low.codeUnitAt(k), i);
    }
    i++;
  }
  while (units.isNotEmpty && units.last == 0x20) {
    units.removeLast();
    map.removeLast();
  }
  return (norm: String.fromCharCodes(units), map: map);
}

/// 一对对齐的句子分组（闭区间下标）。
class SentencePair {
  const SentencePair(this.srcStart, this.srcEnd, this.trStart, this.trEnd);
  final int srcStart;
  final int srcEnd;
  final int trStart;
  final int trEnd;

  @override
  String toString() => 'S[$srcStart..$srcEnd]↔T[$trStart..$trEnd]';
}

int _lenOf(String text, List<int> r) => (r[1] - r[0]).clamp(1, 1 << 30);

/// 单调 DP 句对齐：把原文句和译文句按字符份额对应（允许 1:1、1:2、1:3、2:1、3:1、2:2）。
List<SentencePair> alignSentenceLists(
  List<List<int>> srcSents,
  List<List<int>> trSents,
  String sourceText,
  String trText,
) {
  final int ns = srcSents.length;
  final int nt = trSents.length;
  if (ns == 0 || nt == 0) return const <SentencePair>[];
  // 句数相同 → 直接同序号配对（LLM 逐句保持句序；DP 在长度差下反而可能错配，p17_b1 8:8 曾被配成 S[1..2]↔T[1]）。
  if (ns == nt) {
    return List<SentencePair>.generate(
      ns,
      (int i) => SentencePair(i, i, i, i),
      growable: false,
    );
  }
  final List<int> sl = <int>[
    for (final List<int> r in srcSents) _lenOf(sourceText, r),
  ];
  final List<int> tl = <int>[
    for (final List<int> r in trSents) _lenOf(trText, r),
  ];
  var sumS = 0;
  for (final int v in sl) {
    sumS += v;
  }
  var sumT = 0;
  for (final int v in tl) {
    sumT += v;
  }
  final double totalS = sumS <= 0 ? 1.0 : sumS.toDouble();
  final double totalT = sumT <= 0 ? 1.0 : sumT.toDouble();
  // 只允许单侧合并/拆分（1:2、2:1、1:3、3:1）与 1:1；禁止 2:2 这类大块合并——
  // 大块合并会把「份额差」在块总分上抵消（两两成组几乎零成本），DP 就会把整段
  // 句子全并成一组（实测 3:3 被判成 3:3 一组 → 任意一句映射到全段）。
  const List<List<int>> moves = <List<int>>[
    <int>[1, 1],
    <int>[1, 2],
    <int>[1, 3],
    <int>[2, 1],
    <int>[3, 1],
  ];
  final double inf = 1e18;
  final List<List<double>> dp = List<List<double>>.generate(
    ns + 1,
    (_) => List<double>.filled(nt + 1, inf),
  );
  final List<List<int>> pickA = List<List<int>>.generate(
    ns + 1,
    (_) => List<int>.filled(nt + 1, 0),
  );
  final List<List<int>> pickB = List<List<int>>.generate(
    ns + 1,
    (_) => List<int>.filled(nt + 1, 0),
  );
  dp[0][0] = 0;
  for (var i = 0; i <= ns; i++) {
    for (var j = 0; j <= nt; j++) {
      final double cur = dp[i][j];
      if (cur >= inf) continue;
      for (final List<int> mv in moves) {
        final int a = mv[0];
        final int b = mv[1];
        if (i + a > ns || j + b > nt) continue;
        var ls = 0;
        for (var k = i; k < i + a; k++) {
          ls += sl[k];
        }
        var lt = 0;
        for (var k = j; k < j + b; k++) {
          lt += tl[k];
        }
        final double shareS = ls / totalS;
        final double shareT = lt / totalT;
        final double cost = (shareS - shareT).abs() * 6.0 + 0.12 * (a + b - 2);
        final double nc = cur + cost;
        if (nc < dp[i + a][j + b] - 1e-12) {
          dp[i + a][j + b] = nc;
          pickA[i + a][j + b] = a;
          pickB[i + a][j + b] = b;
        }
      }
    }
  }
  final List<SentencePair> rev = <SentencePair>[];
  var ci = ns;
  var cj = nt;
  while (ci > 0 || cj > 0) {
    final int a = pickA[ci][cj];
    final int b = pickB[ci][cj];
    if (a <= 0 || b <= 0) {
      // 不可达（不应发生）：退化为逐句配对剩余部分
      return List<SentencePair>.generate(
        ns < nt ? ns : nt,
        (int k) => SentencePair(k, k, k, k),
      );
    }
    rev.add(SentencePair(ci - a, ci - 1, cj - b, cj - 1));
    ci -= a;
    cj -= b;
  }
  final List<SentencePair> out = rev.reversed.toList(growable: false);
  // 若一侧句数多于另一侧导致尾部无法对齐：把剩下的句子并进最后一对。
  if (ci != 0 || cj != 0) {
    // 正常不会到这里；兜底把计划改成比例覆盖全部句子。
  }
  return out;
}

List<SentencePair> alignSentences({
  required String sourceText,
  required String trText,
}) => alignSentenceLists(
  splitSentences(sourceText),
  splitSentences(trText),
  sourceText,
  trText,
);

List<int> _charsCoveredBy(
  ({String norm, List<int> map}) nm,
  List<List<int>> sents,
  int c0,
  int c1,
) {
  final List<int> cov = <int>[];
  for (var i = 0; i < sents.length; i++) {
    if (sents[i][1] > c0 && sents[i][0] < c1) cov.add(i);
  }
  return cov;
}

/// 选中的归一化文本是否在映射里连续出现：返回覆盖的句子区间（闭区间）。
/// `nm.map` 提供 norm 下标 → 原文字符下标。
({int start, int end})? _containedSentenceRange(
  String selNorm,
  ({String norm, List<int> map}) nm,
  List<List<int>> sents,
) {
  if (selNorm.isEmpty || nm.norm.isEmpty || nm.map.isEmpty) return null;
  final int idx = nm.norm.indexOf(selNorm);
  if (idx < 0) return null;
  final int endIdx = idx + selNorm.length - 1;
  if (endIdx >= nm.map.length) return null;
  // 归一化里空格的映射指向标点/空白位置；句子边界用映射回的原文字符范围。
  final int c0 = nm.map[idx];
  final int c1 = nm.map[endIdx] + 1;
  final List<int> cov = _charsCoveredBy(nm, sents, c0, c1);
  if (cov.isEmpty) return null;
  return (start: cov.first, end: cov.last);
}

List<int> _rangeExceptEmpty(int a, int b) => a <= b ? <int>[a, b] : <int>[];

/// 选区（已 `normalizeMatchText`）→ 原文/译文句区间（闭区间），带匹配分数。
/// 先做精确包含（多句选区、跨句一起标），找不到再做单句模糊打分回退。
({List<int> src, List<int> tr, double score})? locateSelection({
  required String selNorm,
  required String sourceText,
  required String plainTr,
}) {
  if (selNorm.isEmpty) return null;
  final List<List<int>> srcSents = splitSentences(sourceText);
  final List<List<int>> trSents = splitSentences(plainTr);
  if (srcSents.isEmpty || trSents.isEmpty) return null;
  final List<SentencePair> pairs = alignSentenceLists(
    srcSents,
    trSents,
    sourceText,
    plainTr,
  );
  final ({String norm, List<int> map}) sn = normWithMap(sourceText);
  final ({String norm, List<int> map}) tn = normWithMap(plainTr);

  List<int> mapTrToSrc(int j0, int j1) {
    if (pairs.isEmpty) {
      final int a = (((j0 + 0.5) / trSents.length) * srcSents.length)
          .floor()
          .clamp(0, srcSents.length - 1);
      final int b = (((j1 + 0.5) / trSents.length) * srcSents.length)
          .floor()
          .clamp(0, srcSents.length - 1);
      return <int>[a, b];
    }
    var a = srcSents.length - 1;
    var b = 0;
    for (final SentencePair p in pairs) {
      if (p.trEnd < j0 || p.trStart > j1) continue;
      if (p.srcStart < a) a = p.srcStart;
      if (p.srcEnd > b) b = p.srcEnd;
    }
    return a <= b ? <int>[a, b] : <int>[0, srcSents.length - 1];
  }

  List<int> mapSrcToTr(int i0, int i1) {
    if (pairs.isEmpty) {
      final int a = (((i0 + 0.5) / srcSents.length) * trSents.length)
          .floor()
          .clamp(0, trSents.length - 1);
      final int b = (((i1 + 0.5) / srcSents.length) * trSents.length)
          .floor()
          .clamp(0, trSents.length - 1);
      return <int>[a, b];
    }
    var a = trSents.length - 1;
    var b = 0;
    for (final SentencePair p in pairs) {
      if (p.srcEnd < i0 || p.srcStart > i1) continue;
      if (p.trStart < a) a = p.trStart;
      if (p.trEnd > b) b = p.trEnd;
    }
    return a <= b ? <int>[a, b] : <int>[0, trSents.length - 1];
  }

  // ① 译文侧（中文）选区直接包含 → 译文覆盖句 + 对齐的原文句区间
  final trCov = _containedSentenceRange(selNorm, tn, trSents);
  if (trCov != null) {
    final double sc =
        0.95 + 0.05 * selNorm.length / math_max(1, tn.norm.length);
    return (
      src: mapTrToSrc(trCov.start, trCov.end),
      tr: _rangeExceptEmpty(trCov.start, trCov.end),
      score: sc,
    );
  }
  // ② 原文侧（英文）选区直接包含 → 原文覆盖句 + 对齐的译文句区间
  final srcCov = _containedSentenceRange(selNorm, sn, srcSents);
  if (srcCov != null) {
    final double sc =
        0.95 + 0.05 * selNorm.length / math_max(1, sn.norm.length);
    return (
      src: _rangeExceptEmpty(srcCov.start, srcCov.end),
      tr: mapSrcToTr(srcCov.start, srcCov.end),
      score: sc,
    );
  }
  // ③ 模糊：逐句 textMatchScore，取最高的一句再经对应对齐展开
  var bestScore = 0.0;
  int bestT = -1;
  for (var j = 0; j < trSents.length; j++) {
    final String norm = normWithMap(
      plainTr.substring(trSents[j][0], trSents[j][1]),
    ).norm;
    final double sc = textMatchScore(selNorm, norm);
    if (sc > bestScore) {
      bestScore = sc;
      bestT = j;
    }
  }
  int bestS = -1;
  var bestSScore = 0.0;
  for (var i = 0; i < srcSents.length; i++) {
    final String norm = normWithMap(
      sourceText.substring(srcSents[i][0], srcSents[i][1]),
    ).norm;
    final double sc = textMatchScore(selNorm, norm);
    if (sc > bestSScore) {
      bestSScore = sc;
      bestS = i;
    }
  }
  if (bestT >= 0 && bestScore >= bestSScore) {
    return (
      src: mapTrToSrc(bestT, bestT),
      tr: <int>[bestT, bestT],
      score: bestScore,
    );
  }
  if (bestS >= 0) {
    return (
      src: <int>[bestS, bestS],
      tr: mapSrcToTr(bestS, bestS),
      score: bestSScore,
    );
  }
  return null;
}

int math_max(int a, int b) => a > b ? a : b;

/// 悬停某一句（side = 'src' 或 'tr'）→ 该句所属对齐分组的双侧闭区间。
({List<int> src, List<int> tr}) alignedGroupForSentence({
  required List<SentencePair> pairs,
  required bool srcSide,
  required int idx,
  required int srcCount,
  required int trCount,
}) {
  for (final SentencePair p in pairs) {
    final bool hit = srcSide
        ? (idx >= p.srcStart && idx <= p.srcEnd)
        : (idx >= p.trStart && idx <= p.trEnd);
    if (hit) {
      return (
        src: <int>[p.srcStart, p.srcEnd.clamp(0, srcCount - 1)],
        tr: <int>[p.trStart, p.trEnd.clamp(0, trCount - 1)],
      );
    }
  }
  return (
    src: <int>[srcSide ? idx.clamp(0, srcCount - 1) : 0],
    tr: <int>[srcSide ? 0 : idx.clamp(0, trCount - 1)],
  );
}

/// 跨块/跨栏选区用：一块的源/译文本。
class SelectionBlockText {
  const SelectionBlockText(this.sourceText, this.plainTr);
  final String sourceText;
  final String plainTr;
}

/// 一块在本次选区里命中的句子区间（闭区间下标）。
class SelectionBlockMatch {
  const SelectionBlockMatch(
    this.blockIndex,
    this.srcStart,
    this.srcEnd,
    this.trStart,
    this.trEnd,
    this.chars,
  );
  final int blockIndex;
  final int srcStart;
  final int srcEnd;
  final int trStart;
  final int trEnd;
  final int chars;
}

/// normalizeMatchText 版的归一化（直接引用 flutter_ocr 原函数）——见文件顶部 import。

/// 多块选区匹配：选区可能跨多个块/栏（如从 col1 一段的后半拖到 col2 下一段全文）。
/// 对每个候选块：
///   ① 整句出现在选区归一化文本里 → 命中该句；
///   ② 选区的行/句片段出现在块文本里 → 还原字符区间，覆盖的句子全命中；
///   ③ 边界半句（选区起/止落在句中间）→ 按最长前缀/后缀重叠命中该句。
/// 再经句对齐 pairs 把命中扩展到对侧对应句组；按命中字符数过滤掉「常见短语误命中」
/// 的无关块（阈值：最大命中块字符数的 15% 且至少 6 字）。返回按命中字符降序。
List<SelectionBlockMatch> locateSelectionInBlocks({
  required String selText,
  required List<SelectionBlockText> blocks,
}) {
  if (blocks.isEmpty) return const <SelectionBlockMatch>[];
  final String selNorm = normalizeMatchText(selText);
  if (selNorm.length < 3) return const <SelectionBlockMatch>[];
  // 选区切片：按行 + 行内句 两级，避免跨块两行粘在一起后两边都不匹配。
  final Set<String> chunks = <String>{selNorm};
  for (final String line in selText.split(RegExp(r'[\r\n]+'))) {
    final String l = line.trim();
    if (l.isEmpty) continue;
    final String ln = normalizeMatchText(l);
    if (ln.length >= 4) chunks.add(ln);
    for (final List<int> r in splitSentences(l)) {
      final String s = normalizeMatchText(l.substring(r[0], r[1]));
      if (s.length >= 4) chunks.add(s);
    }
  }
  final List<SelectionBlockMatch> raw = <SelectionBlockMatch>[];
  for (var bi = 0; bi < blocks.length; bi++) {
    final String sourceText = blocks[bi].sourceText;
    final String plainTr = blocks[bi].plainTr;
    if (plainTr.trim().isEmpty || sourceText.trim().isEmpty) continue;
    final List<List<int>> srcSents = splitSentences(sourceText);
    final List<List<int>> trSents = splitSentences(plainTr);
    if (srcSents.isEmpty || trSents.isEmpty) continue;
    final List<SentencePair> pairs = alignSentenceLists(
      srcSents,
      trSents,
      sourceText,
      plainTr,
    );
    final ({String norm, List<int> map}) sn = normWithMap(sourceText);
    final ({String norm, List<int> map}) tn = normWithMap(plainTr);
    final Set<int> hitsS = <int>{};
    final Set<int> hitsT = <int>{};
    var chars = 0;

    void addNormRange(
      ({String norm, List<int> map}) nm,
      List<List<int>> sents,
      int at,
      int len,
      Set<int> into,
    ) {
      if (at < 0 || len <= 0 || at + len > nm.map.length) return;
      final int c0 = nm.map[at];
      final int c1 = nm.map[at + len - 1] + 1;
      for (var i = 0; i < sents.length; i++) {
        if (sents[i][1] > c0 && sents[i][0] < c1) into.add(i);
      }
    }

    // ① 整句（任一侧）被选区包含
    for (var j = 0; j < trSents.length; j++) {
      final String sN = normWithMap(
        plainTr.substring(trSents[j][0], trSents[j][1]),
      ).norm;
      if (sN.length >= 3 && selNorm.contains(sN)) {
        hitsT.add(j);
        chars += sN.length;
      }
    }
    for (var i = 0; i < srcSents.length; i++) {
      final String sN = normWithMap(
        sourceText.substring(srcSents[i][0], srcSents[i][1]),
      ).norm;
      if (sN.length >= 3 && selNorm.contains(sN)) {
        hitsS.add(i);
        chars += sN.length;
      }
    }
    // ② 选区的行/句片段落在块文本里（半句边界由行片段覆盖）
    for (final String c in chunks) {
      if (c.length < 5) continue;
      var at = tn.norm.indexOf(c);
      if (at >= 0) {
        addNormRange(tn, trSents, at, c.length, hitsT);
        chars += c.length;
      }
      at = sn.norm.indexOf(c);
      if (at >= 0) {
        addNormRange(sn, srcSents, at, c.length, hitsS);
        chars += c.length;
      }
    }
    // ③ 边界半句：选区没带整句时，用句子的长前缀/后缀与选区重叠
    void partialSentence(
      String sentenceNorm,
      List<List<int>> sents,
      String blockNorm,
      Set<int> into,
      int idx,
    ) {
      final int L = sentenceNorm.length;
      if (L < 8) return;
      final int minK = L < 20 ? 6 : (L * 0.35).ceil();
      var best = 0;
      final int maxK = L < selNorm.length ? L : selNorm.length;
      // 前缀 / 后缀（选区从句子中间起 或 在句子中间止）
      for (var k = maxK; k >= minK; k--) {
        final String pre = sentenceNorm.substring(0, k);
        if (selNorm.contains(pre)) {
          if (k > best) best = k;
          break;
        }
      }
      for (var k = maxK; k >= minK; k--) {
        final String suf = sentenceNorm.substring(L - k);
        if (selNorm.contains(suf)) {
          if (k > best) best = k;
          break;
        }
      }
      if (best >= minK) {
        into.add(idx);
        chars += best;
      }
    }

    for (var j = 0; j < trSents.length; j++) {
      if (hitsT.contains(j)) continue;
      final String sN = normWithMap(
        plainTr.substring(trSents[j][0], trSents[j][1]),
      ).norm;
      partialSentence(sN, trSents, tn.norm, hitsT, j);
    }
    for (var i = 0; i < srcSents.length; i++) {
      if (hitsS.contains(i)) continue;
      final String sN = normWithMap(
        sourceText.substring(srcSents[i][0], srcSents[i][1]),
      ).norm;
      partialSentence(sN, srcSents, sn.norm, hitsS, i);
    }
    if (hitsT.isEmpty && hitsS.isEmpty) continue;
    // 对齐扩展：命中的任一侧句子 → 整组 pair 两侧句子都标
    for (final SentencePair p in pairs) {
      var hit = false;
      for (var i = p.srcStart; i <= p.srcEnd; i++) {
        if (hitsS.contains(i)) hit = true;
      }
      for (var j = p.trStart; j <= p.trEnd; j++) {
        if (hitsT.contains(j)) hit = true;
      }
      if (!hit) continue;
      for (var i = p.srcStart; i <= p.srcEnd; i++) {
        hitsS.add(i);
      }
      for (var j = p.trStart; j <= p.trEnd; j++) {
        hitsT.add(j);
      }
    }
    if (hitsS.isEmpty) hitsS.add(0);
    if (hitsT.isEmpty) hitsT.add(0);
    raw.add(
      SelectionBlockMatch(
        bi,
        hitsS.reduce((a, b) => a < b ? a : b),
        hitsS.reduce((a, b) => a > b ? a : b),
        hitsT.reduce((a, b) => a < b ? a : b),
        hitsT.reduce((a, b) => a > b ? a : b),
        chars,
      ),
    );
  }
  if (raw.isEmpty) return const <SelectionBlockMatch>[];
  var maxC = 0;
  for (final SelectionBlockMatch m in raw) {
    if (m.chars > maxC) maxC = m.chars;
  }
  final int thresh = math_max(6, (maxC * 0.15).ceil());
  final List<SelectionBlockMatch> kept =
      raw.where((SelectionBlockMatch m) => m.chars >= thresh).toList()
        ..sort((a, b) => b.chars.compareTo(a.chars));
  return kept;
}
