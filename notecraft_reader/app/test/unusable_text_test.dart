import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/lookup_models.dart';

void main() {
  group('不可用文本判定（PDF 字体缺 ToUnicode 表 → 方块/乱码）', () {
    test('正常中英文可用', () {
      expect(looksLikeUnusableText('每次被吵醒后，就冥想放松。'), isFalse);
      expect(looksLikeUnusableText('The quick brown fox jumps over 42 dogs.'),
          isFalse);
      expect(looksLikeUnusableText('日本語のテキスト'), isFalse);
    });

    test('全是方块/替换字符 → 不可用', () {
      expect(looksLikeUnusableText('■■■■■■■■■■'), isTrue);
      expect(looksLikeUnusableText('\uFFFD\uFFFD\uFFFD\uFFFD'), isTrue);
    });

    test('符号占多数（乱码）→ 不可用', () {
      expect(looksLikeUnusableText('§¶†‡•°±×÷≠≤≥∞'), isTrue);
    });

    test('空文本不可用', () {
      expect(looksLikeUnusableText('   '), isTrue);
      expect(looksLikeUnusableText(''), isTrue);
    });

    test('带少量符号的正常句子仍可用（不误杀）', () {
      expect(looksLikeUnusableText(r'价格是 $42.5（含税）—— 见 §3。'), isFalse);
    });
  });
}
