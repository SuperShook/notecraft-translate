import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' show TextAlign, TextSelection;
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

Future<ChapterLayout> _layout(String body) => layoutChapter(
      content: parseChapterHtml(
        '<html><head><style>.c{text-align:center}.r{text-align:right}</style>'
            '</head><body>' + body + '</body></html>',
        basePath: 'OEBPS/text/ch1.xhtml',
        resolveHref: resolveHref,
      ),
      paper: PageSize.ebook,
      typo: EbookTypo.forLanguage('zh'),
      colors: _colors,
      imageLoader: (String p) async => null,
    );

String _firstCharX(TextItem it) {
  final boxes = it.painter.getBoxesForSelection(
      const TextSelection(baseOffset: 0, extentOffset: 1));
  if (boxes.isEmpty) return 'no-box';
  return boxes.first.left.toStringAsFixed(1);
}

void main() {
  test('居中 / 右对齐：第一个字的真实 x 必须偏离行首', () async {
    final laid = await _layout('<p class="c">居中文字</p>'
        '<p class="r">右对齐文字</p>'
        '<p>左对齐文字</p>');
    final items = laid.pages.first.items.whereType<TextItem>().toList();
    expect(items.length, 3);
    for (final it in items) {
      // ignore: avoid_print
      print('ITEM align=' +
          it.align.toString() +
          ' availW=' +
          it.availW.toStringAsFixed(1) +
          ' firstX=' +
          _firstCharX(it) +
          ' text=' +
          it.text);
    }
    final double centerX = double.parse(_firstCharX(items[0]));
    final double rightX = double.parse(_firstCharX(items[1]));
    final double leftX = double.parse(_firstCharX(items[2]));
    expect(centerX, greaterThan(leftX + 50),
        reason: '居中块的首字必须明显右移（居中生效的证据）');
    expect(rightX, greaterThan(leftX + 100),
        reason: '右对齐块的首字必须比居中更靠右');
  });
}