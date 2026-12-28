// ocr/translate/term_protection.dart
// 术语占位符保护。抄 retain-pdf 的针对术语的占位符思路：
//   送模型前把必须照用的术语换成不透明占位符（<t1-9e7/>），模型只负责原样复制；
//   回来后逐 token 核对（每个恰好一次），再换成规定译法。
//
// 为什么不能只靠提示词：模型不照用术语表里的译法是常见失败；
// 换成占位符后，「有没有漏」变成机械可查的事实（缺失/重复/未知 token）。
library;

/// 保护后的文本与 token 表。
class TermProtection {
  TermProtection({required this.text, required this.tokens, required this.terms});

  /// 送给模型的文本（术语已换成占位符）。
  final String text;

  /// token -> 规定译法。
  final Map<String, String> tokens;

  /// 术语原文 -> token。
  final Map<String, String> terms;
}

/// 把 [source] 中出现的术语替换成不透明占位符。
///
/// 匹配规则：
/// - 纯西文/数字术语按「整词」匹配且大小写不敏感（避免 energy 命中 energy-level 内部）；
/// - 其它（含中文）按原样子串匹配；
/// - 长词优先（harmonic oscillator 先于 harmonic）；
/// - 同一个术语多次出现共用同一个 token。
TermProtection protectTerms(String source, Map<String, String> glossary) {
  final entries = <MapEntry<String, String>>[
    for (final e in glossary.entries)
      if (e.key.trim().isNotEmpty && e.value.trim().isNotEmpty)
        MapEntry<String, String>(e.key.trim(), e.value.trim()),
  ]..sort((a, b) => b.key.length.compareTo(a.key.length));
  if (entries.isEmpty || source.isEmpty) {
    return TermProtection(text: source, tokens: const <String, String>{}, terms: const <String, String>{});
  }

  final parts = <String>[];
  for (final e in entries) {
    final esc = RegExp.escape(e.key);
    final latin = RegExp(r'^[A-Za-z0-9 \-]+$').hasMatch(e.key);
    parts.add(latin ? '(?<![A-Za-z])' + esc + '(?![A-Za-z])' : esc);
  }
  final re = RegExp(parts.join('|'), caseSensitive: false);

  final tokenByTerm = <String, String>{};
  final targets = <String, String>{};
  var next = 1;
  String tokenFor(String term) {
    final key = term.toLowerCase();
    return tokenByTerm.putIfAbsent(key, () {
      final t = '<t' + (next++).toString() + '-' + _hash3(term) + '/>';
      targets[t] = glossary.entries
          .firstWhere((e) => e.key.trim().toLowerCase() == key,
              orElse: () => MapEntry<String, String>(term, glossary[term] ?? term))
          .value
          .trim();
      return t;
    });
  }

  final out = source.replaceAllMapped(re, (m) => tokenFor(m.group(0)!));
  final terms = <String, String>{
    for (final e in tokenByTerm.entries) e.key: e.value,
  };
  return TermProtection(text: out, tokens: targets, terms: terms);
}

String _hash3(String s) {
  var h = 0;
  for (final c in s.codeUnits) {
    h = (h * 31 + c) & 0xFFFFFF;
  }
  return h.toRadixString(16).padLeft(3, '0').substring(0, 3);
}

/// 还原结果。
class TermRestoreResult {
  TermRestoreResult({
    required this.text,
    required this.missing,
    required this.duplicated,
    required this.unknown,
  });

  final String text;
  final List<String> missing;
  final List<String> duplicated;

  /// 译文里出现了 token 表之外、长得像占位符的东西。
  final List<String> unknown;

  bool get ok => missing.isEmpty && duplicated.isEmpty && unknown.isEmpty;

  String get message {
    final p = <String>[];
    if (missing.isNotEmpty) p.add('缺少占位符 ' + missing.join(', '));
    if (duplicated.isNotEmpty) p.add('占位符重复 ' + duplicated.join(', '));
    if (unknown.isNotEmpty) p.add('出现未知占位符 ' + unknown.join(', '));
    return p.join('; ');
  }
}

final RegExp _anyToken = RegExp(r'<t\d+-[0-9a-f]{3}/>');

/// 核对并还原占位符。
///
/// 规则：每个 token 必须在译文里**恰好出现一次**（抄 PageBridge 的
/// 「copy each marker exactly once」与 retain-pdf 的 placeholder inventory 校验），
/// 否则返回对应的 missing / duplicated，调用方应重试并把问题反馈给模型。
TermRestoreResult restoreTerms(String translated, Map<String, String> tokens) {
  if (tokens.isEmpty) {
    final unknown = _anyToken
        .allMatches(translated)
        .map((m) => m.group(0)!)
        .toSet()
        .toList();
    return TermRestoreResult(
      text: translated,
      missing: const <String>[],
      duplicated: const <String>[],
      unknown: unknown,
    );
  }
  var out = translated;
  final missing = <String>[];
  final duplicated = <String>[];
  for (final e in tokens.entries) {
    final ms = RegExp(RegExp.escape(e.key)).allMatches(translated).toList();
    if (ms.isEmpty) {
      missing.add(e.key);
      continue;
    }
    if (ms.length > 1) duplicated.add(e.key);
    out = out.replaceAll(e.key, e.value);
  }
  final unknown = _anyToken
      .allMatches(translated)
      .map((m) => m.group(0)!)
      .where((t) => !tokens.containsKey(t))
      .toSet()
      .toList();
  return TermRestoreResult(
    text: out,
    missing: missing,
    duplicated: duplicated,
    unknown: unknown,
  );
}
