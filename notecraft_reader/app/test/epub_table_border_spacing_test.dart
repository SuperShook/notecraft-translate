// t29: explicit non-zero CSS border-spacing under the separated-borders model.
// Parser/lengths, default-zero invariance, outer+interior gaps, colspan/rowspan,
// real pixels/paper gaps, body scaling & table bounds, 3D coexistence.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_block_border.dart';
import 'package:notecraft/legacy/epub_engine/epub_css.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/legacy/epub_engine/epub_table.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

ChapterContent _parse(String body, String css) => parseChapterHtml(
      '<html><head><style>$css</style></head><body>$body</body></html>',
      basePath: 'OEBPS/spacing.xhtml',
      resolveHref: resolveHref,
      skipSelfClosingSanitize: true,
    );

TableData _table(String body, String css) =>
    _parse(body, css).blocks.firstWhere((Block b) => b.table != null).table!;

typedef _Result = ({LaidOutPage page, ui.Rect bounds});

_Result _layout(
  TableData table, {
  double contentW = kTableStandaloneWidth,
}) {
  ui.Rect? bounds;
  final LaidOutPage page = layoutTableStandalone(
    table: table,
    typo: EbookTypo.forLanguage('en'),
    colors: _colors,
    contentW: contentW,
    onTableBounds: (ui.Rect b) => bounds = b,
  );
  return (page: page, bounds: bounds!);
}

List<CellBackgroundItem> _bgs(LaidOutPage p, {bool borders = false}) => p.items
    .whereType<CellBackgroundItem>()
    .where((CellBackgroundItem c) => borders ? c.hasBorder : c.argb != null)
    .toList();

String _sig(LaidOutPage p) {
  final StringBuffer b = StringBuffer();
  for (final PageItem it in p.items) {
    final String extra = switch (it) {
      TextItem t => 'text=${t.text};avail=${t.availW};h=${t.height}',
      CellBackgroundItem c =>
        'w=${c.width};h=${c.height};argb=${c.argb};top=${c.top?.style}',
      RuleItem r => 'w=${r.width};h=${r.height}',
      _ => '',
    };
    b.writeln('${it.runtimeType}:${it.x}:${it.y}:$extra');
  }
  return b.toString();
}

