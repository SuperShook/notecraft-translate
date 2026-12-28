import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/term_extraction.dart';

void main() {
  group('术语预扫', () {
    test('提示词含两类规则、strict JSON、锁定术语', () {
      final s = buildTermPrescanSystemPrompt(
        targetLanguage: '简体中文',
        lockedTerms: const <String, String>{'virial theorem': '位力定理'},
      );
      expect(s.contains('只抽两类'), isTrue);
      expect(s.contains('严格 JSON'), isTrue);
      expect(s.contains('virial theorem => 位力定理'), isTrue);
    });

    test('解析预扫响应：正常 / 代码块包裹 / 去重 / 非 JSON', () {
      const raw = '{"terms":[{"source":"harmonic oscillator","target":"谐振子","kind":"domain_term"},'
          '{"source":"Harmonic oscillator","target":"谐振子","kind":"domain_term"},'
          '{"source":"Hartree-Fock method","target":"Hartree-Fock 方法","kind":"proper_noun"}]}';
      final r = parseTermPrescanResponse(raw);
      expect(r.length, 2);
      expect(r.first.source, 'harmonic oscillator');

      final fenced = parseTermPrescanResponse('\`\`\`json\n{"terms":[{"source":"virial theorem","target":"位力定理","kind":"domain_term"}]}\n\`\`\`');
      expect(fenced.length, 1);

      expect(parseTermPrescanResponse('模型在解释……'), isEmpty);
    });

    test('补证据：频率、上下文、原文没有的词丢掉', () {
      final cands = <TermCandidate>[
        TermCandidate(source: 'harmonic oscillator', target: '谐振子', kind: 'domain_term'),
        TermCandidate(source: 'not present', target: 'x', kind: 'domain_term'),
      ];
      final segs = <String>[
        'The harmonic oscillator is simple.',
        'A harmonic oscillator has energy levels.',
      ];
      final got = attachTermEvidence(cands, segs);
      expect(got.length, 1);
      expect(got.single.frequency, 2);
      expect(got.single.context.contains('harmonic oscillator'), isTrue);
    });
  });

  group('术语审定', () {
    test('提示词含五类与 annotate 规则', () {
      final s = buildTermReviewSystemPrompt(targetLanguage: '简体中文');
      for (final c in <String>['technical', 'person', 'organization', 'publication', 'common']) {
        expect(s.contains(c), isTrue);
      }
      expect(s.contains('annotate'), isTrue);
      expect(s.contains('严格 JSON'), isTrue);
    });

    test('解析审定：非 technical 的 annotate 强制 false；非法 category 丢弃', () {
      const raw = '{"terms":['
          '{"source":"harmonic oscillator","category":"technical","target":"谐振子","annotate":true},'
          '{"source":"Smith","category":"person","target":"Smith","annotate":true},'
          '{"source":"weird","category":"nonsense","target":"怪","annotate":false}]}';
      final got = parseTermReviewResponse(raw);
      expect(got.length, 2);
      expect(got[0].annotate, isTrue);
      expect(got[1].annotate, isFalse);
    });

    test('只有 technical 进锁定术语表', () {
      final g = lockedGlossaryFromReviewed(const <ReviewedTerm>[
        ReviewedTerm(source: 'harmonic oscillator', target: '谐振子', category: 'technical', annotate: true),
        ReviewedTerm(source: 'Smith', target: 'Smith', category: 'person', annotate: false),
        ReviewedTerm(source: 'result', target: '结果', category: 'common', annotate: false),
      ]);
      expect(g, <String, String>{'harmonic oscillator': '谐振子'});
    });

    test('两步流程：预扫 -> 审定，调用两次 chat', () async {
      final prompts = <String>[];
      var n = 0;
      final terms = await prescanAndReviewTerms(
        chat: (system, user) async {
          prompts.add(system);
          n += 1;
          if (n == 1) {
            return '{"terms":[{"source":"harmonic oscillator","target":"谐振子","kind":"domain_term"}]}';
          }
          return '{"terms":[{"source":"harmonic oscillator","category":"technical","target":"谐振子","annotate":true}]}';
        },
        segments: const <String>['The harmonic oscillator is simple.'],
        targetLanguage: '简体中文',
      );
      expect(n, 2);
      expect(prompts[0].contains('只抽两类'), isTrue);
      expect(prompts[1].contains('术语专员'), isTrue);
      expect(terms.single.isTechnical, isTrue);
    });
  });
}
