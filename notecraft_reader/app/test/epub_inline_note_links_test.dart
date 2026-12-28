// Regression for two linked-inline-image failures found in real EPUBs:
//  1. legacy Duokan <a class="duokan-footnote"><img alt="note text"> has no
//     href; note lives in alt and must still produce a clickable link rect;
//  2. standard anchors wrapping an inline image must carry href/noteRef even
//     though the visual placeholder used to drop all link metadata.
// Offsets/text layout stay intact (the existing single invisible placeholder
// remains one character; only hit metadata is added).
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/reader/epub_links.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

ChapterContent _parse(String body) => parseChapterHtml(
  '<html><body>$body</body></html>',
  basePath: 'OEBPS/text/notes.xhtml',
  resolveHref: resolveHref,
);

Future<ChapterLayout> _layout(ChapterContent c) => layoutChapter(
  content: c,
  paper: PageSize.ebook,
  typo: EbookTypo.forLanguage('zh'),
  colors: _colors,
  imageLoader: (String p) async => null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Duokan alt-only 注 image keeps note text in link metadata and yields hit rectangle', () async {
    const String alt = '迟亮：EPUB 3.1 数字出版技术研究，2018。';
    final ChapterContent c = _parse(
      '<p>正文<span>甲</span><a class="duokan-footnote"><img alt="$alt" src="../Images/note.png"/></a>后文</p>',
    );
    expect(c.blocks.length, 1);
    final TextRun pic = c.blocks.single.runs.singleWhere(
      (TextRun r) => r.imagePath != null,
    );
    expect(pic.imageText, alt);
    expect(pic.link, isTrue);
    expect(pic.noteRef, isTrue);
    expect(pic.href, startsWith(kInlineNoteHrefPrefix));
    expect(inlineNoteTextFromHref(pic.href!), alt);
    expect(
      pic.text,
      TextRun.imagePlaceholder,
      reason: 'no visible characters inserted into original text',
    );
    final ChapterLayout l = await _layout(c);
    final LaidOutPage p = l.pages.single;
    final PageLinkRect hit = p.links.singleWhere(
      (PageLinkRect l) => l.href.startsWith(kInlineNoteHrefPrefix),
    );
    expect(hit.noteRef, isTrue);
    expect(hit.rect.width, greaterThan(0));
    expect(hit.rect.height, greaterThan(0));
    expect(linkAt(p.links, hit.rect.center)?.href, hit.href);
    expect(inlineNoteTextFromHref(hit.href), alt);
    final TextItem text = p.items.whereType<TextItem>().first;
    expect(text.text.replaceAll(TextRun.imagePlaceholder, '□'), '正文甲□后文');
  });

  test('standard anchor-wrapped image carries real href and noteRef into layout links', () async {
    final ChapterContent c = _parse(
      '<p>正文<a href="#fn1"><img alt="注" src="../Images/note.png"/></a>结束</p><p id="fn1">脚注正文在这里</p>',
    );
    final TextRun pic = c.blocks.first.runs.singleWhere(
      (TextRun r) => r.imagePath != null,
    );
    expect(pic.link, isTrue);
    expect(pic.noteRef, isTrue);
    expect(pic.href, 'OEBPS/text/notes.xhtml#fn1');
    final ChapterLayout l = await _layout(c);
    final PageLinkRect hit = l.pages.single.links.singleWhere(
      (PageLinkRect l) => l.href.contains('#fn1'),
    );
    expect(hit.href, 'OEBPS/text/notes.xhtml#fn1');
    expect(hit.noteRef, isTrue);
    expect(hit.rect.width, greaterThan(0));
    expect(linkAt(l.pages.single.links, hit.rect.center)?.noteRef, isTrue);
  });

  test('ordinary inline image without anchor has no link; plain linked text remains unchanged', () async {
    final ChapterContent c = _parse(
      '<p>前<a href="https://example.com/x">链接</a><img alt="普通小图" src="../Images/x.png"/>后</p>',
    );
    final TextRun pic = c.blocks.single.runs.singleWhere(
      (TextRun r) => r.imagePath != null,
    );
    expect(pic.link, isFalse);
    expect(pic.href, isNull);
    expect(pic.noteRef, isFalse);
    final ChapterLayout l = await _layout(c);
    expect(l.pages.single.links, hasLength(1));
    expect(l.pages.single.links.single.href, 'https://example.com/x');
    expect(l.pages.single.links.single.noteRef, isFalse);
    expect(inlineNoteTextFromHref('https://example.com/x'), isNull);
  });
}
