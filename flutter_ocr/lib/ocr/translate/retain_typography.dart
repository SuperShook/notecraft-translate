// retain_typography.dart —— 移植 retain-pdf fit-model/typography-retain.js 的纯函数（R1）：
// 常量表 C / ANNOTATION 照抄原值；leading、density、formula discount、sameColumn、
// shortRegionExpansion、shortBodyTargetFont、smoothFontPair、harmonizeBand、lowQuantileFontTarget、
// annotation*、unifyDecision、densitySlack/weights/fontForRecoveryDensity、underfill* 纯函数。
// formulaInsets 已在 retain_geometry.dart（同原库 typography-retain.js:481-496），此处不重复。
library;

import 'dart:math' as math;

import 'retain_geometry.dart' show RetainRect;

// ── C 常量表（typography-retain.js:33-171 原值）──────────────────────────────
abstract final class RetainC {
  static const double defaultLeadingEm = 0.48;
  static const double bodyLeadingMin = 0.44;
  static const double bodyLeadingMax = 0.68;
  static const double nonBodyLeadingMin = 0.26;
  static const double nonBodyLeadingMax = 0.56;
  static const double bodyLeadingFloorMin = 0.44;
  static const double nonBodyLeadingFloorMin = 0.26;
  static const double highDensityLeadingRatio = 0.9;
  static const double formulaLeadingRatio = 0.92;
  static const double bodyZhTargetBase = 0.56;
  static const double bodyZhTargetMin = 0.50;
  static const double bodyNormalLeadingMin = 0.52;
  static const double bodyCompactLeadingTightenMax = 0.015;
  static const double wideAspectOcrLeadingWeight = 0.5;
  static const double wideAspectZhLeadingWeight = 0.5;
  static const double wideAspectCompactLeadingTightenMax = 0.025;
  static const double bodyLeadingFactor = 0.988;
  static const double bodyFontSizeFactor = 0.9215;
  static const double minFontSizePt = 8.4;
  static const double maxFontSizePt = 11.6;
  static const double maxLocalFontSizePt = 14.2;
  static const double lineHeightToFontScale = 0.98;
  static const double linePitchToFontScale = 0.82;
  static const double pageBaselinePercentile = 0.42;
  static const double localBlockScaleMin = 0.97;
  static const double localBlockScaleMax = 1.03;
  static const double bodyPageBlendBase = 0.86;
  static const double bodyPageBlendMin = 0.74;
  static const double lineStepMinEm = 1.02;
  static const double charWidthEm = 0.92;
  static const int bodyFontUnifyAnchorCount = 2;
  static const double bodyFontUnifyAnchorMinHeightPt = 30.0;
  static const double bodyFontUnifyAnchorMinWidthRatio = 0.58;
  static const double bodyFontUnifyAnchorMaxDensity = 1.18;
  static const double bodyFontUnifyTargetQuantile = 0.25;
  static const double bodyFontUnifyExtremeSmallRatio = 0.82;
  static const double bodyFontUnifyExtremeSmallDeltaPt = 1.6;
  static const int bodyFontUnifyMinFilteredCount = 2;
  static const double bodyFontUnifyCandidateMinWidthRatio = 0.30;
  static const double bodyFontUnifyApplyTolerancePt = 0.08;
  static const double bodyFontUnifyGrowDensityLimit = 1.08;
  static const double bodyUnderfilledDensityFloorTrigger = 0.60;
  static const double bodyUnderfilledDensityRecoveryTarget = 0.80;
  static const double bodyUnderfilledDensityRecoveryTargetNoSource = 0.68;
  static const double bodyUnderfilledDensityRecoveryTargetShort = 0.72;
  static const double bodyUnderfilledDensitySafeMax = 0.98;
  static const int bodyUnderfilledRecoveryMaxIterations = 6;
  static const double bodyUnderfilledRecoveryFontStepPt = 0.28;
  static const double bodyUnderfilledRecoveryLeadingStepEm = 0.06;
  static const double bodyUnderfilledUnifiedFontMaxStepPt = 0.0;
  static const double bodyUnderfilledFontGrowMaxPt = 1.15;
  static const double bodyUnderfilledFontGrowContextBonusPt = 0.18;
  static const double bodyUnderfilledFontGrowPageBonusPt = 0.16;
  static const double bodyUnderfilledFontGrowExpRate = 1.55;
  static const double bodyUnderfilledFontGrowMaxLines = 8;
  static const double bodyUnderfilledFontGrowShortLineBonus = 0.04;
  static const double bodyUnderfilledFontGrowTallSlackBonus = 0.08;
  static const double bodyUnderfilledFontGrowSourceLineBonusPt = 0.18;
  static const double bodyUnderfilledFontGrowSourceLineCapBonusPt = 0.16;
  static const double bodyUnderfilledFontGrowSourceLineDensityBonus = 0.01;
  static const double bodyUnderfilledFontGrowSourceLineRatioOffset = 1.25;
  static const double bodyUnderfilledFontGrowSourceLineRatioRange = 2.75;
  static const double bodyUnderfilledFontHarmonizeMaxRatio = 1.16;
  static const double bodyUnderfilledFontGrowMinLines = 2;
  static const double bodyUnderfilledFontGrowMinHeightPt = 22.0;
  static const double bodyUnderfilledFontGrowShortMaxPt = 0.0;
  static const double bodyUnderfilledFontGrowLowFontSkipDeltaPt = 0.20;
  static const double bodyComfortLowSourceLineCountMax = 5;
  static const double bodyComfortLowSourceLineLeadingMax = 0.70;
  static const double bodyContextAnchorMinWidthRatio = 0.72;
  static const double bodyContextAnchorMinHeightPt = 18.0;
  static const double sameColumnOverlapRatio = 0.55;
  static const double sameColumnLeftBasePt = 18.0;
  static const double sameColumnLeftPageRatio = 0.035;
  static const double minSafeContentHeightPt = 8.0;
  static const double maxFormulaInsetHeightRatio = 0.18;
  static const int shortBodyRegionMinAnchors = 2;
  static const double shortBodyRegionXTolerancePageRatio = 0.10;
  static const double shortBodyRegionMaxHeightRatio = 0.72;
  static const double shortBodyRegionMaxWidthRatio = 0.78;
  static const double shortBodyRegionRightExpandRatio = 0.30;
  static const double regionSameColumnLeftPageRatio = 0.035;
  static const int shortBodyInheritMinAnchors = 2;
  static const double shortBodyInheritMaxWidthRatio = 1.18;
  static const double shortBodyInheritMaxFontGrowPt = 1.8;
  static const double shortBodyInheritMaxHeightPt = 16.0;
  static const double shortBodyInheritMaxLines = 2;
  static const double shortBodyInheritPageAnchorBonusPt = 0.18;
  static const int pageBodyFontAnchorCount = 2;
  static const double pageBodyFontAnchorMinHeightPt = 42.0;
  static const double pageBodyFontAnchorMinLines = 3;
  static const double pageBodyFontAnchorMinWidthRatio = 0.62;
  static const double pageBodyFontAnchorCandidateMinWidthRatio = 0.32;
  static const double pageBodyFontAnchorApplyTolerancePt = 0.04;
  static const double longBodyMinHeightPt = 90;
  static const double longBodyMinWidthRatio = 0.72;
  static const double longBodyMaxDensity = 0.98;
  static const double longBodyFontBandPt = 0.14;
  static const double longBodyLeadingBandEm = 0.05;
  static const double adjacentBodySmoothMaxGapPt = 42.0;
  static const double adjacentBodySmoothMinWidthRatio = 0.72;
  static const double adjacentBodySmoothMinBoxHeightPt = 36.0;
  static const double adjacentBodySmoothMinWidthPt = 64.0;
  static const double adjacentBodySmoothMinPageWidthRatio = 0.38;
  static const double adjacentBodySmoothMinSourceWords = 10;
  static const double adjacentBodySmoothMinTranslatedZhChars = 18;
  static const double adjacentBodySmoothMaxFontDeltaPt = 0.24;
  static const double adjacentBodySmoothRelaxedFontDeltaPt = 0.34;
  static const double adjacentBodySmoothMaxLeadingDeltaEm = 0.06;
  static const double adjacentBodySmoothRelaxedLeadingDeltaEm = 0.09;
  static const double adjacentBodySmoothGrowDensityMax = 0.95;
  static const double adjacentBodySmoothRelaxedGrowDensityMax = 0.99;
  static const double adjacentBodySmoothRelaxedDensityTrigger = 0.92;
  static const double adjacentBodySmoothFontGrowShare = 0.6;
  static const double adjacentBodySmoothLeadingGrowShare = 0.35;
  static const double adjacentBodySmoothMinFontPt = 6.4;
  static const double adjacentBodySmoothMinLeadingEm = 0.18;
  static const double adjacentBodySmoothMaxPressureDelta = 0.9;
  static const double bodyDensityTargetMax = 0.92;
}

