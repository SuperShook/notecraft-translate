// 「只 OCR 不加书签」：选项要真的把 skipBookmarkStage 传下去，且输出单独命名，
// 不能和「完整处理」的成品撞名（否则会把已做好的书签覆盖掉）。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_ocr/toc/toc_add.dart';
import 'package:flutter_ocr/toc/toc_full_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toc_app/toc_page.dart';

void main() {
  testWidgets('只 OCR 不加书签：skipBookmarkStage=true，输出名 _ocr_textlayer.pdf', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final Directory tmp = Directory.systemTemp.createTempSync('toc_ocr_only');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final String sep = Platform.pathSeparator;
    final File pdf = File('${tmp.path}${sep}scan.pdf')
      ..writeAsBytesSync(const <int>[37, 80, 68, 70]);
    final String out = '${tmp.path}${sep}scan_bookmarked.pdf';

    String? usedOut;
    FullPipelineOptions? usedOptions;
    Future<FullPipelineResult> fakePipeline({
      required String inputPath,
      required String outputPath,
      required FullPipelineOptions options,
      void Function(String status)? onProgress,
    }) async {
      usedOut = outputPath;
      usedOptions = options;
      onProgress?.call('阶段 1/3 · OCR：共 1 页 …');
      return FullPipelineResult(
        outputPath: outputPath,
        pagesOcr: 1,
        pagesStamped: 1,
        bookmarksWritten: 0,
        linksWritten: 0,
        linksSkippedAsDuplicate: 0,
        elapsedMs: 1200,
        warnings: const <String>[],
        pageCount: 1,
        pagesWithTextLayer: 0,
        spansSource: 'ocr',
        tocPages: const <int>[],
        entryCount: 0,
        stageMs: const <String, int>{'ocr': 1000, 'inject': 100, 'bookmarks': 0},
        selfBookmarkAdded: false,
        textLayerCharsSampled: const <int>[10],
      );
    }

    await tester.pumpWidget(
      MaterialApp(
        home: TocPage(
          initialPdfPath: pdf.path,
          initialOutputPath: out,
          pipelineFn: fakePipeline,
          previewFn: (String p, TocAddOptions o) async =>
              throw StateError('不该走 preview'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('仅 OCR'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(usedOptions, isNotNull, reason: '按钮必须真的开跑流水线');
    expect(usedOptions!.skipBookmarkStage, isTrue);
    expect(usedOut, '${tmp.path}${sep}scan_ocr_textlayer.pdf');
    expect(File(out).existsSync(), isFalse, reason: '不能写到「完整处理」的成品名上');
  });
}
