import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/ai_presets.dart';

void main() {
  test('自定义（OpenAI 兼容）预设存在：无默认 Base URL / 模型', () {
    final AiPreset? p = aiPresetById('custom');
    expect(p, isNotNull);
    expect(p!.baseUrl, isEmpty);
    expect(p.defaultModel, isEmpty);
  });

  test('密钥里粘进来的 \\r/\\n/空格在 toAiConfig 时被去掉（修 Invalid HTTP header）', () {
    const TranslateSettings s = TranslateSettings(
      providerId: 'ai',
      presetId: 'custom',
      baseUrl: 'https://a6api666.top/v1',
      model: 'gpt-6.2-sol',
      apiKey: 'sk-abc\r\n\r\n ',
    );
    final cfg = s.toAiConfig();
    expect(cfg.apiKey, 'sk-abc');
    expect(cfg.model, 'gpt-6.2-sol');
    expect(cfg.endpoint.toString(), 'https://a6api666.top/v1/chat/completions');
  });

  test('预设留空模型/Base URL 时自定义预设不回落到别的服务商', () {
    const TranslateSettings s = TranslateSettings(
      providerId: 'ai',
      presetId: 'custom',
      apiKey: 'sk-x',
    );
    final cfg = s.toAiConfig();
    expect(cfg.model, isEmpty);
    expect(cfg.baseUrl, isEmpty);
  });
}
