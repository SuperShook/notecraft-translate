import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/glossary.dart';
import 'package:flutter_ocr/ocr/translate/translate_queue.dart';
import 'package:flutter_ocr/ocr/translate/translate_runner.dart';
import 'package:flutter_ocr/ocr/translate/translation_provider.dart';
import 'package:flutter_ocr/ocr/translate/translation_qa.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';

class _ToggleProvider implements TranslationProvider {
  _ToggleProvider(this.shouldFail, this.reply);
  bool Function() shouldFail;
  String reply;
  @override
  String get name => 'toggle';
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<TranslateResult> translate(TranslateRequest request) async {
    if (shouldFail()) throw TranslationException('暂时失败');
    return TranslateResult(reply);
  }
}

TranslateBlock _blk({
  required String id,
  required String source,
  String? translated,
  List<double> bboxPt = const <double>[0, 0, 200, 50],
  double? fontSizePt = 12,
}) =>
    TranslateBlock(
      id: id,
      page: 0,
      kind: BlockKind.text,
      bboxPx: const <double>[0, 0, 10, 10],
      bboxPt: bboxPt,
      sourceText: source,
      translatedText: translated,
      fontSizePt: fontSizePt,
      spanIds: const <String>[],
    );

void main() {
  group('确定性 QA 报告', () {
    test('干净的译文没有问题', () {
      final r = runTranslationQa(
        blocks: <TranslateBlock>[
          _blk(id: 'a', source: 'The harmonic oscillator is simple.', translated: '谐振子很简单。'),
        ],
        sourceLang: 'en',
        targetLang: 'zh',
        glossary: const <String, String>{'harmonic oscillator': '谐振子'},
      );
      expect(r.ok, isTrue, reason: r.toString());
      expect(r.blocksTotal, 1);
      expect(r.blocksTranslated, 1);
    });

    test('整块英文未翻 -> residue', () {
      const src = 'The energy of the system is conserved in any closed process. '
          'This holds for every thermodynamic path.';
      final r = runTranslationQa(
        blocks: <TranslateBlock>[_blk(id: 'a', source: src, translated: src)],
        sourceLang: 'en',
        targetLang: 'zh',
      );
      expect(r.checkCounts['residue'], 1);
    });

    test('数字丢失 -> numbers', () {
      final r = runTranslationQa(
        blocks: <TranslateBlock>[_blk(id: 'a', source: '第 3 章', translated: 'Chapter three')],
        sourceLang: 'zh',
        targetLang: 'en',
      );
      expect(r.checkCounts['numbers'], 1);
    });

    test('术语没按译法 -> terms', () {
      final r = runTranslationQa(
        blocks: <TranslateBlock>[
          _blk(id: 'a', source: 'The harmonic oscillator is studied.', translated: '研究了简谐振动。'),
        ],
        sourceLang: 'en',
        targetLang: 'zh',
        glossary: const <String, String>{'harmonic oscillator': '谐振子'},
      );
      expect(r.checkCounts['terms'], 1);
    });

    test('译文放不下 -> fit', () {
      final r = runTranslationQa(
        blocks: <TranslateBlock>[
          _blk(
            id: 'a',
            source: 'Long text',
            translated: '中' * 40,
            bboxPt: const <double>[0, 0, 40, 10],
          ),
        ],
        sourceLang: 'en',
        targetLang: 'zh',
      );
      expect(r.checkCounts['fit'], 1);
    });

    test('极小框的微溢出（<半字高）不报 fit', () {
      final r = runTranslationQa(
        blocks: <TranslateBlock>[
          _blk(
            id: 'a',
            source: 'A',
            translated: '译',
            bboxPt: const <double>[0, 0, 6, 6.6],
            fontSizePt: 9.5,
          ),
        ],
        sourceLang: 'en',
        targetLang: 'zh',
      );
      expect(r.checkCounts['fit'], isNull);
    });

    test('没译文 -> untranslated_block，toJson 有结构', () {
      final r = runTranslationQa(
        blocks: <TranslateBlock>[_blk(id: 'a', source: 'Hello world.')],
        sourceLang: 'en',
        targetLang: 'zh',
      );
      expect(r.blocksMissing, 1);
      expect(r.checkCounts['untranslated_block'], 1);
      final j = r.toJson();
      expect(j['schema'], 'translation_qa.v1');
      expect((j['summary'] as Map)['findings'], greaterThan(0));
    });
  });

  group('收尾补译 recoverFailed', () {
    test('失败块重试成功 -> recovered；仍失败 -> deadLetter', () async {
      var failing = true;
      final p = _ToggleProvider(() => failing, 'English translation.');
      final q = TranslateQueue(<TranslateBlock>[
        TranslateBlock(
          id: 'a',
          page: 0,
          kind: BlockKind.text,
          bboxPx: const <double>[0, 0, 10, 10],
          sourceText: '中文正文',
          spanIds: const <String>[],
        ),
        TranslateBlock(
          id: 'b',
          page: 0,
          kind: BlockKind.text,
          bboxPx: const <double>[0, 0, 10, 10],
          sourceText: '另一段',
          spanIds: const <String>[],
        ),
      ]);
      final runner = TranslateRunner(
        provider: p,
        glossary: Glossary(),
        sourceLang: 'zh',
        targetLang: 'en',
      );
      final first = await runner.run(q);
      expect(first.failed, 2);
      expect(q.items.every((e) => e.state == QueueState.failed), isTrue);

      failing = false;
      final f = await runner.recoverFailed(q);
      expect(f.attempted, 2);
      expect(f.recovered, 2);
      expect(f.deadLetter, 0);
      expect(q.items.every((e) => e.state == QueueState.done), isTrue);
    });

    test('maxItems 限制 -> skippedByBudget', () async {
      var failing = true;
      final p = _ToggleProvider(() => failing, 'English translation.');
      final blocks = <TranslateBlock>[
        for (var i = 0; i < 3; i++)
          TranslateBlock(
            id: 'b$i',
            page: 0,
            kind: BlockKind.text,
            bboxPx: const <double>[0, 0, 10, 10],
            sourceText: '中文正文',
            spanIds: const <String>[],
          ),
      ];
      final q = TranslateQueue(blocks);
      final runner = TranslateRunner(
        provider: p,
        glossary: Glossary(),
        sourceLang: 'zh',
        targetLang: 'en',
      );
      await runner.run(q);
      failing = false;
      final f = await runner.recoverFailed(q, maxItems: 2);
      expect(f.attempted, 2);
      expect(f.recovered, 2);
      expect(f.skippedByBudget, 1);
    });
  });
}
