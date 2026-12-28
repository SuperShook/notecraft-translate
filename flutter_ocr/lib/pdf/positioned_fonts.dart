// CID = Unicode occurrence/style, GID = reusable rectangle metrics. Sharing
// GIDs across Unicode avoids a glyph per Chinese character or per occurrence.
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdf;

import 'latin_font_profiles.dart';
import 'layout.dart' show cleanSpanText;
import 'pdfium_ffi.dart';
import 'text_layer.dart' show PositionedSpanFont;
import 'ttf_builder.dart';

typedef _Shape = ({int advance, int left, int right});

class _Bank {
  final shapes = <_Shape, int>{};
  final cids = <(int, _Shape), int>{};
  final cidToGid = <int>[0];
  final unicode = <int>[];
  pdf.FPDF_FONT handle = nullptr;
  int bytes = 0;
  bool fits(List<int> cps, List<_Shape> row) {
    final newShapes = row.toSet().difference(shapes.keys.toSet()).length;
    final newCids = {
      for (var i = 0; i < cps.length; i++) (cps[i], row[i]),
    }.difference(cids.keys.toSet()).length;
    return shapes.length + newShapes <= 99 && cids.length + newCids <= 4095;
  }

  List<int> add(List<int> cps, List<_Shape> row) {
    final codes = <int>[];
    for (var i = 0; i < cps.length; i++) {
      final shape = row[i];
      final gid = shapes.putIfAbsent(shape, () => shapes.length + 1);
      final key = (cps[i], shape);
      final cid = cids.putIfAbsent(key, () {
        cidToGid.add(gid);
        unicode.add(cps[i]);
        return cids.length + 1;
      });
      codes.add(cid);
    }
    return codes;
  }
}

String _utf16Hex(int cp) {
  if (cp <= 0xffff) return cp.toRadixString(16).padLeft(4, '0');
  final value = cp - 0x10000;
  return (0xd800 + (value >> 10)).toRadixString(16).padLeft(4, '0') +
      (0xdc00 + (value & 1023)).toRadixString(16).padLeft(4, '0');
}

String _toUnicode(List<int> unicode) {
  final lines = <String>[
    '/CIDInit /ProcSet findresource begin',
    '12 dict begin',
    'begincmap',
    '/CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> def',
    '/CMapName /OCRUnicode def',
    '/CMapType 2 def',
    '1 begincodespacerange',
    '<0000> <FFFF>',
    'endcodespacerange',
  ];
  for (var start = 0; start < unicode.length; start += 100) {
    final end = (start + 100).clamp(0, unicode.length);
    lines.add((end - start).toString() + ' beginbfchar');
    for (var i = start; i < end; i++) {
      lines.add(
        '<' +
            (i + 1).toRadixString(16).padLeft(4, '0') +
            '> <' +
            _utf16Hex(unicode[i]) +
            '>',
      );
    }
    lines.add('endbfchar');
  }
  lines.addAll([
    'endcmap',
    'CMapName currentdict /CMap defineresource pop',
    'end',
    'end',
  ]);
  return lines.join(String.fromCharCode(10)) + String.fromCharCode(10);
}

class PositionedFontPool {
  PositionedFontPool(this.engine, this.document);
  final PdfiumFfi engine;
  final pdf.FPDF_DOCUMENT document;
  final _banks = <_Bank>[];
  final spans = <Map<String, dynamic>, PositionedSpanFont>{};
  int get fontBytes => _banks.fold(0, (sum, bank) => sum + bank.bytes);
  List<({int glyphs, int cids, int bytes})> get programs => [
    for (final bank in _banks) (glyphs: bank.shapes.length + 1, cids: bank.cids.length, bytes: bank.bytes),
  ];

