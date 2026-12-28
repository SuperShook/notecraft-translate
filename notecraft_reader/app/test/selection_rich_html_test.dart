// 选区富文本：选中的是红字，复制出来就得是红字。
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
        '<html><head><style>.k-red{color:#cc0000}</style></head><body>' +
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

void main() {
  test('sliceRuns 只切出指定范围，样式保留', () async {
    final laid = await _lay('<p>黑<span class="k-red">红</span>黑</p>');
    final it = laid.pages.first.items.whereType<TextItem>().first;
    final runs = it.runs;
    int at = 0;
    int redStart = -1;
    int redEnd = -1;
    for (final r in runs) {
      if (r.colorArgb == 0xFFCC0000) {
        redStart = at;
        redEnd = at + r.text.length;
        break;
      }
      at += r.text.length;
    }
    expect(redStart, greaterThanOrEqualTo(0), reason: '解析后应有红字 run');
    final sliced = sliceRuns(runs, redStart, redEnd);
    final String html = htmlFromRuns(sliced);
    expect(html.contains('color:#cc0000'), isTrue, reason: '切出来的片段必须带原色');
    expect(html.contains('黑'), isFalse, reason: '范围外的字不能被带进来');
  });

  test('按选区矩形生成 HTML：只覆盖被框到的字', () async {
    final laid = await _lay('<p>第一行文字</p><p>第二行文字</p>');
    final page = laid.pages.first;
    final it = page.items.whereType<TextItem>().first;
    // 首行缩进之后，首字在物理片段 dx 的右侧；选区矩形必须框到真实字形。
    final TextPaintFragment piece = it.paintFragments.first;
    final Rect box = Rect.fromLTWH(
      it.x + piece.dx + page.contentOrigin.dx,
      it.y + piece.dy + page.contentOrigin.dy,
      2 * 17.5 + 0.5,
      piece.painter.height,
    );
    final String html = htmlFromSelectionOnPage(page, <Rect>[box]);
    expect(html, isNotEmpty);
    expect(html.contains('第一'), isTrue, reason: '应含被框住的字');
    expect(html.contains('第二行'), isFalse, reason: '框外的段落不该进来');
  });
}