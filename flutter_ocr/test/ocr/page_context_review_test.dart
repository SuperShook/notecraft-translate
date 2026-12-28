import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/page_context_review.dart';

void main() {
  test(
    '页级复核提示词：要求 JSON fixes、目标语言进 system、item_id/source/translation 进 user',
    () {
      final String sys = buildPageContextReviewSystemPrompt(
        targetLanguage: 'Traditional Chinese',
      );
      expect(sys.contains('Traditional Chinese'), isTrue);
      expect(
        sys.contains('{"fixes":[{"item_id":"...","translated_text":"..."}]}'),
        isTrue,
      );
      final String user = buildPageContextReviewUserPrompt(
        <({String itemId, String source, String translation})>[
          (itemId: 'p1_b0', source: 'wave function', translation: '波函數'),
        ],
      );
      final List<dynamic> arr = jsonDecode(user) as List<dynamic>;
      expect((arr.single as Map)['item_id'], 'p1_b0');
      expect((arr.single as Map)['source'], 'wave function');
      expect((arr.single as Map)['translation'], '波函數');
    },
  );

  test('页级复核响应解析：代码块包裹/合法 fixes 能读出；空 fixes/坏 JSON 返回空表', () {
    const String raw =
        '```json\n{"fixes":[{"item_id":"p1_b0","translated_text":"波函数"},{"item_id":"","translated_text":"x"},{"item_id":"p1_b1","translated_text":"   "}]}\n```';
    final List<PageReviewFix> fixes = parsePageContextReviewResponse(raw);
    expect(fixes.length, 1);
    expect(fixes.single.itemId, 'p1_b0');
    expect(fixes.single.translatedText, '波函数');
    expect(parsePageContextReviewResponse('{"fixes":[]}'), isEmpty);
    expect(parsePageContextReviewResponse('not json'), isEmpty);
    expect(parsePageContextReviewResponse('{"fixes":"bad"}'), isEmpty);
  });
}