Future<Uint8List> _renderPage(LaidOutPage page) async {
  final double W = page.size.width;
  final double H = page.size.height;
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas c = ui.Canvas(rec);
  c.drawRect(
    ui.Rect.fromLTWH(0, 0, W, H),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  paintLaidOutPage(c, page, colors: _colors);
  final ui.Picture pic = rec.endRecording();
  final ui.Image img = await pic.toImage(W.ceil(), H.ceil());
  final ByteData data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final Uint8List out = Uint8List.fromList(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
  img.dispose();
  pic.dispose();
  return out;
}

ui.Color _at(Uint8List px, int w, int h, double x, double y) {
  final int ix = x.floor().clamp(0, w - 1);
  final int iy = y.floor().clamp(0, h - 1);
  final int o = (iy * w + ix) * 4;
  return ui.Color.fromARGB(px[o + 3], px[o], px[o + 1], px[o + 2]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('resolveTableBorderSpacing: 1/2 values, px/pt/em/rem, explicit separate non-zero only; collapse/zero/invalid -> zero', () {
    TableBorderSpacing r(String? raw, {String? collapse = 'separate', double fontSize = 20}) =>
        resolveTableBorderSpacing(raw: raw, borderCollapse: collapse, fontSize: fontSize);
    expect(r(null).isActive, isFalse);
    expect(r('0').isActive, isFalse);
    expect(r('0px 0px').isActive, isFalse);
    expect(r('16px').horizontal, closeTo(12, 1e-9));
    expect(r('16px').vertical, closeTo(12, 1e-9));
    expect(r('16px 8px').horizontal, closeTo(12, 1e-9));
    expect(r('16px 8px').vertical, closeTo(6, 1e-9));
    expect(r('12pt').horizontal, closeTo(12, 1e-9));
    expect(r('2em').horizontal, closeTo(40, 1e-9));
    expect(r('1rem 2em').horizontal, closeTo(20, 1e-9));
    expect(r('1rem 2em').vertical, closeTo(40, 1e-9));
    expect(r('0px 8px').horizontal, 0);
    expect(r('0px 8px').vertical, closeTo(6, 1e-9));
    expect(r('0px 8px').isActive, isTrue);
    // Collapsed model ignores even a valid non-zero declaration.
    expect(r('16px 8px', collapse: 'collapse').isActive, isFalse);
    expect(r('16px 8px', collapse: ' COLLAPSE ').isActive, isFalse);
    // Null border-collapse means default separate; explicit positive applies.
    expect(r('16px', collapse: null).horizontal, closeTo(12, 1e-9));
    // Invalid raw declarations disable spacing completely (no partial value).
    for (final String bad in <String>['', '  ', '-4px', '16px -1px', '5%', '16px 2%', '2foo', '16', '16px 8px 4px', '1.2.3px', 'calc(4px)']) {
      final TableBorderSpacing s = r(bad);
      expect(s.isActive, isFalse, reason: 'invalid "$bad"');
      expect(s.horizontal, 0);
      expect(s.vertical, 0);
    }
    // CSS parser already refuses negative/percentage declarations; positive forms survive raw.
    expect(CssSheet.parseInline('border-spacing:-4px').borderSpacing, isNull);
    expect(CssSheet.parseInline('border-spacing:5%').borderSpacing, isNull);
    expect(CssSheet.parseInline('border-spacing:4px 8px').borderSpacing, '4px 8px');
  });

  test('default / explicit zero / collapse / invalid declaration keep historical geometry exactly; only separate non-zero changes it', () {
    const String body = '<table><tr><td>A</td><td>B</td></tr><tr><td>C</td><td>D</td></tr></table>';
    String css(String spacing) =>
        'table{border-collapse:separate;$spacing;border:1px solid #333}td{padding:4px;border:1px solid #666;background-color:#00aa00}';
    const String baseCss = 'table{border-collapse:separate;border:1px solid #333}td{padding:4px;border:1px solid #666;background-color:#00aa00}';
    final _Result base = _layout(_table(body, baseCss));
    final _Result zero = _layout(_table(body, css('border-spacing:0')));
    final _Result collapse0 = _layout(_table(body,
        'table{border-collapse:collapse;border-spacing:0;border:1px solid #333}td{padding:4px;border:1px solid #666;background-color:#00aa00}'));
    final _Result collapseNonzero = _layout(_table(body,
        'table{border-collapse:collapse;border-spacing:16px 8px;border:1px solid #333}td{padding:4px;border:1px solid #666;background-color:#00aa00}'));
    // baseline separate has null spacing raw (default 0) vs explicit zero.
    expect(_sig(zero.page), _sig(base.page), reason: 'explicit zero identical to omitted spacing');
    expect(zero.bounds, base.bounds);
    expect(collapseNonzero.bounds, collapse0.bounds, reason: 'collapse ignores non-zero spacing');
    expect(_sig(collapseNonzero.page), _sig(collapse0.page));
    final _Result separateNonzero = _layout(_table(body, css('border-spacing:16px 8px')));
    expect(separateNonzero.bounds, isNot(zero.bounds));
    expect(separateNonzero.bounds.height, greaterThan(zero.bounds.height));
    // Parser-dropped negative/percentage behave as omitted zero geometry.
    final _Result badPct = _layout(_table(body, css('border-spacing:5%')));
    final _Result badNeg = _layout(_table(body, css('border-spacing:-4px')));
    expect(_sig(badPct.page), _sig(zero.page));
    expect(_sig(badNeg.page), _sig(zero.page));
  });

  test('two-value spacing: outer + interior horizontal and vertical gaps, cells fit between paper margins, widths shrink not overflow', () {
    const String body = '<table><tr><td>A</td><td>B</td></tr><tr><td>C</td><td>D</td></tr></table>';
    final TableData spaced = _table(body,
        'table{border-collapse:separate;border-spacing:16px 8px}td{padding:4px;background-color:#00aa00}');
    final TableData zero = _table(body,
        'table{border-collapse:separate;border-spacing:0}td{padding:4px;background-color:#00aa00}');
    final _Result rs = _layout(spaced), rz = _layout(zero);
    const double h = 12, v = 6; // 16px*0.75, 8px*0.75
    // Two capped columns each lose 0.4*3h of cap width while 3 gaps are added:
    // outer width becomes 0.8*(900-3h)+3h = 720+0.6h (still within contentW).
    expect(rs.bounds.width, closeTo(rz.bounds.width + 0.6 * h, 1e-6), reason: 'outer gaps included in table box width');
    expect(rs.bounds.width, lessThanOrEqualTo(kTableStandaloneWidth + 1e-9));
    expect(rs.bounds.height, closeTo(rz.bounds.height + v * 3, 1e-6), reason: 'three vertical gaps (outer top, interior, outer bottom)');
    expect(rs.bounds.left, greaterThan(0), reason: 'narrow spaced table remains centered within 900pt wide paper');
    final List<CellBackgroundItem> cs = _bgs(rs.page), cz = _bgs(rz.page);
    expect(cs, hasLength(4));
    // Emission order row0 col0, row0 col1, row1 col0, row1 col1 (backgrounds).
    final ui.Rect r00 = ui.Rect.fromLTWH(cs[0].x, cs[0].y, cs[0].width, cs[0].height);
    final ui.Rect r01 = ui.Rect.fromLTWH(cs[1].x, cs[1].y, cs[1].width, cs[1].height);
    final ui.Rect r10 = ui.Rect.fromLTWH(cs[2].x, cs[2].y, cs[2].width, cs[2].height);
    final ui.Rect r11 = ui.Rect.fromLTWH(cs[3].x, cs[3].y, cs[3].width, cs[3].height);
    expect(r00.left - rs.bounds.left, closeTo(h, 1e-6), reason: 'outer left spacing');
    expect(rs.bounds.right - r01.right, closeTo(h, 1e-6), reason: 'outer right spacing');
    expect(rs.bounds.right - r11.right, closeTo(h, 1e-6));
    expect(r01.left - r00.right, closeTo(h, 1e-6), reason: 'interior column gap');
    expect(r11.left - r10.right, closeTo(h, 1e-6));
    expect(r10.top - r00.bottom, closeTo(v, 1e-6), reason: 'interior row gap');
    expect(r11.top - r01.bottom, closeTo(v, 1e-6));
    expect(r00.top - rs.bounds.top, closeTo(v, 1e-6), reason: 'outer top spacing');
    expect(rs.bounds.bottom - r11.bottom, closeTo(v, 1e-6), reason: 'outer bottom spacing');
    expect(r00.left, greaterThan(0));
    expect(r01.right, lessThanOrEqualTo(rs.bounds.right - h + 1e-6));
    expect(r10.width, greaterThan(0));
    expect(r11.height, greaterThan(0));
    // Horizontal budget shrinks by 3*h; both columns narrower than zero spacing.
    for (final CellBackgroundItem c in cs) {
      final CellBackgroundItem z = cz[cs.indexOf(c)];
      expect(c.width, lessThan(z.width), reason: 'columns give up horizontal room to 3 gaps');
    }
    // Content sits inside the standalone page extent.
    expect(rs.page.size.width, greaterThanOrEqualTo(rs.bounds.right - 1e-6));
    expect(rs.page.size.height, greaterThanOrEqualTo(rs.bounds.bottom - 1e-6));
  });

  test('one-value spacing applies to both axes; em/rem resolve against supplied body font size; vertical-only active', () {
    const String body = '<table><tr><td>A</td><td>B</td></tr><tr><td>C</td><td>D</td></tr></table>';
    final TableData one = _table(body,
        'table{border-collapse:separate;border-spacing:10px}td{padding:4px;background-color:#00aa00}');
    final TableData zero = _table(body,
        'table{border-collapse:separate;border-spacing:0}td{padding:4px;background-color:#00aa00}');
    final _Result ro = _layout(one), rz = _layout(zero);
    final List<CellBackgroundItem> cs = _bgs(ro.page);
    const double g = 7.5; // 10px*0.75 both axes
    final ui.Rect r00 = ui.Rect.fromLTWH(cs[0].x, cs[0].y, cs[0].width, cs[0].height);
    final ui.Rect r01 = ui.Rect.fromLTWH(cs[1].x, cs[1].y, cs[1].width, cs[1].height);
    expect(r00.left - ro.bounds.left, closeTo(g, 1e-6));
    expect(r01.left - r00.right, closeTo(g, 1e-6));
    expect(r00.top - ro.bounds.top, closeTo(g, 1e-6));
    expect(ro.bounds.height, closeTo(rz.bounds.height + g * 3, 1e-6));
    // vertical only: horizontal outer/interior gap 0, rows still spaced.
    final TableData verticalOnly = _table(body,
        'table{border-collapse:separate;border-spacing:0px 8px}td{padding:4px;background-color:#00aa00}');
    final _Result rv = _layout(verticalOnly);
    final List<CellBackgroundItem> cv = _bgs(rv.page);
    expect(cv[0].x - rv.bounds.left, closeTo(0, 1e-6));
    expect(cv[1].x - (cv[0].x + cv[0].width), closeTo(0, 1e-6));
    expect(cv[2].y - (cv[0].y + cv[0].height), closeTo(6, 1e-6));
    expect(rv.bounds.height, closeTo(rz.bounds.height + 6 * 3, 1e-6));
    // em/rem layout: hidden beneath CSS table font-size computed value -> documented bodySize basis.
    final double bodySize = EbookTypo.forLanguage('en').bodySize;
    final TableData em = _table(body,
        'table{border-collapse:separate;border-spacing:1em}td{padding:4px;background-color:#00aa00}');
    final _Result re = _layout(em);
    final List<CellBackgroundItem> ce = _bgs(re.page);
    expect(ce[0].x - re.bounds.left, closeTo(bodySize, 1e-6), reason: '1em resolves against bodySize in engine boundary');
    expect(ce[0].y - re.bounds.top, closeTo(bodySize, 1e-6));
  });

  test('colspan covers internal column gaps; rowspan background includes internal row gaps; no overlap; text stays inside its cell boxes', () {
    const String body = '<table>'
        '<tr><td colspan="2">S</td><td>C</td></tr>'
        '<tr><td rowspan="2">R</td><td>E</td><td>F</td></tr>'
        '<tr><td>G</td><td>H</td></tr>'
        '</table>';
    final TableData t = _table(body,
        'table{border-collapse:separate;border-spacing:12px 8px}td{padding:4px;background-color:#00aa00}');
    final _Result r = _layout(t);
    const double h = 9, v = 6; // 12px*0.75, 8px*0.75
    final List<CellBackgroundItem> cs = _bgs(r.page);
    expect(cs, hasLength(7), reason: 'colspan cell counts once, rowspan cell counts once');
    final List<ui.Rect> rects = <ui.Rect>[
      for (final CellBackgroundItem c in cs)
        ui.Rect.fromLTWH(c.x, c.y, c.width, c.height),
    ];
    // Emission order: row0 [S,C], row1 [R,E,F], row2 [G,H].
    final ui.Rect s = rects[0], c = rects[1], rr = rects[2], e = rects[3], f = rects[4], g = rects[5], hRect = rects[6];
    // Grid positions: row0 [S spans col0-1, C col2]; row1 [R col0, E col1, F col2];
    // row2 col0 occupied by R, G col1, H col2.
    // Horizontal: colspan two-column cell includes one internal h gap in its width/right edge.
    expect(s.left - r.bounds.left, closeTo(h, 1e-6));
    expect(c.left - s.right, closeTo(h, 1e-6));
    expect(r.bounds.right - c.right, closeTo(h, 1e-6));
    expect(rr.left - r.bounds.left, closeTo(h, 1e-6));
    expect(e.left, closeTo(rr.right + h, 1e-6));
    expect(f.left, closeTo(e.right + h, 1e-6));
    expect(r.bounds.right - f.right, closeTo(h, 1e-6));
    expect(g.left, closeTo(e.left, 1e-6), reason: 'row2 G starts at column 1 after rowspan occupies column 0');
    expect(hRect.left, closeTo(g.right + h, 1e-6));
    expect(r.bounds.right - hRect.right, closeTo(h, 1e-6));
    // Colspan cell width = column0 (same as rowspan cell width) + internal gap + column1 (same as G).
    expect(s.width, closeTo(rr.width + g.width + h, 1e-6));
    // Vertical: top spacing, row gaps, bottom spacing.
    expect(s.top - r.bounds.top, closeTo(v, 1e-6));
    expect(rr.top - s.bottom, closeTo(v, 1e-6));
    expect(g.top - e.bottom, closeTo(v, 1e-6), reason: 'row1→row2 interior gap in unspanned columns');
    expect(hRect.top, closeTo(g.top, 1e-6));
    expect(r.bounds.bottom - g.bottom, closeTo(v, 1e-6));
    expect(r.bounds.bottom - hRect.bottom, closeTo(v, 1e-6));
    // Rowspan R spans row1+row2 plus the internal gap between them; bottom aligns with row2 bottom.
    expect(rr.top, closeTo(e.top, 1e-6));
    expect(rr.bottom, closeTo(g.bottom, 1e-6));
    expect(rr.height, closeTo(e.height + v + g.height, 1e-6));
    // No positive-area overlaps between any two painted cell backgrounds.
    for (int i = 0; i < rects.length; i++) {
      for (int j = i + 1; j < rects.length; j++) {
        final ui.Rect inter = rects[i].intersect(rects[j]);
        expect(inter.width <= 0 || inter.height <= 0, isTrue,
            reason: 'cells $i/$j overlap: $inter');
      }
    }
    // Every body TextItem belongs to a background box and fits inside it.
    final List<TextItem> texts = r.page.items.whereType<TextItem>().toList();
    expect(texts, isNotEmpty);
    for (final TextItem x in texts) {
      final ui.Rect tr = ui.Rect.fromLTWH(x.x, x.y, x.availW, x.height);
      bool inside = false;
      for (final ui.Rect cell in rects) {
        if (tr.left >= cell.left - 0.01 &&
            tr.right <= cell.right + 0.01 &&
            tr.top >= cell.top - 0.01 &&
            tr.bottom <= cell.bottom + 0.01) {
          inside = true;
          break;
        }
      }
      expect(inside, isTrue, reason: 'text "${x.text}" rect $tr must fit inside a cell box');
    }
  });

  test('real pixels: separate backgrounds/borders show paper gaps on both axes; 3D ridge style coexists with spacing', () async {
    const String body = '<table><tr><td>A</td><td>B</td></tr><tr><td>C</td><td>D</td></tr></table>';
    final TableData t = _table(body,
        'table{border-collapse:separate;border-spacing:20px;border:none}'
        'td{padding:4px;background-color:#00aa00;border:6px ridge #6699cc}');
    final _Result r = _layout(t);
    final List<CellBackgroundItem> cells = _bgs(r.page);
    final List<CellBackgroundItem> borders = _bgs(r.page, borders: true);
    expect(cells, hasLength(4));
    expect(borders, isNotEmpty, reason: 'collapsed winner sides are still emitted as border items');
    int ridgeSides = 0;
    for (final CellBackgroundItem b in borders) {
      for (final BlockBorderSide? s in <BlockBorderSide?>[b.top, b.right, b.bottom, b.left]) {
        if (s == null) continue;
        ridgeSides++;
        expect(s.style, 'ridge');
      }
    }
    expect(ridgeSides, greaterThanOrEqualTo(8), reason: '2x2 grid boundary sides survive 3D style alongside spacing');
    final List<ui.Rect> bg = <ui.Rect>[
      for (final CellBackgroundItem c in cells)
        ui.Rect.fromLTWH(c.x, c.y, c.width, c.height),
    ];
    const double gap = 15; // 20px * 0.75 both axes
    expect(bg[1].left - bg[0].right, closeTo(gap, 1e-6));
    expect(bg[2].top - bg[0].bottom, closeTo(gap, 1e-6));
    final Uint8List px = await _renderPage(r.page);
    final int w = r.page.size.width.ceil(), hgt = r.page.size.height.ceil();
    // Gap centers are paper white: 15pt logical gap, borders only paint 2.25pt into each side.
    expect(_at(px, w, hgt, (bg[0].right + bg[1].left) / 2, bg[0].center.dy).toARGB32(), 0xFFFFFFFF,
        reason: 'interior column gap shows white paper');
    expect(_at(px, w, hgt, (bg[2].top + bg[0].bottom) / 2, bg[0].center.dx).toARGB32(), 0xFFFFFFFF,
        reason: 'interior row gap shows white paper');
    // Outer spacing: paper between table bounds and cell boxes (border paints only 2.25pt inward from cell edge).
    expect(_at(px, w, hgt, (r.bounds.left + bg[0].left) / 2, bg[0].center.dy).toARGB32(), 0xFFFFFFFF,
        reason: 'outer left gap paper');
    expect(_at(px, w, hgt, (r.bounds.top + bg[0].top) / 2, bg[0].center.dx).toARGB32(), 0xFFFFFFFF,
        reason: 'outer top gap paper');
    // Cell interior remains author green; borders were painted (not just background).
    expect(_at(px, w, hgt, bg[0].center.dx, bg[0].center.dy).toARGB32(), 0xFF00AA00,
        reason: 'cell centre keeps author background');
    bool sawBorderShade = false;
    for (final ui.Color shade in <ui.Color>[const ui.Color(0xFF426385), const ui.Color(0xFF9CBDDE)]) {
      // Scan across cell0's top border area (expanded to y-2.25..y+2.25 by ridge width 4.5pt).
      for (int y = (bg[0].top - 4).toInt(); y <= (bg[0].top + 4).toInt(); y++) {
        for (int x = (bg[0].left + 10).toInt(); x < (bg[0].right - 10).toInt(); x++) {
          final ui.Color c = _at(px, w, hgt, x.toDouble(), y.toDouble());
          if (c.toARGB32() == shade.toARGB32()) sawBorderShade = true;
        }
      }
    }
    expect(sawBorderShade, isTrue, reason: 'ridge 3D dark/light shading actually painted alongside spacing');
  });

  test('body A4 scaling: outer spacing included in TableItem bounds; cells remain inside table rect/page and text survives', () async {
    const String css = 'table{border-collapse:separate;border-spacing:20px 12px;border:none}'
        'td{padding:4px;background-color:#00aa00}';
    const String body = '<p>Before paragraph.</p>'
        '<table><tr><td>A</td><td>B</td></tr><tr><td>C</td><td>D</td></tr></table>'
        '<p>After paragraph.</p>';
    final TableData td = _table(body, css);
    final _Result wide = _layout(td);
    final ChapterContent content = _parse(body, css);
    final ChapterLayout layout = await layoutChapter(
      content: content,
      paper: PageSize.a4,
      typo: EbookTypo.forLanguage('en'),
      colors: _colors,
      imageLoader: (String p) async => null,
    );
    final List<TableItem> tables = layout.pages.expand((LaidOutPage p) => p.items).whereType<TableItem>().toList();
    expect(tables, hasLength(1));
    final TableItem ti = tables.single;
    final double k = ti.width / wide.bounds.width;
    expect(k, greaterThan(0));
    expect(k, lessThanOrEqualTo(1.0001));
    // Outer gaps are part of TableItem geometry, scaled with the table.
    final LaidOutPage page = layout.pages.firstWhere((LaidOutPage p) => p.items.contains(ti));
    final List<CellBackgroundItem> cells = page.items.whereType<CellBackgroundItem>().where((CellBackgroundItem c) => c.argb != null).toList();
    expect(cells, hasLength(4));
    // Items are shifted by cursor; locate leftmost/rightmost painted cells globally.
    double l = double.infinity, r = double.negativeInfinity, t = double.infinity, b = double.negativeInfinity;
    for (final CellBackgroundItem c in cells) {
      l = l < c.x ? l : c.x;
      r = r > c.x + c.width ? r : c.x + c.width;
      t = t < c.y ? t : c.y;
      b = b > c.y + c.height ? b : c.y + c.height;
      expect(c.x, greaterThanOrEqualTo(ti.x - 0.01), reason: 'cell inside TableItem x');
      expect(c.x + c.width, lessThanOrEqualTo(ti.x + ti.width + 0.01));
      expect(c.y + c.height, lessThanOrEqualTo(ti.y + ti.height + 0.01));
    }
    final double hScale = 15 * k; // 20px horizontal gap scaled
    final double vScale = 9 * k; // 12px vertical gap scaled
    expect(l - ti.x, closeTo(hScale, 0.02), reason: 'outer left gap included/scaled');
    expect(ti.x + ti.width - r, closeTo(hScale, 0.02), reason: 'outer right gap included/scaled');
    // Top/bottom spacing is inside TableItem (first row cells begin v below top;
    // trailing vertical gap is part of box). Allow rounding/fit second compression.
    expect(t - ti.y, closeTo(vScale, 0.05), reason: 'outer top gap included/scaled');
    expect(ti.y + ti.height - b, greaterThanOrEqualTo(vScale - 0.05));
    expect(ti.x, greaterThanOrEqualTo(-0.01));
    expect(ti.x + ti.width, lessThanOrEqualTo(page.size.width + 0.01), reason: 'table fits content width');
    // All body text (paragraphs + cells A-D) survives, no clipping.
    final String allText = layout.pages.expand((LaidOutPage p) => p.items).whereType<TextItem>().map((TextItem x) => x.text).join();
    for (final String s in <String>['Before paragraph.', 'After paragraph.', 'A', 'B', 'C', 'D']) {
      expect(allText, contains(s));
    }
  });

  test('body A4 oversized spaced table shrinks to fit below heading/paragraph, outer gaps scale, protected rows/text stay inside page', () async {
    const String css = 'table{border-collapse:separate;border-spacing:24px 18px;border:none}'
        'td{padding:4px;background-color:#00aa00}';
    final String rows = List<String>.generate(24, (int i) => '<tr><td>R$i</td><td>V$i</td></tr>').join();
    final String body = '<h2>Tall table heading</h2><p>Lead paragraph before the table.</p>'
        '<table>$rows</table><p>Closing paragraph.</p>';
    final TableData td = _table(body, css);
    final _Result wide = _layout(td);
    final ChapterContent content = _parse(body, css);
    final ChapterLayout layout = await layoutChapter(
      content: content,
      paper: PageSize.a4,
      typo: EbookTypo.forLanguage('en'),
      colors: _colors,
      imageLoader: (String p) async => null,
    );
    final List<TableItem> tables = layout.pages.expand((LaidOutPage p) => p.items).whereType<TableItem>().toList();
    expect(tables, hasLength(1), reason: 'body tables are atomic, shrink-to-fit in one table item');
    final TableItem ti = tables.single;
    final LaidOutPage page = layout.pages.firstWhere((LaidOutPage p) => p.items.contains(ti));
    final List<CellBackgroundItem> cells = page.items
        .whereType<CellBackgroundItem>()
        .where((CellBackgroundItem c) => c.argb != null)
        .toList();
    expect(cells, hasLength(48));
    expect(ti.height, lessThan(wide.bounds.height), reason: 'oversized tall table was height-compressed');
    expect(ti.y, greaterThanOrEqualTo(0), reason: 'table starts at or below page content top');
    // Heading/lead either precede the table on the same page or occupy an earlier page;
    // the table is moved to a fresh page when it cannot fit below them.
    final int headingPage = layout.pages.indexWhere((LaidOutPage p) => p.items.whereType<TextItem>().any((TextItem t) => t.text.contains('Tall table heading')));
    final int tablePage = layout.pages.indexWhere((LaidOutPage p) => p.items.contains(ti));
    expect(headingPage, greaterThanOrEqualTo(0));
    expect(tablePage, greaterThanOrEqualTo(headingPage));
    expect(ti.y + ti.height, lessThanOrEqualTo(page.size.height + 0.05), reason: 'TableItem fits page');
    expect(ti.x + ti.width, lessThanOrEqualTo(page.size.width + 0.05), reason: 'TableItem fits width');
    final double k = ti.width / wide.bounds.width;
    double l = double.infinity, r = double.negativeInfinity, t = double.infinity, b = double.negativeInfinity;
    for (final CellBackgroundItem c in cells) {
      expect(c.x, greaterThanOrEqualTo(ti.x - 0.02));
      expect(c.x + c.width, lessThanOrEqualTo(ti.x + ti.width + 0.02));
      expect(c.y, greaterThanOrEqualTo(ti.y - 0.02));
      expect(c.y + c.height, lessThanOrEqualTo(ti.y + ti.height + 0.02));
      l = l < c.x ? l : c.x;
      r = r > c.x + c.width ? r : c.x + c.width;
      t = t < c.y ? t : c.y;
      b = b > c.y + c.height ? b : c.y + c.height;
    }
    // Cumulative shrink includes height fit; every outer gap scales by it.
    expect(l - ti.x, closeTo(18 * k, 0.03), reason: 'outer left gap scaled by cumulative shrink');
    expect(ti.x + ti.width - r, closeTo(18 * k, 0.03), reason: 'outer right gap scaled');
    expect(t - ti.y, closeTo(13.5 * k, 0.04), reason: 'outer top gap scaled');
    expect(ti.y + ti.height - b, greaterThanOrEqualTo(13.5 * k - 0.04));
    final String allText = layout.pages.expand((LaidOutPage p) => p.items).whereType<TextItem>().map((TextItem x) => x.text).join();
    for (int i = 0; i < 24; i++) {
      expect(allText, contains('R$i'));
      expect(allText, contains('V$i'));
    }
    expect(allText, contains('Tall table heading'));
    expect(allText, contains('Closing paragraph.'));
  });
}
