// CSS 四边框：逐边解析/层叠、占用几何、跨页片段装饰与纯绘制指令。
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_css.dart';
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

const EbookTypo _typo = EbookTypo(
  indentFirstLine: false,
  paragraphGap: 0,
  lineHeight: 1.2,
);
final double _contentW =
    PageSize.ebook.width - _typo.marginLeft - _typo.marginRight;

CssBox _box(String css) => CssSheet.parseInline(css).box!;

Future<ChapterLayout> _lay(String css, String body) async {
  final ChapterContent content = parseChapterHtml(
    '<html><head><style>$css</style></head><body>$body</body></html>',
    basePath: 'OEBPS/borders.xhtml',
    resolveHref: resolveHref,
  );
  return layoutChapter(
    content: content,
    paper: PageSize.ebook,
    typo: _typo,
    colors: _colors,
    imageLoader: (String p) async => null,
  );
}

List<TextItem> _textItems(ChapterLayout l) => <TextItem>[
  for (final page in l.pages)
    for (final it in page.items)
      if (it is TextItem) it,
];

Future<ui.Color> _sample(LaidOutPage page, double x, double y) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(rec);
  final int w = page.size.width.ceil();
  final int h = page.size.height.ceil();
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  paintLaidOutPage(canvas, page, colors: _colors);
  final ui.Picture pic = rec.endRecording();
  final ui.Image img = await pic.toImage(w, h);
  final ByteData data = (await img.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  ))!;
  final int px = (page.contentOrigin.dx + x).round().clamp(0, w - 1);
  final int py = (page.contentOrigin.dy + y).round().clamp(0, h - 1);
  final int at = (py * w + px) * 4;
  final ui.Color color = ui.Color.fromARGB(
    data.getUint8(at + 3),
    data.getUint8(at),
    data.getUint8(at + 1),
    data.getUint8(at + 2),
  );
  img.dispose();
  pic.dispose();
  return color;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('解析与层叠', () {
    test('单边简写只写自己那一侧', () {
      final CssBox b = _box('border-left: 4px dashed #ff0000');
      expect(b.borderLeft?.width, '4px');
      expect(b.borderLeft?.style, 'dashed');
      expect(b.borderLeft?.colorArgb, 0xFFFF0000);
      expect(b.borderRight?.isEmpty ?? true, isTrue);
      expect(b.borderTop?.isEmpty ?? true, isTrue);
      expect(b.borderBottom?.isEmpty ?? true, isTrue);
      expect(b.hasBorder, isTrue);
    });

    test('统一 border 写四边，后写单边覆盖该侧', () {
      final CssBox b = _box(
        'border: 1px solid #222222; border-left: 4px dashed #ff0000',
      );
      for (final s in <CssBorderSide?>[
        b.borderTop,
        b.borderRight,
        b.borderBottom,
      ]) {
        expect(s?.width, '1px');
        expect(s?.style, 'solid');
      }
      expect(b.borderLeft?.width, '4px');
      expect(b.borderLeft?.style, 'dashed');
      expect(b.borderLeft?.colorArgb, 0xFFFF0000);

      final CssBox reverse = _box(
        'border-left: 4px dashed #ff0000; border: 1px solid #222222',
      );
      expect(reverse.borderLeft?.width, '1px');
      expect(reverse.borderLeft?.style, 'solid');
      expect(reverse.borderLeft?.colorArgb, 0xFF222222);
    });

    test('border-width / style / color 支持 1~4 值逐边展开', () {
      final CssBox w = _box('border-width: 1px thin 2pt 3px');
      expect(w.borderTop?.width, '1px');
      expect(w.borderRight?.width, 'thin');
      expect(w.borderBottom?.width, '2pt');
      expect(w.borderLeft?.width, '3px');
      final CssBox s = _box('border-style: solid dotted');
      expect(s.borderTop?.style, 'solid');
      expect(s.borderRight?.style, 'dotted');
      expect(s.borderBottom?.style, 'solid');
      expect(s.borderLeft?.style, 'dotted');
      final CssBox c = _box('border-color: red green blue');
      expect(c.borderTop?.colorArgb, 0xFFFF0000);
      expect(c.borderRight?.colorArgb, 0xFF008000);
      expect(c.borderBottom?.colorArgb, 0xFF0000FF);
      expect(c.borderLeft?.colorArgb, 0xFF008000);
    });

    test('方向 longhand 与统一属性可混合，外层层叠保留未覆盖侧', () {
      final CssBox b = _box(
        'border-top-width: 2px; border-style: solid dotted; '
        'border-left-color: #00ff00; border-right: none',
      );
      expect(b.borderTop?.width, '2px');
      expect(b.borderTop?.style, 'solid');
      expect(b.borderRight?.style, 'none');
      expect(b.borderLeft?.style, 'dotted');
      expect(b.borderLeft?.colorArgb, 0xFF00FF00);
    });

    test('简写缺省：只写宽度或颜色时 style 初始为 none；solid 默认 medium', () {
      final CssBox noStyle = _box('border-left: 4px');
      expect(noStyle.borderLeft?.style, 'none');
      final CssBox onlyColor = _box('border-left: red');
      expect(onlyColor.borderLeft?.style, 'none');
      final CssBox medium = _box('border-left: solid');
      expect(medium.borderLeft?.width, 'medium');
      expect(medium.borderLeft?.style, 'solid');
    });
  });

  group('排版几何', () {
    test('四边不同宽度：左右占内容宽度，上下占内容高度，盒宽含两侧边框', () async {
      const css =
          '.x{margin:0;padding:0;border-left:4px solid #c00;'
          'border-right:2px solid #00c;border-top:3px solid #0c0;'
          'border-bottom:1px solid #ccc;text-indent:0;background-color:#eef}';
      final l = await _lay(css, '<p class="x">边框测试文字</p>');
      final TextItem it = _textItems(l).single;
      expect(it.x, closeTo(3, 0.01), reason: '4px 左边框把内容右移 3pt');
      expect(it.boxInsetLeft, closeTo(3, 0.01));
      expect(it.boxInsetRight, closeTo(1.5, 0.01));
      expect(it.boxInsetTop, closeTo(2.25, 0.01));
      expect(it.boxInsetBottom, closeTo(0.75, 0.01));
      expect(it.y, closeTo(2.25, 0.01));
      expect(it.boxWidth, closeTo(_contentW, 0.01));
      expect(
        it.painter.width,
        closeTo(_contentW - 4.5, 0.01),
        reason: '双侧边框都应从实际换行宽度扣除',
      );
      // 旧的公开字段保留「结构缩进前的盒宽」含义，供原有验收使用。
      expect(it.availW, closeTo(_contentW, 0.01));
    });

    test('只有 border-left：只占左侧，不改上下内缩', () async {
      final l = await _lay(
        '.x{margin:0;border-left:4px solid #c00;text-indent:0}',
        '<p class="x">左边框条目</p>',
      );
      final TextItem it = _textItems(l).single;
      expect(it.x, closeTo(3, 0.01));
      expect(it.boxInsetLeft, closeTo(3, 0.01));
      expect(it.boxInsetRight, 0);
      expect(it.boxInsetTop, 0);
      expect(it.boxInsetBottom, 0);
      expect(it.painter.width, closeTo(_contentW - 3, 0.01));
    });

    test('只有 border-top：不横移，只让首行下移；none 隐藏且不占位', () async {
      final top = await _lay(
        '.x{margin:0;border-top:3px solid #0c0;text-indent:0}',
        '<p class="x">上边框</p>',
      );
      final TextItem a = _textItems(top).single;
      expect(a.x, 0);
      expect(a.y, closeTo(2.25, 0.01));
      expect(a.boxInsetTop, closeTo(2.25, 0.01));
      expect(a.boxInsetBottom, 0);
      expect(a.painter.width, closeTo(_contentW, 0.01));

      final none = await _lay(
        '.x{margin:0;border:2px solid red;border-left:none;text-indent:0}',
        '<p class="x">隐藏左边</p>',
      );
      final TextItem b = _textItems(none).single;
      expect(b.boxInsetLeft, 0);
      expect(b.x, 0);
      expect(
        b.painter.width,
        closeTo(_contentW - 1.5, 0.01),
        reason: '只有仍可见的右边框扣宽',
      );
    });

    test('只有宽度或颜色、没有可见 style 的侧不占空间', () async {
      final l = await _lay(
        '.x{margin:0;border-left:4px;border-right:red;text-indent:0}',
        '<p class="x">无样式边框</p>',
      );
      final TextItem it = _textItems(l).single;
      expect(it.x, 0);
      expect(it.boxInsetLeft, 0);
      expect(it.boxInsetRight, 0);
      expect(it.painter.width, closeTo(_contentW, 0.01));
    });

    test('跨页续排的内缩归属：上内缩只首页、下内缩只末页', () async {
      final String lines = List<String>.generate(
        60,
        (int i) => 'line $i',
      ).join('<br/>');
      final l = await _lay(
        '.x{margin:0;padding:0;border:2px solid #333;border-left:5px solid #c00;'
            'text-indent:0;line-height:2}',
        '<p class="x">$lines</p>',
      );
      final List<TextItem> parts = _textItems(l);
      expect(parts.length, greaterThan(1), reason: '夹具必须真的跨页，才测得到首末边框归属');
      for (final TextItem p in parts) {
        expect(p.boxInsetLeft, closeTo(3.75, 0.01));
        expect(p.boxInsetRight, closeTo(1.5, 0.01));
        expect(p.boxWidth, closeTo(_contentW, 0.01));
        expect(p.x, closeTo(3.75, 0.01));
      }
      expect(parts.first.boxInsetTop, closeTo(1.5, 0.01));
      expect(parts.first.boxInsetBottom, 0);
      expect(parts.first.boxFirstFragment, isTrue);
      expect(parts.first.boxLastFragment, isFalse);
      for (final TextItem p in parts.sublist(1, parts.length - 1)) {
        expect(p.boxInsetTop, 0);
        expect(p.boxInsetBottom, 0);
        expect(p.boxFirstFragment, isFalse);
        expect(p.boxLastFragment, isFalse);
      }
      expect(parts.last.boxInsetTop, 0);
      expect(parts.last.boxInsetBottom, closeTo(1.5, 0.01));
      expect(parts.last.boxFirstFragment, isFalse);
      expect(parts.last.boxLastFragment, isTrue);
      // 未拆开的段落同时拥有首末边缘，仍可走原来的整圈绘制。
      final TextItem solid = _textItems(
        await _lay(
          '.one{margin:0;padding:4px;border:2px solid #333}',
          '<p class="one">一页内</p>',
        ),
      ).single;
      expect(solid.boxFirstFragment, isTrue);
      expect(solid.boxLastFragment, isTrue);
    });

    test('像素级：跨页框只在实际首/末片段封口，续页不重画整圈、左右边不断', () async {
      final String lines = List<String>.generate(
        60,
        (int i) => 'line $i',
      ).join('<br/>');
      final ChapterLayout l = await _lay(
        'p{margin:0;padding:0;border:6px solid #ff0000;background:#0000ff;'
            'text-indent:0;line-height:2}',
        '<p>$lines</p>',
      );
      final List<(LaidOutPage, TextItem)> parts = <(LaidOutPage, TextItem)>[
        for (final LaidOutPage p in l.pages)
          for (final PageItem it in p.items)
            if (it is TextItem) (p, it),
      ];
      expect(parts.length, greaterThan(1), reason: '夹具必须跨页');
      const ui.Color red = ui.Color(0xFFFF0000);
      const ui.Color blue = ui.Color(0xFF0000FF);
      for (int i = 0; i < parts.length; i++) {
        final (LaidOutPage page, TextItem it) = parts[i];
        final double bx = it.x - it.boxInsetLeft;
        final double width = it.boxWidth ?? it.availW;
        final double by = it.y - it.boxInsetTop;
        final double bottom = it.y + it.height + it.boxInsetBottom;
        final bool isFirst = i == 0;
        final bool isLast = i == parts.length - 1;
        // 左右边在每片都延续。
        expect(
          (await _sample(page, bx + 2, it.y + it.height / 2)).toARGB32(),
          red.toARGB32(),
          reason: '第$i片左边缺失',
        );
        expect(
          (await _sample(
            page,
            bx + width - 2,
            it.y + it.height / 2,
          )).toARGB32(),
          red.toARGB32(),
          reason: '第$i片右边缺失',
        );
        // 顶/底只有真实首末边缘封口；续片中央应为连续底色而不是新边框。
        final ui.Color topPixel = await _sample(page, bx + width / 2, by + 2);
        final ui.Color bottomPixel = await _sample(
          page,
          bx + width / 2,
          bottom - 2,
        );
        if (isFirst) {
          expect(topPixel.toARGB32(), red.toARGB32(), reason: '首页顶部必须封口');
        } else {
          expect(topPixel.toARGB32(), blue.toARGB32(), reason: '第$i片顶部不得重画边框');
        }
        if (isLast) {
          expect(bottomPixel.toARGB32(), red.toARGB32(), reason: '末页底部必须封口');
        } else {
          expect(
            bottomPixel.toARGB32(),
            blue.toARGB32(),
            reason: '第$i片底部不得重画边框',
          );
        }
      }
    });
  });
}
