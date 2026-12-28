import 'dart:convert';
import 'dart:io';
import 'package:flutter_ocr/ocr/mixed_spacing.dart';
import 'package:flutter_ocr/ocr/rgb_image.dart';
import 'package:flutter_ocr/pdf/inject.dart';
import 'package:flutter_ocr/pdf/render.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('same recognized scans through step 1/2/3 preserve text and bounds inputs', () {
    final output = Platform.environment['T7_OUTPUT'] ?? '../.tmp/t7-ablation';
    for (final name in ['CJK', 'MIX_MONO', 'MIX_PROP', 'MIX_SMALL', 'OCCURRENCES']) {
      final folder = name == 'OCCURRENCES' ? 'occurrence-spacing' : 'mixed-spacing';
      final source = '../fixtures/' + folder + '/' + name + '.pdf';
      final input = jsonDecode(File('../fixtures/' + folder + '/' + name + '_ocr.json').readAsStringSync());
      final render = renderPdfPageToRgb(pdfPath: source, pageIndex: 0);
      final image = RgbImage(render.width, render.height, render.rgb);
      for (final step in ['baseline', 'step1', 'step2', 'step3']) {
        final pages = jsonDecode(jsonEncode(input['pages'])) as List;
        final rows = pages[0]['spans'] as List;
        for (final row in rows) {
          final box = List<double>.from(row['bbox_px']);
          final metadata = inferMixedSpacing(image: image, bboxPx: box, text: row['text'],
            recognition: row['recognition_geometry'] == null ? null : Map<String, dynamic>.from(row['recognition_geometry']),
            neighborBboxes: [for (final other in rows) List<double>.from(other['bbox_px'])], allowFullwidth: step != 'step1');
          if (step != 'baseline' && metadata != null) {
            if (step != 'step3') metadata.remove('ink_bounds1000');
            row['text_layer_horizontal'] = metadata;
          }
          if (step == 'step3' && metadata == null && row['text_layer_bbox_px'] is List) {
            final grid = List<double>.from(row['text_layer_bbox_px']);
            final cps = (row['text'] as String).runes;
            row['text_layer_ink'] = {'text': row['text'], 'bounds1000': measureAlignedContours(
              image: image, bboxPx: box, text: row['text'], originPx: grid[0],
              pitchPx: (grid[2] - grid[0]) / cps.length, advances1000: [for (final _ in cps) 1000])};
          }
        }
        final dir = Directory(output + '/' + step)..createSync(recursive: true);
        final spanPath = dir.path + '/' + name + '_spans.json';
        File(spanPath).writeAsStringSync(jsonEncode(pages));
        final stats = injectTextLayer(inputPath: source, spansJson: spanPath, outputPath: dir.path + '/' + name + '.pdf');
        expect(stats.pagesStamped, 1);
      }
    }
  });
}
