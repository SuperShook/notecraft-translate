// retain_collision.dart —— 移植 retain-pdf fit-model collision 的 ink policy 与 measureGroup。
// 依据验收窗口第 3/4 节：page overflow 零容差、text ink 逐行测、barrier=allInk
// （retainUnsettled 用 owned ink）、band 越界进同列 text box（depth>1 且 width>1）。
library;

import 'dart:math' as math;

import 'retain_geometry.dart';

class RetainCollisionNode {
  RetainCollisionNode({
    required this.id,
    required this.geometry,
    this.retainUnsettled = false,
    this.styleKind = '',
    this.flowKind = '',
    this.type = '',
    this.pageHeight,
    this.fitBandRatio,
  });
  final String id;
  final RetainNodeGeometry geometry;
  final bool retainUnsettled;
  final String styleKind;
  final String flowKind;
  final String type;
  final double? pageHeight;
  final double? fitBandRatio;
}

/// ink policy 的 checksPageAlways=true：page overflow 无条件检查。
const bool _inkChecksPageAlways = true;

bool retainRectsOverlap(RetainRect a, RetainRect b, [double padding = 0]) =>
    a.left < b.right - padding &&
    a.right > b.left + padding &&
    a.top < b.bottom - padding &&
    a.bottom > b.top + padding;

bool _inside(RetainRect r, RetainRect box) =>
    r.left >= box.left - 1e-6 &&
    r.right <= box.right + 1e-6 &&
    r.top >= box.top - 1e-6 &&
    r.bottom <= box.bottom + 1e-6;

List<RetainRect> _inkRects(RetainCollisionNode n) =>
    retainRenderedContentRects(n.geometry);

List<RetainRect> _ownedInk(RetainCollisionNode n) {
  final box = n.geometry.box;
  return <RetainRect>[
    for (final r in _inkRects(n))
      if (_inside(r, box)) r,
  ];
}

RetainRect? _union(List<RetainRect> rs) {
  if (rs.isEmpty) return null;
  double l = rs.first.left, t = rs.first.top;
  double r = rs.first.right, b = rs.first.bottom;
  for (final x in rs.skip(1)) {
    l = math.min(l, x.left);
    t = math.min(t, x.top);
    r = math.max(r, x.right);
    b = math.max(b, x.bottom);
  }
  return RetainRect(l, t, r, b);
}

/// blockDebugName（原库 geometry.js:380-388）：[styleKind||flowKind||type||'block', '#id', '@x,y,WxH'].join(' ')。
String _blockerNameOf(RetainCollisionNode n) {
  final RetainRect b = n.geometry.box;
  final String kind = n.styleKind.isNotEmpty
      ? n.styleKind
      : (n.flowKind.isNotEmpty
            ? n.flowKind
            : (n.type.isNotEmpty ? n.type : 'block'));
  return <String>[
    kind,
    if (n.id.isNotEmpty) '#${n.id}',
    '@${b.left.round()},${b.top.round()},${(b.right - b.left).round()}x${(b.bottom - b.top).round()}',
  ].join(' ');
}

class RetainCollisionHit {
  const RetainCollisionHit({
    required this.nodeId,
    this.blockerId,
    this.blockerName,
    required this.kind,
    required this.rect,
  });
  final String nodeId;
  final String? blockerId;
  final String? blockerName;
  final String kind; // 'page' | 'ink' | 'band'
  final RetainRect rect;
}

