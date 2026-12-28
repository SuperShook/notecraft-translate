// Native paint regressions for list markers. The marker is decoration outside
// the selectable runs, but it must remain one line with its punctuation on the
// first text baseline under the reader's real fonts, and use the surrounding
// author ink color (critical for numbered dark code listings).
import 'dart:io';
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

Future<void> _loadSystemFont(String family, String path) async {
  final Uint8List bytes = File(path).readAsBytesSync();
  final FontLoader l = FontLoader(family)
    ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  await l.load();
}

Future<ByteData> _raster(LaidOutPage page) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(rec);
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, 595, 842),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  paintLaidOutPage(canvas, page, colors: _colors);
  final ui.Image img = await rec.endRecording().toImage(595, 842);
  final ByteData data = (await img.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  ))!;
  img.dispose();
  return data;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('ordered list markers stay on one baseline with complete punctuation under KaiTi/Arial', () async {
    const String kai = 'C:/Windows/Fonts/simkai.ttf';
    const String arial = 'C:/Windows/Fonts/arial.ttf';
    if (!File(kai).existsSync() || !File(arial).existsSync()) return;
    await _loadSystemFont('KaiTi', kai);
    await _loadSystemFont('Arial', arial);
    final FontLoader noto = FontLoader('NotoSansSC')
      ..addFont(rootBundle.load('assets/fonts/NotoSansSC-VF.ttf'));
    await noto.load();
    final ChapterContent c = parseChapterHtml(
      '<html><head><style>p{margin-bottom:.65em;line-height:1.35em}ol,ul{margin:.5em 0}ol,ul li{margin:.35em 0;font-family:"宋体";line-height:1.45em}</style></head><body>'
      '<p>主要部分是：</p><ol>'
      '<li>开始标签包括元素名称并包裹在尖括号中这表示元素开始或生效。</li>'
      '<li>结束标签在名称前包含正斜杠这表示元素结束的位置。</li>'
      '<li>内容即元素包含的文字。</li><li>元素由开始标签内容结束标签组成。</li>'
      '</ol></body></html>',
      basePath: 'OEBPS/Text/list.xhtml',
      resolveHref: resolveHref,
    );
    final ChapterLayout l = await layoutChapter(
      content: c,
      paper: PageSize.ebook,
      typo: const EbookTypo(
        bodySize: 16,
        fontFamily: 'KaiTi',
        fontFamilyFallback: <String>['NotoSansSC'],
        latinFontFamily: 'Arial',
        digitFontFamily: 'KaiTi',
      ),
      colors: _colors,
      imageLoader: (String p) async => null,
    );
    final List<TextItem> items = l.pages.single.items
        .whereType<TextItem>()
        .toList();
    final List<TextItem> markers = items
        .where((TextItem t) => t.marker != null)
        .toList();
    expect(markers.map((TextItem t) => t.marker).toList(), <String>[
      '1.',
      '2.',
      '3.',
      '4.',
    ]);
    final ByteData rgba = await _raster(l.pages.single);
    final int ox = l.pages.single.contentOrigin.dx.round();
    final int oy = l.pages.single.contentOrigin.dy.round();
    int pixel(int x, int y) => rgba.getUint8((y * 595 + x) * 4);
    for (int i = 0; i < markers.length; i++) {
      final TextItem it = markers[i];
      const double lineH = 16 * 1.45;
      final int gutterL = ox + 1;
      final int gutterR = (ox + it.x).ceil() - 1;
      int minY = 9999, maxY = -1, maxX = -1;
      // Only the current item's first-line band. Extending farther would also
      // capture the next item's marker, which is not this marker's ink.
      for (
        int y = oy + it.y.floor() - 8;
        y <= oy + it.y.floor() + lineH.ceil() + 1;
        y++
      ) {
        for (int x = gutterL; x <= gutterR; x++) {
          if (pixel(x, y) < 185) {
            if (y < minY) minY = y;
            if (y > maxY) maxY = y;
            if (x > maxX) maxX = x;
          }
        }
      }
      expect(
        maxY,
        greaterThanOrEqualTo(minY),
        reason: 'marker ${it.marker} must actually be painted',
      );
      // Old wrapping put "1" above the body and "." into the following line,
      // so the gutter had ink below the first line box. A one-line baseline
      // marker has all of its ink inside the first line (allow 1px AA bleed).
      expect(
        minY,
        greaterThanOrEqualTo(oy + it.y.floor() - 1),
        reason: 'marker ${it.marker} must not float above its first body line',
      );
      expect(
        maxY,
        lessThanOrEqualTo(oy + it.y.floor() + lineH.ceil() + 1),
        reason:
            'marker ${it.marker} punctuation must stay on the same first line',
      );
      // Its right side is separated from the selectable body by the optical gap.
      expect(
        maxX,
        lessThanOrEqualTo((ox + it.x).floor() - 2),
        reason: 'marker ${it.marker} must not collide with the body text',
      );
      // Body text is untouched and remains in the selection/content stream.
      expect(it.text, startsWith(<String>['开始标签', '结束标签', '内容即', '元素由'][i]));
      expect(it.text.contains(it.marker!), isFalse);
    }
  });

  test('dark numbered code listings paint readable light markers matching first-line author ink', () async {
    final FontLoader noto = FontLoader('NotoSansSC')
      ..addFont(rootBundle.load('assets/fonts/NotoSansSC-VF.ttf'));
    await noto.load();
    final ChapterContent c = parseChapterHtml(
      '<html><head><style>.code{background-color:#272822} ol.code-content li{margin:0;padding:.15em 0 .15em .5em;font-size:.75em;line-height:1.15em;color:#f8f8f2;border-left:1px solid #777}</style></head><body>'
      '<div class="code"><ol class="code-content">'
      '<li>line one of code</li><li>line two of code</li><li>line three of code</li>'
      '<li>line four</li><li>line five</li><li>line six</li><li>line seven</li>'
      '<li>line eight</li><li>line nine</li><li>line ten of code</li><li>line eleven</li><li>line twelve</li>'
      '</ol></div></body></html>',
      basePath: 'OEBPS/Text/code.xhtml',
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
    final List<TextItem> markers = l.pages.single.items
        .whereType<TextItem>()
        .where((TextItem t) => t.marker != null)
        .toList();
    expect(markers.map((TextItem t) => t.marker).toList(), <String>[
      '1.',
      '2.',
      '3.',
      '4.',
      '5.',
      '6.',
      '7.',
      '8.',
      '9.',
      '10.',
      '11.',
      '12.',
    ]);
    final ByteData rgba = await _raster(l.pages.single);
    final int ox = l.pages.single.contentOrigin.dx.round();
    final int oy = l.pages.single.contentOrigin.dy.round();
    int red(int x, int y) => rgba.getUint8((y * 595 + x) * 4);
    for (final TextItem it in markers) {
      int brightest = 0;
      for (int y = oy + it.y.floor(); y <= oy + it.y.floor() + 16; y++) {
        for (int x = ox; x < ox + it.x.floor() - 1; x++) {
          final int v = red(x, y);
          if (v > brightest) brightest = v;
        }
      }
      // Author ink is #f8f8f2 over #272822. Old code forced theme text black,
      // whose brightest anti-aliased pixel stayed far below this threshold.
      expect(
        brightest,
        greaterThan(180),
        reason: 'code marker ${it.marker} must be legible on dark background',
      );
    }
  });
}
