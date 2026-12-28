// 界面层的行为测试：另存为、防覆盖、覆盖确认、预览缩略图是否真的出现在树里。
// 全部走假 previewFn / applyFn / saveLocationFn / thumbRender：
// 这几条是"流程正确性"，真写盘与真渲染由 tool 脚本与 preview_render_test 覆盖。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_ocr/toc/toc_add.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toc_app/pdf_thumb.dart';
import 'package:toc_app/toc_page.dart';

const List<TocPreviewItem> _items = <TocPreviewItem>[
  TocPreviewItem(title: '第一章 总则', level: 1, pageIndex: 4),
  TocPreviewItem(title: '1.1 适用范围', level: 2, pageIndex: 5),
  TocPreviewItem(title: '第二章 细则', level: 1, pageIndex: 27),
];

TocAddPreview _preview() => const TocAddPreview(
  pageCount: 465,
  hasExistingOutline: true,
  existingOutlineCount: 12,
  pagesWithTextLayer: 465,
  tocPages: <int>[11, 12],
  entryCount: 3,
  entriesWithPage: 3,
  pageMapSegments: 1,
  offset: 12,
  items: _items,
  warnings: <String>[],
  pendingQuestion: null,
  carry: null,
  spansSource: 'text-layer',
  spansElapsedMs: 1200,
);

Future<PdfThumbData> _fakeThumb(String p, int i, double d) async {
  final Uint8List rgb = Uint8List(20 * 28 * 3)..fillRange(0, 20 * 28 * 3, 200);
  return PdfThumbData(width: 20, height: 28, rgb: rgb);
}

TocAddResult _result(String out) => TocAddResult(
  outputPath: out,
  bookmarksWritten: 3,
  linksWritten: 3,
  pageMapSegments: 1,
  warnings: <String>[],
  elapsedMs: 1,
);

void main() {
  late Directory tmp;
  late File pdf;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('toc_app_ui');
    pdf = File('${tmp.path}${Platform.pathSeparator}book.pdf')
      ..writeAsBytesSync(const <int>[37, 80, 68, 70]);
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> pumpPage(
    WidgetTester tester, {
    required List<String> applied,
    String initialOutputPath = '',
    SaveLocationPicker? saveLocationFn,
  }) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: TocPage(
          initialPdfPath: pdf.path,
          initialOutputPath: initialOutputPath,
          thumbRender: _fakeThumb,
          saveLocationFn:
              saveLocationFn ??
              ({required String suggestedName, required String initialDirectory}) async =>
                  null,
          previewFn: (String path, TocAddOptions options) async => _preview(),
          applyFn:
              (
                String path,
                String out,
                TocAddPreview preview,
                TocAddOptions options,
              ) async {
                applied.add(out);
                return _result(out);
              },
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('输出被设成源文件本身：拒绝写入，明确报错，一个字节都没动', (
    WidgetTester tester,
  ) async {
    final List<String> applied = <String>[];
    await pumpPage(tester, applied: applied, initialOutputPath: pdf.path);
    final List<int> before = pdf.readAsBytesSync();

    await tester.tap(find.text('分析'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('写入书签'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(applied, isEmpty, reason: '输出 == 源文件时不许调用写盘');
    expect(find.textContaining('输出不能与源文件相同'), findsWidgets);
    expect(pdf.readAsBytesSync(), before);
  });

  testWidgets('另存为：选一个源目录之外的路径，写盘用的就是它', (WidgetTester tester) async {
    final List<String> applied = <String>[];
    final Directory elsewhere = Directory.systemTemp.createTempSync('toc_app_save');
    addTearDown(() => elsewhere.deleteSync(recursive: true));
    final String custom =
        '${elsewhere.path}${Platform.pathSeparator}chosen_out.pdf';

    await pumpPage(
      tester,
      applied: applied,
      saveLocationFn:
          ({required String suggestedName, required String initialDirectory}) async {
            // 默认建议名与默认目录也要对：<原名>_bookmarked.pdf + 源文件目录。
            expect(suggestedName, 'book_bookmarked.pdf');
            expect(initialDirectory, tmp.path);
            return custom;
          },
    );

    await tester.tap(find.text('更改…'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text(custom), findsOneWidget);

    await tester.tap(find.text('分析'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('写入书签'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(applied, <String>[custom]);
    expect(find.textContaining('写入完成'), findsWidgets);
  });

  testWidgets('输出文件已存在：先问是否覆盖，取消则什么也不写', (WidgetTester tester) async {
    final List<String> applied = <String>[];
    final String out =
        '${tmp.path}${Platform.pathSeparator}book_bookmarked.pdf';
    File(out).writeAsStringSync('旧的输出文件');

    await pumpPage(tester, applied: applied);
    await tester.tap(find.text('分析'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('写入书签'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('文件已存在'), findsOneWidget);
    expect(find.textContaining('文件已存在，是否覆盖？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(applied, isEmpty);
    expect(find.textContaining('已取消'), findsWidgets);
    expect(File(out).readAsStringSync(), '旧的输出文件');
  });

  testWidgets('覆盖确认点「覆盖」才真的写', (WidgetTester tester) async {
    final List<String> applied = <String>[];
    final String out =
        '${tmp.path}${Platform.pathSeparator}book_bookmarked.pdf';
    File(out).writeAsStringSync('旧的输出文件');

    await pumpPage(tester, applied: applied);
    await tester.tap(find.text('分析'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('写入书签'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('覆盖'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(applied, <String>[out]);
  });

  testWidgets('分析后出现目录页缩略图与条目缩略图（懒加载 Widget 在树里）', (
    WidgetTester tester,
  ) async {
    final List<String> applied = <String>[];
    await pumpPage(tester, applied: applied);
    await tester.tap(find.text('分析'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // 目录页 2 张 + 条目 3 条（3 条都在可视区）。
    expect(find.byType(PdfThumbnail), findsNWidgets(5));
    expect(find.text('p11'), findsOneWidget);
    expect(find.text('p12'), findsOneWidget);
  });

  testWidgets('点条目缩略图弹出放大预览', (WidgetTester tester) async {
    final List<String> applied = <String>[];
    await pumpPage(tester, applied: applied);
    await tester.tap(find.text('分析'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // 条目行里的缩略图（目录页面板的两张在它左边，用父级行区分不方便，
    // 这里直接点标题所在的行的 InkWell：第一条条目的 tooltip 文本唯一）。
    await tester.tap(find.byTooltip('第 5 页 · 点击放大').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('第一章 总则'), findsWidgets);
    expect(find.text('条目目标页 · 第 5 页'), findsOneWidget);
    expect(find.text('关闭'), findsOneWidget);
  });
}
