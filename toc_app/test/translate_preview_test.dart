import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/page_render_plan.dart';
import 'package:flutter_ocr/ocr/translate/translate_queue.dart';
import 'package:flutter_ocr/ocr/translate/translated_page_view.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:toc_app/translate_preview.dart';

PageRenderPlan _plan() => buildRenderPlan(
      page: 0,
      blocks: <TranslateBlock>[
        TranslateBlock(
          id: 'b0',
          page: 0,
          kind: BlockKind.text,
          bboxPx: const <double>[0, 0, 1, 1],
          bboxPt: const <double>[10, 10, 80, 30],
          sourceText: 'hello',
          spanIds: const <String>[],
          fontSizePt: 12,
          translatedText: '译',
        ),
      ],
      colors: const <String, BlockColors>{
        'b0': BlockColors(backgroundRgb: 0xF0E8D8, textRgb: 0x202020),
      },
    );

Future<ui.Image> _solid(WidgetTester tester, int r, int g, int b) async {
  late ui.Image img;
  await tester.runAsync(() async {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawRect(
      const Rect.fromLTWH(0, 0, 100, 60),
      Paint()..color = Color.fromARGB(255, r, g, b),
    );
    img = await rec.endRecording().toImage(100, 60);
  });
  return img;
}

TranslatePreviewData _data(ui.Image img, int page) => TranslatePreviewData(
      baseImage: img,
      plan: _plan(),
      pageSize: const Size(100, 60),
      pageIndex: page,
    );

