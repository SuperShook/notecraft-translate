// ocr/translate/translate_runner.dart
// 翻译编排。只调度，不碰模型、不碰 PDF。
//
// 单块路径：
//   取请求（术语占位符保护 + 术语表 + 前后上下文）-> 翻译 -> 还原占位符 ->
//   校验（数字/句数/未翻/术语）-> 通过写回；不通过带 feedback 重试一次；仍不通过标失败。
//
// 批量路径（provider 实现了 BatchTranslationProvider 时）：
//   一次最多 batchSize 块（默认 8），按 item_id 对账（缺/多都报），逐块做同样的
//   解锁/校验；整批协议失败则退回单块路径。
library;

import 'batch_translate.dart';
import 'glossary.dart';
import 'term_protection.dart';
import 'translate_queue.dart';
import 'translation_provider.dart';
import 'translation_validator.dart';

/// 一次编排的结果。
class TranslateRunResult {
  TranslateRunResult({
    required this.translated,
    required this.failed,
    required this.skipped,
  });
  final int translated;
  final int failed;

  /// 因为「翻译器不可用」而整批跳过的块数。
  final int skipped;

  bool get ok => failed == 0;
  @override
  String toString() =>
      '翻译 ' + translated.toString() + ' 块，失败 ' + failed.toString() + ' 块';
}

/// 收尾补译的结果（抄 retain-pdf finalization/untranslated.py 的口径：
/// attempted / recovered / dead_letter / skipped_by_budget）。
class FinalizationSummary {
  FinalizationSummary({
    required this.attempted,
    required this.recovered,
    required this.deadLetter,
    required this.skippedByBudget,
  });
  final int attempted;
  final int recovered;
  final int deadLetter;
  final int skippedByBudget;

  Map<String, Object?> toJson() => <String, Object?>{
        'attempted': attempted,
        'recovered': recovered,
        'dead_letter': deadLetter,
        'skipped_by_budget': skippedByBudget,
      };

  @override
  String toString() =>
      '收尾补译：尝试 ' +
      attempted.toString() +
      '，补回 ' +
      recovered.toString() +
      '，死信 ' +
      deadLetter.toString() +
      '，超预算 ' +
      skippedByBudget.toString();
}

/// 翻译编排器。
class TranslateRunner {
  TranslateRunner({
    required this.provider,
    required this.glossary,
    TranslationValidator? validator,
    this.sourceLang = 'zh',
    this.targetLang = 'en',
    this.retryOnValidationFailure = 1,
    this.batchSize = 8,
  }) : validator = validator ?? TranslationValidator();

  final TranslationProvider provider;
  final Glossary glossary;
  final TranslationValidator validator;
  final String sourceLang;
  final String targetLang;

  /// 校验不通过时额外重试几次。文档说「自动重试一次」，所以默认 1。
  final int retryOnValidationFailure;

  /// 批量路径一次请求最多几块；<=1 强制单块。
  final int batchSize;

  /// 跑完整个队列。
  ///
  /// [onProgress] 每完成一块调用一次（用来更新 UI 进度条）。
  /// [shouldStop] 在取下一块之前调用；返回 true 立即停下，未处理的保持 pending。
  Future<TranslateRunResult> run(
    TranslateQueue queue, {
    void Function(QueueItem item, int done, int total)? onProgress,
    bool Function()? shouldStop,
  }) async {
    if (!await provider.isAvailable()) {
      return TranslateRunResult(
        translated: 0,
        failed: 0,
        skipped: queue.total,
      );
    }
    if (provider is BatchTranslationProvider && batchSize > 1) {
      return _runBatched(
        queue,
        provider as BatchTranslationProvider,
        onProgress: onProgress,
        shouldStop: shouldStop,
      );
    }

    var translated = 0;
    var failed = 0;
    while (true) {
      if (shouldStop != null && shouldStop()) break;
      final item = queue.next();
      if (item == null) break;
      final ok = await _translateSingleBlock(queue, item);
      if (ok) {
        translated += 1;
      } else {
        failed += 1;
      }
      if (onProgress != null) {
        onProgress(item, translated + failed, queue.total);
      }
    }
    return TranslateRunResult(
      translated: translated,
      failed: failed,
      skipped: 0,
    );
  }

