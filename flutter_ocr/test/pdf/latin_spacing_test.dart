import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_ocr/pdf/font_coverage.dart';
import 'package:flutter_ocr/pdf/inject.dart';
import 'package:flutter_ocr/pdf/latin_font_profiles.dart';
import 'package:flutter_ocr/pdf/layout.dart';
import 'package:flutter_ocr/pdf/pdfium_ffi.dart';
import 'package:flutter_ocr/pdf/text_layer.dart';
import 'package:flutter_ocr/pdf/ttf_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ffi/ffi.dart';

({String text, List<double> lineEnds}) nativeSnapshot(String path) {
  final engine = PdfiumFfi.instance;
  final name = path.toNativeUtf8();
  final doc = engine.api.FPDF_LoadDocument(name.cast(), nullptr);
  calloc.free(name);
  expect(doc, isNot(nullptr));
  try {
    final page = engine.api.FPDF_LoadPage(doc, 0);
    final text = engine.api.FPDFText_LoadPage(page);
    final coordinates = calloc<Double>(4);
    try {
      final cps = [
        for (var i = 0; i < engine.api.FPDFText_CountChars(text); i++)
          engine.api.FPDFText_GetUnicode(text, i),
      ];
      final ends = <double>[];
      for (var i = 0; i < cps.length; i++) {
        if (cps[i] == 10 || cps[i] == 13) continue;
        if (i != cps.length - 1 && cps[i + 1] != 10 && cps[i + 1] != 13)
          continue;
        expect(
          engine.api.FPDFText_GetCharBox(
            text,
            i,
            coordinates,
            coordinates + 1,
            coordinates + 2,
            coordinates + 3,
          ),
          1,
        );
        ends.add(coordinates[1]);
      }
      return (text: String.fromCharCodes(cps), lineEnds: ends);
    } finally {
      calloc.free(coordinates);
      engine.closeTextPage(text);
      engine.api.FPDF_ClosePage(page);
    }
  } finally {
    engine.api.FPDF_CloseDocument(doc);
  }
}

void main() {
  test(
    'Reflow preserves extent, Tf, origin, baseline and stretch fallback',
    () {
      const text = 'Minimum width with many i m and W letters';
      for (final width in [200.0, 2000.0]) {
        final placements = layoutSpan(
          {
            'text': text,
            'bbox_px': [30, 40, 30 + width, 60],
          },
          dpi: 72,
          displayHeightPt: 400,
          meter: staticFontMetrics,
        );
        final baseline = buildTextRuns(
          placements: placements,
          meter: staticFontMetrics,
        ).single;
        for (final profile in latinFontProfiles.values) {
          expect(profile.width1000('i'), lessThan(profile.width1000('m')));
          expect(
            profile.width1000('e'),
            profile.advanceOf(101)! * 1000 ~/ profile.unitsPerEm,
          );
          final next = reflowTextRun(
            baseline,
            baselineMeter: staticFontMetrics,
            advanceMeter: profile,
          );
          double extent(TextRun run, FontMetrics metrics) =>
              run.scaleX *
              run.sizePt *
              run.text.runes.fold<int>(
                0,
                (n, cp) => n + metrics.width1000Of(cp),
              ) /
              1000;
          expect(next.text, baseline.text);
          expect(next.xBu, baseline.xBu);
          expect(next.yBu, baseline.yBu);
          expect(next.sizePt, baseline.sizePt);
          expect(next.scaleX, isNot(baseline.scaleX));
          expect(
            extent(next, profile),
            closeTo(extent(baseline, staticFontMetrics), 1e-8),
          );
          expect(profile.descent1000, staticFontMetrics.descent1000);
          expect(profile.unitsPerEm, staticFontMetrics.unitsPerEm);
          for (final cp in '中文Ａ１：'.runes) {
            expect(profile.advanceOf(cp), staticFontMetrics.advanceOf(cp));
          }
        }
      }
    },
  );

  String? unavailable;
  try {
    PdfiumFfi.instance.initLibrary();
  } on Object catch (e) {
    unavailable = '$e';
  }
  test('Saved PDF keeps Unicode with three different font subsets', () {
    final temp = Directory.systemTemp.createTempSync('latin-font-subsets-');
    try {
      final truth = jsonDecode(
        File('../fixtures/padtest/PADEN_chartruth.json').readAsStringSync(),
      );
      final spans = <Map<String, dynamic>>[
        for (final line in truth['lines'])
          {'text': line['text'], 'bbox_px': line['bbox_pt']},
      ];
      final pages = [
        {
          'page_index': 0,
          'source': {'dpi': 72},
          'spans': spans,
        },
      ];
      spans[7]['text'] = '${spans[7]['text']} 中Ａ';
      final baseline = '${temp.path}/before.pdf',
          candidate = '${temp.path}/after.pdf';
      injectTextLayer(
        inputPath: '../fixtures/padtest/PADEN.pdf',
        spansJson: jsonEncode(pages),
        outputPath: baseline,
      );
      spans[1]['text_layer_spacing'] = 'serif';
      spans[3]['text_layer_spacing'] = 'sans';
      spans[5]['text_layer_spacing'] = 'unknown-profile';
      spans[7]['text_layer_spacing'] = 'sans'; // stale mixed-script metadata
      final stats = injectTextLayer(
        inputPath: '../fixtures/padtest/PADEN.pdf',
        spansJson: jsonEncode(pages),
        outputPath: candidate,
      );
      expect(stats.pagesStamped, 1);
      final old = nativeSnapshot(baseline), next = nativeSnapshot(candidate);
      expect(next.text, old.text);
      expect(next.text, contains(spans[3]['text']));
      expect(next.lineEnds.length, old.lineEnds.length);
      for (var i = 0; i < old.lineEnds.length; i++) {
        // Rounding 256-upem advances instead of PDFium's /W truncation
        // accumulates >0.5pt over these long lines.
        expect(next.lineEnds[i], closeTo(old.lineEnds[i], .15));
      }
    } finally {
      temp.deleteSync(recursive: true);
    }
  }, skip: unavailable ?? false);
}