double _clamp(double v, double lo, double hi) => math.min(hi, math.max(lo, v));
double _round2(double v) => (v * 100).roundToDouble() / 100;
double _round3(double v) => (v * 1000).roundToDouble() / 1000;

/// normalizeLeadingEm（typography-retain.js:177-179）：clamp 到
/// [max(floorMinLeadingEm, minLeadingEm), maxLeadingEm] 后 round2。
double normalizeLeadingEm(
  double leadingEm,
  double minLeadingEm,
  double maxLeadingEm, [
  double? floorMinLeadingEm,
]) {
  final double floor = floorMinLeadingEm ?? minLeadingEm;
  return _round2(
    _clamp(leadingEm, math.max(floor, minLeadingEm), maxLeadingEm),
  );
}

/// bodyLeadingEm（:185-204）。
double bodyLeadingEm({
  required double fontSize,
  double sourcePitch = 0,
  double compactness = 0,
  double densityRatioX = 0,
  double formulaWeight = 0,
  bool wideAspect = false,
}) {
  final double zhTarget = math.max(
    RetainC.bodyZhTargetMin,
    RetainC.bodyZhTargetBase - compactness * 0.07,
  );
  double base;
  if (sourcePitch > 0 && fontSize > 0) {
    final double ocrEstimated = sourcePitch / fontSize - 1.0;
    final double mixed = wideAspect
        ? ocrEstimated * RetainC.wideAspectOcrLeadingWeight +
              zhTarget * RetainC.wideAspectZhLeadingWeight
        : ocrEstimated * 0.35 + zhTarget * 0.65;
    base = mixed * RetainC.bodyLeadingFactor;
  } else {
    base = zhTarget * RetainC.bodyLeadingFactor;
  }
  if (compactness > 0) {
    final double tightenMax = wideAspect
        ? RetainC.wideAspectCompactLeadingTightenMax
        : RetainC.bodyCompactLeadingTightenMax;
    base *= 1.0 - math.min(tightenMax, compactness * 0.07);
  }
  if (!wideAspect) {
    base = math.max(
      base,
      RetainC.bodyNormalLeadingMin * RetainC.bodyLeadingFactor,
    );
  }
  if (densityRatioX >= 0.86) {
    base = math.max(
      base,
      RetainC.bodyLeadingMin / RetainC.highDensityLeadingRatio,
    );
  }
  if (formulaWeight >= 0.08) {
    base = math.max(base, RetainC.bodyLeadingMin / RetainC.formulaLeadingRatio);
  }
  return normalizeLeadingEm(
    base,
    RetainC.bodyLeadingMin,
    RetainC.bodyLeadingMax,
    RetainC.bodyLeadingFloorMin,
  );
}

