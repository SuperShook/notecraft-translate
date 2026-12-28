import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/ocr/translate/pdf_export.dart';
import 'package:flutter_ocr/pdf/pdfium_ffi.dart';
import 'package:flutter_ocr/pdf/ttf_subset.dart';

/// 双字体验证：英文字距应该变正常（不再是 checkpoi nt）。
void main() {
  group('splitFontRuns', () {
    test('中英混排按字体族切开', () {
      final runs = splitFontRuns('DNA 损伤 DNA', true);
      // ignore: avoid_print
      print('[runs] ' + runs.map((r) => (r.latin ? 'L' : 'C') + '|' + r.text + '|').join(' , '));
      // 空格是 ASCII，会切到下一个拉丁 run —— 与参考实现逐字判断一致。
      expect(runs.map((r) => r.latin).toList(), <bool>[true, false, true]);
      // 「损伤」后面的空格属 ASCII，与 DNA 合并成一个拉丁 run。
      expect(runs.map((r) => r.text).toList(), <String>['DNA ', '损伤', ' DNA']);
    });

    test('allowLatin=false 时整行一个 run', () {
      final runs = splitFontRuns('DNA 损伤', false);
      expect(runs.length, 1);
      expect(runs.first.latin, isFalse);
    });

    test('拉丁宽度用 Helvetica 表（i 比 m 窄得多）', () {
      final wi = FontRun('i', true).widthPt(10);
      final wm = FontRun('m', true).widthPt(10);
      expect(wi, closeTo(2.22, 0.01));
      expect(wm, closeTo(8.33, 0.01));
    });

    test('中文按全角 1em', () {
      expect(FontRun('损伤', false).widthPt(10), closeTo(20.0, 0.01));
    });
  });

  test('pdfium 写双字体英文（目视用）', () {
    final f = File(r'C:\Windows\Fonts\simhei.ttf');
    final src = File('../.tmp/abtest/mixed_page.pdf');
    if (!f.existsSync() || !src.existsSync()) { markTestSkipped('缺字体或样本'); return; }
    final engine = PdfiumFfi.instance;
    engine.initLibrary();
    const text = 'checkpoint monitors integrity of DNA 完整性';
    final sub = subsetTrueType(f.readAsBytesSync(), text.runes.toSet());
    expect(sub.ok, isTrue);
    final blocks = <TranslateBlock>[
      TranslateBlock(
        id: 'p0_b0',
        page: 0,
        kind: BlockKind.text,
        bboxPx: const <double>[200, 200, 1400, 250],
        bboxPt: const <double>[72, 72, 504, 90],
        sourceText: text,
        spanIds: const <String>['s0'],
        translatedText: text,
      ),
    ];
    final r = exportTranslatedPdf(
      engine: engine,
      srcPath: src.path,
      outPath: '../.tmp/abtest/kern2.pdf',
      blocks: blocks,
      fontBytes: sub.bytes!,
    );
    // ignore: avoid_print
    print('[kern2] ' + r.toString());
    expect(r.failed, 0);
  });
}
