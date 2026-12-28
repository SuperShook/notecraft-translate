import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/batch_translate.dart';
import 'package:flutter_ocr/ocr/translate/glossary.dart';
import 'package:flutter_ocr/ocr/translate/translate_queue.dart';
import 'package:flutter_ocr/ocr/translate/translate_runner.dart';
import 'package:flutter_ocr/ocr/translate/translation_provider.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';

class _FakeBatchProvider implements TranslationProvider, BatchTranslationProvider {
  _FakeBatchProvider(this.onBatch, {this.onSingle});
  final BatchParseResult Function(BatchTranslateRequest, int call) onBatch;
  final String Function(TranslateRequest)? onSingle;
  final List<BatchTranslateRequest> batches = <BatchTranslateRequest>[];
  final List<TranslateRequest> singles = <TranslateRequest>[];

  @override
  String get name => 'fake-batch';

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<BatchParseResult> translateBatch(BatchTranslateRequest request) async {
    batches.add(request);
    return onBatch(request, batches.length);
  }

  @override
  Future<TranslateResult> translate(TranslateRequest request) async {
    singles.add(request);
    return TranslateResult(onSingle == null ? request.sourceText : onSingle!(request));
  }
}

TranslateBlock _b(String id, String text) => TranslateBlock(
      id: id,
      page: 0,
      kind: BlockKind.text,
      bboxPx: const <double>[0, 0, 10, 10],
      sourceText: text,
      spanIds: const <String>[],
    );

BatchParseResult _all(BatchTranslateRequest r, String Function(BatchTranslateItem) f) {
  final map = <String, String>{for (final it in r.items) it.id: f(it)};
  return BatchParseResult(
    translations: map,
    decisions: {for (final it in r.items) it.id: 'translate'},
    missingIds: const <String>[],
    extraIds: const <String>[],
  );
}

void main() {
  group('批量编排', () {
    test('批量 provider 一次请求处理多块，不调单块接口', () async {
      final q = TranslateQueue(<TranslateBlock>[_b('a', '正文一'), _b('b', '正文二'), _b('c', '正文三')]);
      final p = _FakeBatchProvider((r, call) => _all(r, (it) => 'translation of ' + it.id));
      final res = await TranslateRunner(provider: p, glossary: Glossary(), sourceLang: 'zh', targetLang: 'en').run(q);
      expect(res.translated, 3);
      expect(p.batches.length, 1);
      expect(p.batches.single.items.length, 3);
      expect(p.singles, isEmpty);
    });

    test('缺 item_id -> 该块重试（下一批带回来）', () async {
      final q = TranslateQueue(<TranslateBlock>[_b('a', '正文一'), _b('b', '正文二')]);
      final p = _FakeBatchProvider((r, call) {
        if (call == 1) {
          // 故意缺 b
          return BatchParseResult(
            translations: {'a': 'text a'},
            decisions: {'a': 'translate'},
            missingIds: ['b'],
            extraIds: const <String>[],
          );
        }
        return _all(r, (it) => 'text ' + it.id);
      });
      final res = await TranslateRunner(provider: p, glossary: Glossary(), sourceLang: 'zh', targetLang: 'en').run(q);
      expect(res.translated, 2);
      expect(p.batches.length, 2);
      expect(p.batches[1].items.map((e) => e.id).toList(), <String>['b']);
      expect(q.items.every((e) => e.state == QueueState.done), isTrue);
    });

    test('校验失败 -> 下一批 feedback 带上该 item 的问题', () async {
      final q = TranslateQueue(<TranslateBlock>[_b('a', '正文一'), _b('b', '第 3 章')]);
      final p = _FakeBatchProvider((r, call) {
        if (call == 1) {
          return _all(r, (it) => it.id == 'b' ? 'Chapter three' : 'text a');
        }
        return _all(r, (it) => it.id == 'b' ? 'Chapter 3' : 'text a');
      });
      final res = await TranslateRunner(provider: p, glossary: Glossary(), sourceLang: 'zh', targetLang: 'en').run(q);
      expect(res.translated, 2);
      expect(p.batches.length, 2);
      expect(p.batches[1].feedback, contains('item b:'));
    });

    test('整批协议失败（非 JSON）-> 退回单块路径', () async {
      final q = TranslateQueue(<TranslateBlock>[_b('a', '正文一')]);
      final p = _FakeBatchProvider(
        (r, call) => BatchParseResult(
          translations: const <String, String>{},
          decisions: const <String, String>{},
          missingIds: [for (final it in r.items) it.id],
          extraIds: const <String>[],
          error: '响应里没有 JSON 对象',
        ),
        onSingle: (req) => 'English text.',
      );
      final res = await TranslateRunner(provider: p, glossary: Glossary(), sourceLang: 'zh', targetLang: 'en').run(q);
      expect(res.translated, 1);
      expect(p.singles.length, 1);
      expect(p.batches.length, 1);
    });
  });
}