/// nonBodyLeadingEm（:207-217）。
double nonBodyLeadingEm({
  required double fontSize,
  double sourcePitch = 0,
  double densityRatioX = 0,
  double formulaWeight = 0,
}) {
  double base;
  if (sourcePitch > 0 && fontSize > 0) {
    final double ocrEstimated = sourcePitch / fontSize - 1.0;
    base =
        (ocrEstimated * 0.55 + RetainC.defaultLeadingEm * 0.45) *
        RetainC.bodyLeadingFactor;
  } else {
    base = RetainC.defaultLeadingEm * RetainC.bodyLeadingFactor;
  }
  if (densityRatioX >= 0.9) {
    base = math.max(
      base,
      RetainC.nonBodyLeadingMin / RetainC.highDensityLeadingRatio,
    );
  }
  if (formulaWeight >= 0.12) {
    base = math.max(
      base,
      RetainC.nonBodyLeadingMin / RetainC.formulaLeadingRatio,
    );
  }
  return normalizeLeadingEm(
    base,
    RetainC.nonBodyLeadingMin,
    RetainC.nonBodyLeadingMax,
    RetainC.nonBodyLeadingFloorMin,
  );
}

/// estimatedDensity（:224-227）。
double estimatedDensity({
  required double lines,
  required double fontSize,
  required double leadingEm,
  required double boxHeight,
  double formulaDiscount = 1,
}) {
  final double lineStep = math.max(
    fontSize * RetainC.lineStepMinEm,
    fontSize * (1.0 + leadingEm),
  );
  return math.max(1, lines) *
      lineStep *
      formulaDiscount /
      math.max(8.0, boxHeight);
}

final RegExp _complexFormulaCommand = RegExp(
  r'\\(?:frac|dfrac|tfrac|sqrt|sum|prod|int|begin|delta|Delta|partial|mathbf|overline|underline)',
);

/// formulaEstimateDiscount（:232-239）。
double formulaEstimateDiscount(int tokenCount, List<String> formulas) {
  if (formulas.isEmpty) return 1.0;
  final int complexCount = formulas
      .where(_complexFormulaCommand.hasMatch)
      .length;
  final double countRatio =
      formulas.length / math.max(1.0, tokenCount.toDouble());
  final double uncertainty =
      formulas.length * 0.06 + complexCount * 0.06 + countRatio * 0.9;
  return _round3(
    1.0 - 0.14 * (1.0 - math.exp(-1.7 * math.max(0.0, uncertainty))),
  );
}

/// sameColumn（:242-249）。
bool sameColumn(
  RetainRect first,
  RetainRect second, [
  double pageTextWidthMed = 0,
]) {
  final double firstWidth = math.max(1.0, first.right - first.left);
  final double secondWidth = math.max(1.0, second.right - second.left);
  final double overlap = math.max(
    0.0,
    math.min(first.right, second.right) - math.max(first.left, second.left),
  );
  if (overlap >=
      math.min(firstWidth, secondWidth) * RetainC.sameColumnOverlapRatio) {
    return true;
  }
  final double tolerance = math.max(
    RetainC.sameColumnLeftBasePt,
    (pageTextWidthMed > 0 ? pageTextWidthMed : 0) *
        RetainC.sameColumnLeftPageRatio,
  );
  return (first.left - second.left).abs() <= tolerance;
}

class ShortRegionItem {
  const ShortRegionItem({
    required this.id,
    required this.anchor,
    required this.box,
  });
  final String id;

  /// 正文锚点（body）。
  final bool anchor;
  final RetainRect box;
}

double _sortedMedian(List<double> values) {
  final List<double> sorted = values.where((double v) => v > 0).toList()
    ..sort();
  if (sorted.isEmpty) return 0;
  final int middle = sorted.length >> 1;
  return sorted.length.isOdd
      ? sorted[middle]
      : (sorted[middle - 1] + sorted[middle]) / 2;
}

