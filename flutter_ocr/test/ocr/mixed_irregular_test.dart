import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_ocr/ocr/mixed_spacing.dart';
import 'package:flutter_ocr/ocr/rgb_image.dart';
import 'package:flutter_ocr/pdf/inject.dart';
import 'package:flutter_ocr/pdf/pdfium_ffi.dart';
import 'package:flutter_ocr/pdf/render.dart';
import 'package:flutter_test/flutter_test.dart';

({String text, List<double> left, int objects}) readNative(String path) {
  final engine = PdfiumFfi.instance..initLibrary();
  final api = engine.api, name = path.toNativeUtf8();
  final doc = api.FPDF_LoadDocument(name.cast(), nullptr);
  calloc.free(name);
  final page = api.FPDF_LoadPage(doc, 0), text = api.FPDFText_LoadPage(page);
  final bounds = calloc<Double>(4), chars = <int>[], left = <double>[];
  try {
    for (var i = 0; i < api.FPDFText_CountChars(text); i++) {
      final cp = api.FPDFText_GetUnicode(text, i);
      if (cp == 10 || cp == 13) continue;
      chars.add(cp);
      expect(
        api.FPDFText_GetCharBox(
          text,
          i,
          bounds,
          bounds + 1,
          bounds + 2,
          bounds + 3,
        ),
        1,
      );
      left.add(bounds[0]);
    }
    var objects = 0;
    for (var i = 0; i < api.FPDFPage_CountObjects(page); i++) {
      if (api.FPDFPageObj_GetType(api.FPDFPage_GetObject(page, i)) == 1)
        objects++;
    }
    return (text: String.fromCharCodes(chars), left: left, objects: objects);
  } finally {
    calloc.free(bounds);
    engine.closeTextPage(text);
    api.FPDF_ClosePage(page);
    api.FPDF_CloseDocument(doc);
  }
}

List<dynamic> fitPages(List<dynamic> original, RgbImage image) {
  final pages = jsonDecode(jsonEncode(original)) as List;
  final rows = pages[0]['spans'] as List;
  final neighbors = [for (final row in rows) List<double>.from(row['bbox_px'])];
  for (final row in rows) {
    row.remove('text_layer_horizontal');
    final rec = row['recognition_geometry'];
    final fit = inferMixedSpacing(
      image: image,
      bboxPx: List<double>.from(row['bbox_px']),
      text: row['text'],
      recognition: rec is Map ? Map<String, dynamic>.from(rec) : null,
      neighborBboxes: neighbors,
    );
    if (fit != null) row['text_layer_horizontal'] = fit;
  }
  return pages;
}

