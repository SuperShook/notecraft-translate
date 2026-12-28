import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/page_render_plan.dart';
import 'package:flutter_ocr/ocr/translate/translate_queue.dart';
import 'package:flutter_ocr/ocr/translate/translated_page_view.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:toc_app/translate_job.dart';
import 'package:toc_app/translate_page.dart';
import 'package:toc_app/translate_preview.dart';

Uint8List _fakeFont() => Uint8List.fromList(<int>[0, 1, 2, 3]);

/// 测试窗口放大到 1100×900（默认 800×600 时“开始”按钮在折线外点不到）。
Future<void> _pumpPage(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(1100, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: home));
}

void main() {
  group('页码范围解析', () {
    test('空 = 全部；单页与区间；非法抛', () {
      expect(parsePageSpec(''), isNull);
      expect(parsePageSpec('  '), isNull);
      expect(parsePageSpec('1-3,5'), <int>{0, 1, 2, 4});
      expect(parsePageSpec('2'), <int>{1});
      expect(() => parsePageSpec('0'), throwsFormatException);
      expect(() => parsePageSpec('5-3'), throwsFormatException);
      expect(() => parsePageSpec('a'), throwsFormatException);
    });
  });

  group('TranslatePage 五步流程', () {
    testWidgets('初始：五步都在、全是等待、有开始按钮', (WidgetTester tester) async {
      await _pumpPage(tester, TranslatePage(
          initialPdfPath: 'x.pdf',
          fontLoader: _fakeFont,
      job: (TranslateJobRequest req,
                  {TranslateStepCallback? onStep,
                  TranslateProgressCallback? onProgress,
                  void Function(List<TranslateBlock>, Set<int>)? onCollected,
                  bool Function()? shouldCancel}) async =>
              TranslateJobOutcome(outPath: req.outPath),
        ));
      for (final s in <String>['文档准备', 'OCR 识别', '文本翻译', '版面重建', '完成']) {
        expect(find.text(s), findsOneWidget, reason: s);
      }
      expect(find.text('等待'), findsNWidgets(5));
      expect(find.byKey(const Key('translate_start')), findsOneWidget);
      expect(find.byKey(const Key('translate_open')), findsNothing);
    });

    testWidgets('开始 -> 五步全完成 -> 显示打开按钮与输出路径', (WidgetTester tester) async {
      TranslateJobRequest? lastReq;
      Future<TranslateJobOutcome> job(
        TranslateJobRequest req, {
        TranslateStepCallback? onStep,
        TranslateProgressCallback? onProgress,
        void Function(List<TranslateBlock>, Set<int>)? onCollected,
        bool Function()? shouldCancel,
      }) async {
        lastReq = req;
        onStep?.call(TranslateStep.prepare, StepStatus.running);
        onStep?.call(TranslateStep.prepare, StepStatus.done, '共 1 页');
        onStep?.call(TranslateStep.ocr, StepStatus.running);
        onStep?.call(TranslateStep.ocr, StepStatus.done, 'OCR 0 页 / 文字层 1 页');
        onStep?.call(TranslateStep.translate, StepStatus.running);
        final item = QueueItem(TranslateBlock(
          id: 'b0',
          page: 0,
          kind: BlockKind.text,
          bboxPx: const <double>[0, 0, 1, 1],
          sourceText: 'hi',
          spanIds: const <String>[],
        ));
        onProgress?.call(item, 1, 2);
        onProgress?.call(item, 2, 2);
        onStep?.call(TranslateStep.translate, StepStatus.done);
        onStep?.call(TranslateStep.rebuild, StepStatus.running);
        onStep?.call(TranslateStep.rebuild, StepStatus.done);
        onStep?.call(TranslateStep.done, StepStatus.done);
        return TranslateJobOutcome(
          outPath: req.outPath,
          ok: true,
          pages: 1,
          blocks: 2,
          translated: 2,
        );
      }

      await _pumpPage(tester, TranslatePage(
          initialPdfPath: 'x.pdf',
          initialEndpoint: 'https://api.example/v1/chat/completions',
          initialApiKey: 'k',
          initialModel: 'm',
          fontLoader: _fakeFont,
          job: job,
        ));
      await tester.enterText(find.byKey(const Key('translate_pages')), '1-2');
      await tester.ensureVisible(find.byKey(const Key('translate_start')));
      await tester.tap(find.byKey(const Key('translate_start')));
      await tester.pumpAndSettle();

      expect(lastReq, isNotNull);
      expect(lastReq!.pageSpec, '1-2');
      expect(lastReq!.endpoint, 'https://api.example/v1/chat/completions');
      expect(lastReq!.sourceLang, 'en');
      expect(lastReq!.targetLang, 'zh');
      expect(lastReq!.outPath, endsWith('.zh.pdf'));
      expect(find.text('已完成'), findsNWidgets(5));
      expect(find.text('完成：2 块 / 成功 2 块'), findsOneWidget);
      expect(find.byKey(const Key('translate_open')), findsOneWidget);
      expect(find.textContaining('输出：'), findsOneWidget);
    });

    testWidgets('点取消 -> 任务看到 shouldCancel -> 界面显示已取消', (WidgetTester tester) async {
      Future<TranslateJobOutcome> job(
        TranslateJobRequest req, {
        TranslateStepCallback? onStep,
        TranslateProgressCallback? onProgress,
        void Function(List<TranslateBlock>, Set<int>)? onCollected,
        bool Function()? shouldCancel,
      }) async {
        onStep?.call(TranslateStep.prepare, StepStatus.running);
        onStep?.call(TranslateStep.prepare, StepStatus.done);
        onStep?.call(TranslateStep.ocr, StepStatus.running);
        while (!(shouldCancel?.call() ?? false)) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        return TranslateJobOutcome(outPath: req.outPath, cancelled: true);
      }

      await _pumpPage(tester, TranslatePage(
          initialPdfPath: 'x.pdf',
          initialEndpoint: 'e',
          initialApiKey: 'k',
          initialModel: 'm',
          fontLoader: _fakeFont,
          job: job,
        ));
      await tester.ensureVisible(find.byKey(const Key('translate_start')));
      await tester.tap(find.byKey(const Key('translate_start')));
      await tester.pump();
      expect(find.byKey(const Key('translate_cancel')), findsOneWidget);
      await tester.tap(find.byKey(const Key('translate_cancel')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('已取消（未导出）。'), findsOneWidget);
      expect(find.byKey(const Key('translate_open')), findsNothing);
    });

    testWidgets('完成后加载预览：显示译文预览卡（原文/译文/对照）', (
      WidgetTester tester,
    ) async {
      late ui.Image base;
      await tester.runAsync(() async {
        final rec = ui.PictureRecorder();
        final c = Canvas(rec);
        c.drawRect(
          const Rect.fromLTWH(0, 0, 40, 30),
          Paint()..color = const Color(0xFFFFFFFF),
        );
        base = await rec.endRecording().toImage(40, 30);
      });
      final data = TranslatePreviewData(
        baseImage: base,
        plan: PageRenderPlan(
          page: 0,
          whiteouts: const <WhiteoutRect>[],
          texts: const <TextPlacement>[],
          skipped: const <String>[],
        ),
        pageSize: const Size(40, 30),
        pageIndex: 0,
      );
      var loaderCalls = 0;
      Future<TranslateJobOutcome> job(
        TranslateJobRequest req, {
        TranslateStepCallback? onStep,
        TranslateProgressCallback? onProgress,
        void Function(List<TranslateBlock>, Set<int>)? onCollected,
        bool Function()? shouldCancel,
      }) async {
        onStep?.call(TranslateStep.done, StepStatus.done);
        return TranslateJobOutcome(
          outPath: req.outPath,
          ok: true,
          pages: 1,
          blocks: 1,
          translated: 1,
          qaNote: 'QA 通过',
          doneBlocks: <TranslateBlock>[
            TranslateBlock(
              id: 'p0_b0',
              page: 0,
              kind: BlockKind.text,
              bboxPx: const <double>[0, 0, 10, 10],
              bboxPt: const <double>[0, 0, 10, 10],
              sourceText: 'hi',
              spanIds: const <String>[],
              translatedText: '嗨',
            ),
          ],
        );
      }

      await _pumpPage(
        tester,
        TranslatePage(
          initialPdfPath: 'x.pdf',
          initialEndpoint: 'e',
          initialApiKey: 'k',
          initialModel: 'm',
          fontLoader: _fakeFont,
          job: job,
          previewLoader: (String pdf, int page, List<TranslateBlock> blocks, double dpi) async {
            loaderCalls += 1;
            expect(page, 0);
            expect(dpi, 200.0);
            return data;
          },
        ),
      );
      await tester.ensureVisible(find.byKey(const Key('translate_start')));
      await tester.tap(find.byKey(const Key('translate_start')));
      await tester.pumpAndSettle();

      expect(loaderCalls, 1);
      expect(find.byType(TranslatePreview), findsOneWidget);
      expect(find.text('5 · 译文预览（原文 / 译文 / 对照）'), findsOneWidget);
      expect(find.text('完成：1 块 / 成功 1 块；QA 通过'), findsOneWidget);
    });

    testWidgets('翻译中 onCollected/onProgress 驱动实时预览逐块刷新', (
      WidgetTester tester,
    ) async {
      late ui.Image base;
      await tester.runAsync(() async {
        final rec = ui.PictureRecorder();
        final c = Canvas(rec);
        c.drawRect(
          const Rect.fromLTWH(0, 0, 100, 60),
          Paint()..color = const Color(0xFFFFFFFF),
        );
        base = await rec.endRecording().toImage(100, 60);
      });
      final block = TranslateBlock(
        id: 'b0',
        page: 0,
        kind: BlockKind.text,
        bboxPx: const <double>[0, 0, 1, 1],
        bboxPt: const <double>[10, 10, 80, 40],
        sourceText: 'hi',
        spanIds: const <String>[],
        fontSizePt: 12,
      );
      final gate = Completer<void>();
      Future<TranslateJobOutcome> job(
        TranslateJobRequest req, {
        TranslateStepCallback? onStep,
        TranslateProgressCallback? onProgress,
        void Function(List<TranslateBlock>, Set<int>)? onCollected,
        bool Function()? shouldCancel,
      }) async {
        onStep?.call(TranslateStep.prepare, StepStatus.done);
        onStep?.call(TranslateStep.ocr, StepStatus.done);
        onStep?.call(TranslateStep.translate, StepStatus.running);
        onCollected?.call(<TranslateBlock>[block], <int>{});
        block.translatedText = '你好';
        onProgress?.call(QueueItem(block), 1, 1);
        await gate.future;
        return TranslateJobOutcome(outPath: req.outPath, cancelled: true);
      }

      await _pumpPage(
        tester,
        TranslatePage(
          initialPdfPath: 'x.pdf',
          initialEndpoint: 'e',
          initialApiKey: 'k',
          initialModel: 'm',
          fontLoader: _fakeFont,
          job: job,
          liveBaseLoader: (int page) async => TranslatePageBase(
            baseImage: base,
            colors: const <String, BlockColors>{
              'b0': BlockColors(backgroundRgb: 0xFFFFFF, textRgb: 0x000000),
            },
            pageSize: const Size(100, 60),
            pageIndex: page,
          ),
        ),
      );
      await tester.ensureVisible(find.byKey(const Key('translate_start')));
      await tester.tap(find.byKey(const Key('translate_start')));
      await tester.pump();
      await tester.pump();

      expect(find.text('实时译文（逐块刷新）'), findsOneWidget);
      expect(find.byType(TranslateLivePreview), findsOneWidget);
      final view = tester.widget<TranslatedPageView>(
        find.byType(TranslatedPageView),
      );
      expect(view.plan.texts, isNotEmpty);
      expect(view.plan.texts.first.text, '你好');

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('实时译文（逐块刷新）'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
