import 'dart:math' as math;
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
const String _css = '''
@keyframes mymove { from {transform:rotateZ(360deg);} to {transform:rotateZ(0deg);} }
.animation { animation-name:mymove; animation-duration:5s; animation-timing-function:linear; animation-iteration-count:infinite; }
#one { width:200px; height:200px; background-color:#000; border-radius:50%; box-shadow:0 0 70px #e1e1e1; margin:1.5em auto; }
#two { background-color:#fff; width:200px; height:100px; border-top-left-radius:100px; border-top-right-radius:100px; }
#three { background-color:#fff; width:100px; height:100px; border-radius:50%; margin-top:-50px; position:relative; }
#four { background-color:#000; width:100px; height:100px; border-radius:50%; margin-top:-100px; margin-left:100px; position:relative; }
#five { background-color:#000; width:20px; height:20px; border-radius:50%; position:absolute; top:40px; left:40px; }
#six { background-color:#fff; width:20px; height:20px; border-radius:50%; position:absolute; top:40px; left:40px; }
''';
const String _markup =
    '''<div class="animation" id="one"><div id="two">&#160;</div><div id="three"><div id="five">&#160;</div></div><div id="four"><div id="six">&#160;</div></div></div>''';

void main() {
  test('textless nested rotating shapes become one atomic native geometry scene with ordered circles', () async {
    final List<Block> scenes0 = parseChapterHtml(
      '<html><head><style>$_css</style></head><body>$_markup</body></html>',
      basePath: 'OEBPS/Text/c.xhtml',
      resolveHref: resolveHref,
    ).blocks;
    expect(scenes0.single.kind, BlockKind.geometryScene);
    final ChapterContent c = parseChapterHtml(
      '<html><head><style>$_css</style></head><body><p>前文</p>$_markup<p>后文</p></body></html>',
      basePath: 'OEBPS/Text/Chapter3-4-1.xhtml',
      resolveHref: resolveHref,
    );
    final List<Block> scenes = c.blocks
        .where((b) => b.kind == BlockKind.geometryScene)
        .toList();
    expect(scenes, hasLength(1));
    expect(scenes.single.geometryScene!.timeline.fromDegrees, 360);
    expect(scenes.single.geometryScene!.durationSeconds, 5);
    expect(
      c.blocks.where((b) => b.kind == BlockKind.backgroundBox),
      isEmpty,
      reason: 'children must not be emitted as unrelated flow boxes',
    );
    expect(
      c.blocks.map((b) => b.plainText).join('\n').replaceAll(RegExp(r'\s'), ''),
      contains('前文'),
    );
    expect(
      c.blocks
          .where(
            (b) => b.plainText.contains('前文') || b.plainText.contains('后文'),
          )
          .length,
      2,
    );

    const EbookTypo typo = EbookTypo(
      bodySize: 16,
      fontFamily: 'Noto Sans',
      fontFamilyFallback: <String>[],
      lineHeight: 1.4,
      paragraphGap: 0.5,
    );
    final ChapterLayout layout = await layoutChapter(
      content: c,
      paper: PageSize.ebook,
      typo: typo,
      colors: _colors,
      imageLoader: (String p) async => null,
    );
    final List<CellBackgroundItem> cells = layout.pages
        .expand((p) => p.items)
        .whereType<CellBackgroundItem>()
        .toList();
    expect(cells, hasLength(6));
    final first = cells.first;
    expect(first.width, 150);
    expect(first.height, 150);
    expect(first.argb, 0xFF000000);
    expect(first.radiusTopLeftX, 75);
    expect(cells[1].width, 150);
    expect(cells[1].height, 75);
    expect(cells[1].radiusTopLeftX, 75);
    expect(cells[1].radiusBottomLeftX, 0);
    expect(cells[2].x, closeTo(first.x, 0.01));
    expect(cells[2].y, closeTo(first.y + 37.5, 0.01));
    expect(cells[2].argb, 0xFFFFFFFF);
    expect(cells[2].radiusTopLeftX, 37.5);
    // Pre-order paint list: #one, #two, #three, its absolute dot #five,
    // then #four and its absolute dot #six.
    expect(cells[3].x, closeTo(first.x + 30, 0.01));
    expect(cells[3].y, closeTo(first.y + 67.5, 0.01));
    expect(cells[3].width, 15);
    expect(cells[3].argb, 0xFF000000);
    expect(cells[4].x, closeTo(first.x + 75, 0.01));
    expect(cells[4].y, closeTo(first.y + 37.5, 0.01));
    expect(cells[4].argb, 0xFF000000);
    expect(cells[5].x, closeTo(first.x + 105, 0.01));
    expect(cells[5].y, closeTo(first.y + 67.5, 0.01));
    expect(cells[5].argb, 0xFFFFFFFF);
    expect(
      layout.pages
          .expand((p) => p.items)
          .whereType<TextItem>()
          .map((t) => t.text)
          .join(),
      contains('前文'),
    );
    expect(
      layout.pages
          .expand((p) => p.items)
          .whereType<TextItem>()
          .map((t) => t.text)
          .join(),
      contains('后文'),
    );

    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(rec);
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 595, 842),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
    for (final LaidOutPage p in layout.pages) {
      paintLaidOutPage(canvas, p, colors: _colors);
    }
    final ui.Image im = await rec.endRecording().toImage(595, 842);
    final ByteData raw = (await im.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    im.dispose();
    final Uint8List px = raw.buffer.asUint8List(
      raw.offsetInBytes,
      raw.lengthInBytes,
    );
    (int, int, int) at(double dx, double dy) {
      final int x = (layout.pages.first.contentOrigin.dx + dx).round();
      final int y = (layout.pages.first.contentOrigin.dy + dy).round();
      final int i = (y * 595 + x) * 4;
      return (px[i], px[i + 1], px[i + 2]);
    }

    bool dark((int, int, int) c) => c.$1 < 40 && c.$2 < 40 && c.$3 < 40;
    bool light((int, int, int) c) => c.$1 > 230 && c.$2 > 230 && c.$3 > 230;
    expect(
      light(at(first.x + 75, first.y + 15)),
      isTrue,
      reason: 'top of outer circle is the white semicircle',
    );
    expect(
      dark(at(first.x + 75, first.y + 140)),
      isTrue,
      reason: 'bottom of outer circle stays black',
    );
    expect(
      dark(at(first.x + 37.5, first.y + 75)),
      isTrue,
      reason: 'black eye sits in the left white fish head',
    );
    expect(
      light(at(first.x + 37.5, first.y + 50)),
      isTrue,
      reason: 'around left eye is white lower circle',
    );
    expect(
      light(at(first.x + 112.5, first.y + 75)),
      isTrue,
      reason: 'white eye sits in the right black fish head',
    );
    expect(
      dark(at(first.x + 112.5, first.y + 100)),
      isTrue,
      reason: 'around right eye is black lower circle',
    );

    final NativeSceneMotion motion = NativeSceneMotion(
      sceneId: first.sceneId!,
      centerX: first.sceneCenterX,
      centerY: first.sceneCenterY,
      fromDegrees: 360,
      toDegrees: 0,
      durationMs: 5000,
      layers: cells,
    );
    expect(nativeSceneAngleDegrees(motion, 0), 360);
    expect(nativeSceneAngleDegrees(motion, 1250), 270);
    expect(nativeSceneAngleDegrees(motion, 2500), 180);
    expect(
      nativeSceneAngleDegrees(motion, 5000),
      closeTo(360, 0.001),
    );
    final double rad = nativeSceneAngleDegrees(motion, 1250) * math.pi / 180;
    final ui.PictureRecorder rrec = ui.PictureRecorder();
    final ui.Canvas rc = ui.Canvas(rrec);
    rc.drawRect(
      const ui.Rect.fromLTWH(0, 0, 595, 842),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
    paintLaidOutPage(
      rc,
      layout.pages.first,
      colors: _colors,
      sceneAngles: <int, double>{first.sceneId!: rad},
    );
    final ui.Image rim = await rrec.endRecording().toImage(595, 842);
    final ByteData rraw = (await rim.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    rim.dispose();
    final Uint8List rp = rraw.buffer.asUint8List(
      rraw.offsetInBytes,
      rraw.lengthInBytes,
    );
    (int, int, int) rat(double dx, double dy) {
      final int x = (layout.pages.first.contentOrigin.dx + dx).round();
      final int y = (layout.pages.first.contentOrigin.dy + dy).round();
      final int i = (y * 595 + x) * 4;
      return (rp[i], rp[i + 1], rp[i + 2]);
    }

    // 270° clockwise == 90° counter-clockwise: the left white fish head with
    // its black eye rotates to the bottom; the right black head rotates to top.
    expect(
      light(rat(first.x + 75, first.y + 100)),
      isTrue,
      reason: 'rotated white fish-head body below center',
    );
    expect(
      dark(rat(first.x + 75, first.y + 112.5)),
      isTrue,
      reason: 'black eye moved to bottom',
    );
    expect(
      dark(rat(first.x + 75, first.y + 25)),
      isTrue,
      reason: 'rotated black fish-head body above center',
    );
    expect(
      light(rat(first.x + 75, first.y + 37.5)),
      isTrue,
      reason: 'white eye moved to top',
    );
  });
}