/// shortRegionExpansion（:259-307）：短窄非正文块在最近两个同栏正文锚点上方 → 右扩，
/// 至多宽度的 30%，不超过锚点右缘/页右缘（pageWidth-4）。返回 id → 新右缘（round3）。
Map<String, double> shortRegionExpansion(
  List<ShortRegionItem> items, [
  double pageWidth = 0,
]) {
  final Map<String, double> out = <String, double>{};
  final List<ShortRegionItem> anchors = items
      .where((ShortRegionItem i) => i.anchor)
      .toList();
  if (anchors.length < RetainC.shortBodyRegionMinAnchors ||
      items.length < RetainC.shortBodyRegionMinAnchors + 1) {
    return out;
  }
  final double medianHeight = _sortedMedian(
    anchors.map((ShortRegionItem i) => i.box.bottom - i.box.top).toList(),
  );
  final double medianWidth = _sortedMedian(
    anchors.map((ShortRegionItem i) => i.box.right - i.box.left).toList(),
  );
  if (!(medianHeight > 0) || !(medianWidth > 0)) return out;
  bool inSameColumn(RetainRect first, RetainRect second) {
    final double firstWidth = math.max(1.0, first.right - first.left);
    final double secondWidth = math.max(1.0, second.right - second.left);
    final double overlap = math.max(
      0.0,
      math.min(first.right, second.right) - math.max(first.left, second.left),
    );
    if (overlap >=
        math.min(firstWidth, secondWidth) * RetainC.sameColumnOverlapRatio) {
      return true;
    }
    return (first.left - second.left).abs() <=
        math.max(
          RetainC.sameColumnLeftBasePt,
          (pageWidth > 0 ? pageWidth : 0) *
              RetainC.regionSameColumnLeftPageRatio,
        );
  }

  final double xTolerance = math.max(
    18.0,
    (pageWidth > 0 ? pageWidth : 0) *
        RetainC.shortBodyRegionXTolerancePageRatio,
  );
  for (var position = 0; position < items.length; position++) {
    final ShortRegionItem current = items[position];
    if (current.anchor) continue;
    final RetainRect box = current.box;
    final double height = box.bottom - box.top;
    final double width = box.right - box.left;
    if (!(height > 0) || !(width > 0)) continue;
    if (height > medianHeight * RetainC.shortBodyRegionMaxHeightRatio) continue;
    if (width > medianWidth * RetainC.shortBodyRegionMaxWidthRatio) continue;
    final List<RetainRect> found = <RetainRect>[];
    for (
      var index = position - 1;
      index >= 0 && found.length < RetainC.shortBodyRegionMinAnchors;
      index--
    ) {
      final ShortRegionItem candidate = items[index];
      if (!candidate.anchor) continue;
      final RetainRect anchorBox = candidate.box;
      if (anchorBox.bottom > box.top) continue;
      if ((anchorBox.left - box.left).abs() > xTolerance) continue;
      if (anchorBox.right <= box.right) continue;
      if (!inSameColumn(anchorBox, box)) continue;
      found.add(anchorBox);
    }
    if (found.length < RetainC.shortBodyRegionMinAnchors) continue;
    final double anchorRight = found
        .map((RetainRect a) => a.right)
        .reduce(math.max);
    final double pageRight = pageWidth > 0 ? pageWidth - 4.0 : anchorRight;
    final double targetRight = math.min(
      anchorRight,
      math.min(
        pageRight,
        box.right + width * RetainC.shortBodyRegionRightExpandRatio,
      ),
    );
    if (targetRight > box.right + 0.5) out[current.id] = _round3(targetRight);
  }
  return out;
}

/// shortBodyTargetFont（:310-314）。
double shortBodyTargetFont(double currentFont, double targetFont) {
  if (!(currentFont > 0) || !(targetFont > 0)) return 0;
  if (targetFont <= currentFont) return _round2(targetFont);
  return _round2(
    math.min(targetFont, currentFont + RetainC.shortBodyInheritMaxFontGrowPt),
  );
}

class SmoothFontPair {
  const SmoothFontPair(this.smaller, this.larger);
  final double smaller;
  final double larger;
}

/// smoothFontPair（:319-329）。
SmoothFontPair smoothFontPair({
  required double smallerFont,
  required double largerFont,
  required bool relaxed,
  double growCap = double.infinity,
}) {
  final double maxDelta = relaxed
      ? RetainC.adjacentBodySmoothRelaxedFontDeltaPt
      : RetainC.adjacentBodySmoothMaxFontDeltaPt;
  final double delta = largerFont - smallerFont;
  if (!(delta > maxDelta)) return SmoothFontPair(smallerFont, largerFont);
  final double excess = delta - maxDelta;
  final double desired =
      smallerFont + excess * RetainC.adjacentBodySmoothFontGrowShare;
  final double grownTo = _round2(
    math.max(smallerFont, math.min(desired, growCap)),
  );
  final double grown = math.max(0, grownTo - smallerFont);
  final double larger = _round2(
    math.max(
      RetainC.adjacentBodySmoothMinFontPt,
      largerFont - math.max(0, excess - grown),
    ),
  );
  return SmoothFontPair(grownTo, larger);
}

/// harmonizeBand（:332-334）。
double harmonizeBand(double value, double middle, double band) =>
    _round2(_clamp(value, middle - band, middle + band));

/// lowQuantileFontTarget（:337-348）。
double lowQuantileFontTarget(
  List<double> fonts, [
  double quantile = RetainC.bodyFontUnifyTargetQuantile,
]) {
  List<double> sorted = fonts.where((double f) => f > 0).toList()..sort();
  if (sorted.isEmpty) return 0;
  if (sorted.length >= RetainC.bodyFontUnifyMinFilteredCount + 1) {
    final int middle = sorted.length >> 1;
    final double median = sorted.length.isOdd
        ? sorted[middle]
        : (sorted[middle - 1] + sorted[middle]) / 2;
    final double floor = math.max(
      median * RetainC.bodyFontUnifyExtremeSmallRatio,
      median - RetainC.bodyFontUnifyExtremeSmallDeltaPt,
    );
    final List<double> filtered = sorted
        .where((double f) => f >= floor)
        .toList();
    if (filtered.length >= RetainC.bodyFontUnifyMinFilteredCount)
      sorted = filtered;
  }
  return _round2(sorted[((sorted.length - 1) * quantile).floor()]);
}

