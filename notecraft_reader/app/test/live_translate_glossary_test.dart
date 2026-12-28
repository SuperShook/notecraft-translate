import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/translate_view/live_translate.dart';

void main() {
  test('缺术语检查：源命中、译文缺指定译法且未保留原术语 → 报告缺失', () {
    const Map<String, String> g = <String, String>{
      'wave function': '波函数',
      'spin': '自旋',
    };
    expect(
      glossaryMissingTerms(g, 'The wave function collapses', '波函数坍缩'),
      isEmpty,
    );
    expect(glossaryMissingTerms(g, 'The spin is up', '自旋向上'), isEmpty);
    expect(glossaryMissingTerms(g, 'The spin is up', 'spin 向上'), isEmpty);
    expect(glossaryMissingTerms(g, 'The spin is up', '它向上'), <String>{'spin'});
    expect(glossaryMissingTerms(g, 'No term here', '没有'), isEmpty);
    expect(glossaryMissingTerms(g, 'The spin is up', ''), isEmpty);
    expect(
      glossaryMissingTerms(const <String, String>{}, 'spin', '它'),
      isEmpty,
    );
  });
}
