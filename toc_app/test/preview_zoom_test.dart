// 预览放大：图为主体（占满窗口、等比缩放），工具栏收窄成一行；缩略图尺寸。
//
// 我读不了图，所以这里断言的是**几何**：图片区面积占窗口比例、BoxFit.contain、
// 缩略图 widget 的宽高约束。渲染像素由 preview_render_test.dart 用非白像素比例覆盖。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_ocr/toc/toc_add.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toc_app/pdf_thumb.dart';
import 'package:toc_app/thumb_dialogs.dart';
import 'package:toc_app/toc_page.dart';

Future<PdfThumbData> _fakeThumb(String p, int i, double d) async {
  // 3:4 的"扫描页"：30x40 像素足够走完 decode 链。
  final Uint8List rgb = Uint8List(30 * 40 * 3)..fillRange(0, 30 * 40 * 3, 230);
  return PdfThumbData(width: 30, height: 40, rgb: rgb);
}

TocAddPreview _preview() => const TocAddPreview(
  pageCount: 465,
  hasExistingOutline: false,
  existingOutlineCount: 0,
  pagesWithTextLayer: 465,
  tocPages: <int>[11, 12],
  entryCount: 2,
  entriesWithPage: 2,
  pageMapSegments: 1,
  offset: null,
  items: <TocPreviewItem>[
    TocPreviewItem(title: '第一章 总则', level: 1, pageIndex: 4),
    TocPreviewItem(title: '第二章 细则', level: 1, pageIndex: 27),
  ],
  warnings: <String>[],
  pendingQuestion: null,
  carry: null,
  spansSource: 'text-layer',
  spansElapsedMs: 10,
);

void main() {
  testWidgets('放大对话框：图占满窗口（≥70%）、BoxFit.contain、工具栏一行', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final PdfThumbCache cache = PdfThumbCache();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (BuildContext ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showPagePreviewDialog(
                  ctx,
                  pdfPath: 'x.pdf',
                  cache: cache,
                  pageIndex: 4,
                  pageCount: 100,
                  title: '第一章 总则',
                  subtitle: '条目目标页 · 第 5 页',
                  render: _fakeThumb,
                ),
                child: const Text('打开预览'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开预览'));
    // 不能 pumpAndSettle：加载中的转圈是无限动画，settle 永远等不到。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));

    const Rect screen = Rect.fromLTWH(0, 0, 1200, 900);
    final Rect area = tester.getRect(
      find.byKey(const ValueKey<String>('preview-image-area')),
    );
    final double ratio =
        (area.width * area.height) / (screen.width * screen.height);
    expect(
      ratio,
      greaterThanOrEqualTo(0.7),
      reason: '图片区必须占满窗口（实测 ${(ratio * 100).toStringAsFixed(1)}%），'
          '不能像旧版那样缩在 600x600 的对话框中间',
    );

    // 工具栏只有一行：页号标签在图片区上方，且高度是行高量级。
    final Rect pageLabel = tester.getRect(
      find.byKey(const ValueKey<String>('preview-page-label')),
    );
    expect(pageLabel.height, lessThanOrEqualTo(64));
    expect(pageLabel.bottom, lessThanOrEqualTo(area.top));
    expect(find.text('第 5 / 100 页'), findsOneWidget);
    expect(find.text('关闭'), findsOneWidget);

    // 解码要真实事件循环（与 pdf_thumb_test 同一套路）。
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    await tester.pump();

    final Finder raw = find.byType(RawImage);
    expect(raw, findsOneWidget);
    final RawImage image = tester.widget<RawImage>(raw);
    expect(image.fit, BoxFit.contain, reason: '等比缩放，不裁切');
    final Size imageSize = tester.getSize(raw);
    expect(imageSize.width, closeTo(area.width, 1));
    expect(imageSize.height, closeTo(area.height, 1));

    // 鼠标滚轮缩放：100% -> 非 100%。
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('preview-zoom-label')))
          .data,
      '100%',
    );
    await tester.sendEventToBinding(
      PointerScrollEvent(
        kind: PointerDeviceKind.mouse,
        position: area.center,
        scrollDelta: const Offset(0, -120),
      ),
    );
    await tester.pump();
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('preview-zoom-label')))
          .data,
      isNot('100%'),
    );

    // 还原按钮回到 100%。
    await tester.tap(find.byTooltip('还原'));
    await tester.pump();
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('preview-zoom-label')))
          .data,
      '100%',
    );

    // 关闭。
    await tester.tap(find.text('关闭'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.text('关闭'), findsNothing);
  });

  testWidgets('缩略图尺寸：条目 ≥56x72，目录页 ≥120x156', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // 真文件：界面在分析前会 existsSync 检查，假路径会直接早退。
    final Directory tmp = Directory.systemTemp.createTempSync('toc_app_zoom');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final File pdf = File('${tmp.path}${Platform.pathSeparator}book.pdf')
      ..writeAsBytesSync(const <int>[37, 80, 68, 70]);
    await tester.pumpWidget(
      MaterialApp(
        home: TocPage(
          initialPdfPath: pdf.path,
          thumbRender: _fakeThumb,
          previewFn: (String path, TocAddOptions options) async => _preview(),
        ),
      ),
    );
    await tester.tap(find.text('分析'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final List<PdfThumbnail> thumbs = tester
        .widgetList<PdfThumbnail>(find.byType(PdfThumbnail))
        .toList();
    expect(thumbs, isNotEmpty);
    final bool hasListThumb = thumbs.any(
      (PdfThumbnail t) => t.width >= 56 && t.height >= 72,
    );
    final bool hasTocStripThumb = thumbs.any(
      (PdfThumbnail t) => t.width >= 120 && t.height >= 156,
    );
    expect(hasListThumb, isTrue, reason: '条目列表缩略图必须 ≥56x72');
    expect(hasTocStripThumb, isTrue, reason: '目录页缩略图条必须 ≥120x156');
  });
}
