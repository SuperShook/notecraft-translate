import 'dart:math' as math;

import '../translate_block.dart';
import 'zh_simplified.dart';

/// 计划层：照 PaperBridge src/pdfout/translatePdf.ts 移植。
///
/// 已移植：buildJob（占位符）、checkTranslation / checkItem（空译文/占位符/数字/相同/中文缺失/过短）、
/// joinContinuations（同页跨栏 cont）、linkPages / incomingOwner / incomingTranslation（跨页续句）、
/// splitJoined（按断栏标记或按比例切回两段）、displayParts、repairTranslations（不合格重译一次）。
///
/// 与 PB 的已知差距：PB 的 buildJob 依赖 ShowOp 的字体/字号/斜体/TeX 信息来保护公式
/// （{vN} 占位）和 <sN> 样式段；我们的 pdfium span 模型目前没有这些信息，因此 formulas 为空、
/// 不产出 <sN> 样式段。等 engine 级样式抽取补上后在这里接入。

/// 一条送译任务。
class TranslateJob {
  TranslateJob({
    required this.source,
    required this.formulas,
    required this.size,
    this.styles = const <int>[],
  });

  /// <sN> 标签对应的样式表（packed：0xRRGGBB | bold<<24 | italic<<25）。
  final List<int> styles;

  /// 送译文本（公式占位为 {vN}）。
  final String source;

  /// 占位符 {vN} 对应的原文（按 N 排序）。当前 span 模型没有公式识别 → 空。
  final List<String> formulas;

  /// 块字号 pt。
  final double size;

  int get formulaCount => formulas.length;
}

/// 跨栏/跨页续到下一个块的那一半。
class Continuation {
  Continuation({
    required this.block,
    required this.job,
    required this.offset,
    this.crossPage = false,
  });

  final TranslateBlock block;
  final TranslateJob job;

  /// 续段占位符起点（= 首段 formulas.length + 1；断栏标记是 {v(offset-1)}）。
  final int offset;
  final bool crossPage;
}

class TranslateItem {
  TranslateItem({
    required this.block,
    required this.job,
    required this.text,
    this.cont,
  });

  final TranslateBlock block;
  final TranslateJob job;

  /// 实际送译文本：有 cont 时是 joinedText（含 {v(offset-1)} 断栏标记）。
  final String text;
  Continuation? cont;
}

class Incoming {
  Incoming({
    required this.fromPage,
    required this.owner,
    required this.block,
    required this.job,
  });

  final int fromPage;

  /// 上一页承载这条文本的 item 的 block.id。
  final String owner;
  final TranslateBlock block;
  final TranslateJob job;
}

class PagePlan {
  PagePlan({
    required this.pageIndex,
    required this.items,
    required this.kept,
    this.skipped,
    this.top,
    this.toc = false,
    Map<String, int>? orderOf,
  }) : orderOf = orderOf ?? const <String, int>{};

  final int pageIndex;
  List<TranslateItem> items;

  /// 保留原文的块（公式/表格/other/页眉…）。
  final List<TranslateBlock> kept;
  String? skipped;

  /// 页顶 y（pt，y 向下），可选：用于识别页眉（running head）。
  final double? top;
  Incoming? incoming;

  /// block.id → 原始阅读顺序（planBlocks 输入 blocks 的下标；items + kept 都在内）。
  final Map<String, int> orderOf;

  /// 目录页（≥6 个纯数字 kind=other 块，_tocBlocksOrNull 产物）：不续段、不跨页链接。
  final bool toc;
}

String _joinV(List<int> ns) => ns.map((e) => '{v$e}').join(', ');

/// 校验结果。
class CheckResult {
  CheckResult.ok(this.text) : ok = true, status = '', detail = '';
  CheckResult.fail(this.status, this.detail) : ok = false, text = '';

  final bool ok;
  final String text;
  final String status; // empty | placeholder | numbers | identical | short
  final String detail;
}

// ---------------------------------------------------------------- regex / 字符工具

final RegExp _placeholderAny = RegExp(r'\{\s*v\s*(\d+)\s*\}');
final RegExp _placeholder = RegExp(r'\{v(\d+)\}');
final RegExp _sentenceEnd = RegExp(r'''[.!?:;。！？；：”"')\]]$''');

bool _isLatinRune(int cp) =>
    (cp >= 0x41 && cp <= 0x5A) ||
    (cp >= 0x61 && cp <= 0x7A) ||
    (cp >= 0xC0 && cp <= 0x24F) ||
    (cp >= 0x370 && cp <= 0x3FF) ||
    (cp >= 0x400 && cp <= 0x4FF);

bool _isCjkRune(int cp) =>
    (cp >= 0x4E00 && cp <= 0x9FFF) ||
    (cp >= 0x3400 && cp <= 0x4DBF) ||
    (cp >= 0x3040 && cp <= 0x30FF) ||
    (cp >= 0xAC00 && cp <= 0xD7AF) ||
    (cp >= 0x3000 && cp <= 0x303F) ||
    (cp >= 0xFF00 && cp <= 0xFFEF);

bool _isHanRune(int cp) =>
    (cp >= 0x4E00 && cp <= 0x9FFF) || (cp >= 0x3400 && cp <= 0x4DBF);

bool _hasHan(String s) => s.runes.any(_isHanRune);

/// 去掉 <sN> 样式标签并把 { v 2 } 规范成 {v2}。
String stripMarkup(String s) => s
    .replaceAll(RegExp(r'</?s\d+>'), '')
    .replaceAllMapped(_placeholderAny, (m) => '{v${m[1]}}');

String _plain(String s) => stripMarkup(s).replaceAll(_placeholder, ' ');

int _countLetters(String s) => RegExp(r'[A-Za-z]').allMatches(s).length;

/// 独立数字（不是 3D / GPT-4o / Qwen2.5-7B 这类名字的一部分）；逗号千分位先去掉。
List<String> numbersOf(String s) {
  final clean = s.replaceAllMapped(
    RegExp(r'(\d),\s?(?=\d{3}\b)'),
    (m) => m[1]!,
  );
  final out = <String>[];
  for (final m in RegExp(r'\d+(?:\.\d+)?').allMatches(clean)) {
    final before = m.start > 0 ? clean.codeUnitAt(m.start - 1) : 0;
    final after = m.end < clean.length ? clean.codeUnitAt(m.end) : 0;
    bool isLetterOrDigit(int c) =>
        (c >= 0x41 && c <= 0x5A) ||
        (c >= 0x61 && c <= 0x7A) ||
        (c >= 0x30 && c <= 0x39);
    bool isDigit(int c) => c >= 0x30 && c <= 0x39;
    // 名字里的数字（3D / GPT-4o / Qwen2.5-7B / v2.3）不算独立数字；
    // 但句子句号（'400,000.' 的尾点）不是小数/名字点，不能因此漏掉数字。
    if (isLetterOrDigit(before) || isLetterOrDigit(after)) continue;
    if (before == 0x2E &&
        m.start >= 2 &&
        isDigit(clean.codeUnitAt(m.start - 2))) {
      continue;
    }
    if (after == 0x2E &&
        m.end + 1 < clean.length &&
        isDigit(clean.codeUnitAt(m.end + 1))) {
      continue;
    }
    out.add(m[0]!);
  }
  return out;
}

