import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/ai_presets.dart';
import 'package:notecraft/reader/lookup/provider_factory.dart';
import 'package:notecraft/reader/lookup/providers/ai_translate.dart';
import 'package:notecraft/reader/lookup/providers/libretranslate.dart';
import 'package:notecraft/reader/lookup/providers/online_providers.dart';

Future<Object?> _get(Uri u) async => null;
Future<Object?> _post(Uri u, Map<String, String> h, Object b) async => null;
Future<Object?> _form(Uri u, Map<String, String> h, Map<String, String> f) async => null;

void main() {
  group('buildProvider：设置 → 具体 provider', () {
    test('每个已实现的服务都能构造出来', () {
      final Map<String, Type> cases = <String, Type>{
        'google': GoogleTranslateProvider,
        'mymemory': MyMemoryProvider,
        'ai': AiTranslateProvider,
        'deepl': DeepLTranslateProvider,
        'libretranslate': LibreTranslateProvider,
        'youdao': YoudaoSuggestProvider,
      };
      cases.forEach((String id, Type type) {
        final p = buildProvider(TranslateSettings(providerId: id),
            getJson: _get, postJson: _post, postForm: _form);
        expect(p, isNotNull, reason: '$id 应能构造');
        expect(p.runtimeType, type, reason: '$id 类型不对');
      });
    });

    test('未实现的服务返回 null（UI 显示暂不可用）', () {
      for (final String id in <String>['baidu', 'tencent', 'aliyun']) {
        expect(
            buildProvider(TranslateSettings(providerId: id),
                getJson: _get, postJson: _post, postForm: _form),
            isNull,
            reason: '$id 还没实现');
      }
    });

    test('AI：预设与目标语言都进到配置里', () {
      final p = buildProvider(
        const TranslateSettings(
            providerId: 'ai', presetId: 'ollama', targetLang: 'ja'),
        getJson: _get, postJson: _post, postForm: _form,
      )! as AiTranslateProvider;
      expect(p.config.baseUrl, 'http://127.0.0.1:11434/v1');
      expect(p.config.targetLang, 'Japanese');
    });
  });

  group('TargetLangCode：同一语言四处写法', () {
    test('简中/英文映射正确', () {
      final TargetLangCode zh = TargetLangCode.of('zh-CN');
      expect(zh.google, 'zh-CN');
      expect(zh.plain, 'zh');
      expect(zh.deepl, 'ZH');
      expect(zh.promptName, 'Simplified Chinese');

      final TargetLangCode en = TargetLangCode.of('en');
      expect(en.deepl, 'EN-US');
      expect(en.plain, 'en');
    });

    test('未知语言回退中文', () {
      expect(TargetLangCode.of('').google, 'zh-CN');
      expect(TargetLangCode.of('xx').promptName, 'Chinese');
    });
  });
}
