// 从 runs 生成 HTML：颜色/字号/上下标都要出现在结果里。
//
// 关键断言：**上标 run 的 HTML 必须是 <sup>2</sup>**（原文 2 + 上标标记），
// 而不是把显示层的 U+00B2 字符抄进去 —— 前者粘到 Word 是真上标，
// 后者只是一个依赖字体的字符。
import 'dart:ui' as ui;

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
    '<html><head><style>'
            '.k-red{color:#cc0000}'
            '.k-big{font-size:2em}'
            '</style></head><body>' +
        body +
        '</body></html>',
    basePath: 'OEBPS/ch1.xhtml',
    resolveHref: resolveHref,
  ),
  paper: PageSize.ebook,
  typo: EbookTypo.forLanguage('zh'),
  colors: _colors,
  imageLoader: (String p) async => null,
);

TextItem _only(ChapterLayout l) =>
    l.pages.first.items.whereType<TextItem>().first;

void main() {
  test('上标生成真 sup 标签，而不是 Unicode 字符', () async {
    final laid = await _lay('<p>E = mc<sup>2</sup></p>');
    final String html = htmlFromTextItem(_only(laid));
    expect(
      html.contains('<sup>2</sup>'),
      isTrue,
      reason: '必须是原文 2 加 sup 标签；若出现上标字符说明取错了显示文本',
    );
    expect(html.contains('²'), isFalse, reason: '不允许把 U+00B2 抄进富文本');
  });

  test('下标生成真 sub 标签', () async {
    final laid = await _lay('<p>H<sub>2</sub>O</p>');
    final String html = htmlFromTextItem(_only(laid));
    expect(html.contains('<sub>2</sub>'), isTrue);
  });

  test('颜色以 CSS color 输出', () async {
    final laid = await _lay('<p><span class="k-red">红</span>字</p>');
    final String html = htmlFromTextItem(_only(laid));
    expect(html.contains('color:#cc0000'), isTrue);
  });

  test('字号以 pt 输出', () async {
    final laid = await _lay('<p class="k-big">大字</p>');
    final String html = htmlFromTextItem(_only(laid));
    expect(html.contains('font-size:'), isTrue);
    expect(html.contains('pt'), isTrue);
  });

  test('粗体/斜体输出对应 CSS', () async {
    final laid = await _lay('<p><b>粗</b><i>斜</i></p>');
    final String html = htmlFromTextItem(_only(laid));
    expect(html.contains('font-weight:bold'), isTrue);
    expect(html.contains('font-style:italic'), isTrue);
  });

  test('HTML 特殊字符被转义', () async {
    final laid = await _lay('<p>a &lt; b &amp; c</p>');
    final String html = htmlFromTextItem(_only(laid));
    expect(html.contains('&lt;'), isTrue);
    expect(html.contains('&amp;'), isTrue);
  });

  test('表格命中后，普通选区通道不应再次输出单元格碎片', () async {
    final laid = await _lay(
      '<table><tr><td>cell-a</td><td>cell-b</td></tr></table>',
    );
    final page = laid.pages.first;
    final TableItem table = page.items.whereType<TableItem>().first;
    final ui.Rect box = ui.Rect.fromLTWH(
      table.x + page.contentOrigin.dx,
      table.y + page.contentOrigin.dy,
      table.width,
      table.height,
    );

    final String looseCells = htmlFromSelectionOnPage(page, <ui.Rect>[box]);

    expect(
      looseCells,
      isEmpty,
      reason: '整张表由 <table> 通道输出，不能再从 TextItem 输出单元格',
    );
  });

  test('弹窗整表复制同时生成 HTML 表格和 TSV 纯文本', () {
    final ChapterContent content = parseChapterHtml(
      '<html><body><table><tr><td>cell-a</td><td>cell-b</td></tr></table></body></html>',
      basePath: 'OEBPS/ch1.xhtml',
      resolveHref: resolveHref,
    );
    final TableData table = content.blocks
        .firstWhere((Block b) => b.kind == BlockKind.table)
        .table!;

    expect(htmlFromTableData(table), contains('<table'));
    expect(plainTextFromTableData(table), 'cell-a\tcell-b\n');
  });
}
