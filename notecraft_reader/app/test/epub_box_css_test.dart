// 批 1 验收：margin-top/bottom 与 padding-top/bottom 真的进了排版。
//
// 同一份 ChapterContent 排两遍：A 组无 CSS、B 组带 CSS，比对第二段 y 的差值。
// 用差值不用绝对值：绝对值依赖 typo.paragraphGap，换主题就变。
// 规格见 docs/PLAN-epub-box-css.md。本文件先于实现写成红，钉住验收标准。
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

ChapterContent _parse(String css) => parseChapterHtml(
  '<html><head><style>' + css + '</style></head><body>'
  '<p class="one">第一段</p>'
  '<p class="two">第二段</p>'
  '<p class="three">第三段</p>'
  '</body></html>',
  basePath: 'OEBPS/ch1.xhtml',
  resolveHref: resolveHref,
);

Future<ChapterLayout> _lay(ChapterContent c) => layoutChapter(
  content: c,
  paper: PageSize.ebook,
  typo: EbookTypo.forLanguage('zh'),
  colors: _colors,
  imageLoader: (String path) async => null,
);

double _yOf(ChapterLayout l, String text) {
  for (final LaidOutPage p in l.pages) {
    for (final PageItem it in p.items) {
      if (it is TextItem && it.text.contains(text)) return it.y;
    }
  }
  fail('没找到含「' + text + '」的段落');
}

Future<double> _delta(String css) async {
  final ChapterLayout a = await _lay(_parse(''));
  final ChapterLayout b = await _lay(_parse(css));
  return _yOf(b, '第二段') - _yOf(a, '第二段');
}

const String _marginRightText = '甲乙丙丁戊己庚辛壬癸一二三四五六七八九十甲乙丙丁戊己庚辛壬癸';

ChapterContent _parseMarginRight(bool enabled) {
  final String style = enabled ? '<style>.mr{margin-right:2em}</style>' : '';
  final String text = List<String>.filled(12, _marginRightText).join();
  return parseChapterHtml(
    '<html><head>${style}</head><body><p id="margin-right-anchor" class="mr">${text}</p></body></html>',
    basePath: 'OEBPS/margin-right.xhtml',
    resolveHref: resolveHref,
  );
}

ChapterContent _parseBlockBody(String html, bool enabled) {
  final String style = enabled ? '<style>.mr{margin-right:2em}</style>' : '';
  return parseChapterHtml(
    '<html><head>' + style + '</head><body>' + html + '</body></html>',
    basePath: 'OEBPS/margin-right-blocks.xhtml',
    resolveHref: resolveHref,
  );
}

