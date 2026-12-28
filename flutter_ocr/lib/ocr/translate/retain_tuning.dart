// retain_tuning.dart —— 移植 retain-pdf fit-model tuning.js 的共享组变量版本：
// capBodyNodes（逐节点）/ tuneNodes（共享 fontSize/lineRatio：初始回退先 ratio 再 font →
// 字号增长 → 行距增长）/ continueUnderfilled（正文统一增长，碰撞只降碰撞源 lineRatio、只重检源）。
// 依据验收窗口复核（38 tests 之后的 1–4 必修项）。
library;

import 'dart:math' as math;

import 'retain_collision.dart';
import 'retain_geometry.dart';

double retainRound2(double v) => (v * 100).roundToDouble() / 100;
double retainRound3(double v) => (v * 1000).roundToDouble() / 1000;

class RetainFitState {
  const RetainFitState({this.stopReason, this.collisionSource, this.fitLabel});
  final String? stopReason;
  final String? collisionSource;

  /// 原库 fit.fitLabel：诊断标签（如 'FINAL collision backoff' / 'FINAL collision guard'）。
  final String? fitLabel;
}

typedef RetainRelayout =
    RetainNodeGeometry Function(double fontSize, double lineRatio);

class RetainTuningNode {
  RetainTuningNode({
    required this.id,
    required this.geometry,
    required this.baseFont,
    required this.baseLineRatio,
    double? fontSize,
    double? lineRatio,
    this.fontCap,
    this.lineRatioCap,
    this.styleKind = '',
    this.flowKind = '',
    this.type = '',
    this.kind = '',
    this.layoutKind = '',
    this.isFormula = false,
    this.isBodyText = false,
    this.bodyInherited = false,
    this.pageHeight,
    this.fitBandRatio,
    this.retainUnsettled = false,
    this.relayout,
  }) : fontSize = fontSize ?? baseFont,
       lineRatio = lineRatio ?? baseLineRatio;

  final String id;
  RetainNodeGeometry geometry;
  final double baseFont;
  final double baseLineRatio;
  double fontSize;
  double lineRatio;
  double? fontCap;
  double? lineRatioCap;
  final String styleKind;
  final String flowKind;
  final String type;

  /// 'stream' | 'block'（原库 node.kind，用于 final-audit 候选 selector）。
  final String kind;
  final String layoutKind;

  /// block 是否公式（公式不进 strict 审计候选）。
  final bool isFormula;
  final bool isBodyText;

  /// 继承正文（retain-smoothing 的 short-body 继承）：ALLOW_INHERITED_BODY_FONT_BACKOFF=true
  /// 时可按非 body 一样缩字号。
  final bool bodyInherited;
  final double? pageHeight;
  final double? fitBandRatio;
  final bool retainUnsettled;
  final RetainRelayout? relayout;
  RetainFitState fit = const RetainFitState();

  void applyStyle(double f, double r) {
    fontSize = retainRound2(f);
    lineRatio = retainRound3(r);
    final RetainRelayout? rl = relayout;
    if (rl != null) geometry = rl(fontSize, lineRatio);
  }
}

class RetainTuningOptions {
  const RetainTuningOptions({
    this.step = 0.5,
    this.minFont,
    this.maxFont = 13,
    this.lineStep = 0.04,
    this.minLineRatio = 1.0,
    this.maxLineRatio = 1.45,
    this.allowOverflow = false,
    this.stopWhenFilled = true,
    this.coupleFontAndLine = false,
    this.avoidBlockOverlap = true,
    this.enforceInitialCollisionBackoff = false,
    this.startFromMinimum = false,
    this.skipLineExpansionAfterFontCollision = false,
    this.minTextFillRatio = 0.85,
    this.collisionMinLineRatio = 1.02,
    this.includeGroupPeers = true,
  });
  final double step;

  /// null → max(4.8, baseFont * 0.55)（tuning.js:88）。
  final double? minFont;
  final double maxFont;
  final double lineStep;
  final double minLineRatio;
  final double maxLineRatio;
  final bool allowOverflow;
  final bool stopWhenFilled;
  final bool coupleFontAndLine;
  final bool avoidBlockOverlap;
  final bool enforceInitialCollisionBackoff;
  final bool startFromMinimum;
  final bool skipLineExpansionAfterFontCollision;
  final double minTextFillRatio;
  final double collisionMinLineRatio;
  final bool includeGroupPeers;
}

