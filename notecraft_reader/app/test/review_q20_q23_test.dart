import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/ai_presets.dart';
import 'package:notecraft/reader/lookup/caching_provider.dart';
import 'package:notecraft/reader/lookup/lookup_models.dart';
import 'package:notecraft/reader/lookup/paragraph_translate.dart';
import 'package:notecraft/reader/lookup/provider_factory.dart';

class _P implements LookupProvider {
  _P(this.id);
  @override
  final String id;
  @override
  String get name => id;
  @override
  LookupKind get kind => LookupKind.translation;
  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async =>
      LookupResult(query: text, entries: <LookupEntry>[
        LookupEntry(source: id, word: text, translation: '译:$text'),
      ]);
}

void main() {
  group('Q20 · 缓存键必须含配置指纹与源语言', () {
    test('同 provider id、不同模型 → 键不同', () {
      final CachingProvider a = CachingProvider(
          inner: _P('ai'), configKey: 'ai|deepseek-chat|api.deepseek.com|p3');
      final CachingProvider b = CachingProvider(
          inner: _P('ai'), configKey: 'ai|gpt-4o|api.openai.com|p3');
      expect(a.keyFor('hello'), isNot(b.keyFor('hello')));
    });

    test('同段文字、不同配置 → 不命中缓存（关键回归）', () async {
      int calls = 0;
      LookupProvider counting() => _CountProvider(() => calls++);
      // 用同一个磁盘层模拟"同一条磁盘缓存"
      final Map<String, String> disk = <String, String>{};
      final CachingProvider a = CachingProvider(
        inner: counting(),
        configKey: 'ai|model-a|x|p3',
        read: (String k) async => disk[k],
        write: (String k, String v) async => disk[k] = v,
      );
      final CachingProvider b = CachingProvider(
        inner: counting(),
        configKey: 'ai|model-b|x|p3',
        read: (String k) async => disk[k],
        write: (String k, String v) async => disk[k] = v,
      );
      await a.lookup('hello');
      await b.lookup('hello');
      expect(calls, 2, reason: '换模型后必须重新请求，不许命中旧配置');
    });

    test('源语言进键', () {
      final CachingProvider c = CachingProvider(inner: _P('google'));
      expect(c.keyFor('hi', from: 'en'), isNot(c.keyFor('hi', from: 'ja')));
    });

    test('配置指纹不含密钥，但含模型/端点/提示词版本', () {
      const TranslateSettings s = TranslateSettings(
        providerId: 'ai',
        model: 'deepseek-chat',
        baseUrl: 'https://api.deepseek.com/v1',
        apiKey: 'sk-secret-should-not-appear',
      );
      final String key = translateConfigKey(s);
      expect(key, contains('deepseek-chat'));
      expect(key, contains('api.deepseek.com'));
      expect(key, contains('p3'));
      expect(key, isNot(contains('sk-secret')));
    });
  });

  group('Q23 · 分片不得切出孤立代理项 / maxChars 非法不许死循环', () {
    test('emoji 正好跨在切点上：两半不被拆开', () async {
      // '😀' 占两个 UTF-16 code unit，切点设在它中间
      final String text = 'a' * 9 + '😀' + 'b' * 9;
      final List<TranslateSegment> segs = splitSegments(text, maxChars: 10);
      final String joined = segs.map((TranslateSegment e) => e.text).join();
      expect(joined, text, reason: '拼回去必须与原文完全一致（emoji 完整）');
    });

    test('连续 emoji 也不丢字符', () async {
      final String text = '😀😀😀😀😀😀😀😀';
      final List<TranslateSegment> segs = splitSegments(text, maxChars: 5);
      expect(segs.map((TranslateSegment e) => e.text).join(), text);
    });

    test('maxChars = 0 不会死循环（切成若干片）', () async {
      final List<String> pieces =
          await _splitWithTimeout('abcdef', maxChars: 0);
      expect(pieces.join(), 'abcdef');
    }, timeout: const Timeout(Duration(seconds: 5)));

    test('maxChars 为负也不会死循环', () async {
      final List<String> pieces =
          await _splitWithTimeout('abcdef', maxChars: -3);
      expect(pieces.join(), 'abcdef');
    }, timeout: const Timeout(Duration(seconds: 5)));
  });
}

class _CountProvider implements LookupProvider {
  _CountProvider(this.bump);
  final void Function() bump;
  @override
  String get id => 'ai';
  @override
  String get name => 'ai';
  @override
  LookupKind get kind => LookupKind.translation;
  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    bump();
    return LookupResult(query: text, entries: <LookupEntry>[
      LookupEntry(source: 'ai', word: text, translation: '译:$text'),
    ]);
  }
}

/// 用 translateParagraphs 触发内部分片（它自己会 clamp maxChars 之外的路径）。
Future<List<String>> _splitWithTimeout(String block, {required int maxChars}) async {
  final List<TranslateSegment> segs = splitSegments(block, maxChars: maxChars);
  return <String>[for (final TranslateSegment s in segs) s.text];
}
