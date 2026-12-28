import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/caching_provider.dart';
import 'package:notecraft/reader/lookup/glossary.dart';
import 'package:notecraft/reader/lookup/lookup_models.dart';

class _Counting implements LookupProvider {
  _Counting();
  int calls = 0;

  @override
  String get id => 'counting';

  @override
  String get name => 'counting';

  @override
  LookupKind get kind => LookupKind.translation;

  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    calls++;
    return LookupResult(query: text, entries: <LookupEntry>[
      LookupEntry(source: 'counting', word: text, translation: '译:$text'),
    ]);
  }
}

void main() {
  group('翻译缓存（省额度）', () {
    test('同一段第二次直接命中，不再请求', () async {
      final _Counting inner = _Counting();
      final CachingProvider c = CachingProvider(inner: inner);
      expect((await c.lookup('hello')).entries.first.translation, '译:hello');
      expect((await c.lookup('hello')).entries.first.translation, '译:hello');
      expect(inner.calls, 1, reason: '第二次该走缓存');
    });

    test('不同目标语言/不同文本各自缓存', () async {
      final _Counting inner = _Counting();
      final CachingProvider c = CachingProvider(inner: inner);
      await c.lookup('hello');
      await c.lookup('hello', to: 'ja');
      await c.lookup('world');
      expect(inner.calls, 3);
    });

    test('磁盘层：命中直接返回，不请求', () async {
      final _Counting inner = _Counting();
      final CachingProvider warm = CachingProvider(inner: inner);
      await warm.lookup('hello');
      // **必须用信封**（带写入时间）：Q21 之后裸条目会被判为"旧格式、只失效一次"。
      final String encoded = warm.encodeEnvelope(
          LookupResult(query: 'hello', entries: <LookupEntry>[
        const LookupEntry(source: 'counting', word: 'hello', translation: '磁盘译文'),
      ]));
      final CachingProvider cold = CachingProvider(
        inner: inner,
        read: (String k) async => encoded,
      );
      final LookupResult r = await cold.lookup('hello');
      expect(r.entries.first.translation, '磁盘译文');
      expect(inner.calls, 1, reason: '磁盘命中不该再请求');
    });

    test('空文本不请求也不缓存', () async {
      final _Counting inner = _Counting();
      final CachingProvider c = CachingProvider(inner: inner);
      expect((await c.lookup('   ')).isEmpty, isTrue);
      expect(inner.calls, 0);
    });
  });

  group('术语表', () {
    test('解析：= / → / -> / 全角 都认；空行与注释忽略', () {
      final List<GlossaryTerm> t = parseGlossary(
        'Fed = 美联储\n# 注释\n\nGDP→国内生产总值\nAI -> 人工智能\ntransformer：变换器\n坏行没有分隔符\n=空左边',
      );
      expect(t.map((GlossaryTerm e) => '${e.term}=${e.translation}').toList(),
          <String>['Fed=美联储', 'GDP=国内生产总值', 'AI=人工智能', 'transformer=变换器']);
    });

    test('拼进 AI 提示词；没有术语时原样返回', () {
      const String base = 'You are a translator.';
      expect(withGlossary(base, const <GlossaryTerm>[]), base);
      final String p =
          withGlossary(base, <GlossaryTerm>[const GlossaryTerm('Fed', '美联储')]);
      expect(p, contains('Glossary'));
      expect(p, contains('Fed => 美联储'));
    });

    test('可选的译文后处理：只在显式调用时替换', () {
      const String t = 'The Fed raised rates.';
      final List<GlossaryTerm> terms = <GlossaryTerm>[
        const GlossaryTerm('Fed', '美联储'),
      ];
      expect(applyGlossaryToTranslation(t, terms),
          'The 美联储 raised rates.');
    });
  });
}
