// Page top/bottom margins are layout contracts, not best-effort hints.
// Every visible item/decorated box (and real page pixels) must stay inside the
// content rectangle, for indented long paragraphs and decorated containers.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';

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
  basePath: 'OEBPS/text/margins.xhtml',
  resolveHref: resolveHref,
);

Future<ChapterLayout> _layout(
  String body, {
  String css = '',
  EbookTypo? typo,
}) => layoutChapter(
  content: _parse(body, css: css),
  paper: PageSize.a4,
  typo:
      typo ??
      EbookTypo.forLanguage('zh').copyWith(
        bodySize: 28,
        fontFamily: 'Microsoft YaHei',
        fontFamilyFallback: const <String>['Microsoft YaHei', 'SimSun'],
      ),
  colors: _colors,
  imageLoader: (String p) async => null,
);

({double top, double bottom}) _verticalBounds(PageItem it) => switch (it) {
  TextItem t => (
    top: t.y - t.boxInsetTop,
    bottom: t.y + t.height + t.boxInsetBottom,
  ),
  ImageItem i => (top: i.y, bottom: i.y + i.height),
  MissingImageItem m => (top: m.y, bottom: m.y + m.height),
  VectorArtItem v => (top: v.y, bottom: v.y + v.height),
  RuleItem r => (top: r.y, bottom: r.y + r.height),
  CellBackgroundItem c => (top: c.y, bottom: c.y + c.height),
  TableItem t => (top: t.y, bottom: t.y + t.height),
};

void _expectInsideVerticalContent(ChapterLayout layout, EbookTypo typo) {
  final double h = PageSize.a4.height - typo.marginTop - typo.marginBottom;
  for (int p = 0; p < layout.pages.length; p++) {
    final LaidOutPage page = layout.pages[p];
    for (final PageItem it in page.items) {
      final ({double top, double bottom}) b = _verticalBounds(it);
      expect(
        b.top,
        greaterThanOrEqualTo(-0.02),
        reason: 'page $p ${it.runtimeType} enters top margin at ${b.top}',
      );
      expect(
        b.bottom,
        lessThanOrEqualTo(h + 0.02),
        reason:
            'page $p ${it.runtimeType} enters bottom margin: ${b.bottom} > $h',
      );
    }
    for (final ContainerBackdropItem b in page.backdrops) {
      expect(
        b.y,
        greaterThanOrEqualTo(-0.02),
        reason: 'page $p backdrop enters top margin',
      );
      expect(
        b.y + b.height,
        lessThanOrEqualTo(h + 0.02),
        reason:
            'page $p backdrop exceeds content bottom: ${b.y + b.height} > $h',
      );
    }
  }
}

List<String> _texts(LaidOutPage p) => <String>[
  for (final PageItem it in p.items)
    if (it is TextItem && !it.isTableCell) it.text,
];

