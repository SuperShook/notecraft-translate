import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/lookup_models.dart';
import 'package:notecraft/reader/lookup/provider_meta.dart';
import 'package:notecraft/reader/lookup/providers/libretranslate.dart';

void main() {
  group('ProviderMeta 注册表（照 zotero 的接口设计）', () {
    test('元数据齐全：免费服务不需 secret，要 key 的有格式说明', () {
      for (final ProviderMeta m in kProviderMetas) {
        expect(m.id, isNotEmpty);
        expect(m.name, isNotEmpty);
        if (m.free) {
          expect(m.needsSecret, isFalse, reason: '${m.id} 标了 free 就不该要 secret');
        } else {
          expect(m.needsSecret, isTrue, reason: '${m.id} 要 key 却没写格式');
          expect(m.secretHint, isNotEmpty, reason: '${m.id} 要给人话提示');
        }
      }
      expect(providerMetaById('baidu')!.secretFormat, 'appid#key');
      expect(providerMetaById('nope'), isNull);
    });

    test('密钥校验：缺段/空段给出可读提示，正确时回显第一段', () {
      final ProviderMeta baidu = providerMetaById('baidu')!;
      expect(checkSecret(baidu, '').ok, isFalse);
      expect(checkSecret(baidu, 'only-appid').ok, isFalse);
      expect(checkSecret(baidu, 'appid#').ok, isFalse);
      final SecretCheck ok = checkSecret(baidu, ' my-appid # my-key ');
      expect(ok.ok, isTrue);
      expect(ok.preview, 'my-appid');
    });

    test('免 key 服务不校验', () {
      final ProviderMeta google = providerMetaById('google')!;
      final SecretCheck r = checkSecret(google, '');
      expect(r.ok, isTrue);
      expect(r.hint, contains('不需要密钥'));
    });
  });

  group('LibreTranslate（可自建的免费服务）', () {
    test('请求体正确、解析 translatedText', () async {
      Uri? seen;
      Object? body;
      final LibreTranslateProvider p = LibreTranslateProvider(
        (Uri uri, Map<String, String> h, Object b) async {
          seen = uri;
          body = b;
          return <String, Object?>{'translatedText': '你好'};
        },
        baseUrl: 'http://127.0.0.1:5000',
      );
      final LookupResult r = await p.lookup('hello', to: 'zh-CN');
      expect(r.entries.first.translation, '你好');
      expect(seen.toString(), 'http://127.0.0.1:5000/translate');
      final Map<Object?, Object?> b = body! as Map<Object?, Object?>;
      expect(b['target'], 'zh', reason: '两位语言码');
      expect(b.containsKey('api_key'), isFalse);
    });

    test('填了 key 就带上 api_key', () async {
      Object? body;
      final LibreTranslateProvider p = LibreTranslateProvider(
        (Uri u, Map<String, String> h, Object b) async {
          body = b;
          return <String, Object?>{'translatedText': 'x'};
        },
        apiKey: 'k',
      );
      await p.lookup('hi');
      expect((body! as Map<Object?, Object?>)['api_key'], 'k');
    });

    test('空响应返回空结果', () async {
      final LibreTranslateProvider p = LibreTranslateProvider(
        (Uri u, Map<String, String> h, Object b) async => <String, Object?>{},
      );
      expect((await p.lookup('x')).isEmpty, isTrue);
    });
  });
}
