// 阅读顺序选项：默认必须是 geometry（与历史行为逐字节一致），
// 选到 layoutBoxed 才启用版面模型。这是「不悄悄改默认行为」的守卫。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_ocr/toc/toc_add.dart';
import 'package:flutter_ocr/toc/toc_full_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toc_app/toc_page.dart';

void main() {
  test('TocAddOptions 默认 readingOrderMode = geometry', () {
    const TocAddOptions o = TocAddOptions();
    expect(o.readingOrderMode, ReadingOrderMode.geometry);
    expect(o.copyWith().readingOrderMode, ReadingOrderMode.geometry);
    expect(
      o.copyWith(readingOrderMode: ReadingOrderMode.layoutBoxed).readingOrderMode,
      ReadingOrderMode.layoutBoxed,
    );
  });

  test('FullPipelineOptions 默认 readingOrderMode = geometry', () {
    const FullPipelineOptions o = FullPipelineOptions();
    expect(o.readingOrderMode, ReadingOrderMode.geometry);
  });

  testWidgets('UI：默认显示「标准」，切到「增强」才出现原理说明', (tester) async {
    tester.view.physicalSize = const Size(1100, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final Directory tmp = Directory.systemTemp.createTempSync('toc_ro');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final File pdf = File('${tmp.path}${Platform.pathSeparator}b.pdf')
      ..writeAsBytesSync(const <int>[37, 80, 68, 70]);
    await tester.pumpWidget(
      MaterialApp(
        home: TocPage(
          initialPdfPath: pdf.path,
          initialOutputPath: '${tmp.path}${Platform.pathSeparator}out.pdf',
          previewFn: (String p, TocAddOptions o) async =>
              throw StateError('不该走 preview'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('阅读顺序'), findsOneWidget);
    expect(find.text('标准 · 纯几何排序（快）'), findsOneWidget);
    // 默认不显示原理长文
    expect(find.textContaining('它回答一个纯几何排序'), findsNothing);
    // 切到增强
    await tester.tap(find.text('标准 · 纯几何排序（快）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('增强 · 版面框内重排（可能更准）').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('它回答一个纯几何排序'), findsOneWidget);
  });
}
