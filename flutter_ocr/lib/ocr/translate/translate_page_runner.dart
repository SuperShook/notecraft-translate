import 'dart:typed_data';

import 'translate_page_session.dart';
import 'translate_plan.dart';
import 'zh_simplified.dart';

/// 页级计划执行器：把 P0-b 计划层 + P0-c 门槛串成一次「按页」执行（照 PaperBridge fulltext.ts 的页流程）。
///
/// 依赖注入以便离屏单测、不绑定具体模型/渲染器：
///  - [translate]：翻译单个 item（item.text 含 {vN} 占位；返回 null/空 = 该 item 失败，留待下次重试）
///  - [render]：在 applyPlanTranslations 之后把整页排成单页 PDF 字节（null/空 = 排不进 → skipped）
///
/// 顺序：逐 item 翻译（缓存命中不调模型）→ maybeRenderPage 页级门槛（未齐只报进度、不渲染）→
/// onState(running) → repairTranslations 重译一次 → 逐项再 checkItem（不合格清空、保留原文；照 PB
/// renderInFrame :1277-1284）→ applyPlanTranslations → render → bytes 空 → skipped；异常 → error。
/// 取消异常（abort/cancel）不吞，直接 rethrow。
class PlannedPageOutcome {
  PlannedPageOutcome({
    required this.state,
    required this.raw,
    required this.rendered,
    List<Object?>? errors,
    this.pendingRepair = const <int>[],
  }) : errors = errors ?? <Object?>[];

  final PageState state;

  /// 与 plan.items 对齐的译文（空串 = 未译/失败/校验不合格被保留原文）。
  final List<String> raw;
  final bool rendered;

  /// 与 plan.items 对齐的翻译异常（null = 无异常）。调用方据此区分「未译」与「翻译失败」。
  final List<Object?> errors;

  /// 首轮快速通道下未通过校验/缺失的 item 下标：页面已按可取译文先出页，
  /// 这些块交给后台 repair（修好后重渲该页）。空 = 没有待修补项。
  final List<int> pendingRepair;
}

bool _defaultIsCancelled(Object error) {
  final s = error.toString().toLowerCase();
  return s.contains('aborterror') ||
      s.contains('cancelled') ||
      s.contains('canceled') ||
      s.contains('cancel');
}