// ── annotation_font_policy (captions / footnotes) ──────────────────────────
abstract final class RetainAnnotation {
  static const double targetQuantile = 0.25;
  static const double extremeSmallRatio = 0.80;
  static const double extremeSmallDeltaPt = 1.2;
  static const int minFilteredCount = 2;
  static const double applyTolerancePt = 0.06;
  static const double maxShrinkPt = 0.9;
  static const Map<String, List<double>> roles = <String, List<double>>{
    // [BODY_CAP_RATIO, TARGET_BONUS_PT, MAX_GROW_PT]
    'caption': <double>[0.88, 0.0, 0.0],
    'footnote': <double>[0.82, 0.04, 0.08],
  };
}

/// annotationFonts（:360-370）。
List<double> annotationFonts(List<double> fonts) {
  List<double> sorted = fonts.where((double f) => f > 0).toList()..sort();
  if (sorted.length >= RetainAnnotation.minFilteredCount + 1) {
    final int middle = sorted.length >> 1;
    final double median = sorted.length.isOdd
        ? sorted[middle]
        : (sorted[middle - 1] + sorted[middle]) / 2;
    final double floor = math.max(
      median * RetainAnnotation.extremeSmallRatio,
      median - RetainAnnotation.extremeSmallDeltaPt,
    );
    final List<double> filtered = sorted
        .where((double f) => f >= floor)
        .toList();
    if (filtered.length >= RetainAnnotation.minFilteredCount) sorted = filtered;
  }
  return sorted;
}

/// annotationTarget（:376-384）。
double annotationTarget(List<double> fonts, String role, double bodyFontCap) {
  final List<double> sorted = annotationFonts(fonts);
  if (sorted.isEmpty) return 0;
  final List<double> r = RetainAnnotation.roles[role]!;
  final double low = _round2(
    sorted[((sorted.length - 1) * RetainAnnotation.targetQuantile).floor()],
  );
  final double middle = sorted[sorted.length >> 1];
  double target = _round2(math.min(middle, low + r[1]));
  if (bodyFontCap > 0) target = math.min(target, bodyFontCap * r[0]);
  return target;
}

/// annotationUnifiedFont（:386-390）。
double annotationUnifiedFont(
  double currentFont,
  double targetFont,
  String role,
) {
  final List<double> r = RetainAnnotation.roles[role]!;
  if ((currentFont - targetFont).abs() <= RetainAnnotation.applyTolerancePt) {
    return currentFont;
  }
  if (currentFont > targetFont) {
    return _round2(
      math.max(targetFont, currentFont - RetainAnnotation.maxShrinkPt),
    );
  }
  return _round2(math.min(targetFont, currentFont + r[2]));
}

/// annotationCappedFont（:393-395）。
double annotationCappedFont(double font, String role, double bodyFontCap) {
  final List<double> r = RetainAnnotation.roles[role]!;
  return bodyFontCap > 0 ? math.min(font, _round2(bodyFontCap * r[0])) : font;
}

/// unifyDecision（:399-405）：'target' | 'keep'。
String unifyDecision({
  required double currentFont,
  required double targetFont,
  double? densityAtTarget,
  bool directRender = true,
}) {
  if ((currentFont - targetFont).abs() <=
      RetainC.bodyFontUnifyApplyTolerancePt) {
    return 'target';
  }
  if (currentFont > targetFont) return 'target';
  if (directRender) return 'target';
  // 原库 densityAtTarget 无默认值：省略（undefined）时比较为 false → 'keep'。
  if (densityAtTarget != null &&
      densityAtTarget <= RetainC.bodyFontUnifyGrowDensityLimit) {
    return 'target';
  }
  return 'keep';
}

/// densitySlackRatio（:408-411）。
double densitySlackRatio(double density) {
  const double trigger = RetainC.bodyUnderfilledDensityFloorTrigger;
  return _clamp((trigger - density) / math.max(0.01, trigger), 0, 1);
}

/// shortLineWeight（:413-415）。
double shortLineWeight(double lineCount) =>
    _clamp((5.0 - lineCount) / 4.0, 0, 1);

/// heightSlackWeight（:417-422）。
double heightSlackWeight(double boxHeight, double fontSize, double lineCount) {
  if (fontSize <= 0 || lineCount <= 0) return 0;
  final double height = math.max(8.0, boxHeight);
  final double natural = fontSize * math.max(1, lineCount) * 1.1;
  return _clamp((height - natural) / math.max(height, 1.0), 0, 1);
}

/// sourceLineRichWeight（:424-428）。
double sourceLineRichWeight(double sourceLines, double lineCount) {
  if (sourceLines <= 0 || lineCount <= 0) return 0;
  final double ratio = sourceLines / math.max(1, lineCount);
  return _clamp(
    (ratio - RetainC.bodyUnderfilledFontGrowSourceLineRatioOffset) /
        RetainC.bodyUnderfilledFontGrowSourceLineRatioRange,
    0,
    1,
  );
}

