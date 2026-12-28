// 重排后 CSS 会变成什么：同一份 ChapterContent，用两种字号各排一遍。
//
// 用户 2026-11-27：「另外我们加的这些CSS样式经过重排会变成什么？」
//
// 关键问题：CSS 解析结果存在 `Block`（`ChapterContent`）里，重排只重跑排版层。
// 所以答案取决于两件事：
//   ① 排版层是否**每次**都从 Block 重新取 CSS（而不是把值烤进旧对象）；
//   ② `Block.withCss` 这类重建是否漏字段（漏了就「加字号后样式消失」）。
//
// 这个测试把 ① 和 ② 一起钉住：同一 content 排两次，逐项比对。
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' show TextAlign;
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

const String _css = '''
<style>
.big{font-size:2.4em}
.loose{line-height:2.4}
.wide{letter-spacing:0.3em}
.box{background-color:#f0e6d2}
.c{text-align:center}
.ml{margin-left:3em}
</style>''';

ChapterContent _parse() => parseChapterHtml(
  '<html><head>' + _css + '</head><body>'
  '<p class="big">大字</p>'
  '<p class="loose">松行距</p>'
  '<p class="wide">宽字距</p>'
  '<p class="box">有底色</p>'
  '<p class="c">居中</p>'
  '<p class="ml">左缩进</p>'
  '</body></html>',
  basePath: 'OEBPS/ch1.xhtml',
  resolveHref: resolveHref,
);

Future<ChapterLayout> _lay(ChapterContent c, double bodySize) => layoutChapter(
  content: c,
  paper: PageSize.ebook,
  typo: EbookTypo.forLanguage('zh').copyWith(bodySize: bodySize),
  colors: _colors,
  imageLoader: (String p) async => null,
);

/// 取出某一页里包含指定文字的那个 TextItem。
TextItem _itemOf(ChapterLayout l, String needle) {
  for (final page in l.pages) {
    for (final it in page.items) {
      if (it is TextItem && it.text.contains(needle)) return it;
    }
  }
  throw StateError('找不到 ' + needle);
}

void main() {
  test('解析层：六个 CSS 字段都落到了 Block 上', () {
    final c = _parse();
    String? at(String t, String? Function(Block) f) {
      for (final b in c.blocks) {
        if (b.plainText.contains(t)) return f(b);
      }
      return null;
    }
    expect(at('大字', (b) => b.fontSizeSpec), '2.4em');
    expect(at('松行距', (b) => b.lineHeightSpec), '2.4');
    expect(at('宽字距', (b) => b.letterSpacingSpec), '0.3em');
    expect(at('有底色', (b) => b.bgArgb?.toRadixString(16)), 'fff0e6d2');
    expect(at('居中', (b) => b.align), 'center');
    expect(at('左缩进', (b) => b.marginLeftSpec), '3em');
  });

  test('重排（17.5pt -> 12pt -> 24pt）后 CSS 全部仍然生效', () async {
    final c = _parse();
    for (final double size in <double>[17.5, 12.0, 24.0]) {
      final laid = await _lay(c, size);
      // ① font-size:2.4em 应该 = 2.4 x 当前正文字号
      final TextItem big = _itemOf(laid, '大字');
      expect(big.specSize, closeTo(size * 2.4, 0.6),
          reason: '正文字号 ' + size.toString() + ' 时，2.4em 应跟着变');
      // ② line-height:2.4 应该 = 2.4 倍行高
      final TextItem loose = _itemOf(laid, '松行距');
      expect(loose.specLineHeightRatio, closeTo(2.4, 0.01),
          reason: 'line-height 不随重排丢失');
      // ③ letter-spacing:0.3em 应该 = 0.3 x 当前字号
      final TextItem wide = _itemOf(laid, '宽字距');
      expect(wide.specLetterSpacing, closeTo(size * 0.3, 0.05),
          reason: 'letter-spacing 不随重排丢失');
      // ④ 底色与对齐不随重排丢失
      final TextItem box = _itemOf(laid, '有底色');
      expect(box.bgArgb?.toRadixString(16), 'fff0e6d2');
      final TextItem center = _itemOf(laid, '居中');
      expect(center.align, TextAlign.center);
      // ⑤ margin-left:3em 应该让 x 明显右移
      final TextItem ml = _itemOf(laid, '左缩进');
      final TextItem plain = _itemOf(laid, '居中');
      expect(ml.x, greaterThan(plain.x + 1),
          reason: 'margin-left 不随重排丢失');
    }
  });
}