import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/retain_geometry.dart' show RetainRect;
import 'package:flutter_ocr/ocr/translate/retain_typography.dart';

// 黄金值来自 Node 直接运行原库:
// G:/OCRPDF/retain-pdf/backend/rendering-engine/engine/src/fit-model/typography-retain.js
// （脚本 .tmp/golden_typography.js → .tmp/golden_typography.json）。
void main() {
  test('bodyLeadingEm 对照原库黄金值', () {
    expect(bodyLeadingEm(fontSize: 10), 0.55);
    expect(bodyLeadingEm(fontSize: 10, sourcePitch: 12), 0.51);
    expect(
      bodyLeadingEm(fontSize: 10, sourcePitch: 12, wideAspect: true),
      0.44,
    );
    expect(
      bodyLeadingEm(fontSize: 10, sourcePitch: 12, compactness: 0.5),
      0.51,
    );
    expect(bodyLeadingEm(fontSize: 10, densityRatioX: 0.9), 0.55);
    expect(bodyLeadingEm(fontSize: 10, formulaWeight: 0.1), 0.55);
    expect(
      bodyLeadingEm(fontSize: 10, compactness: 0.9, wideAspect: true),
      0.48,
    );
  });

  test('nonBodyLeadingEm 对照原库黄金值', () {
    expect(nonBodyLeadingEm(fontSize: 10), 0.47);
    expect(nonBodyLeadingEm(fontSize: 10, sourcePitch: 12), 0.32);
    expect(nonBodyLeadingEm(fontSize: 10, densityRatioX: 0.95), 0.47);
    expect(nonBodyLeadingEm(fontSize: 10, formulaWeight: 0.2), 0.47);
  });

  test('estimatedDensity / formulaEstimateDiscount 对照原库', () {
    expect(
      estimatedDensity(lines: 3, fontSize: 10, leadingEm: 0.5, boxHeight: 40),
      closeTo(1.125, 1e-9),
    );
    expect(
      estimatedDensity(
        lines: 1,
        fontSize: 10,
        leadingEm: 0.5,
        boxHeight: 4,
        formulaDiscount: 0.9,
      ),
      closeTo(1.6875, 1e-9),
    );
    expect(formulaEstimateDiscount(10, const <String>[]), 1.0);
    expect(formulaEstimateDiscount(10, <String>['x']), 0.968);
    expect(
      formulaEstimateDiscount(10, <String>[r'\frac{a}{b}', 'x^2', 'y']),
      0.919,
    );
    expect(formulaEstimateDiscount(0, <String>[r'\sqrt{x}']), 0.885);
  });

  test('sameColumn 对照原库', () {
    RetainRect r(double l, double t, double rt, double b) =>
        RetainRect(l, t, rt, b);
    expect(sameColumn(r(10, 0, 110, 10), r(12, 20, 112, 30), 0), isTrue);
    expect(sameColumn(r(10, 0, 110, 10), r(60, 20, 160, 30), 0), isFalse);
    expect(sameColumn(r(10, 0, 60, 10), r(200, 20, 300, 30), 0), isFalse);
    expect(sameColumn(r(10, 0, 60, 10), r(22, 20, 90, 30), 0), isTrue);
  });

  test('shortRegionExpansion 对照原库（s1 右扩到 170.6）', () {
    final items = <ShortRegionItem>[
      ShortRegionItem(
        id: 'a1',
        anchor: true,
        box: RetainRect(37, 100, 246, 140),
      ),
      ShortRegionItem(
        id: 'a2',
        anchor: true,
        box: RetainRect(37, 150, 240, 190),
      ),
      ShortRegionItem(
        id: 's1',
        anchor: false,
        box: RetainRect(38, 200, 140, 210),
      ),
      ShortRegionItem(
        id: 's2',
        anchor: false,
        box: RetainRect(38, 220, 230, 250),
      ),
    ];
    final m = shortRegionExpansion(items, 503.28);
    expect(m.keys.toList(), <String>['s1']);
    expect(m['s1'], closeTo(170.6, 1e-9));
    final m0 = shortRegionExpansion(items, 0);
    expect(m0['s1'], closeTo(170.6, 1e-9));
  });

  test('shortBodyTargetFont / smoothFontPair / harmonizeBand 对照原库', () {
    expect(shortBodyTargetFont(10, 12), 11.8);
    expect(shortBodyTargetFont(10, 10.5), 10.5);
    expect(shortBodyTargetFont(10, 0), 0);
    expect(shortBodyTargetFont(0, 12), 0);

    final p1 = smoothFontPair(
      smallerFont: 10,
      largerFont: 10.2,
      relaxed: false,
    );
    expect(p1.smaller, 10);
    expect(p1.larger, 10.2);
    final p2 = smoothFontPair(
      smallerFont: 10,
      largerFont: 11.0,
      relaxed: false,
    );
    expect(p2.smaller, 10.46);
    expect(p2.larger, 10.7);
    final p3 = smoothFontPair(
      smallerFont: 10,
      largerFont: 11.0,
      relaxed: true,
      growCap: 10.2,
    );
    expect(p3.smaller, 10.2);
    expect(p3.larger, 10.54);
    final p4 = smoothFontPair(
      smallerFont: 6.5,
      largerFont: 7.5,
      relaxed: false,
    );
    expect(p4.smaller, 6.96);
    expect(p4.larger, 7.2);

    expect(harmonizeBand(10.5, 10.0, 0.14), 10.14);
    expect(harmonizeBand(9.0, 10.0, 0.14), 9.86);
    expect(harmonizeBand(10.03, 10.0, 0.14), 10.03);
  });

  test('lowQuantileFontTarget / annotation* / unifyDecision 对照原库', () {
    expect(lowQuantileFontTarget(<double>[8, 9, 10, 11, 12]), 9);
    expect(lowQuantileFontTarget(<double>[10, 10, 10]), 10);
    expect(lowQuantileFontTarget(<double>[5, 10, 10, 10, 10]), 10);
    expect(lowQuantileFontTarget(<double>[10]), 10);
    expect(lowQuantileFontTarget(<double>[]), 0);

    expect(annotationFonts(<double>[5, 10, 10, 10]), <double>[10, 10, 10]);
    expect(annotationFonts(<double>[9.5, 10, 10, 10]), <double>[
      9.5,
      10,
      10,
      10,
    ]);
    expect(annotationTarget(<double>[5, 10, 10, 10], 'caption', 0), 10);
    expect(annotationTarget(<double>[5, 10, 10, 10], 'footnote', 12), 9.84);
    expect(annotationTarget(<double>[], 'caption', 0), 0);
    expect(annotationUnifiedFont(10, 9.3, 'caption'), 9.3);
    expect(annotationUnifiedFont(9, 9.5, 'footnote'), 9.08);
    expect(annotationCappedFont(12, 'footnote', 10), 8.2);

    expect(
      unifyDecision(currentFont: 10.05, targetFont: 10, densityAtTarget: 2),
      'target',
    );
    expect(
      unifyDecision(currentFont: 11, targetFont: 10, densityAtTarget: 2),
      'target',
    );
    expect(
      unifyDecision(currentFont: 9, targetFont: 10, densityAtTarget: 1.2),
      'target',
    );
    expect(
      unifyDecision(currentFont: 9, targetFont: 10, densityAtTarget: 1.0),
      'target',
    );
    expect(
      unifyDecision(
        currentFont: 9,
        targetFont: 10,
        densityAtTarget: 1.2,
        directRender: false,
      ),
      'keep',
    );
  });

  test('slack/权重/恢复密度/欠填函数 对照原库', () {
    expect(densitySlackRatio(0.5), closeTo(0.16666666666666663, 1e-12));
    expect(densitySlackRatio(0.8), 0);
    expect(densitySlackRatio(0.2), closeTo(0.6666666666666666, 1e-12));
    expect(shortLineWeight(1), 1);
    expect(shortLineWeight(3), 0.5);
    expect(shortLineWeight(5), 0);
    expect(heightSlackWeight(30, 10, 2), closeTo(8 / 30, 1e-12));
    expect(heightSlackWeight(10, 10, 2), 0);
    expect(sourceLineRichWeight(8, 2), 1);
    expect(sourceLineRichWeight(1, 2), 0);
    expect(
      fontForRecoveryDensity(10, 0.64),
      closeTo(11.180339887498949, 1e-12),
    );
    expect(fontForRecoveryDensity(0, 0.5), 0);

    expect(
      underfillTargetFont(
        fontSize: 10,
        density: 0.5,
        pageFontTarget: 10.4,
        pageUnderfillRatio: 0.5,
        lineCount: 5,
        boxHeight: 60,
        sourceLines: 6,
      ),
      closeTo(10.26332934360604, 1e-12),
    );
    expect(
      underfillTargetFont(
        fontSize: 10,
        density: 0.5,
        pageFontTarget: 10.4,
        pageUnderfillRatio: 0.5,
        lineCount: 1,
        boxHeight: 60,
        sourceLines: 6,
      ),
      10,
    );
    expect(
      underfillTargetFont(
        fontSize: 10,
        density: 0.7,
        pageFontTarget: 10.0,
        pageUnderfillRatio: 0.2,
        lineCount: 10,
        boxHeight: 20,
        sourceLines: 0,
      ),
      10,
    );
    expect(
      underfillTargetFont(
        fontSize: 10,
        density: 0.3,
        pageFontTarget: 10.0,
        pageUnderfillRatio: 0.9,
        lineCount: 4,
        boxHeight: 80,
        sourceLines: 7,
      ),
      closeTo(10.66264797236527, 1e-12),
    );

    expect(underfillDensityLimit(4, 5), 0.8);
    expect(underfillDensityLimit(6, 5), 0.8);
    expect(underfillDensityLimit(8, 0), 0.8);
    expect(recoveryDensityTarget(2, true), 0.72);
    expect(recoveryDensityTarget(3, false), 0.68);
    expect(recoveryDensityTarget(3, true), 0.8);
    expect(recoveryLeadingCap(2, 8), 0.7);
    expect(recoveryLeadingCap(3, 0), 0.7);
    expect(recoveryLeadingCap(4, 4), 0.7);
    expect(recoveryLeadingCap(4, 9), closeTo(0.8927272727272727, 1e-12));
  });

  test('percentile：只取 >0、floor((n-1)q)、不四舍五入', () {
    expect(percentile(<double>[1, 2, 3, 4], 0.42), 2);
    expect(percentile(<double>[0, -1, 5], 0.5), 5);
    expect(percentile(<double>[], 0.42), 0);
    expect(percentile(<double>[3, 1, 2], 0.42), 1);
  });
}
