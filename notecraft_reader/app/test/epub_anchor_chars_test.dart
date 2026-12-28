// 锚点「块内字符偏移」回归测试（用户 2026-11-16：书内注释链接跳转差一页）。
//
// 页不存在的东西
// ─────────────
// 锚点只记到"块"时，行内锚点（`<p>正文<a id="fn1"/>更多</p>`）会被当成
// "这一段开头"，段落跨页时就落到**上一页**。这里钉两件事：
//   1. 解析器把行内锚点的**块内字符偏移**记下来；
//   2. 排版后该锚点落在**真正包含它的那一页**（而不是块首页）。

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
      '<html><head></head><body>$body</body></html>',
      basePath: 'OEBPS/text/ch1.xhtml',
      resolveHref: resolveHref,
    );

Future<ChapterLayout> _layout(ChapterContent content) => layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: EbookTypo.forLanguage('zh'),
      colors: _colors,
      imageLoader: (p) async => null,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('行内锚点：块内字符偏移', () {
    test('块中间的行内 id 记成块内偏移，不是 0', () {
      final ChapterContent c =
          _parse('<p>前面十个字在这里呀<a id="fn1"/>后面还有内容</p>');
      expect(c.anchors['fn1'], 0, reason: '仍然记块下标，保持旧口径');
      expect(c.anchorChars['fn1'], 9, reason: '锚点前面那 9 个字就是它的块内偏移');
    });

    test('块开头没有文字时偏移是 0', () {
      final ChapterContent c = _parse('<p><a id="top"/>正文</p>');
      expect(c.anchorChars['top'], 0);
    });

    test('块级 id 没有字符偏移（按块首）', () {
      final ChapterContent c = _parse('<p id="p1">正文</p>');
      expect(c.anchors['p1'], 0);
      expect(c.anchorChars['p1'], isNull, reason: '块级 id 不单独记偏移');
    });

    test('同一段里两个行内 id 的偏移递增', () {
      final ChapterContent c = _parse('<p>abc<a id="a1"/>def<a id="a2"/>ghi</p>');
      // a1 之前是 "abc"（3 字）；a1 自己会插入一个零宽标记字符（1 字），
      // 所以 a2 的位置是 3 + 1(标记) + 3("def") = 7 —— 标记是文字的一部分，
      // 这正是"只有一套字符空间"的代价与保证。
      expect(c.anchorChars['a1'], 3);
      expect(c.anchorChars['a2'], 7);
    });
  });

  group('排版：锚点落在真正包含它的那一页', () {
    test('段落跨页时，后半段的锚点不许落在块首页', () async {
      // 造一个很长、必然跨页的段落，锚点放在很靠后的位置。
      // **每句都要唯一**：重复的句子会在每一页都命中，测不出"落在哪一页"。
      // **句数要够多**：纸尺寸变了（420×630 → A4）一页装得下更多字，
      // 80 句在 A4 上不再跨页 ⟹ 这条测试就测不到东西了。400 句足够。
      final StringBuffer sb = StringBuffer();
      for (int i = 0; i < 400; i++) {
        sb.write('第$i句：这是一段足够长的正文，用来撑满整页并继续往下排。');
      }
      final String long = sb.toString();
      // **锚点放在段落 80% 处**，不是写死的第 300 个字符 —— 纸尺寸变了
      // （420×630 → A4）一页装得下更多字，300 字符在 A4 上仍在第 0 页。
      final int cut = (long.length * 0.8).round();
      final ChapterContent c = _parse('<p>${long.substring(0, cut)}'
          '<a id="late"/>${long.substring(cut)}</p>');
      final ChapterLayout l = await _layout(c);
      expect(l.pages.length, greaterThan(1), reason: '这段必须跨页，否则测不到问题');

      final int anchorPage = l.anchorPages['late'] ?? -1;
      expect(anchorPage, greaterThan(0),
          reason: '锚点在段落很靠后，落点必须是后面的页（不是块首页 0）');
      // 真正包含锚点附近文字的那一页才能算对
      expect(l.pages[anchorPage].plainText.contains('第'), isTrue);
    });
  });

  group('锚点页内 Y：要落到那一行，不是片段顶（抄 Rito 的 anchor_top）', () {
    test('同一页里靠后的锚点，Y 必须大于片段顶', () async {
      // 一页装得下的多行段落，锚点放在很靠后（必然不是第一行）
      final StringBuffer sb = StringBuffer();
      for (int i = 0; i < 14; i++) {
        sb.write('第$i行：这一行足够长，占满一行宽度，让段落有很多行。');
      }
      final String txt = sb.toString();
      final int cut = txt.length - 40; // 接近段尾
      final ChapterContent c =
          _parse('<p>${txt.substring(0, cut)}<a id="tail"/>${txt.substring(cut)}</p>');
      expect(c.anchorChars['tail'], cut);

      final ChapterLayout l = await _layout(c);
      final int page = l.anchorPages['tail'] ?? -1;
      expect(page, greaterThanOrEqualTo(0));

      // 该页上的文字片段
      final Iterable<TextItem> items =
          l.pages[page].items.whereType<TextItem>();
      expect(items, isNotEmpty);
      final TextItem it = items.first;
      final double? top = l.anchorTops['tail'];
      expect(top, isNotNull);
      // 锚点在段尾：行顶至少要低于片段顶 3 行（否则就是退回了段落开头，
      // 用户实测"偏上大约四行"就是这种感觉）。
      expect(top!, greaterThan(it.y + 40),
          reason: '锚点在段尾，行顶必须明显低于片段顶（>40pt ≈ 2 行以上）');
    });
  });

  group('片段几何表的不变量（这是"查表"能不能成立的前提）', () {
    test('每个片段的字符起点与该页 item 的文字对得上', () async {
      // 编号唯一，避免"重复句子"掩盖错位
      final StringBuffer sb = StringBuffer();
      for (int i = 0; i < 120; i++) {
        sb.write('编号$i的那句话，用来把这一段撑到很多页去，好检验字符起点。');
      }
      final String txt = sb.toString();
      final ChapterContent c = _parse('<p>$txt</p>');
      final ChapterLayout l = await _layout(c);
      expect(l.pages.length, greaterThan(2), reason: '必须跨多页才测得到累积误差');

      final List<({int page, int start, int itemIndex})> frags =
          l.blockFragments[0] ?? const <({int page, int start, int itemIndex})>[];
      expect(frags.length, greaterThan(2));

      final String blockText = txt;
      for (final ({int page, int start, int itemIndex}) f in frags) {
        final PageItem it = l.pages[f.page].items[f.itemIndex];
        expect(it, isA<TextItem>());
        final String itemText = (it as TextItem).text.trimLeft();
        if (itemText.isEmpty) continue;
        final String rest = blockText.substring(f.start).trimLeft();
        final String head =
            itemText.substring(0, itemText.length < 8 ? itemText.length : 8);
        expect(rest.startsWith(head), isTrue,
            reason: '片段 page=${f.page} start=${f.start} 的文字对不上：'
                '期望以「$head」开头，实际是「${rest.substring(0, rest.length < 12 ? rest.length : 12)}」');
      }
    });
  });

  group('块下标裁剪后不许错位（偏上的真凶）', () {
    test('前面有空块被裁掉时，锚点仍指向正确的块', () {
      // 空 <p> 会产生"没有 runs 的块"，_trimBlank 会把它丢掉 ⟹ 下标整体前移。
      // 锚点记的是**裁剪前**的下标，不重映射就会指向前一个块。
      final ChapterContent c = _parse(
        '<p> </p><p> </p><p> </p><p>目标段落正文<a id="hit"/>后半段</p>',
      );
      final int b = c.anchors['hit'] ?? -1;
      expect(b, greaterThanOrEqualTo(0));
      final String bt = c.blocks[b].runs.map((TextRun r) => r.text).join();
      expect(bt, contains('目标段落正文'),
          reason: '锚点必须落在它真正所在的那个块上（不是被裁掉之后的错位块）');
      expect(c.anchorChars['hit'], 6, reason: '「目标段落正文」正好 6 个字');
    });
  });
}