  void prepare(
    List<Map<String, dynamic>> input,
    FontMetrics metrics, {
    required bool automatic,
    required List<String> warnings,
  }) {
    final requests =
        <
          ({
            Map<String, dynamic> span,
            _Bank bank,
            List<int> codes,
            FontMetrics? profile,
            double? origin,
            double? pitch,
          })
        >[];
    for (final span in input) {
      final text = cleanSpanText(
        span['text'] is String ? span['text'] as String : '',
      );
      final cps = text.runes.toList();
      if (cps.isEmpty) continue;
      final profile = automatic && cps.every((cp) => cp >= 32 && cp <= 126)
          ? latinFontProfiles[span['text_layer_spacing']]
          : null;
      final meter = profile ?? metrics;
      var advances = [
        for (final cp in cps)
          meter.hasCodePoint(cp)
              ? meter.width1000Of(cp)
              : isCjkCodePoint(cp)
              ? kSynthesizedCjkWidth1000
              : kSynthesizedOtherWidth1000,
      ];
      double? origin, pitch;
      List? bounds;
      final horizontal = automatic ? span['text_layer_horizontal'] : null;
      if (horizontal is Map &&
          horizontal['schema'] == 'ocrpdf.horizontal/1' &&
          horizontal['text'] == text &&
          horizontal['advances1000'] is List &&
          (horizontal['advances1000'] as List).length == cps.length &&
          (horizontal['advances1000'] as List).every(
            (v) => v is int && v > 0 && v <= 4000,
          ) &&
          horizontal['origin_px'] is num &&
          horizontal['pitch_px'] is num &&
          (horizontal['origin_px'] as num).isFinite &&
          (horizontal['pitch_px'] as num).isFinite &&
          (horizontal['pitch_px'] as num) > 0) {
        advances = List<int>.from(horizontal['advances1000']);
        origin = (horizontal['origin_px'] as num).toDouble();
        pitch = (horizontal['pitch_px'] as num).toDouble();
        bounds = horizontal['ink_bounds1000'] is List
            ? horizontal['ink_bounds1000'] as List
            : null;
      } else if (automatic && span['text_layer_ink'] is Map) {
        final ink = span['text_layer_ink'] as Map;
        if (ink['text'] == text && ink['bounds1000'] is List)
          bounds = ink['bounds1000'] as List;
      }
      var row = <_Shape>[];
      for (var i = 0; i < cps.length; i++) {
        final raw = bounds != null && bounds.length == cps.length
            ? bounds[i]
            : null;
        var left = 0, right = advances[i] > 0 ? advances[i] : 1;
        if (cps[i] != 32 &&
            raw is List &&
            raw.length == 2 &&
            raw.every((v) => v is int) &&
            raw[0] >= -250 &&
            raw[1] <= advances[i] + 250 &&
            raw[1] > raw[0]) {
          left = raw[0];
          right = raw[1];
        }
        row.add((advance: advances[i], left: left, right: right));
      }
      if (row.toSet().length > 99) {
        row = [
          for (final width in advances)
            (advance: width, left: 0, right: width > 0 ? width : 1),
        ];
      }
      _Bank? bank;
      for (final existing in _banks) {
        if (existing.fits(cps, row)) {
          bank = existing;
          break;
        }
      }
      if (bank == null) {
        bank = _Bank();
        if (!bank.fits(cps, row))
          throw StateError('A line needs more than 99 distinct advance styles');
        _banks.add(bank);
      }
      requests.add((
        span: span,
        bank: bank,
        codes: bank.add(cps, row),
        profile: origin == null ? profile : null,
        origin: origin,
        pitch: pitch,
      ));
    }
    try {
      for (var i = 0; i < _banks.length; i++) {
        _load(_banks[i], metrics, i);
      }
      for (final request in requests) {
        spans[request.span] = PositionedSpanFont(
          font: request.bank.handle,
          charCodes: request.codes,
          spacingMetrics: request.profile,
          originPx: request.origin,
          pitchPx: request.pitch,
        );
      }
    } on Object {
      close();
      rethrow;
    }
  }

  void _load(_Bank bank, FontMetrics source, int index) {
    final cps = [for (var i = 1; i <= bank.shapes.length; i++) 0xe000 + i];
    final shapes = bank.shapes.keys.toList();
    final metrics = FontMetrics(
      unitsPerEm: 1000,
      ascender: (source.ascender * 1000 / source.unitsPerEm).round(),
      descender: (source.descender * 1000 / source.unitsPerEm).round(),
      numberOfHMetrics: shapes.length + 1,
      cmap: {for (var i = 0; i < cps.length; i++) cps[i]: i + 1},
      advancesByGid: [500, for (final shape in shapes) shape.advance],
      ascent1000: source.ascent1000,
      descent1000: source.descent1000,
      capHeight1000: source.capHeight1000,
    );
    final program = buildMinimalTtf(
      src: metrics,
      codepoints: cps,
      familyName: 'OCRPositioned-' + index.toString(),
      inkBounds: {
        for (var i = 0; i < cps.length; i++)
          cps[i]: (left: shapes[i].left, right: shapes[i].right),
      },
    );
    if (program.length > 10240) throw StateError('Font program exceeds 10KB');
    bank.bytes = program.length;
    final data = calloc<Uint8>(program.length),
        map = calloc<Uint8>(bank.cidToGid.length * 2);
    final cmap = _toUnicode(bank.unicode).toNativeUtf8();
    try {
      data.asTypedList(program.length).setAll(0, program);
      final mapped = ByteData.sublistView(
        map.asTypedList(bank.cidToGid.length * 2),
      );
      for (var i = 0; i < bank.cidToGid.length; i++) {
        mapped.setUint16(i * 2, bank.cidToGid[i]);
      }
      bank.handle = engine.api.FPDFText_LoadCidType2Font(
        document,
        data,
        program.length,
        cmap.cast(),
        map,
        bank.cidToGid.length * 2,
      );
      if (bank.handle == nullptr)
        throw StateError(
          'FPDFText_LoadCidType2Font failed: ' + engine.lastErrorMessage,
        );
    } finally {
      calloc.free(data);
      calloc.free(map);
      calloc.free(cmap);
    }
  }

  void close() {
    for (final bank in _banks) {
      if (bank.handle != nullptr) {
        engine.closeFont(bank.handle);
        bank.handle = nullptr;
      }
    }
  }
}
