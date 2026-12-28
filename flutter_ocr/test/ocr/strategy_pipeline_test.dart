import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/term_extraction.dart';
import 'package:flutter_ocr/ocr/translate/page_context_review.dart';
import 'package:flutter_ocr/ocr/translate/refine_review.dart';
import 'package:flutter_ocr/ocr/translate/translate_plan.dart';
import 'package:flutter_ocr/ocr/translate/translation_qa.dart';
import 'package:flutter_ocr/ocr/translate/translation_validator.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';

TranslateBlock _b(String id, String src, String? tr) => TranslateBlock(
  id: id,
  page: 0,
  kind: BlockKind.text,
  bboxPx: const <double>[0, 0, 10, 10],
  bboxPt: const <double>[0, 0, 10, 10],
  sourceText: src,
  spanIds: const <String>[],
  translatedText: tr,
);

void main() {
  test('译前术语预扫+审定（真实 mock chat 两次调用）→ 只收 technical 进锁定术语表', () async {
    int calls = 0;
    Future<String> chat(String sys, String user) async {
      calls++;
      if (calls == 1) {
        expect(sys.contains('术语'), isTrue);
        return '{"terms":[{"source":"wave function","target":"波函数","kind":"domain_term"},{"source":"Schrödinger","target":"薛定谔","kind":"person"}]}';
      }
      return '{"terms":[{"source":"wave function","target":"波函数","category":"technical","annotate":false},{"source":"Schrödinger","target":"薛定谔","category":"person","annotate":false}]}';
    }

    final List<ReviewedTerm> terms = await prescanAndReviewTerms(
      chat: chat,
      segments: const <String>[
        'The wave function collapses; Schrödinger wrote it.',
      ],
      targetLanguage: 'Simplified Chinese',
    );
    expect(calls, 2);
    expect(terms.length, 2);
    final Map<String, String> locked = lockedGlossaryFromReviewed(terms);
    expect(locked, <String, String>{'wave function': '波函数'});
  });

  test('PaperBridge 页级复核：纠错 JSON 解析 → checkItem 校验通过才采纳（不回退）', () async {
    const String src = 'The wave function must be finite and single-valued.';
    const String cur = '波函数必须是有限的。';
    Future<String> chat(String sys, String user) async {
      expect(sys.contains('fixes'), isTrue);
      expect(user.contains('p1_b0'), isTrue);
      return '{"fixes":[{"item_id":"p1_b0","translated_text":"波函数必须是有限的且单值的。"},{"item_id":"bad_id","translated_text":"x"}]}';
    }

    final String resp = await chat('fixes', '[{"item_id":"p1_b0"}]');
    final List<PageReviewFix> fixes = parsePageContextReviewResponse(resp);
    expect(fixes.length, 2);
    final TranslateJob job0 = TranslateJob(
      source: src,
      formulas: const <String>[],
      size: 10,
    );
    final TranslateItem item = TranslateItem(
      block: _b('p1_b0', src, null),
      job: job0,
      text: src,
    );
    final CheckResult ok = checkItem(
      item,
      fixes.first.translatedText,
      targetLang: 'zh',
    );
    expect(ok.ok, isTrue, reason: ok.status + ' ' + ok.detail);
    final CheckResult bad = checkItem(item, 'x', targetLang: 'zh');
    expect(bad.ok, isFalse);
  });

  test('RetainPDF 审校→定点修订：findings 解析 + edits 应用 + QA 查缺术语', () async {
    Future<String> reviewChat(String sys, String user) async =>
        '{"findings":[{"item_id":"p1_b0","category":"number_unit","severity":"critical","target_span":"289 K","source_span":"298 K","explanation":"温度数字不符","suggestion":"298 K"}]}';
    final List<ReviewFinding> findings = await reviewTranslations(
      chat: reviewChat,
      items: const <ReviewInput>[
        ReviewInput(
          itemId: 'p1_b0',
          source: 'at 298 K',
          translation: '在 289 K 时',
        ),
      ],
    );
    expect(findings.length, 1);
    expect(findings.single.category, 'number_unit');
    final List<Map<String, Object?>> fixes = parseRefineFixResponse(
      '{"fixes":[{"item_id":"p1_b0","edits":[{"op":"replace","find":"289 K","replace":"298 K"}]}]}',
    );
    expect(fixes.length, 1);
    final List<FixEdit> edits = (fixes.single['edits']! as List)
        .cast<FixEdit>();
    final String? fixed = applyFixEdits(
      '在 289 K 时',
      edits,
      maxChars: 40,
      mayGrow: true,
    );
    expect(fixed, '在 298 K 时');
    final TranslationQaReport qa = runTranslationQa(
      blocks: <TranslateBlock>[
        _b('p1_b0', 'The wave function is finite.', '波函数是有限的。'),
      ],
      sourceLang: 'auto',
      targetLang: 'zh',
      glossary: const <String, String>{'wave function': '波函数'},
      validator: TranslationValidator(),
    );
    expect(qa.blocksTotal, 1);
    expect(qa.blocksTranslated, 1);
  });
}
