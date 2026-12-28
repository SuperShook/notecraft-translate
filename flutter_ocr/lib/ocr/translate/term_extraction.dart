// ocr/translate/term_extraction.dart
// 术语预扫 + 术语审定（抄 retain-pdf 的 prompts/term_prescan_system.txt 与
// term_review_system.txt；流程顺序也一致：翻译之前先定术语）。
//
// 1) prescan：模型从原文片段抽候选术语（两条来源：专有名词 / 领域名词短语）+ 初步译法
// 2) 本地补证据：出现次数、首次出现的上下文片段；原文里没逐字出现的丢掉
// 3) review：模型逐条审定 category（technical/person/organization/publication/common）、
//    规范译法、是否首次出现括注原文
// 4) 只有 technical 进入锁定术语表（其余类别不改译法）
library;

import 'dart:convert';

/// 预扫出来的候选术语。
class TermCandidate {
  TermCandidate({
    required this.source,
    required String target,
    required this.kind,
    this.frequency = 0,
    this.context = '',
  }) : target = target;

  final String source;
  String target;

  /// 预扫粗分类：proper_noun / domain_term。
  final String kind;

  int frequency;
  String context;

  Map<String, Object?> toJson() => <String, Object?>{
        'source': source,
        'target': target,
        'kind': kind,
        'frequency': frequency,
        'context': context,
      };
}

/// 审定后的术语。
class ReviewedTerm {
  const ReviewedTerm({
    required this.source,
    required this.target,
    required this.category,
    required this.annotate,
    this.frequency = 0,
  });

  final String source;
  final String target;

  /// technical / person / organization / publication / common。
  final String category;

  /// 首次出现时是否括注原文。
  final bool annotate;

  final int frequency;

  bool get isTechnical => category == 'technical';

  Map<String, Object?> toJson() => <String, Object?>{
        'source': source,
        'target': target,
        'category': category,
        'annotate': annotate,
        'frequency': frequency,
      };
}

const Set<String> kTermCategories = <String>{
  'technical',
  'person',
  'organization',
  'publication',
  'common',
};

String? _extractJsonObject(String raw) {
  var s = raw.trim();
  if (s.contains('\`\`\`')) {
    final i = s.indexOf('\`\`\`');
    final j = s.indexOf('\`\`\`', i + 3);
    if (j > i) {
      s = s.substring(i + 3, j).trim();
      if (s.startsWith('json')) s = s.substring(4).trim();
    }
  }
  final a = s.indexOf('{');
  final z = s.lastIndexOf('}');
  if (a < 0 || z <= a) return null;
  return s.substring(a, z + 1);
}

/// 预扫的系统提示词（retain-pdf term_prescan_system.txt 的翻译，占位符换成本项目的语言）。
String buildTermPrescanSystemPrompt({
  required String targetLanguage,
  Map<String, String> lockedTerms = const <String, String>{},
}) {
  final b = StringBuffer()
    ..writeln('你是学术图书翻译项目的术语编辑。任务是在正式翻译之前，从原文片段里抽出需要全书统一译法的术语，并给出 ' + targetLanguage + ' 译法。')
    ..writeln()
    ..writeln('只抽两类：')
    ..writeln('- 专有名词：人名、机构名、地名、学派、命名的定理/定律/方程/效应/方法/算法、软件、数据集、仪器型号等。')
    ..writeln('- 领域名词短语：本学科的专业概念，通常是 1–5 个词的名词短语，例如 "harmonic oscillator"、"convolutional neural network"。')
    ..writeln()
    ..writeln('一律不抽：')
    ..writeln('- 数学符号、变量、公式片段、上下标、单个字母、希腊字母、数字、单位、编号（例如 x、x_i、\\alpha、f(x)、Eq. 5、Figure 3.2）。原文里的 [math] 是被移除的公式，忽略它。')
    ..writeln('- 泛学术词和日常词：method、result、analysis、approach、example、problem、model、system、data、paper、chapter、section 之类。')
    ..writeln('- 整句或从句；以及原文里没有逐字出现的词。')
    ..writeln()
    ..writeln('译法要求：')
    ..writeln('- 采用该学科通行的规范译名（优先全国科学技术名词审定委员会公布的名词）。')
    ..writeln('- 软件名、代码、变量名、数据集名、编程语言名保持原文，target 填原文本身。')
    ..writeln('- 外国人名用通行译名，名与姓之间用间隔号「·」；没有通行译名时 target 填原文。');
  if (lockedTerms.isNotEmpty) {
    b..writeln('- locked_terms 里给出的是已锁定术语，必须原样沿用其译法，不要另起译名，也不必重复返回。')
     ..writeln()
     ..writeln('locked_terms（已锁定，源 => 译）：')
     ..writeln(lockedTerms.entries.map((e) => '  ' + e.key + ' => ' + e.value).join('\n'));
  }
  b
    ..writeln()
    ..writeln('只返回严格 JSON：{"terms": [{"source": "原文中逐字出现的术语", "target": "译法", "kind": "proper_noun 或 domain_term"}]}。没有可抽的术语时返回 {"terms": []}。不要输出 markdown、代码块或解释。');
  return b.toString();
}

