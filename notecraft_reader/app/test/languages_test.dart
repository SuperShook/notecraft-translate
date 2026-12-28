import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/languages.dart';

void main() {
  group('语言表（自动识别 + 多语种）', () {
    test('默认目标语言是简体中文，且包含中英日韩等常用语种', () {
      expect(kTargetLangs.first.code, 'zh-CN');
      final Set<String> codes = kTargetLangs.map((TargetLang l) => l.code).toSet();
      for (final String c in <String>['zh-CN', 'zh-TW', 'en', 'ja', 'ko', 'fr', 'de', 'es', 'ru', 'ar']) {
        expect(codes.contains(c), isTrue, reason: '缺少 $c');
      }
    });

    test('各家的语言码映射正确（同一语义只有这一处转换）', () {
      final TargetLang zh = targetLangByCode('zh-CN');
      expect(zh.deeplCode, 'ZH');
      expect(zh.twoLetter, 'zh');
      expect(zh.googleCode, 'zh-CN');
      expect(zh.promptName, 'Simplified Chinese');

      final TargetLang en = targetLangByCode('en');
      expect(en.deeplCode, 'EN-US');
      expect(en.twoLetter, 'en');

      expect(targetLangByCode('ja').twoLetter, 'ja');
      expect(targetLangByCode('zh-TW').deeplCode, 'ZH');
    });

    test('未知/空 code 回退简体中文（不抛异常）', () {
      expect(targetLangByCode('xx').code, 'zh-CN');
      expect(targetLangByCode('').code, 'zh-CN');
      expect(targetLangByCode(null).code, 'zh-CN');
    });

    test('给 AI 的语言名是英文自然语言', () {
      expect(promptNameForCode('ja'), 'Japanese');
      expect(promptNameForCode('zh-TW'), 'Traditional Chinese');
    });
  });
}