/// fontForRecoveryDensity（:431-434）。
double fontForRecoveryDensity(double fontSize, double density) {
  if (fontSize <= 0 || density <= 0) return fontSize;
  return fontSize *
      math.sqrt(
        RetainC.bodyUnderfilledDensityRecoveryTarget / math.max(0.01, density),
      );
}

/// underfillTargetFont（:437-455）。
double underfillTargetFont({
  required double fontSize,
  required double density,
  required double pageFontTarget,
  required double pageUnderfillRatio,
  required double lineCount,
  required double boxHeight,
  required double sourceLines,
}) {
  final double slackRatio = densitySlackRatio(density);
  final double sourceWeight = sourceLineRichWeight(sourceLines, lineCount);
  if (lineCount < RetainC.bodyUnderfilledFontGrowMinLines ||
      boxHeight < RetainC.bodyUnderfilledFontGrowMinHeightPt) {
    final double contextCap = math.min(
      pageFontTarget,
      fontSize + RetainC.bodyUnderfilledFontGrowShortMaxPt,
    );
    return math.min(
      contextCap,
      fontSize + RetainC.bodyUnderfilledFontGrowShortMaxPt,
    );
  }
  final double recoveryFont = fontForRecoveryDensity(fontSize, density);
  double budget = RetainC.bodyUnderfilledFontGrowMaxPt;
  budget +=
      RetainC.bodyUnderfilledFontGrowShortLineBonus *
      shortLineWeight(lineCount);
  budget +=
      RetainC.bodyUnderfilledFontGrowTallSlackBonus *
      heightSlackWeight(boxHeight, fontSize, lineCount);
  budget += RetainC.bodyUnderfilledFontGrowSourceLineBonusPt * sourceWeight;
  final double eased =
      budget *
      (1.0 - math.exp(-RetainC.bodyUnderfilledFontGrowExpRate * slackRatio));
  double contextCap = math.max(pageFontTarget, recoveryFont);
  contextCap += RetainC.bodyUnderfilledFontGrowPageBonusPt * pageUnderfillRatio;
  contextCap += RetainC.bodyUnderfilledFontGrowContextBonusPt * slackRatio;
  contextCap +=
      RetainC.bodyUnderfilledFontGrowSourceLineCapBonusPt * sourceWeight;
  return math.min(contextCap, fontSize + eased);
}

/// underfillDensityLimit（:458-462）。
double underfillDensityLimit(double lineCount, double sourceLines) {
  final double bonus =
      RetainC.bodyUnderfilledFontGrowSourceLineDensityBonus *
      sourceLineRichWeight(sourceLines, lineCount);
  if (lineCount <= 4)
    return RetainC.bodyUnderfilledDensityRecoveryTarget + bonus;
  return math.min(
    RetainC.bodyUnderfilledDensityRecoveryTarget + bonus,
    1.00 + 0.01 * math.max(0, 8 - lineCount) + bonus,
  );
}

/// recoveryDensityTarget（:465-469）。
double recoveryDensityTarget(double lineCount, bool hasSourceLines) {
  if (lineCount <= 2) return RetainC.bodyUnderfilledDensityRecoveryTargetShort;
  if (!hasSourceLines)
    return RetainC.bodyUnderfilledDensityRecoveryTargetNoSource;
  return RetainC.bodyUnderfilledDensityRecoveryTarget;
}

/// recoveryLeadingCap（:472-476）。
double recoveryLeadingCap(double lineCount, double sourceLines) {
  if (lineCount <= 2 || sourceLines <= 0)
    return RetainC.bodyComfortLowSourceLineLeadingMax;
  if (sourceLines <= RetainC.bodyComfortLowSourceLineCountMax) {
    return RetainC.bodyComfortLowSourceLineLeadingMax;
  }
  return 0.82 + 0.20 * sourceLineRichWeight(sourceLines, lineCount);
}

// ── FIT 层（typography-retain.js:543-650 原值）──────────────────────────────
abstract final class RetainFit {
  static const double layoutDensitySafeMax = 0.89;
  static const double aggressiveDemandRatio = 1.16;
  static const double aggressiveLayoutDensityMargin = 0.12;
  static const double compactTriggerRatio = 0.9;
  static const double layoutCompactTriggerRatio = 0.9;
  static const double heavyCompactRatio = 1.0;
  static const double smallPageBoxRatio = 0.06;
  static const double ultraSmallPageBoxRatio = 0.04;
  static const double geometryDenseTrigger = 0.86;
  static const double geometryHeavyDenseTrigger = 0.98;
  static const double lengthDensityAuxTrigger = 1.18;
}

final RegExp _retainTokenRe = RegExp(
  r'\$\$[\s\S]+?\$\$|\$[^$\n]+?\$|\\\([\s\S]+?\\\)|\\\[[\s\S]+?\\\]|[\u4e00-\u9fff]|[A-Za-z0-9]+(?:[-\x27][A-Za-z0-9]+)*|\s+|[^\s]',
);
final RegExp _retainWordRe = RegExp(r"^[A-Za-z0-9]+(?:[-'][A-Za-z0-9]+)*$");
final RegExp _retainZhRe = RegExp(r'[\u4e00-\u9fff]');
final RegExp _retainWsOnlyRe = RegExp(r'^\s+$');
final RegExp _retainFormulaHeadRe = RegExp(r'^(\$|\\\(|\\\[)');
final RegExp _retainFormulaStripRe = RegExp(
  r'^\$\$|\$\$$|^\$|\$$|^\\\(|\\\)$|^\\\[|\\\]$',
);

