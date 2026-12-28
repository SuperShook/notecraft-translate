import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/translated_layout.dart';

void main() {
  group('重新铺字', () {
    test('中文按字折行，行数随字号增大而增加', () {
      const text = '这是一个用于测试排版的中文段落它应该按字折行而不是按空格';
      final wide = layoutTranslated(
        text: text,
        bboxPt: const <double>[0, 0, 400, 200],
      );
      final narrow = layoutTranslated(
        text: text,
        bboxPt: const <double>[0, 0, 100, 200],
      );
      expect(narrow.lines.length, greaterThan(wide.lines.length));
      expect(narrow.fontSize, lessThan(wide.fontSize));
    });

    test('西文按词折行，不把 DNA 拆开', () {
      const text =
          'The DNA damage checkpoint monitors DNA integrity and slows the cell cycle';
      final r = layoutTranslated(
        text: text,
        bboxPt: const <double>[0, 0, 120, 300],
      );
      for (final ln in r.lines) {
        // 每个 DNA 都不能被切成 D / NA
        expect(
          ln.text.contains('D') && !ln.text.contains('DNA'),
          isFalse,
          reason: '行里有孤立的 D：' + ln.text,
        );
      }
      final joined = r.lines.join(' ');
      expect(joined.contains('DNA'), isTrue);
    });

    test('行尾标点不跑到行首', () {
      final r = layoutTranslated(
        text: 'alpha beta gamma, delta epsilon zeta, eta theta iota, kappa',
        bboxPt: const <double>[0, 0, 90, 300],
      );
      for (final ln in r.lines) {
        expect(ln.text.startsWith(','), isFalse, reason: '行首是逗号：' + ln.text);
      }
    });

    test('排版高度不超框（fits=true 时）', () {
      final r = layoutTranslated(
        text: '短文本',
        bboxPt: const <double>[0, 0, 200, 60],
      );
      expect(r.fits, isTrue);
      expect(r.usedHeight, lessThanOrEqualTo(60));
    });

    test('框太小塞不下 -> fits=false，但仍给出最小字号的排版', () {
      final r = layoutTranslated(
        text: '这是一段很长很长的文字' * 8,
        bboxPt: const <double>[0, 0, 30, 10],
        minFontSize: 3.0,
      );
      expect(r.fits, isFalse);
      expect(r.fontSize, 3.0);
      expect(r.lines, isNotEmpty);
    });

    test('空文本 / 零面积框 -> 返回空排版且 fits=false', () {
      expect(
        layoutTranslated(
          text: '   ',
          bboxPt: const <double>[0, 0, 10, 10],
        ).lines,
        isEmpty,
      );
      expect(
        layoutTranslated(text: 'x', bboxPt: const <double>[0, 0, 0, 10]).fits,
        isFalse,
      );
      expect(
        layoutTranslated(text: 'x', bboxPt: const <double>[0, 0]).fits,
        isFalse,
      );
    });

    test('字号不超过框高（单行最多占满框）', () {
      final r = layoutTranslated(
        text: 'a',
        bboxPt: const <double>[0, 0, 500, 12],
      );
      expect(r.fontSize, lessThanOrEqualTo(12.0));
    });

    test('charWidthPt / textWidthPt 与字宽表一致', () {
      // 全角汉字 advance = 256/256 = 1em
      expect(charWidthPt(0x4E2D, 10), closeTo(10.0, 0.01));
      // 半角字母 advance = 128/256 = 0.5em
      expect(charWidthPt(0x41, 10), closeTo(5.0, 0.01));
      expect(textWidthPt('中A', 10), closeTo(15.0, 0.01));
    });

    test('基线逐行下移，且首行基线在框内', () {
      final r = layoutTranslated(
        text: '第一句。第二句。第三句。第四句。第五句。',
        bboxPt: const <double>[0, 0, 60, 300],
      );
      expect(r.lines.length, greaterThan(1));
      expect(r.lines.first.baselineY, greaterThan(0));
      for (var i = 1; i < r.lines.length; i++) {
        expect(r.lines[i].baselineY, greaterThan(r.lines[i - 1].baselineY));
      }
    });

    test('measureWidth 非空时按注入的测量折行（与 TextPainter 一致）', () {
      const text = 'alpha beta gamma delta epsilon zeta eta theta iota kappa';
      final base = fitTextInto(
        text: text,
        boxWidth: 120,
        boxHeight: 60,
        preferredFontSize: 10,
        preferredLineHeight: 1.25,
      );
      expect(base.fits, isTrue);
      expect(base.fontSize, 10);
      final wide = fitTextInto(
        text: text,
        boxWidth: 120,
        boxHeight: 60,
        preferredFontSize: 10,
        preferredLineHeight: 1.25,
        measureWidth: (String s, double fs) => s.length * fs * 1.2,
      );
      expect(wide.fontSize, lessThan(base.fontSize), reason: '注入更宽的测量后应按它缩字号');
      // PaperBridge 高度口径：允许 last line slack 0.3em。
      expect(
        wide.usedHeight,
        lessThanOrEqualTo(60 + 0.3 * wide.fontSize + 0.01),
      );
    });

    test('measureWidth=null 与旧静态字宽表完全一致', () {
      const text = 'hello world 中文混排测试';
      final a = fitTextInto(
        text: text,
        boxWidth: 80,
        boxHeight: 60,
        preferredFontSize: 10,
      );
      final b = fitTextInto(
        text: text,
        boxWidth: 80,
        boxHeight: 60,
        preferredFontSize: 10,
        measureWidth: textWidthPt,
      );
      expect(a.fontSize, b.fontSize);
      expect(a.lines, b.lines);
      expect(a.tier, b.tier);
    });
  });
}