const Map<String, double> _scale = <String, double>{
  'thousand': 1e3,
  'k': 1e3,
  'million': 1e6,
  'm': 1e6,
  'billion': 1e9,
  'b': 1e9,
  'trillion': 1e12,
};

String _fmtNum(double x) {
  var s = x.toStringAsPrecision(10);
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '');
    s = s.replaceFirst(RegExp(r'\.$'), '');
  }
  return s;
}

/// "3.6 billion" 可以合法地译成 "36 亿" / "1.28 million" → "128 万"：返回这个数的其他写法。
List<String> scaledForms(String source, String n) {
  final esc = RegExp.escape(n);
  final m = RegExp(
    '(?<![\\d.])${esc}(?:\\s*[/,]\\s*\\d+(?:\\.\\d+)?)*\\s*(thousand|million|billion|trillion|[kmb])\\b',
    caseSensitive: false,
  ).firstMatch(source);
  if (m == null) return const <String>[];
  final v = double.parse(n) * _scale[m[1]!.toLowerCase()]!;
  return <double>[
    1e3,
    1e4,
    1e8,
    1e6,
    1e9,
    1,
  ].map((d) => _fmtNum(v / d)).toList();
}

/// 大数的中文单位写法："400,000" → "40 万"、"1,200,000,000" → "12 亿"。
bool inChineseUnits(String n, String text) {
  final v = double.tryParse(n);
  if (v == null || !v.isFinite || v < 1e4) return false;
  for (final e in <List<Object>>[
    <Object>[1e4, '万'],
    <Object>[1e8, '亿'],
  ]) {
    final d = e[0] as double;
    final u = e[1] as String;
    final pat = RegExp('(?<![\\d.])${RegExp.escape(_fmtNum(v / d))}\\s*${u}');
    if (pat.hasMatch(text)) return true;
  }
  return false;
}

const List<String> _cnDigits = <String>[
  '零',
  '一',
  '二',
  '三',
  '四',
  '五',
  '六',
  '七',
  '八',
  '九',
  '十',
];

/// 小数目写成中文："step-1" → "第一步"、"two kinds" → "两种"、"3 times" → "三次"。
bool inWords(String n, String text) {
  final v = int.tryParse(n);
  if (v == null || v < 1 || v > 10) return false;
  final forms = v == 2 ? <String>['二', '两'] : <String>[_cnDigits[v]];
  for (final f in forms) {
    if (RegExp(
      '第${f}|${f}(?:个|种|步|次|项|类|层|组|阶段|部分|倍|篇|条|位|点|轮|方面)',
    ).hasMatch(text)) {
      return true;
    }
  }
  return false;
}

bool _tooShort(String source, String text) {
  final letters = _countLetters(source);
  if (letters < 60) return false;
  final han = text.runes.where(_isHanRune).length;
  final latin = _countLetters(text);
  return letters > 5.3 * (han + latin / 3);
}

String shiftPlaceholders(String text, int offset) => text.replaceAllMapped(
  _placeholder,
  (m) => '{v${int.parse(m[1]!) + offset}}',
);

// ---------------------------------------------------------------- 校验

/// 校验 source（含 count 个 {vN} 占位）的译文。照 PB checkTranslation。
CheckResult checkTranslation(
  String source,
  int count,
  String translation, {
  String? targetLang,
  bool lenient = false,
  Set<int>? optional,
}) {
  var t = translation.trim();
  if (t.isEmpty) return CheckResult.fail('empty', 'empty translation');
  final seen = <int, int>{};
  var text = t.replaceAllMapped(_placeholderAny, (m) {
    final n = int.parse(m[1]!);
    seen[n] = (seen[n] ?? 0) + 1;
    return '{v${n}}';
  });
  if (lenient && seen.keys.any((k) => k >= count)) {
    text = text.replaceAllMapped(
      _placeholder,
      (m) => int.parse(m[1]!) >= count ? '' : m[0]!,
    );
    seen.removeWhere((k, _) => k >= count);
  }
  if (lenient && seen.values.any((c) => c > 1)) {
    final done = <int>{};
    text = text.replaceAllMapped(_placeholder, (m) {
      final n = int.parse(m[1]!);
      if (done.contains(n)) return '';
      done.add(n);
      return m[0]!;
    });
    for (final k in seen.keys.toList()) {
      seen[k] = 1;
    }
  }
  final missing = <int>[
    for (var i = 0; i < count; i++)
      if (!seen.containsKey(i) &&
          !(lenient && (optional?.contains(i) ?? false)))
        i,
  ];
  final dup = <int>[
    for (final e in seen.entries)
      if (e.value > 1) e.key,
  ];
  final unknown = <int>[
    for (final k in seen.keys)
      if (k >= count) k,
  ];
  if (missing.isNotEmpty || dup.isNotEmpty || unknown.isNotEmpty) {
    final parts = <String>[
      if (missing.isNotEmpty) 'missing ' + _joinV(missing),
      if (dup.isNotEmpty) 'duplicated ' + _joinV(dup),
      if (unknown.isNotEmpty) 'unknown ' + _joinV(unknown),
    ];
    return CheckResult.fail('placeholder', parts.join('; '));
  }
  final plainText = _plain(text);
  final have = <String>{
    ...numbersOf(plainText),
    ...numbersOf(
      plainText.replaceAllMapped(RegExp(r'(\d),\s?(?=\d{3}\b)'), (m) => m[1]!),
    ),
  };
  final lost = <String>[
    for (final n in numbersOf(_plain(source)))
      if (!have.contains(n) &&
          !scaledForms(_plain(source), n).any(have.contains) &&
          !inWords(n, plainText) &&
          !inChineseUnits(n, plainText))
        n,
  ];
  if (lost.isNotEmpty) {
    return CheckResult.fail(
      'numbers',
      'numbers lost: ${lost.toSet().join(', ')}',
    );
  }
  final squash = _plain(text).replaceAll(RegExp(r'\s+'), '').toLowerCase();
  if (squash == _plain(source).replaceAll(RegExp(r'\s+'), '').toLowerCase()) {
    return CheckResult.fail('identical', 'translation equals the original');
  }
  final String tl = (targetLang ?? '').trim().toLowerCase();
  final bool zhTarget = tl.startsWith('zh');
  final bool zhSimp =
      zhTarget &&
      !(tl.contains('tw') || tl.contains('hant') || tl.contains('hk'));
  if (zhTarget && !_hasHan(plainText)) {
    return CheckResult.fail('identical', 'no Chinese in the translation');
  }
  if (zhTarget) {
    final String srcRaw = _plain(source).trimLeft();
    final String trRaw = plainText.trimLeft();
    if (trRaw.isNotEmpty && RegExp(r'^[；，。、：;,]').hasMatch(trRaw)) {
      return CheckResult.fail(
        'truncated',
        'translation starts with dangling punctuation (missing prefix)',
      );
    }
    if (trRaw.startsWith('的') &&
        !RegExp(r'^(?:of|the|a|an)\b', caseSensitive: false).hasMatch(srcRaw)) {
      return CheckResult.fail(
        'truncated',
        'translation starts with dangling 的 (missing prefix)',
      );
    }
  }
  if (zhTarget && _tooShort(_plain(source), plainText)) {
    return CheckResult.fail(
      'short',
      'translation much shorter than the original',
    );
  }
  // 去掉不配对的样式标签（排版器忽略它们，但保持文本干净）
  var clean = text;
  final tags = <String>{
    for (final m in RegExp(r'</?s(\d+)>').allMatches(text)) m[1]!,
  };
  for (final tag in tags) {
    final open = '<s${tag}>'.allMatches(text).length;
    final close = '</s${tag}>'.allMatches(text).length;
    if (open != close) {
      clean = clean.replaceAll('<s${tag}>', '').replaceAll('</s${tag}>', '');
    }
  }
  // 目标语言是中文：不得出现繁体/异体字（实测模型给出「下層阶级」的「層」）。
  if (zhSimp && hasTraditionalChinese(clean)) {
    return CheckResult.fail(
      'traditional',
      'translation contains traditional Chinese characters',
    );
  }
  return CheckResult.ok(clean);
}

