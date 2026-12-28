import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/document_translator.dart';
import 'package:flutter_ocr/ocr/translate/translate_queue.dart';
import 'package:flutter_ocr/ocr/translate/translate_runner.dart';
import 'package:flutter_ocr/ocr/translate/translation_provider.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';

class _SimpleProvider implements TranslationProvider {
  _SimpleProvider(this.textFor);
  final String Function(TranslateRequest) textFor;
  @override
  String get name => 'simple';
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<TranslateResult> translate(TranslateRequest request) async {
    return TranslateResult(textFor(request));
  }
}

TranslateBlock _b(String id, String text) => TranslateBlock(
      id: id,
      page: 0,
      kind: BlockKind.text,
      bboxPx: const <double>[0, 0, 200, 50],
      bboxPt: const <double>[0, 0, 200, 50],
      sourceText: text,
      spanIds: const <String>[],
      fontSizePt: 12,
    );

void main() {
  group('文档翻译总入口 translateDocument', () {
    test('全流程：领域 -> 术语 -> 翻译 -> 审校 -> 修订 -> QA', () async {
      final stages = <String>[];
      var fixAsked = 0;

      Future<String> chat(String system, String user) async {
        if (system.contains('只抽两类')) {
          return '{"terms":[{"source":"harmonic oscillator","target":"谐振子","kind":"domain_term"}]}';
        }
        if (system.contains('术语专员')) {
          return '{"terms":[{"source":"harmonic oscillator","category":"technical","target":"谐振子","annotate":true}]}';
        }
        if (system.contains('学术或技术领域')) {
          return '{"domain":"物理","summary":"s","translation_guidance":"g"}';
        }
        if (system.contains('风格指南')) {
          return '{"register":"学术书面语","audience":"研究者","rules":[],"do_not_translate":[],"notes":""}';
        }
        if (system.contains('定位准确性错误')) {
          return '{"findings":[{"item_id":"p0_b0","category":"omission","severity":"major","target_span":"你好世界","source_span":"Hello world.","explanation":"漏","suggestion":"你好世界。"}]}';
        }
        if (system.contains('编辑操作')) {
          fixAsked += 1;
          return '{"fixes":[{"item_id":"p0_b0","edits":[{"op":"insert_after","anchor":"你好世界","text":"。"}],"note":"补句号"}]}';
        }
        return '';
      }

      // 注意：prescan 用 segments 里含有术语才能过 attachTermEvidence
      final blocks = <TranslateBlock>[
        _b('p0_b0', 'Hello world.'),
        _b('p0_b1', 'The harmonic oscillator is simple.'),
      ];
      final provider = _SimpleProvider((r) {
        if (r.blockId == 'p0_b0') return '你好世界';
        // 术语已被占位符保护：把 token 原样带回，回头会被还原成规定译法。
        final token = RegExp(r'<t\d+-[0-9a-f]{3}/>').allMatches(r.sourceText).map((m) => m.group(0)).join();
        return '这里是' + token + '，很简单。';
      });

      final res = await translateDocument(
        blocks: blocks,
        provider: provider,
        chat: chat,
        sourceLang: 'en',
        targetLang: 'zh',
        onStage: stages.add,
      );

      expect(stages, containsAll(<String>['terms', 'domain', 'translate', 'finalize', 'review', 'qa', 'done']));
      expect(res.domain?.domain, '物理');
      expect(res.style?.register, '学术书面语');
      expect(res.reviewedTerms.single.category, 'technical');
      expect(res.lockedGlossary, <String, String>{'harmonic oscillator': '谐振子'});
      expect(res.reviewFindings.length, 1);
      expect(fixAsked, 1);
      expect(res.reviewedFixed, 1);
      expect(blocks.first.translatedText, '你好世界。');
      expect(res.queue.items.every((e) => e.state == QueueState.done), isTrue);
      expect(res.finalization.attempted, 0);
      expect(res.qa.ok, isTrue, reason: res.qa.toString());
    });

    test('可以关掉术语/领域/审校', () async {
      Future<String> chat(String system, String user) async => '';
      final blocks = <TranslateBlock>[_b('p0_b0', 'Hello world.')];
      final provider = _SimpleProvider((r) => '你好世界。');
      final res = await translateDocument(
        blocks: blocks,
        provider: provider,
        chat: chat,
        sourceLang: 'en',
        targetLang: 'zh',
        runTerms: false,
        runDomain: false,
        runRefine: false,
      );
      expect(res.domain, isNull);
      expect(res.reviewedTerms, isEmpty);
      expect(res.reviewedFixed, 0);
      expect(res.reviewFindings, isEmpty);
      expect(res.qa.ok, isTrue, reason: res.qa.toString());
    });
  });
}
