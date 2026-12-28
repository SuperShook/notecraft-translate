// EPUB 块级 CSS 回归测试（text-align / text-indent / page-break-before）。
//
// 页不存在的东西
// ─────────────
// 这三条声明都属于「不报错的坑」：认错了不会崩，只会让某本书静悄悄地排歪。
// 所以每条都要有断言盯着：
//   1. `page-break-before: always` 必须在**页上已经有东西时**才换页 ——
//      无脑换页会让一章开头凭空多出一张空白页。
//   2. `text-align` 是继承来的：父元素写 center、子元素写 left，子元素赢。
//      反过来（父元素盖掉子元素）就会把「诗里唯一左对齐的落款」也居中。
//   3. `text-indent: 0` 是有意义的值，不是「没说」。它要能压掉中文默认的
//      两字缩进 —— 给题记、引文、目录行用。
//   4. 居中 / 右对齐的块不加首行缩进（缩进会把可见宽度变窄，居中看着偏左）。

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

String? _h;
String _page(String body) => _h ??= '<html><head><style>'
    '.c{text-align:center}'
    '.r{text-align:right}'
    '.brk{break-before: always}'
    '.after{break-after: always}'
    '</style></head><body>';

ChapterContent _parse(String body) => parseChapterHtml(
      '${_page(body)}$body</body></html>',
      basePath: 'OEBPS/text/ch1.xhtml',
      resolveHref: resolveHref,
    );

Future<ChapterLayout> _layout(ChapterContent content, {EbookTypo? typo}) => layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: typo ?? EbookTypo.forLanguage('zh'),
      colors: _colors,
      imageLoader: (p) async => null,
    );

/// 第 [i] 页上所有文字 item 的文本。
List<TextItem> _texts(ChapterLayout l, int page) =>
    l.pages[page].items.whereType<TextItem>().toList();

