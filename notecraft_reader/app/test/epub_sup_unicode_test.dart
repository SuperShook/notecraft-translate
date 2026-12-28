// 上下标的 Unicode 字形替换：显示变了，**长度必须一点不变**。
//
// 用户 2026-11-27：「我不相信上下标只能这么选择，肯定还有更好的办法」。
// 结论：把 sup/sub run 的**显示文本**换成 Unicode 上/下标字形（2 -> ²、2 -> ₂），
// 这些字符都是 BMP 单码位，替换后 UTF-16 长度不变 ⟹ 块内锚点、片段投影、
// 选区几何全部不受影响。
//
// 这个文件钉住两条不变量：
//   1. 显示文本里真的出现了上/下标字形；
//   2. 替换前后 `String.length` 完全相等（长度一变锚点就会整体漂移）。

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

Future<ChapterLayout> _layout(String body) => layoutChapter(
      content: parseChapterHtml(
        '<html><body>' + body + '</body></html>',
        basePath: 'OEBPS/text/ch1.xhtml',
        resolveHref: resolveHref,
      ),
      paper: PageSize.ebook,
      typo: EbookTypo.forLanguage('zh'),
      colors: _colors,
      imageLoader: (String p) async => null,
    );

TextItem _only(ChapterLayout l) =>
    l.pages.first.items.whereType<TextItem>().first;

void main() {
  test('上标：mc2 -> mc 加 U+00B2，长度不变', () async {
    final laid = await _layout('<p>E = mc<sup>2</sup></p>');
    final TextItem it = _only(laid);
    // ignore: avoid_print
    print('SUP-TEXT=[' + it.text + '] len=' + it.text.length.toString());
    expect(it.text.contains('²'), isTrue,
        reason: '上标 2 应显示成 U+00B2，而不是原样一个 2');
    expect(it.text.length, 'E = mc2'.length,
        reason: '长度必须不变（一个 BMP 码位换一个）');
    expect(it.text.contains('⁰'), isFalse,
        reason: '不要把非上标数字也替换掉');
  });

  test('下标：H2O -> H 加 U+2082 加 O，长度不变', () async {
    final laid = await _layout('<p>H<sub>2</sub>O</p>');
    final TextItem it = _only(laid);
    // ignore: avoid_print
    print('SUB-TEXT=[' + it.text + '] len=' + it.text.length.toString());
    expect(it.text.contains('₂'), isTrue, reason: '下标 2 应显示成 U+2082');
    expect(it.text.length, 'H2O'.length);
  });

  test('无对应字形的字符原样保留，绝不变长', () async {
    // 上标里的汉字没有任何 Unicode 上标形式 ⟹ 必须原样留着。
    final laid = await _layout('<p>a<sup>中</sup>b</p>');
    final TextItem it = _only(laid);
    // ignore: avoid_print
    print('MIX-TEXT=[' + it.text + '] len=' + it.text.length.toString());
    expect(it.text.contains('中'), isTrue, reason: '没有上标字形的字必须保留原文');
    expect(it.text.length, 'a中b'.length, reason: '长度仍必须不变');
  });
}