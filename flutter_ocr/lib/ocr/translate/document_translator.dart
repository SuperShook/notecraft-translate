// ocr/translate/document_translator.dart
// 文档翻译总入口：把 retain-pdf 的流水线按顺序串起来。
//
//   领域推断 -> 术语预扫/审定 -> 批量翻译(占位符/校验/重试) -> 收尾补译
//   -> 审校(refine review) -> 定点修订(refine fix) -> 确定性 QA 报告
//
// 全部依赖都注入：provider（翻译）、chat（领域/术语/审校/修订）、glossary、validator。
// 每一步失败都不硬中断（领域/风格解析失败返回 null；审校无 findings 直接跳过）。
library;

import 'dart:math' as math;

import '../translate_block.dart';
import 'document_guide.dart';
import 'glossary.dart';
import 'refine_review.dart';
import 'term_extraction.dart';
import 'translate_queue.dart';
import 'translate_runner.dart';
import 'translation_provider.dart';
import 'translation_qa.dart';
import 'translation_validator.dart';

/// 一次文档翻译的结果。
class DocumentTranslateResult {
  DocumentTranslateResult({
    required this.blocks,
    required this.queue,
    required this.finalization,
    required this.qa,
    required this.domain,
    required this.style,
    required this.reviewedTerms,
    required this.lockedGlossary,
    required this.reviewFindings,
    required this.reviewedFixed,
  });

  final List<TranslateBlock> blocks;
  final TranslateQueue queue;
  final FinalizationSummary finalization;
  final TranslationQaReport qa;
  final DomainGuidance? domain;
  final StyleGuide? style;
  final List<ReviewedTerm> reviewedTerms;
  final Map<String, String> lockedGlossary;
  final List<ReviewFinding> reviewFindings;

  /// 审校+修订真正改掉译文的块数。
  final int reviewedFixed;
}

