import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/translated_book.dart';
import 'package:flutter_ocr/pdf/pdfium_ffi.dart';

List<int> _miniPdf({double w = 300, double h = 400}) {
  final List<String> objs = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${w} ${h}] >>',
  ];
  final BytesBuilder b = BytesBuilder();
  void w1(String s) => b.add(utf8.encode(s));
  w1('%PDF-1.4\n');
  final List<int> offsets = <int>[];
  for (var i = 0; i < objs.length; i++) {
    offsets.add(b.length);
    w1('${i + 1} 0 obj\n${objs[i]}\nendobj\n');
  }
  final int xrefPos = b.length;
  w1('xref\n0 ${objs.length + 1}\n');
  w1('0000000000 65535 f \n');
  for (final int off in offsets) {
    w1(off.toString().padLeft(10, '0') + ' 00000 n \n');
  }
  w1(
    'trailer\n<< /Size ${objs.length + 1} /Root 1 0 R >>\nstartxref\n${xrefPos}\n%%EOF\n',
  );
  return b.takeBytes();
}

void _expectPage(dynamic api, dynamic doc, int index, double w, double h) {
  final page = api.FPDF_LoadPage(doc, index);
  expect(page, isNot(nullptr), reason: 'page ${index} load');
  expect(api.FPDF_GetPageWidthF(page), closeTo(w, 1.0));
  expect(api.FPDF_GetPageHeightF(page), closeTo(h, 1.0));
  api.FPDF_ClosePage(page);
}

void main() {
  test('TranslatedBook：done 页导入单页 PDF、其余页空白占位（原页尺寸）', () {
    final Uint8List mini = Uint8List.fromList(_miniPdf(w: 300, h: 400));
    final TranslatedBook book = TranslatedBook(
      pageCount: 3,
      pageSizesPt: <List<double>>[
        <double>[612, 792],
        <double>[612, 792],
        <double>[612, 792],
      ],
    );
    expect(book.setPageBytes(1, mini), isTrue);
    expect(book.pageDone(1), isTrue);
    final Uint8List out = book.buildPdfBytes();
    expect(out.length, greaterThan(200));
    expect(String.fromCharCodes(out.take(5)), '%PDF-');

    PdfiumFfi.instance.initLibrary();
    final dynamic api = PdfiumFfi.instance.api;
    final Pointer<Uint8> buf = calloc<Uint8>(out.length);
    buf.asTypedList(out.length).setAll(0, out);
    final doc = api.FPDF_LoadMemDocument64(
      buf.cast<Void>(),
      out.length,
      nullptr,
    );
    expect(doc, isNot(nullptr));
    try {
      expect(api.FPDF_GetPageCount(doc), 3);
      _expectPage(api, doc, 0, 612, 792); // 占位页
      _expectPage(api, doc, 1, 300, 400); // done 页（导入的单页 PDF）
      _expectPage(api, doc, 2, 612, 792);
    } finally {
      api.FPDF_CloseDocument(doc);
      calloc.free(buf);
    }
  });

  test('TranslatedBook：skipped 页导入原页（保留原文）；pageSizesOfPdf 读尺寸', () {
    final Directory dir = Directory.systemTemp.createTempSync('nc_tb_');
    try {
      final File f = File('${dir.path}/mini.pdf');
      f.writeAsBytesSync(_miniPdf(w: 300, h: 400));
      final List<List<double>> sizes = TranslatedBook.pageSizesOfPdf(f.path);
      expect(sizes, hasLength(1));
      expect(sizes[0][0], closeTo(300, 1));
      expect(sizes[0][1], closeTo(400, 1));

      final TranslatedBook book = TranslatedBook(
        pageCount: 2,
        pageSizesPt: <List<double>>[
          <double>[612, 792],
          <double>[612, 792],
        ],
        originalPath: f.path,
      );
      expect(book.setSkipped(0), isTrue);
      final Uint8List out = book.buildPdfBytes();

      PdfiumFfi.instance.initLibrary();
      final dynamic api = PdfiumFfi.instance.api;
      final Pointer<Uint8> buf = calloc<Uint8>(out.length);
      buf.asTypedList(out.length).setAll(0, out);
      final doc = api.FPDF_LoadMemDocument64(
        buf.cast<Void>(),
        out.length,
        nullptr,
      );
      expect(doc, isNot(nullptr));
      try {
        expect(api.FPDF_GetPageCount(doc), 2);
        _expectPage(api, doc, 0, 300, 400); // skipped = 原页
        _expectPage(api, doc, 1, 612, 792); // 占位
      } finally {
        api.FPDF_CloseDocument(doc);
        calloc.free(buf);
      }
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test(
    'TranslatedBook isolate helpers：后台装配（占位页 + done 页）与 pageSizesOfPdfIsolated',
    () async {
      final Uint8List mini = Uint8List.fromList(_miniPdf(w: 300, h: 400));
      final Uint8List out = await buildTranslatedBookPdfIsolated(
        pageCount: 2,
        pageSizesPt: <List<double>>[
          <double>[612, 792],
          <double>[612, 792],
        ],
        pageBytes: <int, Uint8List>{1: mini},
        skipped: <int>{},
        originalPath: null,
      );
      expect(out.length, greaterThan(200));
      PdfiumFfi.instance.initLibrary();
      final dynamic api = PdfiumFfi.instance.api;
      final Pointer<Uint8> buf = calloc<Uint8>(out.length);
      buf.asTypedList(out.length).setAll(0, out);
      final doc = api.FPDF_LoadMemDocument64(
        buf.cast<Void>(),
        out.length,
        nullptr,
      );
      expect(doc, isNot(nullptr));
      try {
        expect(api.FPDF_GetPageCount(doc), 2);
        _expectPage(api, doc, 0, 612, 792);
        _expectPage(api, doc, 1, 300, 400);
      } finally {
        api.FPDF_CloseDocument(doc);
        calloc.free(buf);
      }
      final Directory dir = Directory.systemTemp.createTempSync('nc_tb_iso_');
      try {
        final File f = File('${dir.path}/mini.pdf');
        f.writeAsBytesSync(mini);
        final List<List<double>> sizes = await pageSizesOfPdfIsolated(f.path);
        expect(sizes, hasLength(1));
        expect(sizes[0][0], closeTo(300, 1));
      } finally {
        dir.deleteSync(recursive: true);
      }
    },
  );
}
