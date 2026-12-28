import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'dart:convert';

import 'package:flutter_ocr/ocr/layout_detect.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/ocr/translate/glossary.dart';
import 'package:flutter_ocr/ocr/translate/http_translation_provider.dart';
import 'package:flutter_ocr/ocr/translate/pdf_export.dart';
import 'package:flutter_ocr/ocr/translate/translate_queue.dart';
import 'package:flutter_ocr/ocr/translate/translate_runner.dart';
import 'package:flutter_ocr/pdf/pdfium_ffi.dart';
import 'package:flutter_ocr/pdf/text_spans.dart';

/// 真链路端到端：真 PDF -> spans -> blocks -> **真 API 翻译** -> 导出 PDF。
///
/// 需要环境变量（缺任一就跳过，不污染 CI、不把 key 写进仓库）：
///   DSH_TRANSLATE_ENDPOINT  例如 https://maas-api.unisound.com/v1/chat/completions
///   DSH_TRANSLATE_KEY
///   DSH_TRANSLATE_MODEL     例如 u2-flash
void main() {
  final env = Platform.environment;
  final endpoint = env['DSH_TRANSLATE_ENDPOINT'] ?? '';
  final key = env['DSH_TRANSLATE_KEY'] ?? '';
  final model = env['DSH_TRANSLATE_MODEL'] ?? '';

  File pick(List<String> ps) => ps
      .map((p) => File(p))
      .firstWhere((f) => f.existsSync(), orElse: () => File('__missing__'));

  final sample = pick(<String>[
    '../.tmp/abtest/mixed_page.pdf',
    '.tmp/abtest/mixed_page.pdf',
  ]);
  final fontFile = pick(<String>[
    r'C:\Windows\Fonts\simhei.ttf',
  ]);

  group('真 API 端到端', () {
    test('翻译一页并导出 PDF', () async {
      if (endpoint.isEmpty || key.isEmpty || model.isEmpty) {
        markTestSkipped('缺 DSH_TRANSLATE_* 环境变量');
        return;
      }
      if (!sample.existsSync() || !fontFile.existsSync()) {
        markTestSkipped('缺样本或字体');
        return;
      }

      final engine = PdfiumFfi.instance;
      engine.initLibrary();

      final spans = spansFromTextLayer(sample.path, 0);
      // 版面模型给的块类型（由 tools 脚本预生成，见 docs/真API跑通-一页翻译导出.md）。
      // 不接它的话 kind 全是 text，标题/图注/正文会被当成一类合并，
      // 块框退化成 span 并集 —— 图注盖不全、标题和正文粘一起。
      final layoutBoxes = <LayoutBox>[];
      final layoutFile = File('../.tmp/abtest/mixed_layout.json');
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
      // ignore: avoid_print
      print('[layout] 版面块 ' + layoutBoxes.length.toString() + ' 个');
      final blocks = blocksFromSpans(
        page: 0,
        spans: spans,
        layoutBoxes: layoutBoxes,
        dpi: 200,
      );
      expect(blocks, isNotEmpty);

      final provider = OpenAiCompatProvider(
        endpoint: endpoint,
        apiKey: key,
        model: model,
      );
      final queue = TranslateQueue(blocks);
      final runner = TranslateRunner(provider: provider, glossary: Glossary());
      final r = await runner.run(queue);

      // ignore: avoid_print
      print('[translate] ' + r.toString());
      expect(r.translated, greaterThan(0), reason: '至少要译出一些块');

      for (final item in queue.items) {
        final t = item.block.translatedText;
        if (t == null) continue;
        // ignore: avoid_print
        print('  ' + item.block.id + ' [' + item.block.kind.name + '] -> ' +
            (t.length > 70 ? t.substring(0, 70) + '…' : t));
      }

      final out = File('../.tmp/abtest/translate_real.pdf');
      final exp = exportTranslatedPdf(
        engine: engine,
        srcPath: sample.path,
        outPath: out.path,
        blocks: queue.items.map((e) => e.block).toList(),
        fontBytes: fontFile.readAsBytesSync(),
      );
      // ignore: avoid_print
      print('[export] ' + exp.toString());
      expect(exp.pages, greaterThan(0));
      expect(exp.failed, 0);
      expect(out.existsSync(), isTrue);
    }, timeout: const Timeout(Duration(minutes: 8)));
  });
}