/// 跑完整条文档翻译流水线。
Future<DocumentTranslateResult> translateDocument({
  required List<TranslateBlock> blocks,
  required TranslationProvider provider,
  required Future<String> Function(String system, String user) chat,
  required String sourceLang,
  required String targetLang,
  String targetLanguageName = '简体中文',
  Glossary? glossary,
  TranslationValidator? validator,
  int batchSize = 8,
  int maxFinalizeItems = 64,
  bool runTerms = true,
  bool runDomain = true,
  bool runRefine = true,
  int reviewBatchSize = 8,
  void Function(String stage)? onStage,
  void Function(QueueItem item, int done, int total)? onProgress,
  bool Function()? shouldCancel,
}) async {
  final g = glossary ?? Glossary();
  final v = validator ?? TranslationValidator();
  final allBlocks = <TranslateBlock>[...blocks];
  final cancelled = shouldCancel ?? () => false;

  // ---- 1) 术语预扫 + 审定 -----------------------------------------------
  var reviewedTerms = const <ReviewedTerm>[];
  var locked = const <String, String>{};
  if (runTerms && allBlocks.isNotEmpty && !cancelled()) {
    onStage?.call('terms');
    final segments = <String>[
      for (final b in allBlocks) b.sourceText,
    ];
    try {
      reviewedTerms = await prescanAndReviewTerms(
        chat: chat,
        segments: segments,
        targetLanguage: targetLanguageName,
        lockedTerms: g.entries,
      );
      locked = lockedGlossaryFromReviewed(reviewedTerms);
      for (final e in locked.entries) {
        g.put(e.key, e.value);
      }
    } catch (_) {
      // 不阻塞翻译
    }
  }

  // ---- 2) 领域推断 + 风格指南 ------------------------------------------
  DomainGuidance? domain;
  StyleGuide? style;
  if (runDomain && allBlocks.isNotEmpty && !cancelled()) {
    onStage?.call('domain');
    final sample = _sampleText(allBlocks, maxChars: 4000);
    try {
      domain = await inferDomain(chat: chat, sampleText: sample);
      style = await generateStyleGuide(
        chat: chat,
        domain: domain,
        terms: reviewedTerms,
        sampleText: sample,
        targetLanguage: targetLanguageName,
      );
    } catch (_) {
      // 不阻塞翻译
    }
  }

  // ---- 3) 批量翻译 -------------------------------------------------------
  onStage?.call('translate');
  final queue = TranslateQueue(allBlocks);
  final runner = TranslateRunner(
    provider: provider,
    glossary: g,
    validator: v,
    sourceLang: sourceLang,
    targetLang: targetLang,
    batchSize: batchSize,
  );
  await runner.run(queue, onProgress: onProgress, shouldStop: cancelled);

  // ---- 4) 收尾补译 -------------------------------------------------------
  onStage?.call('finalize');
  final fin = await runner.recoverFailed(queue, maxItems: maxFinalizeItems);

  // ---- 5) 审校 + 定点修订 ------------------------------------------------
  final reviewFindings = <ReviewFinding>[];
  var reviewedFixed = 0;
  if (runRefine && !cancelled()) {
    onStage?.call('review');
    final done = <TranslateBlock>[
      for (final it in queue.items)
        if (it.state == QueueState.done) it.block,
    ];
    final styleNotes = style == null
        ? ''
        : ([style.register, style.audience, for (final r in style.rules) r.rule]
            .where((e) => e.trim().isNotEmpty)
            .join('；'));
    for (var i = 0; i < done.length; i += reviewBatchSize) {
      final chunk = done.sublist(i, math.min(i + reviewBatchSize, done.length));
      final inputs = <ReviewInput>[
        for (final b in chunk)
          ReviewInput(
            itemId: b.id,
            page: b.page,
            source: b.sourceText,
            translation: b.translatedText ?? '',
            contextBefore: _prevText(done, b.id),
            contextAfter: _nextText(done, b.id),
            lockedTerms: g.entries,
            qaFlags: _qaFlags(v, b, g.entries, sourceLang, targetLang),
          ),
      ];
      final findings = await reviewTranslations(
        chat: chat,
        items: inputs,
        styleNotes: styleNotes,
      );
      reviewFindings.addAll(findings);
      if (findings.isEmpty) continue;

      final byId = <String, List<ReviewFinding>>{};
      for (final f in findings) {
        if (!chunk.any((b) => b.id == f.itemId)) continue;
        byId.putIfAbsent(f.itemId, () => <ReviewFinding>[]).add(f);
      }
      if (byId.isEmpty) continue;

      final fixInputs = <FixInput>[
        for (final e in byId.entries)
          if (_findBlock(chunk, e.key) != null)
            FixInput(
              itemId: e.key,
              source: _findBlock(chunk, e.key)!.sourceText,
              translation: _findBlock(chunk, e.key)!.translatedText ?? '',
              issues: e.value,
              lockedTerms: g.entries,
              maxChars: (_findBlock(chunk, e.key)!.translatedText ?? '').length + 40,
              mayGrow: true,
            ),
      ];
      if (fixInputs.isEmpty) continue;
      final fixRaw = await chat(
        buildRefineFixSystemPrompt(),
        buildRefineFixUserPrompt(fixInputs),
      );
      final fixes = parseRefineFixResponse(fixRaw);
      for (final fx in fixes) {
        final id = (fx['item_id'] ?? '').toString();
        final b = _findBlock(chunk, id);
        if (b == null) continue;
        final edits = (fx['edits'] as List?)?.cast<FixEdit>() ?? const <FixEdit>[];
        if (edits.isEmpty) continue;
        final current = b.translatedText ?? '';
        final fixed = applyFixEdits(
          current,
          edits,
          maxChars: current.length + 40,
          mayGrow: true,
        );
        if (fixed == null || fixed == current || fixed.trim().isEmpty) continue;
        b.translatedText = fixed;
        queue.complete(id, fixed);
        reviewedFixed += 1;
      }
    }
  }

  // ---- 6) QA 报告 --------------------------------------------------------
  onStage?.call('qa');
  final qa = runTranslationQa(
    blocks: [for (final it in queue.items) it.block],
    sourceLang: sourceLang,
    targetLang: targetLang,
    glossary: g.entries,
    validator: v,
  );

  onStage?.call('done');
  return DocumentTranslateResult(
    blocks: allBlocks,
    queue: queue,
    finalization: fin,
    qa: qa,
    domain: domain,
    style: style,
    reviewedTerms: reviewedTerms,
    lockedGlossary: locked,
    reviewFindings: reviewFindings,
    reviewedFixed: reviewedFixed,
  );
}

String _sampleText(List<TranslateBlock> blocks, {int maxChars = 4000}) {
  final b = StringBuffer();
  for (final blk in blocks) {
    if (b.length >= maxChars) break;
    b.writeln(blk.sourceText);
  }
  final s = b.toString();
  return s.length > maxChars ? s.substring(0, maxChars) : s;
}

TranslateBlock? _findBlock(List<TranslateBlock> list, String id) {
  for (final b in list) {
    if (b.id == id) return b;
  }
  return null;
}

String? _prevText(List<TranslateBlock> done, String id) {
  final i = done.indexWhere((b) => b.id == id);
  if (i <= 0) return null;
  final t = done[i - 1].translatedText?.trim() ?? '';
  return t.isEmpty ? null : t;
}

String? _nextText(List<TranslateBlock> done, String id) {
  final i = done.indexWhere((b) => b.id == id);
  if (i < 0 || i >= done.length - 1) return null;
  final t = done[i + 1].translatedText?.trim() ?? '';
  return t.isEmpty ? null : t;
}

List<String> _qaFlags(
  TranslationValidator v,
  TranslateBlock b,
  Map<String, String> glossary,
  String sourceLang,
  String targetLang,
) {
  final tr = b.translatedText ?? '';
  if (tr.trim().isEmpty) return const <String>[];
  return <String>[
    for (final i in v.validate(
      source: b.sourceText,
      target: tr,
      sourceLang: sourceLang,
      targetLang: targetLang,
      glossary: glossary,
    ).issues)
      i.code,
  ];
}
