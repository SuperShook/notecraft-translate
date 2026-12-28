// 垂直块间距：作者 margin（含 0、负值、em）按 CSS 2.2 折叠；reader 的
// paragraphGap 只是作者未声明该侧时的 fallback，不能再与作者值相加。
// padding/border 在块盒内部，不参与 margin collapse，且行高只决定行盒。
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

Future<ChapterLayout> _lay(String css, String body, {EbookTypo? typo}) async {
  final content = parseChapterHtml(
    '<html><head><style>$css</style></head><body>$body</body></html>',
    basePath: 'OEBPS/spacing.xhtml',
    resolveHref: resolveHref,
  );
  return layoutChapter(
    content: content,
    paper: PageSize.ebook,
    typo: typo ?? EbookTypo.forLanguage('zh'),
    colors: _colors,
    imageLoader: (String p) async => null,
  );
}

List<TextItem> _items(ChapterLayout layout) => <TextItem>[
  for (final page in layout.pages)
    for (final it in page.items)
      if (it is TextItem && !it.isTableCell) it,
];

/// 相邻两块内容底 → 内容顶之间的垂直距离。
double _contentGap(ChapterLayout layout, int a, int b) {
  final items = _items(layout);
  return items[b].y - (items[a].y + items[a].height);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const EbookTypo zh = EbookTypo(indentFirstLine: true, paragraphGap: 0.12);
  final double fallback = zh.bodySize * zh.paragraphGap; // 2.1pt at 17.5pt body
  const String two = '<p>第一段</p><p>第二段</p>';

  test('无作者 margin：reader 段距作兜底，不再与作者值相加', () async {
    final l = await _lay('', two);
    final its = _items(l);
    expect(its.length, 2);
    expect(its[0].y, closeTo(fallback, 0.01));
    expect(_contentGap(l, 0, 1), closeTo(fallback, 0.01));
  });

  test('p{margin:1em 0}：相邻正 margin 取 max，不是相加，也不叠 reader 默认值', () async {
    final l = await _lay('p{margin:1em 0}', two);
    final its = _items(l);
    expect(its[0].y, closeTo(zh.bodySize, 0.01));
    // 作者值 1em=17.5；错误旧行为是 17.5 + 17.5 + 2.1 = 37.1。
    expect(_contentGap(l, 0, 1), closeTo(zh.bodySize, 0.02));
    expect(its[0].y, closeTo(17.5, 0.01));
  });

  test('上段 margin-bottom:2em、下段 margin-top:1em → 折叠取 2em', () async {
    final l = await _lay(
      '.a{margin-bottom:2em}.b{margin-top:1em}',
      '<p class="a">第一段</p><p class="b">第二段</p>',
    );
    expect(_contentGap(l, 0, 1), closeTo(2 * zh.bodySize, 0.02));
  });

  test('margin:0 / margin-top:0 是作者显式零，能压掉 reader 默认段距', () async {
    final shorthand = await _lay('p{margin:0}', two);
    final its = _items(shorthand);
    expect(its[0].y, closeTo(0, 0.01), reason: '首段默认上边距也被作者零覆盖');
    expect(_contentGap(shorthand, 0, 1), closeTo(0, 0.01));

    final topOnly = await _lay('p{margin-top:0}', two);
    expect(_items(topOnly)[0].y, closeTo(0, 0.01));
    expect(_contentGap(topOnly, 0, 1), closeTo(0, 0.01));

    final bottomOnly = await _lay(
      '.a{margin-bottom:0}.b{margin-top:2.1pt}',
      '<p class="a">第一段</p><p class="b">第二段</p>',
    );
    expect(_contentGap(bottomOnly, 0, 1), closeTo(2.1, 0.02));
  });

  test('负 margin 与正 margin：取最大正 + 最小负（2em + -0.5em）', () async {
    final l = await _lay(
      '.a{margin-bottom:2em}.b{margin-top:-0.5em}',
      '<p class="a">第一段</p><p class="b">第二段</p>',
    );
    expect(_contentGap(l, 0, 1), closeTo(2 * zh.bodySize - 0.5 * zh.bodySize, 0.02));
  });

  test('padding 不参与折叠，且内容距离包含上一块 padding-bottom', () async {
    final l = await _lay(
      '.a{padding-bottom:2em}.b{margin-top:1em}',
      '<p class="a">第一段</p><p class="b">第二段</p>',
    );
    final its = _items(l);
    // 内容底→内容顶 = a 的 padding-bottom 2em + 折叠后 margin max(0,1em)。
    expect(_contentGap(l, 0, 1), closeTo(3 * zh.bodySize, 0.02));
    expect(its[0].boxInsetBottom, closeTo(2 * zh.bodySize, 0.02));
    expect(its[1].y - its[0].y, closeTo(its[0].height + 3 * zh.bodySize, 0.02));
  });

  test('padding+border 扩大块盒：内容下移且背景/边框含内边距', () async {
    final l = await _lay(
      '.a{padding:1em 0;border:1px solid #000000;background-color:#eaf2ff}',
      '<p class="a">第一段</p><p>第二段</p>',
    );
    final a = _items(l)[0];
    const double border = 1 * kCssPxToPt;
    expect(a.boxInsetTop, closeTo(zh.bodySize + border, 0.01));
    expect(a.boxInsetBottom, closeTo(zh.bodySize + border, 0.01));
    expect(a.y, closeTo(fallback + zh.bodySize + border, 0.01),
        reason: '上边距之后先放 border+padding，再放首行内容');
    expect(a.bgArgb, isNotNull);
    // 下一段在 a 的内容底 + padding/border + 折叠后的默认段距之后。
    expect(_items(l)[1].y - a.y,
        closeTo(a.height + a.boxInsetBottom + fallback, 0.02));
  });

  test('em 按块自己的计算字号；rem 按正文根字号', () async {
    final l = await _lay(
      '.big{font-size:20pt;margin-top:1em}'
      '.small{font-size:10pt;margin-bottom:1em;margin-top:2rem}',
      '<p class="big">大字段</p><p class="small">小字段</p>',
    );
    final its = _items(l);
    expect(its[0].y, closeTo(20.0, 0.01), reason: '1em = 自己的 20pt，不是正文 17.5pt');
    expect(its[1].y - its[0].y, closeTo(its[0].height + 35.0, 0.02));
    // 第一段 margin-bottom 未声明 → 0；第二段 margin-top:2rem=35pt。
    // 若 em 错按正文算会是 17.5pt；若相加会变成 45pt 或 52.5pt。
  });

  test('line-height 只改行盒高度，不改块间距离', () async {
    Future<({double h, double gap})> run(String lh) async {
      final l = await _lay('p{line-height:$lh}', two);
      final its = _items(l);
      return (h: its[0].height, gap: _contentGap(l, 0, 1));
    }

    final compact = await run('1');
    final loose = await run('2');
    // Flutter 的字形行盒按字体度量取整（17.5pt 正文约 18pt）；关键是相对变化。
    expect(compact.h, inInclusiveRange(zh.bodySize, zh.bodySize + 1.0));
    expect(loose.h, closeTo(2 * compact.h, 1.0));
    expect(loose.h, greaterThan(compact.h + 15));
    expect(compact.gap, closeTo(fallback, 0.02));
    expect(loose.gap, closeTo(fallback, 0.02), reason: '段距不随 line-height 变');
  });
}