int itemFormulaCount(TranslateItem item) => item.cont != null
    ? item.cont!.offset + item.cont!.job.formulaCount
    : item.job.formulaCount;

/// 计划条目的校验：跨栏/跨页合并条目的断栏标记 {v(offset-1)} 在 lenient 下是可选的。
/// 译文==原文（identical）何时可接受：只有缩写/罗马页码/数字/纯符号等确实不该翻的
/// 片段才算通过。普通英文词（nation/state/sovereignty/constructed…）原样返回是漏翻，
/// 必须重译（p31 术语表 heading "nation" 曾被 status=identical 放行）。
bool identicalTranslationAcceptable(String source) {
  final String s = stripMarkup(source).replaceAll(_placeholder, ' ').trim();
  if (s.isEmpty) return true;
  if (!RegExp(r'[A-Za-z]').hasMatch(s)) return true;
  final String compact = s.replaceAll(RegExp(r'\s+'), '');
  if (RegExp(r'^[ivxlcdmIVXLCDM]{1,7}$').hasMatch(compact)) return true;
  if (RegExp(r'^[A-Z0-9][A-Z0-9&.\-]{0,11}$').hasMatch(compact)) return true;
  if (RegExp(r'\d').hasMatch(s) && !RegExp(r'[a-z]{3,}').hasMatch(s))
    return true;
  // 专名/书名/产品名（每个词首字母大写；of/the/and 等连接词小写允许）可原样保留；
  // 只要出现普通小写英文词（nation/state/constructed/governmental…）就不许原样返回。
  const Set<String> connectors = <String>{
    'of',
    'the',
    'and',
    'for',
    'in',
    'on',
    'to',
    'de',
    'la',
    'du',
    'des',
    'et',
    'und',
    'der',
    'die',
    'das',
    'van',
    'von',
    'al',
    'el',
    'y',
    'e',
    'a',
    'an',
    'or',
    'nor',
    'but',
    'with',
    'from',
    'as',
    'at',
    'by',
    'vs',
  };
  final List<String> words = RegExp(
    r"[A-Za-z][A-Za-z'\-]*",
  ).allMatches(s).map((Match m) => m[0]!).toList();
  if (words.isEmpty) return true;
  for (final String w in words) {
    final String lw = w.toLowerCase();
    if (RegExp(r'^[a-z]{3,}$').hasMatch(w) && !connectors.contains(lw)) {
      return false;
    }
  }
  return true;
}

/// 译文里是否残留「成句英文」或与原文相同的乱码英文（漏翻/部分装配残留/坏模型输出）。
/// 只认真正像句子的英文串（≥6 个连续英文词），并排除《书名》、括号内注释、引号内
/// 原文引用与 URL；整块没中文且拉丁字母≥10 且不等于原文的当坏译文（如 p132_b1
/// "Th F t d F e rac ure renc e"）。
bool looksLikeUntranslatedEnglishLeftover(String target, String source) {
  final String raw = stripMarkup(target);
  if (raw.trim().isEmpty) return false;
  String t = raw
      .replaceAll(RegExp(r'《[^《》]{0,200}》'), ' ')
      .replaceAll(RegExp(r'（[^（）]{0,200}）'), ' ')
      .replaceAll(RegExp(r'\([^()]{0,200}\)'), ' ')
      .replaceAll(RegExp(r'“[^”]{0,200}”'), ' ')
      .replaceAll(RegExp(r'「[^」]{0,200}」'), ' ')
      .replaceAll(RegExp(r'"[^"]{0,200}"'), ' ')
      .replaceAll(RegExp(r'(?:https?://|www\.)\S+'), ' ');
  final int allWords = RegExp(r'[A-Za-z]{2,}').allMatches(t).length;
  if (allWords >= 10 &&
      RegExp(r'[A-Za-z]{2,}(?:[\s,;:\-]+[A-Za-z]{2,}){5,}').hasMatch(t)) {
    return true;
  }
  final int han = RegExp(r'[\u4e00-\u9fff]').allMatches(t).length;
  final int lat = RegExp(r'[A-Za-z]').allMatches(t).length;
  final int srcWords = RegExp(
    r'[A-Za-z]{2,}',
  ).allMatches(stripMarkup(source)).length;
  final int rawHan = RegExp(r'[\u4e00-\u9fff]').allMatches(raw).length;
  if (rawHan <= 1 && han <= 1 && lat >= 10 && srcWords >= 2) {
    final String a = t.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    final String b = stripMarkup(
      source,
    ).replaceAll(RegExp(r'\s+'), '').toLowerCase();
    if (a.isNotEmpty && a != b) return true;
  }
  return false;
}

