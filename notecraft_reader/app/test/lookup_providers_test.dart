import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/lookup_models.dart';
import 'package:notecraft/reader/lookup/providers/online_providers.dart';

/// 假的 HTTP：按 URL 里的 q 返回预设 JSON，不打外网。
class _FakeJson {
  _FakeJson(this.byWord);

  final Map<String, Object?> byWord;
  final List<Uri> calls = <Uri>[];

  Future<Object?> get(Uri uri) async {
    calls.add(uri);
    final String q = uri.queryParameters['q'] ?? '';
    return byWord[q];
  }
}

void main() {
  group('有道 suggest（免 key 查词）', () {
    test('正常返回：解析出词条与释义', () async {
      final _FakeJson fake = _FakeJson(<String, Object?>{
        'hello': <String, Object?>{
          'result': <String, Object?>{
            'code': 200,
            'data': <Object?>[
              <String, Object?>{
                'entry': 'hello',
                'explain': 'int. 喂；哈罗\nn. 表示问候',
              },
            ],
          },
        },
      });
      final YoudaoSuggestProvider p = YoudaoSuggestProvider(fake.get);
      final LookupResult r = await p.lookup('hello');
      expect(r.isEmpty, isFalse);
      expect(r.entries.first.word, 'hello');
      expect(r.entries.first.definitions, hasLength(2));
      expect(fake.calls.single.queryParameters['doctype'], 'json');
    });

    test('查不到：返回空结果而不是抛异常', () async {
      final _FakeJson fake = _FakeJson(<String, Object?>{});
      final YoudaoSuggestProvider p = YoudaoSuggestProvider(fake.get);
      final LookupResult r = await p.lookup('zzzzz');
      expect(r.isEmpty, isTrue);
    });

    test('结构异常（data 不是数组）也返回空', () async {
      final _FakeJson fake = _FakeJson(<String, Object?>{
        'x': <String, Object?>{'result': <String, Object?>{'data': 'oops'}},
      });
      final YoudaoSuggestProvider p = YoudaoSuggestProvider(fake.get);
      expect((await p.lookup('x')).isEmpty, isTrue);
    });

    test('空串不发请求', () async {
      final _FakeJson fake = _FakeJson(<String, Object?>{});
      final YoudaoSuggestProvider p = YoudaoSuggestProvider(fake.get);
      await p.lookup('   ');
      expect(fake.calls, isEmpty);
    });
  });

  group('Google 翻译（免费通道）', () {
    test('正常返回：拼接分段译文', () async {
      final _FakeJson fake = _FakeJson(<String, Object?>{
        'hello world': <Object?>[
          <Object?>[
            <Object?>['你好，世界', 'hello world', null, null, 10],
            <Object?>['。', '.', null, null, 3],
          ],
          null,
          'en',
        ],
      });
      final GoogleTranslateProvider p = GoogleTranslateProvider(fake.get);
      final LookupResult r = await p.lookup('hello world');
      expect(r.isEmpty, isFalse);
      expect(r.entries.first.translation, '你好，世界。');
      expect(fake.calls.single.queryParameters['tl'], 'zh-CN');
    });

    test('目标语言可覆盖', () async {
      final _FakeJson fake = _FakeJson(<String, Object?>{
        'hi': <Object?>[
          <Object?>[
            <Object?>['やあ', 'hi', null, null, 10],
          ],
        ],
      });
      final GoogleTranslateProvider p = GoogleTranslateProvider(fake.get);
      await p.lookup('hi', to: 'ja');
      expect(fake.calls.single.queryParameters['tl'], 'ja');
    });

    test('空响应返回空结果', () async {
      final _FakeJson fake = _FakeJson(<String, Object?>{});
      final GoogleTranslateProvider p = GoogleTranslateProvider(fake.get);
      expect((await p.lookup('x')).isEmpty, isTrue);
    });
  });

  group('链式查询与缓存', () {
    test('第一个有结果的赢，后面的不再请求', () async {
      final List<String> asked = <String>[];
      LookupProvider make(String id, bool hit) => _StubProvider(id, hit, asked);

      final ChainProvider chain =
          ChainProvider(<LookupProvider>[make('a', false), make('b', true), make('c', true)]);
      final LookupResult r = await chain.lookup('word');
      expect(r.isEmpty, isFalse);
      expect(r.entries.first.source, 'b');
      expect(asked, <String>['a', 'b'], reason: 'c 不该被请求');
    });

    test('全部失败返回空，不抛异常', () async {
      final ChainProvider chain = ChainProvider(<LookupProvider>[
        _StubProvider('a', false, <String>[]),
        _StubProvider('b', false, <String>[]),
      ]);
      expect((await chain.lookup('w')).isEmpty, isTrue);
    });

    test('缓存命中：同一词第二次不再查', () async {
      final LookupCache cache = LookupCache();
      const LookupResult r = LookupResult(query: 'w', entries: <LookupEntry>[
        LookupEntry(source: 'x', word: 'w', definitions: <String>['解释']),
      ]);
      expect(cache.get('w'), isNull);
      cache.put('w', r);
      expect(cache.get('w')?.entries.first.definitions, <String>['解释']);
    });

    test('缓存过期', () async {
      final LookupCache cache =
          LookupCache(ttl: const Duration(milliseconds: 10));
      cache.put('w', LookupResult.empty('w'));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(cache.get('w'), isNull);
    });
  });
}

class _StubProvider implements LookupProvider {
  _StubProvider(this.id, this.hit, this.asked);

  @override
  final String id;
  final bool hit;
  final List<String> asked;

  @override
  String get name => id;

  @override
  LookupKind get kind => LookupKind.dictionary;

  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    asked.add(id);
    if (!hit) return LookupResult.empty(text);
    return LookupResult(query: text, entries: <LookupEntry>[
      LookupEntry(source: id, word: text, definitions: <String>['释义']),
    ]);
  }
}
