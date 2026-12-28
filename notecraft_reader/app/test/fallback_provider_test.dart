import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/fallback_provider.dart';
import 'package:notecraft/reader/lookup/lookup_models.dart';

class _P implements LookupProvider {
  _P(this.id, {this.fail = false, this.error = '', this.throwIt = false});
  @override
  final String id;
  final bool fail;
  final String error;
  final bool throwIt;

  @override
  String get name => id;

  @override
  LookupKind get kind => LookupKind.translation;

  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    if (throwIt) throw StateError('boom');
    if (fail) return LookupResult.empty(text, error: error);
    return LookupResult(query: text, entries: <LookupEntry>[
      LookupEntry(source: id, word: text, translation: '译:$id'),
    ]);
  }
}

void main() {
  group('失败自动降级（带原因）', () {
    test('主 provider 失败 → 用下一个', () async {
      final FallbackProvider f = FallbackProvider(<LookupProvider>[
        _P('ai', fail: true, error: '401 密钥无效'),
        _P('google'),
      ]);
      final LookupResult r = await f.lookup('hello');
      expect(r.entries.first.translation, '译:google');
      expect(r.error, isEmpty);
    });

    test('全部失败 → 空结果 + 把每个原因拼起来', () async {
      final FallbackProvider f = FallbackProvider(<LookupProvider>[
        _P('ai', fail: true, error: '401 密钥无效'),
        _P('google', fail: true, error: '网络超时'),
      ]);
      final LookupResult r = await f.lookup('hello');
      expect(r.isEmpty, isTrue);
      expect(r.error, contains('AI'.toLowerCase() == '' ? '' : '401 密钥无效'));
      expect(r.error, contains('网络超时'));
    });

    test('provider 抛异常也继续降级', () async {
      final FallbackProvider f = FallbackProvider(<LookupProvider>[
        _P('boom', throwIt: true),
        _P('google'),
      ]);
      expect((await f.lookup('x')).entries.first.source, 'google');
    });

    test('译文==原文视为失败，继续降级', () async {
      final FallbackProvider f = FallbackProvider(<LookupProvider>[
        _Echo(),
        _P('google'),
      ]);
      final LookupResult r = await f.lookup('hello');
      expect(r.entries.first.source, 'google');
    });

    test('脏文本在入口被清洗（孤立代理项不会传到 provider）', () async {
      final List<String> seen = <String>[];
      final FallbackProvider f = FallbackProvider(<LookupProvider>[
        _Recorder(seen),
      ]);
      await f.lookup('Hi \uD83D there');
      expect(seen.single.contains('\uD83D'), isFalse);
    });

    test('空文本不发请求', () async {
      final FallbackProvider f = FallbackProvider(<LookupProvider>[_P('ai')]);
      expect((await f.lookup('   ')).isEmpty, isTrue);
    });
  });
}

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


class _Recorder implements LookupProvider {
  _Recorder(this.seen);
  final List<String> seen;
  @override
  String get id => 'rec';
  @override
  String get name => 'rec';
  @override
  LookupKind get kind => LookupKind.translation;
  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    seen.add(text);
    return LookupResult(query: text, entries: <LookupEntry>[
      LookupEntry(source: 'rec', word: text, translation: '译'),
    ]);
  }
}
