// 矢量插图（SVG）回归测试。
//
// 这一块最怕的不是「画错」，是**画不出来还不出声**：书里一整张插图消失，读者
// 只会以为这本书本来就没图。所以测试盯三件事：
//   1. 认得出的图形（rect / circle / ellipse / line / polyline / polygon / path）
//      真的变成了 `SvgShape`，尺寸与变换都对；
//   2. 认不出的（只有 `<text>`、只有 defs）**回落到占位块**，不是悄悄跳过；
//   3. 一处故意偏离 SVG 规范的地方（有描边、没写填充 → 不填充）不能被改回去，
//      否则线稿插图会糊成一坨黑。

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/svg_raster.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

SvgShape _only(SvgDoc doc) {
  expect(doc.shapes, hasLength(1));
  return doc.shapes.first;
}

void main() {
  group('图形', () {
    test('七种基本图形都能变成 SvgShape', () {
      final doc = parseSvg(
        '<svg viewBox="0 0 100 50">'
        '<rect x="0" y="0" width="10" height="10"/>'
        '<circle cx="20" cy="20" r="5"/>'
        '<ellipse cx="30" cy="30" rx="4" ry="6"/>'
        '<line x1="0" y1="0" x2="40" y2="40" stroke="#000"/>'
        '<polygon points="0,0 10,0 10,10"/>'
        '<polyline points="0,0 5,5 10,0" stroke="#000"/>'
        '<path d="M0 0 L10 10 Z"/>'
        '</svg>',
      )!;

      expect(doc.width, 100);
      expect(doc.height, 50);
      expect(doc.shapes, hasLength(7));
      expect(doc.isDrawable, isTrue);
    });

    test('rect 的圆角不会越界（rx 超过一半宽时被夹住）', () {
      final doc = parseSvg(
        '<svg viewBox="0 0 100 100"><rect width="20" height="10" rx="999"/></svg>',
      )!;
      final b = _only(doc).path.getBounds();
      expect(b.width, closeTo(20, 0.01));
      expect(b.height, closeTo(10, 0.01));
    });

    test('path 认得 M L H V C S Q T A Z 与相对命令', () {
      final doc = parseSvg(
        '<svg viewBox="0 0 100 100"><path d="M10 10 h20 v20 '
        'C40 40 50 50 60 40 S70 20 80 30 '
        'Q85 35 90 30 T95 35 '
        'A5 5 0 0 1 99 45 Z" stroke="#000" fill="none"/></svg>',
      )!;
      final b = _only(doc).path.getBounds();
      expect(b.isEmpty, isFalse);
      // 起点在 (10,10)，相对命令把后面都推到右下，不该跑出画布太远。
      expect(b.left, greaterThanOrEqualTo(9.9));
      expect(b.right, lessThan(110));
    });

    test('坏掉的 d 不抛，只是画不出东西', () {
      expect(parseSvg('<svg viewBox="0 0 10 10"><path d="ZzQ"/></svg>'), isNull);
    });
  });

  group('坐标与变换', () {
    test('viewBox 的 minX/minY 会整体偏移', () {
      final doc = parseSvg(
        '<svg viewBox="10 20 100 50"><rect x="10" y="20" width="5" height="5"/></svg>',
      )!;
      final b = _only(doc).path.getBounds();
      expect(b.left, closeTo(0, 0.01));
      expect(b.top, closeTo(0, 0.01));
      expect(doc.width, 100);
    });

    test('没有 viewBox 时退回 width/height', () {
      final doc = parseSvg(
        '<svg width="300" height="120"><rect width="10" height="10"/></svg>',
      )!;
      expect(doc.width, 300);
      expect(doc.height, 120);
    });

    test('transform 会被烘焙进路径坐标（translate / scale / rotate）', () {
      final t = parseSvg(
        '<svg viewBox="0 0 200 200">'
        '<rect width="10" height="10" transform="translate(20,30)"/>'
        '</svg>',
      )!;
      final b = _only(t).path.getBounds();
      expect(b.left, closeTo(20, 0.01));
      expect(b.top, closeTo(30, 0.01));

      final s = parseSvg(
        '<svg viewBox="0 0 200 200">'
        '<rect width="10" height="10" transform="scale(3)"/>'
        '</svg>',
      )!;
      expect(_only(s).path.getBounds().width, closeTo(30, 0.01));
      // 线宽是用户单位，跟着变换一起放大 —— 不然放大 3 倍后线条细得像铁丝。
      expect(_only(s).strokeWidth, 3);
    });

    test('g 上的变换会传给子元素，且可嵌套', () {
      final doc = parseSvg(
        '<svg viewBox="0 0 200 200"><g transform="translate(10,10)">'
        '<g transform="translate(5,5)"><rect width="4" height="4"/></g>'
        '</g></svg>',
      )!;
      final b = _only(doc).path.getBounds();
      expect(b.left, closeTo(15, 0.01));
      expect(b.top, closeTo(15, 0.01));
    });
  });

  group('画笔', () {
    test('颜色：#rgb / #rrggbb / rgb() / 色名', () {
      ui.Color? fillOf(String attr) => _only(parseSvg(
            '<svg viewBox="0 0 10 10"><rect width="5" height="5" fill="$attr"/></svg>',
          )!)
          .fill!;

      expect(fillOf('#f00'), const ui.Color(0xFFFF0000));
      expect(fillOf('#00ff00'), const ui.Color(0xFF00FF00));
      expect(fillOf('rgb(0,128,0)'), const ui.Color(0xFF008000));
      expect(fillOf('black'), const ui.Color(0xFF000000));
    });

    test('有描边、没写填充 → 不填充（**故意的规范偏离**）', () {
      // 线稿插图只写 stroke 是常态；按规范补一个默认黑填充，整张图就糊成一坨。
      final doc = parseSvg(
        '<svg viewBox="0 0 10 10"><path d="M0 0 L10 10" stroke="#000"/></svg>',
      )!;
      final s = _only(doc);
      expect(s.fill, isNull);
      expect(s.stroke, isNotNull);
    });

    test('没描边也没写填充 → 按规范填黑', () {
      final s = _only(parseSvg(
        '<svg viewBox="0 0 10 10"><rect width="5" height="5"/></svg>',
      )!);
      expect(s.fill, const ui.Color(0xFF000000));
      expect(s.stroke, isNull);
    });

    test('fill="none" 明确不填', () {
      final s = _only(parseSvg(
        '<svg viewBox="0 0 10 10"><rect width="5" height="5" fill="none" stroke="#000"/></svg>',
      )!);
      expect(s.fill, isNull);
    });

    test('行内 style 里的画笔声明也认（Inkscape 把属性都塞在 style 里）', () {
      final s = _only(parseSvg(
        '<svg viewBox="0 0 10 10">'
        '<rect width="5" height="5" style="fill:none;stroke:#ff0000;stroke-width:2"/>'
        '</svg>',
      )!);
      expect(s.fill, isNull);
      expect(s.stroke, const ui.Color(0xFFFF0000));
      expect(s.strokeWidth, 2);
    });

    test('g 上的画笔会继承给子元素', () {
      final s = _only(parseSvg(
        '<svg viewBox="0 0 10 10"><g fill="#0000ff"><rect width="5" height="5"/></g></svg>',
      )!);
      expect(s.fill, const ui.Color(0xFF0000FF));
    });

    test('两边都没有的图形直接丢掉，不画', () {
      final doc = parseSvg(
        '<svg viewBox="0 0 10 10">'
        '<rect width="5" height="5" fill="none"/>'
        '<circle cx="5" cy="5" r="2"/>'
        '</svg>',
      )!;
      expect(doc.shapes, hasLength(1));
    });
  });

  group('该跳过的东西', () {
    test('只有 <text> 的 SVG 认不出图形 → null（调用方回落到占位块）', () {
      expect(
        parseSvg('<svg viewBox="0 0 100 20"><text x="0" y="10">标题字</text></svg>'),
        isNull,
      );
    });

    test('defs / clipPath / mask 里的图形不许画出来', () {
      expect(
        parseSvg(
          '<svg viewBox="0 0 10 10">'
          '<defs><rect width="9" height="9"/></defs>'
          '<clipPath id="c"><circle cx="5" cy="5" r="5"/></clipPath>'
          '</svg>',
        ),
        isNull,
      );
    });

    test('image 交给位图层，矢量层不管', () {
      final doc = parseSvg(
        '<svg viewBox="0 0 10 10">'
        '<image xlink:href="cover.jpg" width="10" height="10"/>'
        '<rect width="5" height="5"/>'
        '</svg>',
      )!;
      expect(doc.shapes, hasLength(1));
    });

    test('认出来但画不了的会记进 skipped', () {
      final doc = parseSvg(
        '<svg viewBox="0 0 10 10">'
        '<rect width="5" height="5"/>'
        '<text x="0" y="5">图注</text>'
        '</svg>',
      )!;
      expect(doc.skipped, contains('text'));
    });

    test('根本不是 SVG 的输入返回 null', () {
      expect(parseSvg(''), isNull);
      expect(parseSvg('<div>不是 svg</div>'), isNull);
      expect(parseSvg('<<<>>>'), isNull);
    });

    test('没声明 xlink 命名空间的片段也能解析（外面套了一层壳）', () {
      final doc = parseSvg('<svg viewBox="0 0 10 10"><rect width="5" height="5"/></svg>');
      expect(doc, isNotNull);
    });
  });

  group('画到画布上', () {
    test('scale / ink / paper 都不抛', () {
      final doc = parseSvg(
        '<svg viewBox="0 0 100 50">'
        '<rect width="100" height="50" fill="#ffffff"/>'
        '<rect width="10" height="10" fill="#000000"/>'
        '<circle cx="50" cy="25" r="5" fill="#ff0000"/>'
        '<path d="M0 0 L100 50" stroke="#000000" fill="none"/>'
        '</svg>',
      )!;

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      // 深色主题：近黑换成主题墨色、近白换成纸色，彩色保留。
      doc.paint(
        canvas,
        2.5,
        ink: const ui.Color(0xFFF5F0E8),
        paper: const ui.Color(0xFF26211C),
      );
      recorder.endRecording().dispose();
      expect(doc.shapes, hasLength(4));
    });
  });

  group('接到排版层', () {
    ChapterContent contentOf(String html) => parseChapterHtml(
          html,
          basePath: 'OEBPS/text/ch1.xhtml',
          resolveHref: (base, href) => href,
        );

    test('块级矢量插图排成 VectorArtItem，不是占位块', () async {
      final content = contentOf(
        '<html><body><figure>'
        '<svg viewBox="0 0 200 100"><rect width="200" height="100" fill="#cccccc"/></svg>'
        '</figure></body></html>',
      );

      expect(content.blocks, hasLength(1));
      expect(content.blocks.first.kind, BlockKind.vector);
      expect(content.blocks.first.vectorSvg, isNotNull);

      final layout = await layoutChapter(
        content: content,
        paper: PageSize.ebook,
        typo: EbookTypo.forLanguage('zh'),
        colors: _colors,
        imageLoader: (path) async => null,
      );

      final items = layout.pages.expand((p) => p.items).toList();
      final vectors = items.whereType<VectorArtItem>().toList();
      expect(vectors, hasLength(1));
      expect(items.whereType<MissingImageItem>(), isEmpty);
      // 宽 200 用户单位 ×0.75 = 150pt，内容区 336pt —— 只缩不放，所以保持 150。
      expect(vectors.first.width, closeTo(150, 0.5));
      expect(vectors.first.height, closeTo(75, 0.5));
      expect(vectors.first.doc.shapes, hasLength(1));
    });

    test('画不出来的矢量插图仍然占位，不静默消失', () async {
      final content = contentOf(
        '<html><body><figure>'
        '<svg viewBox="0 0 200 100"><text x="10" y="50">说明</text></svg>'
        '</figure></body></html>',
      );

      final layout = await layoutChapter(
        content: content,
        paper: PageSize.ebook,
        typo: EbookTypo.forLanguage('zh'),
        colors: _colors,
        imageLoader: (path) async => null,
      );

      final items = layout.pages.expand((p) => p.items).toList();
      expect(items.whereType<VectorArtItem>(), isEmpty);
      expect(items.whereType<MissingImageItem>(), hasLength(1));
      expect(items.whereType<MissingImageItem>().first.label, contains('矢量插图'));
    });

    test('行内的小装饰 SVG 不占位（否则满页都是告示）', () {
      final content = contentOf(
        '<html><body><p>前<svg viewBox="0 0 10 10"><rect width="10" height="10"/></svg>后</p></body></html>',
      );
      // 行内 SVG 我们本来就不画图形；它不该产生矢量占位块。
      expect(content.blocks.where((b) => b.kind == BlockKind.vector), isEmpty);
    });
  });
}