String _squash(String s) => s.replaceAll(RegExp(r'\s+'), '');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('长首行缩进段落在页尾放不下第一行时移整页，正文既不进上下页边距也不丢字', () async {
    final EbookTypo typo = EbookTypo.forLanguage('zh').copyWith(
      bodySize: 30,
      fontFamily: 'Microsoft YaHei',
      fontFamilyFallback: const <String>['Microsoft YaHei', 'SimSun'],
      indentFirstLine: true,
      marginTop: 61,
      marginBottom: 73,
    );
    final StringBuffer html = StringBuffer('<html><body>');
    for (int i = 0; i < 14; i++) {
      html.write('<p>短段${'甲' * (18 + i)}。</p>');
    }
    final List<String> expected = <String>[];
    for (int j = 0; j < 12; j++) {
      final String p = '第$j段${'这是必须完整保留的长缩进正文。' * 32}';
      expected.add(_squash(p));
      html.write('<p>$p</p>');
    }
    html.write('</body></html>');
    final ChapterLayout layout = await _layout(html.toString(), typo: typo);
    expect(layout.pages.length, greaterThan(5));
    _expectInsideVerticalContent(layout, typo);
    final String all = _squash(
      <String>[for (final LaidOutPage p in layout.pages) ..._texts(p)].join(),
    );
    final String source = _squash(
      _parse(html.toString()).blocks.map((Block b) => b.plainText).join(),
    );
    expect(all, source, reason: '跨页只能挪位置，正文全覆盖且不能重复');
    expect(expected, isNotEmpty);
    // 每页正文都保留真实的页顶起点（含 reader.marginTop，由 contentOrigin 负责。
    for (final LaidOutPage p in layout.pages) {
      expect(p.size, PageSize.a4);
      expect(p.contentOrigin.dy, typo.marginTop);
    }
    // 至少有段落从新页顶端开始，而不是把放不下的首行硬塞到上一页底边外。
    expect(
      layout.pages
          .skip(1)
          .any(
            (LaidOutPage p) => p.items.whereType<TextItem>().any(
              (TextItem t) => t.y.abs() < 0.02,
            ),
          ),
      isTrue,
    );
  });

  test('带上下边框、背景、padding 的单段贴页底：装饰盒与文字全在正文区，框顶边框不消失', () async {
    final EbookTypo typo = EbookTypo.forLanguage('zh').copyWith(
      bodySize: 28,
      fontFamily: 'Microsoft YaHei',
      fontFamilyFallback: const <String>['Microsoft YaHei', 'SimSun'],
      marginTop: 55,
      marginBottom: 67,
    );
    final StringBuffer html = StringBuffer('<html><body>');
    for (int i = 0; i < 14; i++) {
      html.write('<p>前置普通段${'乙' * (24 + i * 2)}。</p>');
    }
    html.write('<p class="box">带上下蓝边与浅底的正文段落，仍然必须完整留在正文区内。</p>');
    html.write('</body></html>');
    final ChapterLayout layout = await _layout(
      html.toString(),
      css: '.box{background:#fff2cc;border-top:5px solid #0055cc;border-bottom:5px solid #0055cc;padding-top:1.2em;padding-bottom:1.5em}',
      typo: typo,
    );
    _expectInsideVerticalContent(layout, typo);
    final TextItem boxed = <TextItem>[
      for (final LaidOutPage p in layout.pages)
        for (final PageItem it in p.items)
          if (it is TextItem && it.text.contains('带上下蓝边')) it,
    ].single;
    expect(boxed.boxInsetTop, greaterThan(0));
    expect(boxed.boxInsetBottom, greaterThan(0));
    expect(boxed.bgArgb, isNotNull);
  });

  test('跨页多段装饰容器：底框与 padding 不侵占下页边距，末片才封底', () async {
    final EbookTypo typo = EbookTypo.forLanguage('zh').copyWith(
      bodySize: 26,
      fontFamily: 'Microsoft YaHei',
      fontFamilyFallback: const <String>['Microsoft YaHei', 'SimSun'],
      marginTop: 50,
      marginBottom: 66,
    );
    final StringBuffer body = StringBuffer(
      '<div class="outer"><div class="inner">',
    );
    for (int i = 0; i < 34; i++) {
      body.write('<p>框内第$i段${'这是多段提示内容，应随整只装饰盒一起安排翻页。' * 5}</p>');
    }
    body.write('</div></div>');
    final ChapterLayout layout = await _layout(
      body.toString(),
      css:
          '.outer{border:4px solid #cc3333;background:#fff5e6;padding:1em}'
          '.inner{border:2px solid #3366cc;background:#eef5ff;padding-bottom:1.5em;padding-top:1em}',
      typo: typo,
    );
    expect(layout.pages.length, greaterThan(3));
    _expectInsideVerticalContent(layout, typo);
    final List<ContainerBackdropItem> all = <ContainerBackdropItem>[
      for (final LaidOutPage p in layout.pages) ...p.backdrops,
    ];
    expect(all.length, greaterThanOrEqualTo(layout.pages.length * 2));
    // 对每种宽度（外/内盒）分别检查首尾和连续性。
    final Map<int, List<ContainerBackdropItem>> byWidth =
        <int, List<ContainerBackdropItem>>{};
    for (final ContainerBackdropItem b in all) {
      byWidth
          .putIfAbsent((b.width * 10).round(), () => <ContainerBackdropItem>[])
          .add(b);
    }
    expect(byWidth.length, 2, reason: '外层与内层两只盒');
    final double h = PageSize.a4.height - typo.marginTop - typo.marginBottom;
    for (final List<ContainerBackdropItem> segs in byWidth.values) {
      expect(segs.where((ContainerBackdropItem b) => b.startsBox).length, 1);
      expect(segs.where((ContainerBackdropItem b) => b.endsBox).length, 1);
      for (int i = 0; i < segs.length; i++) {
        final ContainerBackdropItem b = segs[i];
        if (i == 0) {
          expect(b.startsBox, isTrue);
          expect(b.y, greaterThanOrEqualTo(0));
        } else {
          expect(b.startsBox, isFalse);
          expect(b.y.abs(), lessThan(0.02), reason: '中间/末片从内容顶继续，不能重画新顶边');
        }
        if (i < segs.length - 1) {
          expect(b.endsBox, isFalse);
          expect(b.y + b.height, closeTo(h, 0.05), reason: '非末片铺到底但边框底边属于末片');
        } else {
          expect(b.endsBox, isTrue);
        }
      }
    }
  });

  test('真实像素：原先越界的 fogg 页（正文与装饰容器）上下页边距为空白', () async {
    final EbookTypo typo = EbookTypo.forLanguage('zh').copyWith(
      bodySize: 36,
      fontFamily: 'KaiTi',
      fontFamilyFallback: const <String>['KaiTi', 'Microsoft YaHei', 'SimSun'],
    );
    final ChapterLayout layout = await _layout('<p>正文</p>', typo: typo);
    expect(layout.pages.single.size, PageSize.a4);
    // 合成复现旧实书的越界组合并渲染：长首行缩进紧邻跨页装饰容器。
    final StringBuffer body = StringBuffer();
    for (int i = 0; i < 10; i++) {
      body.write('<p>前置段$i${'丙' * 42}。</p>');
    }
    body.write(
      '<div class="tip"><p>${'这一条带框的长段落必须留在上下页边距以内。' * 100}</p></div>',
    );
    final EbookTypo t2 = typo.copyWith(bodySize: 30, lineHeight: 1.5);
    final ChapterLayout l2 = await _layout(
      body.toString(),
      css:
          '.tip{border:2px solid #cc0000;background:#ffe8cc;padding:14pt 18pt}',
      typo: t2,
    );
    _expectInsideVerticalContent(l2, t2);
    bool foundInk = false;
    for (final LaidOutPage page in l2.pages) {
      final int w = page.size.width.ceil();
      final int hh = page.size.height.ceil();
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final ui.Canvas canvas = ui.Canvas(rec);
      canvas.drawRect(
        ui.Rect.fromLTWH(0, 0, w.toDouble(), hh.toDouble()),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
      paintLaidOutPage(canvas, page, colors: _colors);
      final ui.Picture picture = rec.endRecording();
      final ui.Image img = await picture.toImage(w, hh);
      final ByteData data = (await img.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      final int topRows = t2.marginTop.floor() - 1;
      final int bottomStart = (hh - t2.marginBottom).ceil() + 1;
      bool inRows(int y0, int y1) {
        bool ink = false;
        for (int y = y0; y < y1; y++) {
          for (int x = 0; x < w; x++) {
            final int o = (y * w + x) * 4;
            if (data.getUint8(o) != 0xFF ||
                data.getUint8(o + 1) != 0xFF ||
                data.getUint8(o + 2) != 0xFF) {
              ink = true;
              break;
            }
          }
          if (ink) break;
        }
        return ink;
      }

      expect(inRows(0, topRows), isFalse, reason: '绘制不能进入上页边距（留1px抗锯齿边界）');
      expect(inRows(bottomStart, hh), isFalse, reason: '绘制不能进入下页边距（留1px抗锯齿边界）');
      final int left = (t2.marginLeft + 2).floor();
      final int right = (w - t2.marginRight - 2).floor();
      final int innerBottom = (hh - t2.marginBottom - 2).floor();
      for (
        int y = (t2.marginTop + 2).floor();
        y < innerBottom && !foundInk;
        y += 3
      ) {
        for (int x = left; x < right; x += 3) {
          final int o = (y * w + x) * 4;
          if (data.getUint8(o) != 0xFF ||
              data.getUint8(o + 1) != 0xFF ||
              data.getUint8(o + 2) != 0xFF) {
            foundInk = true;
            break;
          }
        }
      }
      img.dispose();
      picture.dispose();
    }
    expect(foundInk, isTrue, reason: '正文/框确实画在正文区，不是整页空白造成的假通过');
  });

  test('真实 fogg 高字号全书：文字、图片与嵌套装饰框无任何上下越界', () async {
    final EbookTypo typo = EbookTypo.forLanguage('zh').copyWith(
      bodySize: 36,
      fontFamily: 'KaiTi',
      fontFamilyFallback: const <String>['KaiTi', 'Microsoft YaHei', 'SimSun'],
    );
    final EpubBookSource src = await EpubBookSource.openPath(
      File('assets/books/real-fogg.epub').path,
      typo: typo,
      colors: _colors,
      paper: PageSize.a4,
    );
    try {
      await src.layoutAll();
      expect(src.pageCount, greaterThan(500));
      final ChapterLayout allPages = ChapterLayout(
        pages: <LaidOutPage>[
          for (int p = 0; p < src.pageCount; p++) src.laidOutAt(p)!,
        ],
        anchorPages: const <String, int>{},
      );
      expect(
        allPages.pages.every((LaidOutPage p) => p.size == PageSize.a4),
        isTrue,
      );
      _expectInsideVerticalContent(allPages, typo);
      int texts = 0, containers = 0;
      for (final LaidOutPage p in allPages.pages) {
        texts += p.items.whereType<TextItem>().length;
        containers += p.backdrops.length;
      }
      expect(texts, greaterThan(2000));
      expect(containers, greaterThan(100));
    } finally {
      src.dispose();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
