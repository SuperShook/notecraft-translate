import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/translated_layout.dart';

void main() {
  group('拟合器 v2（照 PageBridge 与 retain-pdf）', () {
    test('原字号装得下 → base，字号不变', () {
      final r = fitTextInto(
        text: '短文本',
        boxWidth: 200,
        boxHeight: 100,
        preferredFontSize: 12,
      );
      expect(r.tier, FitTier.base);
      expect(r.fontSize, 12);
      expect(r.fits, isTrue);
      expect(r.overflowPt, 0);
      expect(r.usedHeight, lessThanOrEqualTo(100));
    });

    test('只缩字号 → shrink，字号落在软下限之上', () {
      final text = '中' * 30;
      final r = fitTextInto(
        text: text,
        boxWidth: 100,
        boxHeight: 30,
        preferredFontSize: 12,
      );
      expect(r.tier, FitTier.shrink);
      expect(r.fits, isTrue);
      expect(r.fontSize, lessThan(12));
      expect(r.fontSize, greaterThanOrEqualTo(8 - 1e-6));
      // PaperBridge 高度口径：允许 last line slack 0.3em。
      expect(r.usedHeight, lessThanOrEqualTo(30 + 0.3 * r.fontSize + 0.01));
    });

    test('缩到底还放不下 → overflow，照排并标记', () {
      final r = fitTextInto(
        text: '中' * 30,
        boxWidth: 100,
        boxHeight: 10,
        preferredFontSize: 12,
      );
      expect(r.tier, FitTier.overflow);
      expect(r.fits, isFalse);
      // PaperBridge 硬地板：minScale 0.6 / minSize 4pt → 12*0.6 = 7.2。
      expect(r.fontSize, closeTo(7.2, 0.01));
      expect(r.overflowPt, greaterThan(0));
      expect(r.lines, isNotEmpty);
    });

    test('单行按 PaperBridge room 判定：框高 6.2、6pt 单行可放（0.8em 规则）', () {
      final r = fitTextInto(
        text: 'abcdefghij',
        boxWidth: 51,
        boxHeight: 6.2,
        preferredFontSize: 6,
      );
      expect(r.tier, FitTier.base);
      expect(r.fontSize, 6);
      expect(r.fits, isTrue);
    });

    test('小字号的软下限是 85% 原字号（不是 8pt）', () {
      // S0=6 → 软下限 = max(5, min(8, 5.1)) = 5.1；两行装不下要缩到 5.1。
      final r = fitTextInto(
        text: 'abcdefghij',
        boxWidth: 20,
        boxHeight: 10.5,
        preferredFontSize: 6,
      );
      expect(r.tier, FitTier.shrink);
      expect(r.fontSize, greaterThanOrEqualTo(5.1 - 1e-6));
      expect(r.fontSize, lessThan(6));
      expect(r.fits, isTrue);
    });

    test('单行单元格：不折行，按宽度缩字号', () {
      final r = fitTextInto(
        text: 'abcdefghij',
        boxWidth: 50,
        boxHeight: 100,
        preferredFontSize: 12,
        singleLine: true,
      );
      expect(r.lines.length, 1);
      expect(r.tier, FitTier.shrink);
      expect(r.fontSize, closeTo(10, 0.1));
      expect(r.fits, isTrue);
    });

    test('单行单元格放不下 → overflow 并报横向溢出', () {
      final r = fitTextInto(
        text: 'abcdefghij',
        boxWidth: 10,
        boxHeight: 100,
        preferredFontSize: 12,
        singleLine: true,
      );
      expect(r.tier, FitTier.overflow);
      expect(r.fits, isFalse);
      expect(r.overflowWidthPt, greaterThan(0));
      expect(r.lines.length, 1);
    });

    test('空行放不下的长词（URL 类）按字符拆行（PaperBridge breakLines）', () {
      final r = fitTextInto(
        text: 'a' * 20,
        boxWidth: 20,
        boxHeight: 100,
        preferredFontSize: 12,
      );
      expect(r.fits, isTrue);
      expect(r.lines.length, greaterThan(1));
      for (final ln in r.lines) {
        expect(ln.length, lessThanOrEqualTo(20));
      }
    });

    test('框太矮 → overflow（fits=false）', () {
      final r = fitTextInto(
        text: '中' * 30,
        boxWidth: 100,
        boxHeight: 4,
        preferredFontSize: 12,
      );
      expect(r.fits, isFalse);
      expect(r.tier, FitTier.overflow);
    });

    test('空文本 / 零面积框 → 空结果且 fits=false', () {
      expect(
        fitTextInto(
          text: '   ',
          boxWidth: 100,
          boxHeight: 100,
          preferredFontSize: 12,
        ).lines,
        isEmpty,
      );
      expect(
        fitTextInto(
          text: 'x',
          boxWidth: 0,
          boxHeight: 100,
          preferredFontSize: 12,
        ).fits,
        isFalse,
      );
    });

    test('单调：框越窄，字号越小或相等', () {
      const text = '这是一个用于测试排版的中文段落它应该按字折行';
      final wide = fitTextInto(
        text: text,
        boxWidth: 300,
        boxHeight: 200,
        preferredFontSize: 12,
      );
      final narrow = fitTextInto(
        text: text,
        boxWidth: 100,
        boxHeight: 200,
        preferredFontSize: 12,
      );
      expect(narrow.fontSize, lessThanOrEqualTo(wide.fontSize));
      expect(narrow.lines.length, greaterThan(wide.lines.length));
    });
  });
}
