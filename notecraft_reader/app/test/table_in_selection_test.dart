// 选区命中表格：必须输出真 <table>，而不是几行文字。
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' show Rect;
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/reader/clipboard/rich_html.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

Future<ChapterLayout> _lay(String body) => layoutChapter(
      content: parseChapterHtml(
        '<html><body>' + body + '</body></html>',
        basePath: 'OEBPS/ch1.xhtml',
        resolveHref: resolveHref,
      ),
      paper: PageSize.ebook,
      typo: EbookTypo.forLanguage('zh'),
      colors: _colors,
      imageLoader: (String p) async => null,
    );

const String _tableHtml = '<table>'
    '<tr><th>列一</th><th>列二</th></tr>'
    '<tr><td>数据1</td><td>数据2</td></tr>'
    '</table>';

void main() {
  test('框住整张表 => 出真 table 标签，且含 th', () async {
    final laid = await _lay(_tableHtml);
    final page = laid.pages.first;
    final tbl = page.items.whereType<TableItem>().first;
    final Rect box = Rect.fromLTWH(
      tbl.x + page.contentOrigin.dx - 2,
      tbl.y + page.contentOrigin.dy - 2,
      tbl.width + 4,
      tbl.height + 4,
    );
    final String html = htmlFromTablesHit(page, <Rect>[box]);
    // ignore: avoid_print
    print('TBL-HTML=' + (html.length > 120 ? html.substring(0, 120) : html));
    expect(html.contains('<table'), isTrue, reason: '必须是真 table');
    expect(html.contains('<th'), isTrue, reason: '表头要用 th');
    expect(html.contains('列一'), isTrue);
  });

  test('没框住表格 => 不输出 table', () async {
    final laid = await _lay(_tableHtml);
    final page = laid.pages.first;
    final String html = htmlFromTablesHit(
        page, <Rect>[const Rect.fromLTWH(0, 0, 5, 5)]);
    expect(html, isEmpty);
  });
}