Future<PlannedPageOutcome> runPlannedPage({
  required PagePlan plan,
  List<String?>? cachedRaw,
  required Future<String?> Function(TranslateItem item, String source)
  translate,
  required Future<Uint8List?> Function(PagePlan plan, List<String> raw) render,
  String? targetLang,
  bool incomingReady = false,
  PageState? current,
  bool rendering = false,
  bool force = false,
  void Function(int index, TranslateItem item, int done, int total)? onItem,
  void Function(int index, TranslateItem item, Object error)? onItemError,
  void Function(PageState state)? onState,
  bool Function(Object error)? isCancelled,

  /// 批量重译失败项（照 PaperBridge repairTranslations 分组批量）：给了一次把
  /// 所有不过校验的 item 合成一个批量请求；null → 旧的逐项 retranslate。
  Future<Map<int, String>> Function(
    List<int> indices,
    List<TranslateItem> items,
    List<CheckResult> checks,
  )?
  repairBatch,

  /// 句组批量重译（长段校验失败时的回退）：一次拿回该块各句的译文（与 sentences 同序）；
  /// 返回 null = 批量失败/不完整 → 回退逐句单条。null 回调 = 没有该能力（直接逐句）。
  Future<List<String?>?> Function(TranslateItem item, List<String> sentences)?
  sentenceBatch,

  /// 首轮快速通道：只做第一批翻译 + 本地校验，绝不在这里跑网络修补（repairBatch /
  /// 逐句重译都会拖几十秒到两分钟，整页空白等待）。未通过校验的块有中文就宽松先出页、
  /// 没有就留空（原位保留原文），下标放进 pendingRepair 交给宿主后台 repair。
  bool firstPassOnly = false,

  /// 协作式取消：每个 item 翻译前、repair 前、排版前检查；返回 false → 抛 StateError('cancelled')。
  bool Function()? shouldContinue,

  /// 调试日志回调（宿主接到自己的 Log）：每个块送译/校验/失败出口都打一条。
  void Function(String msg)? onLog,
}) async {
  final errors = List<Object?>.filled(plan.items.length, null);
  bool cancelled(Object e) => (isCancelled ?? _defaultIsCancelled)(e);
  final raw = <String>[
    for (var k = 0; k < plan.items.length; k++)
      (k < (cachedRaw?.length ?? 0) ? (cachedRaw![k] ?? '') : '').trim(),
  ];
  var doneCount = raw.where((t) => t.isNotEmpty).length;
  final List<int> pendingRepair = <int>[];

  void checkContinue() {
    final bool Function()? sc = shouldContinue;
    if (sc != null && !sc()) {
      throw StateError('cancelled');
    }
  }

  // 1) 逐 item 翻译缺失项（缓存命中不调模型）；取消异常 rethrow，其余记入 errors 并回调
  for (var k = 0; k < plan.items.length; k++) {
    final item = plan.items[k];
    if (raw[k].isNotEmpty) {
      // 已有译文（缓存/批量预译）：也走一次进度回调，进度条不是从 0 一直停着。
      onItem?.call(k, item, doneCount, plan.items.length);
      continue;
    }
    if (firstPassOnly) {
      // 首轮快速通道：缺译的块不在关键路径上逐条单发（16 条 × 4s = 1 分钟），
      // 留到后台修补；本页先用已有译文的块出页。
      onItem?.call(k, item, doneCount, plan.items.length);
      continue;
    }
    checkContinue();
    String? t;
    try {
      t = await translate(item, item.text);
    } catch (e) {
      if (cancelled(e)) rethrow;
      errors[k] = e;
      onItemError?.call(k, item, e);
      t = null;
    }
    if (t != null && t.trim().isNotEmpty) {
      raw[k] = t.trim();
      doneCount++;
    } else {
      onLog?.call(
        'TRANS-FAIL-SINGLE block=' +
            item.block.id +
            ' err=' +
            (errors[k]?.toString() ?? 'empty'),
      );
    }
    onItem?.call(k, item, doneCount, plan.items.length);
  }

  // 2) 页级门槛：整页 item 译文齐才进入排版（普通模式）；首轮快速通道下允许部分译文
  //    先出页（未译/待修补块原位保留原文），不把整页晾着等修补。
  final bool incomingOnlyPage = plan.items.isEmpty && plan.incoming != null;
  if (plan.items.isEmpty && plan.incoming == null) {
    final st = PageState(status: PageStatus.skipped);
    onState?.call(st);
    return PlannedPageOutcome(
      state: st,
      raw: raw,
      rendered: false,
      errors: errors,
    );
  }
  if (plan.skipped != null) {
    if (current?.status == PageStatus.skipped) {
      return PlannedPageOutcome(
        state: current!,
        raw: raw,
        rendered: false,
        errors: errors,
        pendingRepair: pendingRepair,
      );
    }
    final st = PageState(status: PageStatus.skipped, msg: plan.skipped);
    onState?.call(st);
    return PlannedPageOutcome(
      state: st,
      raw: raw,
      rendered: false,
      errors: errors,
    );
  }
  if (incomingOnlyPage && !incomingReady) {
    final st = PageState(status: PageStatus.queued, done: 0, total: 1);
    onState?.call(st);
    return PlannedPageOutcome(
      state: st,
      raw: raw,
      rendered: false,
      errors: errors,
    );
  }
  if (firstPassOnly) {
    final int nonEmpty = incomingOnlyPage
        ? 1
        : raw.where((t) => t.trim().isNotEmpty).length;
    if (!incomingOnlyPage && nonEmpty == 0) {
      final st = PageState(
        status: PageStatus.queued,
        done: 0,
        total: plan.items.length,
      );
      onState?.call(st);
      return PlannedPageOutcome(
        state: st,
        raw: raw,
        rendered: false,
        errors: errors,
      );
    }
    onState?.call(
      PageState(
        status: PageStatus.running,
        done: nonEmpty,
        total: incomingOnlyPage ? 1 : plan.items.length,
        msg: '排版中…',
      ),
    );
  } else {
    final decision = maybeRenderPage(
      plan,
      raw,
      current: current,
      rendering: rendering,
      force: force,
      incomingReady: incomingReady,
    );
    if (!decision.render) {
      final (done, total) = pageProgress(plan, raw);
      final PageState state;
      if (decision.publish != null) {
        state = decision.publish!;
      } else if (current != null) {
        state = current.copyWith(done: done, total: total);
      } else {
        state = PageState(status: PageStatus.queued, done: done, total: total);
      }
      return PlannedPageOutcome(
        state: state,
        raw: raw,
        rendered: false,
        errors: errors,
      );
    }
    onState?.call(decision.publish!);
  }
  checkContinue();

  if (!firstPassOnly) {
    // 3) 整页齐后：校验 + 不合格重译一次（PB 在排版任务里跑 repairTranslations；identical 不重试）。
    //    repair 期间的非取消异常同样记入 errors[k] 并回调 onItemError（可观测性：区分「未译」与「重试失败」）。
    //    有 repairBatch 时把所有不过校验的项合并成一个批量请求（逐项单发请求在慢接口上
    //    每项 10-40s，8 项就要几分钟）。
    if (repairBatch != null) {
      final List<int> failing = <int>[];
      final List<CheckResult> checks = <CheckResult>[];
      for (var k = 0; k < plan.items.length && k < raw.length; k++) {
        if (raw[k].trim().isEmpty) continue;
        final r = checkItem(plan.items[k], raw[k], targetLang: targetLang);
        if (r.ok) continue;
        onLog?.call(
          'CHECK-FAIL stage=pre-repair block=' +
              plan.items[k].block.id +
              ' status=' +
              r.status +
              ' detail=' +
              r.detail +
              ' srcLen=' +
              plan.items[k].text.length.toString() +
              ' trLen=' +
              raw[k].length.toString(),
        );
        // 只有「译文==原文」（缩写等正常保留）才不修；identical 的另一支是
        // 'no Chinese in the translation'（模型拒答/返回英文拒绝消息），必须进 repair。
        if (r.status == 'identical' &&
            r.detail == 'translation equals the original' &&
            identicalTranslationAcceptable(plan.items[k].text)) {
          continue;
        }
        failing.add(k);
        checks.add(r);
      }
      if (failing.isNotEmpty) {
        try {
          final Map<int, String> got = await repairBatch(
            failing,
            <TranslateItem>[for (final k in failing) plan.items[k]],
            checks,
          );
          for (final e in got.entries) {
            final k = e.key;
            if (k < 0 || k >= plan.items.length) continue;
            final r2 = checkItem(
              plan.items[k],
              e.value,
              targetLang: targetLang,
            );
            if (r2.ok) {
              raw[k] = r2.text;
              onLog?.call('TRANS-REPAIR-OK block=' + plan.items[k].block.id);
            } else {
              onLog?.call(
                'CHECK-FAIL stage=post-repair block=' +
                    plan.items[k].block.id +
                    ' status=' +
                    r2.status +
                    ' detail=' +
                    r2.detail +
                    ' srcLen=' +
                    plan.items[k].text.length.toString() +
                    ' trLen=' +
                    e.value.length.toString(),
              );
            }
          }
        } catch (e) {
          if (cancelled(e)) rethrow;
          // 批量 repair 失败不拦页：保持原 raw，后面逐项再校验（不合格的保留原文）。
        }
      }
    } else {
      await repairTranslations(plan, raw, (item, check, hint) async {
        try {
          return await translate(item, item.text);
        } catch (e) {
          if (cancelled(e)) rethrow;
          final k = plan.items.indexWhere((it) => identical(it, item));
          if (k >= 0 && k < errors.length) {
            errors[k] = e;
            onItemError?.call(k, item, e);
          }
          return null;
        }
      }, targetLang: targetLang);
    }
  }

  // 4) 最终校验 + 失败出口（v3 Step 2：不允许空译悄悄发生）
  //    ① lenient checkItem 通过 → 用；② 仍失败 → 纯文本且 ≥2 句时按句重译再校验；
  //    ③ 仍失败 → 宽松接受（非空、非原文、中文有汉字；繁体→简体兜底）；④ 最后才保留原文并记日志。
  for (var k = 0; k < plan.items.length; k++) {
    if (raw[k].isEmpty) {
      if (firstPassOnly) pendingRepair.add(k);
      continue;
    }
    final TranslateItem item = plan.items[k];
    final String id = item.block.id;
    final CheckResult r = checkItem(
      item,
      raw[k],
      targetLang: targetLang,
      lenient: true,
    );
    if (r.ok) {
      raw[k] = r.text;
      onLog?.call(
        'TRANS block=' +
            id +
            ' status=ok srcLen=' +
            item.text.length.toString() +
            ' trLen=' +
            raw[k].length.toString(),
      );
      continue;
    }
    // 仅「译文与原文相同」的原样情况（缩写 GDP、xvii…）算通过 —— 保留原文等价。
    // 但 identical 还有一种是 'no Chinese in the translation'（模型拒答/英文改写）：
    // 那不是好消息，必须走下面的重译/宽松/保留原文，否则会把 API 的拒绝消息
    // （'The request was rejected because it was considered high risk'）当成译文
    // 存进 store 并画到页上（20:47 p13_b3 srcLen=185 trLen=60 实证）。
    if (r.status == 'identical' &&
        r.detail == 'translation equals the original' &&
        identicalTranslationAcceptable(item.text)) {
      onLog?.call('TRANS block=' + id + ' status=identical');
      continue;
    }
    onLog?.call(
      'CHECK-FAIL stage=final block=' +
          id +
          ' status=' +
          r.status +
          ' detail=' +
          r.detail +
          ' srcLen=' +
          item.text.length.toString() +
          ' trLen=' +
          raw[k].length.toString(),
    );
    if (firstPassOnly) {
      // 首轮快速通道：有中文的宽松接受先出页；否则留空（原位保留原文）。
      // 不管采用哪种，这一块都进 pendingRepair 交给后台修补（修好后重渲该页）。
      final String? relaxedFast = _bestEffortText(item, raw[k], targetLang);
      if (relaxedFast != null) {
        raw[k] = relaxedFast;
        onLog?.call(
          'KEEP-BESTEFFORT block=' +
              id +
              ' prevStatus=' +
              r.status +
              ' deferred=true',
        );
      } else {
        raw[k] = '';
        onLog?.call('DEFER-REPAIR block=' + id + ' status=' + r.status);
      }
      pendingRepair.add(k);
      continue;
    }
    // ① 逐句重译（只对无样式标签/占位符的纯文本、且 ≥2 句）
    String? fixed;
    if (!item.text.contains('<s') && !item.text.contains('{v')) {
      final List<String> sents = _splitSentences(item.text);
      if (sents.length >= 2) {
        final List<String> parts = <String>[];
        var okAll = false;
        // 先走句组批量（10 句 = 1–2 个批量请求，而不是 10 次串行单条）；失败再回退逐句。
        if (sentenceBatch != null) {
          checkContinue();
          List<String?>? got;
          try {
            got = await sentenceBatch(item, sents);
          } catch (e) {
            if (cancelled(e)) rethrow;
            got = null;
          }
          if (got != null && got.length == sents.length) {
            okAll = true;
            for (final String? t in got) {
              if (t == null || t.trim().isEmpty) {
                okAll = false;
                break;
              }
              parts.add(t.trim());
            }
            if (okAll) {
              onLog?.call(
                'SENTENCE-BATCH block=' +
                    id +
                    ' sents=' +
                    sents.length.toString(),
              );
            } else {
              parts.clear();
            }
          }
        }
        if (!okAll) {
          parts.clear();
          okAll = true;
          for (final String s in sents) {
            checkContinue();
            String? t;
            try {
              t = await translate(item, s);
            } catch (e) {
              if (cancelled(e)) rethrow;
              t = null;
            }
            if (t == null || t.trim().isEmpty) {
              okAll = false;
              break;
            }
            parts.add(t.trim());
          }
        }
        if (okAll && parts.isNotEmpty) {
          final String joined = parts.join(' ');
          final CheckResult r3 = checkItem(
            item,
            joined,
            targetLang: targetLang,
            lenient: true,
          );
          if (r3.ok) {
            fixed = r3.text;
            onLog?.call(
              'RETRY-SENTENCES-OK block=' +
                  id +
                  ' sents=' +
                  sents.length.toString(),
            );
          } else {
            onLog?.call(
              'CHECK-FAIL stage=sentence-retry block=' +
                  id +
                  ' status=' +
                  r3.status +
                  ' detail=' +
                  r3.detail,
            );
          }
        }
      }
    }
    if (fixed != null) {
      raw[k] = fixed;
      continue;
    }
    // ② 宽松接受：有中文、不等于原文 → 画出来（数字/长度可能有瑕疵，但不再空着晾英文）
    final String? relaxed = _bestEffortText(item, raw[k], targetLang);
    if (relaxed != null) {
      raw[k] = relaxed;
      onLog?.call('KEEP-BESTEFFORT block=' + id + ' prevStatus=' + r.status);
      continue;
    }
    // ③ 保留原文
    raw[k] = '';
    onLog?.call('KEEP-ORIGIN block=' + id + ' status=' + r.status);
  }

  // 5) 写回译文 → 排版：bytes 空 → skipped；异常 → error
  final bool incomingOnly = plan.items.isEmpty && plan.incoming != null;
  final int totalCount = incomingOnly ? 1 : plan.items.length;
  final int doneVal = incomingOnly ? 1 : raw.where((t) => t.isNotEmpty).length;
  checkContinue();
  try {
    applyPlanTranslations(plan, raw, targetLang: targetLang);
    final bytes = await render(plan, raw);
    if (bytes == null || bytes.isEmpty) {
      final st = PageState(
        status: PageStatus.skipped,
        done: doneVal,
        total: totalCount,
        msg: '这一页的译文都无法安全排入版面，保留原文',
      );
      onState?.call(st);
      return PlannedPageOutcome(
        state: st,
        raw: raw,
        rendered: false,
        errors: errors,
      );
    }
    final st = PageState(
      status: PageStatus.done,
      done: doneVal,
      total: totalCount,
      bytes: bytes,
    );
    onState?.call(st);
    return PlannedPageOutcome(
      state: st,
      raw: raw,
      rendered: true,
      errors: errors,
      pendingRepair: pendingRepair,
    );
  } catch (e) {
    if (cancelled(e)) rethrow;
    final st = PageState(
      status: PageStatus.error,
      done: doneVal,
      total: totalCount,
      msg: '排版失败：' + e.toString(),
    );
    onState?.call(st);
    return PlannedPageOutcome(
      state: st,
      raw: raw,
      rendered: false,
      errors: errors,
      pendingRepair: pendingRepair,
    );
  }
}

