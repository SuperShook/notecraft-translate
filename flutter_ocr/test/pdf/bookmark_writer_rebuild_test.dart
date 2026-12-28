// rebuildOutline 语义的回归门：重建模式**只写我们的树**，不回写原有书签。
//
// 钉住的是一个真 bug（会写进用户的书）：输入自带 /Outlines 的书，调用方按
// 「输入有书签」传 rebuildOutline: true，而旧实现把「pdfium 读回来的原有 N 条」
// 和「我们的 N 条」拼在一起写，于是写出 2N 条重复书签（实测 book3_bookmarked.pdf
// 写出 108 条，应为 54）。那套读取-重写机制是为旧写入库（Syncfusion 会把原有最后
// 一个同级书签的 /Dest 写坏）擦屁股的，写入层换成 pdf_document 的增量追加后，
// 原 /Outlines 的字典根本不进写路径，它就没有存在理由了。
//
// 夹具纯手工造（极小经典 xref 表 PDF），读回走 pdf_document 自带的 /Outlines
// 读器：**不依赖 pdfium、不读真书**。真书验收在 ocr_test/bin/pdf_outline_e2e.dart。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter_ocr/pdf/bookmark_writer.dart';
import 'package:flutter_ocr/pdf/pdf_outline_writer.dart';
import 'package:flutter_ocr/toc/toc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_document/pdf_document.dart' as pd;

// ------------------------------------------------------------------ 夹具

/// 经典 xref 表的 PDF：对象号 = 下标 + 1，catalog 是 1 号。
Uint8List _pdf(List<String> bodies) {
  final out = BytesBuilder(copy: false);
  out.add(ascii.encode('%PDF-1.7' + '\n'));
  final offsets = <int>[];
  for (var i = 0; i < bodies.length; i++) {
    offsets.add(out.length);
    out.add(
      ascii.encode((i + 1).toString() + ' 0 obj' + '\n' + bodies[i] + '\nendobj\n'),
    );
  }
  final xrefAt = out.length;
  out.add(ascii.encode('xref\n0 ' + (bodies.length + 1).toString() + '\n'));
  out.add(ascii.encode('0000000000 65535 f \n'));
  for (final offset in offsets) {
    out.add(ascii.encode(offset.toString().padLeft(10, '0') + ' 00000 n \n'));
  }
  out.add(
    ascii.encode(
      'trailer\n<< /Size ' +
          (bodies.length + 1).toString() +
          ' /Root 1 0 R >>\nstartxref\n' +
          xrefAt.toString() +
          '\n%%EOF\n',
    ),
  );
  return out.takeBytes();
}

/// 3 页 + 两条顶层书签（Existing-A -> p1、Existing-B -> p2）。
Uint8List _bookmarkedPdf() => _pdf(<String>[
      '<< /Type /Catalog /Pages 2 0 R /Outlines 6 0 R >>',
      '<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 >>',
      for (var i = 0; i < 3; i++)
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 210 420] /Resources << >> >>',
      '<< /Type /Outlines /First 7 0 R /Last 8 0 R /Count 2 >>',
      '<< /Title (Existing-A) /Parent 6 0 R /Next 8 0 R /Dest [3 0 R /Fit] >>',
      '<< /Title (Existing-B) /Parent 6 0 R /Prev 7 0 R /Dest [4 0 R /Fit] >>',
    ]);

/// 同样的 3 页，但没有 /Outlines。
Uint8List _plainPdf() => _pdf(<String>[
      '<< /Type /Catalog /Pages 2 0 R >>',
      '<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 >>',
      for (var i = 0; i < 3; i++)
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 210 420] /Resources << >> >>',
    ]);

/// 「从该书 /Outlines 解析出来的那两条」——标题/目标页与夹具逐字一致。
final List<TocNode> _fromOutline = <TocNode>[
  TocNode('Existing-A', 1, page: 1),
  TocNode('Existing-B', 1, page: 2),
];

