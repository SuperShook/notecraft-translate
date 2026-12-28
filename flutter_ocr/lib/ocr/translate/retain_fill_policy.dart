// retain_fill_policy.dart —— 移植上游 fit-model/fill-policy.js（全文件）：
// DEFAULTS/resolve/saturate/weightedMedian/shrinkToward/targetFill/inflation/fontScale/lineRatioFor/plan。
library;

import 'dart:math' as math;

class RetainFillParams {
  const RetainFillParams({
    this.c = 0.3,
    this.fontShare = 0.4,
    this.fontMax = 1.06,
    this.lineRatioMax = 1.5,
    this.pageSpread = 0.1,
    this.pageShrink = 3,
    this.reserveEm = 0.5,
  });
  final double c;
  final double fontShare;
  final double fontMax;
  final double lineRatioMax;
  final double pageSpread;
  final double pageShrink;
  final double reserveEm;
  static const RetainFillParams defaults = RetainFillParams();

  RetainFillParams resolve(Map<String, double> overrides) {
    var out = <String, double>{
      'c': c,
      'fontShare': fontShare,
      'fontMax': fontMax,
      'lineRatioMax': lineRatioMax,
      'pageSpread': pageSpread,
      'pageShrink': pageShrink,
      'reserveEm': reserveEm,
    };
    for (final e in overrides.entries) {
      if (!out.containsKey(e.key)) {
        throw ArgumentError('fill policy: unknown parameter ' + e.key);
      }
      final double v = e.value;
      if (!v.isFinite || v < 0) {
        throw ArgumentError(
          'fill policy: ' + e.key + ' must be a non-negative number',
        );
      }
      out[e.key] = v;
    }
    if (out['fontMax']! < 1)
      throw ArgumentError('fill policy: fontMax must be at least 1');
    if (out['fontShare']! > 1)
      throw ArgumentError('fill policy: fontShare must be at most 1');
    return RetainFillParams(
      c: out['c']!,
      fontShare: out['fontShare']!,
      fontMax: out['fontMax']!,
      lineRatioMax: out['lineRatioMax']!,
      pageSpread: out['pageSpread']!,
      pageShrink: out['pageShrink']!,
      reserveEm: out['reserveEm']!,
    );
  }
}

double retainTanh(double x) {
  if (x > 20) return 1.0;
  if (x < -20) return -1.0;
  final double e2 = math.exp(2 * x);
  return (e2 - 1) / (e2 + 1);
}

double fillSaturate(double x, double m) => m > 0 ? m * retainTanh(x / m) : 0;

double fillMedian(List<double> values) {
  final List<double> sorted = values.where((double v) => v.isFinite).toList()
    ..sort();
  if (sorted.isEmpty) return double.nan;
  final int mid = sorted.length >> 1;
  return sorted.length.isOdd
      ? sorted[mid]
      : (sorted[mid - 1] + sorted[mid]) / 2;
}

double fillWeightedMedian(List<double> values, List<double> weights) {
  final List<({double value, double weight})> pairs =
      <({double value, double weight})>[];
  for (var i = 0; i < values.length; i++) {
    final double w = weights[i] > 0 ? weights[i] : 0;
    if (values[i].isFinite && w > 0) pairs.add((value: values[i], weight: w));
  }
  pairs.sort((a, b) => a.value.compareTo(b.value));
  if (pairs.isEmpty) return fillMedian(values);
  final double half = pairs.fold<double>(0, (s, p) => s + p.weight) / 2;
  var acc = 0.0;
  for (final p in pairs) {
    acc += p.weight;
    if (acc >= half) return p.value;
  }
  return pairs.last.value;
}

double fillShrinkToward(
  double pageValue,
  int count,
  double bookValue,
  double shrink,
) {
  if (!pageValue.isFinite || count <= 0) return bookValue;
  return (count * pageValue + shrink * bookValue) / (count + shrink);
}

double fillTargetFill(double rho, RetainFillParams p) =>
    1 - p.c * (1 - math.min(math.max(rho, 0), 1));

double fillInflation(double target, double fill) =>
    fill > 0 ? math.max(1, target / fill) : 1;

double fillFontScale(double kBook, RetainFillParams p) => math.exp(
  fillSaturate((p.fontShare / 2) * math.log(kBook), math.log(p.fontMax)),
);

