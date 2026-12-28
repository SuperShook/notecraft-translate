import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/pdf_native_pages.dart';
import 'package:pdfrx/pdfrx.dart';

Uint8List _buildPdf(List<List<String>> pages) {
  final List<String> objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  final List<String> kids = <String>[];
  for (var p = 0; p < pages.length; p++) {
    final int pageObj = objects.length + 1;
    final int contentObj = pageObj + 1;
    final StringBuffer stream = StringBuffer();
    for (final String line in pages[p]) {
      stream.write(line);
      stream.write('\n');
    }
    objects.add(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] '
              '/Resources << /Font << /F1 3 0 R >> >> /Contents ' +
          contentObj.toString() +
          ' 0 R >>',
    );
    objects.add(
      '<< /Length ' +
          stream.length.toString() +
          ' >>\nstream\n' +
          stream.toString() +
          '\nendstream',
    );
    kids.add(pageObj.toString() + ' 0 R');
  }
  objects[1] =
      '<< /Type /Pages /Kids [' +
      kids.join(' ') +
      '] /Count ' +
      pages.length.toString() +
      ' >>';
  final StringBuffer pdf = StringBuffer('%PDF-1.4\n');
  final List<int> offsets = <int>[0];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(pdf.length);
    pdf.write((i + 1).toString() + ' 0 obj\n' + objects[i] + '\nendobj\n');
  }
  final int xref = pdf.length;
  pdf.write('xref\n0 ' + offsets.length.toString() + '\n');
  pdf.write('0000000000 65535 f \n');
  for (final int off in offsets.skip(1)) {
    pdf.write(off.toString().padLeft(10, '0') + ' 00000 n \n');
  }
  pdf.write(
    'trailer\n<< /Size ' +
        offsets.length.toString() +
        ' /Root 1 0 R >>\nstartxref\n' +
        xref.toString() +
        '\n%%EOF\n',
  );
  return Uint8List.fromList(pdf.toString().codeUnits);
}

Uint8List _targetPdf() {
  return _buildPdf(<List<String>>[
    <String>['BT /F1 12 Tf 1 0 0 1 50 720 Tm (ORIGINAL PAGE ONE) Tj ET'],
    <String>['BT /F1 12 Tf 1 0 0 1 50 720 Tm (ORIGINAL PAGE TWO) Tj ET'],
  ]);
}

