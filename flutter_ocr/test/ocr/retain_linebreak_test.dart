import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/retain_linebreak.dart';

double _w(String s) {
  var w = 0.0;
  for (final c in s.runes) {
    w += (isCjk(c) || c >= 0x3000 && c <= 0x303f) ? 1.0 : 0.5;
  }
  return w;
}

void main() {
  test('避头：结束标点不落行首；开始标点不留行尾', () {
    final text = '他说：“你好。”然后走了。';
    final opps = breakOpportunities(text);
    for (final i in opps) {
      expect(
        kNoLineStart.contains(text[i]),
        isFalse,
        reason: 'index ' + i.toString(),
      );
      expect(
        kBeginPunct.contains(text[i - 1]),
        isFalse,
        reason: 'index ' + i.toString(),
      );
    }
    final lines = wrapLinesRetain(text, _w, width: 6.0);
    for (final l in lines) {
      if (l.isNotEmpty) {
        expect(kNoLineStart.contains(l[0]), isFalse, reason: l);
      }
    }
  });

  test('禁断：10–20 / kJ/mol / 图3.23 / 第3章 / 5页 不拆', () {
    for (final s in <String>['10–20', 'kJ/mol', '图3.23', '第3章', '5页']) {
      expect(breakOpportunities(s), isEmpty, reason: s);
    }
    // 1,3-丁二烯：不能在「-」后（丁前 index 4）断；丁/二/烯之间中文逐字可断。
    expect(breakOpportunities('1,3-丁二烯'), isNot(contains(4)));
  });

  test('中文逐字断 + 显式连字符后可断', () {
    expect(breakOpportunities('中文测试').length, 3);
    expect(breakOpportunities('state-of-art'), contains(6));
  });

  test('贪心折行：每行不超宽、内容不丢', () {
    final lines = wrapLinesRetain('这是一段中文测试文字', _w, width: 4.0);
    expect(lines.length, greaterThan(1));
    for (final l in lines) {
      expect(_w(l), lessThanOrEqualTo(4.0));
    }
    expect(lines.join(), '这是一段中文测试文字');
  });

  test('NBSP 是 glue：不断行；不硬切 code unit', () {
    expect(breakOpportunities('图\u00a02.7'), isEmpty);
    expect(breakOpportunities('中文\u00a0测试'), isNot(contains(3)));
    final ls = wrapLinesRetain('图\u00a02.7', _w, width: 2.0);
    expect(ls, hasLength(1));
  });

  test('firstWidth 对每个段落的第一行都生效', () {
    final ls = wrapLinesRetain('aaa\nbbb', _w, width: 1.0, firstWidth: 1.6);
    expect(ls, <String>['aaa', 'bbb']);
  });

  test('URL 在类别转换处断（字母|数字），开括号后不断', () {
    final o = breakOpportunities('https://abc123def.com/x');
    expect(o, contains(11));
    expect(o, contains(14));
  });

  test('ASCII 逗号不禁行首；全角逗号禁行首', () {
    expect(breakOpportunities('中文,a'), contains(2));
    expect(breakOpportunities('中文，a'), isNot(contains(2)));
  });
}