/// retainTokens（:551）：与 JS 的 TOKEN 正则等价（Dart 的 String.split 不带捕获组会丢分隔符，故用 allMatches）。
List<String> retainTokens(String text) => _retainTokenRe
    .allMatches(text)
    .map((RegExpMatch m) => m.group(0)!)
    .toList();

/// formulaVisible（:552-554）。
String formulaVisible(String tex) => tex
    .replaceAll(RegExp(r'\\[A-Za-z]+'), 'x')
    .replaceAll(RegExp(r'[{}~]'), '')
    .replaceAll(RegExp(r'\s+'), '');

/// tokenUnits（:556-566）。
double tokenUnits(String token) {
  if (token.isEmpty) return 0;
  if (_retainWsOnlyRe.hasMatch(token))
    return math.max(0.2, token.length * 0.25);
  if (_retainFormulaHeadRe.hasMatch(token) && token.length > 2) {
    final String body = token.replaceAll(_retainFormulaStripRe, '');
    return math.max(1.35, formulaVisible(body).length * 0.42);
  }
  if (token.runes.length == 1 && _retainZhRe.hasMatch(token)) return 1.0;
  if (_retainWordRe.hasMatch(token)) return math.max(1.0, token.length * 0.55);
  return 0.45;
}

/// demandUnits（:567）。
double demandUnits(String text) => retainTokens(
  text,
).fold<double>(0, (double sum, String t) => sum + tokenUnits(t));

/// zhCharCount（:568）。
int zhCharCount(String text) => _retainZhRe.allMatches(text).length;

/// sourceWordCount（:569）。
int sourceWordCount(String text) =>
    retainTokens(text).where(_retainWordRe.hasMatch).length;

/// lineStepOf（:570）。
double lineStepOf(double fontSize, double leadingEm) =>
    math.max(fontSize * 1.02, fontSize * (1.0 + leadingEm));

/// capacityUnits（:572-577）。
double capacityUnits({
  required double width,
  required double height,
  required double fontSize,
  required double leadingEm,
  double? visualLines,
}) {
  final double w = math.max(8.0, width);
  final double h = math.max(8.0, height);
  double lines = math.max(
    1,
    (h / lineStepOf(fontSize, leadingEm)).floorToDouble(),
  );
  if (visualLines != null && visualLines > 1) {
    lines = math.min(lines, math.max(1, visualLines + 1));
  }
  return lines * math.max(4.0, w / math.max(fontSize * 0.92, 1.0)) * 0.98;
}

/// layoutDensityRatio（:579-584）。
double layoutDensityRatio({
  required double width,
  required double height,
  required String text,
  required double fontSize,
  required double lineStep,
}) {
  final int zh = zhCharCount(text);
  if (!(fontSize > 0) || !(lineStep > 0) || zh <= 0) return 0;
  final double perLine = math.max(
    4.0,
    math.max(8.0, width) / math.max(fontSize * 0.92, 1.0),
  );
  return math.max(1.0, zh / perLine) * lineStep / math.max(8.0, height);
}

/// translationDensityRatio（:586-590）。
double translationDensityRatio(String sourceText, String translatedText) {
  final int words = sourceWordCount(sourceText);
  final int zh = zhCharCount(translatedText);
  return words > 0 && zh > 0 ? zh / words : 0;
}

/// denseSmallBox（:593-597）。
bool denseSmallBox({
  required double densityRatio,
  required double layoutDensity,
  required double pageBoxAreaRatio,
}) {
  if (!(pageBoxAreaRatio > 0 &&
      pageBoxAreaRatio <= RetainFit.smallPageBoxRatio)) {
    return false;
  }
  if (layoutDensity >= RetainFit.geometryDenseTrigger) return true;
  return densityRatio >= RetainFit.lengthDensityAuxTrigger &&
      layoutDensity >= RetainFit.geometryDenseTrigger - 0.08;
}

/// heavyDenseSmallBox（:599-603）。
bool heavyDenseSmallBox({
  required double densityRatio,
  required double layoutDensity,
  required double pageBoxAreaRatio,
}) {
  if (!(pageBoxAreaRatio > 0 &&
      pageBoxAreaRatio <= RetainFit.ultraSmallPageBoxRatio)) {
    return false;
  }
  if (layoutDensity >= RetainFit.geometryHeavyDenseTrigger) return true;
  return densityRatio >=
          math.max(
            RetainFit.heavyCompactRatio,
            RetainFit.lengthDensityAuxTrigger,
          ) &&
      layoutDensity >= RetainFit.geometryDenseTrigger;
}

class RetainBlockFitMetrics {
  const RetainBlockFitMetrics({
    required this.font,
    required this.leadingEm,
    required this.why,
    required this.isDenseBlock,
    required this.layoutDensity,
    required this.lengthDensity,
    required this.demand,
  });
  final double font;
  final double leadingEm;
  final String why;
  final bool isDenseBlock;
  final double layoutDensity;
  final double lengthDensity;
  final double demand;
}

