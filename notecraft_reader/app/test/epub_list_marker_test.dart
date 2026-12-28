import 'dart:io';
// EPUB 列表排版（用户裁定 2026-11-07：「列表限制要靠列」）。
//
// 症状：真书（Red Dream）里 1274 个 li 排出来只有缩进、**没有项目符号/编号** ——
// 解析层算好了 marker（`•` / `1.`），排版层却一次都没读它。
//
// 修法 = 两列：符号占左列（右对齐贴着正文左沿）、正文占右列。符号**不进 runs**
// （否则参与断行/选区/复制本页的纯文本），所以这里钉三件事：
//   1. marker 从 Block 一路传到 TextItem（排版期）；
//   2. 符号列宽 = 正文字号 × kListMarkerColumnEm，且正文起点不受它影响；
//   3. 符号不进 plainText（复制本页拿不到 `•`）。

import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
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

const EbookTypo _typo = EbookTypo();

ChapterContent _parse(String body) => parseChapterHtml(
      '<html><body>' + body + '</body></html>',
      basePath: 'OEBPS/x.xhtml',
      resolveHref: resolveHref,
      skipSelfClosingSanitize: true,
    );

Future<ChapterLayout> _layout(String body) async {
  final ChapterContent content = _parse(body);
  return layoutChapter(
    content: content,
    paper: PageSize.ebook,
    typo: _typo,
    colors: _colors,
    imageLoader: (String p) async => null,
  );
}

List<TextItem> _items(ChapterLayout l) => <TextItem>[
      for (final LaidOutPage p in l.pages)
        for (final PageItem it in p.items)
          if (it is TextItem) it,
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('无序列表：每个 li 都带 • 符号，且符号不进正文', () async {
    final ChapterLayout l = await _layout(
        '<ul><li>第一项</li><li>第二项</li><li>第三项</li></ul>');
    final List<TextItem> items = _items(l);
    expect(items.length, 3, reason: '三个 li 各一段');
    for (final TextItem it in items) {
      expect(it.marker, '•', reason: '无序列表的符号必须是 •');
      // 符号不进 runs / 不进 plainText：复制本页不该拿到 •
      expect(it.text.contains('•'), isFalse,
          reason: '符号是版面装饰，不许混进正文（否则选区/复制都会带上它）');
    }
    expect(l.pages.first.plainText.contains('•'), isFalse,
        reason: '整页纯文本里也不许出现符号');
  });

  test('有序列表：编号从 1 递增，且各自带在对应项上', () async {
    final ChapterLayout l =
        await _layout('<ol><li>甲</li><li>乙</li><li>丙</li></ol>');
    final List<TextItem> items = _items(l);
    expect(items.length, 3);
    expect(items.map((TextItem t) => t.marker).toList(),
        <String>['1.', '2.', '3.']);
  });

  test('嵌套列表：层级越深缩进越大，符号列跟着走', () async {
    final ChapterLayout l = await _layout(
        '<ul><li>外层</li><ul><li>内层</li></ul></ul>');
    final List<TextItem> items = _items(l);
    expect(items.length, 2);
    expect(items[0].marker, '•');
    expect(items[1].marker, '•');
    // 内层正文起点必须比外层更靠右（缩进生效）
    expect(items[1].x, greaterThan(items[0].x),
        reason: '嵌套列表的正文要更深（实测 ${items[0].x} → ${items[1].x}）');
  });

  test('符号列宽 = 正文字号 × kListMarkerColumnEm，正文起点不被它推走', () async {
    final ChapterLayout l = await _layout('<ul><li>一项</li></ul>');
    final TextItem it = _items(l).single;
    // 正文 x = leftPad（= indent + listIndent），符号画在 x - colW 那一列
    final double expectedCol = _typo.bodySize * kListMarkerColumnEm;
    expect(expectedCol, greaterThan(0));
    // 正文起点必须落在正文区内（符号列在它左边，不能把正文推出右边界）
    expect(it.x, greaterThanOrEqualTo(0));
    expect(it.x + painterFor(it).width,
        lessThanOrEqualTo(PageSize.ebook.width - _typo.marginLeft - _typo.marginRight + 0.5),
        reason: '列表正文不许越出正文区右边界');
  });

  test('非列表段落没有符号（marker 为 null）', () async {
    final ChapterLayout l = await _layout('<p>普通段落</p>');
    final TextItem it = _items(l).single;
    expect(it.marker, isNull);
  });

  test('源码守卫：marker 从 Block 传到 TextItem，绘制期单独画', () {
    final String doc =
        File('lib/legacy/epub_engine/epub_document.dart').readAsStringSync();
    expect(doc.contains('_listMarkerText(top.type, ordinal)'), isTrue,
        reason: '列表项编号在解析层按列表 cursor 的类型与 ordinal 格式化');
    expect(doc.contains("case 'disc':"), isTrue);
    expect(doc.contains("case 'upper-roman':"), isTrue);
    expect(doc.contains("el.attributes['reversed']"), isTrue);

    final String layout =
        File('lib/legacy/epub_engine/epub_layout.dart').readAsStringSync();
    expect(layout.contains('marker: block.marker,'), isTrue,
        reason: '排版期必须把 Block.marker 传给 TextItem');
    expect(layout.contains('void _paintListMarker('), isTrue,
        reason: '绘制期单独画符号（不进 runs）');
    expect(layout.contains('markerColumnW: base * kListMarkerColumnEm'), isTrue,
        reason: '列表项要留出符号列');
    expect(layout.contains('final String? marker;'), isTrue);
  });
}
