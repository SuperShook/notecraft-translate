import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/ocr/translate/pdf_export.dart';
import 'package:flutter_ocr/pdf/pdfium_ffi.dart';
import 'package:flutter_ocr/pdf/text_spans.dart';

void main() {
  test('按框删字：未译块与不可翻译块原文保留，全页字符不丢', () {
    final hasPdfium = (Platform.environment['PDFIUM_DLL'] ?? '').isNotEmpty;
    final pdf = File('../.tmp/abtest/mixed_page.pdf');
    final font = File(r'C:\Windows\Fonts\simhei.ttf');
    if (!hasPdfium || !pdf.existsSync() || !font.existsSync()) {
      markTestSkipped('缺 pdfium / mixed_page.pdf / 字体');
      return;
    }
    final engine = PdfiumFfi.instance..initLibrary();
    final spans = spansFromTextLayer(pdf.path, 0, dpi: 200);
    final raw = blocksFromSpans(page: 0, spans: spans);
    expect(raw.length, greaterThan(3));

    // raw[0] -> formula（不可翻译，原文应保留）
    // raw[1] -> 可翻译但没译（原文应保留）
    // 其余   -> 译成原文（被删、按原位置重画）
    final blocks = <TranslateBlock>[];
    for (var i = 0; i < raw.length; i++) {
      final b = raw[i];
      blocks.add(TranslateBlock(
        id: b.id,
        page: b.page,
        kind: i == 0 ? BlockKind.formula : b.kind,
        bboxPx: b.bboxPx,
        bboxPt: b.bboxPt,
        sourceText: b.sourceText,
        spanIds: b.spanIds,
        fontSizePt: b.fontSizePt,
        translatedText: i >= 2 ? b.sourceText : null,
      ));
    }

    final out = File('../.tmp/abtest/export_preserve_out.pdf');
    if (out.existsSync()) out.deleteSync();
    final r = exportTranslatedPdf(
      engine: engine,
      srcPath: pdf.path,
      outPath: out.path,
      blocks: blocks,
      fontBytes: font.readAsBytesSync(),
      dpi: 200,
    );
    expect(r.failed, 0);
    expect(r.whiteouts, raw.length - 2,
        reason: '只有「可翻译且有译文」的块被涂白');

    final after = spansFromTextLayer(out.path, 0, dpi: 200);
    String solidOf(String s) => s.replaceAll(RegExp(r'\s'), '');
    final outText = after
        .map((s) => ((s['text'] as String?) ?? ''))
        .join()
        .replaceAll(RegExp(r'\s'), '');
    // 1) 不可翻译块（formula）原文保留 —— 旧实现整页删字会把这块弄丢
    expect(outText, contains(solidOf(raw[0].sourceText)),
        reason: 'formula 块（不翻译）的原文不能被删');
    // 2) 没译出来的块原文保留
    expect(outText, contains(solidOf(raw[1].sourceText)),
        reason: '没译出的块保留原文（不涂白不重画）');
    // 3) 已译块照常重画（挑 raw[2]；块切分随行内切段策略变化，不写死某一段文本）
    final translatedBlk = raw[2];
    expect(solidOf(translatedBlk.sourceText), isNotEmpty);
    expect(outText, contains(solidOf(translatedBlk.sourceText)),
        reason: '已译块应重画');
    expect(out.existsSync(), isTrue);
  });
}