Uint8List _twoColumnPdf() {
  return _buildPdf(<List<String>>[
    <String>[
      'BT',
      '/F1 12 Tf',
      '1 0 0 1 50 720 Tm (LEFTTOP alpha beta gamma) Tj',
      '1 0 0 1 50 704 Tm (LEFTBOTTOM delta epsilon) Tj',
      '1 0 0 1 330 720 Tm (RIGHTTOP zeta eta) Tj',
      '1 0 0 1 330 704 Tm (RIGHTBOTTOM theta iota) Tj',
      'ET',
    ],
  ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;

  test('replacePdfPagesInPlace 只换目标页：页数/相邻页对象/原页号/内容流序不变', () async {
    await pdfrxInitialize();
    final PdfDocument target = await PdfDocument.openData(
      _targetPdf(),
      sourceName:
          'native-target-unit-' +
          DateTime.now().microsecondsSinceEpoch.toString(),
      useProgressiveLoading: false,
    );
    final PdfPage? page1Before = target.pages[1];
    final PdfPage? page0Before = target.pages[0];
    final List<PdfDocument> kept = await replacePdfPagesInPlace(
      target,
      <int, Uint8List>{0: _twoColumnPdf()},
      sourcePrefix: 'unit',
    );
    try {
      expect(target.pages.length, 2, reason: '页数不变');
      expect(
        identical(target.pages[1], page1Before),
        isTrue,
        reason: '未替换页保持原对象',
      );
      expect(
        identical(target.pages[0], page0Before),
        isFalse,
        reason: '被替换页是新页对象',
      );
      expect(target.pages[0].pageNumber, 1, reason: '替换后页号必须仍是原槽位');
      expect(kept.length, 1, reason: '被替换页的页源文档必须保活返回');
      final PdfPageText pageText = await target.pages[0].loadStructuredText();
      expect(pageText.pageNumber, 1);
      final String full = pageText.fullText;
      final int a1 = full.indexOf('LEFTTOP');
      final int a2 = full.indexOf('LEFTBOTTOM');
      final int b1 = full.indexOf('RIGHTTOP');
      expect(a1, greaterThanOrEqualTo(0));
      expect(a2, greaterThan(a1));
      expect(b1, greaterThan(a2), reason: '原生文字层顺序必须按 PDF 内容流（先左栏后右栏）');
    } finally {
      for (final PdfDocument d in kept) {
        d.dispose();
      }
      target.dispose();
    }
  });

  testWidgets('PdfViewer 原位换页后原生选区按内容流顺序且手柄出现', (tester) async {
    await tester.runAsync(() => pdfrxFlutterInitialize());
    final PdfDocument target = (await tester.runAsync(
      () => PdfDocument.openData(
        _targetPdf(),
        sourceName:
            'native-target-widget-' +
            DateTime.now().microsecondsSinceEpoch.toString(),
        useProgressiveLoading: false,
      ),
    ))!;
    final PdfViewerController controller = PdfViewerController();
    var ready = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 400,
              height: 500,
              child: PdfViewer(
                PdfDocumentRefDirect(target, autoDispose: false),
                controller: controller,
                params: PdfViewerParams(
                  onViewerReady: (_, _) => ready = true,
                  textSelectionParams: PdfTextSelectionParams(
                    enableSelectionHandles: true,
                    showContextMenuAutomatically: false,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 100 && !ready; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    expect(ready, isTrue, reason: 'viewer 要就绪才能换页');
    // 先把旧页文字缓存读热（模拟用户之前选过/看过原文占位页）。
    var warmed = false;
    final Future<void> oldSel = controller.textSelectionDelegate
        .selectAllText()
        .then((_) => warmed = true);
    for (var i = 0; i < 100 && !warmed; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.runAsync(() => oldSel);
    final String oldText =
        (await tester.runAsync(
          () => controller.textSelectionDelegate.getSelectedText(),
        )) ??
        '';
    expect(oldText, contains('ORIGINAL PAGE ONE'));
    await tester.runAsync(
      () => controller.textSelectionDelegate.clearTextSelection(),
    );
    await tester.pump();

    // 原位换页：不换 viewer / 不重开文档。
    late List<PdfDocument> kept;
    await tester.runAsync(() async {
      kept = await replacePdfPagesInPlace(target, <int, Uint8List>{
        0: _twoColumnPdf(),
      }, sourcePrefix: 'widget');
    });
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }

    final PdfPageText pageText = (await tester.runAsync(
      () => target.pages[0].loadStructuredText(),
    ))!;
    final String full = pageText.fullText;
    final int a1 = full.indexOf('LEFTTOP');
    final int a2 = full.indexOf('LEFTBOTTOM');
    final int b1 = full.indexOf('RIGHTTOP');
    expect(a1, greaterThanOrEqualTo(0));
    expect(a2, greaterThan(a1));
    expect(b1, greaterThan(a2), reason: '换页后文字层按内容流顺序');
    final int end = full.indexOf('RIGHTTOP') - 1;
    await tester.runAsync(
      () => controller.textSelectionDelegate.setTextSelectionPointRange(
        PdfTextSelectionRange.fromPoints(
          PdfTextSelectionPoint(pageText, a1),
          PdfTextSelectionPoint(pageText, end),
        ),
      ),
    );
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    final String selected =
        (await tester.runAsync(
          () => controller.textSelectionDelegate.getSelectedText(),
        )) ??
        '';
    expect(selected, contains('LEFTTOP'));
    expect(selected, contains('LEFTBOTTOM'));
    expect(
      selected,
      isNot(contains('RIGHTTOP')),
      reason: '从左上拖到左下不得夹入右栏（透明选择层曾按屏幕行序夹入）',
    );
    expect(
      find.byKey(const Key('pdfrxAnchorBPositioned')),
      findsWidgets,
      reason: '真实 PDF 选区必须带原生手柄',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    for (final PdfDocument d in kept) {
      d.dispose();
    }
    target.dispose();
  });
}
