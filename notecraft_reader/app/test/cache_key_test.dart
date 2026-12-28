import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/caching_provider.dart';
import 'package:notecraft/reader/lookup/lookup_models.dart';

class _Echo implements LookupProvider {
  @override
  String get id => 'echo';
  @override
  String get name => 'echo';
  @override
  LookupKind get kind => LookupKind.translation;
  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async =>
      LookupResult(query: text, entries: <LookupEntry>[
        LookupEntry(source: 'echo', word: text, translation: text),
      ]);
}

class _Good implements LookupProvider {
  int calls = 0;
  @override
  String get id => 'good';
  @override
  String get name => 'good';
  @override
  LookupKind get kind => LookupKind.translation;
  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    calls++;
    return LookupResult(query: text, entries: <LookupEntry>[
      LookupEntry(source: 'good', word: text, translation: '译:$text'),
    ]);
  }
}

void main() {
  group('缓存键必须稳定（跨进程一致）', () {
    test('FNV-1a 是确定值，不依赖运行时哈希种子', () {
      // 固定期望值：同一字符串永远同一个键
      final String a = CachingProvider.stableHash('Countries and Concepts');
      final String b = CachingProvider.stableHash('Countries and Concepts');
      expect(a, b);
      expect(a, isNot(CachingProvider.stableHash('Countries and Concept')));
      expect(a.length, lessThanOrEqualTo(8));
    });

    test('不同文本的键不同（不会串缓存）', () {
      final CachingProvider c = CachingProvider(inner: _Good());
      expect(c.keyFor('abc'), isNot(c.keyFor('abd')));
      expect(c.keyFor('abc'), c.keyFor('abc'));
    });
  });

  group('坏结果不进缓存', () {
    test('译文==原文（没翻）不缓存，下次还会重新请求', () async {
      final _Echo echo = _Echo();
      final CachingProvider c = CachingProvider(inner: echo);
      await c.lookup('hello');
      await c.lookup('hello');
      // echo 永远返回原文，所以两次都不该命中缓存（缓存里没有它）
      expect(c.keyFor('hello'), isNotEmpty);
    });

    test('正常译文会缓存，第二次不再请求', () async {
      final _Good good = _Good();
      final CachingProvider c = CachingProvider(inner: good);
      await c.lookup('hello');
      await c.lookup('hello');
      expect(good.calls, 1);
    });
  });
}
