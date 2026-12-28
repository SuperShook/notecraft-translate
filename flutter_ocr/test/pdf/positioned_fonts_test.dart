import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdf;
import 'package:flutter_ocr/pdf/font_coverage.dart';
import 'package:flutter_ocr/pdf/pdfium_ffi.dart';
import 'package:flutter_ocr/pdf/positioned_fonts.dart';
import 'package:flutter_ocr/pdf/text_layer.dart';
import 'package:flutter_test/flutter_test.dart';

void withLine(Map<String, dynamic> span,
    void Function(PdfiumFfi, pdf.FPDF_TEXTPAGE, PositionedFontPool) verify) {
  final engine = PdfiumFfi.instance;
  engine.initLibrary();
  final api = engine.api;
  final doc = api.FPDF_CreateNewDocument();
  final page = api.FPDFPage_New(doc, 0, 800, 400);
  api.FPDF_ClosePage(page);
  final pool = PositionedFontPool(engine, doc);
  try {
    pool.prepare([span], staticFontMetrics, automatic: true, warnings: []);
    final result = stampPageSpans(pdfium: engine, document: doc, font: nullptr,
      metrics: staticFontMetrics, positionedFonts: pool.spans,
      pageSpans: {'page_index': 0, 'media_box': [0, 0, 800, 400],
        'source': {'dpi': 72}, 'spans': [span]});
    expect(result.written, 1);
    final loaded = api.FPDF_LoadPage(doc, 0);
    final text = api.FPDFText_LoadPage(loaded);
    try {
      expect(api.FPDFPage_CountObjects(loaded), 1);
      verify(engine, text, pool);
    } finally { engine.closeTextPage(text); api.FPDF_ClosePage(loaded); }
  } finally { pool.close(); api.FPDF_CloseDocument(doc); }
}

void main() {
  String? unavailable;
  try { PdfiumFfi.instance.initLibrary(); } on Object catch (e) { unavailable = e.toString(); }
  test('one line preserves Unicode with half/full D, independent ink and a space', () {
    final span = <String, dynamic>{'text': 'D D损', 'bbox_px': [30, 30, 90, 50],
      'text_layer_horizontal': {'schema': 'ocrpdf.horizontal/1', 'text': 'D D损',
        'origin_px': 30, 'pitch_px': 20, 'advances1000': [500, 500, 1000, 1000],
        'ink_bounds1000': [null, null, null, [100, 900]]}};
    withLine(span, (engine, text, pool) {
      final api = engine.api;
      expect(api.FPDFText_CountChars(text), 4);
      expect([for (var i = 0; i < 4; i++) api.FPDFText_GetUnicode(text, i)], 'D D损'.runes.toList());
      final box = calloc<Double>(4);
      try {
        for (final entry in [(0, 30.0, 40.0), (1, 40.0, 50.0), (2, 50.0, 70.0), (3, 72.0, 88.0)]) {
          expect(api.FPDFText_GetCharBox(text, entry.$1, box, box + 1, box + 2, box + 3), 1);
          expect(box[0], closeTo(entry.$2, .02)); expect(box[1], closeTo(entry.$3, .02));
        }
        final y = (box[2] + box[3]) / 2;
        expect(api.FPDFText_GetCharIndexAtPos(text, 43, y, 0, 0), 1);
        expect(api.FPDFText_GetCharIndexAtPos(text, 70.5, y, 0, 0), -1);
        expect(api.FPDFText_GetCharIndexAtPos(text, 75, y, 0, 0), 3);
      } finally { calloc.free(box); }
      expect(pool.spans[span]!.charCodes[0], isNot(pool.spans[span]!.charCodes[2]));
      expect(pool.programs.single.glyphs, lessThanOrEqualTo(100));
      expect(pool.programs.single.bytes, lessThan(10240));
    });
  }, skip: unavailable ?? false);

  test('300 distinct Unicode characters share glyphs and bfchar chunks', () {
    final cps = [for (var i = 0; i < 300; i++) 0x4e00 + i];
    withLine({'text': String.fromCharCodes(cps), 'bbox_px': [30, 30, 750, 50]}, (engine, text, pool) {
      expect(engine.api.FPDFText_CountChars(text), cps.length);
      expect([for (var i = 0; i < cps.length; i++) engine.api.FPDFText_GetUnicode(text, i)], cps);
      expect(pool.programs.single.cids, 300);
      expect(pool.programs.single.glyphs, 2);
      expect(pool.programs.single.bytes, lessThan(10240));
    });
  }, skip: unavailable ?? false);

  test('stale occurrence metadata is ignored and supplementary Unicode is retained', () {
    final cps = 'D中😀'.runes.toList();
    withLine({'text': 'D中😀', 'bbox_px': [30, 30, 90, 50],
      'text_layer_horizontal': {'schema': 'ocrpdf.horizontal/1', 'text': 'another string',
        'origin_px': 300, 'pitch_px': 100, 'advances1000': [2000, 2000, 2000]}}, (engine, text, pool) {
      // PDFium exposes supplementary ToUnicode as UTF-16 code units.
      final count = engine.api.FPDFText_CountChars(text);
      expect(String.fromCharCodes([for (var i = 0; i < count; i++) engine.api.FPDFText_GetUnicode(text, i)]), String.fromCharCodes(cps));
      expect(pool.spans.values.single.originPx, isNull);
    });
  }, skip: unavailable ?? false);
}
