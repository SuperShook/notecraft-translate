import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/retain_fill_policy.dart';

// 黄金值来自 Node 直接运行上游 fit-model/fill-policy.js（.tmp/golden_fill.js）。
void main() {
  const RetainFillParams p = RetainFillParams.defaults;
  test('DEFAULTS / resolve 与错误分支', () {
    expect(p.c, 0.3);
    expect(p.fontShare, 0.4);
    expect(p.fontMax, 1.06);
    expect(p.lineRatioMax, 1.5);
    expect(p.pageSpread, 0.1);
    expect(p.pageShrink, 3);
    expect(p.reserveEm, 0.5);
    final RetainFillParams q = p.resolve(<String, double>{
      'c': 0.25,
      'fontShare': 0.5,
    });
    expect(q.c, 0.25);
    expect(q.fontShare, 0.5);
    expect(q.fontMax, 1.06);
    expect(
      () => p.resolve(<String, double>{'bogus': 1}),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          'fill policy: unknown parameter bogus',
        ),
      ),
    );
    expect(
      () => p.resolve(<String, double>{'c': -1}),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          'fill policy: c must be a non-negative number',
        ),
      ),
    );
    expect(
      () => p.resolve(<String, double>{'fontMax': 0.9}),
      throwsArgumentError,
    );
    expect(
      () => p.resolve(<String, double>{'fontShare': 1.2}),
      throwsArgumentError,
    );
  });
  test('saturate / weightedMedian / shrinkToward / targetFill / inflation', () {
    expect(fillSaturate(1, 2), closeTo(0.9242343145200195, 1e-12));
    expect(fillSaturate(-1, 2), closeTo(-0.9242343145200195, 1e-12));
    expect(fillSaturate(10, 0.1), closeTo(0.1, 1e-12));
    expect(fillSaturate(5, 0), closeTo(0, 1e-12));
    expect(fillSaturate(0, 3), closeTo(0, 1e-12));
    expect(fillWeightedMedian([1, 2, 3], [1, 1, 1]), closeTo(2.0, 1e-12));
    expect(fillWeightedMedian([1, 2, 3], [1, 5, 1]), closeTo(2.0, 1e-12));
    expect(fillWeightedMedian([1, 2, 3], [0, 0, 0]), closeTo(2.0, 1e-12));
    expect(fillWeightedMedian([5, 7], [2, 2]), closeTo(5.0, 1e-12));
    expect(
      fillShrinkToward(0.8, 2, 0.6, 3),
      closeTo(0.6799999999999999, 1e-12),
    );
    expect(fillShrinkToward(double.nan, 2, 0.6, 3), 0.6);
    expect(fillShrinkToward(0.8, 0, 0.6, 3), 0.6);
    expect(fillTargetFill(-1, p), closeTo(0.7, 1e-12));
    expect(fillTargetFill(0, p), closeTo(0.7, 1e-12));
    expect(fillTargetFill(0.5, p), closeTo(0.85, 1e-12));
    expect(fillTargetFill(1, p), closeTo(1, 1e-12));
    expect(fillTargetFill(2, p), closeTo(1, 1e-12));
    expect(fillInflation(0.9, 0.5), closeTo(1.8, 1e-12));
    expect(fillInflation(0.9, 0), closeTo(1.0, 1e-12));
    expect(fillInflation(0.5, 0.9), closeTo(1.0, 1e-12));
  });
  test('fontScale / lineRatioFor', () {
    expect(fillFontScale(1, p), closeTo(1, 1e-12));
    expect(fillFontScale(1.2, p), closeTo(1.032876807753447, 1e-12));
    expect(fillFontScale(3, p), closeTo(1.0599345027554932, 1e-12));
    expect(fillFontScale(0.8, p), closeTo(0.9631396038512723, 1e-12));
    expect(
      fillLineRatioFor(1.2, 1.02, 1.25, p),
      closeTo(1.4083737446171667, 1e-12),
    );
    expect(fillLineRatioFor(1, 1, 1.25, p), closeTo(1.25, 1e-12));
    expect(
      fillLineRatioFor(2, 1.05, 1.1, p),
      closeTo(1.4805574455659034, 1e-12),
    );
  });
  test('plan：空/无效返回 null；单页/多页/页 shrink/spread', () {
    expect(retainFillPlan(const [], baseRatio: 1.2), isNull);
    expect(
      retainFillPlan(
        const <({int page, double rho, double weight, double fill})>[
          (page: 0, rho: 0.8, weight: 300, fill: 0.7),
        ],
        baseRatio: 0,
      ),
      isNull,
    );
    expect(
      retainFillPlan(
        const <({int page, double rho, double weight, double fill})>[
          (page: 0, rho: 0, weight: 300, fill: 0.7),
        ],
        baseRatio: 1.2,
      ),
      isNull,
    );
    final RetainFillPlan? p1 = retainFillPlan(
      const <({int page, double rho, double weight, double fill})>[
        (page: 0, rho: 0.8, weight: 300, fill: 0.7),
        (page: 0, rho: 0.6, weight: 300, fill: 0.5),
      ],
      baseRatio: 1.25,
    );
    expect(p1, isNotNull);
    expect(p1!.book.rho, closeTo(0.6, 1e-12));
    expect(p1!.book.fill, closeTo(0.5, 1e-12));
    expect(p1!.book.target, closeTo(0.88, 1e-12));
    expect(p1!.book.k, closeTo(1.76, 1e-12));
    expect(p1!.book.fontScale, closeTo(1.0575053275288828, 1e-12));
    expect(p1!.book.lineRatio, closeTo(1.4962504161133905, 1e-12));
    expect(p1!.book.paragraphs, closeTo(2.0, 1e-12));
    expect(p1!.pages[0]!.rho, closeTo(0.6399999999999999, 1e-12));
    expect(p1!.pages[0]!.fill, closeTo(0.54, 1e-12));
    expect(p1!.pages[0]!.target, closeTo(0.892, 1e-12));
    expect(p1!.pages[0]!.k, closeTo(1.6518518518518517, 1e-12));
    expect(p1!.pages[0]!.lineRatio, closeTo(1.4925444277521733, 1e-12));
    expect(p1!.pages[0]!.paragraphs, closeTo(2.0, 1e-12));
    final RetainFillPlan? p2 = retainFillPlan(
      const <({int page, double rho, double weight, double fill})>[
        (page: 0, rho: 0.8, weight: 300, fill: 0.7),
        (page: 1, rho: 0.5, weight: 200, fill: 0.4),
        (page: 1, rho: 0.6, weight: 200, fill: 0.45),
      ],
      baseRatio: 1.2,
      params: RetainFillParams.defaults.resolve(<String, double>{
        'pageSpread': 0.2,
      }),
    );
    expect(p2, isNotNull);
    expect(p2!.pages[0]!.rho, closeTo(0.6499999999999999, 1e-12));
    expect(p2!.pages[0]!.fill, closeTo(0.5125, 1e-12));
    expect(p2!.pages[0]!.target, closeTo(0.895, 1e-12));
    expect(p2!.pages[0]!.k, closeTo(1.7463414634146344, 1e-12));
    expect(p2!.pages[0]!.lineRatio, closeTo(1.4876930359218654, 1e-12));
    expect(p2!.pages[0]!.paragraphs, closeTo(1.0, 1e-12));
    expect(p2!.pages[1]!.rho, closeTo(0.58, 1e-12));
    expect(p2!.pages[1]!.fill, closeTo(0.44000000000000006, 1e-12));
    expect(p2!.pages[1]!.target, closeTo(0.874, 1e-12));
    expect(p2!.pages[1]!.k, closeTo(1.986363636363636, 1e-12));
    expect(p2!.pages[1]!.lineRatio, closeTo(1.4960577453473356, 1e-12));
    expect(p2!.pages[1]!.paragraphs, closeTo(2.0, 1e-12));
  });
}
