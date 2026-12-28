// 「用户手动指定目录页 / 用户标明这本书没有目录页」两条断言的单元回归。
//
// 为什么用自造的空白 PDF 而不是真书夹具：这两条行为只跟「要不要调用 findTocPages、
// 用哪几页、写哪句结论」有关，与页面里到底印了什么无关。自造 6 页空白 PDF +
// 直接给 spansByPage，整个测试不碰 OCR、不依赖 TOC_FIXTURE_DIR，跑 1 秒内完成，
// 也不会因为夹具缺失被 skip 掉（skip 掉的断言等于没写）。
import 'dart:io';

import 'package:flutter_ocr/pdf/pdfium_ffi.dart';
import 'package:flutter_ocr/toc/toc_add.dart';
import 'package:flutter_test/flutter_test.dart';

/// 手搓一份 N 页空白 PDF（pdfium 只要求 xref 偏移正确）。
String _blankPdf(int pages) {
  final objects = <String>[
    '<</Type /Catalog /Pages 2 0 R>>',
    '<</Type /Pages /Kids [${[
      for (var i = 0; i < pages; i++) '${i + 3} 0 R',
    ].join(' ')}] /Count $pages>>',
    for (var i = 0; i < pages; i++)
      '<</Type /Page /Parent 2 0 R /MediaBox [0 0 595 842]>>',
  ];
  final buffer = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(buffer.length);
    buffer.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xref = buffer.length;
  buffer.write('xref\n0 ${objects.length + 1}\n');
  buffer.write('0000000000 65535 f \n');
  for (final offset in offsets) {
    buffer.write(offset.toString().padLeft(10, '0') + ' 00000 n \n');
  }
  buffer.write(
    'trailer\n<</Size ${objects.length + 1} /Root 1 0 R>>\n'
    'startxref\n$xref\n%%EOF\n',
  );
  return buffer.toString();
}

List<Object?> _blankSpans(int pages) => <Object?>[
  for (var i = 0; i < pages; i++)
    <String, dynamic>{
      'schema': 'ocrpdf.spans/1',
      'page_index': i,
      'spans': <dynamic>[],
    },
];

void main() {
  String? unavailable;
  try {
    PdfiumFfi.instance.initLibrary();
  } on Object catch (e) {
    unavailable = 'pdfium 不可用：' + e.toString();
  }

  late Directory dir;
  late String pdf;
  setUpAll(() {
    if (unavailable != null) return;
    dir = Directory.systemTemp.createTempSync('toc_manual_');
    pdf = '${dir.path}${Platform.pathSeparator}blank6.pdf';
    File(pdf).writeAsStringSync(_blankPdf(6));
  });
  tearDownAll(() {
    if (unavailable == null) dir.deleteSync(recursive: true);
  });

  test('手动指定目录页：不走 findTocPages、页号原样进 tocPages、零扫描事件', () async {
    final reports = <String>[];
    final scanned = <TocScanProgress>[];
    final preview = await previewTocAdd(
      pdf,
      TocAddOptions(
        tocPageOverride: <int>[3, 4],
        onProgress: reports.add,
        onPageScanned: scanned.add,
      ),
      spansByPage: _blankSpans(6),
      spansSourceOverride: 'provided',
    );
    // 空白页自动识别一定是空表：这里能有页号，只可能是「按用户说的用」。
    expect(preview.tocPages, <int>[3, 4]);
    expect(
      preview.warnings,
      contains('目录页由用户手动指定：p3, p4'),
    );
    // 「不搜索」的两条硬证据：没有任何扫描/OCR 进度，也没有逐页回调。
    expect(
      reports.where(
        (String m) =>
            m.contains('OCR 开始') || m.contains('找目录页') || m.contains('识别目录条目 0'),
      ),
      isEmpty,
      reason: '指定目录页后不该再有任何「找目录页」阶段：$reports',
    );
    expect(scanned, isEmpty);
    // 没有条目时只能说没有条目，不能说「没找到目录页」（那是搜索结果）。
    expect(
      preview.warnings.where((String w) => w.contains('没找到目录页')),
      isEmpty,
    );
  }, skip: unavailable);

  test('手动指定目录页：越界页号被忽略并如实警告，且不退回自动搜索', () async {
    final preview = await previewTocAdd(
      pdf,
      const TocAddOptions(tocPageOverride: <int>[3, 99]),
      spansByPage: _blankSpans(6),
      spansSourceOverride: 'provided',
    );
    expect(preview.tocPages, <int>[3]);
    expect(
      preview.warnings.any(
        (String w) => w.contains('不在 1..6 内') && w.contains('99'),
      ),
      isTrue,
      reason: '${preview.warnings}',
    );
  }, skip: unavailable);

  test('用户标明没有目录页：零书签 + 唯一一句诚实结论', () async {
    final preview = await previewTocAdd(
      pdf,
      const TocAddOptions(bookHasNoToc: true),
      spansByPage: _blankSpans(6),
      spansSourceOverride: 'provided',
    );
    expect(preview.tocPages, isEmpty);
    expect(preview.items, isEmpty);
    expect(preview.entryCount, 0);
    expect(preview.entriesWithPage, 0);
    expect(preview.carry, isNull);
    expect(preview.warnings, contains(kBookHasNoTocWarning));
    expect(kBookHasNoTocWarning, '用户标明这本书没有目录页，未生成书签');
    // 断言是断言，不是搜索结论：不能出现「没找到」。
    expect(
      preview.warnings.where(
        (String w) => w.contains('没找到') || w.contains('没有识别出任何目录条目'),
      ),
      isEmpty,
    );
  }, skip: unavailable);

  test('不指定目录页：直接抛 TocPagesNotSpecifiedException（没有自动找的退路）', () async {
    Object? thrown;
    try {
      await previewTocAdd(
        pdf,
        const TocAddOptions(),
        spansByPage: _blankSpans(6),
        spansSourceOverride: 'provided',
      );
    } on Object catch (e) {
      thrown = e;
    }
    expect(thrown, isA<TocPagesNotSpecifiedException>());
    expect(thrown.toString(), contains('请先点『选目录页…』'));
  }, skip: unavailable);

  test('copyWith 能带上并覆盖两个新字段', () {
    const base = TocAddOptions();
    final withOverride = base.copyWith(
      tocPageOverride: const <int>[7, 8],
      bookHasNoToc: true,
    );
    expect(withOverride.tocPageOverride, <int>[7, 8]);
    expect(withOverride.bookHasNoToc, isTrue);
    expect(withOverride.copyWith(tocPageOverride: const <int>[]).tocPageOverride,
        isEmpty);
    // 默认值保持老行为。
    expect(base.tocPageOverride, isNull);
    expect(base.bookHasNoToc, isFalse);
  });
}