  // ---------------------------------------------------------------------------
  // 单块路径
  // ---------------------------------------------------------------------------

  Future<bool> _translateSingleBlock(TranslateQueue queue, QueueItem item) async {
    final block = item.block;
    // 术语占位符保护：送模型前把术语换成 <tN-xxx/>，回来核对并还原（retain-pdf 做法）。
    final snapshot = glossary.snapshot();
    final protection = protectTerms(block.sourceText, snapshot);
    final req0 = TranslateRequest(
      blockId: block.id,
      sourceText: protection.text,
      kind: block.kind,
      sourceLang: sourceLang,
      targetLang: targetLang,
      glossary: snapshot,
      prevContext: _neighborText(queue, block.id, -1),
      nextContext: _neighborText(queue, block.id, 1),
    );

    var text = '';
    String? failure;
    String? feedback;
    final maxTries = 1 + retryOnValidationFailure;
    for (var attempt = 0; attempt < maxTries; attempt++) {
      final req = feedback == null
          ? req0
          : TranslateRequest(
              blockId: req0.blockId,
              sourceText: req0.sourceText,
              kind: req0.kind,
              sourceLang: req0.sourceLang,
              targetLang: req0.targetLang,
              glossary: req0.glossary,
              prevContext: req0.prevContext,
              nextContext: req0.nextContext,
              feedback: feedback,
            );
      try {
        final res = await provider.translate(req);
        String restoredText;
        if (protection.tokens.isNotEmpty) {
          final restored = restoreTerms(res.text, protection.tokens);
          if (!restored.ok) {
            failure = restored.message;
            feedback = failure;
            text = '';
            continue;
          }
          restoredText = restored.text;
        } else {
          restoredText = res.text;
        }
        text = restoredText;
        final v = validator.validate(
          source: block.sourceText,
          target: text,
          sourceLang: sourceLang,
          targetLang: targetLang,
          glossary: req.glossary,
        );
        if (v.ok) {
          failure = null;
          break;
        }
        failure = v.issues.map((e) => e.toString()).join('; ');
        feedback = failure;
      } on TranslationException catch (e) {
        failure = e.message;
        text = '';
        if (!e.retryable) break;
      } catch (e) {
        failure = e.toString();
        text = '';
      }
    }

    if (failure == null && text.trim().isNotEmpty) {
      queue.complete(block.id, text);
      return true;
    }
    queue.fail(block.id, failure ?? '译文为空', retryable: false);
    return false;
  }

  // ---------------------------------------------------------------------------
  // 批量路径（retain-pdf 的 item_id JSON 协议）
  // ---------------------------------------------------------------------------

