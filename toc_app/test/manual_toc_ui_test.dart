// 「手动指定目录页 + 页码差值」：产品的唯一书签路径接线契约。
//
// 三个必须成立的界面行为：
//   1. 选完页号 -> chip 如实显示「目录页：p3, p4（手动）」，并且真的带进书签参数；
//   2. 标明「这本书没有目录」-> 书签阶段停用，但 OCR 通道仍然可走；
//   3. ✕ 清除 -> 参数里不再有 override；界面上没有「自动找目录页」这种东西。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_ocr/toc/manual_toc.dart';
import 'package:flutter_ocr/toc/toc_add.dart';
import 'package:flutter_ocr/toc/toc_full_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toc_app/manual_toc_dialog.dart';
import 'package:toc_app/pdf_thumb.dart';
import 'package:toc_app/toc_page.dart';

Future<PdfThumbData> _fakeThumb(String path, int pageIndex, double dpi) async =>
    PdfThumbData(width: 8, height: 12, rgb: Uint8List(8 * 12 * 3));

QuickBookmarkResult _fakeQuick(String out) => QuickBookmarkResult(
  outputPath: out,
  pageCount: 12,
  pagesScanned: 2,
  pagesOcr: 2,
  scanQuality: QuickScanQuality.balanced,
  scanDpi: 100,
  tocPages: const <int>[3, 4],
  entryCount: 10,
  entriesWithPage: 10,
  bookmarksWritten: 9,
  linksWritten: 9,
  linksSkippedAsDuplicate: 0,
  pageMapConfidence: PageMapConfidence.singlePageOffset,
  offset: 12,
  offsetEvidence: '按你填的差值 12 换算（纯加法，不做任何推算）',
  offsetCorroboratedPages: 0,
  textLayerExisted: false,
  elapsedMs: 1200,
  stageMs: const <String, int>{'ocr': 1000},
  warnings: const <String>[],
  textLayerCharsSampled: const <int>[0],
);

FullPipelineResult _fakeFull(String out) => FullPipelineResult(
  outputPath: out,
  pagesOcr: 10,
  pagesStamped: 10,
  bookmarksWritten: 0,
  linksWritten: 0,
  linksSkippedAsDuplicate: 0,
  elapsedMs: 1000,
  warnings: const <String>[],
  pageCount: 12,
  pagesWithTextLayer: 0,
  spansSource: 'ocr',
  tocPages: const <int>[],
  entryCount: 0,
  stageMs: const <String, int>{'ocr': 1000},
  selfBookmarkAdded: false,
  textLayerCharsSampled: const <int>[0],
);

bool _isDisabled(WidgetTester tester, String label) {
  final ButtonStyleButton button = tester.widget<ButtonStyleButton>(
    find
        .ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate((Widget w) => w is ButtonStyleButton),
        )
        .first,
  );
  return button.onPressed == null;
}

