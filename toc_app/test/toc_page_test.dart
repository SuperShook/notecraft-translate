// 界面行为测试：用假的 preview 结果跑界面，证明「询问 -> 取消 -> 禁止写入」与
// 「摘要/条目渲染」不是靠肉眼判断的。真书（465 页）那条链路由发布版 exe +
// TOC_APP_LOG 日志覆盖，不在单测里跑。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_ocr/toc/toc_add.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toc_app/toc_page.dart';

TocAddPreview _preview({String? pendingQuestion}) {
  const List<TocPreviewItem> items = <TocPreviewItem>[
    TocPreviewItem(title: '第一章 总则', level: 1, pageIndex: 4),
    TocPreviewItem(title: '1.1 适用范围', level: 2, pageIndex: 5),
    TocPreviewItem(title: '第二章 细则', level: 1, pageIndex: 27),
  ];
  return TocAddPreview(
    pageCount: 465,
    hasExistingOutline: true,
    existingOutlineCount: 12,
    pagesWithTextLayer: 465,
    tocPages: const <int>[11, 12],
    entryCount: items.length,
    entriesWithPage: items.length,
    pageMapSegments: 1,
    offset: 12,
    items: items,
    warnings: const <String>['示例警告：这是测试数据'],
    pendingQuestion: pendingQuestion,
    carry: null,
    spansSource: 'text-layer',
    spansElapsedMs: 1200,
  );
}

void main() {
  late Directory tmp;
  late File pdf;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('toc_app_test');
    pdf = File('${tmp.path}${Platform.pathSeparator}fake.pdf')
      ..writeAsBytesSync(const <int>[1, 2, 3]);
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  testWidgets('renders page count / entries / items from a preview', (
    WidgetTester tester,
  ) async {
    // 用真实的窗口尺寸（1100x820）跑，布局问题才和发布版一致。
    tester.view.physicalSize = const Size(1100, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: TocPage(
          initialPdfPath: pdf.path,
          previewFn: (String path, TocAddOptions options) async => _preview(),
        ),
      ),
    );
    await tester.tap(find.text('分析'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('465'), findsOneWidget);
    expect(find.text('11 / 12 页'), findsOneWidget);
    expect(find.text('3 条（可定位 3）'), findsOneWidget);
    expect(find.text('1 段'), findsOneWidget);
    expect(find.text('+12'), findsOneWidget);
    expect(find.text('第一章 总则'), findsOneWidget);
    expect(find.text('示例警告：这是测试数据'), findsOneWidget);
    // 缩略图放大后（56x72）条目行也变高，第三行要滚一下才进可视区：
    // 断言的是"能渲染出来"，不是"一屏塞得下"。
    final Finder itemsScrollable = find
        .ancestor(of: find.text('第一章 总则'), matching: find.byType(Scrollable))
        .first;
    await tester.drag(itemsScrollable, const Offset(0, -160));
    await tester.pump();
    expect(find.text('第 28 页'), findsOneWidget);
  });

  testWidgets('cancelling the confirm dialog blocks writing', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var applied = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: TocPage(
          initialPdfPath: pdf.path,
          previewFn: (String path, TocAddOptions options) async =>
              _preview(pendingQuestion: '输入已有 12 条书签，确认覆盖？'),
          applyFn:
              (
                String path,
                String out,
                TocAddPreview preview,
                TocAddOptions options,
              ) async {
                applied++;
                return const TocAddResult(
                  outputPath: 'x.pdf',
                  bookmarksWritten: 3,
                  linksWritten: 3,
                  pageMapSegments: 1,
                  warnings: <String>[],
                  elapsedMs: 1,
                );
              },
        ),
      ),
    );
    await tester.tap(find.text('分析'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('需要你确认'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('分析完成，但覆盖确认被取消：写入已禁用。'), findsOneWidget);
    final FilledButton write = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '写入书签'),
    );
    expect(write.onPressed, isNull);
    expect(applied, 0);
  });
}
