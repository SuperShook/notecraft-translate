import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';

void main() {
  test('readText 真读 CSS 时 withGid 是多少', () {
    const String path =
        r'E:\书\The_Red_Dream__The_Chinese_Communist_Party_and_the_Financial_Deterioration_of_China_(Carl_E._Walter)_(Z-Library).epub';
    final File f = File(path);
    if (!f.existsSync()) {
      // ignore: avoid_print
      print('SKIP');
      return;
    }
    final EpubBook book = parseEpub(f.readAsBytesSync());
    final item = book.linearSpine
        .map((e) => e.item)
        .firstWhere((e) => e != null && e.fullPath.contains('c01.xhtml'));
    final String html = String.fromCharCodes(book.readFile(item!.fullPath)!);

    final ChapterContent a = parseChapterHtml(
      html,
      basePath: item.fullPath,
      resolveHref: (String b, String h) => h,
      readText: (String p) => null,
    );
    // ignore: avoid_print
    print('A(noCss) withGid=' +
        a.blocks.where((Block b) => b.figureGroupId != null).length.toString() +
        ' total=' + a.blocks.length.toString());

    final ChapterContent b = parseChapterHtml(
      html,
      basePath: item.fullPath,
      resolveHref: (String base, String rel) {
        final int slash = base.lastIndexOf('/');
        final String dir = slash < 0 ? '' : base.substring(0, slash + 1);
        return rel.startsWith('/') ? rel.substring(1) : dir + rel;
      },
      readText: (String p) {
        final bytes = book.readFile(p);
        return bytes == null ? null : utf8.decode(bytes, allowMalformed: true);
      },
    );
    // ignore: avoid_print
    print('B(withCss) withGid=' +
        b.blocks.where((Block x) => x.figureGroupId != null).length.toString() +
        ' total=' + b.blocks.length.toString());
    // ignore: avoid_print
    print('B warnings=' + b.warnings.take(5).toString());
  });
}