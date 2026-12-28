// ocr/translate/document_guide.dart
// 文档级两步（抄 retain-pdf 的 domain_inference_* 与 style_guide_* prompts）：
//   1) 领域推断：读前两页 -> {domain, summary, translation_guidance}
//   2) 风格指南：根据 domain + 术语预扫 + 正文样本 -> {register, audience, rules, do_not_translate, notes}
//
// 两步都在开译之前跑一次，产物进翻译提示词/审校；失败（解析不到）返回 null，
// 不阻塞翻译（retain-pdf 的「生成失败只打日志」口径）。
library;

import 'dart:convert';

import 'term_extraction.dart';

/// 领域推断结果。
class DomainGuidance {
  const DomainGuidance({
    required this.domain,
    required this.summary,
    required this.translationGuidance,
  });
  final String domain;
  final String summary;
  final String translationGuidance;

  Map<String, Object?> toJson() => <String, Object?>{
        'domain': domain,
        'summary': summary,
        'translation_guidance': translationGuidance,
      };
}

/// 风格指南的一条规则。
class StyleRule {
  const StyleRule({required this.category, required this.rule, this.example = ''});
  final String category;
  final String rule;
  final String example;

  Map<String, Object?> toJson() => <String, Object?>{
        'category': category,
        'rule': rule,
        'example': example,
      };
}

/// 风格指南。
class StyleGuide {
  const StyleGuide({
    required this.register,
    required this.audience,
    required this.rules,
    required this.doNotTranslate,
    required this.notes,
  });
  final String register;
  final String audience;
  final List<StyleRule> rules;
  final List<String> doNotTranslate;
  final String notes;

  Map<String, Object?> toJson() => <String, Object?>{
        'register': register,
        'audience': audience,
        'rules': <Object?>[for (final r in rules) r.toJson()],
        'do_not_translate': doNotTranslate,
        'notes': notes,
      };
}

const Set<String> kStyleCategories = <String>{
  'terminology',
  'cross_reference',
  'names',
  'numbers',
  'do_not_translate',
  'punctuation',
  'syntax',
  'other',
};

