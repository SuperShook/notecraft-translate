// CSS2 3D border styles (inset/outset/groove/ridge): deterministic shaded
// paths for uniform block rings and independently styled/table cell sides.
// Combines instruction checks, real raster pixels, table conflict/layout
// regression, and an explicit border-spacing limitation boundary test.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_block_border.dart';
import 'package:notecraft/legacy/epub_engine/epub_css.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/legacy/epub_engine/epub_table_border.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);
const ui.Color _base = ui.Color(0xFF6699CC);
const ui.Color _backdrop = ui.Color(0xFF00FF00);
const ui.Color _paper = ui.Color(0xFFFFFFFF);

class _Op {
  _Op(this.method, this.paint, {this.rect, this.path});
  final String method;
  final ui.Paint paint;
  final ui.Rect? rect;
  final ui.Path? path;
}

class _RecordingCanvas implements ui.Canvas {
  final List<_Op> ops = <_Op>[];
  @override
  void drawPath(ui.Path path, ui.Paint paint) =>
      ops.add(_Op('drawPath', paint, path: path, rect: path.getBounds()));
  @override
  void drawRect(ui.Rect rect, ui.Paint paint) =>
      ops.add(_Op('drawRect', paint, rect: rect));
  @override
  dynamic noSuchMethod(Invocation invocation) {
    ops.add(_Op(invocation.memberName.toString(), ui.Paint()));
    return null;
  }
}

int _rgbSum(ui.Color c) {
  final int v = c.toARGB32();
  return ((v >> 16) & 0xFF) + ((v >> 8) & 0xFF) + (v & 0xFF);
}

bool _isLightRelativeTo(ui.Color c, ui.Color base) => _rgbSum(c) > _rgbSum(base);
bool _isDarkRelativeTo(ui.Color c, ui.Color base) => _rgbSum(c) < _rgbSum(base);

Future<Uint8List> _render(
  void Function(ui.Canvas canvas) paint, {
  int w = 112,
  int h = 112,
  ui.Color? background,
}) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(rec);
  if (background != null) {
    canvas.drawRect(
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..color = background,
    );
  }
  paint(canvas);
  final ui.Picture pic = rec.endRecording();
  final ui.Image img = await pic.toImage(w, h);
  final ByteData bytes = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final Uint8List out = Uint8List.fromList(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
  img.dispose();
  pic.dispose();
  return out;
}

/// Returns RGBA from rawRgba bytes (bytes are R,G,B,A per pixel).
( int r, int g, int b, int a ) _rgba(Uint8List px, int w, int x, int y) {
  final int o = (y * w + x) * 4;
  return (px[o], px[o + 1], px[o + 2], px[o + 3]);
}

ui.Color _pixel(Uint8List px, int w, int x, int y) {
  final (int r, int g, int b, int a) = _rgba(px, w, x, y);
  return ui.Color.fromARGB(a, r, g, b);
}

void _expectColor(ui.Color actual, ui.Color expected, String reason) {
  expect(actual.toARGB32(), expected.toARGB32(), reason: reason);
}

void _expectLight(ui.Color actual, ui.Color base, String reason) {
  expect(_isLightRelativeTo(actual, base), isTrue,
      reason: '$reason actual=${actual.toARGB32().toRadixString(16)} base=${base.toARGB32().toRadixString(16)}');
}

void _expectDark(ui.Color actual, ui.Color base, String reason) {
  expect(_isDarkRelativeTo(actual, base), isTrue,
      reason: '$reason actual=${actual.toARGB32().toRadixString(16)} base=${base.toARGB32().toRadixString(16)}');
}

void _expectWithin(ui.Rect inner, ui.Rect outer, String reason) {
  expect(inner.left, greaterThanOrEqualTo(outer.left - 0.001), reason: reason);
  expect(inner.top, greaterThanOrEqualTo(outer.top - 0.001), reason: reason);
  expect(inner.right, lessThanOrEqualTo(outer.right + 0.001), reason: reason);
  expect(inner.bottom, lessThanOrEqualTo(outer.bottom + 0.001), reason: reason);
}

