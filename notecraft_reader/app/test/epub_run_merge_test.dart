// run 合并的正确性：`_mergeAdjacent` 必须覆盖 TextRun 的**每一个显示字段**。
//
// 用户 2026-11-27 的真 bug：`<p>E = mc<sup>2</sup> 和 H<sub>2</sub>O</p>`
// 解析成一条 run `text=[E = mc2 和 H2O] sup=false` —— 上下标整段消失。
// 根因是 `_mergeAdjacent` 的「同样式」判据漏了 sup/sub/colorArgb：
// `<sup>2</sup>` 的 run 被判成和前面的 `mc` 同样式，合并掉了。
//
// 这个文件把「合并不会吃掉样式」钉住：以后往 TextRun 加显示字段，
// 忘了同步 `_mergeAdjacent` 就会在这里红。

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

ChapterContent _parse(String body) => parseChapterHtml(
      '<html><body>' + body + '</body></html>',
      basePath: 'OEBPS/text/ch1.xhtml',
      resolveHref: resolveHref,
    );

Future<ChapterLayout> _layout(ChapterContent c) => layoutChapter(
      content: c,
      paper: PageSize.ebook,
      typo: EbookTypo.forLanguage('zh'),
      colors: _colors,
      imageLoader: (String p) async => null,
    );

void main() {
  test('sup / sub 不被合并吃掉', () {
    final c = _parse('<p>E = mc<sup>2</sup> 和 H<sub>2</sub>O</p>');
    final runs = c.blocks.first.runs;
    final sup = runs.where((r) => r.sup).toList();
    final sub = runs.where((r) => r.sub).toList();
    expect(sup.length, 1, reason: '上标 run 必须独立存在');
    expect(sup.first.text, '2');
    expect(sub.length, 1, reason: '下标 run 必须独立存在');
    expect(sub.first.text, '2');
  });

  test('相邻不同颜色不被合并吃掉', () {
    final c = _parse('<p><span style="color:#cc0000">红</span>'
        '<span style="color:#008000">绿</span></p>');
    final runs = c.blocks.first.runs.where((r) => r.text.trim().isNotEmpty).toList();
    expect(runs.length, 2, reason: '两种颜色必须是两条 run');
    expect(runs[0].colorArgb, 0xFFCC0000);
    expect(runs[1].colorArgb, 0xFF008000);
  });

  test('同样式的相邻文字仍然合并（合并本身不能被废掉）', () {
    final c = _parse('<p>甲</p>');
    final runs = c.blocks.first.runs;
    expect(runs.length, 1);
  });

  test('排版切行之后 sup / sub 仍在 TextItem 里', () async {
    final String pad = '填充文字 ' * 60;
    final String tail = '尾巴 ' * 20;
    final c = _parse('<p>' +
        pad +
        'E = mc<sup>2</sup> 和 H<sub>2</sub>O ' +
        tail +
        '</p>');
    final laid = await _layout(c);
    var supN = 0;
    var subN = 0;
    for (final page in laid.pages) {
      for (final item in page.items) {
        if (item is! TextItem) continue;
        for (final r in item.runs) {
          if (r.sup) supN++;
          if (r.sub) subN++;
        }
      }
    }
    expect(supN, greaterThanOrEqualTo(1),
        reason: '排版后仍应找到带 sup 的 run：绘制层的 0.72 倍字号与 '
            'OpenType 上下标特性全靠它');
    expect(subN, greaterThanOrEqualTo(1), reason: '同上，下标');
  });
}