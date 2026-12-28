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

void main() {
  test('选区复制必须带上字号（大字/小字不能变一样大）', () async {
    final laid = await layoutChapter(
      content: parseChapterHtml(
        '<html><head><style>.big{font-size:2em}.small{font-size:0.6em}</style>'
            '</head><body><p class="big">大字</p>'
            '<p class="small">小字</p></body></html>',
        basePath: 'OEBPS/ch1.xhtml',
        resolveHref: resolveHref,
      ),
      paper: PageSize.ebook,
      typo: EbookTypo.forLanguage('zh'),
      colors: _colors,
      imageLoader: (String p) async => null,
    );
    final page = laid.pages.first;
    final items = page.items.whereType<TextItem>().toList();
    final big = items.firstWhere((t) => t.text.contains('大字'));
    final small = items.firstWhere((t) => t.text.contains('小字'));
    expect(big.specSize, greaterThan(small.specSize * 2),
        reason: '2em 与 0.6em 的字号必须差出一截');
    final Rect box = Rect.fromLTWH(
      page.contentOrigin.dx,
      page.contentOrigin.dy,
      page.size.width,
      page.size.height,
    );
    final String html = htmlFromSelectionOnPage(page, <Rect>[box]);
    // ignore: avoid_print
    print('SEL-FONT=' + (html.length > 160 ? html.replaceAll('<', ' ').substring(0, 160) : html.replaceAll('<', ' ')));
    expect(html.contains('font-size:'), isTrue, reason: '必须有字号');
    expect(html.contains(big.specSize.toStringAsFixed(2)), isTrue,
        reason: '大字的字号要在 HTML 里出现');
    expect(html.contains(small.specSize.toStringAsFixed(2)), isTrue,
        reason: '小字的字号也要在 HTML 里出现');
  });
}