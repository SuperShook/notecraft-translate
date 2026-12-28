import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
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

void main() {
  test('表格单元格底色探针', () async {
    final Archive arc = ZipDecoder().decodeBytes(
        File(r'H:\DSH workspace\css-lab\css-lab.epub').readAsBytesSync());
    ArchiveFile? f;
    for (final ArchiveFile a in arc.files) {
      if (a.name.endsWith('ch05.xhtml')) f = a;
    }
    final String html = utf8.decode(f!.content as List<int>);
    final ChapterContent c = parseChapterHtml(html,
        basePath: 'OEBPS/ch05.xhtml', resolveHref: resolveHref);
    // 解析层：表块里的 TableData 有没有 isHeader
    for (final Block b in c.blocks) {
      if (b.kind == BlockKind.table && b.table != null) {
        for (final TableRow r in b.table!.rows) {
          for (final TableCell tc in r.cells) {
            // ignore: avoid_print
            print('CELL th=' +
                tc.isHeader.toString() +
                ' bg=' +
                (tc.bgArgb?.toRadixString(16) ?? 'null') +
                ' text=' +
                tc.plainText);
          }
        }
      }
    }
    final ChapterLayout laid = await layoutChapter(
      content: c,
      paper: PageSize.ebook,
      typo: EbookTypo.forLanguage('zh'),
      colors: _colors,
      imageLoader: (String p) async => null,
      sizeLoader: (String p) async => (300.0, 200.0),
    );
    for (final page in laid.pages) {
      for (final it in page.items) {
        if (it is TextItem && it.isTableCell) {
          // ignore: avoid_print
          print('ITEM row=' +
              (it.cellRow?.toString() ?? '-') +
              ' hdr=' +
              it.isTableHeader.toString() +
              ' x=' +
              it.x.toStringAsFixed(1) +
              ' availW=' +
              it.availW.toStringAsFixed(1) +
              ' text=' +
              it.text);
        }
      }
    }
  });
}