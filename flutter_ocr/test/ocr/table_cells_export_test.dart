import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/layout_detect.dart';
import 'package:flutter_ocr/ocr/translate/pdf_export.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/pdf/pdfium_ffi.dart';
import 'package:flutter_ocr/pdf/text_spans.dart';

/// 表格单元格端到端（原生 PDF）：table 版面框 -> cells -> 翻译 -> 导出。
///
/// 用 mixed_page.pdf 第 0 页上的 "Kinase/Target/ATM/Chk2" 小表区域当表格框
/// （px = pt * 200 / 72；x 150..750、y 1050..1220 恰好罩住 2 行 2 列）。
void main() {
  final hasPdfium = (Platform.environment['PDFIUM_DLL'] ?? '').isNotEmpty;
  final pdf = File('../.tmp/abtest/mixed_page.pdf');
  final font = File(r'C:\Windows\Fonts\simhei.ttf');

  test('表格框 2×2 -> 4 个单元格 -> 翻译 -> 导出（线框不动、字换掉）', () async {
    if (!hasPdfium || !pdf.existsSync() || !font.existsSync()) {
      markTestSkipped('缺 pdfium / mixed_page.pdf / 字体');
      return;
    }
    PdfiumFfi.instance.initLibrary();
    final spans = spansFromTextLayer(pdf.path, 0, dpi: 200);
    expect(spans, isNotEmpty);

    final boxes = <LayoutBox>[
      LayoutBox(
        <double>[150, 1050, 750, 1220],
        0.95,
        kLayoutLabels.indexOf('table'),
      ),
    ];
    final blocks = blocksFromSpans(
      page: 0,
      spans: spans,
      layoutBoxes: boxes,
      dpi: 200,
    );
    final cells = <TranslateBlock>[
      for (final b in blocks)
        if (b.id.contains('_c')) b,
    ];
    expect(cells.length, 4, reason: '2 行 2 列应拆出 4 个单元格');
    final texts = cells.map((b) => b.sourceText).toSet();
    expect(texts, <String>{'Kinase', 'Target', 'ATM', 'Chk2'});
    // 其余块仍是正文（非表格）
    expect(
      blocks.where((b) => !b.id.contains('_c')).every((b) => b.kind == BlockKind.text),
      isTrue,
    );

    // 给 4 个单元格写译文（其余块不译、保留原文）
    const zh = <String, String>{
      'Kinase': '激酶',
      'Target': '靶点',
      'ATM': 'ATM',
      'Chk2': 'Chk2',
    };
    // 全部块都有译文（表格格用中文、其余照抄原文）——不留「保留块」，
    // 否则别的块的大框（mixed_page 有跨到表区的怪块）会让保留优先挡住删字。
    final translated = <TranslateBlock>[
      for (final b in blocks)
        TranslateBlock(
          id: b.id,
          page: b.page,
          kind: b.kind,
          bboxPx: b.bboxPx,
          bboxPt: b.bboxPt,
          sourceText: b.sourceText,
          spanIds: b.spanIds,
          fontSizePt: b.fontSizePt,
          translatedText: zh[b.sourceText] ?? b.sourceText,
        ),
    ];

    final out = File('../.tmp/abtest/table_cells_out.pdf');
    if (out.existsSync()) out.deleteSync();
    final exp = exportTranslatedPdf(
      engine: PdfiumFfi.instance,
      srcPath: pdf.path,
      outPath: out.path,
      blocks: translated,
      fontBytes: font.readAsBytesSync(),
      dpi: 200,
    );
    expect(exp.failed, 0);
    expect(exp.whiteouts, greaterThanOrEqualTo(4), reason: '每个单元格一块涂白');
    expect(out.existsSync(), isTrue);

    final outSpans = spansFromTextLayer(out.path, 0, dpi: 200);
    final all = outSpans.map((s) => ((s['text'] ?? '') as String)).join('|');
    expect(all, contains('激酶'), reason: '单元格译文应写入输出 PDF');
    expect(all, contains('靶点'));
    // 原表里的 'Kinase' 字元素在单元格框内 -> 应被删掉/盖掉（文本层不再有）
    expect(all.contains('Kinase'), isFalse);
  });
}