void main() {
  late Directory tmp;
  late File pdf;
  late String out;
  QuickBookmarkOptions? usedQuick;
  FullPipelineOptions? usedFull;
  ManualTocJob? usedManualToc;

  setUp(() {
    usedQuick = null;
    usedFull = null;
    usedManualToc = null;
    tmp = Directory.systemTemp.createTempSync('toc_manual_ui');
    pdf = File('${tmp.path}${Platform.pathSeparator}book.pdf')
      ..writeAsBytesSync(const <int>[37, 80, 68, 70]);
    out = '${tmp.path}${Platform.pathSeparator}book_out.pdf';
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> pumpApp(WidgetTester tester) async {
    // 1100x820 的「控件全部可见」由 controls_fit_test 保证；这里放大视口，
    // 免得结果列在高只有 820 时溢出。
    tester.view.physicalSize = const Size(1500, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: TocPage(
          initialPdfPath: pdf.path,
          initialOutputPath: out,
          pageCountFn: (String path) async => 60,
          thumbRender: _fakeThumb,
          previewFn: (String path, TocAddOptions options) async =>
              throw StateError('这个测试不跑真 preview'),
          quickPipelineFn:
              ({
                required String inputPath,
                required String outputPath,
                QuickBookmarkOptions options = const QuickBookmarkOptions(),
                void Function(String status)? onProgress,
              }) async {
                usedQuick = options;
                return _fakeQuick(outputPath);
              },
          manualTocFn: (ManualTocJob job) async {
            usedManualToc = job;
            File(job.outputPath).writeAsBytesSync(const <int>[37, 80, 68, 70]);
            return const ManualTocRunSummary(
              bookmarksWritten: 3,
              linksWritten: 0,
            );
          },
          pipelineFn:
              ({
                required String inputPath,
                required String outputPath,
                required FullPipelineOptions options,
                void Function(String status)? onProgress,
              }) async {
                usedFull = options;
                return _fakeFull(outputPath);
              },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openPicker(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('toc-manual-pick')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  // 目录页选择器里缩略图一直在自我刷新（每帧都有 scheduled frame），
  // 所以这里不能 pumpAndSettle：按固定时长推帧，等它退场动画走完即可。
  Future<void> settleDialog(WidgetTester tester) async {
    await tester.pump();
    for (int i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  // 产品只剩一条路：主按钮「选目录页并加书签」= 先点目录页，再跑快通道。
  Future<void> runManualFlow(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('toc-manual-flow')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    // 重新弹出的选择器里已经预填了上次的选择，直接确定。
    await tester.tap(find.byKey(const ValueKey<String>('toc-pick-ok')));
    await settleDialog(tester);
    await tester.pump(const Duration(milliseconds: 30));
  }


  testWidgets('手动录入目录 A：差异字段都进了独立通道，不碰快通道', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('toc-manual-entry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('手动录入目录'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('manual-toc-paste')),
      '第1章 游戏制作概述 … 1\n1.1 什么是游戏 … 2\n第2章 策划 … 12',
    );
    await tester.enterText(find.byKey(const Key('manual-toc-delta')), '27');
    await tester.pump();
    await tester.tap(find.byKey(const Key('manual-toc-a')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(Dialog), findsNothing);

    expect(usedManualToc, isNotNull);
    expect(usedQuick, isNull);
    final ManualTocJob job = usedManualToc!;
    expect(job.mode, ManualTocMode.bookmarksOnly);
    expect(job.tocPages, isEmpty);
    expect(job.lines.length, 3);
    expect(job.lines[0].title, '第1章 游戏制作概述');
    expect(job.lines[0].level, 1);
    expect(job.lines[1].level, 2);
    expect(job.lines[0].printPage, 1);
    expect(job.lines[0].pdfPage, 28);
    expect(job.lines[1].pdfPage, 29);
    expect(job.lines[2].pdfPage, 39);
    expect(job.outputPath, out);
    expect(job.onProgress, isNotNull);
    expect(job.shouldCancel, isNotNull);
  });

  testWidgets('手动录入目录 B：目录页与全书 OCR 叠加都带进结果', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('toc-manual-entry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(
      find.byKey(const Key('manual-toc-paste')),
      '第1章 游戏制作概述 … 1\n1.1 什么是游戏 … 2',
    );
    await tester.enterText(find.byKey(const Key('manual-toc-delta')), '27');
    await tester.enterText(find.byKey(const Key('manual-toc-pages')), '3-4');
    await tester.tap(find.byKey(const Key('manual-toc-then-ocr')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('manual-toc-b')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(Dialog), findsNothing);

    expect(usedManualToc, isNotNull);
    expect(usedManualToc!.mode, ManualTocMode.ocrReinforce);
    expect(usedManualToc!.tocPages, <int>[3, 4]);
    expect(usedManualToc!.lines[0].pdfPage, 28);
    expect(usedManualToc!.lines[1].pdfPage, 29);
    expect(usedFull, isNotNull);
    expect(usedFull!.skipBookmarkStage, isTrue);
  });

  testWidgets('手动录入目录对话框：PDF 页可逐行手改并盖过差值', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('toc-manual-entry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(
      find.byKey(const Key('manual-toc-paste')),
      '第1章 游戏制作概述 … 1\n第2章 策划 … 12',
    );
    await tester.enterText(find.byKey(const Key('manual-toc-delta')), '27');
    await tester.pump();
    expect(find.byType(TextFormField).at(2), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(2), '9');
    await tester.enterText(find.byKey(const Key('manual-toc-delta')), '30');
    await tester.pump();
    await tester.tap(find.byKey(const Key('manual-toc-a')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(usedManualToc, isNotNull);
    expect(usedManualToc!.lines[0].pdfPage, 9);
    expect(usedManualToc!.lines[1].pdfPage, 42);
  });

  testWidgets('选目录页 + 差值：chip 显示页号，参数真的进了书签通道', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    expect(find.byKey(const Key('toc-manual-chip')), findsNothing);
    // 界面上不再有「自动找目录页」入口。
    expect(find.text('自动找目录页'), findsNothing);

    await openPicker(tester);
    await tester.enterText(find.byKey(const ValueKey<String>('toc-pick-field')), '3, 4');
    await tester.enterText(find.byKey(const ValueKey<String>('toc-pick-delta')), '12');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('toc-pick-ok')));
    await settleDialog(tester);

    expect(find.text('目录页：p3, p4（手动）'), findsOneWidget);

    await runManualFlow(tester);
    expect(usedQuick, isNotNull);
    expect(usedQuick!.tocPageOverride, <int>[3, 4]);
    expect(usedQuick!.pageOffsetDelta, 12);
    expect(usedQuick!.bookHasNoToc, isFalse);
  });

  testWidgets('两套页码差值：逗号分隔原样带进书签通道', (WidgetTester tester) async {
    await pumpApp(tester);
    await openPicker(tester);
    await tester.enterText(
      find.byKey(const ValueKey<String>('toc-pick-field')),
      '3, 4',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('toc-pick-delta')),
      '27, -12',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('toc-pick-ok')));
    await settleDialog(tester);

    // 重新弹窗回填的必须是原始文本，不能被 int.tryParse 抹成单值。
    await runManualFlow(tester);
    expect(usedQuick, isNotNull);
    expect(usedQuick!.pageOffsetDelta, isNull);
    expect(usedQuick!.pageOffsetDeltas, <int>[27, -12]);
    expect(usedQuick!.tocPageOverride, <int>[3, 4]);
  });

  testWidgets('标明没有目录：书签阶段停用，仅 OCR 仍可用', (WidgetTester tester) async {
    await pumpApp(tester);
    await openPicker(tester);
    await tester.tap(find.byKey(const ValueKey<String>('toc-pick-no-toc')));
    await settleDialog(tester);

    expect(find.text('已标明：这本书没有目录'), findsOneWidget);
    expect(
      find.text('你已标明这本书没有目录：书签阶段停用，仍可「仅 OCR」补文字层。'),
      findsOneWidget,
    );
    expect(_isDisabled(tester, '仅加书签'), isTrue);
    expect(_isDisabled(tester, '写入书签'), isTrue);
    expect(_isDisabled(tester, '仅 OCR'), isFalse);

    await tester.tap(find.text('仅 OCR'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(usedFull, isNotNull);
    // 「仅 OCR」这条通道只写文字层，不碰书签。
    expect(usedFull!.skipBookmarkStage, isTrue);
  });

  testWidgets('✕ 清除：参数不再带 override，主按钮回到「选目录页并加书签」', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openPicker(tester);
    await tester.enterText(find.byKey(const ValueKey<String>('toc-pick-field')), '3, 4');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('toc-pick-ok')));
    await settleDialog(tester);
    expect(find.byKey(const Key('toc-manual-chip')), findsOneWidget);

    await tester.tap(find.byKey(const Key('toc-manual-clear')));
    await settleDialog(tester);

    expect(find.byKey(const Key('toc-manual-chip')), findsNothing);
    expect(find.text('目录页：p3, p4（手动）'), findsNothing);
    expect(find.text('选目录页并加书签'), findsOneWidget);
  });
}
