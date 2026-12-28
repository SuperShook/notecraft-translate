import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/ai_presets.dart';
import 'package:notecraft/reader/lookup/provider_factory.dart';

void main() {
  group('语言码归一（历史值 Chinese 不能当语言码发出去）', () {
    test('prompt 名 → 语言码', () {
      expect(normalizeLangCode('Chinese'), 'zh-CN');
      expect(normalizeLangCode('Simplified Chinese'), 'zh-CN');
      expect(normalizeLangCode('Traditional Chinese'), 'zh-TW');
      expect(normalizeLangCode('English'), 'en');
      expect(normalizeLangCode('Japanese'), 'ja');
    });

    test('已是语言码则原样', () {
      expect(normalizeLangCode('zh-CN'), 'zh-CN');
      expect(normalizeLangCode('en'), 'en');
      expect(normalizeLangCode('ja'), 'ja');
    });

    test('空/未知回退简体中文', () {
      expect(normalizeLangCode(''), 'zh-CN');
      expect(normalizeLangCode(null), 'zh-CN');
      expect(normalizeLangCode('klingon'), 'zh-CN');
    });

    test('旧设置里的 Chinese 被解码成 zh-CN', () {
      final TranslateSettings s = TranslateSettings.decode(
          '{"providerId":"google","targetLang":"Chinese"}');
      expect(s.targetLang, 'zh-CN');
    });

    test('TargetLangCode 用归一后的码（tl 不会是 Chinese）', () {
      final TargetLangCode c = TargetLangCode.of('Chinese');
      expect(c.google, 'zh-CN');
      expect(c.plain, 'zh');
      expect(c.deepl, 'ZH');
      expect(c.promptName, 'Simplified Chinese');
    });
  });
}