/// 首行第一个可见字形在正文坐标系里的左沿。首行缩进是「行几何」，
/// 不是 item.x：同一个段落只有首片段 dx>0，续行的 dx=0。
double _firstGlyphX(TextItem it) {
  final TextPaintFragment first = it.paintFragments.first;
  final boxes = first.painter.getBoxesForSelection(
    const TextSelection(baseOffset: 0, extentOffset: 1),
    boxHeightStyle: ui.BoxHeightStyle.tight,
  );
  return it.x + first.dx + boxes.first.left;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('page-break-before', () {
    test('class 规则上的 break-before: always 会把这一块推到新页', () async {
      final content = _parse('<p>第一段</p><p class="brk">第二段</p>');
      expect(content.blocks[1].pageBreakBefore, isTrue);
      expect(content.blocks[0].pageBreakBefore, isFalse);

      final layout = await _layout(content);
      expect(layout.pages.length, 2, reason: '第二段该从新的一页开始');
      expect(_texts(layout, 0).first.painter.plainText, '第一段');
      expect(_texts(layout, 1).first.painter.plainText, '第二段');
    });

    test('行内 style 上的 page-break-before 一样认', () {
      final content = _parse('<p>甲</p><p style="page-break-before: always">乙</p>');
      expect(content.blocks[1].pageBreakBefore, isTrue);
    });

    test('break-after: always 属于本块之后，折算到下一块之前', () async {
      final content = _parse('<p style="break-after: always">甲</p><p>乙</p>');
      expect(content.blocks[0].pageBreakBefore, isFalse,
          reason: 'after 不能落到本块自己的 before，否则会在章首变成无效或提前一页');
      expect(content.blocks[0].pageBreakAfter, isTrue);
      expect(content.blocks[1].pageBreakBefore, isTrue);
      expect(content.blocks[1].pageBreakAfter, isFalse);
      final layout = await _layout(content);
      expect(layout.pages.length, 2);
      expect(_texts(layout, 0).map((t) => t.text).join(), '甲');
      expect(_texts(layout, 1).map((t) => t.text).join(), '乙');
    });

    test('第一块就写着换页时，不会凭空多出一张空白页', () async {
      final content = _parse('<p class="brk">开头就换页</p>');
      final layout = await _layout(content);
      expect(layout.pages.length, 1, reason: '页还空着，换页等于没换');
    });

    test('读者把分页符关掉之后，同一份内容不再被切开', () async {
      final content = _parse('<p>第一段</p><p class="brk">第二段</p>');

      final on = await _layout(content);
      expect(on.pages.length, 2);

      final off = await _layout(
        content,
        typo: EbookTypo.forLanguage('zh').copyWith(honorPageBreak: false),
      );
      expect(off.pages.length, 1, reason: '关掉之后两段顺着往下排');
      final texts = off.pages[0].items.whereType<TextItem>().toList();
      expect(texts.map((t) => t.painter.plainText).toList(), <String>['第一段', '第二段']);
    });

    test('关掉分页符时，块上的声明还在（关的是排版行为，不是解析结果）', () async {
      final content = _parse('<p>甲</p><p class="brk">乙</p>');
      expect(content.blocks[1].pageBreakBefore, isTrue);
      final off = await _layout(
        content,
        typo: EbookTypo.forLanguage('zh').copyWith(honorPageBreak: false),
      );
      expect(off.pages.length, 1);
    });

    test('page-break-before: auto 不换页', () {
      final content = _parse('<p>甲</p><p style="page-break-before: auto">乙</p>');
      expect(content.blocks[1].pageBreakBefore, isFalse);
    });
  });

  group('break-after / page-break-after', () {
    test('章首块 break-after:always 也生效：甲在第1页，乙在第2页', () async {
      final content = _parse('<p style="break-after:always">甲</p><p>乙</p>');
      final layout = await _layout(content);
      expect(layout.pages.length, 2);
      expect(_texts(layout, 0).single.text, '甲');
      expect(_texts(layout, 1).single.text, '乙');
    });

    test('第二块 break-after：在第一页保留甲乙，丙才去下一页', () async {
      final content = _parse(
        '<p>甲</p><p style="break-after: always">乙</p><p>丙</p>',
      );
      expect(content.blocks[0].pageBreakBefore, isFalse);
      expect(content.blocks[1].pageBreakBefore, isFalse);
      expect(content.blocks[2].pageBreakBefore, isTrue);
      final layout = await _layout(content);
      expect(layout.pages.length, 2);
      expect(_texts(layout, 0).map((t) => t.text).join(), '甲乙');
      expect(_texts(layout, 1).map((t) => t.text).join(), '丙');
    });

    test('旧名 page-break-after 与类规则同样认', () async {
      final byClass = _parse('<p>甲</p><p class="after">乙</p><p>丙</p>');
      expect(byClass.blocks[1].pageBreakAfter, isTrue);
      expect(byClass.blocks[2].pageBreakBefore, isTrue);
      final byClassLayout = await _layout(byClass);
      expect(byClassLayout.pages.length, 2);
      expect(_texts(byClassLayout, 0).map((t) => t.text).join(), '甲乙');
      expect(_texts(byClassLayout, 1).single.text, '丙');

      final legacy = _parse(
        '<p>甲</p><p style="page-break-after: always">乙</p><p>丙</p>',
      );
      expect(legacy.blocks[2].pageBreakBefore, isTrue);
      final layout = await _layout(legacy);
      expect(layout.pages.length, 2);
      expect(_texts(layout, 0).map((t) => t.text).join(), '甲乙');
      expect(_texts(layout, 1).single.text, '丙');
    });

    test('最后一块之后的 break-after 不生成空白尾页', () async {
      final content = _parse('<p>甲</p><p style="break-after:always">乙</p>');
      // 乙是最后一页最后一块：后面没有内容，就不该凭空多一张空白页。
      final layout = await _layout(content);
      expect(layout.pages.length, 1);
      expect(_texts(layout, 0).map((t) => t.text).join(), '甲乙');
    });

    test('关闭 honorPageBreak 时 after 不分页', () async {
      final content = _parse('<p>甲</p><p style="break-after:always">乙</p><p>丙</p>');
      final off = await _layout(
        content,
        typo: EbookTypo.forLanguage('zh').copyWith(honorPageBreak: false),
      );
      expect(off.pages.length, 1);
      expect(_texts(off, 0).map((t) => t.text).join(), '甲乙丙');
    });

    test('容器 div 的 break-after 落在它最后一块之后，不在第一段就断', () async {
      final content = _parse(
        '<div style="break-after:always"><p>甲</p><p>乙</p></div><p>丙</p>',
      );
      expect(content.blocks.length, 3);
      expect(content.blocks[0].pageBreakAfter, isFalse);
      expect(content.blocks[1].pageBreakAfter, isTrue);
      expect(content.blocks[2].pageBreakBefore, isTrue);
      final layout = await _layout(content);
      expect(layout.pages.length, 2);
      expect(_texts(layout, 0).map((t) => t.text).join(), '甲乙');
      expect(_texts(layout, 1).single.text, '丙');
    });

    test('break-after:avoid 不强分页', () async {
      final content = _parse(
        '<p style="break-after:avoid">甲</p><p>乙</p>',
      );
      expect(content.blocks[0].pageBreakAfter, isFalse);
      expect(content.blocks[1].pageBreakBefore, isFalse);
      final layout = await _layout(content);
      expect(layout.pages.length, 1);
    });
  });

  group('text-align', () {
    test('center 传到 TextPainter 上', () async {
      final content = _parse('<p class="c">居中一行</p>');
      expect(content.blocks.first.align, 'center');

      final layout = await _layout(content);
      expect(_texts(layout, 0).first.painter.textAlign, TextAlign.center);
    });

    test('right / left / justify 都认', () {
      expect(_parse('<p class="r">右</p>').blocks.first.align, 'right');
      expect(_parse('<p style="text-align:left">左</p>').blocks.first.align, 'left');
      expect(_parse('<p style="text-align:justify">两端</p>').blocks.first.align, 'justify');
    });

    test('不写 text-align 时是左对齐', () async {
      final content = _parse('<p>普通一段</p>');
      expect(content.blocks.first.align, isNull);
      final layout = await _layout(content);
      expect(_texts(layout, 0).first.painter.textAlign, TextAlign.left);
    });

    test('父元素给的值会继承给子段落', () {
      final content = _parse('<div class="c"><p>诗行一</p><p>诗行二</p></div>');
      for (final b in content.blocks) {
        expect(b.align, 'center', reason: '父元素的 text-align 是继承的');
      }
    });

    test('子元素自己写过的值盖得住父元素', () {
      final content = _parse(
        '<div class="c"><p>居中</p><p style="text-align: left">这一行要左对齐</p></div>',
      );
      expect(content.blocks[0].align, 'center');
      expect(content.blocks[1].align, 'left', reason: '内层自己的声明优先，父元素不该覆盖它');
    });

    test('居中 / 右对齐的块不加首行缩进', () async {
      final typo = EbookTypo.forLanguage('zh');
      expect(typo.indentFirstLine, isTrue, reason: '中文默认是缩进的，否则这条测不出东西');

      final layout = await _layout(_parse('<p class="c">居中的两字</p>'), typo: typo);
      expect(_texts(layout, 0).first.x, 0,
          reason: '居中还要空两格不是任何人的本意，而且会让居中看着偏左');
    });
  });

  group('text-indent', () {
    test('中文默认的首行缩进是两个字号宽', () async {
      final typo = EbookTypo.forLanguage('zh');
      final layout = await _layout(_parse('<p>默认缩进</p>'), typo: typo);
      final item = _texts(layout, 0).first;
      expect(item.x, closeTo(0, 0.01), reason: '块本身不右移');
      expect(_firstGlyphX(item), closeTo(typo.bodySize * 2, 0.05));
    });

    test('中文阅读器默认缩进盖过普通正文的 text-indent: 0', () async {
      final typo = EbookTypo.forLanguage('zh');
      final content = _parse('<p style="text-indent: 0">题记不缩进</p>');
      expect(content.blocks.first.indentSpec, '0', reason: '仍保留作者显式声明，覆盖发生在阅读器排版策略层');

      final layout = await _layout(content, typo: typo);
      final item = _texts(layout, 0).first;
      expect(item.x, closeTo(0, 0.01));
      expect(_firstGlyphX(item), closeTo(typo.bodySize * 2, 0.05));
      expect(item.paintFragments.length, 1, reason: '只改变首行缩进位置，不额外改变原文或片段数');
    });

    test('text-indent: 1em 按正文字号换算成点', () async {
      final typo = EbookTypo.forLanguage('zh');
      final content = _parse('<p style="text-indent: 1em">缩一个字</p>');
      final layout = await _layout(content, typo: typo);
      expect(_firstGlyphX(_texts(layout, 0).first), closeTo(typo.bodySize, 0.05));
    });

    test('英文书的默认不缩进，写了 text-indent 才缩', () async {
      final typo = EbookTypo.forLanguage('en');
      expect(typo.indentFirstLine, isFalse);

      final plain = await _layout(_parse('<p>no indent</p>'), typo: typo);
      expect(_firstGlyphX(_texts(plain, 0).first), closeTo(0, 0.05));

      final indented =
          await _layout(_parse('<p style="text-indent: 2em">indent</p>'), typo: typo);
      final item = _texts(indented, 0).first;
      expect(item.x, closeTo(0, 0.01));
      expect(_firstGlyphX(item), closeTo(typo.bodySize * 2, 0.05));
    });
  });
}
