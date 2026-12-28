import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/caching_provider.dart';
import 'package:notecraft/reader/lookup/lookup_models.dart';

class _Counting implements LookupProvider {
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
      LookupEntry(source: 'counting', word: text, translation: '译$calls:$text'),
    ]);
  }
}

void main() {
  group('T07 Q21 · 磁盘缓存必须按写入时间过期', () {
    test('TTL 内：磁盘命中，不再请求', () async {
      DateTime now = DateTime(2026, 11, 14, 12);
      final Map<String, String> disk = <String, String>{};
      final _Counting inner = _Counting();
      final CachingProvider c = CachingProvider(
        inner: inner,
        clock: () => now,
        read: (String k) async => disk[k],
        write: (String k, String v) async => disk[k] = v,
      );
      await c.lookup('hello');
      now = now.add(const Duration(days: 3));
      await c.lookup('hello');
      expect(inner.calls, 1, reason: '三天内应命中磁盘');
    });

    test('超过 TTL：磁盘条目失效，必须重新请求', () async {
      DateTime now = DateTime(2026, 11, 14, 12);
      final Map<String, String> disk = <String, String>{};
      final _Counting inner = _Counting();
      final CachingProvider c = CachingProvider(
        inner: inner,
        clock: () => now,
        read: (String k) async => disk[k],
        write: (String k, String v) async => disk[k] = v,
      );
      await c.lookup('hello');
      // 跨会话：新建实例（内存清空），只靠磁盘
      now = now.add(const Duration(days: 8));
      final CachingProvider c2 = CachingProvider(
        inner: inner,
        clock: () => now,
        read: (String k) async => disk[k],
        write: (String k, String v) async => disk[k] = v,
      );
      await c2.lookup('hello');
      expect(inner.calls, 2, reason: '八天后旧磁盘条目不许再冒充新结果');
    });

    test('旧格式（没有时间戳）判失效，不冒充命中', () async {
      DateTime now = DateTime(2026, 11, 14, 12);
      final _Counting inner = _Counting();
      final String key =
          CachingProvider(inner: inner).keyFor('hello');
      final Map<String, String> disk = <String, String>{
        key: jsonEncode(<String, Object?>{
          'source': 'counting',
          'word': 'hello',
          'translation': '老译文',
          'definitions': <String>[],
        }),
      };
      final CachingProvider c = CachingProvider(
        inner: inner,
        clock: () => now,
        read: (String k) async => disk[k],
        write: (String k, String v) async => disk[k] = v,
      );
      final LookupResult r = await c.lookup('hello');
      expect(inner.calls, 1);
      expect(r.entries.first.translation, isNot('老译文'));
    });

    test('时间戳在未来（时钟回拨）也判失效', () async {
      DateTime now = DateTime(2026, 11, 14, 12);
      final Map<String, String> disk = <String, String>{};
      final _Counting inner = _Counting();
      final CachingProvider writer = CachingProvider(
        inner: inner,
        clock: () => now.add(const Duration(days: 2)),
        write: (String k, String v) async => disk[k] = v,
      );
      await writer.lookup('hello');
      final CachingProvider reader = CachingProvider(
        inner: inner,
        clock: () => now,
        read: (String k) async => disk[k],
        write: (String k, String v) async => disk[k] = v,
      );
      await reader.lookup('hello');
      expect(inner.calls, 2);
    });

    test('信封里带版本与写入时间（可直接断言）', () async {
      final DateTime now = DateTime(2026, 11, 14, 12);
      final CachingProvider c = CachingProvider(inner: _Counting(), clock: () => now);
      final String env = c.encodeEnvelope(
        LookupResult(query: 'hi', entries: <LookupEntry>[
          const LookupEntry(source: 's', word: 'hi', translation: '你好'),
        ]),
      );
      final Map<String, Object?> m =
          jsonDecode(env) as Map<String, Object?>;
      expect(m['v'], 1);
      expect(m['at'], now.millisecondsSinceEpoch);
      expect(m['e'], isA<String>());
    });
  });
}
