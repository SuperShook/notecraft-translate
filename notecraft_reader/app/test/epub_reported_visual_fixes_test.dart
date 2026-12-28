import 'dart:typed_data';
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
  rule: ui.Color(0xFF000000),
  quoteBar: ui.Color(0xFF999999),
);
const EbookTypo _typo = EbookTypo(
  bodySize: 16,
  fontFamily: 'Noto Sans',
  fontFamilyFallback: <String>[],
);

Future<ui.Image> _solid(ui.Color color, int w, int h) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  ui.Canvas(rec).drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = color,
  );
  return rec.endRecording().toImage(w, h);
}

Future<Uint8List> _render(
  LaidOutPage page,
  Map<String, ui.Image> images,
) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas c = ui.Canvas(rec);
  c.drawRect(
    ui.Rect.fromLTWH(0, 0, page.size.width, page.size.height),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  paintLaidOutPage(
    c,
    page,
    colors: _colors,
    resolveImage: (String p) => images[p],
  );
  final ui.Image im = await rec.endRecording().toImage(
    page.size.width.ceil(),
    page.size.height.ceil(),
  );
  final ByteData raw = (await im.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  ))!;
  im.dispose();
  return raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
}

void main() {
  test('stylesheet inline image width:6em uses paragraph font size, centers, and stays below title', () async {
    final ChapterContent content = parseChapterHtml(
      '<html><head><style>.thank{margin-top:20%;font-size:1.5em;text-align:center;color:#e78266}.flower{width:6em}</style></head><body><p class="thank">致谢<br/><img class="flower" src="../Images/flower.png" alt="flower"/></p></body></html>',
      basePath: 'OEBPS/Text/Acknowledgments.xhtml',
      resolveHref: resolveHref,
    );
    expect(content.blocks, hasLength(1));
    expect(content.blocks.single.runs.last.imageWidthSpec, '6em');
    final ui.Image red = await _solid(const ui.Color(0xFFFF0000), 180, 35);
    final ChapterLayout layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: _typo,
      colors: _colors,
      imageLoader: (String p) async => red,
    );
    final LaidOutPage page = layout.pages.single;
    final TextItem item = page.items.whereType<TextItem>().single;
    expect(item.text, '致谢\n\uFFFC');
    expect(item.painter.computeLineMetrics(), hasLength(2));
    expect(
      item.painter.computeLineMetrics()[1].width,
      closeTo(144, 0.5),
      reason: 'font-size 1.5em of 16pt = 24pt; 6em = 144pt',
    );
    expect(item.imageSlots.single.$2, same(red));
    final Uint8List bytes = await _render(page, const <String, ui.Image>{});
    int minX = 1 << 30, maxX = -1, minY = 1 << 30, maxY = -1;
    for (int y = 0; y < page.size.height.ceil(); y++) {
      for (int x = 0; x < page.size.width.ceil(); x++) {
        final int i = (y * page.size.width.ceil() + x) * 4;
        if (bytes[i] > 245 && bytes[i + 1] < 20 && bytes[i + 2] < 20) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }
    expect(maxX, greaterThan(minX));
    final double centerX =
        page.contentOrigin.dx + item.x + item.painter.width / 2;
    expect(
      (minX + maxX) / 2,
      closeTo(centerX, 1.5),
      reason: 'image centered within the centered paragraph line',
    );
    expect(maxX - minX + 1, inInclusiveRange(139, 145));
    expect(
      minY,
      greaterThan((page.contentOrigin.dy + item.y + 30).floor()),
      reason: 'image line starts after title line, not overlapping it',
    );
    red.dispose();
  });

  test('table with inline logo images stays a real grid and paints logos inside cells', () async {
    final ChapterContent content = parseChapterHtml(
      '<html><head><style>.t{width:100%;border-collapse:collapse;font-size:14px}.t th,.t td{padding:4px;border-bottom:1px solid #000}.t th{background:#f3f3f3}</style></head><body><table class="t"><thead><tr><th>名称</th><th>logo</th><th>格式</th></tr></thead><tbody><tr><td>多看</td><td><img style="width:2.5em" alt="logo" src="../Images/logo.png"/></td><td>TXT/ePub/PDF</td></tr></tbody></table></body></html>',
      basePath: 'OEBPS/Text/table.xhtml',
      resolveHref: resolveHref,
    );
    expect(content.warnings, isEmpty);
    final List<Block> tables = content.blocks
        .where((b) => b.kind == BlockKind.table)
        .toList();
    expect(tables, hasLength(1));
    expect(tables.single.table!.columnCount, 3);
    final ui.Image green = await _solid(const ui.Color(0xFF00FF00), 64, 64);
    final ChapterLayout layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: _typo,
      colors: _colors,
      imageLoader: (String p) async => p.endsWith('logo.png') ? green : null,
    );
    final LaidOutPage page = layout.pages.single;
    final TableItem table = page.items.whereType<TableItem>().single;
    expect(table.table.columnCount, 3);
    expect(table.shrink, lessThan(0.9), reason: 'fixture must exercise the wide-paper shrink pass that scales inline table images');
    final List<TextItem> cells = page.items
        .whereType<TextItem>()
        .where((t) => t.isTableCell)
        .toList();
    final TextItem logoCell = cells.singleWhere(
      (t) => t.cellCol == 1 && t.cellRow == 1,
    );
    expect(logoCell.imageSlots.single.$2, same(green));
    final Uint8List bytes = await _render(page, <String, ui.Image>{
      'OEBPS/Images/logo.png': green,
    });
    int greenPixels = 0;
    int greenMinX = 1 << 30,
        greenMaxX = -1,
        greenMinY = 1 << 30,
        greenMaxY = -1;
    final int width = page.size.width.ceil();
    for (int i = 0; i + 2 < bytes.length; i += 4) {
      if (bytes[i] < 20 && bytes[i + 1] > 220 && bytes[i + 2] < 40) {
        greenPixels++;
        final int pixel = i ~/ 4;
        final int px = pixel % width;
        final int py = pixel ~/ width;
        if (px < greenMinX) greenMinX = px;
        if (px > greenMaxX) greenMaxX = px;
        if (py < greenMinY) greenMinY = py;
        if (py > greenMaxY) greenMaxY = py;
      }
    }
    expect(
      greenPixels,
      greaterThan(100),
      reason: 'native RGBA must contain the painted logo pixels',
    );
    expect(
      greenMinY,
      greaterThanOrEqualTo((page.contentOrigin.dy + logoCell.y).floor() - 1),
      reason: 'scaled logo must not spill above its own table row',
    );
    expect(
      greenMaxY,
      lessThanOrEqualTo(
        (page.contentOrigin.dy + logoCell.y + logoCell.height).ceil() + 1,
      ),
      reason: 'scaled logo must not spill below its own table row',
    );
    expect(greenMaxX - greenMinX + 1, lessThan(logoCell.availW + 2));
    green.dispose();
  });

  test('flow group honors authored px/percent widths and auto margins; nested translucent panel centers', () async {
    final ChapterContent content = parseChapterHtml(
      '<html><head><style>.outer{width:300px;margin:1em auto;padding:4em 0;background-image:url("../Images/bg.png");background-repeat:no-repeat;background-size:100% 100%}.inner{width:80%;margin:0 auto;padding:.5em .25em;background-color:rgba(0,0,0,.5)}.inner p{margin:0;text-align:center;color:#fff}</style></head><body><div class="outer"><div class="inner"><p>【出征】</p><p>秦时明月汉时关，万里长征人未还。</p><p>但使龙城飞将在，不教胡马度阴山。</p></div></div></body></html>',
      basePath: 'OEBPS/Text/opacity.xhtml',
      resolveHref: resolveHref,
    );
    final ui.Image redBlue = await _cardImage();
    final ChapterLayout layout = await layoutChapter(
      content: content,
      paper: PageSize.ebook,
      typo: _typo,
      colors: _colors,
      imageLoader: (String p) async => redBlue,
    );
    final LaidOutPage page = layout.pages.first;
    final ContainerBackdropItem outer = page.backdrops.singleWhere(
      (b) => b.backgroundImage != null,
    );
    final ContainerBackdropItem inner = page.backdrops.singleWhere(
      (b) => b.argb == 0x80000000,
    );
    final double contentW = page.size.width - page.contentOrigin.dx * 2;
    expect(outer.width, closeTo(225, 0.1), reason: '300 CSS px = 225pt');
    expect(
      outer.x,
      closeTo((contentW - 225) / 2, 0.1),
      reason: 'margin-left/right:auto center outer box',
    );
    expect(
      inner.width,
      closeTo(188, 0.1),
      reason: '80% of outer content width 225pt = 180pt + .25em*2 horizontal padding',
    );
    expect(
      inner.x,
      closeTo(outer.x + (225 - 188) / 2, 0.1),
      reason: 'inner auto margins center it within outer box',
    );
    expect(inner.x, greaterThan(outer.x));
    expect(inner.y, greaterThan(outer.y));
    expect(
      inner.y + inner.height,
      lessThanOrEqualTo(outer.y + outer.height + 0.1),
    );
    final String text = page.items
        .whereType<TextItem>()
        .map((t) => t.text)
        .join();
    expect(text, contains('【出征】'));
    expect(text, contains('不教胡马度阴山'));
    final Uint8List bytes = await _render(page, <String, ui.Image>{
      'OEBPS/Images/bg.png': redBlue,
    });
    int white(int x, int y) {
      final int i = (y * page.size.width.ceil() + x) * 4;
      return (bytes[i] + bytes[i + 1] + bytes[i + 2]);
    }

    final int leftMargin = (page.contentOrigin.dx + outer.x - 8).round();
    final int topOuter = (page.contentOrigin.dy + outer.y + 2).round();
    expect(
      white(leftMargin, topOuter),
      greaterThan(740),
      reason: 'outside authored 225pt box remains paper white',
    );
    redBlue.dispose();
  });
}

Future<ui.Image> _cardImage() async {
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
