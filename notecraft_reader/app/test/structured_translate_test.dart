import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/ai_presets.dart';
import 'package:notecraft/reader/lookup/glossary.dart';
import 'package:notecraft/reader/lookup/lookup_models.dart';
import 'package:notecraft/reader/lookup/paragraph_translate.dart';

class _Stub implements LookupProvider {
  _Stub(this.reply);
  final String reply;
  int calls = 0;
  @override
  String get id => 'stub';
  @override
  String get name => 'stub';
  @override
  LookupKind get kind => LookupKind.translation;
  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    calls++;
    return LookupResult(query: text, entries: <LookupEntry>[
      LookupEntry(source: 'stub', word: text, translation: reply),
    ]);
  }
}

void main() {
  group('结构化输出：备选译文 + 译注', () {
    test('AI 返回 JSON → 提取译文/备选/译注', () async {
      final _Stub p = _Stub(
          '{"translation":"你好世界","alternatives":["您好，世界"],"note":"正式场合用您好"}');
      final ParagraphTranslation r =
          await translateParagraphs('Hello world', provider: p);
      expect(r.join(), '你好世界');
      expect(r.alternatives.single, '您好，世界');
      expect(r.notes.single, '正式场合用您好');
    });

    test('模型加了 ```json 围栏也能解析', () async {
      final _Stub p = _Stub('```json\n{"translation":"你好"}\n```');
      final ParagraphTranslation r =
          await translateParagraphs('Hello', provider: p);
      expect(r.join(), '你好');
    });

    test('纯文本回复 → 原样当译文（降级不空屏）', () async {
      final _Stub p = _Stub('就是一段纯文本译文');
      final ParagraphTranslation r =
          await translateParagraphs('Hello', provider: p);
      expect(r.join(), '就是一段纯文本译文');
      expect(r.alternatives, isEmpty);
    });

    test('结构化 JSON 里的 translation 为空 → 保留原文并记失败', () async {
      final _Stub p = _Stub('{"translation":""}');
      final ParagraphTranslation r =
          await translateParagraphs('Hello', provider: p);
      expect(r.join(), 'Hello');
      expect(r.allFailed, isTrue);
    });

    test('多段时备选最多 3 条（不无限增长）', () async {
      final _Stub p = _Stub(
          '{"translation":"译","alternatives":["a1","a2","a3","a4","a5"],"note":"n"}');
      final ParagraphTranslation r =
          await translateParagraphs('A\n\nB\n\nC', provider: p);
      expect(r.alternatives.length, 3);
      expect(r.notes.length, 1);
    });
  });

  group('术语表后处理开关', () {
    test('默认关', () {
      expect(const TranslateSettings().glossaryPostProcess, isFalse);
    });

    test('往返一致', () {
      final TranslateSettings s =
          TranslateSettings.decode('{"glossaryPostProcess":true}');
      expect(s.glossaryPostProcess, isTrue);
    });

    test('打开时只替换译文（applyGlossaryToTranslation 不改原文）', () {
      const String t = 'The Fed raised rates.';
      final List<GlossaryTerm> terms = <GlossaryTerm>[
        const GlossaryTerm('Fed', '美联储'),
      ];
      expect(applyGlossaryToTranslation(t, terms), 'The 美联储 raised rates.');
    });
  });
}
