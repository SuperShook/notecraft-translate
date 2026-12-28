import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/ai_presets.dart';
import 'package:notecraft/reader/lookup/lookup_models.dart';
import 'package:notecraft/reader/lookup/paragraph_translate.dart';
import 'package:notecraft/reader/lookup/providers/ai_translate.dart';

class _Stub implements LookupProvider {
  _Stub(this.reply);
  final String reply;
  final List<String> seen = <String>[];
  @override
  String get id => 'stub';
  @override
  String get name => 'stub';
  @override
  LookupKind get kind => LookupKind.translation;
  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    seen.add(text);
    return LookupResult(query: text, entries: <LookupEntry>[
      LookupEntry(source: 'stub', word: text, translation: reply),
    ]);
  }
}

void main() {
  group('备选/译注/上下文三个开关', () {
    test('默认：备选开、译注开、上下文关', () {
      const TranslateSettings s = TranslateSettings();
      expect(s.wantAlternatives, isTrue);
      expect(s.wantNote, isTrue);
      expect(s.useContext, isFalse);
    });

    test('开关随设置往返', () {
      final TranslateSettings s = TranslateSettings.decode(
          '{"wantAlternatives":false,"wantNote":false,"useContext":true}');
      expect(s.wantAlternatives, isFalse);
      expect(s.wantNote, isFalse);
      expect(s.useContext, isTrue);
    });

    test('提示词按开关裁剪字段（关掉就不要求模型给）', () {
      final String all = buildTranslatePrompt();
      expect(all, contains('"alternatives"'));
      expect(all, contains('"note"'));

      final String none =
          buildTranslatePrompt(wantAlternatives: false, wantNote: false);
      expect(none, isNot(contains('"alternatives"')));
      expect(none, isNot(contains('"note"')));
      expect(none, contains('"translation"'));
    });

    test('开上下文时提示词说明输入是 JSON', () {
      expect(buildTranslatePrompt(useContext: true),
          contains('surrounding_context'));
      expect(buildTranslatePrompt(useContext: false),
          isNot(contains('surrounding_context')));
    });
  });

  group('上下文随请求发出', () {
    test('不给上下文：发纯文本', () async {
      final _Stub p = _Stub('{"translation":"译"}');
      await translateParagraphs('Hello', provider: p);
      expect(p.seen.single, 'Hello');
    });

    test('给上下文：发 {selection, surrounding_context}', () async {
      final _Stub p = _Stub('{"translation":"译"}');
      await translateParagraphs('Hello',
          provider: p, context: 'Say Hello to the world');
      expect(p.seen.single, contains('"selection"'));
      expect(p.seen.single, contains('"surrounding_context"'));
      expect(p.seen.single, contains('Hello'));
    });

    test('上下文过长会被截断', () async {
      final _Stub p = _Stub('{"translation":"译"}');
      await translateParagraphs('Hi',
          provider: p, context: 'x' * 9000);
      expect(p.seen.single.length, lessThan(5000));
    });
  });
}
