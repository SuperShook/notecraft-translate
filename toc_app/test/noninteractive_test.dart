// 非交互（跑批）模式的行为测试：一个对话框都不弹、绝不覆盖已有文件、
// 需要拍板的地方自动选安全默认；交互模式的行为必须与改动前完全一致。
//
// 为什么这些断言长这样：Flutter 的 showDialog 不是原生子窗口，而是画在同一个
// Flutter 窗口里的浮层，所以「没有模态窗口」在进程层面唯一可靠的证据是
//   （1）树里没有 AlertDialog；（2）流程自己走完（不卡在 await 上）。
// 真进程的取证见 tool/noninteractive_e2e.ps1（无对话框 + 进程自行结束 + 日志）。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_ocr/toc/toc_add.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toc_app/noninteractive.dart';
import 'package:toc_app/pdf_thumb.dart';
import 'package:toc_app/toc_page.dart';

const List<TocPreviewItem> _items = <TocPreviewItem>[
  TocPreviewItem(title: '第一章 总则', level: 1, pageIndex: 4),
  TocPreviewItem(title: '1.1 适用范围', level: 2, pageIndex: 5),
];

TocAddPreview _preview({String? pending, bool blocks = false}) => TocAddPreview(
  pageCount: 465,
  hasExistingOutline: true,
  existingOutlineCount: 12,
  pagesWithTextLayer: 465,
  tocPages: const <int>[11, 12],
  entryCount: 2,
  entriesWithPage: 2,
  pageMapSegments: 1,
  offset: 12,
  items: _items,
  warnings: const <String>[],
  pendingQuestion: pending,
  carry: null,
  spansSource: 'text-layer',
  spansElapsedMs: 1200,
  pendingBlocksAnalysis: blocks,
);

Future<PdfThumbData> _fakeThumb(String p, int i, double d) async {
  final Uint8List rgb = Uint8List(20 * 28 * 3)..fillRange(0, 20 * 28 * 3, 200);
  return PdfThumbData(width: 20, height: 28, rgb: rgb);
}

TocAddResult _result(String out) => TocAddResult(
  outputPath: out,
  bookmarksWritten: 2,
  linksWritten: 2,
  pageMapSegments: 1,
  warnings: const <String>[],
  elapsedMs: 1,
);

