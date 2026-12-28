// Native raster regressions for author background-image on fixed-size blocks:
// these boxes have no text or <img>, yet must paint real pixels in final output.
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

/// 40x20 source: left half pure red, right half pure blue.
Future<ui.Image> _redBlueImage() async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas c = ui.Canvas(rec);
  c.drawRect(
    const ui.Rect.fromLTWH(0, 0, 20, 20),
    ui.Paint()..color = const ui.Color(0xFFFF0000),
  );
  c.drawRect(
    const ui.Rect.fromLTWH(20, 0, 20, 20),
    ui.Paint()..color = const ui.Color(0xFF0000FF),
  );
  return rec.endRecording().toImage(40, 20);
}

Future<({Uint8List bytes, CellBackgroundItem item, LaidOutPage page})>
_renderBox(ui.Image image, String css, {double w = 160, double h = 80}) async {
  final ChapterContent content = parseChapterHtml(
    '<html><head><style>div.t{width:${w.toInt()}px;height:${h.toInt()}px;border:1px solid #777777;$css}</style></head><body><p>before</p><div class="t"></div><p>after</p></body></html>',
    basePath: 'OEBPS/Text/bg.xhtml',
    resolveHref: resolveHref,
  );
  expect(
    content.blocks.where((Block b) => b.kind == BlockKind.backgroundBox),
    hasLength(1),
  );
  final ChapterLayout l = await layoutChapter(
    content: content,
    paper: PageSize.ebook,
    typo: const EbookTypo(
      bodySize: 16,
      fontFamily: 'Noto Sans',
      fontFamilyFallback: <String>[],
    ),
    colors: _colors,
    imageLoader: (String p) async => image,
  );
  expect(l.pages, hasLength(1));
  final LaidOutPage page = l.pages.single;
  final CellBackgroundItem item = page.items
      .whereType<CellBackgroundItem>()
      .single;
  expect(item.backgroundImage, same(image));
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(rec);
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, 600, 850),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  paintLaidOutPage(canvas, page, colors: _colors);
  final ui.Image out = await rec.endRecording().toImage(600, 850);
  final ByteData raw = (await out.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  ))!;
  out.dispose();
  return (
    bytes: Uint8List.fromList(
      raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
    ),
    item: item,
    page: page,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('empty fixed-size background boxes paint native pixels for repeat variants, stretch and centered position', () async {
    final ui.Image img = await _redBlueImage();
    (int, int, int) px(
      ({Uint8List bytes, CellBackgroundItem item, LaidOutPage page}) r,
      double dx,
      double dy,
    ) {
      final int x = (r.page.contentOrigin.dx + r.item.x + dx).round();
      final int y = (r.page.contentOrigin.dy + r.item.y + dy).round();
      final int i = (y * 600 + x) * 4;
      return (r.bytes[i], r.bytes[i + 1], r.bytes[i + 2]);
    }

    const (int, int, int) white = (255, 255, 255);
    bool isRed((int, int, int) c) => c.$1 > 235 && c.$2 < 20 && c.$3 < 20;
    bool isBlue((int, int, int) c) => c.$1 < 20 && c.$2 < 20 && c.$3 > 235;

    // Outer box 121.5x61.5pt, 0.75pt border, padding area 120x60pt.
    // Natural image 40x20px -> 30x15pt. First tile is red|blue horizontally.
    final repeat = await _renderBox(
      img,
      'background-image:url("../Images/pat.png");background-repeat:repeat',
    );
    expect(
      isRed(px(repeat, 5, 5)),
      isTrue,
      reason: 'repeat first tile left half',
    );
    expect(
      isBlue(px(repeat, 20, 5)),
      isTrue,
      reason: 'repeat first tile right half',
    );
    expect(
      isRed(px(repeat, 35, 5)),
      isTrue,
      reason: 'repeat next horizontal tile',
    );
    expect(
      isBlue(px(repeat, 20, 20)),
      isTrue,
      reason: 'repeat next vertical tile',
    );

    final repeatX = await _renderBox(
      img,
      'background-image:url("../Images/pat.png");background-repeat:repeat-x',
    );
    expect(isBlue(px(repeatX, 20, 5)), isTrue);
    expect(isRed(px(repeatX, 35, 5)), isTrue);
    expect(
      px(repeatX, 20, 25),
      white,
      reason: 'repeat-x must not paint a second row',
    );

    final repeatY = await _renderBox(
      img,
      'background-image:url("../Images/pat.png");background-repeat:repeat-y',
    );
    expect(
      isBlue(px(repeatY, 20, 20)),
      isTrue,
      reason: 'repeat-y paints second row',
    );
    expect(
      px(repeatY, 35, 5),
      white,
      reason: 'repeat-y must not paint second column',
    );

    final none = await _renderBox(
      img,
      'background-image:url("../Images/pat.png");background-repeat:no-repeat',
    );
    expect(isRed(px(none, 5, 5)), isTrue);
    expect(px(none, 35, 5), white);
    expect(px(none, 5, 25), white);

    final pct = await _renderBox(
      img,
      'background-image:url("../Images/pat.png");background-size:100% 100%',
    );
    expect(
      px(pct, 20, 20).$1,
      greaterThan(235),
      reason: 'stretch: red extends through old tile boundary',
    );
    expect(
      isRed(px(pct, 55, 50)),
      isTrue,
      reason: 'stretch fills scaled left half through bottom',
    );
    expect(
      isBlue(px(pct, 100, 55)),
      isTrue,
      reason: 'stretch scaled right half reaches far edge',
    );

    final center = await _renderBox(
      img,
      'background-image:url("../Images/pat.png");background-repeat:no-repeat;background-position:center center',
    );
    expect(
      px(center, 10, 10),
      white,
      reason: 'centered natural tile leaves left/top blank',
    );
    expect(
      isRed(px(center, 50, 25)),
      isTrue,
      reason: 'centered tile starts at (45,22.5)',
    );
    expect(px(center, 110, 50), white);

    final bottomRight = await _renderBox(
      img,
      'background-image:url("../Images/pat.png");background-repeat:no-repeat;background-position:right bottom',
    );
    expect(px(bottomRight, 5, 5), white);
    expect(
      isRed(px(bottomRight, 95, 50)),
      isTrue,
      reason: 'right bottom anchors tile at x=90,y=45',
    );
    expect(isBlue(px(bottomRight, 115, 55)), isTrue);
    final quarter = await _renderBox(
      img,
      'background-image:url("../Images/pat.png");background-repeat:no-repeat;background-position:25% 50%',
    );
    expect(px(quarter, 5, 5), white);
    expect(
      isRed(px(quarter, 25, 25)),
      isTrue,
      reason: '25% 50% offsets by (90*.25,45*.5)',
    );
    final offset = await _renderBox(
      img,
      'background-image:url("../Images/pat.png");background-repeat:no-repeat;background-position:10px 12px',
    );
    expect(px(offset, 5, 5), white);
    expect(
      isRed(px(offset, 10, 11)),
      isTrue,
      reason: 'px position maps through 0.75pt',
    );

    final halfWidth = await _renderBox(
      img,
      'background-image:url("../Images/pat.png");background-repeat:no-repeat;background-position:left top;background-size:50% auto',
    );
    expect(isRed(px(halfWidth, 20, 5)), isTrue);
    expect(
      isBlue(px(halfWidth, 40, 5)),
      isTrue,
      reason: '50% width scales to 60pt, red/blue split at 30pt',
    );
    expect(
      px(halfWidth, 20, 35),
      white,
      reason: 'auto height preserves aspect (30pt) and no-repeat stays single',
    );
    final fixedSize = await _renderBox(
      img,
      'background-image:url("../Images/pat.png");background-repeat:no-repeat;background-size:60px 30px',
    );
    expect(isRed(px(fixedSize, 20, 5)), isTrue);
    expect(
      isBlue(px(fixedSize, 40, 5)),
      isTrue,
      reason: '60px x 30px => 45pt x 22.5pt',
    );
    expect(px(fixedSize, 55, 5), white);

    final edgePos = await _renderBox(
      img,
      'background-image:url("../Images/pat.png");background-repeat:no-repeat;background-position:right 20px bottom 10px',
    );
    expect(
      px(edgePos, 70, 40),
      white,
      reason: 'tile starts 15pt in from right and 7.5pt up from bottom',
    );
    expect(
      isRed(px(edgePos, 80, 40)),
      isTrue,
      reason: 'edge-offset tile left half red at x=75..90',
    );
    expect(
      isBlue(px(edgePos, 100, 40)),
      isTrue,
      reason: 'edge-offset tile right half blue',
    );
    final pctEdge = await _renderBox(
      img,
      'background-image:url("../Images/pat.png");background-repeat:no-repeat;background-position:right 25% bottom 50%',
    );
    // right 25% => 120-30-30=60pt; bottom 50% => 60-15-30=15pt.
    expect(px(pctEdge, 50, 20), white);
    expect(isRed(px(pctEdge, 65, 20)), isTrue);
    expect(isBlue(px(pctEdge, 80, 20)), isTrue);
    final threeEdge = await _renderBox(
      img,
      'background-image:url("../Images/pat.png");background-repeat:no-repeat;background-position:right 20px center',
    );
    expect(
      isRed(px(threeEdge, 80, 30)),
      isTrue,
      reason: '3-token right 20px center: x=75, y centered=22.5',
    );
    expect(px(threeEdge, 80, 10), white);
    expect(
      CssSheet.parseInline('background-position:right 20em bottom 10px')
          .backgroundPosition,
      'right 20em bottom 10px',
    );
    expect(
      CssSheet.parseInline('background-position:right 20rem bottom 10px')
          .backgroundPosition,
      'right 20rem bottom 10px',
    );
    expect(
      CssSheet.parseInline('background-position:right 20ex bottom 10px')
          .backgroundPosition,
      isNull,
    );
    expect(
      CssSheet.parseInline('background-position:left 10px right 20px')
          .backgroundPosition,
      isNull,
    );
    // em lengths resolve against this box's authored computed font-size (24px=18pt).
    final emSize = await _renderBox(
      img,
      'font-size:24px;background-image:url("../Images/pat.png");background-repeat:no-repeat;background-size:2em auto',
    );
    expect(
      isRed(px(emSize, 10, 8)),
      isTrue,
      reason: '2em width=36pt red left half',
    );
    expect(
      isBlue(px(emSize, 25, 8)),
      isTrue,
      reason: '2em width=36pt blue right half',
    );
    expect(px(emSize, 40, 8), white, reason: 'em-sized tile ends at 36pt');
    final emOffset = await _renderBox(
      img,
      'font-size:24px;background-image:url("../Images/pat.png");background-repeat:no-repeat;background-position:right 2em bottom 1em',
    );
    // x=120-30-36=54pt, y=60-15-18=27pt.
    expect(isRed(px(emOffset, 65, 35)), isTrue);
    expect(isBlue(px(emOffset, 80, 35)), isTrue);
    expect(px(emOffset, 50, 35), white);
    // rem uses the root/base 16pt here, not the element's 24px=18pt font-size.
    final remSize = await _renderBox(
      img,
      'font-size:24px;background-image:url("../Images/pat.png");background-repeat:no-repeat;background-size:2rem auto',
    );
    expect(
      isRed(px(remSize, 10, 8)),
      isTrue,
      reason: '2rem=32pt red left half',
    );
    expect(
      isBlue(px(remSize, 25, 8)),
      isTrue,
      reason: 'blue begins at 16pt inside 32pt tile',
    );
    expect(
      px(remSize, 40, 8),
      white,
      reason: 'rem tile ends at 32pt, shorter than 2em',
    );
    final remOffset = await _renderBox(
      img,
      'font-size:24px;background-image:url("../Images/pat.png");background-repeat:no-repeat;background-position:right 2rem bottom 1rem',
    );
    // x=120-30-32=58pt, y=60-15-16=29pt.
    expect(isRed(px(remOffset, 65, 35)), isTrue);
    expect(isBlue(px(remOffset, 80, 35)), isTrue);
    expect(px(remOffset, 50, 35), white);

    img.dispose();
  });

  test('cover fills/clips while contain keeps aspect and solid fill; quiet border remains visible', () async {
    final ui.Image img = await _redBlueImage();
    const (int, int, int) black = (0, 0, 0);
    final contain = await _renderBox(
      img,
      'background-color:#000000;background-image:url("../Images/pat.png");background-repeat:no-repeat;background-size:contain',
      w: 120,
      h: 120,
    );
    final ({Uint8List bytes, CellBackgroundItem item, LaidOutPage page}) f =
        contain;
    final (int, int, int) Function(double, double) cp = (double dx, double dy) {
      final int x = (f.page.contentOrigin.dx + f.item.x + dx).round();
      final int y = (f.page.contentOrigin.dy + f.item.y + dy).round();
      final int i = (y * 600 + x) * 4;
      return (f.bytes[i], f.bytes[i + 1], f.bytes[i + 2]);
    };
    // Square area 90x90pt, natural aspect 2:1. contain draws 90x45 at top-left;
    // cover scales to 180x90 and clips the overflow right, filling all height.
    expect(cp(20, 10).$1, greaterThan(235));
    expect(cp(70, 10).$3, greaterThan(235));
    expect(
      cp(20, 70),
      black,
      reason: 'contain leaves solid background below fitted image',
    );
    expect(cp(85, 85), black);
    final cover = await _renderBox(
      img,
      'background-color:#000000;background-image:url("../Images/pat.png");background-repeat:no-repeat;background-size:cover',
      w: 120,
      h: 120,
    );
    final ({Uint8List bytes, CellBackgroundItem item, LaidOutPage page}) fc =
        cover;
    final (int, int, int) Function(double, double) cv = (double dx, double dy) {
      final int x = (fc.page.contentOrigin.dx + fc.item.x + dx).round();
      final int y = (fc.page.contentOrigin.dy + fc.item.y + dy).round();
      final int i = (y * 600 + x) * 4;
      return (fc.bytes[i], fc.bytes[i + 1], fc.bytes[i + 2]);
    };
    expect(
      cv(10, 75).$1,
      greaterThan(235),
      reason: 'cover fills bottom with the visible left-scaled half',
    );
    expect(cv(85, 85).$1, greaterThan(235));
    // Border is really painted at the outer edge (author #777 solid 1px).
    final int i =
        (((contain.item.y + contain.page.contentOrigin.dy).round()) * 600 +
            (contain.item.x + contain.page.contentOrigin.dx).round()) *
        4;
    final border = (
      contain.bytes[i],
      contain.bytes[i + 1],
      contain.bytes[i + 2],
    );
    // CSS default background-clip is border-box: the image now continues under
    // the translucent antialiased edge of the solid outline. The sampled edge
    // stays neutral gray, now with a tiny subpixel tint from the source.
    expect((border.$1 - border.$2).abs(), lessThanOrEqualTo(3));
    expect((border.$1 - border.$3).abs(), lessThanOrEqualTo(3));
    expect(
      border.$1,
      inInclusiveRange(80, 130),
      reason: 'gray border is actually painted',
    );
    img.dispose();
  });

  test('text-containing decorated container paints its authored background image behind glyphs inside padding box', () async {
    final ui.Image img = await _redBlueImage();
    final ChapterContent content = parseChapterHtml(
      '<html><head><style>.demo{width:200px;padding:20px;border:6px solid #0000ff;background-image:url("../Images/pat.png");background-repeat:no-repeat;background-size:100% 100%}.demo p{margin:0}</style></head><body><div class="demo"><p>卡片里的正文仍然正常显示并且位于背景图上方。</p><p>第二段也不能丢掉。</p></div></body></html>',
      basePath: 'OEBPS/Text/group.xhtml',
      resolveHref: resolveHref,
    );
    expect(content.groups, hasLength(1));
    expect(content.groups.single.backgroundImagePath, 'OEBPS/Images/pat.png');
    final ChapterLayout l = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: const EbookTypo(
        bodySize: 16,
        fontFamily: 'Noto Sans',
        fontFamilyFallback: <String>[],
      ),
      colors: _colors,
      imageLoader: (String p) async => img,
    );
    final ContainerBackdropItem bd = l.pages.single.backdrops.single;
    expect(bd.backgroundImage, same(img));
    expect(
      bd.backgroundClipLeft,
      0,
      reason: 'default background-clip is border-box',
    );
    expect(
      bd.backgroundAreaLeft,
      closeTo(4.5, 0.01),
      reason: 'default origin is padding-box (inside 6pt border)',
    );
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(rec);
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 600, 850),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
    paintLaidOutPage(canvas, l.pages.single, colors: _colors);
    final ui.Image out = await rec.endRecording().toImage(600, 850);
    final ByteData raw = (await out.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    out.dispose();
    final Uint8List bytes = Uint8List.fromList(
      raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
    );
    (int, int, int) rgb(double dx, double dy) {
      final int x = (l.pages.single.contentOrigin.dx + bd.x + dx).round();
      final int y = (l.pages.single.contentOrigin.dy + bd.y + dy).round();
      final int i = (y * 600 + x) * 4;
      return (bytes[i], bytes[i + 1], bytes[i + 2]);
    }

    expect(
      rgb(bd.backgroundAreaLeft + 2, bd.backgroundAreaTop + 2).$1,
      greaterThan(235),
      reason: 'stretch starts red in top-left padding',
    );
    expect(
      rgb(bd.width - bd.backgroundAreaRight - 2, bd.backgroundAreaTop + 2).$3,
      greaterThan(235),
      reason: 'stretch ends blue in top-right padding',
    );
    int dark = 0;
    for (int i = 0; i < bytes.length; i += 4) {
      if (bytes[i] < 20 && bytes[i + 1] < 20 && bytes[i + 2] < 20) dark++;
    }
    expect(
      dark,
      greaterThan(40),
      reason: 'text glyphs still paint above the background',
    );
    // Paragraph text and its original layout signature survive grouping.
    final List<TextItem> texts = l.pages.single.items
        .whereType<TextItem>()
        .toList();
    expect(texts.map((TextItem t) => t.text).join(), contains('卡片里的正文'));
    expect(texts.map((TextItem t) => t.text).join(), contains('第二段也不能丢掉'));
    img.dispose();
  });

  test(
    'border-only fixed decoration boxes emit and paint all four authored edges',
    () async {
      final ChapterContent content = parseChapterHtml(
        '<html><head><style>.bd{width:120px;height:80px;border-width:6px 8px 10px 12px;border-style:solid;border-color:#ff0000 #008000 #0000ff #ffff00}</style></head><body><p>before</p><div class="bd"></div><p>after</p></body></html>',
        basePath: 'OEBPS/Text/borderonly.xhtml',
        resolveHref: resolveHref,
      );
      expect(
        content.blocks.where((Block b) => b.kind == BlockKind.backgroundBox),
        hasLength(1),
      );
      final ChapterLayout l = await layoutChapter(
        content: content,
        paper: PageSize.ebook,
        typo: const EbookTypo(bodySize: 16),
        colors: _colors,
        imageLoader: (String p) async => null,
      );
      final LaidOutPage page = l.pages.single;
      final CellBackgroundItem it = page.items
          .whereType<CellBackgroundItem>()
          .single;
      expect(it.argb, isNull);
      expect(it.backgroundImage, isNull);
      expect(it.top?.color, const ui.Color(0xFFFF0000));
      expect(it.right?.color, const ui.Color(0xFF008000));
      expect(it.bottom?.color, const ui.Color(0xFF0000FF));
      expect(it.left?.color, const ui.Color(0xFFFFFF00));
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final ui.Canvas canvas = ui.Canvas(rec);
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, 600, 850),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
      paintLaidOutPage(canvas, page, colors: _colors);
      final ui.Image out = await rec.endRecording().toImage(600, 850);
      final ByteData raw = (await out.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      out.dispose();
      final Uint8List b = raw.buffer.asUint8List(
        raw.offsetInBytes,
        raw.lengthInBytes,
      );
      (int, int, int) at(double dx, double dy) {
        final int x = (page.contentOrigin.dx + it.x + dx).round();
        final int y = (page.contentOrigin.dy + it.y + dy).round();
        final int i = (y * 600 + x) * 4;
        return (b[i], b[i + 1], b[i + 2]);
      }

      final double cx = it.width / 2, cy = it.height / 2;
      expect(at(cx, 1.5).$1, greaterThan(230)); // top red
      expect(at(cx, 1.5).$2, lessThan(30));
      expect(at(cx, it.height - 2).$3, greaterThan(230)); // bottom blue
      expect(at(2, cy).$1, greaterThan(230)); // left yellow
      expect(at(2, cy).$2, greaterThan(230));
      expect(at(it.width - 2, cy).$2, greaterThan(80)); // right green
      expect(at(it.width - 2, cy).$1, lessThan(40));
      expect(at(cx, cy), (255, 255, 255)); // no fake background fill
    },
  );

  test('background-repeat round fits integer tiles and space distributes gaps without scaling source', () async {
    final CssDecl d = CssSheet.parseInline('background-repeat:repeat round');
    expect(d.backgroundRepeat, 'repeat round');
    expect(
      CssSheet.parseInline('background-repeat:round').backgroundRepeat,
      'round',
    );
    expect(
      CssSheet.parseInline('background-repeat:space').backgroundRepeat,
      'space',
    );
    expect(
      CssSheet.parseInline('background-repeat:stretch').backgroundRepeat,
      isNull,
    );
    final ui.Image img = await _redBlueImage();
    final round = await _renderBox(
      img,
      'background-image:url("../Images/pat.png");background-repeat:round;background-size:35px 25px',
    );
    (int, int, int) px(
      ({Uint8List bytes, CellBackgroundItem item, LaidOutPage page}) r,
      double dx,
      double dy,
    ) {
      final int x = (r.page.contentOrigin.dx + r.item.x + dx).round();
      final int y = (r.page.contentOrigin.dy + r.item.y + dy).round();
      final int i = (y * 600 + x) * 4;
      return (r.bytes[i], r.bytes[i + 1], r.bytes[i + 2]);
    }

    bool isRed((int, int, int) c) => c.$1 > 235 && c.$2 < 20 && c.$3 < 20;
    bool isBlue((int, int, int) c) => c.$1 < 20 && c.$2 < 20 && c.$3 > 235;
    const white = (255, 255, 255);
    // Positioning area 120x60pt. Width 30pt -> nearest count 4? 120/30=4 exact; use size actual:
    // 35px = 26.25pt -> round to 5 tiles, tile width 24pt. 25px=18.75pt -> round to 3, tile height 20pt.
    expect(px(round, 10, 5).$1, greaterThan(235));
    expect(
      isBlue(px(round, 18, 5)),
      isTrue,
      reason: 'first 24pt tile blue on its right half',
    );
    expect(
      isRed(px(round, 25, 5)),
      isTrue,
      reason: 'second rounded tile restarts at x=24 with red',
    );
    expect(
      px(round, 25, 25).$1,
      greaterThan(235),
      reason: 'second vertical row restarts at y=20',
    );
    expect(
      isBlue(px(round, 115, 55)),
      isTrue,
      reason: 'last tile reaches the right/bottom edge',
    );
    final space = await _renderBox(
      img,
      'background-image:url("../Images/pat.png");background-repeat:space;background-size:30px 30px',
    );
    // 30px=22.5pt; 120/22.5 -> 5 tiles, gaps 1.875pt (22.5..24.375).
    expect(px(space, 10, 5).$1, greaterThan(235));
    expect(
      px(space, 24.1, 5),
      white,
      reason: 'space leaves the calculated gap unpainted',
    );
    expect(
      px(space, 25.6, 5).$1,
      greaterThan(235),
      reason: 'second spaced tile starts after gap',
    );
    // Vertical 60/22.5 -> 2 tiles, one 15pt gap (22.5..37.5).
    expect(px(space, 5, 35), white, reason: 'vertical space gap is unpainted');
    expect(
      px(space, 5, 45).$1,
      greaterThan(235),
      reason: 'second vertical tile sits flush at bottom',
    );
    img.dispose();
  });

  test('fixed color box paints layered outer box shadows clipped outside its own rect', () async {
    final ChapterContent content = parseChapterHtml(
      '<html><head><style>.s{width:100px;height:60px;background-color:#ff0000;box-shadow:10px 10px 0 #0000ff,20px 10px 0 #008000}</style></head><body><div class="s"></div></body></html>',
      basePath: 'OEBPS/Text/shadowbox.xhtml',
      resolveHref: resolveHref,
    );
    expect(content.blocks.single.kind, BlockKind.backgroundBox);
    final ChapterLayout l = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: const EbookTypo(bodySize: 16),
      colors: _colors,
      imageLoader: (String p) async => null,
    );
    final LaidOutPage page = l.pages.single;
    final CellBackgroundItem it = page.items
        .whereType<CellBackgroundItem>()
        .single;
    expect(it.boxShadow, contains('10px 10px 0 0 #0000ff'));
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(rec);
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 600, 850),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
    paintLaidOutPage(canvas, page, colors: _colors);
    final ui.Image im = await rec.endRecording().toImage(600, 850);
    final ByteData raw = (await im.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    im.dispose();
    final Uint8List b = raw.buffer.asUint8List(
      raw.offsetInBytes,
      raw.lengthInBytes,
    );
    (int, int, int) at(double dx, double dy) {
      final int x = (page.contentOrigin.dx + it.x + dx).round();
      final int y = (page.contentOrigin.dy + it.y + dy).round();
      final int i = (y * 600 + x) * 4;
      return (b[i], b[i + 1], b[i + 2]);
    }

    const white = (255, 255, 255);
    expect(
      at(it.width + 5, it.height / 2).$3,
      greaterThan(220),
      reason: 'first blue shadow reaches 7.5pt right',
    );
    expect(at(it.width + 5, it.height / 2).$1, lessThan(30));
    expect(
      at(it.width + 9, it.height / 2).$2,
      greaterThan(90),
      reason:
          'second green shadow extends farther and is visible outside first',
    );
    expect(at(it.width + 9, it.height / 2).$1, lessThan(30));
    expect(
      at(it.width - 2, it.height / 2).$1,
      greaterThan(235),
      reason: 'outer shadow does not darken inside the opaque red box',
    );
    expect(at(it.width - 2, it.height / 2).$3, lessThan(30));
    expect(
      at(it.width + 2, it.height / 2).$3,
      greaterThan(220),
      reason: 'blue shadow fills outside right border',
    );
    expect(
      at(it.width + 18, it.height / 2),
      white,
      reason: 'nothing paints beyond the farthest shadow',
    );
    expect(at(-4, it.height / 2), white);
  });

  test('transparent rounded box keeps blurred spread shadow outside its shape only', () async {
    final ChapterContent content = parseChapterHtml(
      '<html><head><style>.s{width:100px;height:100px;border-radius:50%;box-shadow:8px 8px 12px 2px #0000ff}</style></head><body><div class="s"></div></body></html>',
      basePath: 'OEBPS/Text/shadowblur.xhtml',
      resolveHref: resolveHref,
    );
    expect(content.blocks.single.kind, BlockKind.backgroundBox);
    final ChapterLayout l = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: const EbookTypo(bodySize: 16),
      colors: _colors,
      imageLoader: (String p) async => null,
    );
    final LaidOutPage page = l.pages.single;
    final CellBackgroundItem it = page.items
        .whereType<CellBackgroundItem>()
        .single;
    expect(it.argb, isNull);
    expect(it.radiusTopLeftX, closeTo(37.5, 0.01));
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(rec);
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 600, 850),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
    paintLaidOutPage(canvas, page, colors: _colors);
    final ui.Image im = await rec.endRecording().toImage(600, 850);
    final ByteData raw = (await im.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    im.dispose();
    final Uint8List b = raw.buffer.asUint8List(
      raw.offsetInBytes,
      raw.lengthInBytes,
    );
    (int, int, int) at(double dx, double dy) {
      final int x = (page.contentOrigin.dx + it.x + dx).round();
      final int y = (page.contentOrigin.dy + it.y + dy).round();
      final int i = (y * 600 + x) * 4;
      return (b[i], b[i + 1], b[i + 2]);
    }

    expect(at(it.width / 2, it.height / 2), (
      255,
      255,
      255,
    ), reason: 'transparent interior excludes its own shadow');
    expect(at(38, 36), (
      255,
      255,
      255,
    ), reason: 'offset shadow does not leak inside the source circle');
    final (int, int, int) outside = at(it.width + 2, it.height / 2 + 5);
    expect(
      outside.$3,
      greaterThan(120),
      reason: 'blue shadow extends beyond the right edge: $outside',
    );
    expect(
      outside.$1,
      lessThan(outside.$3 - 50),
      reason: 'shadow is blue-dominant: $outside',
    );
    final (int, int, int) outsideBottom = at(it.width / 2 + 5, it.height + 2);
    expect(
      outsideBottom.$3,
      greaterThan(120),
      reason: 'blurred shadow extends below: $outsideBottom',
    );
    expect(at(1, 1), (
      255,
      255,
      255,
    ), reason: 'far upper-left outside shadow remains paper');
    // The blur reaches further than a hard shadow but fades: sample at two distances.
    final (int, int, int) near = at(it.width / 2 + 5, it.height + 5);
    final (int, int, int) farther = at(it.width / 2 + 5, it.height + 22);
    expect(
      near.$1,
      lessThan(farther.$1),
      reason:
          'blur softens toward paper away from the circle: $near vs $farther',
    );
    expect(near.$3, greaterThanOrEqualTo(farther.$3));
    expect(farther, (
      255,
      255,
      255,
    ), reason: 'far blur tail fully fades to paper');
  });

  test('solid-color fixed boxes honor border-box, padding-box and content-box painting areas', () async {
    Future<({Uint8List bytes, CellBackgroundItem item, LaidOutPage page})>
    colorBox(String clip) async {
      final ChapterContent content = parseChapterHtml(
        '<html><head><style>div.t{width:40px;height:30px;padding:5px;background-color:#ff0000;background-clip:$clip;border:6px solid #0000ff}</style></head><body><div class="t"></div></body></html>',
        basePath: 'OEBPS/Text/bg.xhtml',
        resolveHref: resolveHref,
      );
      expect(content.blocks.single.kind, BlockKind.backgroundBox);
      final ChapterLayout l = await layoutChapter(
        content: content,
        paper: PageSize.ebook,
        typo: const EbookTypo(bodySize: 16),
        colors: _colors,
        imageLoader: (String p) async => null,
      );
      final LaidOutPage page = l.pages.single;
      final CellBackgroundItem item = page.items
          .whereType<CellBackgroundItem>()
          .single;
      expect(item.backgroundImage, isNull);
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final ui.Canvas canvas = ui.Canvas(rec);
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, 600, 850),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
      paintLaidOutPage(canvas, page, colors: _colors);
      final ui.Image out = await rec.endRecording().toImage(600, 850);
      final ByteData raw = (await out.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      out.dispose();
      return (
        bytes: Uint8List.fromList(
          raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
        ),
        item: item,
        page: page,
      );
    }

    final borderBox = await colorBox('border-box');
    final paddingBox = await colorBox('padding-box');
    final contentBox = await colorBox('content-box');
    expect(borderBox.item.colorClipLeft, 0);
    expect(
      paddingBox.item.colorClipLeft,
      closeTo(4.5, 0.01),
      reason: 'border 6px = 4.5pt excluded',
    );
    expect(
      contentBox.item.colorClipLeft,
      closeTo(8.25, 0.01),
      reason: 'border 4.5pt + padding 3.75pt excluded',
    );
    (int, int, int) at(
      ({Uint8List bytes, CellBackgroundItem item, LaidOutPage page}) r,
      double dx,
      double dy,
    ) {
      final int x = (r.page.contentOrigin.dx + r.item.x + dx).round();
      final int y = (r.page.contentOrigin.dy + r.item.y + dy).round();
      final int i = (y * 600 + x) * 4;
      return (r.bytes[i], r.bytes[i + 1], r.bytes[i + 2]);
    }

    // 6pt inside the outer edge is in the padding ring: border-box and padding-box are red there, content-box is paper white.
    expect(at(borderBox, 6.2, borderBox.item.height / 2).$1, greaterThan(240));
    expect(
      at(paddingBox, 6.2, paddingBox.item.height / 2).$1,
      greaterThan(240),
    );
    expect(at(contentBox, 6.2, contentBox.item.height / 2), (255, 255, 255));
    // Content rectangle is red for all three; outer border pixels are author blue.
    for (final ({Uint8List bytes, CellBackgroundItem item, LaidOutPage page}) r
        in <({Uint8List bytes, CellBackgroundItem item, LaidOutPage page})>[
          borderBox,
          paddingBox,
          contentBox,
        ]) {
      expect(at(r, r.item.width / 2, r.item.height / 2).$1, greaterThan(240));
      expect(at(r, r.item.width / 2, r.item.height / 2).$3, lessThan(20));
      final borderPixel = at(r, r.item.width / 2, 2);
      expect(borderPixel.$3, greaterThan(220));
    }
  });

  test('fixed decoration box opacity composites background, outline and shadow as one translucent layer', () async {
    Future<({Uint8List bytes, LaidOutPage page, CellBackgroundItem item})>
    render(String opacity) async {
      final ChapterContent content = parseChapterHtml(
        '<html><head><style>.s{width:100px;height:60px;background-color:#ff0000;outline:#00ff00 solid 4px;outline-offset:4px;box-shadow:20px 20px 0 #0000ff;opacity:$opacity}</style></head><body><div class="s"></div></body></html>',
        basePath: 'OEBPS/Text/opacitybox.xhtml',
        resolveHref: resolveHref,
      );
      expect(
        content.blocks.single.opacity,
        closeTo(double.parse(opacity), 0.0001),
      );
      final ChapterLayout l = await layoutChapter(
        content: content,
        paper: PageSize.ebook,
        typo: const EbookTypo(bodySize: 16),
        colors: _colors,
        imageLoader: (String p) async => null,
      );
      final LaidOutPage page = l.pages.single;
      final CellBackgroundItem item = page.items
          .whereType<CellBackgroundItem>()
          .single;
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final ui.Canvas canvas = ui.Canvas(rec);
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, 600, 850),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
      paintLaidOutPage(canvas, page, colors: _colors);
      final ui.Image im = await rec.endRecording().toImage(600, 850);
      final ByteData raw = (await im.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      im.dispose();
      return (
        bytes: Uint8List.fromList(
          raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
        ),
        page: page,
        item: item,
      );
    }

    final opaque = await render('1');
    final half = await render('0.5');
    expect(half.item.width, opaque.item.width);
    expect(half.item.height, opaque.item.height);
    expect(half.item.x, opaque.item.x);
    expect(half.item.y, opaque.item.y);
    (int, int, int) at(
      ({Uint8List bytes, LaidOutPage page, CellBackgroundItem item}) r,
      double dx,
      double dy,
    ) {
      final int x = (r.page.contentOrigin.dx + r.item.x + dx).round();
      final int y = (r.page.contentOrigin.dy + r.item.y + dy).round();
      final int i = (y * 600 + x) * 4;
      return (r.bytes[i], r.bytes[i + 1], r.bytes[i + 2]);
    }

    expect(at(opaque, opaque.item.width / 2, opaque.item.height / 2), (
      255,
      0,
      0,
    ));
    final (int, int, int) fill = at(
      half,
      half.item.width / 2,
      half.item.height / 2,
    );
    expect(fill.$1, inInclusiveRange(253, 256));
    expect(
      fill.$2,
      inInclusiveRange(124, 131),
      reason: 'red background half composited over white: $fill',
    );
    expect(fill.$3, fill.$2);
    // Green outline sits 4px outside the edge; 4px stroke centred at +6px.
    final (int, int, int) ring = at(half, -4.5, half.item.height / 2);
    expect(ring.$2, greaterThan(245));
    expect(
      ring.$1,
      inInclusiveRange(122, 133),
      reason: 'outline is alpha-composited: $ring',
    );
    expect(ring.$3, ring.$1);
    // Blue shadow beyond the outline's bottom edge still belongs to the layer.
    final (int, int, int) shadow = at(
      half,
      half.item.width / 2,
      half.item.height + 6.8,
    );
    expect(shadow.$3, greaterThan(245));
    expect(
      shadow.$1,
      inInclusiveRange(122, 133),
      reason: 'outer shadow is alpha-composited: $shadow',
    );
    expect(shadow.$2, shadow.$1);
    // A fully transparent box paints nothing while retaining its geometry.
    final zero = await render('0');
    expect(at(zero, zero.item.width / 2, zero.item.height / 2), (
      255,
      255,
      255,
    ));
    expect(at(zero, -4.5, zero.item.height / 2), (255, 255, 255));
  });

  test('background-origin and background-clip independently position and clip fixed box images', () async {
    expect(
      CssSheet.parseInline('background-origin:content-box').backgroundOrigin,
      'content-box',
    );
    expect(
      CssSheet.parseInline('background-origin:border-box').backgroundOrigin,
      'border-box',
    );
    expect(
      CssSheet.parseInline('background-origin:weird').backgroundOrigin,
      isNull,
    );
    final ui.Image img = await _redBlueImage();
    Future<({Uint8List bytes, LaidOutPage page, CellBackgroundItem item})> shot(
      String css,
    ) async {
      final ChapterContent content = parseChapterHtml(
        '<html><head><style>.s{$css}</style></head><body><div class="s"></div></body></html>',
        basePath: 'OEBPS/Text/bgorigin.xhtml',
        resolveHref: resolveHref,
      );
      final ChapterLayout l = await layoutChapter(
        content: content,
        paper: PageSize.ebook,
        typo: const EbookTypo(bodySize: 16),
        colors: _colors,
        imageLoader: (String p) async => img,
      );
      final LaidOutPage page = l.pages.single;
      final CellBackgroundItem it = page.items
          .whereType<CellBackgroundItem>()
          .single;
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final ui.Canvas canvas = ui.Canvas(rec);
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, 600, 850),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
      paintLaidOutPage(canvas, page, colors: _colors);
      final ui.Image im = await rec.endRecording().toImage(600, 850);
      final ByteData raw = (await im.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      im.dispose();
      return (
        bytes: Uint8List.fromList(
          raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
        ),
        page: page,
        item: it,
      );
    }

    (int, int, int) at(
      ({Uint8List bytes, LaidOutPage page, CellBackgroundItem item}) r,
      double dx,
      double dy,
    ) {
      final int x = (r.page.contentOrigin.dx + r.item.x + dx).round();
      final int y = (r.page.contentOrigin.dy + r.item.y + dy).round();
      final int i = (y * 600 + x) * 4;
      return (r.bytes[i], r.bytes[i + 1], r.bytes[i + 2]);
    }

    const base =
        'width:100px;height:60px;border:10px solid transparent;background-image:url("../Images/pat.png");background-repeat:repeat;background-color:#ffff00;';
    final borderBox = await shot(
      '${base}background-clip:border-box;background-origin:padding-box',
    );
    expect(
      at(borderBox, borderBox.item.width - 2, 10).$3,
      greaterThan(235),
      reason: 'border-box clip lets repeated tile paint under right transparent border',
    );
    expect(
      at(borderBox, 10, borderBox.item.height - 2).$1,
      greaterThan(235),
      reason: 'border-box clip lets tile paint under bottom transparent border',
    );
    final paddingBox = await shot(
      '${base}background-clip:padding-box;background-origin:padding-box',
    );
    expect(at(paddingBox, paddingBox.item.width - 2, 10), (
      255,
      255,
      255,
    ), reason: 'padding-box clip excludes right border area');
    expect(at(paddingBox, 10, paddingBox.item.height - 2), (
      255,
      255,
      255,
    ), reason: 'padding-box clip excludes bottom border area');
    expect(
      at(paddingBox, 20, 10).$1,
      greaterThan(235),
      reason: 'content area still paints image',
    );
    // Origin with padding+border and no-repeat 100% 100%.
    const originBase =
        'width:100px;height:60px;padding:10px;border:10px solid transparent;background-image:url("../Images/pat.png");background-repeat:no-repeat;background-size:100% 100%;background-color:#ffff00;background-clip:padding-box;';
    final contentOrigin = await shot(
      '${originBase}background-origin:content-box',
    );
    expect(contentOrigin.item.backgroundAreaLeft, closeTo(15.0, 0.01));
    expect(contentOrigin.item.backgroundClipLeft, closeTo(7.5, 0.01));
    expect(
      at(contentOrigin, 12, 12),
      (255, 255, 0),
      reason: 'padding ring stays background color when image originates at content box',
    );
    expect(
      at(contentOrigin, 40, 30).$1,
      greaterThan(235),
      reason: 'content-box-origin image red half',
    );
    expect(
      at(contentOrigin, 60, 30).$3,
      greaterThan(235),
      reason: 'content-box-origin image blue half ends before padding ring',
    );
    expect(
      at(contentOrigin, 94, 30).$2,
      greaterThan(240),
      reason: 'right padding ring remains yellow outside content-box image',
    );
    final paddingOrigin = await shot(
      '${originBase}background-origin:padding-box',
    );
    expect(paddingOrigin.item.backgroundAreaLeft, closeTo(7.5, 0.01));
    expect(
      at(paddingOrigin, 12, 12).$1,
      greaterThan(235),
      reason: 'padding-box origin scales image into padding ring',
    );
    expect(at(paddingOrigin, 12, 12).$2, lessThan(30));
    final borderOrigin = await shot(
      '${originBase}background-clip:border-box;background-origin:border-box',
    );
    expect(borderOrigin.item.backgroundAreaLeft, 0);
    expect(borderOrigin.item.backgroundClipLeft, 0);
    expect(
      at(borderOrigin, 5, 30).$1,
      greaterThan(235),
      reason: 'border-box origin+clip paints red under left border',
    );
    img.dispose();
  });

  test('structured text group honors background-origin content-box separately from padding-box clip', () async {
    final ui.Image img = await _redBlueImage();
    final ChapterContent content = parseChapterHtml(
      '<html><head><style>.card{width:200px;padding:20px;border:10px solid transparent;background-color:#ffff00;background-image:url("../Images/pat.png");background-repeat:no-repeat;background-size:100% 100%;background-clip:padding-box;background-origin:content-box}.card p{margin:0;text-align:right}</style></head><body><div class="card"><p>背景原点正文</p></div></body></html>',
      basePath: 'OEBPS/Text/bgorigin_group.xhtml',
      resolveHref: resolveHref,
    );
    expect(content.groups.single.backgroundOrigin, 'content-box');
    expect(content.groups.single.backgroundClip, 'padding-box');
    final ChapterLayout l = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: const EbookTypo(
        bodySize: 16,
        fontFamily: 'Noto Sans',
        fontFamilyFallback: <String>[],
      ),
      colors: _colors,
      imageLoader: (String p) async => img,
    );
    final LaidOutPage page = l.pages.single;
    final ContainerBackdropItem bd = page.backdrops.single;
    expect(
      bd.backgroundAreaLeft,
      closeTo(22.5, 0.01),
      reason: '10px border + 20px padding = 22.5pt',
    );
    expect(
      bd.backgroundClipLeft,
      closeTo(7.5, 0.01),
      reason: 'padding-box clip excludes only the 10px border',
    );
    expect(bd.backgroundImage, same(img));
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(rec);
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 600, 850),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
    paintLaidOutPage(canvas, page, colors: _colors);
    final ui.Image im = await rec.endRecording().toImage(600, 850);
    final ByteData raw = (await im.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    im.dispose();
    final Uint8List rgba = raw.buffer.asUint8List(
      raw.offsetInBytes,
      raw.lengthInBytes,
    );
    (int, int, int) at(double dx, double dy) {
      final int x = (page.contentOrigin.dx + bd.x + dx).round();
      final int y = (page.contentOrigin.dy + bd.y + dy).round();
      final int i = (y * 600 + x) * 4;
      return (rgba[i], rgba[i + 1], rgba[i + 2]);
    }

    final (int, int, int) ring = at(12, 12);
    expect(ring.$1, greaterThan(235));
    expect(ring.$2, greaterThan(235));
    expect(
      ring.$3,
      lessThan(30),
      reason:
          'padding ring stays solid yellow outside content-box-origin image: $ring',
    );
    final (int, int, int) leftContent = at(35, 30);
    expect(
      leftContent.$1,
      greaterThan(235),
      reason:
          'image starts at content box left inset and draws red on left half: $leftContent',
    );
    expect(leftContent.$3, lessThan(30));
    img.dispose();
  });

  test('bounded linear-gradient directions and color stops paint natively without image loading', () async {
    String grad(String css) =>
        CssSheet.parseInline('background-image:$css').backgroundImagePath!;
    expect(
      grad('linear-gradient(to right, #ff0000, #0000ff)'),
      startsWith(
        'linear-gradient(90.0000|4294901760:0.000000|4278190335:1.000000',
      ),
    );
    expect(
      grad('linear-gradient(to top left, red, blue)'),
      startsWith('linear-gradient(315.0000|'),
    );
    expect(
      grad('linear-gradient(to bottom right, red, blue)'),
      startsWith('linear-gradient(135.0000|'),
    );
    expect(
      grad('linear-gradient(45deg, red 25%, blue 75%)'),
      'linear-gradient(45.0000|4294901760:0.250000|4278190335:0.750000)',
    );
    expect(
      grad('linear-gradient(red, lime 20%, blue)'),
      'linear-gradient(180.0000|4294901760:0.000000|4278255360:0.200000|4278190335:1.000000)',
    );

    Future<({Uint8List bytes, LaidOutPage page, CellBackgroundItem item})>
    render(String style) async {
      int loads = 0;
      final ChapterContent c = parseChapterHtml(
        '<html><head><style>.s{$style}</style></head><body><div class="s"></div></body></html>',
        basePath: 'OEBPS/Text/gradient.xhtml',
        resolveHref: resolveHref,
      );
      final ChapterLayout l = await layoutChapter(
        content: c,
        paper: PageSize.ebook,
        typo: const EbookTypo(bodySize: 16),
        colors: _colors,
        imageLoader: (String p) async {
          loads++;
          return null;
        },
      );
      expect(
        loads,
        0,
        reason: 'native gradient must not request a missing image path',
      );
      final LaidOutPage page = l.pages.single;
      final CellBackgroundItem item = page.items
          .whereType<CellBackgroundItem>()
          .single;
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final ui.Canvas canvas = ui.Canvas(rec);
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, 600, 850),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
      paintLaidOutPage(canvas, page, colors: _colors);
      final ui.Image im = await rec.endRecording().toImage(600, 850);
      final ByteData raw = (await im.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      im.dispose();
      return (
        bytes: Uint8List.fromList(
          raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
        ),
        page: page,
        item: item,
      );
    }

    (int, int, int) at(
      ({Uint8List bytes, LaidOutPage page, CellBackgroundItem item}) r,
      double dx,
      double dy,
    ) {
      final int x = (r.page.contentOrigin.dx + r.item.x + dx).round();
      final int y = (r.page.contentOrigin.dy + r.item.y + dy).round();
      final int i = (y * 600 + x) * 4;
      return (r.bytes[i], r.bytes[i + 1], r.bytes[i + 2]);
    }

    final horizontal = await render(
      'width:100px;height:60px;background-image:linear-gradient(90deg,#ff0000,#0000ff)',
    );
    final (int, int, int) l = at(horizontal, 2, 30);
    final (int, int, int) m = at(horizontal, 37.5, 30);
    final (int, int, int) r = at(horizontal, 72, 30);
    expect(l.$1, greaterThan(235));
    expect(l.$3, lessThan(25));
    expect(m.$1, inInclusiveRange(110, 145));
    expect(m.$3, inInclusiveRange(110, 145));
    expect(r.$3, greaterThan(235));
    expect(r.$1, lessThan(25));
    final vertical = await render(
      'width:60px;height:100px;background-image:linear-gradient(to bottom,#00ff00,#0000ff)',
    );
    final (int, int, int) top = at(vertical, 30, 2);
    final (int, int, int) bottom = at(vertical, 30, 72);
    expect(top.$2, greaterThan(235));
    expect(top.$3, lessThan(25));
    expect(bottom.$3, greaterThan(235));
    expect(bottom.$2, lessThan(25));

    // A gradient is an area-sized tile for auto; explicit size, position and
    // repeat modes transform and lay out that tile like any other bg image.
    final sized = await render(
      'width:100px;height:60px;background-image:linear-gradient(90deg,#ff0000,#0000ff);background-size:30px 30px;background-repeat:no-repeat;background-position:right 5px bottom',
    );
    // Area 75x45pt; tile 22.5x22.5pt at x=75-22.5-3.75=48.75, y=22.5.
    expect(
      at(sized, 40, 30),
      (255, 255, 255),
      reason: 'no-repeat gradient tile leaves space left of its positioned box',
    );
    expect(
      at(sized, 52, 30).$1,
      greaterThan(200),
      reason: 'inside sized tile left is red',
    );
    expect(
      at(sized, 69, 30).$3,
      greaterThan(215),
      reason: 'inside sized tile right is blue',
    );
    expect(at(sized, 73, 30), (
      255,
      255,
      255,
    ), reason: 'tile ends before right box edge');

    final repeated = await render(
      'width:100px;height:60px;background-image:linear-gradient(90deg,#ff0000,#0000ff);background-size:30px 20px;background-repeat:repeat-x',
    );
    // Tiles 22.5x15pt at y=0 only: each tile restarts red at its own left edge.
    expect(at(repeated, 2, 8).$1, greaterThan(215));
    expect(
      at(repeated, 12, 8).$3,
      greaterThan(100),
      reason: 'first gradient tile blends toward blue',
    );
    expect(at(repeated, 20, 8).$3, greaterThan(215));
    expect(
      at(repeated, 24, 8).$1,
      greaterThan(215),
      reason: 'second horizontal tile restarts red at x=22.5',
    );
    expect(at(repeated, 24, 30), (
      255,
      255,
      255,
    ), reason: 'repeat-x does not paint a second vertical row');

    final emGradient = await render(
      'font-size:24px;width:100px;height:60px;background-image:linear-gradient(90deg,#ff0000,#0000ff);background-size:2em 1rem;background-repeat:no-repeat;background-position:left top',
    );
    // Element em=18pt -> width 36pt; root rem=16pt -> height 16pt.
    expect(
      at(emGradient, 10, 8).$1,
      greaterThan(160),
      reason: 'inside 2em wide gradient tile red-ish left',
    );
    expect(
      at(emGradient, 30, 8).$3,
      greaterThan(180),
      reason: 'tile blue-ish near 36pt right',
    );
    expect(at(emGradient, 40, 8), (
      255,
      255,
      255,
    ), reason: '2em tile ends at 36pt');
    expect(at(emGradient, 10, 20), (
      255,
      255,
      255,
    ), reason: '1rem tile height ends at 16pt');

    // Radial gradients: circle/ellipse and explicit/keyword radii are all
    // drawn natively; multi-layer processing above already accepts them too.
    final radial = await render(
      'width:100px;height:60px;background-image:radial-gradient(circle closest-side,#ff0000 0%,#0000ff 100%)',
    );
    final (int, int, int) radialCenter = at(radial, 37.5, 22.5);
    expect(
      radialCenter.$1,
      greaterThan(235),
      reason: 'radial circle center is red',
    );
    expect(radialCenter.$3, lessThan(20));
    final (int, int, int) radialTop = at(radial, 37.5, 2);
    expect(
      radialTop.$3,
      greaterThan(180),
      reason: 'near closest-side radius is blue-dominant: $radialTop',
    );
    expect(radialTop.$1, lessThan(90));
    expect(
      at(radial, 3, 3).$3,
      greaterThan(235),
      reason: 'outside radial radius keeps last blue color',
    );

    final explicitRadial = await render(
      'width:100px;height:60px;background-image:radial-gradient(circle 24px at 50% 50%,#00ff00 0%,#000000 100%)',
    );
    final (int, int, int) explicitCenter = at(explicitRadial, 37.5, 22.5);
    expect(
      explicitCenter.$2,
      greaterThan(215),
      reason: 'midpoint rounding stays near green center of explicit circle',
    );
    expect(explicitCenter.$1, lessThan(20));
    final (int, int, int) explicitOutside = at(explicitRadial, 60, 22.5);
    expect(
      explicitOutside.$2,
      lessThan(20),
      reason: '22.5pt from center exceeds 24px=18pt radius -> black',
    );

    final elliptical = await render(
      'width:100px;height:60px;background-image:radial-gradient(ellipse 30px 15px at center,#ff0000 0%,#0000ff 100%)',
    );
    final (int, int, int) ellipseCenter = at(elliptical, 37.5, 22.5);
    expect(ellipseCenter.$1, greaterThan(210));
    final (int, int, int) alongX = at(elliptical, 55.5, 22.5);
    // dx=18pt of rx=22.5pt => t=.8, mostly blue but not clamped yet.
    expect(
      alongX.$3,
      greaterThan(170),
      reason: 'inside wide ellipse horizontal radius: $alongX',
    );
    expect(alongX.$1, inInclusiveRange(20, 110));
    final (int, int, int) alongY = at(elliptical, 37.5, 40.5);
    // dy=18pt already exceeds ry=15px*0.75=11.25pt => clamped blue.
    expect(
      alongY.$3,
      greaterThan(215),
      reason: 'outside short vertical ellipse radius is blue: $alongY',
    );
    expect(alongY.$1, lessThan(20));

    final pctEllipse = await render(
      'width:100px;height:60px;background-image:radial-gradient(ellipse 50% 25% at center,#ff0000 0%,#0000ff 100%)',
    );
    final (int, int, int) pctCenter = at(pctEllipse, 37.5, 22.5);
    expect(
      pctCenter.$1,
      greaterThan(210),
      reason: 'percent ellipse center red',
    );
    final (int, int, int) pctMidX = at(pctEllipse, 55.5, 22.5);
    // rx=50% of 75pt=37.5pt, dx=18pt => t=.48; still inside, mixed.
    expect(
      pctMidX.$1,
      inInclusiveRange(80, 180),
      reason: 'percent ellipse width basis: $pctMidX',
    );
    expect(pctMidX.$3, inInclusiveRange(80, 180));
    final (int, int, int) pctNearX = at(pctEllipse, 73, 22.5);
    expect(
      pctNearX.$3,
      greaterThan(190),
      reason: 'near 50% horizontal radius is blue',
    );
    final (int, int, int) pctNearY = at(pctEllipse, 37.5, 12);
    // ry=25% of 45pt=11.25pt; dy=10.5pt is already 93% toward blue.
    expect(
      pctNearY.$3,
      greaterThan(190),
      reason: 'percent ellipse height basis: $pctNearY',
    );
    expect(pctNearY.$1, lessThan(70));
    expect(
      CssSheet.parseInline(
        'background-image:radial-gradient(circle 50%,#ff0000,#0000ff)',
      ).backgroundImagePath,
      isNull,
      reason: 'circle percentage radius is invalid CSS',
    );
    expect(
      CssSheet.parseInline(
        'background-image:radial-gradient(ellipse 50% 25%,#ff0000,#0000ff)',
      ).backgroundImagePath,
      'radial-gradient(ellipse;50% 25%;center center|4294901760:0.000000|4278190335:1.000000)',
    );
  });

  test('multiple background layers paint first-on-top with independent size/repeat metadata', () async {
    final ui.PictureRecorder dotRec = ui.PictureRecorder();
    final ui.Canvas dotCanvas = ui.Canvas(dotRec);
    dotCanvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 10, 10),
      ui.Paint()..color = const ui.Color(0xFF00FF00),
    );
    final ui.Image dots = await dotRec.endRecording().toImage(20, 20);
    final ChapterContent content = parseChapterHtml(
      '<html><head><style>.s{width:100px;height:60px;background-color:#000000;background-image:url("../Images/dots.png"),linear-gradient(90deg,#ff0000,#0000ff);background-repeat:repeat,no-repeat;background-position:left top,left top;background-size:20px 20px,auto auto}</style></head><body><div class="s"></div></body></html>',
      basePath: 'OEBPS/Text/multibg.xhtml',
      resolveHref: resolveHref,
    );
    final ChapterLayout l = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: const EbookTypo(bodySize: 16),
      colors: _colors,
      imageLoader: (String p) async => p.endsWith('dots.png') ? dots : null,
    );
    final LaidOutPage page = l.pages.single;
    final CellBackgroundItem it = page.items
        .whereType<CellBackgroundItem>()
        .single;
    expect(it.backgroundLayers, hasLength(2));
    expect(it.backgroundLayers![0].image, same(dots));
    expect(it.backgroundLayers![0].gradient, isNull);
    expect(it.backgroundLayers![0].repeat, 'repeat');
    expect(it.backgroundLayers![0].size, '20px 20px');
    expect(it.backgroundLayers![1].image, isNull);
    expect(
      it.backgroundLayers![1].gradient,
      startsWith('linear-gradient(90.0000|'),
    );
    expect(it.backgroundLayers![1].repeat, 'no-repeat');
    expect(it.backgroundLayers![1].size, 'auto auto');
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(rec);
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 600, 850),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
    paintLaidOutPage(canvas, page, colors: _colors);
    final ui.Image im = await rec.endRecording().toImage(600, 850);
    final ByteData raw = (await im.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    im.dispose();
    final Uint8List b = raw.buffer.asUint8List(
      raw.offsetInBytes,
      raw.lengthInBytes,
    );
    (int, int, int) at(double dx, double dy) {
      final int x = (page.contentOrigin.dx + it.x + dx).round();
      final int y = (page.contentOrigin.dy + it.y + dy).round();
      final int i = (y * 600 + x) * 4;
      return (b[i], b[i + 1], b[i + 2]);
    }

    expect(at(2, 2), (
      0,
      255,
      0,
    ), reason: 'top image green square is painted over bottom gradient');
    final (int, int, int) gap = at(11, 2);
    expect(
      gap.$1,
      greaterThan(190),
      reason: 'transparent image gap exposes bottom gradient red: $gap',
    );
    expect(gap.$2, lessThan(25));
    expect(
      gap.$3,
      inInclusiveRange(25, 70),
      reason: 'bottom gradient blends toward blue at x=11pt: $gap',
    );
    expect(at(20, 2), (
      0,
      255,
      0,
    ), reason: 'first layer repeat tile restarts every 15pt');
    final (int, int, int) lowerGap = at(11, 32);
    expect(
      lowerGap.$1,
      greaterThan(190),
      reason: 'gap exposes same horizontal bottom gradient',
    );
    expect(lowerGap.$3, inInclusiveRange(25, 70));
    dots.dispose();
  });

  test('single-layer background shorthand decomposes to native image, repeat, position, size and box clipping', () async {
    const String base = 'OEBPS/Styles/book.css';
    final CssDecl a = CssSheet.parseInline(
      'background:#ffff00 url("../Images/pat.png") no-repeat right 5px bottom / 30px 30px padding-box',
      basePath: base,
    );
    expect(a.bgArgb, 0xFFFFFF00);
    expect(a.backgroundImagePath, 'OEBPS/Images/pat.png');
    expect(a.backgroundRepeat, 'no-repeat');
    expect(a.backgroundPosition, 'right 5px bottom');
    expect(a.backgroundSize, '30px 30px');
    expect(a.backgroundOrigin, 'padding-box');
    expect(a.backgroundClip, 'padding-box');
    final CssDecl b = CssSheet.parseInline(
      'background:center/cover no-repeat url("../Images/pat.png")',
      basePath: base,
    );
    expect(b.backgroundRepeat, 'no-repeat');
    expect(b.backgroundPosition, 'center center');
    expect(b.backgroundSize, 'cover');
    expect(b.backgroundImagePath, 'OEBPS/Images/pat.png');
    expect(b.backgroundOrigin, 'padding-box');
    expect(
      b.backgroundClip,
      'border-box',
      reason: 'CSS initial clip is border-box when shorthand omits boxes',
    );
    final CssDecl g = CssSheet.parseInline(
      'background:linear-gradient(90deg,#ff0000,#0000ff) content-box',
    );
    expect(g.backgroundImagePath, startsWith('linear-gradient(90.0000|'));
    expect(g.backgroundOrigin, 'content-box');
    expect(g.backgroundClip, 'content-box');
    final CssDecl none = CssSheet.parseInline('background:none');
    expect(none.backgroundImagePath, 'none');
    expect(none.bgArgb, isNull);
    final CssDecl multi = CssSheet.parseInline(
      'background:url("../Images/a.png"), url("../Images/b.png") #ff0000',
      basePath: base,
    );
    expect(
      multi.backgroundImagePath,
      '\u001fmulti\u001fOEBPS/Images/a.png\u001eOEBPS/Images/b.png',
    );
    expect(multi.backgroundRepeat, 'repeat, repeat');
    expect(multi.bgArgb, 0xFFFF0000);
    final CssDecl fallback = CssSheet.parseInline(
      'background:url("../Images/a.png"), url("https://example.com/b.png") #ff0000',
      basePath: base,
    );
    expect(
      fallback.backgroundImagePath,
      isNull,
      reason: 'invalid multi-layer shorthand is not partially applied',
    );
    expect(
      fallback.bgArgb,
      0xFFFF0000,
      reason: 'legacy safe color extraction remains for invalid shorthand',
    );

    final ui.Image img = await _redBlueImage();
    final ChapterContent content = parseChapterHtml(
      '<html><head><style>.s{width:100px;height:60px;border:10px solid transparent;background:#ffff00 url("../Images/pat.png") no-repeat right 5px bottom / 30px 30px padding-box}</style></head><body><div class="s"></div></body></html>',
      basePath: 'OEBPS/Text/shorthand.xhtml',
      resolveHref: resolveHref,
    );
    final ChapterLayout l = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: const EbookTypo(bodySize: 16),
      colors: _colors,
      imageLoader: (String p) async => img,
    );
    final LaidOutPage page = l.pages.single;
    final CellBackgroundItem it = page.items
        .whereType<CellBackgroundItem>()
        .single;
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(rec);
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 600, 850),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
    paintLaidOutPage(canvas, page, colors: _colors);
    final ui.Image im = await rec.endRecording().toImage(600, 850);
    final ByteData raw = (await im.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    im.dispose();
    final Uint8List bytes = raw.buffer.asUint8List(
      raw.offsetInBytes,
      raw.lengthInBytes,
    );
    (int, int, int) at(double dx, double dy) {
      final int x = (page.contentOrigin.dx + it.x + dx).round();
      final int y = (page.contentOrigin.dy + it.y + dy).round();
      final int i = (y * 600 + x) * 4;
      return (bytes[i], bytes[i + 1], bytes[i + 2]);
    }

    expect(
      at(3, 30),
      (255, 255, 255),
      reason: 'padding-box clip excludes transparent border even for shorthand',
    );
    expect(at(12, 20), (
      255,
      255,
      0,
    ), reason: 'shorthand color fills padding area outside positioned tile');
    expect(
      at(58, 35).$1,
      greaterThan(200),
      reason: 'positioned sized tile red left at x56.25pt',
    );
    expect(at(58, 35).$3, lessThan(80));
    expect(
      at(76, 35).$3,
      greaterThan(180),
      reason: 'tile blue right near x78.75pt',
    );
    expect(at(76, 35).$1, lessThan(90));

    // Multi-layer shorthand: top sized image tile over bottom linear gradient.
    final ChapterContent multiContent = parseChapterHtml(
      '<html><head><style>.m{width:100px;height:60px;background:url("../Images/pat.png") no-repeat left top / 20px 20px, linear-gradient(90deg,#00ff00,#00ffff) #ffff00}</style></head><body><div class="m"></div></body></html>',
      basePath: 'OEBPS/Text/multishort.xhtml',
      resolveHref: resolveHref,
    );
    final ChapterLayout ml = await layoutChapter(
      content: multiContent,
      paper: PageSize.ebook,
      typo: const EbookTypo(bodySize: 16),
      colors: _colors,
      imageLoader: (String p) async => img,
    );
    final LaidOutPage mp = ml.pages.single;
    final CellBackgroundItem mit = mp.items
        .whereType<CellBackgroundItem>()
        .single;
    expect(mit.argb, 0xFFFFFF00);
    expect(mit.backgroundLayers, hasLength(2));
    expect(mit.backgroundLayers![0].repeat, 'no-repeat');
    expect(mit.backgroundLayers![0].size, '20px 20px');
    expect(
      mit.backgroundLayers![1].gradient,
      startsWith('linear-gradient(90.0000|'),
    );
    final ui.PictureRecorder mrec = ui.PictureRecorder();
    final ui.Canvas mcanvas = ui.Canvas(mrec);
    mcanvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 600, 850),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
    paintLaidOutPage(mcanvas, mp, colors: _colors);
    final ui.Image mim = await mrec.endRecording().toImage(600, 850);
    final ByteData mraw = (await mim.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    mim.dispose();
    final Uint8List mb = mraw.buffer.asUint8List(
      mraw.offsetInBytes,
      mraw.lengthInBytes,
    );
    (int, int, int) mat(double dx, double dy) {
      final int x = (mp.contentOrigin.dx + mit.x + dx).round();
      final int y = (mp.contentOrigin.dy + mit.y + dy).round();
      final int i = (y * 600 + x) * 4;
      return (mb[i], mb[i + 1], mb[i + 2]);
    }

    expect(mat(2, 2), (255, 0, 0), reason: 'multi-shorthand top tile red half');
    expect(mat(12, 2), (
      0,
      0,
      255,
    ), reason: 'multi-shorthand top tile blue half');
    final (int, int, int) gambit = mat(30, 10);
    expect(gambit.$1, lessThan(20));
    expect(gambit.$2, greaterThan(240));
    expect(
      gambit.$3,
      inInclusiveRange(78, 132),
      reason: 'outside top tile bottom gradient green to cyan at t=.4: $gambit',
    );
    final (int, int, int) far = mat(70, 10);
    expect(far.$1, lessThan(20));
    expect(
      far.$3,
      greaterThan(210),
      reason: 'bottom gradient approaches cyan at t=.933: $far',
    );
    img.dispose();
  });
}
