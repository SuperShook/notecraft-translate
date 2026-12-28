import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/ai_presets.dart';

void main() {
  group('AI 预设表', () {
    test('国内服务齐全，本机模型不需要 key', () {
      for (final String id in <String>[
        'deepseek',
        'kimi',
        'zhipu',
        'qwen',
        'siliconflow',
        'openrouter',
        'ollama',
        'lmstudio',
      ]) {
        expect(aiPresetById(id), isNotNull, reason: '缺少预设 $id');
      }
      expect(aiPresetById('ollama')!.requiresKey, isFalse);
      expect(aiPresetById('deepseek')!.requiresKey, isTrue);
      expect(aiPresetById('nope'), isNull);
    });

    test('预设能组装出正确的 endpoint', () {
      final AiPreset p = aiPresetById('deepseek')!;
      final config = p.toConfig(apiKey: 'sk-1');
      expect(config.endpoint.toString(),
          'https://api.deepseek.com/v1/chat/completions');
      expect(config.model, 'deepseek-chat');
      expect(config.apiKey, 'sk-1');
    });

    test('用户填了 model 就覆盖默认', () {
      final config = aiPresetById('kimi')!.toConfig(model: 'moonshot-v1-32k');
      expect(config.model, 'moonshot-v1-32k');
    });
  });

  group('TranslateSettings 编解码', () {
    test('默认值合理', () {
      const TranslateSettings s = TranslateSettings();
      expect(s.providerId, 'ai');
      expect(s.presetId, 'deepseek');
      expect(s.hoverEnabled, isTrue);
      expect(s.hoverDelayMs, 320);
    });

    test('往返一致', () {
      const TranslateSettings s = TranslateSettings(
        presetId: 'ollama',
        model: 'qwen2.5:7b',
        baseUrl: 'http://127.0.0.1:11434/v1',
        targetLang: 'ja',
        hoverEnabled: false,
        hoverDelayMs: 500,
      );
      final TranslateSettings back = TranslateSettings.decode(s.encode());
      expect(back.presetId, 'ollama');
      expect(back.model, 'qwen2.5:7b');
      expect(back.targetLang, 'ja');
      expect(TranslateSettings.decode('{"targetLang":"Japanese"}').targetLang, 'ja');
      expect(back.hoverEnabled, isFalse);
      expect(back.hoverDelayMs, 500);
    });

    test('坏数据回退默认值，不抛异常', () {
      expect(TranslateSettings.decode('not json').providerId, 'ai');
      expect(TranslateSettings.decode('{}').presetId, 'deepseek');
      expect(TranslateSettings.decode(null).hoverDelayMs, 320);
    });

    test('hoverDelayMs 越界被夹住', () {
      expect(
          TranslateSettings.decode('{"hoverDelayMs": 5}').hoverDelayMs, 120);
      expect(
          TranslateSettings.decode('{"hoverDelayMs": 9999}').hoverDelayMs, 2000);
    });

    test('baseUrl 留空 = 用预设；填了 = 覆盖（自定义网关/代理）', () {
      expect(const TranslateSettings(presetId: 'deepseek').toAiConfig().baseUrl,
          'https://api.deepseek.com/v1');
      expect(
          const TranslateSettings(
            presetId: 'deepseek',
            baseUrl: 'http://127.0.0.1:8080/v1',
          ).toAiConfig().baseUrl,
          'http://127.0.0.1:8080/v1');
    });
  });
}
