// Standalone replay of production geometry and PDF writing; no Flutter GUI.
import 'dart:convert';
import 'dart:io';

import '../flutter_ocr/lib/ocr/mixed_spacing.dart';
import '../flutter_ocr/lib/ocr/rgb_image.dart';
import '../flutter_ocr/lib/pdf/inject.dart';
import '../flutter_ocr/lib/pdf/render.dart';

void main(List<String> args) {
  final output = args.isEmpty ? '.tmp/t11-validation' : args.single;
  final jobs = <({String folder, String name, String source})>[
    (folder: 'mixed-spacing', name: 'zh_p10', source: 'zh_p10_scan'),
    for (final name in ['CJK', 'MIX_MONO', 'MIX_PROP', 'MIX_SMALL'])
      (folder: 'mixed-spacing', name: name, source: name),
    (folder: 'occurrence-spacing', name: 'OCCURRENCES', source: 'OCCURRENCES'),
    for (final name in [
      'GEN_SONG_SERIF',
      'GEN_HEITI_SANS',
      'GEN_SONG_MONO',
      'GEN_SONG_SERIF_LONG',
      'GEN_HEITI_SANS_LONG',
      'GEN_SONG_MONO_LONG',
    ])
      (folder: 'mixed-generalization', name: name, source: name),
  ];
  for (final job in jobs) {
    final folder = 'fixtures/' + job.folder + '/';
    final source = folder + job.source + '.pdf';
    final fixture = jsonDecode(
      File(folder + job.name + '_ocr.json').readAsStringSync(),
    );
    final rgb = renderPdfPageToRgb(pdfPath: source, pageIndex: 0);
    final image = RgbImage(rgb.width, rgb.height, rgb.rgb);
    final dir = Directory(
      output + '/' + (job.name == 'zh_p10' ? 'ZH_P10' : job.name),
    )..createSync(recursive: true);
    for (final mode in ['intervals', 'micro']) {
      final pages = jsonDecode(jsonEncode(fixture['pages'])) as List;
      final rows = pages[0]['spans'] as List;
      final neighbors = [
        for (final row in rows) List<double>.from(row['bbox_px']),
      ];
      var adjusted = 0;
      for (final row in rows) {
        row.remove('text_layer_horizontal');
        final box = List<double>.from(row['bbox_px']);
        final rec = row['recognition_geometry'];
        final metadata = inferMixedSpacing(
          image: image,
          bboxPx: box,
          text: row['text'],
          recognition: rec is Map ? Map<String, dynamic>.from(rec) : null,
          neighborBboxes: neighbors,
          allowMicroSpacing: mode == 'micro',
        );
        if (metadata != null) {
          row['text_layer_horizontal'] = metadata;
          if (metadata['micro_offsets1000'] != null) adjusted++;
        } else if (row['text_layer_bbox_px'] is List) {
          final grid = List<double>.from(row['text_layer_bbox_px']);
          final cps = (row['text'] as String).runes;
          row['text_layer_ink'] = {
            'text': row['text'],
            'bounds1000': measureAlignedContours(
              image: image,
              bboxPx: box,
              text: row['text'],
              originPx: grid[0],
              pitchPx: (grid[2] - grid[0]) / cps.length,
              advances1000: [for (final _ in cps) 1000],
            ),
          };
        }
      }
      final spans = dir.path + '/' + mode + '-spans.json';
      File(spans).writeAsStringSync(jsonEncode(pages));
      final stats = injectTextLayer(
        inputPath: source,
        spansJson: spans,
        outputPath: dir.path + '/' + mode + '.pdf',
      );
      if (stats.pagesStamped != 1)
        throw StateError('Page was not stamped: ' + job.name);
      print(job.name + ' ' + mode + ' adjusted=' + adjusted.toString());
    }
  }
}