/// 本地分句（逐句重译用）：按句末标点 + 空白切；中文无空格不切（保持整段）。
/// 公开给宿主后台修补（与 runner 内部同一分句口径）。
List<String> splitSentences(String text) => _splitSentences(text);

List<String> _splitSentences(String text) {
  final String t = text.trim();
  if (t.isEmpty) return const <String>[];
  final List<String> parts = t.split(RegExp(r'(?<=[.!?。！？])\s+'));
  return <String>[
    for (final String p in parts)
      if (p.trim().isNotEmpty) p.trim(),
  ];
}

/// 失败出口的最后一步兜底：译文非空、不等于原文、（中文目标）含汉字 → 可用；
/// 繁体字顺手规范成简体。返回 null 表示「确实不能用，保留原文」。
String? _bestEffortText(TranslateItem item, String text, String? targetLang) {
  var t = text.trim();
  if (t.isEmpty) return null;
  final String plain = t.replaceAll(RegExp(r'</?s\d+>'), '').trim();
  if (plain.isEmpty) return null;
  final String srcPlain = item.text
      .replaceAll(RegExp(r'</?s\d+>|\{v\d+\}'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (srcPlain.isNotEmpty && plain.toLowerCase() == srcPlain.toLowerCase()) {
    return null;
  }
  if ((targetLang ?? '').startsWith('zh')) {
    if (hasTraditionalChinese(t)) t = toSimplifiedChinese(t);
    if (!RegExp(r'[\u4e00-\u9fff]').hasMatch(t)) return null;
  }
  return t;
}