List<TextItem> _itemsForBlock(ChapterLayout layout, int blockIndex) =>
    <TextItem>[
      for (final LaidOutPage page in layout.pages)
        for (final PageItem item in page.items)
          if (item is TextItem && item.blockIndex == blockIndex) item,
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final double em = EbookTypo.forLanguage('zh').bodySize;
  // Reader paragraphGap is a fallback margin when the author declares none.
  // Comparing to an unstyled paragraph therefore removes that fallback once
  // the author supplies margin-top/bottom (CSS cascade: author wins UA default).
  const EbookTypo zhFallback = EbookTypo(
    indentFirstLine: true,
    paragraphGap: 0.12,
  );
  final double fallbackGap = zhFallback.bodySize * zhFallback.paragraphGap;

  test('margin-top 把下面的段推下去（作者 2em 取代默认段距）', () async {
    expect(await _delta('.one{margin-top:2em}'), closeTo(2 * em - fallbackGap, 0.5));
  });

  test('margin-bottom 写在上一段，效果等同', () async {
    expect(await _delta('.one{margin-bottom:2em}'), closeTo(2 * em - fallbackGap, 0.5));
  });

  test('padding-top 与 margin-top 同效', () async {
    expect(await _delta('.one{padding-top:2em}'), closeTo(2 * em, 0.5));
  });

  test('简写 margin:1em 0 3em 0：作者上下边距分别生效并取代默认上边距', () async {
    final ChapterLayout a = await _lay(_parse(''));
    final ChapterLayout b = await _lay(_parse('.one{margin:1em 0 3em 0}'));
    // 第一段自己：作者 top1em 取代默认 paragraphGap。相对无样式基线差 1em-fallback。
    expect(_yOf(b, '第一段') - _yOf(a, '第一段'), closeTo(1 * em - fallbackGap, 0.5));
    // 无样式基线的第二段前有 2×fallback（首段上边距 + 段间兜底）；作者样式
    // 下是 top1em + 折叠后的 margin-bottom3em，故位移 = 4em − 2×fallback。
    expect(_yOf(b, '第二段') - _yOf(a, '第二段'), closeTo(4 * em - 2 * fallbackGap, 0.5));
  });

  test('没有相关 CSS 的段落间距不变', () async {
    expect(await _delta('.unused{color:#333}'), closeTo(0, 0.01));
  });

  test('不影响第三段的相对间距', () async {
    final ChapterLayout a = await _lay(_parse(''));
    final ChapterLayout b = await _lay(_parse('.one{margin-top:2em}'));
    final double gapA = _yOf(a, '第三段') - _yOf(a, '第二段');
    final double gapB = _yOf(b, '第三段') - _yOf(b, '第二段');
    expect(gapB, closeTo(gapA, 0.5));
  });

  test(
    'margin-right narrows layout without changing source text or anchors',
    () async {
      final ChapterContent baseContent = _parseMarginRight(false);
      final ChapterContent styledContent = _parseMarginRight(true);
      final ChapterLayout base = await _lay(baseContent);
      final ChapterLayout styled = await _lay(styledContent);
      final int baseBlock = baseContent.anchors['margin-right-anchor']!;
      final int styledBlock = styledContent.anchors['margin-right-anchor']!;
      final List<TextItem> baseItems = _itemsForBlock(base, baseBlock);
      final List<TextItem> styledItems = _itemsForBlock(styled, styledBlock);
      final String sourceText = baseContent.blocks[baseBlock].plainText;

      expect(styledBlock, baseBlock);
      expect(styledContent.blocks[styledBlock].plainText, sourceText);
      expect(baseItems.map((TextItem item) => item.text).join(), sourceText);
      expect(styledItems.map((TextItem item) => item.text).join(), sourceText);
      expect(
        styledItems.first.availW,
        closeTo(baseItems.first.availW - 2 * em, 0.5),
      );
      int lineCount(TextItem item) => item.paintFragments.fold<int>(
        0,
        (sum, f) => sum + f.painter.computeLineMetrics().length,
      );
      expect(
        lineCount(styledItems.first),
        greaterThan(lineCount(baseItems.first)),
      );

      final List<({int page, int start, int itemIndex})> baseFragments =
          base.blockFragments[baseBlock]!;
      final List<({int page, int start, int itemIndex})> styledFragments =
          styled.blockFragments[styledBlock]!;
      expect(
        styledFragments.map((f) => f.start),
        baseFragments.map((f) => f.start),
      );
      expect(base.anchorBlocks['margin-right-anchor'], baseBlock);
      expect(styled.anchorBlocks['margin-right-anchor'], styledBlock);
    },
  );

  test(
    'margin-right constrains rule, table, and image block geometry',
    () async {
      final ChapterLayout baseRule = await _lay(
        _parseBlockBody('<p>上</p><hr class="mr"><p>下</p>', false),
      );
      final ChapterLayout styledRule = await _lay(
        _parseBlockBody('<p>上</p><hr class="mr"><p>下</p>', true),
      );
      final RuleItem baseLine = baseRule.pages
          .expand((LaidOutPage page) => page.items)
          .whereType<RuleItem>()
          .single;
      final RuleItem styledLine = styledRule.pages
          .expand((LaidOutPage page) => page.items)
          .whereType<RuleItem>()
          .single;
      expect(styledLine.width, lessThan(baseLine.width));

      const String tableHtml =
          '<table class="mr"><tr><td>甲</td><td>乙</td></tr></table>'
          '<img class="mr" src="missing.png" alt="缺图">';
      final ChapterLayout baseOther = await _lay(
        _parseBlockBody(tableHtml, false),
      );
      final ChapterLayout styledOther = await _lay(
        _parseBlockBody(tableHtml, true),
      );
      final TableItem baseTable = baseOther.pages
          .expand((LaidOutPage page) => page.items)
          .whereType<TableItem>()
          .single;
      final TableItem styledTable = styledOther.pages
          .expand((LaidOutPage page) => page.items)
          .whereType<TableItem>()
          .single;
      final MissingImageItem baseImage = baseOther.pages
          .expand((LaidOutPage page) => page.items)
          .whereType<MissingImageItem>()
          .single;
      final MissingImageItem styledImage = styledOther.pages
          .expand((LaidOutPage page) => page.items)
          .whereType<MissingImageItem>()
          .single;
      expect(styledTable.width, lessThan(baseTable.width));
      expect(styledImage.width, closeTo(baseImage.width - 2 * em, 0.5));
    },
  );
}
