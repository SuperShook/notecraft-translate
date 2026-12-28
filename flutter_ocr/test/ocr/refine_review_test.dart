import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/refine_review.dart';

void main() {
  group('审校 refine_review', () {
    test('提示词含六类问题与 findings 协议', () {
      final s = buildRefineReviewSystemPrompt();
      for (final c in <String>['mistranslation', 'omission', 'addition', 'untranslated', 'number_unit', 'terminology']) {
        expect(s.contains(c), isTrue);
      }
      expect(s.contains('findings'), isTrue);
      expect(s.contains('拿不准就不报'), isTrue);
    });

    test('解析 findings：非法类别/缺 target_span 丢弃', () {
      const raw = '{"findings":['
          '{"item_id":"p1","category":"omission","severity":"critical","target_span":"甲。","source_span":"B.","explanation":"漏","suggestion":"补"},'
          '{"item_id":"p1","category":"style","severity":"minor","target_span":"甲","source_span":"","explanation":"x"},'
          '{"item_id":"p1","category":"addition","severity":"major","target_span":"","source_span":"","explanation":"x"},'
          '{"item_id":"p2","category":"number_unit","severity":"bogus","target_span":"3","source_span":"4","explanation":"x"}]}';
      final f = parseReviewFindings(raw);
      expect(f.length, 1);
      expect(f.single.category, 'omission');
      expect(f.single.severity, 'critical');
    });

    test('reviewTranslations 用假 chat 返回 findings', () async {
      final f = await reviewTranslations(
        chat: (s, u) async => '{"findings":[]}',
        items: const <ReviewInput>[
          ReviewInput(itemId: 'p0_b0', source: 'x', translation: 'y'),
        ],
      );
      expect(f, isEmpty);
    });
  });

  group('定点修订 refine_fix', () {
    test('提示词含 replace / insert_after 与唯一性/占位符/长度规则', () {
      final s = buildRefineFixSystemPrompt();
      expect(s.contains('replace'), isTrue);
      expect(s.contains('insert_after'), isTrue);
      expect(s.contains('只出现一次'), isTrue);
      expect(s.contains('max_chars'), isTrue);
    });

    test('解析 fixes 响应', () {
      const raw = '{"fixes":[{"item_id":"p1","edits":[{"op":"insert_after","anchor":"甲。","text":"乙。"}],"note":"补"}]}';
      final r = parseRefineFixResponse(raw);
      expect(r.length, 1);
      final edits = r.single['edits'] as List<FixEdit>;
      expect(edits.single.op, 'insert_after');
      expect(edits.single.anchor, '甲。');
      expect(edits.single.text, '乙。');
    });

    test('applyFixEdits：replace / insert_after 成功', () {
      final r1 = applyFixEdits(
        '在 289 K 时键长为 1.21 Å。',
        const <FixEdit>[FixEdit(op: 'replace', find: '289 K', text: '298 K')],
        maxChars: 100,
        mayGrow: true,
      );
      expect(r1, '在 298 K 时键长为 1.21 Å。');

      final r2 = applyFixEdits(
        '波函数必须是有限的。',
        const <FixEdit>[FixEdit(op: 'insert_after', anchor: '波函数必须是有限的。', text: '它还必须是单值的。')],
        maxChars: 100,
        mayGrow: true,
      );
      expect(r2, '波函数必须是有限的。它还必须是单值的。');
    });

    test('applyFixEdits：片段找不到 / 不唯一 / 超长 / 不许变长 / 动占位符 -> null', () {
      expect(
        applyFixEdits('甲乙丙', const <FixEdit>[FixEdit(op: 'replace', find: '丁', text: 'x')],
            maxChars: 10, mayGrow: true),
        isNull,
      );
      expect(
        applyFixEdits('甲甲乙', const <FixEdit>[FixEdit(op: 'replace', find: '甲', text: 'x')],
            maxChars: 10, mayGrow: true),
        isNull,
      );
      expect(
        applyFixEdits('短', const <FixEdit>[FixEdit(op: 'insert_after', anchor: '短', text: '很长很长很长')],
            maxChars: 3, mayGrow: true),
        isNull,
      );
      expect(
        applyFixEdits('短', const <FixEdit>[FixEdit(op: 'insert_after', anchor: '短', text: '长')],
            maxChars: 10, mayGrow: false),
        isNull,
      );
      expect(
        applyFixEdits('见 <t1-abc/> 处', const <FixEdit>[FixEdit(op: 'replace', find: '<t1-abc/>', text: '谐振子')],
            maxChars: 100, mayGrow: true),
        isNull,
      );
    });
  });
}
