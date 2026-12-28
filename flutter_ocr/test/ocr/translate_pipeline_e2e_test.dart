import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/glossary.dart';
import 'package:flutter_ocr/ocr/translate/http_translation_provider.dart';
import 'package:flutter_ocr/ocr/translate/translate_pipeline.dart';

/// 一站式链路端到端：translatePdf(真书) -> 译好的 PDF。
///
/// 只需要 4 个环境变量（缺任一跳过）：
///   DSH_TRANSLATE_ENDPOINT / _KEY / _MODEL
///   DSH_TRANSLATE_SRC_PDF（可选，默认英文真书）
void main() {
  final env = Platform.environment;
  final endpoint = env['DSH_TRANSLATE_ENDPOINT'] ?? '';
  final key = env['DSH_TRANSLATE_KEY'] ?? '';
  final model = env['DSH_TRANSLATE_MODEL'] ?? '';
  final src = env['DSH_TRANSLATE_SRC_PDF'] ?? '../fixtures/realbooks/roskin50_orig.pdf';
  final from = env['DSH_TRANSLATE_FROM'] ?? 'en';
  final to = env['DSH_TRANSLATE_TO'] ?? 'zh';
  final maxPages = int.tryParse(env['DSH_TRANSLATE_MAX_PAGES'] ?? '1') ?? 1;

  File pick(List<String> ps) => ps
      .map((p) => File(p))
      .firstWhere((f) => f.existsSync(), orElse: () => File('__missing__'));

  final font = pick(<String>[r'C:\Windows\Fonts\simhei.ttf']);
  final book = pick(<String>[src, '../' + src]);

  group('一站式链路', () {
    test('translatePdf 一条链出译好的 PDF', () async {
      if (endpoint.isEmpty || key.isEmpty || model.isEmpty) {
        markTestSkipped('缺 DSH_TRANSLATE_* ');
        return;
      }
      if (!book.existsSync() || !font.existsSync()) {
        markTestSkipped('缺书或字体');
        return;
      }
      final out = File('../.tmp/abtest/pipeline_out.pdf');
      final stages = <String>[];
      final r = await translatePdf(
        srcPath: book.path,
        outPath: out.path,
        provider: OpenAiCompatProvider(
          endpoint: endpoint,
          apiKey: key,
          model: model,
        ),
        fontBytes: font.readAsBytesSync(),
        glossary: Glossary(),
        sourceLang: from,
        targetLang: to,
        maxPages: maxPages,
        onStage: stages.add,
        onProgress: (item, done, total) {
          // ignore: avoid_print
          print('  [' + done.toString() + '/' + total.toString() + '] ' +
              item.block.id + ' ' + item.block.kind.name);
        },
      );
      // ignore: avoid_print
      print('[stages] ' + stages.join(' -> '));
      // ignore: avoid_print
      print('[result] ' + r.toString());

      expect(stages, contains('done'));
      expect(r.translated, greaterThan(0));
      expect(out.existsSync(), isTrue);
      expect(out.lengthSync(), greaterThan(1000));
    }, timeout: const Timeout(Duration(minutes: 10)));
  });
}
