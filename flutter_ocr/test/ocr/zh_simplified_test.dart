import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/translate_plan.dart';
import 'package:flutter_ocr/ocr/translate/zh_simplified.dart';

void main() {
  test('繁体异体字 → 简体兜底 + checkTranslation traditional 校验', () {
    expect(toSimplifiedChinese('下層阶级'), '下层阶级');
    expect(toSimplifiedChinese('國際關係'), '国际关系');
    expect(toSimplifiedChinese('简体中文'), '简体中文');
    expect(hasTraditionalChinese('下層阶级'), isTrue);
    expect(hasTraditionalChinese('下层阶级'), isFalse);
    final r = checkTranslation(
      'A large lower class could be seduced by demagogues into plundering the property of the middle class.',
      0,
      '庞大的下層阶级可能被煽动者引诱而去掠夺中产阶级的财产。',
      targetLang: 'zh',
    );
    expect(r.ok, isFalse);
    expect(r.status, 'traditional');
  });
}
