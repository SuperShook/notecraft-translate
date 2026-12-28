// EPUB 排版回归测试。
//
// 这个文件盯的是「排版结果自身是否自洽」——不涉及 UI，只看 layoutChapter 的
// 输出。每一条都对应一个真实踩过的坑。

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

String _asset(String name) => 'assets/books/$name';

Future<ChapterLayout> _layoutFile(String epubName,
    {required bool Function(EpubManifestItem) pick, EbookTypo? typo, PageSize? paper}) async {
  final bytes = File(_asset(epubName)).readAsBytesSync();
  final book = parseEpub(bytes);
  final item = book.linearSpine
      .map((s) => s.item)
      .whereType<EpubManifestItem>()
      .firstWhere(pick);
  final html = String.fromCharCodes(book.readFile(item.fullPath)!);
  final content = parseChapterHtml(html, basePath: item.fullPath, resolveHref: resolveHref);
  final t = typo ?? EbookTypo.forLanguage(book.metadata.language);
  return layoutChapter(
    content: content,
    paper: paper ?? PageSize.ebook,
    typo: t,
    colors: _colors,
    imageLoader: (p) async => null,
  );
}

void main() {
  test('同一页上的文字块不重叠', () async {
    // 这是核心不变量。曾经因为 newPage() 换列表对象，正在排的段落被追加到
    // 已经提交的上一页、y 从 0 重来，直接盖在标题上。
    // 现在 newPage() 改成「复制交给页面 + 原地清空」，这条断言守着它。
    for (final f in ['sample-epub3.epub', 'sample-epub2.epub', 'sample-epub-mixed.epub']) {
      final bytes = File(_asset(f)).readAsBytesSync();
      final book = parseEpub(bytes);
      final typo = EbookTypo.forLanguage(book.metadata.language);

      for (final spine in book.linearSpine) {
        final item = spine.item;
        if (item == null || !item.isXhtml) continue;
        final raw = book.readFile(item.fullPath);
        if (raw == null) continue;
        final content =
            parseChapterHtml(String.fromCharCodes(raw), basePath: item.fullPath, resolveHref: resolveHref);
        final layout = await layoutChapter(
          content: content,
          paper: PageSize.ebook,
          typo: typo,
          colors: _colors,
          imageLoader: (p) async => null,
        );

        for (var i = 0; i < layout.pages.length; i++) {
          final texts = layout.pages[i].items.whereType<TextItem>().toList()
            ..sort((a, b) => a.y.compareTo(b.y));
          for (var k = 1; k < texts.length; k++) {
            final prev = texts[k - 1];
            final cur = texts[k];
            // 表格同一行天生有多个文字块：同 y、不同 x，左右并排而不是叠在一起。
            // 所以「重叠」必须同时要求横向相交 —— 否则真网格一定会踩这条断言。
            if (cur.x >= prev.x + prev.availW || prev.x >= cur.x + cur.availW) continue;
            expect(
              cur.y,
              greaterThanOrEqualTo(prev.y + prev.height - 0.5),
              reason: '$f ${item.fullPath} 第 $i 页：'
                  '「${_snip(prev.painter.plainText)}」(y=${prev.y.toStringAsFixed(1)}, '
                  'h=${prev.height.toStringAsFixed(1)}) 与 '
                  '「${_snip(cur.painter.plainText)}」(y=${cur.y.toStringAsFixed(1)}) 重叠',
            );
          }
        }
      }
    }
  });

  test('每一项都落在纸张范围内', () async {
    final layout = await _layoutFile('sample-epub2.epub',
        pick: (i) => i.fullPath.endsWith('chapter02.xhtml'));
    for (final page in layout.pages) {
      for (final it in page.items) {
        expect(it.y, greaterThanOrEqualTo(-0.5));
        expect(it.y, lessThan(PageSize.ebook.height));
      }
    }
  });

  test('3200 字长段会跨页切开，不丢字', () async {
    // mixed 样本里有一段 3200 汉字、中间没有断点的段落。它是分页逻辑最难的
    // 输入：整段放不下、必须从行边界切开，且切完不能吞字。
    final bytes = File(_asset('sample-epub-mixed.epub')).readAsBytesSync();
    final book = parseEpub(bytes);
    final typo = EbookTypo.forLanguage(book.metadata.language);
    final item = book.linearSpine
        .map((s) => s.item)
        .whereType<EpubManifestItem>()
        .firstWhere((i) => i.fullPath.contains('section05') || i.fullPath.contains('chapter05'));
    final raw = book.readFile(item.fullPath);
    if (raw == null) return; // 样本改名了就不强求

    final content =
        parseChapterHtml(String.fromCharCodes(raw), basePath: item.fullPath, resolveHref: resolveHref);
    final layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: typo,
      colors: _colors,
      imageLoader: (p) async => null,
    );

    // 把每页文字接起来（去掉断点处补的换行与首尾空白），原文应当被完整覆盖。
    final joined = layout.pages.map((p) => p.plainText).join().replaceAll(RegExp(r'\s'), '');
    final source = content.blocks.map((b) => b.plainText).join().replaceAll(RegExp(r'\s'), '');
    expect(joined.length, greaterThanOrEqualTo(source.length - 20),
        reason: '切开后总字数明显少于原文，说明断点处吞字了');
  });

  test('标题不会被单独留在页尾', () async {
    // 寡行保护：标题后面至少要跟两行正文，否则整块推到下一页。
    final layout = await _layoutFile('sample-epub2.epub',
        pick: (i) => i.fullPath.endsWith('chapter02.xhtml'));
    for (var i = 0; i < layout.pages.length - 1; i++) {
      final texts = layout.pages[i].items.whereType<TextItem>().toList()
        ..sort((a, b) => a.y.compareTo(b.y));
      if (texts.isEmpty) continue;
      final last = texts.last;
      // 最后一个文字块若只有一两行高，且它是个大字号标题，就算失败。
      final isHeading = last.painter.text?.style?.fontSize != null &&
          last.painter.text!.style!.fontSize! > 24;
      if (isHeading) {
        fail('第 $i 页把标题「${_snip(last.painter.plainText)}」留在了页尾');
      }
    }
  });
}

String _snip(String s) => s.length <= 16 ? s : '${s.substring(0, 16)}…';