CheckResult checkItem(
  TranslateItem item,
  String translation, {
  String? targetLang,
  bool lenient = false,
}) {
  final cont = item.cont;
  final check = checkTranslation(
    item.text,
    itemFormulaCount(item),
    translation,
    targetLang: targetLang,
    lenient: lenient,
    optional: cont != null ? <int>{cont.offset - 1} : null,
  );
  if (!check.ok) return check;
  // 标题/短行被「别的块的译文」顶替的防线（p25：标题 The Uses of Comparative Politics
  // 拿到了下面图注的两句译文，整段铺在标题框里）。标题原文没有句末标点且 ≤8 词，
  // 译文却出现句号/问号等句末标点或多句长度 → 判为串位，走修复重译。
  final String srcTitle = stripMarkup(
    item.text,
  ).replaceAll(_placeholder, ' ').trim();
  if (item.block.kind == BlockKind.title &&
      srcTitle.isNotEmpty &&
      !_sentenceEnd.hasMatch(srcTitle) &&
      _words(item) <= 8) {
    final String plain = stripMarkup(translation).trim();
    final int han = RegExp(r'[\u4e00-\u9fff]').allMatches(plain).length;
    final int stops = RegExp(r'[。！？]').allMatches(plain).length;
    if (stops >= 1 && han > _words(item) * 4 + 4) {
      return CheckResult.fail(
        'title',
        'title translation looks like another block',
      );
    }
  }
  if (cont == null) return check;
  // PB :573-580 —— 两半都必须有文字，且每个占位符必须留在自己那一侧。
  final marker = cont.offset - 1;
  final parts = splitJoined(item, check.text);
  final a = parts.$1, b = parts.$2;
  bool emptyHalf(String x) =>
      stripMarkup(x).replaceAll(_placeholder, '').trim().isEmpty;
  final aCrosses = _placeholder
      .allMatches(a)
      .any((m) => int.parse(m[1]!) >= marker);
  if (aCrosses || emptyHalf(a) || emptyHalf(b) || b.contains('{v-')) {
    return CheckResult.fail(
      'placeholder',
      'formulas moved across the column / page break',
    );
  }
  return check;
}

// ---------------------------------------------------------------- 续句/合并

double _blockSize(TranslateBlock b) {
  final fs = b.fontSizePt;
  if (fs != null && fs > 0) return fs;
  final lines = b.linesPt;
  if (lines != null && lines.isNotEmpty) {
    final hs = <double>[for (final l in lines) l[3] - l[1]]..sort();
    final med = hs[hs.length ~/ 2];
    if (med > 0) return med;
  }
  return 10.0;
}

double _indentOf(TranslateBlock b) {
  final lines = b.linesPt;
  if (lines == null || lines.isEmpty) return 0;
  final minX = lines.map((l) => l[0]).reduce(math.min);
  return math.max(0.0, lines.first[0] - minX);
}

int _lineCount(TranslateBlock b) {
  final lines = b.linesPt;
  if (lines != null && lines.isNotEmpty) return lines.length;
  final t = b.sourceText.trim();
  return t.isEmpty ? 0 : 1;
}

List<double> _box(TranslateBlock b) => b.bboxPt ?? b.bboxPx;

int _words(TranslateItem it) {
  final t = stripMarkup(it.job.source).replaceAll(_placeholder, ' ').trim();
  if (t.isEmpty) return 0;
  return t
      .split(RegExp(r'\s+'))
      .where((w) => w.runes.any((r) => _isLatinRune(r) || _isHanRune(r)))
      .length;
}

// ── 续段文本信号（照 zmt documentRestructure.shouldMergeParagraphs / endsWithTerminalSentence）──
// 之前 cont 只看「几何（右栏+顶对齐）+ !_starter」——太窄：跨栏/跨页/被浮动块隔开的续段
// 大量漏判（漏了就各译一段，句子被拦腰截断）。这里照搬 zmt 的信号集。
final RegExp _zStructStart = RegExp(
  r'^(?:第[一二三四五六七八九十百\d]+[章节篇]|(?:chapter|section|part|appendix)\b|\d+(?:\.\d+)*[.)]?\s+[A-Z\u4e00-\u9fff]|[IVX]+[.)]\s|[A-Z][.)]\s)',
);
final RegExp _zAbbrevEnd = RegExp(
  r'(?:\b(?:et al|e\.g|i\.e|etc|vs|cf|Fig|Figs|Eq|Eqs|No|Nos|Vol|pp|Dr|Mr|Mrs|Ms|Prof|St)\.)$',
);
final RegExp _zConnectorEnd = RegExp(
  r'(?:\b(?:and|or|but|nor|the|a|an|of|to|in|on|at|by|for|from|with|as|that|which|who|whom|whose|if|when|while|because|although|though|since|until|unless|than|then|so|such|between|among|into|onto|over|under|about|after|before|during|through|against|without|within|upon|per|via|is|are|was|were|be|been|being|has|have|had|this|these|those|their|its|his|her|our|your|my|not|can|could|may|might|will|would|shall|should|must|do|does|did))$',
  caseSensitive: false,
);

bool _zEndsTerminalSentence(String text) {
  final String trimmed = text.trimRight();
  if (trimmed.isEmpty) return true;
  if (_zAbbrevEnd.hasMatch(trimmed)) return false;
  final String stripped = trimmed
      .replaceAll(
        RegExp(
          r'''(?:<sup>[^<]{1,12}</sup>|\[\s*\d+(?:\s*[-–,]\s*\d+)*\s*\]|["'”’)\]]+)$''',
        ),
        '',
      )
      .trimRight();
  if (_zAbbrevEnd.hasMatch(stripped)) return false;
  return RegExp(r'[.!?。！？]$').hasMatch(stripped);
}

bool _zHasUnclosedDelimiter(String text) {
  final String noDisplay = text.replaceAll(RegExp(r'\$\$[\s\S]*?\$\$'), '');
  var parens = 0;
  var brackets = 0;
  var dollars = 0;
  for (var i = 0; i < noDisplay.length; i++) {
    final String ch = noDisplay[i];
    if (ch == '\\') {
      i++;
      continue;
    }
    if (ch == '(') {
      parens++;
    } else if (ch == ')' && parens > 0) {
      parens--;
    } else if (ch == '[') {
      brackets++;
    } else if (ch == ']' && brackets > 0) {
      brackets--;
    } else if (ch == r'$') {
      dollars++;
    }
  }
  return parens > 0 || brackets > 0 || dollars.isOdd;
}

