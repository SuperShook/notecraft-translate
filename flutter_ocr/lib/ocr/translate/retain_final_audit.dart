// retain_final_audit.dart —— 移植 retain-pdf fit-model/passes/final-audit.js（对齐 5258c8a 后的三点复核）：
// scanIndex 顺序推进；strict 时「源首行撞到上方候选 blocker」责任转移；repairs 计数含触发 guard 的那次
// （repairs > 192 → exhausted + 'FINAL collision guard'，scanIndex++）；继承正文（bodyInherited）font-first
// （先 -.25 字号，不走 firstLineTop）；阈值用 .001；修复写 fitLabel 'FINAL collision backoff'。
library;

import 'dart:math' as math;

import 'retain_collision.dart';
import 'retain_geometry.dart';
import 'retain_tuning.dart';

const int kFinalAuditMaxRepairsPerNode = 192;
const double kFinalAuditMinFont = 4.8;
const double kBodyMinLineRatio = 1.02;
const double kOtherMinLineRatio = 0.98;
const double kFinalAuditEps = 0.001;

/// ALLOW_INHERITED_BODY_FONT_BACKOFF=true（constants.js:33）：继承正文可像非 body 一样缩字号（font-first）。
const bool kAllowInheritedBodyFontBackoff = true;

const String kFitLabelBackoff = 'FINAL collision backoff';
const String kFitLabelGuard = 'FINAL collision guard';

class RetainFinalAuditResult {
  const RetainFinalAuditResult({
    required this.exhausted,
    required this.repairs,
    required this.repairsByNode,
    required this.fitLabels,
  });
  final List<String> exhausted;

  /// 总修复尝试次数（含触发 guard 的那一次，与 repairCounts 同口径）。
  final int repairs;
  final Map<String, int> repairsByNode;
  final Map<String, String> fitLabels;
}

/// Select.finalAudit：stream 且 flowKind ∈ {text, ref_text}。
bool _isFinalAuditStream(RetainTuningNode n) =>
    n.kind == 'stream' && (n.flowKind == 'text' || n.flowKind == 'ref_text');

bool _hasTextRects(RetainTuningNode n) => n.geometry.text.isNotEmpty;

/// final-audit 候选 selector（run.js / final-audit.js）：
/// strict = finalAudit streams + 有 text 的非 formula block；非 strict = 只 streams。
List<RetainTuningNode> retainFinalAuditCandidates(
  List<RetainTuningNode> nodes, {
  required bool strict,
}) {
  return <RetainTuningNode>[
    for (final n in nodes)
      if (_isFinalAuditStream(n) ||
          (strict && n.kind == 'block' && !n.isFormula && _hasTextRects(n)))
        n,
  ];
}

List<RetainCollisionNode> _coll(List<RetainTuningNode> nodes) =>
    <RetainCollisionNode>[
      for (final n in nodes)
        RetainCollisionNode(
          id: n.id,
          geometry: n.geometry,
          retainUnsettled: n.retainUnsettled,
          styleKind: n.styleKind,
          pageHeight: n.pageHeight,
          fitBandRatio: n.fitBandRatio,
        ),
    ];

