import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/formula_guard.dart';
import 'package:flutter_ocr/ocr/translate/translate_plan.dart';

void main() {
  test(r'保护：$…$ / $$…$$ / \(…\) / 已有 token / x^2 转 {vN}，货币与中文不碰', () {
    const String src =
        r'The energy is $E = mc^2$ and \(a_i + b_i\) holds; cost $5 美元 and x^2 terms plus <f1-abc/>.';
    final FormulaProtectResult r = protectFormulas(src);
    expect(r.formulas.length, 4);
    expect(r.formulas[0], r'$E = mc^2$');
    expect(r.formulas.contains(r'\(a_i + b_i\)'), isTrue);
    expect(r.formulas.contains('x^2'), isTrue);
    expect(r.formulas.contains('<f1-abc/>'), isTrue);
    expect(r.source.contains(r'$5 美元'), isTrue);
    expect(r.source.contains(r'cost $5'), isTrue);
    expect(r.source.contains('{v0}'), isTrue);
    expect(r.source.contains('{v3}'), isTrue);
  });

  test('还原：{vN} 与 { vN } 换回原公式；越界保留不崩', () {
    final List<String> f = <String>[r'$E = mc^2$', '<f1-abc/>'];
    expect(
      restoreFormulas('能量 {v0} 与 {v1} 结束', f),
      r'能量 $E = mc^2$ 与 <f1-abc/> 结束',
    );
    expect(
      restoreFormulas('能量 {v0} 与 { v1 } 结束', f),
      r'能量 $E = mc^2$ 与 <f1-abc/> 结束',
    );
    expect(restoreFormulas('坏 {v9}', f), '坏 {v9}');
    expect(restoreFormulas('无占位', const <String>[]), '无占位');
  });

  test('校验：占位符缺/丢/重复/多余由 checkTranslation 判定（保护/还原闭环）', () {
    final FormulaProtectResult r = protectFormulas(
      r'Let $x^2 + y^2 = z^2$ and $a_i$ hold.',
    );
    expect(r.formulas.length, 2);
    const String good = '令 {v0} 与 {v1} 成立。';
    expect(
      checkTranslation(r.source, r.formulas.length, good, lenient: true).ok,
      isTrue,
    );
    expect(
      restoreFormulas(good, r.formulas),
      r'令 $x^2 + y^2 = z^2$ 与 $a_i$ 成立。',
    );
    expect(
      checkTranslation(
        r.source,
        r.formulas.length,
        '令 {v0} 成立。',
        lenient: true,
      ).ok,
      isFalse,
    );
    expect(
      checkTranslation(
        r.source,
        r.formulas.length,
        '令 {v0} 与 {v0} 成立。',
        lenient: false,
      ).ok,
      isFalse,
    );
    expect(
      checkTranslation(
        r.source,
        r.formulas.length,
        '令 {v0} {v1} {v2} 成立。',
        lenient: false,
      ).ok,
      isFalse,
    );
  });
}
