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
  test('ch06 排版', () async {
    final Archive arc = ZipDecoder().decodeBytes(
        File(r'H:\DSH workspace\css-lab\css-lab.epub').readAsBytesSync());
    ArchiveFile? f;
    for (final ArchiveFile a in arc.files) {
      if (a.name.endsWith('ch06.xhtml')) f = a;
    }
    final String html = utf8.decode(f!.content as List<int>);
    final ChapterContent c = parseChapterHtml(html,
        basePath: 'OEBPS/ch06.xhtml', resolveHref: resolveHref);
    // 模拟生产：sizeLoader 从 zip 读图头；这里给一个固定尺寸（图是 300x200）。
    int calls = 0;
    final ChapterLayout laid = await layoutChapter(
      content: c,
      paper: PageSize.ebook,
      typo: EbookTypo.forLanguage('zh'),
      colors: _colors,
      imageLoader: (String p) async => null,
      sizeLoader: (String p) async {
        calls++;
        return (300.0, 200.0);
      },
    );
    final Map<String, int> kinds = <String, int>{};
    for (final page in laid.pages) {
      for (final it in page.items) {
        final String k = it.runtimeType.toString();
        kinds[k] = (kinds[k] ?? 0) + 1;
      }
    }
    // ignore: avoid_print
    print('SIZE-CALLS=' + calls.toString());
    // ignore: avoid_print
    print('ITEMS=' + kinds.toString());
    expect(kinds.keys.any((k) => k.contains('Image')), isTrue,
        reason: '排版结果里必须有 ImageItem 或 MissingImageItem');
  });
}