void main() {
  final data =
      jsonDecode(
            File(
              '../fixtures/mixed-spacing/zh_p10_ocr.json',
            ).readAsStringSync(),
          )
          as Map;
  final oracle =
      jsonDecode(
            File(
              '../fixtures/mixed-spacing/zh_p10_inktruth.json',
            ).readAsStringSync(),
          )
          as Map;
  late RgbImage image;
  late List<dynamic> fitted;
  late ({String text, List<double> left, int objects}) before, after;
  setUpAll(() {
    const source = '../fixtures/mixed-spacing/zh_p10_scan.pdf';
    final rgb = renderPdfPageToRgb(pdfPath: source, pageIndex: 0);
    image = RgbImage(rgb.width, rgb.height, rgb.rgb);
    fitted = fitPages(data['pages'], image);
    final out = Directory('../.tmp/t10-validation/ZH_P10')
      ..createSync(recursive: true);
    for (final mode in ['before', 'after']) {
      final pages = mode == 'before' ? data['pages'] : fitted;
      final spans = out.path + '/' + mode + '-spans.json';
      File(spans).writeAsStringSync(jsonEncode(pages));
      injectTextLayer(
        inputPath: source,
        spansJson: spans,
        outputPath: out.path + '/' + mode + '.pdf',
      );
    }
    before = readNative(out.path + '/before.pdf');
    after = readNative(out.path + '/after.pdf');
  });

  test(
    'reviewed real scan improves CJK tails without changing any recognized text',
    () {
      final expected = (data['pages'][0]['spans'] as List)
          .map((row) => row['text'])
          .join();
      expect(before.text, expected);
      expect(after.text, expected);
      expect(before.objects, 46);
      expect(after.objects, 46);
      final offsets = <int>[], rows = data['pages'][0]['spans'] as List;
      var offset = 0;
      for (final row in rows) {
        offsets.add(offset);
        offset += (row['text'] as String).length;
      }
      for (final line in oracle['rows']) {
        final oldErrors = <double>[], nextErrors = <double>[];
        for (final group in line['groups']) {
          final ids = group['indices'] as List;
          if (ids.length != 1) continue;
          final i = ids.single as int;
        final cp = (line['text'] as String).codeUnitAt(i);
        if (cp < 0x3400 || cp > 0x9fff) continue;
          final index = offsets[line['span_index'] as int] + i;
          final target = (group['ink_left_px'] as num) * 72 / 200;
          oldErrors.add((before.left[index] - target).abs());
          nextErrors.add((after.left[index] - target).abs());
        }
        final mean = nextErrors.reduce((a, b) => a + b) / nextErrors.length;
        final oldMean = oldErrors.reduce((a, b) => a + b) / oldErrors.length;
        expect(mean, lessThanOrEqualTo(oldMean + .02), reason: line['text']);
        if (line['span_index'] == 24 || line['span_index'] == 31) {
          expect(
            mean,
            lessThan(oldMean / 4),
            reason: 'missing local CJK alignment',
          );
        }
      }
    },
  );

  test(
    'missing or reversed CTC evidence preserves the existing uncertain geometry',
    () {
      final row = data['pages'][0]['spans'][24] as Map;
      final rec = Map<String, dynamic>.from(row['recognition_geometry']);
      rec['frames'] = (rec['frames'] as List).reversed.toList();
      final plain = inferMixedSpacing(
        image: image,
        bboxPx: List<double>.from(row['bbox_px']),
        text: row['text'],
      )!;
      final reversed = inferMixedSpacing(
        image: image,
        bboxPx: List<double>.from(row['bbox_px']),
        text: row['text'],
        recognition: rec,
      )!;
      expect(plain['model'], isNot('scan-intervals'));
      expect(reversed['model'], isNot('scan-intervals'));
      expect(plain['advances1000'], reversed['advances1000']);
      expect(plain['origin_px'], reversed['origin_px']);
    },
  );

  test(
    'alternate CJK fonts and serif/sans/mono layouts keep the same OCR text',
    () {
      for (final name in [
        'GEN_SONG_SERIF',
        'GEN_HEITI_SANS',
        'GEN_SONG_MONO',
        'GEN_SONG_SERIF_LONG',
        'GEN_HEITI_SANS_LONG',
        'GEN_SONG_MONO_LONG',
      ]) {
        final root = '../fixtures/mixed-generalization/' + name;
        final fixture = jsonDecode(File(root + '_ocr.json').readAsStringSync());
        final rgb = renderPdfPageToRgb(pdfPath: root + '.pdf', pageIndex: 0);
        final pages = fitPages(
          fixture['pages'],
          RgbImage(rgb.width, rgb.height, rgb.rgb),
        );
        final out = Directory('../.tmp/t10-validation/' + name)
          ..createSync(recursive: true);
        for (final mode in ['before', 'after']) {
          final spans = out.path + '/' + mode + '-spans.json';
          File(spans).writeAsStringSync(
            jsonEncode(mode == 'before' ? fixture['baseline_pages'] : pages),
          );
          injectTextLayer(
            inputPath: root + '.pdf',
            spansJson: spans,
            outputPath: out.path + '/' + mode + '.pdf',
          );
        }
        final old = readNative(out.path + '/before.pdf'),
            next = readNative(out.path + '/after.pdf');
        final text = (fixture['pages'][0]['spans'] as List)
            .map((r) => r['text'])
            .join();
        expect(old.text, text);
        expect(next.text, text);
        final count = (fixture['pages'][0]['spans'] as List).length;
        expect(old.objects, count);
        expect(next.objects, count);
        final truth = jsonDecode(File(root + '_truth.json').readAsStringSync());
        int fold(int cp) => cp >= 0xff01 && cp <= 0xff5e ? cp - 0xfee0 : cp;
        var offset = 0;
        for (var line = 0; line < count; line++) {
          final row = fixture['pages'][0]['spans'][line];
          final printed = truth['lines'][line];
          final actualCps = (row['text'] as String).runes.map(fold).toList();
          final expectedCps = (printed['text'] as String).runes
              .map(fold)
              .toList();
          final variableRow = name.endsWith('_LONG') ? 1 : 2;
          final mustImprove = name.contains('MONO') && line == variableRow;
          if (mustImprove) expect(actualCps, expectedCps);
          if (actualCps.join(',') == expectedCps.join(',')) {
            final errors = <String, List<List<double>>>{
              'cjk': [[], []],
              'latin': [[], []],
              'punctuation': [[], []],
            };
            final chars = printed['chars'] as List;
            for (var i = 0; i < chars.length; i++) {
              final ink = chars[i]['ink_x_pt'];
              if (ink == null) continue;
              final cp = expectedCps[i];
              final kind = cp >= 0x3400 && cp <= 0x9fff
                  ? 'cjk'
                  : cp >= 48 && cp <= 57 ||
                        cp >= 65 && cp <= 90 ||
                        cp >= 97 && cp <= 122
                  ? 'latin'
                  : 'punctuation';
              final target = (ink[0] as num).toDouble();
              errors[kind]![0].add((old.left[offset + i] - target).abs());
              errors[kind]![1].add((next.left[offset + i] - target).abs());
            }
            for (final values in errors.values) {
              if (values[0].isEmpty) continue;
              double mean(List<double> xs) =>
                  xs.reduce((a, b) => a + b) / xs.length;
              expect(
                mean(values[1]),
                lessThanOrEqualTo(mean(values[0]) + .02),
                reason: row['text'],
              );
              if (mustImprove)
                expect(
                  mean(values[1]),
                  lessThan(mean(values[0]) / 4),
                  reason: row['text'],
                );
            }
          }
          offset += (row['text'] as String).length;
        }
      }
    },
  );
}
