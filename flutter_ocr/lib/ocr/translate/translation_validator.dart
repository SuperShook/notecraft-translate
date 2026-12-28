// ocr/translate/translation_validator.dart
// P1：译文的三项校验（实施指导 §4.2）。不通过就重试一次。
//
// 为什么需要：LLM 会漏译整句、会把 1.5 写成 15、会把中文原文残留在译文里。
// 这三类错误都能用廉价规则抓到，不必人工读。
//
// 注意：这是**启发式**，会有误报。所以返回「问题列表」而不是直接判死。
library;

/// 一条校验问题。
class ValidationIssue {
  ValidationIssue(this.code, this.message);
  /// 机器可读：`numbers` / `sentences` / `source_lingering`。
  final String code;
  final String message;
  @override
  String toString() => '[' + code + '] ' + message;
}

/// 校验结果。
class ValidationResult {
  ValidationResult(this.issues);
  final List<ValidationIssue> issues;
  bool get ok => issues.isEmpty;
  @override
  String toString() => ok ? 'ok' : issues.join('; ');
}

class TranslationValidator {
  TranslationValidator({
    this.sentenceTolerance = 0.34,
    this.lingeringRatio = 0.15,
  });

  /// 句子数允许的相对偏差。0.34 表示差三分之一以内算通过。
  final double sentenceTolerance;

  /// 译文里允许残留多少比例的源语言字符。0.15 是宽松值：
  /// 英文译文里出现一两个中文标点不算错（引号、顿号有时被保留）。
  final double lingeringRatio;

  /// 数字与公式片段：[0-9] 与常见数学符号组成的连续片段。
  static final RegExp _numeric = RegExp(r'[0-9]+(?:[.,][0-9]+)*');

  /// 句子分隔符：中英文都算。
  static final RegExp _sentenceEnd = RegExp(r'[。！？!?；;]|\.(?=\s|$)');

  /// 中日韩字符。用于「源语言残留」判定。
  static final RegExp _cjk = RegExp(r'[\u3400-\u9FFF\u3000-\u303F]');

  /// 英文字词（含连字符/撇号），抄 retain-pdf text_features.EN_WORD_RE。
  static final RegExp _englishWord = RegExp(r"[A-Za-z]+(?:[-'][A-Za-z]+)?");

  /// 汉字（U+4E00-9FFF），与 retain-pdf text_features.zh_char_count 同口径。
  static final RegExp _han = RegExp(r'[\u4e00-\u9fff]');

  ValidationResult validate({
    required String source,
    required String target,
    required String sourceLang,
    required String targetLang,
    Map<String, String> glossary = const <String, String>{},
  }) {
    final issues = <ValidationIssue>[];

    if (target.trim().isEmpty) {
      return ValidationResult(<ValidationIssue>[
        ValidationIssue('empty', '译文为空'),
      ]);
    }

    // 1) 数字必须原样保留。原文出现的每个数字，译文里都要找得到。
    final srcNums = _numeric.allMatches(source).map((m) => m.group(0)!).toList();
    final dstNums = _numeric.allMatches(target).map((m) => m.group(0)!).toSet();
    final missing = <String>[];
    for (final n in srcNums) {
      if (!dstNums.contains(n)) missing.add(n);
    }
    if (missing.isNotEmpty) {
      issues.add(ValidationIssue(
        'numbers',
        '译文缺少原文里的数字: ' + missing.take(6).join(', '),
      ));
    }

    // 2) 句子数不应差太多（防漏译整句）。
    final srcS = _countSentences(source);
    final dstS = _countSentences(target);
    if (srcS > 0) {
      final diff = (srcS - dstS).abs() / srcS;
      if (diff > sentenceTolerance) {
        issues.add(ValidationIssue(
          'sentences',
          '句子数差异过大: 原文 ' +
              srcS.toString() +
              ' 句，译文 ' +
              dstS.toString() +
              ' 句',
        ));
      }
    }

    // 3) 译文不应大量残留源语言字符（防「没翻译」。）
    //
    // 只在「源语言和目标语言不同语系」时才判：中->英 时中文残留是错误，
    // 而英->中 时中文是正常输出。判定用「源语言是中文」来判断。
    if (_isCjkLang(sourceLang) && !_isCjkLang(targetLang)) {
      final cjkCount = _cjk.allMatches(target).length;
      final total = target.replaceAll(RegExp(r'\s'), '').length;
      if (total > 0 && cjkCount / total > lingeringRatio) {
        issues.add(ValidationIssue(
          'source_lingering',
          '译文里有 ' +
              (cjkCount / total * 100).toStringAsFixed(0) +
              '% 是中文，可能没翻译',
        ));
      }
    }

    // 4) 未翻检测（英->中 等「非 CJK 源 -> CJK 目标」）。
    //
    // 抄 retain-pdf english_residue.py:243-255：英文词 >= max(12, 汉字数/2) 判未翻。
    // 为什么必须有：原有 source_lingering 只查「中->英」，英->中的整块漏翻
    // （模型原样吐回英文）完全不报 —— 那正是我们最常用的一向。
    if (!_isCjkLang(sourceLang) && _isCjkLang(targetLang)) {
      final enWords = _englishWord.allMatches(target).length;
      final zhChars = _han.allMatches(target).length;
      if (enWords >= 12 && enWords >= zhChars ~/ 2) {
        issues.add(ValidationIssue(
          'untranslated',
          '译文里有 ' + enWords.toString() + ' 个英文词、' + zhChars.toString() + ' 个汉字，疑似没翻',
        ));
      }
    }

    // 5) 术语表硬约束的事后核对：源文出现、术语表有规定译法的，译文必须按它。
    //
    // 抄 retain-pdf 的 glossary_term_missing 与 PageBridge 的「术语双路径」：
    // 术语只进 prompt 不算约束，要能查出来才算。
    for (final e in glossary.entries) {
      final term = e.key.trim();
      final want = e.value.trim();
      if (term.isEmpty || want.isEmpty) continue;
      if (!_sourceHasTerm(source, term)) continue;
      if (!target.contains(want)) {
        issues.add(ValidationIssue(
          'glossary',
          '术语「' + term + '」应译为「' + want + '」',
        ));
      }
    }

    return ValidationResult(issues);
  }

  /// 源文是否出现该术语。纯拉丁/数字的术语按大小写不敏感查找，其余按原样。
  static bool _sourceHasTerm(String source, String term) {
    if (RegExp(r'^[A-Za-z0-9 .,%-]+$').hasMatch(term)) {
      return source.toLowerCase().contains(term.toLowerCase());
    }
    return source.contains(term);
  }

  static int _countSentences(String text) {
    final n = _sentenceEnd.allMatches(text).length;
    // 没有任何句末标点时，把「非空」算作一句（单句短块很常见）。
    if (n == 0 && text.trim().isNotEmpty) return 1;
    return n;
  }

  static bool _isCjkLang(String lang) {
    final l = lang.toLowerCase();
    return l == 'zh' || l == 'zh-cn' || l == 'zh-tw' || l == 'ja' || l == 'ko';
  }
}