  Future<TranslateRunResult> _runBatched(
    TranslateQueue queue,
    BatchTranslationProvider batchProvider, {
    void Function(QueueItem item, int done, int total)? onProgress,
    bool Function()? shouldStop,
  }) async {
    var translated = 0;
    var failed = 0;
    final lastIssue = <String, String>{};

    while (true) {
      if (shouldStop != null && shouldStop()) break;
      final batch = queue.nextBatch(batchSize);
      if (batch.isEmpty) break;

      final snap = glossary.snapshot();
      final protections = <String, TermProtection>{};
      final reqItems = <BatchTranslateItem>[];
      for (final it in batch) {
        final p = protectTerms(it.block.sourceText, snap);
        protections[it.block.id] = p;
        reqItems.add(BatchTranslateItem(
          id: it.block.id,
          text: p.text,
          kind: it.block.kind.name,
        ));
      }
      final fb = <String>[
        for (final it in batch)
          if (lastIssue[it.block.id] != null)
            'item ' + it.block.id + ': ' + lastIssue[it.block.id]!,
      ];

      BatchParseResult parsed;
      try {
        parsed = await batchProvider.translateBatch(BatchTranslateRequest(
          items: reqItems,
          sourceLang: sourceLang,
          targetLang: targetLang,
          glossary: snap,
          feedback: fb.isEmpty ? null : fb.join('\n'),
        ));
      } on TranslationException catch (e) {
        for (final it in batch) {
          queue.fail(it.block.id, e.message, retryable: e.retryable);
          lastIssue[it.block.id] = e.message;
          if (it.state == QueueState.failed) {
            failed += 1;
            if (onProgress != null) onProgress(it, translated + failed, queue.total);
          }
        }
        continue;
      } catch (e) {
        for (final it in batch) {
          queue.fail(it.block.id, e.toString(), retryable: true);
          lastIssue[it.block.id] = e.toString();
          if (it.state == QueueState.failed) {
            failed += 1;
            if (onProgress != null) onProgress(it, translated + failed, queue.total);
          }
        }
        continue;
      }

      if (parsed.error != null) {
        // 整批协议失败：这一批退回单块路径（单个请求更容易把模型拉回正轨）。
        for (final it in batch) {
          final ok = await _translateSingleBlock(queue, it);
          if (ok) {
            translated += 1;
            lastIssue.remove(it.block.id);
          } else {
            failed += 1;
          }
          if (onProgress != null) onProgress(it, translated + failed, queue.total);
        }
        continue;
      }

      for (final it in batch) {
        final id = it.block.id;
        final prot = protections[id]!;
        var ok = false;
        String? issue;
        if (!parsed.translations.containsKey(id)) {
          issue = '批量响应缺少该 item';
        } else {
          final decision = parsed.decisions[id] ?? 'translate';
          final rawText = parsed.translations[id] ?? '';
          if (decision == 'keep_origin') {
            queue.complete(id, it.block.sourceText);
            ok = true;
          } else {
            final restored = restoreTerms(rawText, prot.tokens);
            if (!restored.ok) {
              issue = restored.message;
            } else {
              final v = validator.validate(
                source: it.block.sourceText,
                target: restored.text,
                sourceLang: sourceLang,
                targetLang: targetLang,
                glossary: snap,
              );
              if (v.ok && restored.text.trim().isNotEmpty) {
                queue.complete(id, restored.text);
                ok = true;
              } else {
                issue = v.ok ? '译文为空' : v.issues.map((e) => e.toString()).join('; ');
              }
            }
          }
        }
        if (ok) {
          translated += 1;
          lastIssue.remove(id);
        } else {
          queue.fail(id, issue ?? '译文为空', retryable: true);
          lastIssue[id] = issue ?? '译文为空';
          if (it.state == QueueState.failed) failed += 1;
        }
        if (onProgress != null) onProgress(it, translated + failed, queue.total);
      }
    }

    return TranslateRunResult(
      translated: translated,
      failed: failed,
      skipped: 0,
    );
  }

/// 收尾补译：扫 queue 里 failed 的块，最多 [maxItems] 个，逐个走单块路径重试。
  /// 仍失败记死信（state 保持 failed）；超过预算的计入 skippedByBudget。
  Future<FinalizationSummary> recoverFailed(
    TranslateQueue queue, {
    int maxItems = 64,
  }) async {
    final failedItems =
        queue.items.where((e) => e.state == QueueState.failed).toList();
    if (failedItems.isEmpty) {
      return FinalizationSummary(
        attempted: 0,
        recovered: 0,
        deadLetter: 0,
        skippedByBudget: 0,
      );
    }
    if (!await provider.isAvailable()) {
      return FinalizationSummary(
        attempted: 0,
        recovered: 0,
        deadLetter: 0,
        skippedByBudget: failedItems.length,
      );
    }
    final take = failedItems.length > maxItems ? maxItems : failedItems.length;
    var recovered = 0;
    var dead = 0;
    for (var i = 0; i < take; i++) {
      final item = failedItems[i];
      item.state = QueueState.running;
      item.attempts = 1;
      final ok = await _translateSingleBlock(queue, item);
      if (ok) {
        recovered += 1;
      } else {
        dead += 1;
      }
    }
    return FinalizationSummary(
      attempted: take,
      recovered: recovered,
      deadLetter: dead,
      skippedByBudget: failedItems.length - take,
    );
  }

  /// 相邻块的原文，用于「防断句」上下文。没有就返回 null。
  String? _neighborText(TranslateQueue queue, String id, int delta) {
    final items = queue.items;
    final idx = items.indexWhere((e) => e.block.id == id);
    if (idx < 0) return null;
    final j = idx + delta;
    if (j < 0 || j >= items.length) return null;
    final t = items[j].block.sourceText.trim();
    return t.isEmpty ? null : t;
  }
}
