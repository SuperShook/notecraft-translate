// 四本真书的「手动指定目录页 + 页码差值」口径验收（替代原来的预筛接线测试）。
//
// 产品上已经没有任何「自动找目录页 / 自动标定页码」的路：用户自己点目录页、
// 自己填差值。这里钉死的条目数来自旧自动路径时代的实测基线，改造后必须一字
// 不变 —— 换的是「谁来指认目录页」，不是解析能力。
//
//   $env:TOC_FIXTURE_DIR='G:\OCRPDF\.tmp'
//   H:\dev\flutter\bin\flutter.bat test test/toc/toc_manual_fixture_test.dart
//
// 夹具只读各书目录下的 spans.json（整本 OCR 一次性产物）与 PDF 本身；
// 没有夹具的机器逐条 skip，不红。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_ocr/toc/toc_add.dart';
import 'package:flutter_test/flutter_test.dart';

List<Object?>? _spans(String? root, String book) {
  if (root == null || root.isEmpty) return null;
  final path = <String>[root, book, 'spans.json'].join(Platform.pathSeparator);
  if (!File(path).existsSync()) return null;
  return (jsonDecode(File(path).readAsStringSync()) as List<dynamic>)
      .cast<Object?>();
}

void main() {
  final root = Platform.environment['TOC_FIXTURE_DIR'];
  const String noData = '未设置 TOC_FIXTURE_DIR 或缺对应书的 spans.json';

  // 目录页与条目数：旧自动路径在真书上找到的那组数字（验收基线）。
  final Map<String, ({String pdf, List<int> pages, int entries})> books =
      <String, ({String pdf, List<int> pages, int entries})>{
        'e2e_book1': (
          pdf: 'book1_no_outline.pdf',
          pages: <int>[17, 18, 19, 20, 21],
          entries: 148,
        ),
        'e2e_book3': (
          pdf: 'book3_no_outline.pdf',
          pages: <int>[11, 12],
          entries: 28,
        ),
        'e2e_b1': (
          pdf: 'book_b1_no_outline.pdf',
          pages: <int>[7, 8],
          entries: 41,
        ),
        'e2e_b2': (
          pdf: 'book_b2_no_outline.pdf',
          pages: <int>[17, 18],
          entries: 65,
        ),
      };

  for (final MapEntry<String, ({String pdf, List<int> pages, int entries})> e
      in books.entries) {
    final String pdfPath = root == null
        ? ''
        : <String>[root, e.key, e.value.pdf].join(Platform.pathSeparator);
    final List<Object?>? spans = _spans(root, e.key);
    test('手动指定目录页，条目数与旧基线一致（' + e.key + '）', () async {
      final preview = await previewTocAdd(
        pdfPath,
        TocAddOptions(
          addTocSelfBookmark: false,
          tocPageOverride: e.value.pages,
        ),
        spansByPage: spans,
        spansSourceOverride: 'provided',
      );
      expect(preview.tocPages, e.value.pages);
      expect(preview.entryCount, e.value.entries);
      // 没填差值：一条页码都不许出（宁可只有标题，也不许跳错页）。
      expect(preview.entriesWithPage, 0, reason: preview.warnings.join(' | '));
      expect(preview.offset, isNull);
    },
        skip: pdfPath.isEmpty || !File(pdfPath).existsSync() || spans == null
            ? noData
            : null,
        timeout: const Timeout(Duration(minutes: 5)));
  }

  // 填了差值：页码 = 目录里印的页码 + 差值，且不做任何自动标定。
  final String deltaPath = root == null
      ? ''
      : <String>[root, 'e2e_book3', 'book3_no_outline.pdf']
            .join(Platform.pathSeparator);
  final List<Object?>? deltaSpans = _spans(root, 'e2e_book3');
  test('填了页码差值：页码全是「印刷页 + 差值」，条目数不变（book3 钉死 28）', () async {
    final preview = await previewTocAdd(
      deltaPath,
      const TocAddOptions(
        addTocSelfBookmark: false,
        tocPageOverride: <int>[11, 12],
        pageOffsetDelta: 7,
      ),
      spansByPage: deltaSpans,
      spansSourceOverride: 'provided',
    );
    expect(preview.offset, 7);
    expect(preview.entryCount, 28);
    expect(preview.entriesWithPage, greaterThan(0));
    final withPrintPage = preview.items
        .where((TocPreviewItem i) => i.printPage != null)
        .toList();
    expect(withPrintPage, isNotEmpty);
    for (final TocPreviewItem item in withPrintPage) {
      expect(item.pageIndex, item.printPage! + 7 - 1);
    }
  },
      skip: deltaPath.isEmpty ||
              !File(deltaPath).existsSync() ||
              deltaSpans == null
          ? noData
          : null,
      timeout: const Timeout(Duration(minutes: 5)));

  // 双页码体系（规则式）：书签树这侧也只准用用户填的差值，条目数/解析不变。
  // 不预设 book3 的目录是否触发了「回落」，故断言放宽成「只用这两个差值或丢页码」，
  // 既防自动标定漏回来，也不对某本书的版面过拟合。
  test('多差值：书签只用填的两个差值换算，条目数仍是 book3 的 28', () async {
    final preview = await previewTocAdd(
      deltaPath,
      const TocAddOptions(
        addTocSelfBookmark: false,
        tocPageOverride: <int>[11, 12],
        pageOffsetDeltas: <int>[7, 100],
      ),
      spansByPage: deltaSpans,
      spansSourceOverride: 'provided',
    );
    expect(preview.offset, 7); // 上报第一个差值
    expect(preview.entryCount, 28); // 排版/解析一字不变
    expect(preview.warnings.join(' | '), contains('多页码体系'));
    final withPrintPage = preview.items
        .where((TocPreviewItem i) => i.printPage != null)
        .toList();
    expect(withPrintPage, isNotEmpty);
    var withPage = 0;
    for (final TocPreviewItem item in withPrintPage) {
      final int? pi = item.pageIndex;
      if (pi != null) withPage++;
      expect(
        pi == null ||
            pi == item.printPage! + 7 - 1 ||
            pi == item.printPage! + 100 - 1,
        isTrue,
        reason: '出现了非用户差值的页码：' + item.toString(),
      );
    }
    expect(withPage, greaterThan(0));
  },
      skip: deltaPath.isEmpty ||
              !File(deltaPath).existsSync() ||
              deltaSpans == null
          ? noData
          : null,
      timeout: const Timeout(Duration(minutes: 5)));

  // 文本里带逗号/垃圾时 int.tryParse 给不出单个整数，但 parsePageOffsetDeltas 仍
  // 可能只解析出 1 个差值；这时必须仍按单差值映射，不能静默丢掉全部页码。
  test('差值列表只有 1 个元素：仍按单差值映射（pageOffsetDelta 为 null）', () async {
    final preview = await previewTocAdd(
      deltaPath,
      const TocAddOptions(
        addTocSelfBookmark: false,
        tocPageOverride: <int>[11, 12],
        pageOffsetDeltas: <int>[7],
      ),
      spansByPage: deltaSpans,
      spansSourceOverride: 'provided',
    );
    expect(preview.offset, 7);
    expect(preview.entryCount, 28);
    expect(preview.entriesWithPage, greaterThan(0));
    for (final TocPreviewItem item in preview.items
        .where((TocPreviewItem i) => i.printPage != null)) {
      expect(item.pageIndex, item.printPage! + 7 - 1);
    }
  },
      skip: deltaPath.isEmpty ||
              !File(deltaPath).existsSync() ||
              deltaSpans == null
          ? noData
          : null,
      timeout: const Timeout(Duration(minutes: 5)));

  test('没指定目录页：直接抛 TocPagesNotSpecifiedException（连 spans 都不给过）', () async {
    Object? thrown;
    try {
      await previewTocAdd(
        deltaPath.isEmpty ? 'x.pdf' : deltaPath,
        const TocAddOptions(),
        spansByPage: deltaSpans,
        spansSourceOverride: 'provided',
      );
    } on Object catch (e) {
      thrown = e;
    }
    expect(thrown, isA<TocPagesNotSpecifiedException>());
    expect(thrown.toString(), contains('请先点『选目录页…』指定目录在第几页'));
  },
      skip: deltaPath.isEmpty || !File(deltaPath).existsSync()
          ? noData
          : null,
      timeout: const Timeout(Duration(minutes: 5)));
}
