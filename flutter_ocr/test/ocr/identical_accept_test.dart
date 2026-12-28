import 'package:flutter_ocr/ocr/translate/translate_plan.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('identicalTranslationAcceptable 只放行缩写/罗马页码/数字/专名', () {
    expect(identicalTranslationAcceptable('nation'), isFalse);
    expect(identicalTranslationAcceptable('state'), isFalse);
    expect(identicalTranslationAcceptable('sovereignty'), isFalse);
    expect(identicalTranslationAcceptable('constructed'), isFalse);
    expect(identicalTranslationAcceptable('Countries and Concepts'), isTrue);
    expect(identicalTranslationAcceptable('Pearson MyTest'), isTrue);
    expect(identicalTranslationAcceptable('GDP'), isTrue);
    expect(identicalTranslationAcceptable('xvii'), isTrue);
    expect(identicalTranslationAcceptable('3.5'), isTrue);
    expect(
      identicalTranslationAcceptable('Institutional or governmental element'),
      isFalse,
    );
  });

  test('looksLikeUntranslatedEnglishLeftover 抓残留成句英文，放行书名/URL/专名', () {
    const String leftover =
        '国家的文化要素。 At this point, of course, Beijing is in no mood to listen to outside advice, which it denounces as meddling in its internal affairs.';
    expect(looksLikeUntranslatedEnglishLeftover(leftover, 'x'), isTrue);
    expect(
      looksLikeUntranslatedEnglishLeftover(
        '《The Penguin State of the World Atlas》是地图集',
        'The Penguin State of the World Atlas is an atlas',
      ),
      isFalse,
    );
    expect(
      looksLikeUntranslatedEnglishLeftover(
        'www.pearsonhighered.com/revel/',
        'url',
      ),
      isFalse,
    );
    expect(
      looksLikeUntranslatedEnglishLeftover(
        'Th F t d F e rac ure renc e',
        'The French Right',
      ),
      isTrue,
    );
  });

  test('截断译文（悬空标点/的）被 checkTranslation 拒绝', () {
    final a = checkTranslation(
      'Institutional or governmental element of country.',
      0,
      '的制度或政府要素。',
      targetLang: 'zh',
    );
    expect(a.ok, isFalse);
    expect(a.status, 'truncated');
    final b = checkTranslation(
      'Sum of goods and services.',
      0,
      '；商品和服务的总和',
      targetLang: 'zh',
    );
    expect(b.ok, isFalse);
    final c = checkTranslation('of country.', 0, '的国家', targetLang: 'zh');
    expect(c.ok, isTrue);
  });
}