/// textCollisionDetails（ink policy）。
RetainCollisionHit? retainTextCollisionDetails(
  List<RetainCollisionNode> nodes, {
  required double pageWidth,
  required double pageHeight,
  bool includeGroupPeers = true,
  // ink policy：checksPageAlways=true → page overflow 恒定检查；此开关仅保留签名兼容。
  bool avoidPageOverflow = true,
  List<RetainCollisionNode>? barrierPool,
}) {
  // 源集合 = nodes；屏障池 = barrierPool。生产调用必须传整页 page.nodes（tuning 只查 [node] 时
  // 漏传会漏掉页面其他障碍）；缺省 = nodes 仅适合单测。
  final List<RetainCollisionNode> pool = barrierPool ?? nodes;
  final Set<String> sourceIds = <String>{
    for (final RetainCollisionNode n in nodes) n.id,
  };
  for (final n in nodes) {
    final g = n.geometry;
    final own = g.box;
    // band 越界先测：band 越出自身 box 且进同列另一个 text node 的 box（depth>1 && width>1）。
    for (final line in g.band) {
      final fitsInside =
          line.top >= own.top - 1e-6 && line.bottom <= own.bottom + 1e-6;
      if (fitsInside) continue;
      for (final other in pool) {
        if (identical(other, n) || other.id == n.id) continue;
        if (!includeGroupPeers && sourceIds.contains(other.id)) continue;
        if (other.geometry.text.isEmpty) continue;
        final b = other.geometry.box;
        final depth =
            math.min(line.bottom, b.bottom) - math.max(line.top, b.top);
        final width =
            math.min(line.right, b.right) - math.max(line.left, b.left);
        if (depth > 1.0 && width > 1.0) {
          return RetainCollisionHit(
            nodeId: n.id,
            blockerId: other.id,
            blockerName: _blockerNameOf(other),
            kind: 'band',
            rect: line,
          );
        }
      }
    }
    // ink policy: testsEveryRect=true，所有行 text rect 都测。
    final List<RetainRect> sourceRects = g.text;
    for (final rect in sourceRects) {
      if ((avoidPageOverflow || _inkChecksPageAlways) &&
          (rect.left < 0 ||
              rect.top < 0 ||
              rect.right > pageWidth ||
              rect.bottom > pageHeight)) {
        return RetainCollisionHit(
          nodeId: n.id,
          blockerName: 'page-boundary',
          kind: 'page',
          rect: rect,
        );
      }
      for (final other in pool) {
        if (identical(other, n) || other.id == n.id) continue;
        if (!includeGroupPeers && sourceIds.contains(other.id)) continue;
        final barrier = other.retainUnsettled
            ? _ownedInk(other)
            : _inkRects(other);
        final bounds = _union(barrier);
        if (bounds == null) continue;
        if (retainRectsOverlap(bounds, rect) &&
            barrier.any((br) => retainRectsOverlap(br, rect))) {
          return RetainCollisionHit(
            nodeId: n.id,
            blockerId: other.id,
            blockerName: _blockerNameOf(other),
            kind: 'ink',
            rect: rect,
          );
        }
      }
    }
  }
  return null;
}

class RetainMeasureGroupResult {
  const RetainMeasureGroupResult({
    required this.overflow,
    required this.allReachedBand,
    required this.maxBottomGap,
  });
  final bool overflow;
  final bool allReachedBand;
  final double maxBottomGap;
}

/// measureGroup（collision.js:232-258）。
RetainMeasureGroupResult retainMeasureGroup(List<RetainCollisionNode> nodes) {
  var overflow = false;
  var allReached = true; // 原库 let allReachedBand = true（空集为 true）
  double maxBottomGap = 0;
  for (final n in nodes) {
    final g = n.geometry;
    final double clientHeight = g.clientHeight;
    final double pageHeight = (n.pageHeight == null || n.pageHeight == 0)
        ? 792.0
        : n.pageHeight!;
    final double? fbr = n.fitBandRatio;
    final double band = (fbr != null && fbr.isFinite)
        ? math.max(1.0, clientHeight * fbr)
        : pageHeight * 0.02;
    final m = measureRetainTextBand(g);
    final double bottomGap = math.max(0.0, clientHeight - m.lastBottom);
    final double overflowAmount = <double>[
      0.0,
      m.lastBottom - clientHeight - 1.5,
      n.styleKind == 'body_text' ? 0.0 : -m.firstTop - 1.5,
    ].reduce(math.max);
    if (overflowAmount > 0.5) overflow = true;
    final bool reached = m.hasText && bottomGap <= band;
    if (!reached) allReached = false;
    if (bottomGap > maxBottomGap) maxBottomGap = bottomGap;
  }
  return RetainMeasureGroupResult(
    overflow: overflow,
    allReachedBand: allReached,
    maxBottomGap: maxBottomGap,
  );
}
