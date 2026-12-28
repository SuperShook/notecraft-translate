// ocr/translate/translation_qa.dart
// 确定性 QA 报告（抄 retain-pdf services/quality/qa/report.py 的结构：
// 零 LLM 成本、全书覆盖、只出报告不改译文）。
//
// 我们不重算 review 已经查过的东西，直接把同一套校验器的结论整理成报告：
//   numbers（数字/单位）、terms（术语）、residue（未翻/源语残留）、
//   omission（句数）、placeholders（残留占位符）、fit（版面溢出）。
library;

import 'dart:math' as math;

import '../translate_block.dart';
import 'translated_layout.dart';
import 'translation_validator.dart';

/// 一条 QA 违规。
class QaFinding {
  QaFinding({
    required this.blockId,
    required this.page,
    required this.check,
    required this.severity,
    required this.message,
  });

  final String blockId;
  final int page;
  final String check;
  final String severity;
  final String message;

  Map<String, Object?> toJson() => <String, Object?>{
        'block_id': blockId,
        'page': page,
        'check': check,
        'severity': severity,
        'message': message,
      };
}

/// QA 报告。
class TranslationQaReport {
  TranslationQaReport({
    required this.findings,
    required this.checkCounts,
    required this.blocksTotal,
    required this.blocksTranslated,
    required this.blocksMissing,
  });

  final List<QaFinding> findings;
  final Map<String, int> checkCounts;
  final int blocksTotal;
  final int blocksTranslated;
  final int blocksMissing;

  bool get ok => findings.isEmpty;

  Map<String, Object?> toJson() => <String, Object?>{
        'schema': 'translation_qa.v1',
        'summary': <String, Object?>{
          'blocks_total': blocksTotal,
          'blocks_translated': blocksTranslated,
          'blocks_missing': blocksMissing,
          'findings': findings.length,
        },
        'counts': checkCounts,
        'findings': <Object?>[for (final f in findings) f.toJson()],
      };

  @override
  String toString() =>
      'QA：' +
      blocksTranslated.toString() +
      '/' +
      blocksTotal.toString() +
      ' 块已译，问题 ' +
      findings.length.toString() +
      ' 条' +
      (checkCounts.isEmpty
          ? ''
          : '（' +
              checkCounts.entries
                  .map((e) => e.key + '=' + e.value.toString())
                  .join(', ') +
              '）');
}

final RegExp _leftoverToken = RegExp(r'<t\d+-[0-9a-f]{3}/>');

/// 对一份翻译结果跑确定性 QA。
TranslationQaReport runTranslationQa({
  required List<TranslateBlock> blocks,
  required String sourceLang,
  required String targetLang,
  Map<String, String> glossary = const <String, String>{},
  TranslationValidator? validator,
  bool includeFit = true,
}) {
  final v = validator ?? TranslationValidator();
  final findings = <QaFinding>[];
  final counts = <String, int>{};
  var total = 0;
  var translated = 0;
  var missing = 0;

  void add(TranslateBlock b, String check, String severity, String message) {
    findings.add(QaFinding(
      blockId: b.id,
      page: b.page,
      check: check,
      severity: severity,
      message: message,
    ));
    counts[check] = (counts[check] ?? 0) + 1;
  }

  for (final b in blocks) {
    if (!b.kind.translatable) continue;
    total += 1;
    final tr = b.translatedText;
    if (tr == null || tr.trim().isEmpty) {
      missing += 1;
      add(b, 'untranslated_block', 'major', '没有译文');
      continue;
    }
    translated += 1;
    if (_leftoverToken.hasMatch(tr)) {
      add(b, 'placeholders', 'critical', '译文里残留占位符 <tN-xxx/>');
    }
    final res = v.validate(
      source: b.sourceText,
      target: tr,
      sourceLang: sourceLang,
      targetLang: targetLang,
      glossary: glossary,
    );
    for (final i in res.issues) {
      switch (i.code) {
        case 'numbers':
          add(b, 'numbers', 'critical', i.message);
        case 'sentences':
          add(b, 'omission', 'major', i.message);
        case 'source_lingering':
          add(b, 'residue', 'major', i.message);
        case 'untranslated':
          add(b, 'residue', 'critical', i.message);
        case 'glossary':
          add(b, 'terms', 'major', i.message);
        default:
          add(b, i.code, 'major', i.message);
      }
    }
    if (includeFit) {
      final box = b.bboxPt;
      if (box != null && box.length == 4) {
        final fit = fitTextInto(
          text: tr,
          boxWidth: box[2] - box[0],
          boxHeight: box[3] - box[1],
          preferredFontSize: b.fontSizePt ?? 12.0,
        );
        // 微溢出不算：极小框（宽 5-30pt / 高 4.6-7pt）在 6.6pt 硬地板下，
        // 1 个字也要 6.93pt 高 → 溢 0.0~2.4pt 全被报成 fit（实测 21/59 块噪声）。
        // 真溢出要超过「框高 1/4」与「半个字高」里较大的那个。
        final noisePt = math.max(0.25 * (box[3] - box[1]), 0.5 * fit.fontSize);
        if (fit.tier == FitTier.overflow && fit.overflowPt > noisePt) {
          add(b, 'fit', 'minor', '译文放不下：溢出 ' + fit.overflowPt.toStringAsFixed(1) + 'pt');
        }
      }
    }
  }

  return TranslationQaReport(
    findings: findings,
    checkCounts: counts,
    blocksTotal: total,
    blocksTranslated: translated,
    blocksMissing: missing,
  );
}
