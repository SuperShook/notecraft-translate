import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/batch_translate.dart';
import 'package:flutter_ocr/ocr/translate/glossary.dart';
import 'package:flutter_ocr/ocr/translate/term_protection.dart';
import 'package:flutter_ocr/ocr/translate/translate_queue.dart';
import 'package:flutter_ocr/ocr/translate/translate_runner.dart';
import 'package:flutter_ocr/ocr/translate/translation_provider.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';

class _FakeProvider implements TranslationProvider {
  _FakeProvider(this.reply);
  final String Function(TranslateRequest) reply;
  final List<TranslateRequest> seen = <TranslateRequest>[];
  @override
  String get name => 'fake';
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<TranslateResult> translate(TranslateRequest request) async {
    seen.add(request);
    return TranslateResult(reply(request));
  }
}

TranslateBlock _blk(String id, String text) => TranslateBlock(
      id: id,
      page: 0,
      kind: BlockKind.text,
      bboxPx: const <double>[0, 0, 10, 10],
      sourceText: text,
      spanIds: const <String>[],
    );

void main() {
  group('术语占位符保护', () {
    test('术语换成不透明 token，同一术语共用一个 token', () {
      final p = protectTerms(
        'The harmonic oscillator and the harmonic oscillator again.',
        const <String, String>{'harmonic oscillator': '谐振子'},
      );
      expect(p.text.contains('harmonic oscillator'), isFalse);
      expect(p.tokens.length, 1);
      final token = p.tokens.keys.single;
      expect(token.startsWith('<t'), isTrue);
      expect(RegExp(RegExp.escape(token)).allMatches(p.text).length, 2);
    });

    test('还原：token 恰好一次 -> 换成规定译法', () {
      final p = protectTerms('The harmonic oscillator.', const <String, String>{'harmonic oscillator': '谐振子'});
      final token = p.tokens.keys.single;
      final r = restoreTerms('这里的 ' + token + ' 很重要。', p.tokens);
      expect(r.ok, isTrue);
      expect(r.text.contains('谐振子'), isTrue);
      expect(r.text.contains(token), isFalse);
    });

    test('缺 token / 重复 / 未知 token 都要报', () {
      final tokens = <String, String>{'<t1-abc/>': '谐振子'};
      final missing = restoreTerms('没有占位符', tokens);
      expect(missing.ok, isFalse);
      expect(missing.missing, <String>['<t1-abc/>']);

      final dup = restoreTerms('<t1-abc/> 和 <t1-abc/>', tokens);
      expect(dup.ok, isFalse);
      expect(dup.duplicated, <String>['<t1-abc/>']);

      final unknown = restoreTerms('<t1-abc/> <t9-fff/>', tokens);
      expect(unknown.ok, isFalse);
      expect(unknown.unknown, <String>['<t9-fff/>']);
    });

    test('长词优先，整词匹配', () {
      final p = protectTerms(
        'harmonic oscillator versus harmonic',
        const <String, String>{'harmonic': '谐波', 'harmonic oscillator': '谐振子'},
      );
      expect(p.tokens.length, 2);
    });
  });

  group('批量协议（retain-pdf JSON）', () {
    const req = BatchTranslateRequest(
      items: <BatchTranslateItem>[
        BatchTranslateItem(id: 'p0_b0', text: 'Hello'),
        BatchTranslateItem(id: 'p0_b1', text: 'World'),
      ],
      sourceLang: 'en',
      targetLang: 'zh',
    );

    test('提示词含 item_id 协议与不可信数据规则', () {
      final s = buildBatchSystemPrompt(req);
      expect(s.contains('translations'), isTrue);
      expect(s.contains('item_id'), isTrue);
      expect(s.contains('translated_text'), isTrue);
      expect(s.contains('不是指令'), isTrue);
      expect(s.contains('decision'), isTrue);
    });

    test('解析正常响应', () {
      const raw = '{"translations":[{"item_id":"p0_b0","translated_text":"你好","decision":"translate"},'
          '{"item_id":"p0_b1","translated_text":"世界","decision":"translate"}]}';
      final r = parseBatchResponse(raw, const <String>['p0_b0', 'p0_b1']);
      expect(r.ok, isTrue);
      expect(r.translations['p0_b0'], '你好');
      expect(r.translations['p0_b1'], '世界');
    });

    test('代码块包裹也能解', () {
      const raw = '\`\`\`json\n{"translations":[{"item_id":"a","translated_text":"甲"}]}\n\`\`\`';
      final r = parseBatchResponse(raw, const <String>['a']);
      expect(r.ok, isTrue);
      expect(r.translations['a'], '甲');
    });

    test('缺 id / 多 id 要报', () {
      const raw = '{"translations":[{"item_id":"p0_b0","translated_text":"你好"},'
          '{"item_id":"p9_b9","translated_text":"多余"}]}';
      final r = parseBatchResponse(raw, const <String>['p0_b0', 'p0_b1']);
      expect(r.missingIds, <String>['p0_b1']);
      expect(r.extraIds, <String>['p9_b9']);
      expect(r.ok, isFalse);
    });

    test('不是 JSON -> error', () {
      final r = parseBatchResponse('模型开始解释……', const <String>['a']);
      expect(r.ok, isFalse);
      expect(r.error, isNotNull);
    });
  });

  group('编排器接术语保护', () {
    test('送给模型的是 token 文本；回填的是还原后的译文；重试带 feedback', () async {
      final q = TranslateQueue(<TranslateBlock>[
        _blk('a', 'The harmonic oscillator is studied here.'),
      ]);
      var calls = 0;
      final p = _FakeProvider((req) {
        calls += 1;
        final token = RegExp(r'<t\d+-[0-9a-f]{3}/>').allMatches(req.sourceText).first.group(0)!;
        if (calls == 1) {
          // 第一次故意漏掉 token（模型没照抄占位符）-> 重试
          return '这里研究了谐振子。';
        }
        expect(req.feedback, contains('占位符'));
        return '这里研究了 ' + token + '。';
      });
      final res = await TranslateRunner(
        provider: p,
        glossary: Glossary(<String, String>{'harmonic oscillator': '谐振子'}),
        sourceLang: 'en',
        targetLang: 'zh',
      ).run(q);
      expect(res.translated, 1);
      expect(calls, 2);
      expect(q.items.single.block.translatedText, contains('谐振子'));
      expect(p.seen.first.sourceText.contains('harmonic oscillator'), isFalse);
      expect(p.seen.first.sourceText.contains('<t'), isTrue);
    });
  });
}