void main() {
  group('开关语义', () {
    test('TOC_APP_NONINTERACTIVE=1 显式开启', () {
      expect(isNonInteractive(<String, String>{kNonInteractiveEnv: '1'}), isTrue);
      expect(isNonInteractive(<String, String>{kNonInteractiveEnv: 'true'}), isTrue);
    });

    test('TOC_APP_AUTO 非空隐含开启：自动化不该等人点弹框', () {
      expect(isNonInteractive(<String, String>{'TOC_APP_AUTO': 'quick'}), isTrue);
    });

    test('TOC_APP_NONINTERACTIVE=0 可以压过 AUTO 的隐含开启', () {
      expect(
        isNonInteractive(<String, String>{
          'TOC_APP_AUTO': 'quick',
          kNonInteractiveEnv: '0',
        }),
        isFalse,
      );
    });

    test('什么都没设：交互模式（行为与改动前一致）', () {
      expect(isNonInteractive(<String, String>{}), isFalse);
      expect(isNonInteractive(<String, String>{'TOC_APP_LOG': 'x.log'}), isFalse);
    });
  });

  group('唯一输出名', () {
    test('没撞名：原名词干 + -pid', () {
      final String dir = 'D:${Platform.pathSeparator}out';
      final String sep = Platform.pathSeparator;
      expect(
        uniqueOutputPath('$dir${sep}book_bookmarked.pdf', exists: (String p) => false),
        '$dir${sep}book_bookmarked-$pid.pdf',
      );
    });

    test('撞名：继续加 -2、-3', () {
      final String dir = 'D:${Platform.pathSeparator}out';
      final String sep = Platform.pathSeparator;
      final Set<String> taken = <String>{
        '$dir${sep}book-7.pdf',
        '$dir${sep}book-7-2.pdf',
      };
      expect(
        uniqueOutputPath('$dir${sep}book.pdf', token: '7', exists: (String p) => taken.contains(p)),
        '$dir${sep}book-7-3.pdf',
      );
    });

    test('空路径原样返回（别造出 -pid.pdf 这种怪名字）', () {
      expect(uniqueOutputPath('   ', token: '7'), '');
    });
  });

  late Directory tmp;
  late File pdf;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('toc_noninteractive');
    pdf = File('${tmp.path}${Platform.pathSeparator}book.pdf')
      ..writeAsBytesSync(const <int>[37, 80, 68, 70]);
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> pumpPage(
    WidgetTester tester, {
    required bool? nonInteractive,
    required List<String> applied,
    String initialOutputPath = '',
    TocPreviewFn? previewFn,
  }) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: TocPage(
          initialPdfPath: pdf.path,
          initialOutputPath: initialOutputPath,
          nonInteractive: nonInteractive,
          thumbRender: _fakeThumb,
          previewFn: previewFn ??
              (String path, TocAddOptions options) async => _preview(),
          applyFn: (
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

  testWidgets('非交互 + 输出已存在：不弹框、不覆盖，写到唯一名字', (
    WidgetTester tester,
  ) async {
    final List<String> applied = <String>[];
    final String out =
        '${tmp.path}${Platform.pathSeparator}book_bookmarked.pdf';
    File(out).writeAsStringSync('旧的输出文件');

    await pumpPage(
      tester,
      nonInteractive: true,
      applied: applied,
      initialOutputPath: out,
    );
    await tester.tap(find.text('分析'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('写入书签'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // 1) 没有覆盖确认弹框（连取消按钮都不在）
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('文件已存在'), findsNothing);
    // 2) 写盘用的是唯一名字，且原文件内容一个字节没变
    expect(applied, hasLength(1));
    expect(applied.single, isNot(out));
    expect(applied.single, endsWith('-$pid.pdf'));
    expect(applied.single, startsWith(out.substring(0, out.length - 4)));
    expect(File(out).readAsStringSync(), '旧的输出文件');
    // 3) 流程自己走完（不卡在 await 上）：界面到了「写入完成」
    expect(find.textContaining('写入完成'), findsWidgets);
  });

  testWidgets('交互模式 + 输出已存在：照旧问一句（非交互没有污染默认行为）', (
    WidgetTester tester,
  ) async {
    final List<String> applied = <String>[];
    final String out =
        '${tmp.path}${Platform.pathSeparator}book_bookmarked.pdf';
    File(out).writeAsStringSync('旧的输出文件');

    await pumpPage(
      tester,
      nonInteractive: false,
      applied: applied,
      initialOutputPath: out,
    );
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
    expect(File(out).readAsStringSync(), '旧的输出文件');
  });

  testWidgets('非交互 + C 策略询问（pendingQuestion）：自动选 A 继续，不弹框', (
    WidgetTester tester,
  ) async {
    final List<String> applied = <String>[];
    final List<OcrMode> asked = <OcrMode>[];

    await pumpPage(
      tester,
      nonInteractive: true,
      applied: applied,
      previewFn: (String path, TocAddOptions options) async {
        asked.add(options.ocrMode);
        if (asked.length == 1) {
          // 有文字层 -> 问「要不要跳过 OCR」，并且卡住分析。
          return _preview(
            pending: '这份 PDF 有 465/465 页带文字层（100%）。确认 = 跳过 OCR 直接用文字层，取消 = 中止本次操作。',
            blocks: true,
          );
        }
        return _preview();
      },
    );

    await tester.tap(find.text('分析'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(AlertDialog), findsNothing);
    expect(asked, hasLength(2), reason: '自动确认后要按 B 重跑一次分析');
    expect(asked.first, OcrMode.skipIfTextLayer, reason: '默认档位');
    expect(asked.last, OcrMode.skipIfTextLayer);
    expect(find.textContaining('分析完成'), findsWidgets);
  });

  testWidgets('非交互 + 输出不存在：沿用原路径，不无谓改名', (
    WidgetTester tester,
  ) async {
    final List<String> applied = <String>[];
    final String out =
        '${tmp.path}${Platform.pathSeparator}book_bookmarked.pdf';

    await pumpPage(
      tester,
      nonInteractive: true,
      applied: applied,
      initialOutputPath: out,
    );
    await tester.tap(find.text('分析'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('写入书签'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(applied, <String>[out]);
  });
}