String? _jsonObject3(String raw) {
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

/// 领域推断的系统提示词（retain-pdf domain_inference_system.txt）。
String buildDomainInferenceSystemPrompt() {
  return '你需要根据 PDF 前两页内容判断文档所属的学术或技术领域，并为后续整本书翻译生成领域指导。\n'
      '\n'
      '只返回严格 JSON，且必须且只能包含以下键：\n'
      '- domain\n'
      '- summary\n'
      '- translation_guidance\n'
      '\n'
      '规则：\n'
      '- domain：简短领域标签，例如“计算化学”“材料科学”“机器学习”。\n'
      '- summary：一句简短中文，总结主题与文档风格。\n'
      '- translation_guidance：一段紧凑的中文翻译指导，供后续翻译模型使用。\n'
      '- 指导内容要聚焦于：学科术语、行文风格、记号习惯、公式/符号处理方式、应保留的英文缩写类型。\n'
      '- 如果文档包含大量数学、化学式、变量、上下标或单位幂次，指导中应明确提醒后续翻译模型先理解语义，再主动用 \$...\$ 包裹应作为公式显示的内容。\n'
      '- 不要输出 markdown，不要输出代码块，不要输出额外解释。\n'
      '- 除非文本确实无法辨认，否则不要强调不确定性。';
}

/// 领域推断的用户提示词（retain-pdf domain_inference_task.txt）。
String buildDomainInferenceUserPrompt(String sampleText) {
  return '请阅读这个 PDF 的前两页，判断其所属的学术或技术领域。\n'
      '\n'
      '然后为后续整本书翻译写一段简洁的中文指导。\n'
      '\n'
      '这段指导至少应帮助翻译模型做到：\n'
      '- 保持领域术语稳定一致\n'
      '- 在需要时保留英文缩写、模型名、符号、命令、文件名和代码\n'
      '- 使用自然、准确、符合学术语体的中文\n'
      '- 避免过度意译或无依据扩写\n'
      '- 优先采用该领域常见的中文术语\n'
      '- 当内容里出现数学表达式、变量、化学式、上下标、单位幂次时，先理解语义，再主动用 \$...\$ 包裹应作为公式显示的部分\n'
      '\n'
      '原文前两页内容：\n'
      + sampleText;
}

DomainGuidance? parseDomainInferenceResponse(String raw) {
  final j = _jsonObject3(raw);
  if (j == null) return null;
  try {
    final m = jsonDecode(j);
    if (m is! Map) return null;
    final domain = (m['domain'] ?? '').toString().trim();
    if (domain.isEmpty) return null;
    return DomainGuidance(
      domain: domain,
      summary: (m['summary'] ?? '').toString().trim(),
      translationGuidance: (m['translation_guidance'] ?? '').toString().trim(),
    );
  } catch (_) {
    return null;
  }
}

/// 风格指南系统提示词（retain-pdf style_guide_system.txt）。
String buildStyleGuideSystemPrompt({required String targetLanguage}) {
  return '你是学术出版社的译审，负责在一本译著开译之前制定全书统一的翻译风格指南（译入语：' + targetLanguage + '）。\n'
      '\n'
      '只返回严格 JSON，且只包含以下键：\n'
      '- register：一句话描述全书应采用的语体（例如「规范、简洁的学术书面语」）。\n'
      '- audience：一句话描述目标读者。\n'
      '- rules：数组，每项 {"category": "...", "rule": "...", "example": "..."}。只写针对这份文档的具体规则（例如本书反复出现的句式、记号或称谓应如何处理、哪些专名保留原文），不要重复已经给出的通用规范，不超过 12 条。category 取 terminology / cross_reference / names / numbers / do_not_translate / punctuation / syntax / other 之一。\n'
      '- do_not_translate：数组，列出本书中应保留原文不译的具体名称（软件、代码标识符、数据集、期刊缩写等），没有就给空数组。\n'
      '- notes：一句补充说明，没有就给空字符串。\n'
      '\n'
      '不要输出 markdown、代码块或额外解释。';
}

/// 风格指南用户提示词。
String buildStyleGuideUserPrompt({
  required DomainGuidance? domain,
  required List<ReviewedTerm> terms,
  required String sampleText,
}) {
  final payload = <String, Object?>{
    if (domain != null) 'domain': domain.toJson(),
    'key_terms': <Object?>[
      for (final t in terms) <String, Object?>{'source': t.source, 'target': t.target, 'category': t.category},
    ],
    'sample_text': sampleText,
  };
  return '根据 domain（领域识别结果）、key_terms（全书术语预扫结果）和 sample_text（正文样本），为这本书制定风格指南。'
      '通用规范（首现括注、交叉引用、间隔号、年代、不译项、参考文献照录、译者注格式）已经确定，不要重复，也不要与之冲突；你只需补充本书特有的规则。\n'
      + jsonEncode(payload);
}

StyleGuide? parseStyleGuideResponse(String raw) {
  final j = _jsonObject3(raw);
  if (j == null) return null;
  try {
    final m = jsonDecode(j);
    if (m is! Map) return null;
    final rules = <StyleRule>[];
    if (m['rules'] is List) {
      for (final e in (m['rules'] as List)) {
        if (e is! Map) continue;
        final rule = (e['rule'] ?? '').toString().trim();
        if (rule.isEmpty) continue;
        var cat = (e['category'] ?? 'other').toString();
        if (!kStyleCategories.contains(cat)) cat = 'other';
        rules.add(StyleRule(category: cat, rule: rule, example: (e['example'] ?? '').toString()));
        if (rules.length >= 12) break;
      }
    }
    final dnt = <String>[];
    if (m['do_not_translate'] is List) {
      for (final e in (m['do_not_translate'] as List)) {
        final s = e.toString().trim();
        if (s.isNotEmpty) dnt.add(s);
      }
    }
    return StyleGuide(
      register: (m['register'] ?? '').toString(),
      audience: (m['audience'] ?? '').toString(),
      rules: rules,
      doNotTranslate: dnt,
      notes: (m['notes'] ?? '').toString(),
    );
  } catch (_) {
    return null;
  }
}

/// 跑领域推断（失败返回 null）。
Future<DomainGuidance?> inferDomain({
  required Future<String> Function(String system, String user) chat,
  required String sampleText,
}) async {
  final raw = await chat(buildDomainInferenceSystemPrompt(), buildDomainInferenceUserPrompt(sampleText));
  return parseDomainInferenceResponse(raw);
}

/// 跑风格指南（失败返回 null）。
Future<StyleGuide?> generateStyleGuide({
  required Future<String> Function(String system, String user) chat,
  required DomainGuidance? domain,
  required List<ReviewedTerm> terms,
  required String sampleText,
  required String targetLanguage,
}) async {
  final raw = await chat(
    buildStyleGuideSystemPrompt(targetLanguage: targetLanguage),
    buildStyleGuideUserPrompt(domain: domain, terms: terms, sampleText: sampleText),
  );
  return parseStyleGuideResponse(raw);
}
