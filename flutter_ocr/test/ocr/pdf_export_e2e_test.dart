import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/ocr/translate/pdf_export.dart';
import 'package:flutter_ocr/pdf/pdfium_ffi.dart';
import 'package:flutter_ocr/pdf/text_spans.dart';

/// 导出态端到端：真 PDF -> spans -> blocks -> 涂白 + 真字体译文 -> 另存为。
///
/// 需要样本 PDF 与含真实字形的 TTF，缺任一就跳过（不污染 CI）。
void main() {
  File pick(List<String> ps) => ps
      .map((p) => File(p))
      .firstWhere((f) => f.existsSync(), orElse: () => File('__missing__'));

  final sample = pick(<String>[
    '../.tmp/abtest/mixed_page.pdf',
    '.tmp/abtest/mixed_page.pdf',
  ]);

  final fontFile = pick(<String>[
    r'C:\Windows\Fonts\simhei.ttf',
    r'C:\Windows\Fonts\msyh.ttc',
  ]);

  group('导出态端到端', () {
    test('涂白 + 真字体译文 + 另存为', () {
      if (!sample.existsSync() || !fontFile.existsSync()) {
        markTestSkipped('缺样本或字体：' + sample.path + ' / ' + fontFile.path);
        return;
      }
      final engine = PdfiumFfi.instance;
      engine.initLibrary();

      final spans = spansFromTextLayer(sample.path, 0);
      expect(spans, isNotEmpty);
      final blocks = blocksFromSpans(page: 0, spans: spans, dpi: 200);
      expect(blocks, isNotEmpty);

      // 没有翻译 API，把原文当译文：链路正确的话版面应和原文一致。
      final translated = <TranslateBlock>[
        for (final b in blocks) b.withTranslation(b.sourceText),
      ];

      final out = File('../.tmp/abtest/export_e2e.pdf');
      final r = exportTranslatedPdf(
        engine: engine,
        srcPath: sample.path,
        outPath: out.path,
        blocks: translated,
        fontBytes: fontFile.readAsBytesSync(),
      );

      expect(r.pages, 1);
      expect(r.whiteouts, greaterThan(0), reason: '应该有块被涂白');
      expect(r.lines, greaterThanOrEqualTo(r.whiteouts), reason: '每块至少一行译文');
      expect(r.failed, 0, reason: '不该有失败');
      expect(out.existsSync(), isTrue);
      expect(out.lengthSync(), greaterThan(1000), reason: '导出不能是空壳');

      final after = spansFromTextLayer(out.path, 0);
      expect(after, isNotEmpty, reason: '导出后必须有文字层');
      final beforeChars =
          spans.fold<int>(0, (a, s) => a + ((s['text'] as String?)?.length ?? 0));
      final afterChars =
          after.fold<int>(0, (a, s) => a + ((s['text'] as String?)?.length ?? 0));
      // 比**实质字符**，不比含空白的长度：
      // 排版重排后空格数量会变（原文的段间空格 vs 译文的词间空格），
      // 含空白的总长会差几个，但实质字符必须一个不少。
      int solid(List<Map<String, dynamic>> list) => list.fold<int>(
            0,
            (a, s) =>
                a + ((s['text'] as String?) ?? '').replaceAll(RegExp(r'\s'), '').length,
          );
      expect(solid(after), greaterThanOrEqualTo(solid(spans)),
          reason: '译文实质字符不该比原文少');

      // 保留产物供人工核对体积（之前 9.53 MB，接子集化后应大幅下降）
      // ignore: avoid_print
      print('[export] ' + r.toString());
    });
  });
}