bool _zShouldMergeText(String a, String b) {
  final String x = a.trim();
  final String y = b.trim();
  if (x.isEmpty || y.isEmpty) return false;
  // 硬否决
  if (_zStructStart.hasMatch(y)) return false;
  if (_zEndsTerminalSentence(x)) return false;
  if (RegExp(r'[:：]\s*$').hasMatch(x) &&
      RegExp(r'^[A-Z\u4e00-\u9fff•\-*]').hasMatch(y)) {
    return false;
  }
  // 正信号 L1–L5 + CJK（zmt 原文）
  if (RegExp(r'[A-Za-z][\-\u00AD\u2010]$').hasMatch(x) &&
      RegExp(r'^[a-z]').hasMatch(y)) {
    return true;
  }
  if (RegExp(r'^[a-z]').hasMatch(y)) return true;
  if (y.startsWith(r'$') && !y.startsWith(r'$$')) return true;
  if (RegExp(r'^[,;)\]]').hasMatch(y)) return true;
  if (RegExp(r'^\[\d+(?:[-–,]\s*\d+)*\][,.;:\s]').hasMatch(y)) return true;
  if (_zHasUnclosedDelimiter(x)) return true;
  if (RegExp(r'[,;—–]\s*$').hasMatch(x)) return true;
  if (_zAbbrevEnd.hasMatch(x)) return true;
  if (_zConnectorEnd.hasMatch(x)) return true;
  if (RegExp(r'(?:^|[\s\-–—(])[a-z]{2,}$').hasMatch(x)) {
    if (x.length >= 45 ||
        (RegExp(r'[,;:]\s*$').hasMatch(y) && y.length <= 120)) {
      return true;
    }
  }
  if (RegExp(r'[\u4e00-\u9fff\u3040-\u30ff，、；—（【「《]$').hasMatch(x) &&
      RegExp(r'^[\u4e00-\u9fff\u3040-\u30ff$a-z）)】」》]').hasMatch(y)) {
    return true;
  }
  return false;
}

/// 浮动块（zmt isFloatingIntervening）：图注/表/脚注/图题样的 text —— 续段可以越过（≤6 块）。
bool _zIsFloating(TranslateBlock b) {
  if (b.kind == BlockKind.caption ||
      b.kind == BlockKind.table ||
      b.kind == BlockKind.footnote) {
    return true;
  }
  if (b.kind == BlockKind.text) {
    return RegExp(
      r'^\s*(?:Figure|Fig\.|Table|Box|图|表|框)\s*[\d一二三四五六七八九十]+',
    ).hasMatch(b.sourceText);
  }
  return false;
}

bool _continues(TranslateItem a, TranslateItem b) {
  final String aText = stripMarkup(
    a.job.source,
  ).replaceAll(_placeholder, ' ').trim();
  final String bText = stripMarkup(
    b.job.source,
  ).replaceAll(_placeholder, ' ').trim();
  if (_words(a) < 4) return false;
  if (_lineCount(b.block) >= 2) {
    if (_words(b) < 3) return false;
  }
  // 文本信号（zmt shouldMergeParagraphs）替换原来只看 _starter 的粗判；
  // 句末标点判定也由它做（_zEndsTerminalSentence）。
  return _zShouldMergeText(aText, bText);
}

String joinedText(TranslateItem a, TranslateItem b, int offset) =>
    '${stripMarkup(a.job.source)} {v${offset - 1}} ${shiftPlaceholders(stripMarkup(b.job.source), offset)}';

/// 同页跨栏续句：body 块在栏底被切断、下一块是右栏顶部且续写同一句 → 合并成一个 item（cont）。
/// 目录页（xx）：≥6 个 kind=other 的纯页码块（_tocBlocksOrNull 产物）。
/// 目录页不做续段合并、不做跨页续句：目录条目是独立行，续段文本信号会把不同条目
/// （甚至跨栏）并成一条 → 译文错位（p14_b34+p14_b56、p15_b9+p15_b39、p15_b24+
/// p15_b54 实测；p15_b36 'Nigerian Political Culture' → '人物：古德勒克·乔纳森！■'）。
bool _looksLikeTocPage(List<TranslateBlock> blocks) {
  var n = 0;
  for (final b in blocks) {
    if (b.kind == BlockKind.other &&
        RegExp(r'^\d{1,4}$').hasMatch(b.sourceText.trim())) {
      n++;
    }
  }
  return n >= 6;
}

List<TranslateItem> joinContinuations(List<TranslateItem> items) {
  if (items.isEmpty) return items;
  // 页面文本范围（用于 zmt isTwoColumnWrap 的归一化判断）。
  var minX = double.infinity, maxX = -double.infinity;
  var minY = double.infinity, maxY = -double.infinity;
  for (final it in items) {
    final bb = _box(it.block);
    if (bb.length != 4) continue;
    if (bb[0] < minX) minX = bb[0];
    if (bb[2] > maxX) maxX = bb[2];
    if (bb[1] < minY) minY = bb[1];
    if (bb[3] > maxY) maxY = bb[3];
  }
  final double spanX = maxX - minX > 1 ? maxX - minX : 1;
  final double spanY = maxY - minY > 1 ? maxY - minY : 1;
  final double midX = (minX + maxX) / 2;
  // zmt documentRestructure.isTwoColumnWrap（norm1000 540/460/150）：
  //   前块在左栏（右缘 ≤ 中线+4.5%）、后块在右栏（左缘 ≥ 中线-4.5%），
  //   且前块底部比后块顶部低 >15% 行高（左栏底 → 右栏顶的跨栏绕行）。
  final double tolX = spanX * 0.045;
  bool twoColumnWrap(TranslateBlock A, TranslateBlock B) {
    final a = _box(A), b = _box(B);
    if (a.length != 4 || b.length != 4) return false;
    return a[2] <= midX + tolX &&
        b[0] >= midX - tolX &&
        a[3] > b[1] + spanY * 0.15;
  }

  final out = <TranslateItem>[];
  final used = <int>{};
  for (var i = 0; i < items.length; i++) {
    if (used.contains(i)) continue;
    final a = items[i];
    if (a.cont != null) {
      out.add(a);
      continue;
    }
    var joined = false;
    for (var j = i + 1; j < items.length; j++) {
      if (used.contains(j)) continue;
      final b = items[j];
      final A = a.block, B = b.block;
      final size = _blockSize(A);
      // 中间只隔浮动块（图注/表/脚注/图题，≤6 块）→ zmt skipped.length>0，允许续段
      bool onlyFloatsBetween = j - i - 1 <= 6 && j > i + 1;
      if (onlyFloatsBetween) {
        for (var k = i + 1; k < j; k++) {
          if (used.contains(k)) {
            onlyFloatsBetween = false;
            break;
          }
          if (!_zIsFloating(items[k].block)) {
            onlyFloatsBetween = false;
            break;
          }
        }
      }
      // zmt samePageAllowed = skipped flaps >0 || isTwoColumnWrap。同栏紧邻（j==i+1）不在此列：
      // 那属于解析/块构建阶段的段落合并，绝不能拿文本信号把相邻两个 block 再粘起来
      // （p15 目录条 Patterns of Interaction + An Elite Game 就是这样被粘坏译文的）。
      final bool samePageAllowed = onlyFloatsBetween || twoColumnWrap(A, B);
      final ok =
          A.kind == BlockKind.text &&
          B.kind == BlockKind.text &&
          samePageAllowed &&
          _indentOf(B) <= size * 0.5 &&
          _continues(a, b) &&
          a.job.source.length + b.job.source.length < 6000;
      if (!ok) continue;
      final offset = a.job.formulaCount + 1;
      out.add(
        TranslateItem(
          block: A,
          job: a.job,
          text: joinedText(a, b, offset),
          cont: Continuation(block: B, job: b.job, offset: offset),
        ),
      );
      used.add(j);
      joined = true;
      break;
    }
    if (!joined) out.add(a);
  }
  return out;
}