/// final-audit：nodes 是候选（调用方可先用 [retainFinalAuditCandidates] 过滤；屏障池 = 整页 nodes，
/// 未进候选的节点作为屏障仍参与 collision）。strict：允许把责任转移给上方 blocker。
RetainFinalAuditResult retainFinalAudit(
  List<RetainTuningNode> nodes, {
  required double pageWidth,
  required double pageHeight,
  bool strict = true,
  List<RetainTuningNode>? barrierPool,
}) {
  final List<RetainTuningNode> pool = barrierPool ?? nodes;
  final Set<String> candidateIds = <String>{for (final n in nodes) n.id};
  final exhausted = <String>{};
  final repairs = <String, int>{};
  final labels = <String, String>{};
  var total = 0;
  var scanIndex = 0;
  var guardRounds = 0;
  while (scanIndex < nodes.length) {
    if (++guardRounds > 20000) break;
    final RetainTuningNode candidate = nodes[scanIndex];
    if (exhausted.contains(candidate.id)) {
      scanIndex++;
      continue;
    }
    // 每次都用最新 geometry 重建（applyStyle 替换 geometry 对象）。
    final RetainCollisionHit? hit = retainTextCollisionDetails(
      _coll(<RetainTuningNode>[candidate]),
      pageWidth: pageWidth,
      pageHeight: pageHeight,
      includeGroupPeers: true,
      barrierPool: _coll(pool),
    );
    if (hit == null) {
      scanIndex++;
      continue;
    }

    RetainTuningNode src = candidate;
    final String? blockerId = hit.blockerId;
    // strict blocker 责任转移（final-audit.js:69-75）：源首行 ink 撞到「上方」且在本轮候选内、
    // 未 exhausted 的 blocker → 改修 blocker（不递增 scanIndex，下一轮重检同一 candidate）。
    if (strict &&
        blockerId != null &&
        blockerId != candidate.id &&
        !exhausted.contains(blockerId) &&
        candidateIds.contains(blockerId)) {
      final RetainTuningNode blocker = nodes.firstWhere(
        (n) => n.id == blockerId,
      );
      if (blocker.geometry.box.top < src.geometry.box.top) {
        double firstTop = double.infinity;
        for (final RetainRect r in src.geometry.text) {
          if (r.top < firstTop) firstTop = r.top;
        }
        if (hit.rect.top <= firstTop + 1e-6) src = blocker;
      }
    }

    final int attempts = (repairs[src.id] ?? 0) + 1;
    repairs[src.id] = attempts;
    total += 1;
    if (attempts > kFinalAuditMaxRepairsPerNode) {
      // final-audit.js:77-84：guard 无条件 scanIndex++（即使 source 是被转移的上方 blocker）。
      exhausted.add(src.id);
      labels[src.id] = kFitLabelGuard;
      src.fit = RetainFitState(
        stopReason: src.fit.stopReason,
        fitLabel: kFitLabelGuard,
      );
      scanIndex++;
      continue;
    }

    final bool isBodyKind = src.styleKind == 'body_text' || src.isBodyText;
    final bool isInheritedBodyText = isBodyKind && src.bodyInherited;
    final bool isBodyText =
        isBodyKind && (!isInheritedBodyText || !kAllowInheritedBodyFontBackoff);
    final double minRatio = isBodyText ? kBodyMinLineRatio : kOtherMinLineRatio;
    final double minFont = kFinalAuditMinFont;
    // collision.rect 属于 collision.source（=candidate）；责任转移给上方 blocker 后不判首行。
    final bool firstLineTopCollision =
        !isBodyText &&
        src.id == candidate.id &&
        hit.rect.top < src.geometry.box.top - 1.0;

    if (kAllowInheritedBodyFontBackoff &&
        isInheritedBodyText &&
        src.fontSize > minFont + kFinalAuditEps) {
      // 继承正文 font-first：先退字号，不走 firstLineTop 加行距。
      src.applyStyle(math.max(minFont, src.fontSize - 0.25), src.lineRatio);
    } else if (firstLineTopCollision && src.lineRatio < 1.85 - kFinalAuditEps) {
      src.applyStyle(src.fontSize, math.min(1.85, src.lineRatio + 0.025));
    } else if (src.lineRatio > minRatio + kFinalAuditEps) {
      src.applyStyle(src.fontSize, math.max(minRatio, src.lineRatio - 0.025));
    } else if (isBodyText) {
      exhausted.add(src.id);
      scanIndex++;
      continue;
    } else if (src.fontSize > minFont + kFinalAuditEps) {
      src.applyStyle(math.max(minFont, src.fontSize - 0.25), src.lineRatio);
    } else {
      exhausted.add(src.id);
      scanIndex++;
      continue;
    }
    labels[src.id] = kFitLabelBackoff;
    src.fit = RetainFitState(
      stopReason: src.fit.stopReason,
      fitLabel: kFitLabelBackoff,
    );
    // 不递增 scanIndex：下一轮重检同一 candidate。
  }
  return RetainFinalAuditResult(
    exhausted: exhausted.toList(),
    repairs: total,
    repairsByNode: Map<String, int>.unmodifiable(repairs),
    fitLabels: Map<String, String>.unmodifiable(labels),
  );
}
