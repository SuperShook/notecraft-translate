import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/retain_geometry.dart' show RetainRect;
import 'package:flutter_ocr/ocr/translate/retain_typography.dart';
import 'package:flutter_ocr/ocr/translate/retain_widen_policy.dart';

// 黄金值来自 Node 直接运行原库 typography-retain.js FIT 层与 widen-policy.js
// （.tmp/golden_fit_widen.js → .tmp/golden_fit_widen.json）。
void main() {
  const en =
      'The quick brown fox jumps over the lazy dog and keeps running across the field.';
  const zh = '敏捷的棕色狐狸跳过了懒狗并且继续在田野里奔跑着跨过了许多障碍物一直向前';

  test(
    'FIT 层：demandUnits / capacityUnits / layoutDensityRatio / translationDensityRatio',
    () {
      expect(demandUnits(en), closeTo(39.15, 1e-9));
      expect(demandUnits(zh), closeTo(35, 1e-9));
      expect(
        demandUnits(r'Formula $x^2+y^2=r^2$ and \frac{a}{b} end'),
        closeTo(19.22, 1e-9),
      );
      expect(demandUnits(''), 0);
      expect(demandUnits('a b 中文，标点。'), closeTo(7.4, 1e-9));

      expect(
        capacityUnits(width: 200, height: 100, fontSize: 10, leadingEm: 0.5),
        closeTo(127.8260869565217, 1e-9),
      );
      expect(
        capacityUnits(
          width: 200,
          height: 100,
          fontSize: 10,
          leadingEm: 0.5,
          visualLines: 2,
        ),
        closeTo(63.91304347826085, 1e-9),
      );
      expect(
        capacityUnits(width: 4, height: 4, fontSize: 10, leadingEm: 0.5),
        closeTo(3.92, 1e-9),
      );

      expect(
        layoutDensityRatio(
          width: 200,
          height: 100,
          text: zh,
          fontSize: 10,
          lineStep: 15,
        ),
        closeTo(0.24150000000000005, 1e-9),
      );
      expect(
        layoutDensityRatio(
          width: 200,
          height: 100,
          text: en,
          fontSize: 10,
          lineStep: 15,
        ),
        0,
      );

      expect(
        translationDensityRatio(en, zh),
        closeTo(2.3333333333333335, 1e-9),
      );
      expect(translationDensityRatio(en, en), 0);
      expect(translationDensityRatio('', zh), 0);
    },
  );

  test('FIT 层：denseSmallBox / heavyDenseSmallBox', () {
    expect(
      denseSmallBox(
        densityRatio: 1.2,
        layoutDensity: 0.9,
        pageBoxAreaRatio: 0.05,
      ),
      isTrue,
    );
    expect(
      denseSmallBox(
        densityRatio: 1.1,
        layoutDensity: 0.9,
        pageBoxAreaRatio: 0.05,
      ),
      isTrue,
    );
    expect(
      denseSmallBox(
        densityRatio: 1.2,
        layoutDensity: 0.8,
        pageBoxAreaRatio: 0.05,
      ),
      isTrue,
    );
    expect(
      denseSmallBox(
        densityRatio: 1.2,
        layoutDensity: 0.9,
        pageBoxAreaRatio: 0.07,
      ),
      isFalse,
    );
    expect(
      heavyDenseSmallBox(
        densityRatio: 1.2,
        layoutDensity: 0.99,
        pageBoxAreaRatio: 0.03,
      ),
      isTrue,
    );
    expect(
      heavyDenseSmallBox(
        densityRatio: 1.0,
        layoutDensity: 0.9,
        pageBoxAreaRatio: 0.03,
      ),
      isFalse,
    );
    expect(
      heavyDenseSmallBox(
        densityRatio: 1.2,
        layoutDensity: 0.99,
        pageBoxAreaRatio: 0.05,
      ),
      isFalse,
    );
  });

  test('fitTranslatedBlockMetrics 对照原库黄金值（13 例）', () {
    RetainBlockFitMetrics mk(
      bool isBody,
      double w,
      double h, {
      String? translatedText,
      String? sourceText,
      double leadingEm = 0.55,
      double pageBodyFont = 10.2,
      bool denseSmall = false,
      bool heavyDenseSmall = false,
      bool wideAspect = false,
    }) => fitTranslatedBlockMetrics(
      isBody: isBody,
      fontSize: 10,
      leadingEm: leadingEm,
      pageBodyFont: pageBodyFont,
      width: w,
      height: h,
      sourceText: sourceText ?? en,
      translatedText: translatedText ?? zh,
      denseSmall: denseSmall,
      heavyDenseSmall: heavyDenseSmall,
      wideAspect: wideAspect,
    );

    void check(
      RetainBlockFitMetrics m,
      double font,
      double leading,
      String why,
    ) {
      expect(m.font, closeTo(font, 1e-9), reason: why);
      expect(m.leadingEm, closeTo(leading, 1e-9), reason: why);
      expect(m.why, why);
    }

    check(mk(true, 420, 200), 10.08, 0.55, 'fits');
    check(mk(true, 420, 200, translatedText: ''), 10.08, 0.55, 'no-demand');
    check(mk(false, 100, 40), 10.02, 0.55, 'non-body-steps');
    check(mk(false, 30, 30, leadingEm: 0.56), 10.02, 0.56, 'non-body-steps');
    check(mk(false, 30, 30, denseSmall: true), 9.8, 0.55, 'non-body-steps');
    check(
      mk(false, 30, 30, denseSmall: true, heavyDenseSmall: true),
      9.58,
      0.55,
      'non-body-steps',
    );
    check(mk(true, 30, 30, denseSmall: true), 9.25, 0.54, 'emergency-floor');
    check(mk(true, 30, 25, denseSmall: true), 9.25, 0.54, 'emergency-floor');
    check(mk(true, 60, 50, wideAspect: true), 9.5, 0.54, 'emergency-floor');
    check(
      mk(
        true,
        30,
        25,
        denseSmall: true,
        heavyDenseSmall: true,
        pageBodyFont: 11,
      ),
      9.75,
      0.54,
      'emergency-floor',
    );
    check(
      mk(true, 120, 90, translatedText: zh + zh),
      10.02,
      0.55,
      'not-aggressive',
    );
    check(
      mk(false, 100, 100, translatedText: en, sourceText: en),
      10,
      0.55,
      'fits',
    );
    check(
      mk(false, 60, 40, translatedText: zh, sourceText: en, leadingEm: 0.47),
      10.02,
      0.47,
      'non-body-steps',
    );
  });

  test(
    'widen-policy：DEFAULTS / resolve 校验 / sameColumn / columnRight / besideLimit',
    () {
      const p = RetainWidenParams.defaults;
      expect(p.slack, 0.02);
      expect(p.columnLeftTolerance, 18);
      expect(p.gap, 2);
      expect(p.margin, 4);
      expect(p.minGain, 0.5);
      final p2 = p.resolve(<String, double>{'slack': 0.05, 'gap': 3});
      expect(p2.slack, 0.05);
      expect(p2.gap, 3);
      expect(
        () => p.resolve(<String, double>{'bogus': 1}),
        throwsArgumentError,
      );
      expect(() => p.resolve(<String, double>{'gap': -1}), throwsArgumentError);
      RetainRect b(double l, double t, double r, double bt) =>
          RetainRect(l, t, r, bt);
      final nb = <RetainRect>[
        b(50, 0, 300, 40),
        b(50, 50, 280, 90),
        b(400, 0, 480, 40),
      ];
      expect(
        widenSameColumn(b(50, 100, 150, 120), b(52, 200, 160, 220), p),
        isTrue,
      );
      expect(
        widenSameColumn(b(50, 100, 150, 120), b(100, 200, 190, 220), p),
        isTrue,
      );
      expect(
        widenSameColumn(b(50, 100, 150, 120), b(120, 200, 160, 220), p),
        isTrue,
      );
      expect(widenColumnRight(b(50, 100, 150, 120), nb, p), 300);
      expect(
        widenBesideLimit(b(50, 100, 150, 120), <RetainRect>[
          b(160, 105, 200, 140),
          b(200, 105, 240, 140),
          b(100, 105, 140, 140),
        ], p),
        158,
      );
    },
  );

  test('widenedRight 对照原库黄金值（7 例）', () {
    const p = RetainWidenParams.defaults;
    RetainRect b(double l, double t, double r, double bt) =>
        RetainRect(l, t, r, bt);
    final box = b(50, 100, 150, 120);
    final nb = <RetainRect>[
      b(50, 0, 300, 40),
      b(50, 50, 280, 90),
      b(400, 0, 480, 40),
    ];
    expect(
      widenedRight(
        box: box,
        need: 180,
        neighbours: nb,
        others: nb,
        pageWidth: 500,
        params: p,
      ),
      233.6,
    );
    expect(
      widenedRight(
        box: box,
        need: 90,
        neighbours: nb,
        others: nb,
        pageWidth: 500,
        params: p,
      ),
      isNull,
    );
    expect(
      widenedRight(
        box: box,
        need: 180,
        neighbours: const <RetainRect>[],
        others: nb,
        pageWidth: 500,
        params: p,
      ),
      isNull,
    );
    expect(
      widenedRight(
        box: box,
        need: 500,
        neighbours: nb,
        others: nb,
        pageWidth: 500,
        params: p,
      ),
      300,
    );
    expect(
      widenedRight(
        box: box,
        need: 200,
        neighbours: nb,
        others: <RetainRect>[b(160, 105, 200, 140)],
        pageWidth: 500,
        params: p,
      ),
      158,
    );
    expect(
      widenedRight(
        box: box,
        need: 200,
        neighbours: nb,
        others: const <RetainRect>[],
        pageWidth: 300,
        params: p,
      ),
      254,
    );
    expect(
      widenedRight(
        box: box,
        need: 180,
        neighbours: nb,
        others: nb,
        pageWidth: 500,
        params: p.resolve(<String, double>{'slack': 0.5, 'minGain': 20}),
      ),
      300,
    );
  });
}
