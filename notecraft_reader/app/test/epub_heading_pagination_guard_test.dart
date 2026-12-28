// Regression for The Red Dream chapter-opener pagination:
//  - epigraph paragraphs are quote-kind flow text, not headings; the short
//    attribution must stay with the opening line instead of jumping to a new
//    page and leaving almost the whole page blank;
//  - heading widow prevention measures real points (spec.lineHeight is already
//    line box height), so an h2 following an intro paragraph is not treated as
//    taller than an entire A4 page.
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

ChapterContent _parse(String body, [String css = '']) => parseChapterHtml(
  '<html><head><style>$css</style></head><body>$body</body></html>',
  basePath: 'OEBPS/text/opener.xhtml',
  resolveHref: resolveHref,
);

Future<ChapterLayout> _layout(ChapterContent c) => layoutChapter(
  content: c,
  paper: PageSize.a4,
  typo: EbookTypo.forLanguage(null)
      .copyWith(bodySize: 18, latinFontFamily: null),
  colors: _colors,
  imageLoader: (String p) async => null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('epigraph attribution stays on opener with quote and following body flows on same page', () async {
    final StringBuffer body = StringBuffer(
      '<h1>Chapter 1<br/>From Turning Point to Turning Point</h1>',
    );
    body.write(
      '<blockquote class="extract"><p>Now people suddenly think we are lovable!</p>'
      '<p class="right"><i>—Senior official, Boao Forum, April 2009</i></p></blockquote>',
    );
    final String filler = List<String>.filled(
      45,
      'continuation words',
    ).join(' ');
    body.write(
      '<p>Beijing: opening body paragraph that should continue immediately below the epigraph instead of leaving the opener almost entirely empty. $filler</p>',
    );
    final ChapterContent c = _parse(
      body.toString(),
      '.extract{page-break-inside:avoid;margin:.625em 0 .625em 1.25em}',
    );
    final ChapterLayout l = await _layout(c);
    final LaidOutPage first = l.pages.first;
    final List<TextItem> firstTexts = first.items
        .whereType<TextItem>()
        .toList();
    final List<String> texts = firstTexts
        .map((TextItem t) => t.text.replaceAll('\u200b', ''))
        .toList();
    expect(texts, contains('Now people suddenly think we are lovable!'));
    expect(
      texts,
      contains('—Senior official, Boao Forum, April 2009'),
      reason: 'attribution is an ordinary quote paragraph, not a heading widow to defer',
    );
    expect(
      texts.any((String t) => t.startsWith('Beijing: opening body paragraph')),
      isTrue,
      reason:
          'body must start on the chapter opener once heading and epigraph fit',
    );
    final TextItem attribution = firstTexts.singleWhere(
      (TextItem t) => t.text.startsWith('—Senior'),
    );
    final TextItem opener = firstTexts.singleWhere(
      (TextItem t) => t.text.startsWith('Now people'),
    );
    final TextItem following = firstTexts.singleWhere(
      (TextItem t) => t.text.startsWith('Beijing: opening'),
    );
    expect(attribution.y, greaterThan(opener.y));
    expect(following.y, greaterThan(attribution.y));
    expect(
      following.y + following.height,
      lessThanOrEqualTo(first.size.height + 0.01),
    );
  });

  test('heading after intro paragraph uses real point height and stays with following content', () async {
    final ChapterContent c = _parse(
      '<p>Short opening paragraph before a section heading.</p>'
      '<h2>Next Section</h2><p>Following body text on the same page.</p>',
    );
    final ChapterLayout l = await _layout(c);
    expect(
      l.pages,
      hasLength(1),
      reason: 'heading + following text fit easily below one intro paragraph',
    );
    final List<String> order = l.pages.single.items
        .whereType<TextItem>()
        .map((TextItem t) => t.text.replaceAll('\u200b', ''))
        .toList();
    expect(
      order.indexOf('Next Section'),
      greaterThan(
        order.indexWhere((String t) => t.startsWith('Short opening')),
      ),
    );
    expect(
      order.indexOf('Following body text on the same page.'),
      greaterThan(order.indexOf('Next Section')),
    );
  });
}
