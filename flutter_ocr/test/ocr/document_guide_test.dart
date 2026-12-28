import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/document_guide.dart';
import 'package:flutter_ocr/ocr/translate/term_extraction.dart';

void main() {
  group('领域推断', () {
    test('提示词含三个键与严格 JSON', () {
      final s = buildDomainInferenceSystemPrompt();
      expect(s.contains('domain'), isTrue);
      expect(s.contains('summary'), isTrue);
      expect(s.contains('translation_guidance'), isTrue);
      expect(s.contains('严格 JSON'), isTrue);
    });

    test('解析：正常 / 缺 domain -> null / 非 JSON -> null', () {
      final ok = parseDomainInferenceResponse(
          '{"domain":"计算化学","summary":"讲量子化学。","translation_guidance":"术语用规范名。"}');
      expect(ok!.domain, '计算化学');
      expect(ok.translationGuidance, '术语用规范名。');
      expect(parseDomainInferenceResponse('{"summary":"x"}'), isNull);
      expect(parseDomainInferenceResponse('不是 JSON'), isNull);
    });
  });

  group('风格指南', () {
    test('提示词含目标语言与五个键', () {
      final s = buildStyleGuideSystemPrompt(targetLanguage: '简体中文');
      expect(s.contains('简体中文'), isTrue);
      for (final k in <String>['register', 'audience', 'rules', 'do_not_translate', 'notes']) {
        expect(s.contains(k), isTrue);
      }
    });

    test('解析：非法 category 归 other、超过 12 条截断、do_not_translate 保留', () {
      final rules = <String>[
        for (var i = 0; i < 14; i++)
          '{"category":"' + (i == 0 ? 'bogus' : 'terminology') + '","rule":"规则' + i.toString() + '"}',
      ].join(',');
      final raw = '{"register":"学术书面语","audience":"研究者","rules":[' + rules + '],'
          '"do_not_translate":["Python","NIH"],"notes":"无"}';
      final g = parseStyleGuideResponse(raw);
      expect(g, isNotNull);
      expect(g!.rules.length, 12);
      expect(g.rules.first.category, 'other');
      expect(g.doNotTranslate, <String>['Python', 'NIH']);
    });

    test('两步：inferDomain + generateStyleGuide 调了两次 chat', () async {
      var n = 0;
      final chat = (String system, String user) async {
        n += 1;
        if (n == 1) return '{"domain":"物理","summary":"s","translation_guidance":"g"}';
        return '{"register":"r","audience":"a","rules":[],"do_not_translate":[],"notes":""}';
      };
      final d = await inferDomain(chat: chat, sampleText: '前两页');
      final g = await generateStyleGuide(
        chat: chat,
        domain: d,
        terms: const <ReviewedTerm>[
          ReviewedTerm(source: 'x', target: 'y', category: 'technical', annotate: false),
        ],
        sampleText: '样本',
        targetLanguage: '简体中文',
      );
      expect(n, 2);
      expect(g!.register, 'r');
    });
  });
}
