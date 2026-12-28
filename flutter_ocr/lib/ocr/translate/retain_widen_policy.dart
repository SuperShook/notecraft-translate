// retain_widen_policy.dart —— 移植 retain-pdf fit-model/widen-policy.js（全文件）：
// 单行源项译文更长时把盒子向右加宽到放得下（不超过同栏右缘/旁侧障碍- gap/页右缘-margin）。
library;

import 'dart:math' as math;

import 'retain_geometry.dart' show RetainRect;

class RetainWidenParams {
  const RetainWidenParams({
    this.slack = 0.02,
    this.columnLeftTolerance = 18,
    this.gap = 2,
    this.margin = 4,
    this.minGain = 0.5,
  });

  /// widen to need x (1 + slack)
  final double slack;

  /// pt: same column when the left edges are this close
  final double columnLeftTolerance;

  /// pt kept clear of anything beside the item
  final double gap;

  /// pt kept clear of the page edge
  final double margin;

  /// pt: smaller widenings are not worth it
  final double minGain;

  static const RetainWidenParams defaults = RetainWidenParams();

  /// resolve(overrides)：未知键或负/非有限值抛 ArgumentError（原库抛 Error）。
  RetainWidenParams resolve(Map<String, double> overrides) {
    var slack = this.slack;
    var columnLeftTolerance = this.columnLeftTolerance;
    var gap = this.gap;
    var margin = this.margin;
    var minGain = this.minGain;
    for (final MapEntry<String, double> e in overrides.entries) {
      final double v = e.value;
      // 原库先判未知键（for key in DEFAULTS：if (!(key in DEFAULTS)) throw），再判取值。
      if (!const <String>{
        'slack',
        'columnLeftTolerance',
        'gap',
        'margin',
        'minGain',
      }.contains(e.key)) {
        throw ArgumentError('widen policy: unknown parameter ' + e.key);
      }
      if (!v.isFinite || v < 0) {
        throw ArgumentError(
          'widen policy: ' + e.key + ' must be a non-negative number',
        );
      }
      switch (e.key) {
        case 'slack':
          slack = v;
        case 'columnLeftTolerance':
          columnLeftTolerance = v;
        case 'gap':
          gap = v;
        case 'margin':
          margin = v;
        case 'minGain':
          minGain = v;
      }
    }
    return RetainWidenParams(
      slack: slack,
      columnLeftTolerance: columnLeftTolerance,
      gap: gap,
      margin: margin,
      minGain: minGain,
    );
  }
}

bool widenSameColumn(RetainRect a, RetainRect b, RetainWidenParams p) {
  final double overlap = math.min(a.right, b.right) - math.max(a.left, b.left);
  return (a.left - b.left).abs() <= p.columnLeftTolerance ||
      overlap > 0.5 * math.min(a.right - a.left, b.right - b.left);
}

/// Right edge of the item's column: the widest same-column neighbour.
double? widenColumnRight(
  RetainRect box,
  List<RetainRect> neighbours,
  RetainWidenParams p,
) {
  double? right;
  for (final RetainRect other in neighbours) {
    if (identical(other, box) || !widenSameColumn(box, other, p)) continue;
    if (right == null || other.right > right) right = other.right;
  }
  return right;
}

/// Nearest left edge of anything beside the item (overlapping its lines).
double widenBesideLimit(
  RetainRect box,
  List<RetainRect> others,
  RetainWidenParams p,
) {
  double limit = double.infinity;
  for (final RetainRect other in others) {
    if (identical(other, box)) continue;
    final double overlapY =
        math.min(box.bottom, other.bottom) - math.max(box.top, other.top);
    if (overlapY <= 0.5) continue;
    if (other.left < box.right - 0.5) continue;
    limit = math.min(limit, other.left - p.gap);
  }
  return limit;
}

/// widenedRight：放不下就不能更宽时返回 null；否则返回 round3 的新右缘。
double? widenedRight({
  required RetainRect box,
  required double need,
  required List<RetainRect> neighbours,
  required List<RetainRect> others,
  required double pageWidth,
  RetainWidenParams params = RetainWidenParams.defaults,
}) {
  final double width = box.right - box.left;
  if (!(need > width) || !(width > 0)) return null;
  final double? column = widenColumnRight(box, neighbours, params);
  if (column == null) return null;
  final double wanted = box.left + need * (1 + params.slack);
  final double pageRight = pageWidth > 0
      ? pageWidth - params.margin
      : double.infinity;
  final double right = math.min(
    math.min(wanted, column),
    math.min(widenBesideLimit(box, others, params), pageRight),
  );
  return right > box.right + params.minGain
      ? (right * 1000).roundToDouble() / 1000
      : null;
}