/// 预扫的用户提示词：从 segments 里的原文片段抽取术语。
String buildTermPrescanUserPrompt(List<String> segments) {
  final b = StringBuffer()
    ..writeln('从 segments 里的原文片段抽取术语。source 必须与原文逐字一致，大小写按原文首次出现的形式。每个术语只返回一次。')
    ..writeln(jsonEncode(<String, Object?>{'segments': segments}));
  return b.toString();
}

/// 解析预扫响应。
List<TermCandidate> parseTermPrescanResponse(String raw) {
  final j = _extractJsonObject(raw);
  if (j == null) return const <TermCandidate>[];
  try {
    final m = jsonDecode(j);
    if (m is! Map || m['terms'] is! List) return const <TermCandidate>[];
    final seen = <String>{};
    final out = <TermCandidate>[];
    for (final e in (m['terms'] as List)) {
      if (e is! Map) continue;
      final src = (e['source'] ?? '').toString().trim();
      if (src.isEmpty) continue;
      final key = src.toLowerCase();
      if (!seen.add(key)) continue;
      final rawTarget = (e['target'] ?? src).toString().trim();
      out.add(TermCandidate(
        source: src,
        target: rawTarget.isEmpty ? src : rawTarget,
        kind: (e['kind'] ?? 'domain_term').toString(),
      ));
    }
    return out;
  } catch (_) {
    return const <TermCandidate>[];
  }
}

/// 本地补证据：出现次数、首次出现上下文；原文里没逐字出现的丢掉。
List<TermCandidate> attachTermEvidence(
  List<TermCandidate> candidates,
  List<String> segments,
) {
  final text = segments.join('\n');
  final lower = text.toLowerCase();
  final out = <TermCandidate>[];
  for (final c in candidates) {
    final needle = c.source.toLowerCase();
    var freq = 0;
    var idx = 0;
    while (needle.isNotEmpty) {
      final i = lower.indexOf(needle, idx);
      if (i < 0) break;
      freq += 1;
      idx = i + needle.length;
    }
    if (freq == 0) continue;
    final first = lower.indexOf(needle);
    final a = first < 30 ? 0 : first - 30;
    final b = first + needle.length + 30 > text.length
        ? text.length
        : first + needle.length + 30;
    c.frequency = freq;
    c.context = text.substring(a, b);
    out.add(c);
  }
  return out;
}

/// 术语审定的系统提示词（retain-pdf term_review_system.txt）。
String buildTermReviewSystemPrompt({required String targetLanguage}) {
  return '你是学术图书翻译项目的术语专员。预扫已经从原文里抽出一批候选术语和初步译法，你要逐条审定：它属于哪一类、要不要全书锁定译法、首次出现时要不要在译文里括注原文。\n'
      '\n'
      '每条候选有：source（原文）、target（预扫给的译法）、kind（预扫的粗分类）、frequency（全书出现次数）、context（首次出现处的原文片段）。\n'
      '\n'
      '分类（category）只能是下面五种之一：\n'
      '- technical：本学科的专业术语或命名的定理、方法、方程、效应、算法，例如 "harmonic oscillator"、"virial theorem"、"Hartree–Fock method"。\n'
      '- person：人名（包括只出现在参考文献、致谢、作者列表里的人名）。\n'
      '- organization：机构、大学、出版社、公司、实验室。\n'
      '- publication：期刊名、书名、论文题目、会议名及其缩写，例如 "J. Chem. Phys."、"Electron Distributions and the Chemical Bond"。\n'
      '- common：不需要统一的普通词或泛学术词，例如 "result"、"approach"、"energy level diagram" 这类读者一看就懂、不会译歧的说法也算 common。\n'
      '\n'
      '判断依据是 context：同一个词出现在参考文献条目里通常是 person 或 publication。章节标题、小节标题里的短语按它的含义归类（"Dipole Moments"、"Molecular Quantum Mechanics" 作标题时是 technical），不要因为首字母大写就判成 publication；只有明确是在引用某本书、某种期刊、某篇论文时才是 publication。拿不准是 technical 还是 common 时，看它在本学科里是否有固定译名、不统一是否会造成误解。\n'
      '\n'
      'target：\n'
      '- technical：给本学科通行的规范译名（优先全国科学技术名词审定委员会公布的名词）。预扫译法正确就原样返回；不正确就改正。\n'
      '- person / organization / publication：原样返回 source（这几类不锁定中文译法）。\n'
      '- common：原样返回预扫译法。\n'
      '\n'
      'annotate（首次出现时是否在译文里括注原文，如「位力定理（virial theorem）」）：\n'
      '- 只有 technical 才可能为 true：读者不熟悉、或中文译名不唯一、或原文缩写后文会用到的专业术语，填 true；基础概念（如 "wave function"、"energy"、"quantum mechanics"）填 false。\n'
      '- 其余类别一律 false。\n'
      '\n'
      '每条候选都要返回，source 必须与输入逐字一致。只返回严格 JSON：\n'
      '{"terms": [{"source": "...", "category": "technical", "target": "...", "annotate": true}]}\n'
      '不要输出 markdown、代码块或解释。';
}