String _shape(String t) => t.toLowerCase().replaceAll(RegExp(r'[\d\s]+'), '');

/// 跨页续句：上一页最后一个正文段落与下一页顶部第一个正文段落合成一个 item（cont.crossPage=true），
/// 下一页该段从 items 移出、记入 incoming。照 PB linkPages。
void linkPages(PagePlan prev, PagePlan next) {
  if (prev.toc || next.toc) return;
  if (prev.skipped != null || next.skipped != null) return;
  if (next.incoming != null) return;
  if (prev.pageIndex + 1 != next.pageIndex) return;

  bool running(TranslateItem it, PagePlan other, {double? top}) {
    if (_lineCount(it.block) > 2) return false;
    final box = _box(it.block);
    // top = 页面顶部 y（pt，y 向下）。PB: y1 > top-60（y 向上）→ 我们: y0 < top+60
    if (top != null && box[1] < top + 60) return true;
    final sh = _shape(stripMarkup(it.job.source).replaceAll(_placeholder, ''));
    return other.items.any(
      (o) =>
          _lineCount(o.block) <= 2 &&
          _shape(stripMarkup(o.job.source).replaceAll(_placeholder, '')) == sh,
    );
  }

  bool flow(TranslateItem it) =>
      it.block.kind == BlockKind.text || it.block.kind == BlockKind.title;

  var ai = -1;
  for (var i = 0; i < prev.items.length; i++) {
    final it = prev.items[i];
    if (flow(it) && !running(it, next)) ai = i;
  }
  if (ai < 0) return;
  final a = prev.items[ai];
  if (a.cont != null || a.block.kind != BlockKind.text) return;

  bool label(TranslateItem it) =>
      _lineCount(it.block) == 1 &&
      !_sentenceEnd.hasMatch(
        stripMarkup(it.job.source).replaceAll(_placeholder, '').trim(),
      );

  var bi = -1;
  for (var i = 0; i < next.items.length; i++) {
    final it = next.items[i];
    if (flow(it) && !running(it, prev, top: next.top) && !label(it)) {
      bi = i;
      break;
    }
  }
  if (bi < 0) return;
  final b = next.items[bi];
  if (b.cont != null || b.block.kind != BlockKind.text || !_continues(a, b))
    return;
  for (var k = 0; k < bi; k++) {
    final it = next.items[k];
    if (flow(it) &&
        it.block.kind == BlockKind.title &&
        !running(it, prev, top: next.top)) {
      return;
    }
  }
  // PB :647-654 —— 方程屏障：A 之后紧邻的块、或 B 之前紧邻的块若是公式（PB kind='equation'），
  // 该方程属于这句话，不能把两侧文字并成一个 item（会把方程位置挪错）。
  bool isEq(TranslateBlock k) => k.kind == BlockKind.formula;
  bool eqBetween(PagePlan plan, double lo, double hi) {
    final entries = <(int, TranslateBlock)>[];
    for (final it in plan.items) {
      final o = plan.orderOf[it.block.id];
      if (o != null && o > lo && o < hi) entries.add((o, it.block));
    }
    for (final k in plan.kept) {
      final o = plan.orderOf[k.id];
      if (o != null && o > lo && o < hi) entries.add((o, k));
    }
    if (entries.isEmpty) return false;
    entries.sort((x, y) => x.$1.compareTo(y.$1));
    return plan == prev ? isEq(entries.first.$2) : isEq(entries.last.$2);
  }

  final oa = prev.orderOf[a.block.id];
  final ob = next.orderOf[b.block.id];
  if (oa != null && eqBetween(prev, oa.toDouble(), double.infinity)) return;
  if (ob != null && eqBetween(next, double.negativeInfinity, ob.toDouble()))
    return;

  final aSrc = stripMarkup(a.job.source).replaceAll(_placeholder, '').trim();
  if (_sentenceEnd.hasMatch(aSrc)) return;
  final sizeA = _blockSize(a.block), sizeB = _blockSize(b.block);
  if (_indentOf(b.block) > sizeB * 0.5) return;
  if ((sizeA - sizeB).abs() > sizeA * 0.1) return;
  if (a.job.source.length + b.job.source.length > 6000) return;
  final offset = a.job.formulaCount + 1;
  prev.items[ai] = TranslateItem(
    block: a.block,
    job: a.job,
    text: joinedText(a, b, offset),
    cont: Continuation(
      block: b.block,
      job: b.job,
      offset: offset,
      crossPage: true,
    ),
  );
  next.items.removeAt(bi);
  next.incoming = Incoming(
    fromPage: prev.pageIndex,
    owner: a.block.id,
    block: b.block,
    job: b.job,
  );
}

/// 为 page 补齐与前/后页的跨页续句链接（PB linkPages 的调用时机：双方都还没开始翻译才链）。
/// 从中间页开始时也要能建 page-1 -> page 的 incoming（否则绕回 page-1 时 page 已有 raw 永远链不上）。
void linkAroundPage(
  Map<int, PagePlan> plans,
  Map<int, List<String>> raw,
  int page,
) {
  final PagePlan? plan = plans[page];
  if (plan == null || raw[page] != null) return;
  final PagePlan? prev = plans[page - 1];
  if (prev != null && raw[page - 1] == null) linkPages(prev, plan);
  final PagePlan? next = plans[page + 1];
  if (next != null && raw[page + 1] == null) linkPages(plan, next);
}

/// prev.items 里承载 next 的 incoming 段的 item 下标（-1 = 无）。
int incomingOwner(PagePlan prev, PagePlan next) {
  final inc = next.incoming;
  if (inc == null || inc.fromPage != prev.pageIndex) return -1;
  return prev.items.indexWhere(
    (it) =>
        it.block.id == inc.owner &&
        it.cont != null &&
        it.cont!.crossPage &&
        it.cont!.block.id == inc.block.id,
  );
}

/// 下一页 incoming 段应显示的译文（从上一页已校验的整段译文里切出来）。
String? incomingTranslation(
  PagePlan prev,
  List<String> prevRaw,
  PagePlan next, {
  String? targetLang,
}) {
  final inc = next.incoming;
  if (inc == null || inc.fromPage != prev.pageIndex) return null;
  final k = incomingOwner(prev, next);
  if (k < 0 || k >= prevRaw.length) return null;
  final item = prev.items[k];
  final t = prevRaw[k];
  if (item.cont == null || t.isEmpty) return null;
  final check = checkItem(item, t, targetLang: targetLang, lenient: true);
  if (!check.ok) return null;
  final parts = splitJoined(item, check.text);
  return parts.$2.isEmpty ? null : parts.$2;
}

