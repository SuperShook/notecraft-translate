// A decorated note container owns ONE box whether it wraps one paragraph or
// several. Regression for guide div.tip: the one-paragraph note previously
// dropped its red left rule because parent border styling was ignored when the
// child paragraph already carried its own margin box.
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('single- and multi-paragraph guide tip boxes both paint pink fill, padding and red left rule', () async {
    final FontLoader noto = FontLoader('NotoSansSC')
      ..addFont(rootBundle.load('assets/fonts/NotoSansSC-VF.ttf'));
    await noto.load();
    final ChapterContent c = parseChapterHtml(
      '<html><head><style>div.tip{margin:1em 0;padding:.45em .45em .45em 1em;border-left:4px solid #ef475d;background-color:#fdecee}'
      'div.tip p{margin:0;font-size:.9em}div.tip p+p{margin-top:.35em}</style></head><body>'
      '<p>前文说明。</p>'
      '<div class="tip"><p class="tiptext">只有一个段落的提示框也必须显示左侧红色竖线，底色和文字不能丢失。</p></div>'
      '<p>中间正文。</p>'
      '<div class="tip"><p class="tiptext">有两个段落的提示框第一段同样显示左边框和底色。</p><p class="tiptext">第二段也放在同一个容器盒里，不能拆成两个独立框。</p></div>'
      '</body></html>',
      basePath: 'OEBPS/Text/tips.xhtml',
      resolveHref: resolveHref,
    );
    final ChapterLayout l = await layoutChapter(
      content: c,
      paper: PageSize.ebook,
      typo: const EbookTypo(
        bodySize: 16,
        fontFamily: 'NotoSansSC',
        fontFamilyFallback: <String>['NotoSansSC'],
      ),
      colors: _colors,
      imageLoader: (String p) async => null,
    );
    final LaidOutPage page = l.pages.single;
    final List<ContainerBackdropItem> tips = page.backdrops
        .where((ContainerBackdropItem b) => b.argb == 0xFFFDECEE)
        .toList();
    expect(
      tips,
      hasLength(2),
      reason:
          'both one-paragraph and two-paragraph tips are structural containers',
    );
    for (final ContainerBackdropItem b in tips) {
      expect(b.startsBox, isTrue);
      expect(b.endsBox, isTrue);
      expect(b.box?.borderLeft?.width, '4px');
      expect(b.box?.borderLeft?.colorArgb, 0xFFEF475D);
      expect(b.box?.paddingLeft, isNotNull);
    }
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(rec);
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 595, 842),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
    paintLaidOutPage(canvas, page, colors: _colors);
    final ui.Image img = await rec.endRecording().toImage(595, 842);
    final ByteData rgba = (await img.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    img.dispose();
    final int ox = page.contentOrigin.dx.round(),
        oy = page.contentOrigin.dy.round();
    (int, int, int) rgb(int x, int y) {
      final int i = (y * 595 + x) * 4;
      return (rgba.getUint8(i), rgba.getUint8(i + 1), rgba.getUint8(i + 2));
    }

    for (final ContainerBackdropItem b in tips) {
      final int L = ox + b.x.round(),
          T = oy + b.y.round(),
          B = T + b.height.round();
      int rule = 0, pink = 0;
      for (int y = T + 4; y < B - 4; y++) {
        for (int x = L; x < L + 8; x++) {
          final (int r, int g, int bl) = rgb(x, y);
          if (r > 200 && g < 140 && bl < 140) rule++;
          if (r > 230 && g > 210 && g < 250 && bl > 210 && bl < 250) pink++;
        }
      }
      // Old one-paragraph path painted a pale fill on TextItem but not the
      // parent's red rule; both heights must now expose the border pixels.
      expect(
        rule,
        greaterThan((B - T - 8) * 2),
        reason: 'tip at y=$T has a continuous red left rule',
      );
      expect(
        pink,
        greaterThan((B - T - 8) * 2),
        reason: 'tip at y=$T has pale pink interior fill',
      );
    }
  });
}
