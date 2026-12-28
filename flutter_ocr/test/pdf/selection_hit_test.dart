import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter_ocr/pdf/font_coverage.dart';
import 'package:flutter_ocr/pdf/pdfium_ffi.dart';
import 'package:flutter_ocr/pdf/text_layer.dart';
import 'package:flutter_ocr/pdf/ttf_builder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String? unavailable;
  try {
    PdfiumFfi.instance.initLibrary();
  } on Object catch (error) {
    unavailable = 'PDFium unavailable: $error';
  }
  test(
    'Latin, spaces and punctuation have independent hit cells with line height',
    () {
      const text = 'ign: an d 中：文';
      final engine = PdfiumFfi.instance;
      final api = engine.api;
      final document = api.FPDF_CreateNewDocument();
      expect(document, isNot(nullptr));
      try {
        final blank = api.FPDFPage_New(document, 0, 400, 400);
        api.FPDF_ClosePage(blank);
        final font = loadCidTrueTypeFont(
          engine,
          document,
          buildMinimalTtf(
            src: staticFontMetrics,
            codepoints: text.runes.toList(),
          ),
        );
        expect(font, isNot(nullptr));
        try {
          final stamped = stampPageSpans(
            pdfium: engine,
            document: document,
            font: font,
            metrics: staticFontMetrics,
            pageSpans: {
              'page_index': 0,
              'media_box': [0, 0, 400, 400],
              'rotation': 0,
              'source': {'dpi': 72},
              'spans': [
                {
                  'text': text,
                  'bbox_px': [36, 36, 180, 60],
                },
              ],
            },
          );
          expect(stamped.written, 1);
          expect(stamped.skippedChars, 0);
          final page = api.FPDF_LoadPage(document, 0);
          try {
            expect(api.FPDFPage_CountObjects(page), 1);
            final textPage = api.FPDFText_LoadPage(page);
            final coordinates = calloc<Double>(6);
            try {
              expect(api.FPDFText_CountChars(textPage), text.length);
              final cps = text.runes.toList();
              var x = 36.0;
              // Ten half-width and three full-width cells => 144 / 8 em = 18pt/em.
              final total = cps.fold<int>(
                0,
                (n, cp) => n + staticFontMetrics.width1000Of(cp),
              );
              for (var i = 0; i < cps.length; i++) {
                expect(api.FPDFText_GetUnicode(textPage, i), cps[i]);
                final width =
                    144 * staticFontMetrics.width1000Of(cps[i]) / total;
                expect(
                  api.FPDFText_GetCharBox(
                    textPage,
                    i,
                    coordinates,
                    coordinates + 1,
                    coordinates + 2,
                    coordinates + 3,
                  ),
                  1,
                );
                final left = coordinates[0], right = coordinates[1];
                final bottom = coordinates[2], top = coordinates[3];
                expect(left, closeTo(x, .02));
                expect(right - left, closeTo(width, .02));
                // One pixel at 200dpi plus float rounding for PDFium's bounds.
                expect(top - bottom, closeTo(24, .361));
                expect(bottom, closeTo(343.384, .361));
                expect(top, closeTo(367.384, .361));
                // The old full-em rectangles overlap and hit the preceding glyph,
                // including when this point should select only an explicit space.
                expect(
                  api.FPDFText_GetCharIndexAtPos(
                    textPage,
                    x + width / 4,
                    (bottom + top) / 2,
                    0,
                    0,
                  ),
                  i,
                );
                x += width;
              }
              expect(x, closeTo(180, .02));
              expect(api.FPDFText_CountRects(textPage, 0, text.length), 1);
              expect(
                api.FPDFText_CountRects(textPage, 4, 1),
                1,
                reason:
                    'The explicit space must have its own selection rectangle',
              );
            } finally {
              calloc.free(coordinates);
              engine.closeTextPage(textPage);
            }
          } finally {
            api.FPDF_ClosePage(page);
          }
        } finally {
          api.FPDFFont_Close(font);
        }
      } finally {
        api.FPDF_CloseDocument(document);
      }
    },
    skip: unavailable ?? false,
  );
}