/// 另一套目录页解析结果（来自目录页，不是来自 /Outlines）。
final List<TocNode> _fromTocPage = <TocNode>[
  TocNode('第一章 导论', 1, page: 1),
  TocNode('第二章 方法', 1, page: 3),
];

// ------------------------------------------------------------- 读回工具

List<({String title, int level, int page})> _readBack(Uint8List bytes) {
  final doc = pd.PdfDocument.open(bytes);
  final out = <({String title, int level, int page})>[];
  void walk(List<pd.PdfOutlineItem> items, int level) {
    for (final it in items) {
      out.add((title: it.title, level: level, page: it.destination?.pageIndex ?? -1));
      walk(it.children, level + 1);
    }
  }

  walk(pd.PdfOutline.of(doc).items, 1);
  return out;
}

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('bm_rebuild_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  /// 写一次，返回（读回来的书签, 写回结果）。
  ({List<({String title, int level, int page})> back, BookmarkWriteResult result})
      write(
    Uint8List input, {
    required List<TocNode> roots,
    required bool rebuild,
    String? tocSource,
    List<TocLinkPlan>? linkOverrides,
    String tag = 'x',
  }) {
    final inPath = tmp.path + Platform.pathSeparator + tag + '_in.pdf';
    final outPath = tmp.path + Platform.pathSeparator + tag + '_out.pdf';
    File(inPath).writeAsBytesSync(input);
    final result = writeBookmarksAndLinks(
      inputPath: inPath,
      outputPath: outPath,
      roots: roots,
      spansByPage: const <Object?>[],
      pageCount: 3,
      rebuildOutline: rebuild,
      tocSource: tocSource,
      linkOverrides: linkOverrides,
    );
    return (back: _readBack(File(outPath).readAsBytesSync()), result: result);
  }

  test('真 bug 现场：已有 2 条书签 + 条目来自同一份 /Outlines + 重建 '
      '-> 只写 2 条（改前是 2 + 2 = 4 条重复）', () {
    final w = write(
      _bookmarkedPdf(),
      roots: _fromOutline,
      rebuild: true,
      tocSource: 'outline',
      tag: 'repro',
    );

    // 修复前：这条会是 4（原有 2 条读回来拼上我们的 2 条）。
    expect(w.back.length, 2, reason: '重建模式不得回写原有书签');
    expect(w.back.map((b) => b.title).toList(), <String>['Existing-A', 'Existing-B']);
    expect(w.back.map((b) => b.page).toList(), <int>[0, 1]);
    // 标题不重复（重复书签就是用户看到的那 108 条）
    expect(w.back.map((b) => b.title).toSet().length, w.back.length);
    expect(w.result.bookmarksWritten, 2);
    expect(w.result.bookmarks.length, 2);
    // 已废弃字段恒 0
    expect(w.result.rebuiltExisting, 0);
    // warnings 说清"这是重写"
    expect(
      w.result.warnings.any((s) => s.contains('输入已含 2 条书签') && s.contains('重写而非新增')),
      isTrue,
      reason: 'warnings=' + w.result.warnings.toString(),
    );
  });

  test('重建 + 条目来自目录页：清掉原有 N 条，只写我们的（不保留发行方旧书签）', () {
    final w = write(
      _bookmarkedPdf(),
      roots: _fromTocPage,
      rebuild: true,
      tocSource: 'toc_page',
      tag: 'tocpage_rebuild',
    );
    expect(w.back.length, 2);
    expect(w.back.map((b) => b.title).toList(), <String>['第一章 导论', '第二章 方法']);
    expect(w.back.map((b) => b.page).toList(), <int>[0, 2]);
    // 不是重写：不该有那条提示
    expect(w.result.warnings.any((s) => s.contains('/Outlines')), isFalse);
  });

  test('回归：追加（默认）+ 有书签输入 = 原有 N 条 + 我们 M 条，行为不变', () {
    final w = write(
      _bookmarkedPdf(),
      roots: _fromTocPage,
      rebuild: false,
      tocSource: 'outline',
      tag: 'append',
    );
    expect(w.back.length, 4);
    expect(
      w.back.map((b) => b.title).toList(),
      <String>['Existing-A', 'Existing-B', '第一章 导论', '第二章 方法'],
    );
    // 原有条目的目标页一字不动 —— 这正是旧写入库（Syncfusion）在"向已有
    // /Outlines 追加"时写坏**最后一个同级书签 /Dest** 的地方（封底 -> Ł）。
    // 现在是增量追加，只改根字典的 /Last//Count 和上一条的 /Next，不动 /Dest。
    expect(w.back.map((b) => b.page).toList(), <int>[0, 1, 0, 2]);
    expect(w.result.bookmarksWritten, 2, reason: 'bookmarksWritten 只算我们这 M 条');
    expect(w.result.warnings.any((s) => s.contains('追加而非新增')), isTrue);
  });

  test('回归：无书签输入 + 追加 = 只有我们的 N 条', () {
    final w = write(_plainPdf(), roots: _fromTocPage, rebuild: false, tag: 'plain_append');
    expect(w.back.length, 2);
    expect(w.back.map((b) => b.title).toList(), <String>['第一章 导论', '第二章 方法']);
    expect(w.result.bookmarksWritten, 2);
    expect(w.result.warnings.any((s) => s.contains('/Outlines')), isFalse);
  });

  test('回归：无书签输入 + 重建 = 只有我们的 N 条（本来就对）', () {
    final w = write(
      _plainPdf(),
      roots: _fromTocPage,
      rebuild: true,
      tocSource: 'toc_page',
      tag: 'plain_rebuild',
    );
    expect(w.back.length, 2);
    expect(w.result.bookmarksWritten, 2);
    expect(w.result.rebuiltExisting, 0);
  });

  test('tocSource 不传时不提示（不改变默认行为）', () {
    final w = write(_bookmarkedPdf(), roots: _fromOutline, rebuild: true, tag: 'nosource');
    expect(w.back.length, 2, reason: '重建语义与是否传 tocSource 无关');
    expect(w.result.warnings.any((s) => s.contains('/Outlines')), isFalse);
  });

  test('countOutlineItems 数的是整棵树（含子项），无书签 = 0', () {
    expect(countOutlineItems(_bookmarkedPdf()), 2);
    expect(countOutlineItems(_plainPdf()), 0);
  });

  test('linkOverrides 空表：A 模式零内链，且不碰 planTocLinks', () {
    final w = write(
      _plainPdf(),
      roots: _fromTocPage,
      rebuild: true,
      linkOverrides: <TocLinkPlan>[],
      tag: 'manual_a',
    );
    expect(w.result.linksWritten, 0);
    expect(w.result.links, isEmpty);
    expect(w.result.pageMapSource, PageMapSource.external);
    expect(w.back.length, 2, reason: '书签照写');
  });

  test('linkOverrides 有值：B 模式直接用外部计划，不自动找目录页', () {
    final plan = TocLinkPlan(
      fromPageIndex: 0,
      rect: Rect.fromLTWH(10, 10, 100, 20),
      targetPageIndex: 2,
      title: '第一章 导论',
      lineBboxPx: <double>[20, 30, 300, 45],
    );
    final w = write(
      _plainPdf(),
      roots: _fromTocPage,
      rebuild: true,
      linkOverrides: <TocLinkPlan>[plan],
      tag: 'manual_b',
    );
    expect(w.result.linksWritten, 1);
    expect(w.result.links.single.targetPageIndex, 2);
    expect(w.result.pageMapSource, PageMapSource.external);
    expect(w.back.length, 2);
  });

  test('linkOverrides 为 null：老路径一字不变（零回归）', () {
    final w = write(_plainPdf(), roots: _fromTocPage, rebuild: true, tag: 'null_override');
    expect(w.result.pageMapSource, isNot(PageMapSource.external));
    expect(w.result.linksWritten, 0);
  });
}
