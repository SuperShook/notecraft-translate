import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';

/// 换主题只换色、**不重排**。
///
/// 实验田（段落池化）后的新契约：recolor 不再急切重建 TextPainter，而是给
/// TextItem 换一份颜色规格 —— 下一次 painterFor 未命中池子时按新色重建。
/// 于是「几何不变」的前提变成：断页结果原样保留（页表、条目、height），
/// 重建走的是同一套布局参数（availW / 字号 / 行高没动，断行自然相同）。
void main() {
  const LayoutColors light = LayoutColors(
    text: Color(0xFF1C1917),
    muted: Color(0xFF78716C),
    link: Color(0xFF2563EB),
    codeBackground: Color(0xFFF2EFE6),
    rule: Color(0xFFE7E2D6),
    quoteBar: Color(0xFFD97706),
    paper: Color(0xFFFFFFFF),
  );
  const LayoutColors dark = LayoutColors(
    text: Color(0xFFF5F0E8),
    muted: Color(0xFFA8A096),
    link: Color(0xFF60A5FA),
    codeBackground: Color(0xFF26211C),
    rule: Color(0xFF332C25),
    quoteBar: Color(0xFFF59E0B),
    paper: Color(0xFF241F17),
  );

  // 真管线造一页中文正文（不手工构造 TextItem —— 规格是私有的，
  // 走 layoutChapter 才能证明「生产链路排出来的页」被正确换色）。
  Future<LaidOutPage> onePage() async {
    const String html = '<html><body>'
        '<p>这是一段用来验几何不变的中文测试文本，重复几遍让它足够长。'
        '这是一段用来验几何不变的中文测试文本，重复几遍让它足够长。</p>'
        '</body></html>';
    final content = parseChapterHtml(html,
        basePath: 'OEBPS/text/ch1.xhtml', resolveHref: resolveHref);
    final layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: EbookTypo.forLanguage('zh'),
      colors: light,
      imageLoader: (p) async => null,
    );
    return layout.pages.first;
  }

  test('recolorLaidOutPage 保留页结构，只换色', () async {
    final LaidOutPage page = await onePage();
    final LaidOutPage recolored = recolorLaidOutPage(page, dark);

    expect(recolored.items.length, page.items.length, reason: '条目数必须不变');
    expect(recolored.size, page.size, reason: '纸尺寸必须不变');
    expect(recolored.contentOrigin, page.contentOrigin);

    final TextItem a = page.items.first as TextItem;
    final TextItem b = recolored.items.first as TextItem;
    expect(b.height, a.height, reason: '段高不变（没重排）');
    expect(b.text, a.text, reason: '文字内容不变');

    final TextSpan root = b.painter.text! as TextSpan;
    expect(root.style!.color, dark.text, reason: '根 span 必须带新色');
    final TextSpan oldRoot = a.painter.text! as TextSpan;
    expect(oldRoot.style!.color, light.text, reason: '旧页仍是旧色');
    expect(b.painter.width, closeTo(a.painter.width, 1e-9));
    expect(b.painter.computeLineMetrics().length,
        a.painter.computeLineMetrics().length,
        reason: '行数变了说明参数漂了，那就不是「只换色」');
  });

  test('子 span 不写 color，颜色由根 span 继承（换主题只改一处）', () async {
    final LaidOutPage page = await onePage();
    final TextItem b = recolorLaidOutPage(page, dark).items.first as TextItem;
    final TextSpan root = b.painter.text! as TextSpan;
    expect(root.style!.color, dark.text, reason: '根 span 换色即可');
    for (final InlineSpan child in root.children ?? const <InlineSpan>[]) {
      if (child is TextSpan) {
        expect(child.style?.color, isNull, reason: '子 span 不得自带 color');
      } else {
        expect(child, isA<WidgetSpan>(), reason: '首行缩进占位符不是文字 span');
      }
    }
  });

  // ── 用户报的 Bug1「反色失败的文字页」里，纸上的**分隔线/引用条/缺图占位框**
  // 是烘死颜色的一类：recolorLaidOutPage 原先的 default 分支直接沿用原对象，
  // 注释却写着「它们本来就在 paintLaidOutPage 里按 colors 重算」—— 而那只在
  // 位图与矢量图上成立。深色纸上一条浅色主题的 #E7E2D6 横线 = 一根刺眼的亮线。
  test('分隔线与缺图占位框也换色（按语义重取，不沿用旧色）', () {
    final LaidOutPage page = LaidOutPage(
      size: PageSize.ebook,
      items: <PageItem>[
        RuleItem(x: 0, y: 10, width: 100, height: 1, color: light.rule),
        RuleItem(x: 0, y: 40, width: 2.5, height: 60, color: light.quoteBar,
            tone: RuleTone.quoteBar),
        MissingImageItem(
          x: 0, y: 80, width: 100, height: 30, label: '图呢',
          color: light.rule, textColor: light.muted, fontSize: 10),
      ],
    );
    final LaidOutPage r = recolorLaidOutPage(page, dark);
    final List<PageItem> it = r.items;
    expect((it[0] as RuleItem).color, dark.rule, reason: '正文分隔线跟主题走');
    expect((it[1] as RuleItem).color, dark.quoteBar,
        reason: '引用条按语义取 quoteBar，不能误取 rule');
    expect((it[1] as RuleItem).tone, RuleTone.quoteBar, reason: '语义要留着');
    final MissingImageItem m = it[2] as MissingImageItem;
    expect(m.color, dark.rule);
    expect(m.textColor, dark.muted, reason: '占位说明文字也是主题色');
    // 换色后的对象必须是**新的**：沿用原对象等于沿用旧色。
    expect(identical(it[0], page.items[0]), isFalse);
    expect(identical(it[2], page.items[2]), isFalse);
  });
}
