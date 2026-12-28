// ocr/translate/refine_review.dart
// 审校 + 定点修订（抄 retain-pdf 的 refine_review_system.txt 与 refine_fix_system.txt）。
//
// 1) review：只看六类准确性错误（mistranslation / omission / addition / untranslated /
//    number_unit / terminology），每个 finding 带 target_span / source_span / severity / suggestion；
// 2) fix：模型给出「最小编辑操作」（replace / insert_after），由程序逐条执行；
//    执行前校验：片段在译文里逐字存在且唯一、占位符不被改动、长度不超上限。
library;

import 'dart:convert';

/// 送审的一块。
class ReviewInput {
  const ReviewInput({
    required this.itemId,
    this.page = 0,
    required this.source,
    required this.translation,
    this.contextBefore,
    this.contextAfter,
    this.lockedTerms = const <String, String>{},
    this.qaFlags = const <String>[],
  });

  final String itemId;
  final int page;
  final String source;
  final String translation;
  final String? contextBefore;
  final String? contextAfter;
  final Map<String, String> lockedTerms;
  final List<String> qaFlags;

  Map<String, Object?> toJson() => <String, Object?>{
        'item_id': itemId,
        'page': page,
        'source': source,
        'translation': translation,
        'context_before': contextBefore ?? '',
        'context_after': contextAfter ?? '',
        'locked_terms': lockedTerms,
        'qa_flags': qaFlags,
      };
}

/// 一条审校发现。
class ReviewFinding {
  const ReviewFinding({
    required this.itemId,
    required this.category,
    required this.severity,
    required this.targetSpan,
    required this.sourceSpan,
    required this.explanation,
    this.suggestion = '',
  });

  final String itemId;
  final String category;
  final String severity;
  final String targetSpan;
  final String sourceSpan;
  final String explanation;
  final String suggestion;

  Map<String, Object?> toJson() => <String, Object?>{
        'item_id': itemId,
        'category': category,
        'severity': severity,
        'target_span': targetSpan,
        'source_span': sourceSpan,
        'explanation': explanation,
        'suggestion': suggestion,
      };
}

const Set<String> kFindingCategories = <String>{
  'mistranslation',
  'omission',
  'addition',
  'untranslated',
  'number_unit',
  'terminology',
};

const Set<String> kFindingSeverities = <String>{'critical', 'major', 'minor'};

