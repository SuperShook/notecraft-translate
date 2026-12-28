import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/lookup_models.dart';

void main() {
  group('发请求前的文本清洗（PDF 文本踩过的坑）', () {
    test('孤立代理项被丢弃（否则 UTF-8 编码抛 invalid characters）', () {
      // 构造孤立高代理项：D83D 后面没有低代理项
      final String bad = 'Hello \uD83D world';
      final String clean = sanitizeForRequest(bad);
      expect(clean.contains('\uD83D'), isFalse);
      expect(clean, 'Hello  world');
    });

    test('正常代理对（emoji）保留', () {
      const String emoji = '好😀的'; // 😀 = D83D DE00，成对
      expect(sanitizeForRequest(emoji), emoji);
    });

    test('控制字符去掉，换行/制表保留', () {
      expect(sanitizeForRequest('a\u0000b\u0007c'), 'abc');
      expect(sanitizeForRequest('a\nb\tc'), 'a\nb\tc');
    });

    test('替换字符 U+FFFD 去掉', () {
      expect(sanitizeForRequest('a\uFFFDb'), 'ab');
    });

    test('中文/英文原样', () {
      const String s = '每次被吵醒后，就冥想放松。';
      expect(sanitizeForRequest(s), s);
    });
  });
}