/// 审定用用户提示词。
String buildTermReviewUserPrompt(List<TermCandidate> candidates) {
  final items = <Map<String, Object?>>[
    for (final c in candidates)
      <String, Object?>{
        'source': c.source,
        'target': c.target,
        'kind': c.kind,
        'frequency': c.frequency,
        'context': c.context,
      },
  ];
  return jsonEncode(<String, Object?>{'candidates': items});
}

/// 解析审定响应。
List<ReviewedTerm> parseTermReviewResponse(String raw, {List<TermCandidate>? candidates}) {
  final j = _extractJsonObject(raw);
  if (j == null) return const <ReviewedTerm>[];
  try {
    final m = jsonDecode(j);
    if (m is! Map || m['terms'] is! List) return const <ReviewedTerm>[];
    final freqBySource = <String, int>{};
    if (candidates != null) {
      for (final c in candidates) {
        freqBySource[c.source.toLowerCase()] = c.frequency;
      }
    }
    final out = <ReviewedTerm>[];
    for (final e in (m['terms'] as List)) {
      if (e is! Map) continue;
      final src = (e['source'] ?? '').toString().trim();
      if (src.isEmpty) continue;
      final cat = (e['category'] ?? 'common').toString();
      if (!kTermCategories.contains(cat)) continue;
      final target = (e['target'] ?? src).toString().trim();
      out.add(ReviewedTerm(
        source: src,
        target: target.isEmpty ? src : target,
        category: cat,
        annotate: e['annotate'] == true && cat == 'technical',
        frequency: freqBySource[src.toLowerCase()] ?? 0,
      ));
    }
    return out;
  } catch (_) {
    return const <ReviewedTerm>[];
  }
}

/// 只有 technical 进锁定术语表（person / organization / publication / common 不改译法）。
Map<String, String> lockedGlossaryFromReviewed(List<ReviewedTerm> terms) {
  final out = <String, String>{};
  for (final t in terms) {
    if (t.isTechnical && t.source.trim().isNotEmpty && t.target.trim().isNotEmpty) {
      out[t.source] = t.target;
    }
  }
  return out;
}

/// 完整两步：预扫 -> 补证据 -> 审定。chat(system, user) 返回模型原始文本。
Future<List<ReviewedTerm>> prescanAndReviewTerms({
  required Future<String> Function(String system, String user) chat,
  required List<String> segments,
  required String targetLanguage,
  Map<String, String> lockedTerms = const <String, String>{},
}) async {
  final prescanRaw = await chat(
    buildTermPrescanSystemPrompt(
      targetLanguage: targetLanguage,
      lockedTerms: lockedTerms,
    ),
    buildTermPrescanUserPrompt(segments),
  );
  var candidates = parseTermPrescanResponse(prescanRaw);
  candidates = attachTermEvidence(candidates, segments);
  if (candidates.isEmpty) return const <ReviewedTerm>[];
  final reviewRaw = await chat(
    buildTermReviewSystemPrompt(targetLanguage: targetLanguage),
    buildTermReviewUserPrompt(candidates),
  );
  return parseTermReviewResponse(reviewRaw, candidates: candidates);
}