String? _jsonObj(String raw) {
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

/// 审校系统提示词（retain-pdf refine_review_system.txt）。
String buildRefineReviewSystemPrompt() {
  return '你是科技出版物的译文审校员，只负责**定位准确性错误**，不打分、不润色、不改写。\n'
      '\n'
      '你会收到一批已经翻译好的文本块（JSON），每块有：item_id、page、source（原文）、translation（现有译文）、\n'
      'context_before / context_after（前后块的译文，仅供理解，不审）、locked_terms（本书锁定术语：原文 -> 规定译法）、\n'
      'qa_flags（确定性检查已经发现的问题，可作线索，不必重复报告）。另附 style_notes（风格要点，仅供理解语境）。\n'
      '\n'
      '只看这六类准确性问题：\n'
      '- mistranslation：意思译错、逻辑方向反了、指代或引用编号错误；\n'
      '- omission：原文有、译文漏了的内容（漏词、漏短语、漏整句）；\n'
      '- addition：译文凭空加了原文没有的内容；\n'
      '- untranslated：本该翻译的原文英文被原样留在译文里；\n'
      '- number_unit：数字、单位、符号、数量级、正负号与原文不一致；\n'
      '- terminology：**只在**违反 locked_terms 的规定译法时报；没有锁定的术语一律不报。\n'
      '\n'
      '不要报：风格、流畅度、语序、标点、用词偏好、欧化句式、可以更好但没有错的译法。\n'
      '\n'
      '硬规则：\n'
      '1. 占位符和公式不算漏译：<f1-abc/>、<t2-xyz/>、[[FORMULA_3]]、@@P1@@、\$…\$ 里的内容在译文里原样出现即可，不要求翻译，也不要把它们当成错误。\n'
      '2. 绝大多数块没有错。没有错误时返回空列表 {"findings": []}，这是完全正常、也是最常见的回答。拿不准就不报。\n'
      '3. target_span 必须是 translation 里**逐字存在**的一段（复制粘贴，不改一个字符、不加省略号），尽量短但能唯一定位；\n'
      '   漏译时 target_span 填漏掉内容**紧挨着的前面那段译文**；不要包含占位符或公式。\n'
      '4. source_span 是原文里对应的那段（漏译时就是被漏掉的原文）。\n'
      '5. severity：critical = 改变数值、结论或逻辑方向，或漏了整句；major = 意思偏差、违反锁定术语、指代或引用编号错误；minor = 其余轻微的准确性问题。\n'
      '6. explanation 用中文一句话说明错在哪；suggestion 给出建议的正确译法片段（只给片段，不要重写整段）。\n'
      '\n'
      '只输出 JSON 对象，格式：\n'
      '{"findings": [{"item_id": "...", "category": "...", "severity": "critical|major|minor", "target_span": "...", "source_span": "...", "explanation": "...", "suggestion": "..."}]}\n'
      '只列出有错的条目，没有错的块不要出现在 findings 里。\n'
      '\n'
      '示例一（无错）：\n'
      '输入块：{"item_id": "p001-b002", "source": "The energy of the system is conserved.", "translation": "系统的能量守恒。"}\n'
      '输出：{"findings": []}\n'
      '\n'
      '示例二（漏译整句）：\n'
      '输入块：{"item_id": "p003-b004", "source": "The wave function must be finite. It must also be single-valued.", "translation": "波函数必须是有限的。"}\n'
      '输出：{"findings": [{"item_id": "p003-b004", "category": "omission", "severity": "critical", "target_span": "波函数必须是有限的。", "source_span": "It must also be single-valued.", "explanation": "漏译第二句「波函数还必须是单值的」。", "suggestion": "它还必须是单值的。"}]}\n'
      '\n'
      '示例三（数字错）：\n'
      '输入块：{"item_id": "p007-b001", "source": "The bond length is 1.21 Å at 298 K.", "translation": "在 289 K 时键长为 1.21 Å。"}\n'
      '输出：{"findings": [{"item_id": "p007-b001", "category": "number_unit", "severity": "critical", "target_span": "289 K", "source_span": "298 K", "explanation": "温度 298 K 被写成了 289 K。", "suggestion": "298 K"}]}';
}

/// 审校用户提示词。
String buildRefineReviewUserPrompt(List<ReviewInput> items, {String styleNotes = ''}) {
  return jsonEncode(<String, Object?>{
    'items': <Object?>[for (final it in items) it.toJson()],
    'style_notes': styleNotes,
  });
}

/// 解析审校响应。非法 category/severity 丢弃。
List<ReviewFinding> parseReviewFindings(String raw) {
  final j = _jsonObj(raw);
  if (j == null) return const <ReviewFinding>[];
  try {
    final m = jsonDecode(j);
    if (m is! Map || m['findings'] is! List) return const <ReviewFinding>[];
    final out = <ReviewFinding>[];
    for (final e in (m['findings'] as List)) {
      if (e is! Map) continue;
      final id = (e['item_id'] ?? '').toString();
      final cat = (e['category'] ?? '').toString();
      final sev = (e['severity'] ?? 'major').toString();
      if (id.isEmpty || !kFindingCategories.contains(cat)) continue;
      if (!kFindingSeverities.contains(sev)) continue;
      final ts = (e['target_span'] ?? '').toString();
      if (ts.isEmpty) continue;
      out.add(ReviewFinding(
        itemId: id,
        category: cat,
        severity: sev,
        targetSpan: ts,
        sourceSpan: (e['source_span'] ?? '').toString(),
        explanation: (e['explanation'] ?? '').toString(),
        suggestion: (e['suggestion'] ?? '').toString(),
      ));
    }
    return out;
  } catch (_) {
    return const <ReviewFinding>[];
  }
}

/// 跑一轮审校。
Future<List<ReviewFinding>> reviewTranslations({
  required Future<String> Function(String system, String user) chat,
  required List<ReviewInput> items,
  String styleNotes = '',
}) async {
  final raw = await chat(
    buildRefineReviewSystemPrompt(),
    buildRefineReviewUserPrompt(items, styleNotes: styleNotes),
  );
  return parseReviewFindings(raw);
}

// ---------------------------------------------------------------------------
// 定点修订（最小编辑操作）
// ---------------------------------------------------------------------------

/// 一条最小编辑操作。
class FixEdit {
  const FixEdit({required this.op, this.find, this.anchor, this.text});
  /// replace / insert_after
  final String op;
  final String? find;
  final String? anchor;
  final String? text;

  Map<String, Object?> toJson() => <String, Object?>{
        'op': op,
        if (find != null) 'find': find,
        if (anchor != null) 'anchor': anchor,
        if (text != null) 'text': text,
      };
}

/// 修订请求的一块。
class FixInput {
  const FixInput({
    required this.itemId,
    required this.source,
    required this.translation,
    required this.issues,
    this.lockedTerms = const <String, String>{},
    required this.maxChars,
    required this.mayGrow,
  });

  final String itemId;
  final String source;
  final String translation;
  final List<ReviewFinding> issues;
  final Map<String, String> lockedTerms;
  final int maxChars;
  final bool mayGrow;

  Map<String, Object?> toJson() => <String, Object?>{
        'item_id': itemId,
        'source': source,
        'translation': translation,
        'issues': <Object?>[for (final i in issues) i.toJson()],
        'locked_terms': lockedTerms,
        'max_chars': maxChars,
        'may_grow': mayGrow,
      };
}

/// 修订系统提示词（retain-pdf refine_fix_system.txt）。
String buildRefineFixSystemPrompt() {
  return '你是科技出版物的译文修订员。你会收到若干块已有译文，以及审校指出的具体问题。\n'
      '你的任务是给出**最小的编辑操作**来修正这些问题，由程序逐条执行。不要重写整段，不要润色，不要改动问题之外的任何地方。\n'
      '\n'
      '每块输入有：item_id、source（原文）、translation（现有译文）、issues（要修的问题：category / severity / target_span / source_span / explanation / suggestion）、\n'
      'locked_terms（规定译法）、max_chars（修改后译文的最大字符数）、may_grow（false 表示修改后不得比现在更长）。\n'
      '\n'
      '可用的编辑操作：\n'
      '- {"op": "replace", "find": "现有译文里的一段", "replace": "替换成的文字"}\n'
      '- {"op": "insert_after", "anchor": "现有译文里的一段", "text": "插在 anchor 后面的新文字"}  —— 用于补漏译的内容\n'
      '\n'
      '硬规则：\n'
      '1. find / anchor 必须是现有译文里逐字存在、且只出现一次的片段；选足够长的片段保证唯一。\n'
      '2. find / anchor 不能包含或跨过占位符和公式：<f1-abc/>、<t2-xyz/>、[[FORMULA_3]]、@@P1@@、\$…\$ 一律原样保留，不要碰。\n'
      '3. replace / text 里不要写任何占位符；需要引用公式时只能保留原位置不动。\n'
      '4. 修改后的总长度不能超过 max_chars；may_grow 为 false 时不能变长。\n'
      '5. 如果你认为审校报的问题其实不是错误，或者无法用最小编辑安全修正，对该块返回空的 edits。\n'
      '6. 使用规定译法（locked_terms），保持原译的语气和用词。\n'
      '\n'
      '只输出 JSON 对象：\n'
      '{"fixes": [{"item_id": "...", "edits": [ ... ], "note": "一句话说明改了什么"}]}\n'
      '\n'
      '示例：\n'
      '输入块：{"item_id": "p003-b004", "source": "The wave function must be finite. It must also be single-valued.", "translation": "波函数必须是有限的。", "issues": [{"category": "omission", "target_span": "波函数必须是有限的。", "source_span": "It must also be single-valued."}], "max_chars": 40, "may_grow": true}\n'
      '输出：{"fixes": [{"item_id": "p003-b004", "edits": [{"op": "insert_after", "anchor": "波函数必须是有限的。", "text": "它还必须是单值的。"}], "note": "补译第二句"}]}';
}

String buildRefineFixUserPrompt(List<FixInput> inputs) {
  return jsonEncode(<String, Object?>{
    'items': <Object?>[for (final it in inputs) it.toJson()],
  });
}

/// 解析修订响应（字段名兼容模型常见的 replace/insert_after 写法）。
List<Map<String, Object?>> parseRefineFixResponse(String raw) {
  final j = _jsonObj(raw);
  if (j == null) return const <Map<String, Object?>>[];
  try {
    final m = jsonDecode(j);
    if (m is! Map || m['fixes'] is! List) return const <Map<String, Object?>>[];
    final out = <Map<String, Object?>>[];
    for (final e in (m['fixes'] as List)) {
      if (e is! Map) continue;
      final id = (e['item_id'] ?? '').toString();
      if (id.isEmpty) continue;
      final edits = <FixEdit>[];
      if (e['edits'] is List) {
        for (final x in (e['edits'] as List)) {
          if (x is! Map) continue;
          final op = (x['op'] ?? '').toString();
          edits.add(FixEdit(
            op: op,
            find: x['find']?.toString(),
            anchor: x['anchor']?.toString(),
            text: (x['replace'] ?? x['text'])?.toString(),
          ));
        }
      }
      out.add(<String, Object?>{
        'item_id': id,
        'edits': edits,
        'note': (e['note'] ?? '').toString(),
      });
    }
    return out;
  } catch (_) {
    return const <Map<String, Object?>>[];
  }
}

final RegExp _protectedToken = RegExp(r'<[A-Za-z]\d+-[0-9a-f]{3}/>|\[\[[^\]]+\]\]|@@[A-Za-z]+\d+@@');

int _countOf(String haystack, String needle) {
  var n = 0;
  var i = 0;
  while (true) {
    final k = haystack.indexOf(needle, i);
    if (k < 0) break;
    n += 1;
    i = k + needle.length;
  }
  return n;
}

bool _sameProtected(String before, String after) {
  final a = _protectedToken.allMatches(before).map((m) => m.group(0)!).toList()..sort();
  final b = _protectedToken.allMatches(after).map((m) => m.group(0)!).toList()..sort();
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// 程序执行最小编辑。任何一条不安全（片段不唯一、找不到、改了占位符、超长）返回 null。
String? applyFixEdits(
  String translation,
  List<FixEdit> edits, {
  required int maxChars,
  required bool mayGrow,
}) {
  var s = translation;
  for (final e in edits) {
    final text = e.text ?? '';
    if (e.op == 'replace') {
      final find = e.find;
      if (find == null || find.isEmpty || _countOf(s, find) != 1) return null;
      s = s.replaceFirst(find, text);
    } else if (e.op == 'insert_after') {
      final anchor = e.anchor;
      if (anchor == null || anchor.isEmpty || _countOf(s, anchor) != 1) return null;
      final at = s.indexOf(anchor) + anchor.length;
      s = s.substring(0, at) + text + s.substring(at);
    } else {
      return null;
    }
  }
  if (s.length > maxChars) return null;
  if (!mayGrow && s.length > translation.length) return null;
  if (!_sameProtected(translation, s)) return null;
  return s;
}
