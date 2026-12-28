// 用**真实书 + 生产 typo** 复现「运行时 withGid=0」。
//
// 用户 2026-11-24：「你不要瞎改了，停下来和我说你为什么总是失败」。
//
// 已有测试证明：合成 XHTML 对、真实书 c08 对。但运行时 LAYOUT-GID 显示
// withGid=0。差异只可能在**参数**或**调用路径**。这个测试逐个排除。

import 'dart:io';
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

void main() {
  test('c01.xhtml 用生产 typo 排版后 anchorNoteImages 有值', () async {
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
    final ChapterContent content = parseChapterHtml(
      html,
      basePath: item.fullPath,
      resolveHref: (String b, String h) => h,
      readText: (String p) => null,
    );
    // 解析层：figure 分组有没有打上。
    final int withGid =
        content.blocks.where((Block b) => b.figureGroupId != null).length;
    // ignore: avoid_print
    print('PARSE withGid=$withGid total=${content.blocks.length}');
    final int? figBlock = content.anchors['c01-fig-0005'];
    // ignore: avoid_print
    print('PARSE fig-0005 block=$figBlock '
        'gid=${figBlock == null ? '-' : content.blocks[figBlock].figureGroupId}');

    // 排版层：用**生产 typo**（forLanguage(null)）。
    final ChapterLayout layout = await layoutChapter(
      content: content,
      typo: EbookTypo.forLanguage(null),
      colors: _colors,
      paper: PageSize.ebook,
      imageLoader: (String p) async => null,
    );
    // ignore: avoid_print
    print('LAYOUT anchorNoteImages=${layout.anchorNoteImages}');
    // ignore: avoid_print
    print('LAYOUT anchorNoteTables=${layout.anchorNoteTables}');
    // ignore: avoid_print
    print('LAYOUT anchorDebug[fig-0005]=${layout.anchorDebug['c01-fig-0005']}');
  });
}