double fillLineRatioFor(
  double k,
  double scale,
  double baseRatio,
  RetainFillParams p,
) {
  final double wanted = math.max(0, math.log(k) - 2 * math.log(scale));
  return baseRatio *
      math.exp(fillSaturate(wanted, math.log(p.lineRatioMax / baseRatio)));
}

class RetainFillBook {
  const RetainFillBook({
    required this.rho,
    required this.fill,
    required this.target,
    required this.k,
    required this.fontScale,
    required this.lineRatio,
    required this.paragraphs,
  });
  final double rho;
  final double fill;
  final double target;
  final double k;
  final double fontScale;
  final double lineRatio;
  final int paragraphs;
}

class RetainFillPage {
  const RetainFillPage({
    required this.rho,
    required this.fill,
    required this.target,
    required this.k,
    required this.lineRatio,
    required this.paragraphs,
  });
  final double rho;
  final double fill;
  final double target;
  final double k;
  final double lineRatio;
  final int paragraphs;
}

class RetainFillPlan {
  const RetainFillPlan({required this.book, required this.pages});
  final RetainFillBook book;
  final Map<int, RetainFillPage> pages;
}

/// plan(paragraphs, {baseRatio, params})（fill-policy.js）。
RetainFillPlan? retainFillPlan(
  List<({int page, double rho, double weight, double fill})> paragraphs, {
  required double baseRatio,
  RetainFillParams params = RetainFillParams.defaults,
}) {
  final List<({int page, double rho, double weight, double fill})> usable =
      <({int page, double rho, double weight, double fill})>[
        for (final p in paragraphs)
          if (p.rho.isFinite && p.rho > 0 && p.fill.isFinite && p.fill > 0) p,
      ];
  if (usable.isEmpty || !(baseRatio > 0)) return null;
  final double bookRho = fillWeightedMedian(
    <double>[for (final p in usable) p.rho],
    <double>[for (final p in usable) p.weight],
  );
  final double bookFill = fillWeightedMedian(
    <double>[for (final p in usable) p.fill],
    <double>[for (final p in usable) p.weight],
  );
  final double bookTarget = fillTargetFill(bookRho, params);
  final double kBook = fillInflation(bookTarget, bookFill);
  final double scale = fillFontScale(kBook, params);
  final double bookLineRatio = fillLineRatioFor(
    kBook,
    scale,
    baseRatio,
    params,
  );
  final Map<int, List<({int page, double rho, double weight, double fill})>>
  byPage = <int, List<({int page, double rho, double weight, double fill})>>{};
  for (final p in usable) {
    (byPage[p.page] ??=
            <({int page, double rho, double weight, double fill})>[])
        .add(p);
  }
  final Map<int, RetainFillPage> pages = <int, RetainFillPage>{};
  for (final MapEntry<
        int,
        List<({int page, double rho, double weight, double fill})>
      >
      e
      in byPage.entries) {
    final List<({int page, double rho, double weight, double fill})> list =
        e.value;
    final double rho = fillShrinkToward(
      fillMedian(<double>[for (final p in list) p.rho]),
      list.length,
      bookRho,
      params.pageShrink,
    );
    final double fill = fillShrinkToward(
      fillMedian(<double>[for (final p in list) p.fill]),
      list.length,
      bookFill,
      params.pageShrink,
    );
    final double target = fillTargetFill(rho, params);
    final double k = fillInflation(target, fill);
    final double free = fillLineRatioFor(k, scale, baseRatio, params);
    final double lineRatio = math.min(
      params.lineRatioMax,
      math.max(
        baseRatio,
        bookLineRatio + fillSaturate(free - bookLineRatio, params.pageSpread),
      ),
    );
    pages[e.key] = RetainFillPage(
      rho: rho,
      fill: fill,
      target: target,
      k: k,
      lineRatio: lineRatio,
      paragraphs: list.length,
    );
  }
  return RetainFillPlan(
    book: RetainFillBook(
      rho: bookRho,
      fill: bookFill,
      target: bookTarget,
      k: kBook,
      fontScale: scale,
      lineRatio: bookLineRatio,
      paragraphs: usable.length,
    ),
    pages: pages,
  );
}