/// 把合并条目的译文按断栏标记 {v(offset-1)} 切回两段；标记不可信（缺失/份额失衡/占位符越界）时
/// 按原文长度比例切，且不把占位符切错边。照 PB splitJoined。
(String, String) splitJoined(TranslateItem item, String text) {
  final cont = item.cont!;
  final srcA = stripMarkup(item.job.source).length;
  final srcB = stripMarkup(cont.job.source).length;
  final ratio = srcA / math.max(1, srcA + srcB);
  final marker = RegExp('(\\s*)\\{v${cont.offset - 1}\\}(\\s*)');
  final m = marker.firstMatch(text);
  final at = m?.start ?? -1;
  bool cjkAt(int i) =>
      i >= 0 && i < text.length && _isCjkRune(text.runes.elementAt(i));
  final spaced =
      m != null &&
      ((m[1] ?? '').isNotEmpty || (m[2] ?? '').isNotEmpty) &&
      !cjkAt(m.start - 1) &&
      !cjkAt(m.end);
  final plain = m != null
      ? text.substring(0, m.start) + (spaced ? ' ' : '') + text.substring(m.end)
      : text;
  final len = stripMarkup(plain).length;
  bool fair(int cut) {
    final share =
        stripMarkup(plain.substring(0, cut)).length / math.max(1, len);
    return share > ratio * 0.6 && share < ratio + (1 - ratio) * 0.4;
  }

  bool sidesOk(int cut) {
    for (final pm in _placeholder.allMatches(plain)) {
      final n = int.parse(pm[1]!);
      if (pm.start < cut) {
        if (!(n < cont.offset - 1)) return false;
      } else {
        if (!(n >= cont.offset)) return false;
      }
    }
    return true;
  }

  var cut = at;
  if (at < 0 || !fair(at) || !sidesOk(at)) {
    final ph = _placeholder.allMatches(plain).toList();
    var lo = 0;
    for (final pm in ph) {
      if (int.parse(pm[1]!) < cont.offset) lo = math.max(lo, pm.end);
    }
    var hi = plain.length;
    for (final pm in ph) {
      if (int.parse(pm[1]!) >= cont.offset) hi = math.min(hi, pm.start);
    }
    final target = math.min(hi, math.max(lo, (plain.length * ratio).round()));
    final unsafe = <int>{};
    var depth = 0;
    for (var i = 0; i < plain.length; i++) {
      if (depth > 0) unsafe.add(i);
      final ch = plain[i];
      if ('(（[【'.contains(ch)) depth++;
      if (')）]】'.contains(ch)) depth = math.max(0, depth - 1);
    }
    for (final pm in _placeholder.allMatches(plain)) {
      for (var i = pm.start + 1; i < pm.end; i++) {
        unsafe.add(i);
      }
    }
    for (var i = 1; i < plain.length; i++) {
      final a = plain.codeUnitAt(i - 1), b = plain.codeUnitAt(i);
      bool wordRune(int c) => _isLatinRune(c) || (c >= 0x30 && c <= 0x39);
      if (wordRune(a) && wordRune(b)) unsafe.add(i);
    }
    final window = math.max(4, (plain.length * 0.12).round());
    var best = -1;
    num bestScore = double.infinity;
    final from = math.max(lo, target - window);
    final to = math.min(hi, target + window);
    for (var i = from; i <= to; i++) {
      if (unsafe.contains(i)) continue;
      final prevCh = i > 0 ? plain[i - 1] : '';
      final num score =
          (i - target).abs() - ('，。；、：,;'.contains(prevCh) ? window : 0);
      if (score < bestScore) {
        best = i;
        bestScore = score;
      }
    }
    cut = best < 0 ? target : best;
  }
  return (plain.substring(0, cut).trim(), plain.substring(cut).trim());
}

/// 排版/绘制要画的两段（有 cont 时按校验后的译文切开）。照 PB displayParts。
List<(String, String)> displayParts(
  TranslateItem item,
  String translation, {
  String? targetLang,
}) {
  final cont = item.cont;
  if (cont == null) return <(String, String)>[(item.block.id, translation)];
  final check = checkItem(
    item,
    translation,
    targetLang: targetLang,
    lenient: true,
  );
  final parts = splitJoined(item, check.ok ? check.text : translation);
  return <(String, String)>[
    (item.block.id, parts.$1),
    (cont.block.id, parts.$2),
  ];
}

// ---------------------------------------------------------------- 重试

String retryHint(String? status, String source, [int count = 0]) {
  final fragment = !_sentenceEnd.hasMatch(
    source.replaceAll(RegExp(r'</?s\d+>|\{v\d+\}'), '').trim(),
  );
  final why = switch (status) {
    'short' =>
      'A previous translation of this text left part of it out: translate every clause, from the first word to the last.',
    'numbers' =>
      'A previous translation of this text dropped numbers: keep every number, percentage and reference of the original.',
    'placeholder' =>
      count > 0
          ? 'A previous translation of this text lost, repeated or invented {vN} placeholders: it has exactly ${count == 1 ? '{v0}' : '{v0} … {v${count - 1}}'}, keep each once.'
          : 'A previous translation of this text invented {vN} placeholders: this text has none, so the translation must not contain any.',
    'tags' =>
      'A previous translation of this text broke the <sN> tags: keep each pair around the matching text.',
    'traditional' =>
      'A previous translation used traditional Chinese characters. Target language is Simplified Chinese (mainland standard): use simplified characters only, never traditional forms (e.g. 层 not 層, 国 not 國, 学 not 學).',
    _ =>
      'A previous translation of this text was empty or unusable: translate the whole text.',
  };
  return fragment
      ? '${why} The source is a sentence fragment; translate only what is there.'
      : why;
}

/// 对校验不合格（且 status != identical）的条目重译一次；成功则写回 raw。返回被修复的下标。
Future<List<int>> repairTranslations(
  PagePlan plan,
  List<String> raw,
  Future<String?> Function(TranslateItem item, CheckResult check, String hint)
  retranslate, {
  String? targetLang,
  List<int>? only,
}) async {
  final repaired = <int>[];
  for (var k = 0; k < plan.items.length; k++) {
    if (k >= raw.length) continue;
    if (only != null && !only.contains(k)) continue;
    final item = plan.items[k];
    final r = checkItem(item, raw[k], targetLang: targetLang);
    if (r.ok) continue;
    if (r.status == 'identical' && identicalTranslationAcceptable(item.text)) {
      continue;
    }
    final hint = retryHint(r.status, item.text, itemFormulaCount(item));
    final t = await retranslate(item, r, hint);
    if (t == null) continue;
    final r2 = checkItem(item, t, targetLang: targetLang);
    if (!r2.ok) continue;
    raw[k] = r2.text;
    repaired.add(k);
  }
  return repaired;
}

