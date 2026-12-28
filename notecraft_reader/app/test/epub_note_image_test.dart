// 图注浮窗的图片/表格查找规格测试。
//
// 用户 2026-11-21：「图/表格依旧空白」。
// 上一轮已证明解析层 `figureGroupId` 打上了（见 epub_figure_group_test）。
// 这个测试验证**排版层**有没有把它转成 `anchorNoteImages` / `anchorNoteTables`。

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

void main() {
  test('排版后 anchorNoteImages 能按锚点找到图', () async {
    const String xhtml = '''
<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><body>
  <p>正文一段。</p>
  <figure>
    <img src="images/f1.png" alt="图一"/>
    <figcaption><p><a id="fig-0001">Figure 1.1</a> 图注文字。</p></figcaption>
  </figure>
</body></html>''';

    final ChapterContent content = parseChapterHtml(
      xhtml,
      basePath: 'OPS/c01.xhtml',
      resolveHref: (String base, String rel) => rel,
      readText: (String p) => null,
    );

    final ChapterLayout layout = await layoutChapter(
      content: content,
      typo: EbookTypo.forLanguage('en'),
      colors: _colors,
      paper: PageSize.ebook,
      imageLoader: (String path) async => null,
    );

    // ignore: avoid_print
    print('anchorNoteImages=${layout.anchorNoteImages}');
    // ignore: avoid_print
    print('anchorNoteTables=${layout.anchorNoteTables}');
    // ignore: avoid_print
    print('anchorDebug=${layout.anchorDebug}');

    expect(layout.anchorNoteImages['fig-0001'], 'images/f1.png',
        reason: '图注锚点必须能查到同组图片');
  });
}