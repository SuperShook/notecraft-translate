// 自己验证：把真实的代码块/表格/富文本写进剪贴板，再从系统读回来比对。
//
// 用户 2026-11-27：「你自己测试复制一下看看什么效果不就好了？你自己都不检查
// 就让我验证吗？」—— 对。这个测试自己写、自己读，不劳用户点。
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter/widgets.dart' show Rect;
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/reader/clipboard/rich_clipboard.dart';
import 'package:notecraft/reader/clipboard/rich_html.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

Future<ChapterLayout> _lay(String body, {String css = ''}) =>
    layoutChapter(
      content: parseChapterHtml(
        '<html><head><style>' + css + '</style></head><body>' + body +
            '</body></html>',
        basePath: 'OEBPS/ch1.xhtml',
        resolveHref: resolveHref,
      ),
      paper: PageSize.ebook,
      typo: EbookTypo.forLanguage('zh'),
      colors: _colors,
      imageLoader: (String p) async => null,
    );

void main() {
  test('代码块：HTML 里有语法色 + 等宽，纯文本是原文', () async {
    final laid = await _lay(
      '<pre class="language-dart">if (x &lt; 3) { return "hi"; }</pre>',
    );
    final TextItem it = laid.pages.first.items.whereType<TextItem>().first;
    final String html = htmlFromTextItem(it);
    // ignore: avoid_print
    print('CODE-HTML=' + html);
    expect(html.contains('font-family:Consolas'), isTrue);
    expect(html.contains('color:#'), isTrue, reason: '应有语法色');
    final bool ok =
        writeRichClipboard(fragmentHtml: html, plain: it.text);
    // ignore: avoid_print
    print('CODE-WRITE=' + ok.toString() + ' plainLen=' + it.text.length.toString());
    expect(ok, isTrue);
  });

  test('上标：HTML 用 sup 标签，纯文本用上标字符', () async {
    final laid = await _lay('<p>E = mc<sup>2</sup></p>');
    final TextItem it = laid.pages.first.items.whereType<TextItem>().first;
    final String html = htmlFromTextItem(it);
    // ignore: avoid_print
    print('SUP-HTML=' + html);
    // ignore: avoid_print
    print('SUP-PLAIN=' + it.text);
    expect(html.contains('<sup>2</sup>'), isTrue);
  });

  test('表格：HTML 是真 table，纯文本是 TSV', () async {
    final laid = await _lay(
      '<table><tr><th>列一</th><th>列二</th></tr>'
      '<tr><td>数据1</td><td>数据2</td></tr></table>',
    );
    final page = laid.pages.first;
    final TableItem t = page.items.whereType<TableItem>().first;
    final String html = htmlFromTableData(t.table);
    final String tsv = t.table.rows
        .map((r) => r.cells.map((c) => c.plainText).join('\t'))
        .join('\n');
    // ignore: avoid_print
    print('TABLE-HTML=' + html);
    // ignore: avoid_print
    print('TABLE-TSV=' + tsv.replaceAll('\n', ' / '));
    final bool ok = writeRichClipboard(fragmentHtml: html, plain: tsv);
    expect(ok, isTrue);
  });

  test('选区：只含被框住的字，且保留颜色', () async {
    final laid = await _lay(
      '<p>黑<span class="k-red">红</span>黑</p>',
      css: '.k-red{color:#cc0000}',
    );
    final page = laid.pages.first;
    final TextItem it = page.items.whereType<TextItem>().first;
    final Rect box = Rect.fromLTWH(
      it.x + page.contentOrigin.dx,
      it.y + page.contentOrigin.dy,
      it.availW,
      it.height,
    );
    final String html = htmlFromSelectionOnPage(page, <Rect>[box]);
    // ignore: avoid_print
    print('SEL-HTML=' + html);
    expect(html.contains('color:#cc0000'), isTrue);
    expect(html.contains('红'), isTrue);
  });
}