/// applyGroup（tuning.js）：font/ratio 各按 cap 截断后 round2/round3 写回并重建几何。
void retainApplyGroup(List<RetainTuningNode> nodes, double font, double ratio) {
  for (final n in nodes) {
    final double f = (n.fontCap != null && n.fontCap!.isFinite)
        ? math.min(font, n.fontCap!)
        : font;
    final double r = (n.lineRatioCap != null && n.lineRatioCap!.isFinite)
        ? math.min(ratio, n.lineRatioCap!)
        : ratio;
    n.applyStyle(f, r);
  }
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

RetainCollisionHit? _hit(
  List<RetainTuningNode> sources,
  List<RetainTuningNode> pool,
  double pageW,
  double pageH, {
  bool includeGroupPeers = true,
}) => retainTextCollisionDetails(
  _coll(sources),
  pageWidth: pageW,
  pageHeight: pageH,
  includeGroupPeers: includeGroupPeers,
  barrierPool: _coll(pool),
);

/// capBodyNodes（tuning.js:42-79）：**逐节点**；fits = !measureGroup([node]).overflow。
/// 先清 cap；maxFont@baseRatio 不 fits → tight=min(baseRatio,minLineRatio)；
/// fits(maxFont,tight) → 二分最大可行 ratio（floor 到 .001）作 lineRatioCap；
/// 否则 lineRatioCap=tight，fontCap = minFont + max(0,low)*step（整数 tick 二分，low 可为 -1 → minFont）。
void retainCapBodyNodes(
  List<RetainTuningNode> nodes, {
  required double minFont,
  required double maxFont,
  required double step,
  required double minLineRatio,
}) {
  for (final node in nodes) {
    node.fontCap = null;
    node.lineRatioCap = null;
    final double savedF = node.fontSize;
    final double savedR = node.lineRatio;
    bool fits(double f, double r) {
      node.applyStyle(f, r);
      return !retainMeasureGroup(_coll(<RetainTuningNode>[node])).overflow;
    }

    final double baseRatio = node.lineRatio > 0 ? node.lineRatio : 1.1;
    if (!fits(maxFont, baseRatio)) {
      final double tight = math.min(baseRatio, minLineRatio);
      if (fits(maxFont, tight)) {
        double lo = tight, hi = baseRatio;
        for (var k = 0; k < 40 && hi - lo > 0.01; k++) {
          final double mid = (lo + hi) / 2;
          if (fits(maxFont, mid)) {
            lo = mid;
          } else {
            hi = mid;
          }
        }
        node.lineRatioCap = (lo * 1000).floorToDouble() / 1000;
      } else {
        node.lineRatioCap = tight;
        final int highTicks = ((maxFont - minFont) / step + 1e-9).floor();
        int lo = -1, hi = math.max(0, highTicks);
        while (hi - lo > 1) {
          final int mid = (lo + hi) ~/ 2;
          if (fits(minFont + mid * step, tight)) {
            lo = mid;
          } else {
            hi = mid;
          }
        }
        node.fontCap = minFont + math.max(0, lo) * step;
      }
    }
    node.applyStyle(savedF, savedR);
  }
}

class RetainTuneResult {
  const RetainTuneResult({required this.stopReason});
  final String stopReason;
}

double _minFontOf(List<RetainTuningNode> nodes, RetainTuningOptions o) {
  final double baseFont = nodes.map((n) => n.baseFont).reduce(math.max);
  return o.minFont ?? math.max(4.8, baseFont * 0.55);
}

/// tuneNodes（tuning.js:82-209）：**共享** fontSize/lineRatio，applyGroup 统一施加。
RetainTuneResult retainTuneNodes(
  List<RetainTuningNode> nodes,
  RetainTuningOptions o, {
  required double pageWidth,
  required double pageHeight,
  List<RetainTuningNode>? pageNodes,
}) {
  final List<RetainTuningNode> pool = pageNodes ?? nodes;
  final bool needFill = o.stopWhenFilled;
  final double baseFont = nodes.map((n) => n.baseFont).reduce(math.max);
  double fontSize = baseFont;
  // tuning.js:84-85：baseLineRatio 取当前 node.lineRatio（被前序 pass 改过也要算），缺省 1.1。
  double lineRatio = nodes
      .map((n) => n.lineRatio > 0 ? n.lineRatio : 1.1)
      .reduce(math.max);
  final double minFont = _minFontOf(nodes, o);
  final double minLineRatio = o.minLineRatio;
  if (o.coupleFontAndLine) {
    lineRatio = lineRatio.clamp(minLineRatio, o.maxLineRatio).toDouble();
  }
  if (o.startFromMinimum) {
    fontSize = minFont;
    lineRatio = minLineRatio;
  }
  retainApplyGroup(nodes, fontSize, lineRatio);

  // 1) 初始回退（≤120）：共享变量，先 ratio 再 font。
  for (var safety = 0; safety < 120; safety++) {
    final bool checkOverflow = !o.allowOverflow;
    final bool overflowBlocking =
        checkOverflow && retainMeasureGroup(_coll(nodes)).overflow;
    final RetainCollisionHit? collision =
        (o.avoidBlockOverlap && o.enforceInitialCollisionBackoff)
        ? _hit(
            nodes,
            pool,
            pageWidth,
            pageHeight,
            includeGroupPeers: o.includeGroupPeers,
          )
        : null;
    if (!overflowBlocking && collision == null) break;
    if (!o.coupleFontAndLine && lineRatio > minLineRatio + 1e-9) {
      lineRatio = math.max(minLineRatio, lineRatio - o.lineStep);
    } else if (fontSize > minFont + 1e-9) {
      fontSize = math.max(minFont, fontSize - o.step);
    } else {
      break;
    }
    retainApplyGroup(nodes, fontSize, lineRatio);
  }

  String stopReason = '';

  // 2) 字号增长（≤80）。
  for (var safety = 0; safety < 80; safety++) {
    final RetainMeasureGroupResult? state = (!o.allowOverflow || needFill)
        ? retainMeasureGroup(_coll(nodes))
        : null;
    if (state != null && state.overflow && !o.allowOverflow) {
      stopReason = 'overflow';
      break;
    }
    if (needFill && state != null && state.allReachedBand) {
      stopReason = 'filled';
      break;
    }
    final double nextFont = fontSize + o.step;
    if (nextFont > o.maxFont) {
      stopReason = 'max-font';
      break;
    }
    final double savedFont = fontSize;
    final double savedRatio = lineRatio;
    fontSize = nextFont;
    retainApplyGroup(nodes, fontSize, lineRatio);
    final RetainCollisionHit? collision = o.avoidBlockOverlap
        ? _hit(
            nodes,
            pool,
            pageWidth,
            pageHeight,
            includeGroupPeers: o.includeGroupPeers,
          )
        : null;
    if (collision != null) {
      fontSize = savedFont;
      lineRatio = savedRatio;
      retainApplyGroup(nodes, fontSize, lineRatio);
      stopReason = 'block-overlap';
      break;
    }
    final RetainMeasureGroupResult nextState = retainMeasureGroup(_coll(nodes));
    if (nextState.overflow && !o.allowOverflow) {
      fontSize = savedFont;
      lineRatio = savedRatio;
      retainApplyGroup(nodes, fontSize, lineRatio);
      stopReason = 'font-overflow';
      break;
    }
  }

  // 3) 行距增长（≤80）：字体阶段之后独立跑；进入先量当前状态；block-overlap 时看 skip 开关。
  if (!o.coupleFontAndLine &&
      !(o.skipLineExpansionAfterFontCollision &&
          stopReason == 'block-overlap')) {
    for (var safety = 0; safety < 80; safety++) {
      final RetainMeasureGroupResult? state = (!o.allowOverflow || needFill)
          ? retainMeasureGroup(_coll(nodes))
          : null;
      if (state != null && state.overflow && !o.allowOverflow) {
        stopReason = 'overflow';
        break;
      }
      if (needFill && state != null && state.allReachedBand) {
        stopReason = 'filled';
        break;
      }
      final double nextRatio = lineRatio + o.lineStep;
      if (nextRatio > o.maxLineRatio) {
        stopReason = 'max-line';
        break;
      }
      final double savedFont = fontSize;
      final double savedRatio = lineRatio;
      lineRatio = nextRatio;
      retainApplyGroup(nodes, fontSize, lineRatio);
      final RetainCollisionHit? collision = o.avoidBlockOverlap
          ? _hit(
              nodes,
              pool,
              pageWidth,
              pageHeight,
              includeGroupPeers: o.includeGroupPeers,
            )
          : null;
      if (collision != null) {
        fontSize = savedFont;
        lineRatio = savedRatio;
        retainApplyGroup(nodes, fontSize, lineRatio);
        stopReason = 'block-overlap';
        break;
      }
      final RetainMeasureGroupResult nextState = retainMeasureGroup(
        _coll(nodes),
      );
      if (nextState.overflow && !o.allowOverflow) {
        fontSize = savedFont;
        lineRatio = savedRatio;
        retainApplyGroup(nodes, fontSize, lineRatio);
        stopReason = 'line-overflow';
        break;
      }
    }
  }
  return RetainTuneResult(
    stopReason: stopReason.isEmpty ? 'settled' : stopReason,
  );
}

/// fillRatio（tuning.js:227-232）：无文本或 clientHeight<=0 → 0。
double _fillOf(RetainTuningNode n) {
  final RetainTextBandMetrics m = measureRetainTextBand(n.geometry);
  if (!m.hasText || n.geometry.clientHeight <= 0) return 0.0;
  return math.min(1.0, math.max(0.0, m.lastBottom / n.geometry.clientHeight));
}

/// continueUnderfilledNodes：正文统一增长（共享 fontSize 变量，各行保持自己的 lineRatio）；
/// 碰撞只降碰撞源 lineRatio 到 collisionMinLineRatio，且**只重检源**对整页屏障。
void retainContinueUnderfilled(
  List<RetainTuningNode> body,
  RetainTuningOptions o, {
  required double pageWidth,
  required double pageHeight,
  List<RetainTuningNode>? pageNodes,
}) {
  final List<RetainTuningNode> pool = pageNodes ?? body;
  if (body.isEmpty) return;
  final double target = o.minTextFillRatio;
  final double maxFont = o.maxFont;
  for (var safety = 0; safety < 320; safety++) {
    if (body.every((n) => _fillOf(n) >= target - 1e-9)) return;
    final List<(double, double)> saved = <(double, double)>[
      for (final n in body) (n.fontSize, n.lineRatio),
    ];
    final double currentFont = body.map((n) => n.fontSize).reduce(math.min);
    final double nextFont = currentFont + o.step;
    if (nextFont > maxFont + 0.0001) return;
    for (final n in body) {
      final double f = (n.fontCap != null && n.fontCap!.isFinite)
          ? math.min(nextFont, n.fontCap!)
          : nextFont;
      n.applyStyle(f, n.lineRatio);
    }
    // 外层：当前字号下整组 body 对整页屏障；某源恢复后**重算整组**，继续处理
    // 同一字号下仍碰撞的其他正文（tuning.js:264-275）。内层只重检该源对整页。
    RetainCollisionHit? collision = o.avoidBlockOverlap
        ? _hit(
            body,
            pool,
            pageWidth,
            pageHeight,
            includeGroupPeers: o.includeGroupPeers,
          )
        : null;
    var failed = false;
    var outerGuard = 0;
    while (collision != null) {
      if (++outerGuard > 80 * (body.length + 1)) {
        failed = true;
        break;
      }
      final String srcId = collision.nodeId;
      final int idx = body.indexWhere((n) => n.id == srcId);
      if (idx < 0) {
        failed = true;
        break;
      }
      final RetainTuningNode src = body[idx];
      RetainCollisionHit? local = collision;
      var innerGuard = 0;
      while (local != null) {
        if (++innerGuard > 80) {
          failed = true;
          break;
        }
        final double nl = src.lineRatio - o.lineStep;
        if (nl < o.collisionMinLineRatio - 1e-9) {
          failed = true;
          break;
        }
        src.applyStyle(src.fontSize, math.max(o.collisionMinLineRatio, nl));
        // 内层：只重检碰撞源对整页屏障（collision.source 语义）。
        local = _hit(
          <RetainTuningNode>[src],
          pool,
          pageWidth,
          pageHeight,
          includeGroupPeers: o.includeGroupPeers,
        );
      }
      if (failed) break;
      // 源恢复后重算整组，处理同一字号下其他仍碰撞的正文。
      collision = _hit(
        body,
        pool,
        pageWidth,
        pageHeight,
        includeGroupPeers: o.includeGroupPeers,
      );
    }
    if (failed) {
      for (var i = 0; i < body.length; i++) {
        body[i].applyStyle(saved[i].$1, saved[i].$2);
      }
      return;
    }
    if (body.every((n) => _fillOf(n) >= target - 1e-9)) return;
  }
}
