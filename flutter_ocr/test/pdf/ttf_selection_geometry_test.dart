import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_ocr/pdf/font_coverage.dart';
import 'package:flutter_ocr/pdf/ttf_builder.dart';
import 'package:flutter_test/flutter_test.dart';

({int offset, int length}) table(Uint8List font, String tag) {
  final data = ByteData.sublistView(font);
  for (var i = 0; i < data.getUint16(4); i++) {
    final at = 12 + 16 * i;
    if (String.fromCharCodes(font.sublist(at, at + 4)) == tag) {
      return (offset: data.getUint32(at + 8), length: data.getUint32(at + 12));
    }
  }
  throw StateError('Missing table: $tag');
}

int glyphOffset(Uint8List font, int gid) {
  final data = ByteData.sublistView(font);
  final loca = table(font, 'loca').offset;
  final long = data.getInt16(table(font, 'head').offset + 50) == 1;
  return long
      ? data.getUint32(loca + gid * 4)
      : data.getUint16(loca + gid * 2) * 2;
}

// Decode the TrueType flag grammar independently of the writer. Checking only
// the declared bbox missed the old SAME-bit / interleaved-coordinate defect.
List<math.Point<int>> points(Uint8List font, int gid) {
  final data = ByteData.sublistView(font);
  final start = table(font, 'glyf').offset + glyphOffset(font, gid);
  expect(data.getInt16(start), 1);
  final count = data.getUint16(start + 10) + 1;
  var at = start + 14 + data.getUint16(start + 12);
  final flags = <int>[];
  while (flags.length < count) {
    final flag = data.getUint8(at++);
    flags.add(flag);
    if (flag & 8 != 0) {
      flags.addAll(List.filled(data.getUint8(at++), flag));
    }
  }
  List<int> axis(int shortBit, int sameBit) {
    var value = 0;
    return [
      for (final flag in flags)
        (() {
          if (flag & shortBit != 0) {
            final delta = data.getUint8(at++);
            value += flag & sameBit != 0 ? delta : -delta;
          } else if (flag & sameBit == 0) {
            value += data.getInt16(at);
            at += 2;
          }
          return value;
        })(),
    ];
  }

  final xs = axis(2, 16), ys = axis(4, 32);
  expect(
    at,
    start + glyphOffset(font, gid + 1) - glyphOffset(font, gid),
    reason: 'All coordinate data must be consumed',
  );
  return [for (var i = 0; i < count; i++) math.Point(xs[i], ys[i])];
}

void main() {
  test(
    'Half-width letters, spaces and CJK have valid nonoverlapping full-height cells',
    () {
      final font = buildMinimalTtf(
        src: staticFontMetrics,
        codepoints: 'i :中'.runes.toList(),
      );
      final metrics = readMetrics(font);
      for (final cp in 'i :中'.runes) {
        final gid = metrics.glyphIdOf(cp)!;
        final width = staticFontMetrics.advanceOf(cp)!;
        final polygon = points(font, gid);
        expect(
          polygon.toSet().length,
          4,
          reason: 'The contour must not be degenerate',
        );
        expect(polygon.map((p) => p.x).reduce(math.min), 0);
        expect(polygon.map((p) => p.x).reduce(math.max), width);
        expect(polygon.map((p) => p.y).reduce(math.min), 0);
        expect(polygon.map((p) => p.y).reduce(math.max), 256);
        var twiceArea = 0;
        for (var i = 0; i < polygon.length; i++) {
          final a = polygon[i], b = polygon[(i + 1) % polygon.length];
          twiceArea += a.x * b.y - b.x * a.y;
        }
        expect(twiceArea.abs(), 2 * width * 256);
        expect(
          metrics.advanceOf(cp),
          width,
          reason: 'Selection must not move text origins',
        );
      }
    },
  );

  test(
    'A zero-advance combining glyph stays nonempty without gaining advance',
    () {
      final metrics = FontMetrics(
        unitsPerEm: 1000,
        ascender: 800,
        descender: -200,
        numberOfHMetrics: 2,
        cmap: {0x301: 1},
        advancesByGid: [1000, 0],
        ascent1000: 800,
        descent1000: -200,
        capHeight1000: 650,
      );
      final font = buildMinimalTtf(src: metrics, codepoints: [0x301]);
      expect(readMetrics(font).advanceOf(0x301), 0);
      final polygon = points(font, 1);
      expect(polygon.map((p) => p.x).reduce(math.max), 1);
      expect(polygon.toSet().length, 4);
    },
  );

  test(
    'Large OCR character sets use long loca instead of wrapping glyph offsets',
    () {
      final cps = List.generate(3900, (i) => 0x4E00 + i);
      final font = buildMinimalTtf(src: staticFontMetrics, codepoints: cps);
      final data = ByteData.sublistView(font);
      expect(data.getInt16(table(font, 'head').offset + 50), 1);
      expect(glyphOffset(font, 3901), table(font, 'glyf').length);
      expect(readMetrics(font).cmap.length, 3900);
      expect(points(font, 3900).toSet().length, 4);
    },
  );
}
