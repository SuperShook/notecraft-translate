// 用**真实书**验证图注浮窗的图片查找。
//
// 用户 2026-11-21：「图/表格依旧空白」。
// 合成 XHTML 的测试已通过（epub_note_image_test），说明逻辑对。
// 这个测试用真实书，看是不是**这本书的 figure 结构**不同。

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
  test('真实书 c08.xhtml 的图注能查到图', () async {
    const String path =
        r'E:\书\The_Red_Dream__The_Chinese_Communist_Party_and_the_Financial_Deterioration_of_China_(Carl_E._Walter)_(Z-Library).epub';
    final File f = File(path);
    if (!f.existsSync()) {
      // ignore: avoid_print
      print('SKIP: 书不存在');
      return;
    }
    final EpubBook book = parseEpub(f.readAsBytesSync());
    // 找 c08.xhtml。
    final item = book.linearSpine
        .map((e) => e.item)
        .firstWhere((e) => e != null && e.fullPath.contains('c08.xhtml'));
    // ignore: avoid_print
    print('fullPath=${item!.fullPath}');
    final String html = book.readFile(item.fullPath) != null
        ? String.fromCharCodes(book.readFile(item.fullPath)!)
        : '';
    final ChapterContent content = parseChapterHtml(
      html,
      basePath: item.fullPath,
      resolveHref: (String b, String h) => h,
      readText: (String p) => null,
    );
    // 打印所有带 gid 的块。
    for (int i = 0; i < content.blocks.length; i++) {
      final Block b = content.blocks[i];
      if (b.figureGroupId == null) continue;
      // ignore: avoid_print
      print('block[$i] kind=${b.kind} gid=${b.figureGroupId} img=${b.imageSrc}');
    }
    // ignore: avoid_print
    print('anchors=${content.anchors}');

    final ChapterLayout layout = await layoutChapter(
      content: content,
      typo: EbookTypo.forLanguage('en'),
      colors: _colors,
      paper: PageSize.ebook,
      imageLoader: (String p) async => null,
    );
    // ignore: avoid_print
    print('anchorNoteImages=${layout.anchorNoteImages}');
    // ignore: avoid_print
    print('anchorNoteTables=${layout.anchorNoteTables}');
  });
}