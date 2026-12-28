// 多段装饰容器：一只外层盒包住多个文字块；装饰不再复制到子段，跨页按 slice
// 只在真实首/末片段封口，底色与左右边延续。仅覆盖纯文字流容器。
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

ChapterContent _parse(String body, {String css = ''}) => parseChapterHtml(
  '<html><head><style>$css</style></head><body>$body</body></html>',
  basePath: 'OEBPS/container.xhtml',
  resolveHref: resolveHref,
  skipSelfClosingSanitize: true,
);

Future<ChapterLayout> _layout(
  ChapterContent c, {
  EbookTypo? typo,
  PageSize? paper,
}) => layoutChapter(
  content: c,
  paper: paper ?? PageSize.ebook,
  typo: typo ?? EbookTypo.forLanguage('zh'),
  colors: _colors,
  imageLoader: (String p) async => null,
);

List<TextItem> _texts(ChapterLayout l) => <TextItem>[
  for (final LaidOutPage p in l.pages)
    for (final PageItem it in p.items)
      if (it is TextItem) it,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('解析：两段 div 只有一只容器组，装饰不复制到子段；继承的文字属性仍生效', () {
    final ChapterContent c = _parse(
      '<div class="box"><p>第一段</p><p>第二段</p></div>',
      css:
          '.box{margin:10px 0;padding:8px 12px;border:2px solid #cc0000;'
          'background:#ffeeaa;text-align:center}',
    );
    expect(c.blocks.length, 2);
    expect(c.groups.length, 1);
    final DecoratedBlockGroup g = c.groups.single;
    expect(g.firstBlock, 0);
    expect(g.lastBlock, 1);
    expect(g.bgArgb, 0xFFFFEEAA);
    expect(g.box?.paddingLeft, '12px');
    expect(g.box?.borderLeft?.width, '2px');
    for (final Block b in c.blocks) {
      expect(b.box?.paddingTop, isNull, reason: '父容器 padding 不属于每个子段');
      expect(b.box?.borderTop, isNull, reason: '父容器边框不属于每个子段');
      expect(b.bgArgb, isNull, reason: '父容器底色不属于每个子段');
      expect(b.align, 'center', reason: 'text-align 是继承属性，仍传给子段');
    }
  });

  test('单页两段共享一只盒子：padding/border 只算一次，首末都落在盒内', () async {
    final ChapterLayout l = await _layout(
      _parse(
        '<div class="box"><p>第一段内容</p><p>第二段内容</p></div>',
        css:
            '.box{margin:10px 0;padding:8px 12px;border:2px solid #cc0000;'
            'background:#ffeeaa}p{margin:0}',
      ),
    );
    final LaidOutPage p = l.pages.single;
    expect(p.backdrops.length, 1);
    final ContainerBackdropItem bd = p.backdrops.single;
    final List<TextItem> ts = p.items.whereType<TextItem>().toList();
    expect(ts.length, 2);
    // CSS px→pt：margin-top 7.5；padding 6,9；border 1.5。
    expect(bd.x, closeTo(0, 0.01));
    expect(bd.y, closeTo(7.5, 0.01));
    expect(bd.width, closeTo(PageSize.a4.width - 84, 0.01));
    expect(bd.startsBox, isTrue);
    expect(bd.endsBox, isTrue);
    expect(bd.argb, 0xFFFFEEAA);
    expect(
      ts.first.x - bd.x,
      closeTo(10.5, 0.05),
      reason: '左 border+padding 只缩进一次',
    );
    expect(
      ts.first.y - bd.y,
      closeTo(7.5, 0.05),
      reason: '上 border+padding 只算一次',
    );
    expect(
      (bd.y + bd.height) - (ts.last.y + ts.last.height),
      closeTo(7.5, 0.05),
      reason: '末段之后只有一次底部 border+padding',
    );
    expect(ts[1].y, greaterThan(ts[0].y + ts[0].height - 0.01));
    for (final TextItem it in ts) {
      expect(it.bgArgb, isNull, reason: '底色由唯一外层 backdrop 绘制，子项不重复');
      expect(it.cssBox?.borderTop, isNull);
    }
  });

  test('容器内含图片：图片仍居中于容器内容框，图与前后文同属一只盒且只装饰一次', () async {
    final ChapterContent c = _parse(
      '<div class="box"><p>盒内引导语</p><img src="OEBPS/plate.jpg" width="240"/>'
      '<p>盒内图注</p></div>',
      css: '.box{padding:12px;border:2px solid #aa0000;background:#fff2cc}img{width:240px}p{margin:0}',
    );
    expect(c.groups.length, 1);
    expect(c.groups.single.firstBlock, 0);
    expect(c.groups.single.lastBlock, 2);
    expect(c.blocks[1].kind, BlockKind.image);
    expect(c.blocks[1].bgArgb, isNull);
    final ChapterLayout l = await layoutChapter(
      content: c,
      paper: PageSize.a4,
      typo: EbookTypo.forLanguage('zh'),
      colors: _colors,
      imageLoader: (String p) async => null,
      sizeLoader: (String p) async => (360.0, 480.0),
    );
    final LaidOutPage p = l.pages.first;
    final ContainerBackdropItem bd = p.backdrops.single;
    final ImageItem img = p.items.whereType<ImageItem>().single;
    final List<TextItem> texts = p.items.whereType<TextItem>().toList();
    // border 2px=1.5pt + padding12px=9pt => 左内容起点10.5，上同。
    expect(texts.first.x - bd.x, closeTo(10.5, 0.05));
    expect(texts.last.x - bd.x, closeTo(10.5, 0.05));
    expect(img.x, greaterThanOrEqualTo(bd.x + 10.4));
    expect(img.x + img.width, lessThanOrEqualTo(bd.x + bd.width - 10.4));
    expect(texts.first.y - bd.y, closeTo(10.5, 0.05));
    expect(img.y, greaterThan(texts.first.y + texts.first.height - 0.01));
    expect(texts.last.y, greaterThan(img.y + img.height - 0.01));
    expect(
      (bd.y + bd.height) - (texts.last.y + texts.last.height),
      greaterThan(10.4),
    );
    expect(texts.every((TextItem t) => t.bgArgb == null), isTrue);
    expect(
      l.pages.expand((LaidOutPage x) => x.backdrops).length,
      1,
      reason: '前后文+图片整体只由一只容器盒装饰',
    );
  });

  test('图片作为首块或末块：图片→图注、引导文字→图片都归同一只装饰盒', () async {
    Future<
      ({
        LaidOutPage page,
        ImageItem img,
        ContainerBackdropItem bd,
        List<TextItem> texts,
      })
    >
    run(String body) async {
      final ChapterContent c = _parse(
        body,
        css:
            '.box{padding:10px;border:2px solid #2255aa;background:#eef6ff}'
            '.box img{width:180px}p{margin:0}',
      );
      expect(c.groups.length, 1);
      final ChapterLayout l = await layoutChapter(
        content: c,
        paper: PageSize.a4,
        typo: EbookTypo.forLanguage('zh'),
        colors: _colors,
        imageLoader: (String p) async => null,
        sizeLoader: (String p) async => (300.0, 200.0),
      );
      final LaidOutPage page = l.pages.first;
      return (
        page: page,
        img: page.items.whereType<ImageItem>().single,
        bd: page.backdrops.single,
        texts: page.items.whereType<TextItem>().toList(),
      );
    }

    // 首块为图片，后接图注文字。
    final a = await run(
      '<div class="box"><img src="OEBPS/a.jpg"/><p>图下注释</p></div>',
    );
    // CSS px→pt：border 1.5 + padding 7.5 = 9.
    expect(a.bd.startsBox, isTrue);
    expect(a.bd.endsBox, isTrue);
    expect(a.img.x, greaterThanOrEqualTo(a.bd.x + 8.9));
    expect(a.img.x + a.img.width, lessThanOrEqualTo(a.bd.x + a.bd.width - 8.9));
    expect(a.img.y - a.bd.y, closeTo(9, 0.05));
    expect(a.texts.single.x - a.bd.x, closeTo(9, 0.05));
    expect(a.texts.single.y, greaterThan(a.img.y + a.img.height - 0.01));
    expect(
      (a.bd.y + a.bd.height) - (a.texts.single.y + a.texts.single.height),
      closeTo(9, 0.05),
    );
    expect(a.texts.single.bgArgb, isNull);

    // 末块为图片，前面有引导文字。
    final b = await run(
      '<div class="box"><p>图上引导</p><img src="OEBPS/b.jpg"/></div>',
    );
    expect(b.bd.startsBox, isTrue);
    expect(b.bd.endsBox, isTrue);
    expect(b.texts.single.x - b.bd.x, closeTo(9, 0.05));
    expect(b.texts.single.y - b.bd.y, closeTo(9, 0.05));
    expect(
      b.img.y,
      greaterThan(b.texts.single.y + b.texts.single.height - 0.01),
    );
    final EbookTypo zh = EbookTypo.forLanguage('zh');
    expect(
      (b.bd.y + b.bd.height) - (b.img.y + b.img.height),
      closeTo(9 + zh.bodySize * zh.paragraphGap, 0.05),
      reason: '底部 padding/border 由外层收口，并保留图片原有段后呼吸间距',
    );
    expect(b.texts.single.bgArgb, isNull);
  });

  test('嵌套装饰容器：外框包住内框，内框仅缩进自己的两个子段，绘制顺序外先内后', () async {
    final ChapterContent c = _parse(
      '<div class="outer"><p>外一</p><div class="inner"><p>内一</p><p>内二</p></div><p>外二</p></div>',
      css:
          '.outer{padding:10px;border:2px solid #cc0000;background:#ffeeee}'
          '.inner{margin:4px 0;padding:6px;border:2px solid #0000cc;background:#eeeeff}'
          'p{margin:0}',
    );
    expect(c.blocks.length, 4);
    expect(c.groups.length, 2);
    final DecoratedBlockGroup outer = c.groups.firstWhere(
      (DecoratedBlockGroup g) => g.firstBlock == 0,
    );
    expect(outer.firstBlock, 0);
    expect(outer.lastBlock, 3);
    final DecoratedBlockGroup inner = c.groups.firstWhere(
      (DecoratedBlockGroup g) => g.firstBlock == 1,
    );
    expect(inner.lastBlock, 2);
    for (final Block b in c.blocks) {
      expect(b.box?.borderTop, isNull, reason: '无论内外层，装饰都不复制进子段');
      expect(b.bgArgb, isNull);
    }
    final ChapterLayout l = await _layout(c);
    final LaidOutPage p = l.pages.single;
    expect(p.backdrops.length, 2);
    final ContainerBackdropItem bdOuter = p.backdrops.firstWhere(
      (ContainerBackdropItem b) => b.argb == 0xFFFFEEEE,
    );
    final ContainerBackdropItem bdInner = p.backdrops.firstWhere(
      (ContainerBackdropItem b) => b.argb == 0xFFEEEEFF,
    );
    expect(
      p.backdrops.indexOf(bdOuter),
      lessThan(p.backdrops.indexOf(bdInner)),
      reason: '先画外框再画内框，内框背景才不会被外框盖住',
    );
    expect(bdOuter.x, closeTo(0, 0.05));
    // 外层 border1.5+pad7.5=9，内框 x=9；内框在外一之后留 margin-top 3pt。
    expect(bdInner.x, closeTo(9, 0.05));
    final List<TextItem> ts = p.items.whereType<TextItem>().toList();
    TextItem by(String t) => ts.firstWhere((TextItem i) => i.text.contains(t));
    expect(bdInner.y, closeTo(by('外一').y + by('外一').height + 3, 0.1));
    expect(bdInner.y, greaterThan(9));
    expect(bdInner.x + bdInner.width, lessThan(bdOuter.x + bdOuter.width));
    expect(bdOuter.y + bdOuter.height, greaterThan(bdInner.y + bdInner.height));
    // 内外层各自 border+padding：外层内容 x=9；内层内容 x=9+(1.5+4.5)=15。
    expect(by('外一').x, closeTo(9, 0.05));
    expect(by('内一').x, closeTo(15, 0.05));
    expect(by('内二').x, closeTo(15, 0.05));
    expect(by('外二').x, closeTo(9, 0.05));
    expect(by('内一').y, greaterThan(by('外一').y + by('外一').height - 0.01));
    expect(by('外二').y, greaterThan(by('内二').y + by('内二').height - 0.01));
    for (final TextItem it in ts) {
      expect(it.bgArgb, isNull);
    }
  });

  test('多段容器跨页：一只盒按页面切片，顶只首页、底只末页、左右每片延续', () async {
    final String paras = List<String>.generate(
      2,
      (int k) =>
          '<p>${List<String>.generate(14, (int i) => 'P$k-L$i').join('<br/>')}</p>',
    ).join();
    const EbookTypo typo = EbookTypo(
      bodySize: 10,
      lineHeight: 1.2,
      indentFirstLine: false,
      paragraphGap: 0,
      marginTop: 10,
      marginBottom: 10,
      marginLeft: 10,
      marginRight: 10,
    );
    final ChapterLayout l = await _layout(
      _parse(
        '<div class="panel">$paras</div>',
        css:
            '.panel{margin:0;padding:0;border:6px solid #ff0000;'
            'background:#0000ff}p{margin:0;line-height:2}',
      ),
      typo: typo,
      paper: const PageSize(300, 240),
    );
    expect(l.pages.length, greaterThan(1), reason: '容器必须跨页');
    final List<ContainerBackdropItem> all = <ContainerBackdropItem>[
      for (final LaidOutPage p in l.pages) ...p.backdrops,
    ];
    expect(all.length, l.pages.length, reason: '每页恰有该容器的一个切片');
    for (int i = 0; i < all.length; i++) {
      final ContainerBackdropItem bd = all[i];
      expect(bd.box?.borderLeft?.width, '6px');
      expect(bd.x, closeTo(0, 0.01));
      expect(bd.width, closeTo(280, 0.01));
      expect(bd.height, greaterThan(0));
      expect(bd.startsBox, i == 0);
      expect(bd.endsBox, i == all.length - 1);
    }
    expect(all.first.y, closeTo(0, 0.05));
    expect(all.last.y, closeTo(0, 0.05));
    expect(all.first.height, closeTo(220, 0.05), reason: '首页切片延伸到正文区底部');
    expect(all.last.height, lessThan(220));
    final List<TextItem> ts = _texts(l);
    expect(ts.map((TextItem t) => t.blockIndex).toSet(), <int?>{0, 1});
    for (final TextItem it in ts) {
      expect(it.bgArgb, isNull);
      expect(
        it.x,
        greaterThanOrEqualTo(all.first.x + 4.4),
        reason: '每段正文都在容器左侧边框之内',
      );
    }
  });
}
