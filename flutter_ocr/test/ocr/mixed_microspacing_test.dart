import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_ocr/ocr/mixed_spacing.dart';
import 'package:flutter_ocr/ocr/rgb_image.dart';
import 'package:flutter_ocr/pdf/inject.dart';
import 'package:flutter_ocr/pdf/render.dart';
import 'package:flutter_test/flutter_test.dart';

import 'mixed_irregular_test.dart' show readNative;

void main() {
  test(
    'asymmetric bearings use the empty interval rather than its midpoint',
    () {
      final pixels = Uint8List(72 * 40 * 3)..fillRange(0, 72 * 40 * 3, 255);
      final image = RgbImage(72, 40, pixels);
      for (var y = 8; y < 32; y++) {
        for (var x = 11; x < 17; x++) image.setPixel(x, y, 0, 0, 0);
        for (var x = 29; x < 38; x++) image.setPixel(x, y, 0, 0, 0);
      }
      final bounds = measureAlignedContours(
        image: image,
        bboxPx: [10, 0, 48, 40],
        text: 'AR',
        originPx: 10,
        pitchPx: 40,
        advances1000: [250, 700],
      );
      expect(bounds[0], isNotNull);
      expect(bounds[1], isNotNull);
      expect(10 + bounds[0]![0] * .04, closeTo(11, .08));
      expect(20 + bounds[1]![0] * .04, closeTo(29, .08));
      // A joined silhouette supplies no character boundary; keep the fallback.
      for (var y = 8; y < 32; y++) {
        for (var x = 17; x < 29; x++) image.setPixel(x, y, 0, 0, 0);
      }
      expect(
        measureAlignedContours(
          image: image,
          bboxPx: [10, 0, 48, 40],
          text: 'AR',
          originPx: 10,
          pitchPx: 40,
          advances1000: [250, 700],
        ),
        [null, null],
      );
    },
  );

  test(
    'scan-supported micro corrections preserve text, extent and shift limits',
    () {
      final fixture = jsonDecode(
        File('../fixtures/mixed-spacing/zh_p10_ocr.json').readAsStringSync(),
      );
      final original = fixture['pages'] as List;
      final rgb = renderPdfPageToRgb(
        pdfPath: '../fixtures/mixed-spacing/zh_p10_scan.pdf',
        pageIndex: 0,
      );
      final image = RgbImage(rgb.width, rgb.height, rgb.rgb);
      final output = Directory('../.tmp/t11-validation/ZH_P10')
        ..createSync(recursive: true);
      final generated = <String, List>{};
      for (final mode in ['intervals', 'micro']) {
        final pages = jsonDecode(jsonEncode(original)) as List;
        final rows = pages[0]['spans'] as List;
        final neighbors = [
          for (final row in rows) List<double>.from(row['bbox_px']),
        ];
        for (final row in rows) {
          row.remove('text_layer_horizontal');
          final fit = inferMixedSpacing(
            image: image,
            bboxPx: List<double>.from(row['bbox_px']),
            text: row['text'],
            recognition: Map<String, dynamic>.from(row['recognition_geometry']),
            neighborBboxes: neighbors,
            allowMicroSpacing: mode == 'micro',
          );
          if (fit != null) row['text_layer_horizontal'] = fit;
        }
        generated[mode] = pages;
        final spans = output.path + '/' + mode + '-spans.json';
        File(spans).writeAsStringSync(jsonEncode(pages));
        final stats = injectTextLayer(
          inputPath: '../fixtures/mixed-spacing/zh_p10_scan.pdf',
          spansJson: spans,
          outputPath: output.path + '/' + mode + '.pdf',
        );
        expect(stats.pagesStamped, 1);
        final native = readNative(output.path + '/' + mode + '.pdf');
        expect(
          native.text,
          (original[0]['spans'] as List).map((s) => s['text']).join(),
        );
        expect(native.objects, 46);
      }
      final before = generated['intervals']![0]['spans'] as List;
      final after = generated['micro']![0]['spans'] as List;
      var adjusted = 0;
      for (var i = 0; i < after.length; i++) {
        final h = after[i]['text_layer_horizontal'],
            old = before[i]['text_layer_horizontal'];
        if (h == null || h['micro_offsets1000'] == null) continue;
        adjusted++;
        final offsets = List<int>.from(h['micro_offsets1000']);
        expect(offsets.first, 0);
        expect(offsets.last, 0);
        expect(offsets.every((v) => v.abs() <= 95), isTrue);
        expect(
          (h['micro_tj_equivalent1000'] as List).every(
            (v) => (v as int).abs() <= 95,
          ),
          isTrue,
        );
        int sum(List xs) => xs.cast<int>().fold(0, (a, b) => a + b);
        expect(sum(h['advances1000']), sum(old['advances1000']));
        expect(h['origin_px'], old['origin_px']);
        expect(h['pitch_px'], old['pitch_px']);
      }
      expect(adjusted, greaterThan(0));
      final row = after[28]['text_layer_horizontal'];
      expect(row['micro_offsets1000'][40], greaterThan(0));
      expect(row['ink_bounds1000'][39], isNotNull);
      expect(row['ink_bounds1000'][40], isNotNull);
    },
  );
}
