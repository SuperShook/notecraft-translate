import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_ocr/ocr/mixed_spacing.dart';
import 'package:flutter_ocr/ocr/rgb_image.dart';
import 'package:flutter_ocr/pdf/render.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final root = '../fixtures/';
  final path = root + 'occurrence-spacing/OCCURRENCES.pdf';
  final data = jsonDecode(File(root + 'occurrence-spacing/OCCURRENCES_ocr.json').readAsStringSync());
  final rows = data['pages'][0]['spans'] as List;
  late RgbImage image;
  setUpAll(() {
    final raster = renderPdfPageToRgb(pdfPath: path, pageIndex: 0);
    image = RgbImage(raster.width, raster.height, raster.rgb);
  });
  Map<String, dynamic>? fit(Map row, {String? text, RgbImage? raster, List<double>? box, List<List<double>> neighbors = const []}) => inferMixedSpacing(
    image: raster ?? image, bboxPx: box ?? List<double>.from(row['bbox_px']),
    text: text ?? row['text'], recognition: Map<String, dynamic>.from(row['recognition_geometry']),
    neighborBboxes: neighbors);
  test('one Unicode has half/full occurrence widths, with OCR spaces unchanged', () {
    for (final index in [0, 1, 2]) {
      final row = rows[index] as Map;
      final result = fit(row)!;
      expect(result['text'], row['text']);
      final widths = List<int>.from(result['advances1000']);
      final full = List<int>.from(result['fullwidth_indices']);
      if (index == 0) {
        expect(full, row['expected_fullwidth_indices']);
        expect(widths[2], lessThan(900)); expect(widths[6], 1000);
        expect(widths[7], 1);
        final bounds = result['ink_bounds1000'] as List;
        expect(bounds[6], isNotNull);
        expect(bounds[6][1] - bounds[6][0], lessThan(900));
      } else if (index == 1) {
        expect(full, [4, 12, 13, 14]);
        expect(widths[2], lessThan(900)); expect(widths[4], 1000);
      } else {
        expect(full, isEmpty);
      }
    }
  });
  test('blank, clipped, unsupported, short and neighboring labels preserve fallback', () {
    final row = rows.last as Map, box = List<double>.from(rows.last['bbox_px']);
    final blank = RgbImage(image.width, image.height, Uint8List(image.rgb.length)..fillRange(0, image.rgb.length, 255));
    expect(fit(row, raster: blank), isNull);
    expect(fit(row, box: [-100, -100, -50, -50]), isNull);
    expect(fit(row, box: [0, 0, double.nan, 20]), isNull);
    for (final text in ['DNA损伤', '中文正文没有字母的正常排版', '中文  DNA重复空格不可靠', '中文DNA含é不支持字母的正文']) {
      expect(fit(row, text: text), isNull);
    }
    expect(fit(row, neighbors: [[box[2] + 2, box[1], box[2] + 10, box[3]]]), isNull);
  });
  test('missing recognition evidence cannot restore full-width occurrences', () {
    final row = rows.first;
    final result = inferMixedSpacing(image: image, bboxPx: List<double>.from(row['bbox_px']), text: row['text']);
    expect(result == null || (result['fullwidth_indices'] as List).isEmpty, isTrue);
  });
  test('printed spaces are retained and stale CTC evidence is ignored', () {
    final row = rows[3] as Map;
    final result = fit(row);
    if (result == null) return; // Ambiguous OCR spacing keeps the baseline.
    expect(result['fullwidth_indices'], isEmpty);
    final widths = List<int>.from(result['advances1000']);
    final cps = (row['text'] as String).runes.toList();
    for (var i = 0; i < cps.length; i++) {
      if (cps[i] == 32) expect(widths[i], greaterThan(100));
    }
    final stale = Map<String, dynamic>.from(rows[1]['recognition_geometry'])..['text'] = 'stale';
    final current = rows[1];
    final out = inferMixedSpacing(image: image, bboxPx: List<double>.from(current['bbox_px']), text: current['text'], recognition: stale);
    expect(out == null || (out['fullwidth_indices'] as List).isEmpty, isTrue);
  });
}
