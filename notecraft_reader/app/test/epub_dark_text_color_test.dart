import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/reader/ink/ink_display_color.dart';

const LayoutColors _darkColors = LayoutColors(
  text: ui.Color(0xFFE8E5DE),
  muted: ui.Color(0xFF99948D),
  link: ui.Color(0xFF78A9FF),
  codeBackground: ui.Color(0xFF272522),
  rule: ui.Color(0xFF504C45),
  quoteBar: ui.Color(0xFF8A8378),
  paper: ui.Color(0xFF201E1A),
);

const LayoutColors _lightColors = LayoutColors(
  text: ui.Color(0xFF111111),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
  paper: ui.Color(0xFFFFFFFF),
);

Future<ChapterLayout> _layout(LayoutColors colors) => layoutChapter(
  content: parseChapterHtml(
    '<html><body><table><tr>'
    '<td><span style="color:#111111">neutral</span></td>'
    '<td><span style="color:#cc2222">chromatic</span></td>'
    '</tr></table></body></html>',
    basePath: 'OEBPS/ch1.xhtml',
    resolveHref: resolveHref,
  ),
  paper: PageSize.ebook,
  typo: EbookTypo.forLanguage('en'),
  colors: colors,
  imageLoader: (String path) async => null,
);

TextSpan _run(LaidOutPage page, String text) {
  final TextItem item = page.items.whereType<TextItem>().firstWhere(
    (TextItem item) => item.text.contains(text),
  );
  final TextSpan root = item.painter.text! as TextSpan;
  return root.children!.whereType<TextSpan>().firstWhere(
    (TextSpan span) => span.text == text,
  );
}

void main() {
  test('dark table text uses the ink neutral mapping and preserves chromatic colors', () async {
    final ChapterLayout dark = await _layout(_darkColors);
    final LaidOutPage page = dark.pages.first;

    expect(
      _run(page, 'neutral').style?.color,
      invertBlackWhiteColor(const Color(0xFF111111)),
    );
    expect(_run(page, 'chromatic').style?.color, const Color(0xFFCC2222));
  });

  test('light table text retains author colors', () async {
    final ChapterLayout light = await _layout(_lightColors);
    final LaidOutPage page = light.pages.first;

    expect(_run(page, 'neutral').style?.color, const Color(0xFF111111));
    expect(_run(page, 'chromatic').style?.color, const Color(0xFFCC2222));
  });
}