ChapterContent _parse(String body, String css) => parseChapterHtml(
      '<html><head><style>$css</style></head><body>$body</body></html>',
      basePath: 'OEBPS/borders3d.xhtml',
      resolveHref: resolveHref,
      skipSelfClosingSanitize: true,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('uniform 3D ring instructions: inset/outset one bevel band, groove/ridge outer+inner bands; all fill drawPath inside rect, no overlap rects', () {
    const ui.Rect rect = ui.Rect.fromLTWH(8, 8, 80, 80);
    const ui.Color alphaBase = ui.Color(0x80336699);
    _RecordingCanvas run(String style, {ui.Color color = _base, double width = 16, double radius = 12}) {
      final _RecordingCanvas c = _RecordingCanvas();
      paintBlockBorder(canvas: c, rect: rect, style: style, width: width, color: color, radius: radius);
      return c;
    }

    for (final String style in <String>['inset', 'outset']) {
      final _RecordingCanvas c = run(style);
      expect(c.ops.length, 4, reason: style);
      expect(c.ops.every((_Op o) => o.method == 'drawPath' && o.paint.style == ui.PaintingStyle.fill), isTrue, reason: style);
      for (final _Op o in c.ops) {
        _expectWithin(o.rect!, rect, '$style bevel within box');
      }
      // Emission order top,right,bottom,left.
      final List<ui.Color> cols = c.ops.map((_Op o) => o.paint.color).toList();
      if (style == 'inset') {
        _expectDark(cols[0], _base, 'inset top dark');
        _expectLight(cols[1], _base, 'inset right light');
        _expectLight(cols[2], _base, 'inset bottom light');
        _expectDark(cols[3], _base, 'inset left dark');
      } else {
        _expectLight(cols[0], _base, 'outset top light');
        _expectDark(cols[1], _base, 'outset right dark');
        _expectDark(cols[2], _base, 'outset bottom dark');
        _expectLight(cols[3], _base, 'outset left light');
      }
    }

    for (final String style in <String>['groove', 'ridge']) {
      final _RecordingCanvas c = run(style);
      expect(c.ops.length, 8, reason: '$style outer4+inner4');
      expect(c.ops.every((_Op o) => o.method == 'drawPath' && o.paint.style == ui.PaintingStyle.fill), isTrue, reason: style);
      for (final _Op o in c.ops) {
        _expectWithin(o.rect!, rect, '$style bevel within box');
      }
      final List<ui.Color> cols = c.ops.map((_Op o) => o.paint.color).toList();
      // Emission order: outer top,right,bottom,left then inner top,right,bottom,left.
      final List<ui.Color> outer = cols.sublist(0, 4);
      final List<ui.Color> inner = cols.sublist(4, 8);
      final bool groove = style == 'groove';
      for (final (int i, String edge) in <(int, String)>[(0, 'top'), (1, 'right'), (2, 'bottom'), (3, 'left')]) {
        final bool topLeft = edge == 'top' || edge == 'left';
        final bool outerLight = groove ? !topLeft : topLeft;
        if (outerLight) {
          _expectLight(outer[i], _base, '$style outer $edge');
          _expectDark(inner[i], _base, '$style inner $edge');
        } else {
          _expectDark(outer[i], _base, '$style outer $edge');
          _expectLight(inner[i], _base, '$style inner $edge');
        }
        expect(inner[i].toARGB32(), isNot(outer[i].toARGB32()), reason: '$style $edge halves differ');
      }
    }

    // Alpha preserved on every 3D paint colour (opaque base alpha would hide bugs).
    for (final String style in <String>['inset', 'outset', 'groove', 'ridge']) {
      final _RecordingCanvas c = run(style, color: alphaBase);
      for (final _Op o in c.ops) {
        expect((o.paint.color.toARGB32() >> 24) & 0xFF, 0x80, reason: '$style preserves alpha');
      }
    }
    // Radius ignored for 3D (square paths still within rect, no RRect ops).
    final _RecordingCanvas withRadius = run('inset', radius: 24);
    expect(withRadius.ops.length, 4);
    expect(withRadius.ops.every((_Op o) => o.method == 'drawPath'), isTrue);
  });

  test('real pixels: inset/outset inverse and groove/ridge outer/inner inverse; edges colored, interior/backdrop untouched', () async {
    const ui.Rect rect = ui.Rect.fromLTWH(8, 8, 96, 96);
    Future<Uint8List> render(String style, {double width = 16, ui.Color color = _base}) =>
        _render((ui.Canvas c) {
          paintBlockBorder(canvas: c, rect: rect, style: style, width: width, color: color, radius: 0);
        }, background: _backdrop);
    const int W = 112;
    ui.Color px(Uint8List p, int x, int y) => _pixel(p, W, x, y);

    for (final String style in <String>['inset', 'outset']) {
      final Uint8List p = await render(style);
      final ui.Color top = px(p, 56, 12), bottom = px(p, 56, 100);
      final ui.Color left = px(p, 12, 56), right = px(p, 100, 56);
      if (style == 'inset') {
        _expectDark(top, _base, 'inset top pixel');
        _expectDark(left, _base, 'inset left pixel');
        _expectLight(bottom, _base, 'inset bottom pixel');
        _expectLight(right, _base, 'inset right pixel');
      } else {
        _expectLight(top, _base, 'outset top pixel');
        _expectLight(left, _base, 'outset left pixel');
        _expectDark(bottom, _base, 'outset bottom pixel');
        _expectDark(right, _base, 'outset right pixel');
      }
      _expectColor(px(p, 56, 56), _backdrop, '$style interior untouched');
      _expectColor(px(p, 2, 2), _backdrop, '$style did not overflow outside rect');
      _expectColor(px(p, 56, 4), _backdrop, '$style above rect untouched');
      // Mitered corner belongs to the top/top-left bevel, not overflowed.
      if (style == 'inset') {
        _expectDark(px(p, 10, 10), _base, 'inset top-left miter dark');
      } else {
        _expectLight(px(p, 10, 10), _base, 'outset top-left miter light');
      }
    }

    for (final String style in <String>['groove', 'ridge']) {
      final Uint8List p = await render(style);
      final bool groove = style == 'groove';
      // Outer band: top/left outer dark (groove) or light (ridge); opposite bottom/right.
      // Inner band: inverted relative to outer on each edge.
      final ui.Color topOut = px(p, 56, 12), topIn = px(p, 56, 20);
      final ui.Color bottomOut = px(p, 56, 100), bottomIn = px(p, 56, 92);
      final ui.Color leftOut = px(p, 12, 56), leftIn = px(p, 20, 56);
      final ui.Color rightOut = px(p, 100, 56), rightIn = px(p, 92, 56);
      if (groove) {
        _expectDark(topOut, _base, 'groove outer top dark');
        _expectLight(topIn, _base, 'groove inner top light');
        _expectDark(leftOut, _base, 'groove outer left dark');
        _expectLight(leftIn, _base, 'groove inner left light');
        _expectLight(bottomOut, _base, 'groove outer bottom light');
        _expectDark(bottomIn, _base, 'groove inner bottom dark');
        _expectLight(rightOut, _base, 'groove outer right light');
        _expectDark(rightIn, _base, 'groove inner right dark');
      } else {
        _expectLight(topOut, _base, 'ridge outer top light');
        _expectDark(topIn, _base, 'ridge inner top dark');
        _expectLight(leftOut, _base, 'ridge outer left light');
        _expectDark(leftIn, _base, 'ridge inner left dark');
        _expectDark(bottomOut, _base, 'ridge outer bottom dark');
        _expectLight(bottomIn, _base, 'ridge inner bottom light');
        _expectDark(rightOut, _base, 'ridge outer right dark');
        _expectLight(rightIn, _base, 'ridge inner right light');
      }
      _expectColor(px(p, 56, 56), _backdrop, '$style interior untouched');
      _expectColor(px(p, 56, 4), _backdrop, '$style above rect untouched');
      _expectColor(px(p, 2, 2), _backdrop, '$style did not overflow outside rect');
    }

    // groove and ridge are light/dark mirrors on all four edges.
    final Uint8List g = await render('groove');
    final Uint8List r = await render('ridge');
    for (final (int x, int y) in <(int, int)>[(56, 12), (56, 20), (56, 100), (56, 92), (12, 56), (20, 56), (100, 56), (92, 56)]) {
      final ui.Color rg = px(r, x, y), gg = px(g, x, y);
      expect((_rgbSum(rg) - _rgbSum(gg)).abs(), greaterThan(50),
          reason: 'ridge vs groove are opposite shades at ($x,$y)');
      expect(_isLightRelativeTo(rg, _base), isNot(_isLightRelativeTo(gg, _base)),
          reason: 'one side light and the mirror side dark at ($x,$y)');
    }
    // inset and outset are mirrors.
    final Uint8List i = await render('inset');
    final Uint8List o = await render('outset');
    for (final (int x, int y) in <(int, int)>[(56, 12), (12, 56), (56, 100), (100, 56)]) {
      final ui.Color a = px(i, x, y), b = px(o, x, y);
      expect((_rgbSum(a) - _rgbSum(b)).abs(), greaterThan(50),
          reason: 'inset vs outset opposite shades at ($x,$y)');
      expect(_isLightRelativeTo(a, _base), isNot(_isLightRelativeTo(b, _base)),
          reason: 'one of inset/outset light and the other dark at ($x,$y)');
      expect(a.toARGB32(), isNot(b.toARGB32()));
    }
  });

  test('real pixels: white/black/different author colors shade without channel clipping or overflow; alpha preserved; small and large widths inside rect', () async {
    const ui.Rect rect = ui.Rect.fromLTWH(8, 8, 96, 96);
    Future<Uint8List> render({required String style, ui.Color color = _base, double width = 16, ui.Color? bg = _backdrop}) =>
        _render((ui.Canvas c) {
          paintBlockBorder(canvas: c, rect: rect, style: style, width: width, color: color, radius: 0);
        }, background: bg);
    const int W = 112;

    // White: dark side shades to neutral grey, light side stays clipped at white (never >255).
    final Uint8List whiteInset = await render(style: 'inset', color: const ui.Color(0xFFFFFFFF));
    final ui.Color wTop = _pixel(whiteInset, W, 56, 12), wBottom = _pixel(whiteInset, W, 56, 100);
    expect(wTop.toARGB32(), 0xFFA6A6A6);
    _expectColor(wBottom, const ui.Color(0xFFFFFFFF), 'white inset bottom remains white');
    // Black: dark side stays black, light side lifts to grey.
    final Uint8List blackInset = await render(style: 'inset', color: const ui.Color(0xFF000000));
    final ui.Color bTop = _pixel(blackInset, W, 56, 12), bBottom = _pixel(blackInset, W, 56, 100);
    _expectColor(bTop, const ui.Color(0xFF000000), 'black inset top remains black');
    expect(bBottom.toARGB32(), 0xFF595959);
    for (final Uint8List p in <Uint8List>[whiteInset, blackInset]) {
      _expectColor(_pixel(p, W, 56, 56), _backdrop, 'interior remains backdrop');
      _expectColor(_pixel(p, W, 56, 4), _backdrop, 'outside remains backdrop');
    }

    // Different opaque author colours: red and green dark/light remain in-range.
    for (final ui.Color base in <ui.Color>[const ui.Color(0xFFCC3300), const ui.Color(0xFF228844)]) {
      final Uint8List p = await render(style: 'ridge', color: base, width: 24);
      // width24 => 12 outer + 12 inner; rect top8..32 outer, 32..44 inner? inner to rect+24=32? wait inner band 20..32.
      final ui.Color outL = _pixel(p, W, 12, 56), outR = _pixel(p, W, 100, 56);
      _expectLight(outL, base, 'ridge outer left lighter for base ${base.toARGB32()}');
      _expectDark(outR, base, 'ridge outer right darker for base ${base.toARGB32()}');
      for (final ui.Color c in <ui.Color>[outL, outR]) {
        expect((c.toARGB32() >> 24) & 0xFF, 0xFF);
      }
      _expectColor(_pixel(p, W, 56, 56), _backdrop, 'ridge interior untouched');
    }

    // Small width2 inset and large width24 groove: still light/dark, stay inside, outside untouched.
    final Uint8List small = await render(style: 'inset', width: 2);
    _expectDark(_pixel(small, W, 56, 9), _base, 'width2 inset top dark');
    _expectLight(_pixel(small, W, 56, 102), _base, 'width2 inset bottom light');
    _expectColor(_pixel(small, W, 56, 4), _backdrop, 'width2 outside untouched');
    final Uint8List big = await render(style: 'groove', width: 24);
    _expectDark(_pixel(big, W, 56, 14), _base, 'width24 groove outer top dark');
    _expectLight(_pixel(big, W, 56, 28), _base, 'width24 groove inner top light');
    _expectColor(_pixel(big, W, 56, 4), _backdrop, 'width24 outside untouched');
    _expectColor(_pixel(big, W, 56, 56), _backdrop, 'width24 interior untouched');

    // Transparent raster: semi-transparent author border alpha survives shading.
    final Uint8List alphaPx = await _render((ui.Canvas c) {
      paintBlockBorder(
        canvas: c,
        rect: const ui.Rect.fromLTWH(8, 8, 96, 96),
        style: 'inset',
        width: 16,
        color: const ui.Color(0x80336699),
        radius: 0,
      );
    });
    final (_, _, _, int aTop) = _rgba(alphaPx, W, 56, 12);
    final (_, _, _, int aBottom) = _rgba(alphaPx, W, 56, 100);
    expect(aTop, 0x80, reason: 'alpha preserved on dark bevel pixel');
    expect(aBottom, 0x80, reason: 'alpha preserved on light bevel pixel');
  });

  test('independently styled sides: inset/outset whole band shade by edge; groove/ridge split into outer+inner bands; mixed edges drawn inside rect without overlap', () {
    const ui.Rect rect = ui.Rect.fromLTWH(10, 10, 80, 60);
    BlockBorderSide side(String style, double width) =>
        BlockBorderSide(width: width, style: style, color: _base);
    final _RecordingCanvas c = _RecordingCanvas();
    paintBlockBorderSides(
      canvas: c,
      rect: rect,
      top: side('inset', 3),
      right: side('outset', 3),
      bottom: side('groove', 6),
      left: side('ridge', 6),
    );
    expect(c.ops.length, 6, reason: 'top1 + right1 + bottom2 + left2');
    expect(c.ops.every((_Op o) => o.method == 'drawRect'), isTrue);
    for (final _Op o in c.ops) {
      _expectWithin(o.rect!, rect, 'independent side area inside rect');
    }
    expect(c.ops[0].rect, const ui.Rect.fromLTRB(10, 10, 90, 13));
    _expectDark(c.ops[0].paint.color, _base, 'top inset dark');
    expect(c.ops[1].rect, const ui.Rect.fromLTRB(87, 10, 90, 70));
    _expectDark(c.ops[1].paint.color, _base, 'right outset dark');
    // bottom groove: outer band toward bottom is light, inner above it dark.
    expect(c.ops[2].rect, const ui.Rect.fromLTRB(10, 67, 90, 70));
    _expectLight(c.ops[2].paint.color, _base, 'bottom groove outer light');
    expect(c.ops[3].rect, const ui.Rect.fromLTRB(10, 64, 90, 67));
    _expectDark(c.ops[3].paint.color, _base, 'bottom groove inner dark');
    // left ridge: outer toward left is light, inner toward interior dark.
    expect(c.ops[4].rect, const ui.Rect.fromLTRB(10, 10, 13, 70));
    _expectLight(c.ops[4].paint.color, _base, 'left ridge outer light');
    expect(c.ops[5].rect, const ui.Rect.fromLTRB(13, 10, 16, 70));
    _expectDark(c.ops[5].paint.color, _base, 'left ridge inner dark');

    // Edge-only 3D: none/hidden/width<=0 still emit nothing; unknown stays solid rect.
    final _RecordingCanvas empty = _RecordingCanvas();
    paintBlockBorderSides(
      canvas: empty,
      rect: rect,
      top: side('none', 3),
      right: side('hidden', 3),
      bottom: const BlockBorderSide(width: 0, style: 'inset', color: _base),
      left: null,
    );
    expect(empty.ops, isEmpty);
    final _RecordingCanvas solid = _RecordingCanvas();
    paintBlockBorderSides(canvas: solid, rect: rect, top: side('solid', 3));
    expect(solid.ops.length, 1);
    expect(solid.ops.single.rect, const ui.Rect.fromLTRB(10, 10, 90, 13));
    _expectColor(solid.ops.single.paint.color, _base, 'solid independent edge unchanged');
  });

  test('table conflict precedence unchanged; paint mapping preserves 3D styles instead of collapsing to solid', () {
    for (final String s in <String>['groove', 'ridge', 'inset', 'outset']) {
      expect(tableBorderPaintStyle(s), s);
    }
    expect(tableBorderPaintStyle('solid'), 'solid');
    expect(tableBorderPaintStyle('dashed'), 'dashed');
    expect(tableBorderPaintStyle('dotted'), 'dotted');
    expect(tableBorderPaintStyle('double'), 'double');
    expect(tableBorderPaintStyle('unknown'), 'solid');

    TableBorderCandidate c(String style, double width, {bool isCell = true, int colorArgb = 0xFF336699}) =>
        TableBorderCandidate(widthPt: width, style: style, colorArgb: colorArgb, isCell: isCell);
    // hidden beats even wider/double.
    expect(resolveTableBorderConflict(<TableBorderCandidate?>[
      c('double', 9), c('hidden', 1, isCell: false), c('ridge', 6),
    ])?.style, 'hidden');
    // wider wins, including 3D.
    expect(resolveTableBorderConflict(<TableBorderCandidate?>[c('solid', 2), c('inset', 3)])?.style, 'inset');
    // equal width: solid(7) > ridge(4) > outset(3) > groove(2) > inset(1).
    expect(resolveTableBorderConflict(<TableBorderCandidate?>[c('ridge', 3), c('solid', 3)])?.style, 'solid');
    expect(resolveTableBorderConflict(<TableBorderCandidate?>[c('outset', 3), c('ridge', 3)])?.style, 'ridge');
    expect(resolveTableBorderConflict(<TableBorderCandidate?>[c('groove', 3), c('outset', 3)])?.style, 'outset');
    expect(resolveTableBorderConflict(<TableBorderCandidate?>[c('inset', 3), c('groove', 3)])?.style, 'groove');
    // equal style/width: cell beats table; equal cell ties keep first.
    expect(resolveTableBorderConflict(<TableBorderCandidate?>[
      c('ridge', 3, isCell: false), c('ridge', 3, isCell: true),
    ])?.isCell, isTrue);
    final TableBorderCandidate? first = resolveTableBorderConflict(<TableBorderCandidate?>[
      c('inset', 3, colorArgb: 0xFF111111), c('inset', 3, colorArgb: 0xFF222222),
    ]);
    expect(first?.colorArgb, 0xFF111111, reason: 'equal candidates keep first supplied');
  });

  test('table CSS 3D styles flow into CellBackgroundItem and real raster: single cell top inset / bottom outset / left groove / right ridge', () async {
    final ChapterContent content = _parse(
      '<table><tr><td class="a">X</td></tr></table>',
      'table{border-collapse:collapse;border:4px solid #112233}'
          'td{border:none}'
          '.a{border-top:6px inset #6699cc;border-right:8px ridge #6699cc;'
          'border-bottom:6px outset #6699cc;border-left:8px groove #6699cc}',
    );
    final TableData td = content.blocks.single.table!;
    final LaidOutPage wide = layoutTableStandalone(
      table: td,
      typo: EbookTypo.forLanguage('en'),
      colors: _colors,
    );
    final List<CellBackgroundItem> bs = wide.items
        .whereType<CellBackgroundItem>()
        .where((CellBackgroundItem x) => x.hasBorder)
        .toList();
    expect(bs, hasLength(1));
    final CellBackgroundItem b = bs.single;
    expect(b.top?.style, 'inset');
    expect(b.right?.style, 'ridge');
    expect(b.bottom?.style, 'outset');
    expect(b.left?.style, 'groove');
    // CSS px -> pt at 0.75: 6px=4.5pt, 8px=6pt.
    expect(b.top?.width, closeTo(4.5, 1e-6));
    expect(b.bottom?.width, closeTo(4.5, 1e-6));
    expect(b.left?.width, closeTo(6, 1e-6));
    expect(b.right?.width, closeTo(6, 1e-6));
    expect(b.top?.color.toARGB32(), _base.toARGB32());

    final double W = wide.size.width;
    final double H = wide.size.height;
    final Uint8List px = await _render((ui.Canvas c) {
      c.drawRect(ui.Rect.fromLTWH(0, 0, W, H), ui.Paint()..color = _paper);
      paintLaidOutPage(c, wide, colors: _colors);
    }, w: W.ceil(), h: H.ceil(), background: _paper);
    final int iw = W.ceil();
    ui.Color at(double x, double y) => _pixel(px, iw, x.floor().clamp(0, iw - 1), y.floor().clamp(0, H.ceil() - 1));
    final ui.Rect box = ui.Rect.fromLTWH(b.x, b.y, b.width, b.height);
    final double midX = box.center.dx;
    final double midY = box.center.dy;
    // top inset: single dark 6pt band.
    _expectDark(at(midX, box.top + 2), _base, 'table top inset dark');
    // bottom outset: outset bottom/right edges are dark (single band).
    _expectDark(at(midX, box.bottom - 2), _base, 'table bottom outset dark');
    // left groove 8pt: outer toward left dark (half 4pt), inner light.
    _expectDark(at(box.left + 1, midY), _base, 'table left groove outer dark');
    _expectLight(at(box.left + 5, midY), _base, 'table left groove inner light');
    // right ridge 8pt: outer toward right dark, inner light (opposite groove).
    _expectDark(at(box.right - 1, midY), _base, 'table right ridge outer dark');
    _expectLight(at(box.right - 5, midY), _base, 'table right ridge inner light');
  });

  test('border-spacing boundary updated: explicit separate + non-zero spacing is laid out; collapse/zero keeps geometry', () {
    expect(CssSheet.parseInline('border-collapse:separate;border-spacing:12px 6px').borderSpacing, '12px 6px');
    expect(CssSheet.parseInline('border-spacing:4px').borderSpacing, '4px');
    expect(CssSheet.parseInline('border-spacing:0').borderSpacing, '0');
    const String body = '<table><tr><td class="a">A</td><td>B</td></tr><tr><td class="a">C</td><td>D</td></tr></table>';
    TableData parse(String css) => _parse(
          body,
          '$css td{padding:4px;border:1px solid #666}',
        ).blocks.single.table!;
    final TableData spaced = parse('table{border-collapse:separate;border-spacing:24px 18px;border:1px solid #333}');
    final TableData separateZero = parse('table{border-collapse:separate;border-spacing:0;border:1px solid #333}');
    final TableData collapseRaw = parse('table{border-collapse:collapse;border-spacing:24px 18px;border:1px solid #333}');
    final TableData collapseZero = parse('table{border-collapse:collapse;border-spacing:0;border:1px solid #333}');
    expect(spaced.borderSpacing, '24px 18px');
    expect(collapseRaw.borderSpacing, '24px 18px', reason: 'raw preserved even when ignored');
    for (final TableData d in <TableData>[spaced, separateZero, collapseRaw, collapseZero]) {
      expect(d.borderCollapse, isNotNull);
    }
    ui.Rect bounds(TableData d) {
      ui.Rect? r;
      layoutTableStandalone(
        table: d,
        typo: EbookTypo.forLanguage('en'),
        colors: _colors,
        onTableBounds: (ui.Rect b) => r = b,
      );
      return r!;
    }
    final ui.Rect bSpaced = bounds(spaced);
    final ui.Rect bSeparateZero = bounds(separateZero);
    final ui.Rect bCollapseRaw = bounds(collapseRaw);
    final ui.Rect bCollapseZero = bounds(collapseZero);
    expect(bSpaced.height, greaterThan(bSeparateZero.height), reason: 'separate spacing adds outer+interior rows gaps');
    expect(bSeparateZero.height, closeTo(bCollapseZero.height, 1e-9));
    expect(bCollapseRaw.height, closeTo(bCollapseZero.height, 1e-9), reason: 'collapse ignores raw spacing');
    expect(bounds(collapseRaw).width, closeTo(bounds(collapseZero).width, 1e-9));
  });
}