// ---------------------------------------------------------------- 计划

/// 可翻译的块类型（对应 PB TRANSLATED_KINDS）。
const Set<BlockKind> _translatedKinds = <BlockKind>{
  BlockKind.title,
  BlockKind.text,
  BlockKind.caption,
  BlockKind.footnote,
  BlockKind.aside,
};

/// buildJob：当前 span 模型无公式/样式信息 → formulas 为空、不产出 <sN>。返回 TranslateJob 或跳过原因。
Object buildJob(TranslateBlock block, {bool keepStyle = true}) {
  final raw = block.sourceText;
  final src = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (src.isEmpty) return 'no text';
  // PB :380-381 —— 少于 2 个字母（Unicode \p{L}）的块（纯数字/符号/全宽数字）不送译。
  // 用 Unicode 字母属性计数：全宽数字/标点不算字母；阿拉伯/希伯来/希腊等字母能正常算。
  final letters = RegExp(
    r'\p{L}',
    unicode: true,
  ).allMatches(stripMarkup(src).replaceAll(_placeholder, '')).length;
  if (letters < 2) return 'no words';
  // 富文本（照 PaperBridge buildJob）：字符级样式段 → 匿名 <sN> 样式标签随文本送译，
  // 样式表（颜色/粗体/斜体）按序放 styles。默认样式（近黑且非粗斜）不包标签。
  var tagged = src;
  final List<int> styles = <int>[];
  final runs = block.styleRuns;
  if (keepStyle &&
      runs != null &&
      runs.isNotEmpty &&
      raw.length == src.length) {
    final List<List<int>> sorted = List<List<int>>.of(runs)
      ..sort((x, y) => x[0].compareTo(y[0]));
    final Map<int, int> idxOf = <int, int>{};
    final StringBuffer b = StringBuffer();
    var cursor = 0;
    for (final r in sorted) {
      final int st = r[0].clamp(0, src.length);
      final int en = r[1].clamp(0, src.length);
      if (en <= st) continue;
      var a = st;
      var b2 = en;
      while (a < b2 && src[a].trim().isEmpty) a++;
      while (b2 > a && src[b2 - 1].trim().isEmpty) b2--;
      if (b2 <= a) continue;
      // 手工/旧数据里样式段可能重叠：起点不许回退到 cursor 之前（否则 substring 抛错）。
      if (a < cursor) a = cursor;
      if (b2 <= a) continue;
      final int packed = r[2];
      int si = idxOf[packed] ?? -1;
      if (si < 0) {
        si = styles.length;
        styles.add(packed);
        idxOf[packed] = si;
      }
      b.write(src.substring(cursor, a));
      b.write('<s' + si.toString() + '>');
      b.write(src.substring(a, b2));
      b.write('</s' + si.toString() + '>');
      cursor = b2;
    }
    b.write(src.substring(cursor));
    tagged = b.toString();
  }
  return TranslateJob(
    source: tagged,
    formulas: const <String>[],
    size: _blockSize(block),
    styles: styles,
  );
}

/// 从已分析的块生成页面计划（对应 PB planPage 的后半段：建 items / kept、joinContinuations）。
/// 参考文献标题（zmt：findRealReferencesStart 的简化版）：短标题、整行就是它。
bool looksLikeReferenceHeading(TranslateBlock b) {
  if (b.kind != BlockKind.title && b.kind != BlockKind.text) return false;
  final String t = b.sourceText.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (t.isEmpty || t.length > 40) return false;
  return RegExp(
    r'^(?:\d+\s*\.?\s*)?(?:references|bibliography|works\s+cited|literature\s+cited|cited\s+literature|references\s+and\s+notes|注释与参考文献|参考文献|引用文献)\s*[:：]?$',
    caseSensitive: false,
  ).hasMatch(t);
}

/// 封面 / 下载声明页（zmt coverPage.ts 规则的子集）：整页跳过不译、不涂白。
/// 命中 2 条以上，或（命中 1 条且整页块数 ≤6）→ 判为封面页。
bool looksLikeCoverPage(List<TranslateBlock> blocks) {
  final String all = blocks.map((b) => b.sourceText).join('\n');
  if (all.trim().isEmpty) return false;
  final String low = all.toLowerCase();
  final List<RegExp> rules = <RegExp>[
    RegExp(r'iop\s*science'),
    RegExp(r'researchgate'),
    RegExp(r'jstor'),
    RegExp(r'taylor\s*&\s*francis|taylor and francis'),
    RegExp(r'open archive|inria|cnrs'),
    RegExp(r'this content downloaded from'),
    RegExp(r'terms and conditions of use|terms of use'),
    RegExp(r'see discussions, stats, and author profiles'),
    RegExp(r'to cite this article'),
    RegExp(r'downloaded from https?://'),
    RegExp(r'creative commons'),
    RegExp(r'accepted manuscript'),
    RegExp(r'published by .*all rights reserved|©\s*\d{4}.*published by'),
    RegExp(
      r'available online at|sciencedirect|springerlink|wiley online library',
    ),
    RegExp(r'preprint\b.*(?:arxiv|ssrn|doi)'),
    RegExp(r'\bdoi\b\s*[:：]?\s*10\.\d{4,}'),
  ];
  var hits = 0;
  for (final RegExp r in rules) {
    if (r.hasMatch(low)) hits++;
  }
  return hits >= 2 || (hits >= 1 && blocks.length <= 6);
}

PagePlan planBlocks({
  required int pageIndex,
  required List<TranslateBlock> blocks,
  double? top,
  bool keepStyle = true,
}) {
  final items = <TranslateItem>[];
  final kept = <TranslateBlock>[];
  final orderOf = <String, int>{
    for (var i = 0; i < blocks.length; i++) blocks[i].id: i,
  };
  for (final block in blocks) {
    // 以 PB TRANSLATED_KINDS 为准（含 footnote）；不用 BlockKind.translatable（旧枚举把 footnote 排除）。
    if (!_translatedKinds.contains(block.kind)) {
      kept.add(block);
      continue;
    }
    final job = buildJob(block, keepStyle: keepStyle);
    if (job is! TranslateJob) {
      kept.add(block);
      continue;
    }
    items.add(TranslateItem(block: block, job: job, text: job.source));
  }
  final bool toc = _looksLikeTocPage(blocks);
  final joined = toc ? items : joinContinuations(items);
  String? skipped;
  if (joined.isEmpty &&
      blocks.any(
        (b) => b.kind != BlockKind.other && b.sourceText.trim().isNotEmpty,
      )) {
    skipped = '这一页没有可翻译的文本';
  }
  return PagePlan(
    pageIndex: pageIndex,
    items: joined,
    kept: kept,
    skipped: skipped,
    top: top,
    toc: toc,
    orderOf: orderOf,
  );
}