void main() {
  testWidgets('原文 / 译文 / 对照 三模式切换', (WidgetTester tester) async {
    final base = await _solid(tester, 0x33, 0x66, 0xCC);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TranslatePreview(
          initialData: _data(base, 0),
          pageCount: 1,
          loadPage: (int p) async => throw StateError('不该翻页'),
        ),
      ),
    ));

    // 默认对照：左原图 + 右译文
    expect(find.byType(RawImage), findsOneWidget);
    expect(find.byType(TranslatedPageView), findsOneWidget);

    await tester.tap(find.text('译文'));
    await tester.pumpAndSettle();
    expect(find.byType(RawImage), findsNothing);
    expect(find.byType(TranslatedPageView), findsOneWidget);

    await tester.tap(find.text('原文'));
    await tester.pumpAndSettle();
    expect(find.byType(RawImage), findsOneWidget);
    expect(find.byType(TranslatedPageView), findsNothing);

    await tester.tap(find.text('对照'));
    await tester.pumpAndSettle();
    expect(find.byType(RawImage), findsOneWidget);
    expect(find.byType(TranslatedPageView), findsOneWidget);
  });

  testWidgets('翻页按需加载并缓存；缩放走 InteractiveViewer', (
    WidgetTester tester,
  ) async {
    final img0 = await _solid(tester, 255, 255, 255);
    final img1 = await _solid(tester, 0, 0, 255);
    final calls = <int>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TranslatePreview(
          initialData: _data(img0, 0),
          pageCount: 2,
          loadPage: (int p) async {
            calls.add(p);
            return _data(img1, p);
          },
        ),
      ),
    ));

    expect(find.text('第 1 / 2 页'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(
      tester.widget<InteractiveViewer>(find.byType(InteractiveViewer)).maxScale,
      4.0,
    );

    await tester.tap(find.byKey(const Key('preview_next')));
    await tester.pumpAndSettle();
    expect(find.text('第 2 / 2 页'), findsOneWidget);
    expect(calls, <int>[1]);

    await tester.tap(find.byKey(const Key('preview_prev')));
    await tester.pumpAndSettle();
    expect(find.text('第 1 / 2 页'), findsOneWidget);
    expect(calls, <int>[1], reason: '回第 1 页走缓存，不再加载');

    await tester.tap(find.byKey(const Key('preview_next')));
    await tester.pumpAndSettle();
    expect(calls, <int>[1], reason: '第 2 页已缓存');

    // 第 1 页时「上一页」禁用
    await tester.tap(find.byKey(const Key('preview_prev')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<IconButton>(find.byKey(const Key('preview_prev'))).onPressed,
      isNull,
    );
  });

  testWidgets('TranslateLiveSource：底图只加载一次，onItem 只让该页 plan 失效', (tester) async {
    final img = await _solid(tester, 255, 255, 255);
    final b0 = TranslateBlock(
      id: 'b0',
      page: 0,
      kind: BlockKind.text,
      bboxPx: const <double>[0, 0, 1, 1],
      bboxPt: const <double>[10, 10, 80, 40],
      sourceText: 'hello',
      spanIds: const <String>[],
      fontSizePt: 12,
    );
    final b1 = TranslateBlock(
      id: 'b1',
      page: 1,
      kind: BlockKind.text,
      bboxPx: const <double>[0, 0, 1, 1],
      bboxPt: const <double>[10, 10, 80, 40],
      sourceText: 'world',
      spanIds: const <String>[],
      fontSizePt: 12,
    );
    final loads = <int>[];
    final source = TranslateLiveSource(
      blocks: <TranslateBlock>[b0, b1],
      pageCount: 2,
      loadBase: (int page) async {
        loads.add(page);
        return TranslatePageBase(
          baseImage: img,
          colors: const <String, BlockColors>{
            'b0': BlockColors(backgroundRgb: 0xFFFFFF, textRgb: 0x000000),
            'b1': BlockColors(backgroundRgb: 0xFFFFFF, textRgb: 0x000000),
          },
          pageSize: const Size(100, 60),
          pageIndex: page,
        );
      },
    );
    await source.ensureBase(0);
    await source.ensureBase(0);
    expect(loads, <int>[0], reason: '同一页底图只加载一次');
    expect(source.planOf(0)!.texts, isEmpty, reason: '未译块不画');

    final plan0 = source.planOf(0);
    final rev0 = source.revision;
    b1.translatedText = '甲';
    source.onItem(QueueItem(b1), 1, 2);
    expect(identical(source.planOf(0), plan0), isTrue,
        reason: '第 1 页完成不该换掉第 0 页 plan');
    expect(source.revision, rev0 + 1);

    b0.translatedText = '乙';
    source.onItem(QueueItem(b0), 2, 2);
    final plan0b = source.planOf(0)!;
    expect(identical(plan0b, plan0), isFalse);
    expect(plan0b.texts, isNotEmpty);
    expect(plan0b.texts.first.text, '乙');

    source.dispose();
  });

  testWidgets('TranslateLivePreview：逐块刷新、模式切换、悬停高亮', (tester) async {
    final img = await _solid(tester, 255, 255, 255);
    final block = TranslateBlock(
      id: 'b0',
      page: 0,
      kind: BlockKind.text,
      bboxPx: const <double>[0, 0, 1, 1],
      bboxPt: const <double>[10, 10, 80, 40],
      sourceText: 'hello',
      spanIds: const <String>[],
      fontSizePt: 12,
    );
    var loads = 0;
    final source = TranslateLiveSource(
      blocks: <TranslateBlock>[block],
      pageCount: 1,
      loadBase: (int page) async {
        loads += 1;
        return TranslatePageBase(
          baseImage: img,
          colors: const <String, BlockColors>{
            'b0': BlockColors(backgroundRgb: 0xFFFFFF, textRgb: 0x000000),
          },
          pageSize: const Size(100, 60),
          pageIndex: page,
        );
      },
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: TranslateLivePreview(source: source)),
    ));
    await tester.pumpAndSettle();
    expect(loads, 1);
    expect(
      tester.widget<TranslatedPageView>(find.byType(TranslatedPageView)).plan.texts,
      isEmpty,
    );

    var notified = 0;
    source.addListener(() {
      notified += 1;
    });
    block.translatedText = '你好';
    source.onItem(QueueItem(block), 1, 1);
    expect(notified, 1);
    expect(source.planOf(0)!.texts, isNotEmpty,
        reason: 'source 自己的 plan 应已更新');
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();
    final v = tester.widget<TranslatedPageView>(find.byType(TranslatedPageView));
    expect(v.plan.texts, isNotEmpty);
    expect(v.plan.texts.first.text, '你好');
    expect(loads, 1, reason: 'onItem 不重新加载底图');

    final center = tester.getCenter(find.byType(TranslatedPageView));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: center);
    await mouse.moveTo(center);
    await tester.pump();
    expect(
      tester.widget<TranslatedPageView>(find.byType(TranslatedPageView)).highlightRect,
      isNotNull,
      reason: '鼠标落在块框内应高亮',
    );
    await mouse.removePointer();

    await tester.tap(find.text('原文'));
    await tester.pumpAndSettle();
    expect(find.byType(RawImage), findsOneWidget);
    expect(find.byType(TranslatedPageView), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });
}
