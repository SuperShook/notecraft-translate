import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/layout_detect.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/ocr/translate/glossary.dart';
import 'package:flutter_ocr/ocr/translate/http_translation_provider.dart';
import 'package:flutter_ocr/ocr/translate/pdf_export.dart';
import 'package:flutter_ocr/ocr/translate/translate_queue.dart';
import 'package:flutter_ocr/ocr/translate/translate_runner.dart';
import 'package:flutter_ocr/pdf/pdfium_ffi.dart';
import 'package:flutter_ocr/pdf/text_spans.dart';

/// 真书端到端：真 PDF（原生文字层）-> spans -> blocks -> 真 API 翻译 -> 导出。
///
/// 书、页码、翻译方向全从环境变量来，所以同一份测试能测 en->zh 和 zh->en：
///
///   DSH_TRANSLATE_SRC_PDF   书路径（默认 roskin50_orig.pdf，英文真书）
///   DSH_TRANSLATE_PAGE      0 基页码（默认 0）
///   DSH_TRANSLATE_FROM      源语言，en / zh（默认 en）
///   DSH_TRANSLATE_TO        目标语言，zh / en（默认 zh）
///   DSH_TRANSLATE_MAX_BLOCKS  最多译几块（默认 12，控制费用与时长）
///   DSH_TRANSLATE_OUT       导出路径（默认 ../.tmp/abtest/real_book.pdf）
///   DSH_TRANSLATE_ENDPOINT / _KEY / _MODEL   翻译 API
///
/// 缺 endpoint/key/model 就跳过。
void main() {
  final env = Platform.environment;
  final endpoint = env['DSH_TRANSLATE_ENDPOINT'] ?? '';
  final key = env['DSH_TRANSLATE_KEY'] ?? '';
  final model = env['DSH_TRANSLATE_MODEL'] ?? '';
  final srcPdf = env['DSH_TRANSLATE_SRC_PDF'] ??
      '../fixtures/realbooks/roskin50_orig.pdf';
  final page = int.tryParse(env['DSH_TRANSLATE_PAGE'] ?? '0') ?? 0;
  final from = env['DSH_TRANSLATE_FROM'] ?? 'en';
  final to = env['DSH_TRANSLATE_TO'] ?? 'zh';
  final maxBlocks = int.tryParse(env['DSH_TRANSLATE_MAX_BLOCKS'] ?? '12') ?? 12;
  final outPath = env['DSH_TRANSLATE_OUT'] ?? '../.tmp/abtest/real_book.pdf';

  File pick(List<String> ps) => ps
      .map((p) => File(p))
      .firstWhere((f) => f.existsSync(), orElse: () => File('__missing__'));

  final book = pick(<String>[srcPdf, '../' + srcPdf, '.tmp/' + srcPdf]);
  final fontFile = pick(<String>[
    r'C:\Windows\Fonts\simhei.ttf',
  ]);

  group('真书翻译', () {
    test('真 PDF 的 ' + from + ' -> ' + to, () async {
      if (endpoint.isEmpty || key.isEmpty || model.isEmpty) {
        markTestSkipped('缺 DSH_TRANSLATE_*（endpoint/key/model）');
        return;
      }
      if (!book.existsSync()) {
        markTestSkipped('缺样本：' + book.path);
        return;
      }
      if (!fontFile.existsSync()) {
        markTestSkipped('缺字体');
        return;
      }

      final engine = PdfiumFfi.instance;
      engine.initLibrary();

      final spans = spansFromTextLayer(book.path, page);
      // ignore: avoid_print
      print('[input] ' + book.path + ' 第 ' + page.toString() + ' 页, span ' +
          spans.length.toString() + ' 个, ' + from + ' -> ' + to);
      expect(spans, isNotEmpty, reason: '这页没有文字层，先跑 OCR');

      final layoutBoxes = <LayoutBox>[];
      final layoutFile = File('../.tmp/abtest/real_layout.json');
      if (layoutFile.existsSync()) {
        final raw = jsonDecode(layoutFile.readAsStringSync());
        if (raw is List) {
          for (final e in raw) {
            if (e is! Map) continue;
            final label = e['label'] as String? ?? '?';
            final bb = e['bbox'];
            if (bb is! List || bb.length != 4) continue;
            final cid = kLayoutLabels.indexOf(label);
            if (cid < 0) continue;
            layoutBoxes.add(LayoutBox(<double>[
              (bb[0] as num).toDouble(),
              (bb[1] as num).toDouble(),
              (bb[2] as num).toDouble(),
              (bb[3] as num).toDouble(),
            ], (e['score'] as num?)?.toDouble() ?? 1.0, cid));
          }
        }
      }

      final all = blocksFromSpans(
        page: page,
        spans: spans,
        layoutBoxes: layoutBoxes,
        dpi: 200,
      );
      // ignore: avoid_print
      print('[blocks] ' + all.length.toString() + ' 块（版面块 ' +
          layoutBoxes.length.toString() + '）');
      final blocks = all.length > maxBlocks ? all.sublist(0, maxBlocks) : all;

      final provider = OpenAiCompatProvider(
        endpoint: endpoint,
        apiKey: key,
        model: model,
      );
      final queue = TranslateQueue(blocks);
      final runner = TranslateRunner(
        provider: provider,
        glossary: Glossary(),
        sourceLang: from,
        targetLang: to,
      );
      final r = await runner.run(queue);
      // ignore: avoid_print
      print('[translate] ' + r.toString());

      for (final item in queue.items) {
        final t = item.block.translatedText;
        if (t == null) continue;
        // ignore: avoid_print
        print('  --- ' + item.block.id + ' [' + item.block.kind.name + ']');
        // ignore: avoid_print
        print('      原文: ' + item.block.sourceText);
        // ignore: avoid_print
        print('      译文: ' + t);
      }

      final out = File(outPath);
      final exp = exportTranslatedPdf(
        engine: engine,
        srcPath: book.path,
        outPath: out.path,
        blocks: queue.items.map((e) => e.block).toList(),
        fontBytes: fontFile.readAsBytesSync(),
      );
      // ignore: avoid_print
      print('[export] ' + exp.toString());
      expect(exp.failed, 0);
    }, timeout: const Timeout(Duration(minutes: 8)));
  });
}