/// fitTranslatedBlockMetrics（:606-650）。
RetainBlockFitMetrics fitTranslatedBlockMetrics({
  required bool isBody,
  required double fontSize,
  required double leadingEm,
  required double pageBodyFont,
  required double width,
  required double height,
  double? visualLines,
  required String sourceText,
  required String translatedText,
  required bool denseSmall,
  required bool heavyDenseSmall,
  bool wideAspect = false,
}) {
  final double demand = demandUnits(translatedText);
  final double lineStep = lineStepOf(fontSize, leadingEm);
  final double lengthDensity = translationDensityRatio(
    sourceText,
    translatedText,
  );
  final double layoutDensity = layoutDensityRatio(
    width: width,
    height: height,
    text: translatedText,
    fontSize: fontSize,
    lineStep: lineStep,
  );
  final bool isDenseBlock =
      lengthDensity >= RetainFit.compactTriggerRatio ||
      layoutDensity >= RetainFit.layoutCompactTriggerRatio;
  double font = fontSize;
  if (isBody && pageBodyFont > 0) {
    double floorGap = heavyDenseSmall ? 0.58 : (denseSmall ? 0.34 : 0.12);
    if (wideAspect) floorGap = math.max(0, floorGap - 0.1);
    font = _round2(math.max(font, pageBodyFont - floorGap));
  }
  RetainBlockFitMetrics out(double f, double l, String why) =>
      RetainBlockFitMetrics(
        font: f,
        leadingEm: l,
        why: why,
        isDenseBlock: isDenseBlock,
        layoutDensity: layoutDensity,
        lengthDensity: lengthDensity,
        demand: demand,
      );
  if (demand <= 0) return out(font, leadingEm, 'no-demand');
  final double capacity = capacityUnits(
    width: width,
    height: height,
    fontSize: font,
    leadingEm: leadingEm,
    visualLines: visualLines,
  );
  final double safeCapacity = wideAspect ? 1.0 : 0.96;
  final double safeLayout = wideAspect
      ? RetainFit.layoutDensitySafeMax + 0.03
      : RetainFit.layoutDensitySafeMax;
  if (capacity <= 0 ||
      (demand <= capacity * safeCapacity && layoutDensity < safeLayout)) {
    return out(font, leadingEm, 'fits');
  }
  final bool aggressive =
      heavyDenseSmall ||
      (denseSmall &&
          capacity > 0 &&
          demand > capacity * 1.04 &&
          layoutDensity >= RetainFit.layoutDensitySafeMax + 0.03) ||
      (capacity > 0 &&
          demand > capacity * (RetainFit.aggressiveDemandRatio + 0.1) &&
          layoutDensity >=
              RetainFit.layoutDensitySafeMax +
                  RetainFit.aggressiveLayoutDensityMargin);
  double bestFont = font;
  final int maxSteps = isBody
      ? (wideAspect
            ? (aggressive ? 1 : 0)
            : (aggressive ? 2 : (isDenseBlock ? 1 : 0)))
      : (aggressive ? 4 : (isDenseBlock ? 2 : 1));
  final bool denseAny = denseSmall || isDenseBlock;
  double minFont = math.max(
    denseAny ? 8.45 : 8.75,
    pageBodyFont > 0
        ? pageBodyFont -
              (heavyDenseSmall
                  ? 0.62
                  : denseSmall
                  ? 0.4
                  : 0.18)
        : (denseAny ? 8.45 : 8.75),
  );
  if (wideAspect) minFont = math.max(minFont, font - 0.06);
  for (var step = 1; step <= maxSteps; step++) {
    final double candidate = _round2(math.max(minFont, font - step * 0.12));
    if (demand <=
        capacityUnits(
              width: width,
              height: height,
              fontSize: candidate,
              leadingEm: leadingEm,
              visualLines: visualLines,
            ) *
            0.98) {
      return out(candidate, leadingEm, 'step' + step.toString());
    }
    bestFont = candidate;
  }
  if (isBody) {
    if (!aggressive) return out(bestFont, leadingEm, 'not-aggressive');
    final double emergencyLeading = _round2(
      math.max(denseAny ? 0.54 : 0.56, leadingEm - 0.01),
    );
    final double emergencyMin = math.max(
      denseAny ? 7.8 : 8.2,
      pageBodyFont > 0
          ? pageBodyFont -
                (heavyDenseSmall
                    ? 1.25
                    : denseSmall
                    ? 0.95
                    : 0.7)
          : (denseAny ? 7.8 : 8.2),
    );
    for (var step = 1; step < (denseAny ? 8 : 5); step++) {
      final double candidate = _round2(
        math.max(emergencyMin, bestFont - step * 0.14),
      );
      if (demand <=
          capacityUnits(
                width: width,
                height: height,
                fontSize: candidate,
                leadingEm: emergencyLeading,
                visualLines: visualLines,
              ) *
              0.98) {
        return out(candidate, emergencyLeading, 'emergency' + step.toString());
      }
      bestFont = candidate;
    }
    return out(bestFont, emergencyLeading, 'emergency-floor');
  }
  return out(bestFont, leadingEm, 'non-body-steps');
}

/// percentile（typography-retain.js:502-506 / retain-body.js:674-677）：只取 >0，
/// 升序，index=floor((len-1)*q)，不四舍五入；空 → 0。
double percentile(List<double> values, double q) {
  final List<double> sorted = values.where((double v) => v > 0).toList()
    ..sort();
  if (sorted.isEmpty) return 0;
  return sorted[((sorted.length - 1) * q).floor()];
}
