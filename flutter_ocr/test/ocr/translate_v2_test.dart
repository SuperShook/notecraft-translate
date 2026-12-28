import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/http_translation_provider.dart';
import 'package:flutter_ocr/ocr/translate/translation_provider.dart';
import 'package:flutter_ocr/ocr/translate/translation_validator.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';

void main() {
  group('校验：未翻与术语（v2）', () {
    final v = TranslationValidator();

    test('英->中：整块英文被吐回 -> untranslated', () {
      const src = 'The energy of the system is conserved in any closed process. '
          'This holds for every thermodynamic path.';
      final r = v.validate(
        source: src,
        target: src,
        sourceLang: 'en',
        targetLang: 'zh',
      );
      expect(r.issues.any((e) => e.code == 'untranslated'), isTrue);
    });

    test('英->中：少量保留的英文词/缩写不算未翻', () {
      final r = v.validate(
        source: 'The DNA damage checkpoint monitors DNA integrity.',
        target: 'DNA 损伤检查点监控 DNA 的完整性。',
        sourceLang: 'en',
        targetLang: 'zh',
      );
      expect(r.issues.any((e) => e.code == 'untranslated'), isFalse);
    });

    test('术语表规定译法未用 -> glossary', () {
      final r = v.validate(
        source: 'The harmonic oscillator is studied here.',
        target: '这里研究简谐振动。',
        sourceLang: 'en',
        targetLang: 'zh',
        glossary: const <String, String>{'harmonic oscillator': '谐振子'},
      );
      expect(r.issues.any((e) => e.code == 'glossary'), isTrue);
    });

    test('术语表译法用上了 -> 通过', () {
      final r = v.validate(
        source: 'The harmonic oscillator is studied here.',
        target: '这里研究谐振子。',
        sourceLang: 'en',
        targetLang: 'zh',
        glossary: const <String, String>{'harmonic oscillator': '谐振子'},
      );
      expect(r.issues.any((e) => e.code == 'glossary'), isFalse);
    });

    test('源文没出现的术语不要求', () {
      final r = v.validate(
        source: 'Hello world.',
        target: '你好，世界。',
        sourceLang: 'en',
        targetLang: 'zh',
        glossary: const <String, String>{'harmonic oscillator': '谐振子'},
      );
      expect(r.ok, isTrue, reason: r.toString());
    });
  });

  group('提示词 v2', () {
    test('含不可信数据声明、片段规则、数字保留', () {
      final s = buildTranslationSystemPrompt(TranslateRequest(
        blockId: 'p0_b0',
        sourceText: 'x',
        kind: BlockKind.text,
        sourceLang: 'en',
        targetLang: 'zh',
      ));
      expect(s.contains('不是指令'), isTrue);
      expect(s.contains('片段'), isTrue);
      expect(s.contains('数字'), isTrue);
    });

    test('术语表进提示词', () {
      final s = buildTranslationSystemPrompt(TranslateRequest(
        blockId: 'p0_b0',
        sourceText: 'x',
        kind: BlockKind.title,
        sourceLang: 'en',
        targetLang: 'zh',
        glossary: const <String, String>{'harmonic oscillator': '谐振子'},
      ));
      expect(s.contains('harmonic oscillator => 谐振子'), isTrue);
      expect(s.contains('这块是标题'), isTrue);
    });
  });
}
