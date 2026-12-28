import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/ai_presets.dart';
import 'package:notecraft/reader/lookup/providers/ai_translate.dart';

void main() {
  group('代理与防抖设置', () {
    test('新字段有默认值：默认 300ms、代理为空', () {
      const TranslateSettings s = TranslateSettings();
      expect(s.autoTranslateDelayMs, 300);
      expect(s.proxy, '');
    });

    test('往返一致', () {
      const TranslateSettings s = TranslateSettings(
        proxy: 'http://127.0.0.1:7897',
        autoTranslateDelayMs: 150,
      );
      final TranslateSettings b = TranslateSettings.decode(s.encode());
      expect(b.proxy, 'http://127.0.0.1:7897');
      expect(b.autoTranslateDelayMs, 150);
    });

    test('防抖时长越界被夹（允许 0 = 选中立即）', () {
      expect(
          TranslateSettings.decode('{"autoTranslateDelayMs":10}')
              .autoTranslateDelayMs,
          10,
          reason: '0 以上都合法，不夹到 120');
      expect(
          TranslateSettings.decode('{"autoTranslateDelayMs":5000}')
              .autoTranslateDelayMs,
          2000);
    });
  });

  group('AI 提示词质量', () {
    test('默认提示词要求：只输出译文、保留结构与代码块、不译代码', () {
      expect(kDefaultTranslatePrompt, contains('ONLY the translation'));
      expect(kDefaultTranslatePrompt, contains('line breaks'));
      expect(kDefaultTranslatePrompt, contains('code blocks'));
      expect(kDefaultTranslatePrompt, contains('{target}'));
      final AiTranslateConfig c =
          const AiTranslateConfig(baseUrl: 'http://x/v1', model: 'm');
      expect(c.systemText, contains('Chinese'));
      expect(c.systemText, isNot(contains('{target}')));
    });
  });
}
