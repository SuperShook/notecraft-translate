// 第 7 条生死验证：阅读器只认「一次调用能读到」的标记，也就是 pdfium 的
// FPDF_GetMetaText(document, "Producer")。本文件钉死：书签段 + 标记段两次增量
// 追加之后，pdfium 仍把文件当合法文档打开、Producer 读得到、页数与书签不变。
// 需要 pdfium（PDFIUM_DLL）；读不到时整组跳过，与 pdf_incremental_test 同规矩。
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter_ocr/pdf/ocrpdf_marker.dart';
import 'package:flutter_ocr/pdf/pdfium_ffi.dart';
import 'package:flutter_ocr/toc/outline_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_cos/pdf_cos.dart' as cos;
import 'package:pdf_document/pdf_document.dart' as pd;

Uint8List _pdf(List<String> bodies, {String trailerExtra = ''}) {
  final out = BytesBuilder(copy: false);
  out.add(ascii.encode('%PDF-1.7' + '\n'));
  final offsets = <int>[];
  for (var i = 0; i < bodies.length; i++) {
    offsets.add(out.length);
    out.add(ascii.encode((i + 1).toString() + ' 0 obj' + '\n' + bodies[i] + '\nendobj\n'));
  }
  final xrefAt = out.length;
  out.add(ascii.encode('xref\n0 ' + (bodies.length + 1).toString() + '\n'));
  out.add(ascii.encode('0000000000 65535 f \n'));
  for (final offset in offsets) {
    out.add(ascii.encode(offset.toString().padLeft(10, '0') + ' 00000 n \n'));
  }
  out.add(
    ascii.encode(
      'trailer\n<< /Size ' + (bodies.length + 1).toString() +
          ' /Root 1 0 R ' + trailerExtra + ' >>\nstartxref\n' +
          xrefAt.toString() + '\n%%EOF\n',
    ),
  );
  return out.takeBytes();
}

/// 3 页、两条书签、已有 /Info。
Uint8List _seed() => _pdf(<String>[
  '<< /Type /Catalog /Pages 2 0 R /Outlines 6 0 R >>',
  '<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 >>',
  for (var i = 0; i < 3; i++)
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 210 420] /Resources << >> >>',
  '<< /Type /Outlines /First 7 0 R /Last 8 0 R /Count 2 >>',
  '<< /Title (A) /Parent 6 0 R /Next 8 0 R /Dest [3 0 R /Fit] >>',
  '<< /Title (B) /Parent 6 0 R /Prev 7 0 R /Dest [4 0 R /Fit] >>',
  '<< /Producer (ForeignTool) >>',
], trailerExtra: '/Info 9 0 R');

String? _pdfiumUnavailable() {
  try {
    PdfiumFfi.instance.initLibrary();
    return null;
  } on Object catch (e) {
    return 'pdfium 不可用：' + e.toString();
  }
}

/// 阅读器渠道 1 的等价读法：FPDF_GetMetaText 读 Producer（UTF-16LE，去 BOM）。
String? _producerViaPdfium(String path) {
  final engine = PdfiumFfi.instance;
  engine.initLibrary();
  final api = engine.api;
  final native = path.toNativeUtf8();
  final tag = 'Producer'.toNativeUtf8();
  final doc = api.FPDF_LoadDocument(native.cast(), nullptr);
  try {
    expect(doc.address, isNot(0), reason: 'pdfium 打不开 ' + path);
    final need = api.FPDF_GetMetaText(doc, tag.cast(), nullptr, 0);
    if (need <= 0) return null;
    final buf = calloc<Uint8>(need);
    try {
      final written = api.FPDF_GetMetaText(doc, tag.cast(), buf.cast(), need);
      expect(written, greaterThan(0), reason: 'FPDF_GetMetaText 失败');
      final unit = buf.cast<Utf16>().toDartString(length: (need ~/ 2) - 1);
      return unit.startsWith('\uFEFF') ? unit.substring(1) : unit;
    } finally {
      calloc.free(buf);
    }
  } finally {
    if (doc.address != 0) api.FPDF_CloseDocument(doc);
    calloc.free(native);
    calloc.free(tag);
  }
}

String _writeTemp(Uint8List bytes, String name) {
  final dir = Directory.systemTemp.createTempSync('ocrpdf_marker_pdfium');
  final file = File(dir.path + Platform.pathSeparator + name);
  file.writeAsBytesSync(bytes);
  return file.path;
}

void main() {
  final skip = _pdfiumUnavailable();

  group('pdfium 眼里的 OCRPDF 标记', () {
    test('两段增量追加（书签段之后再来标记段）后仍打得开、页数书签不变', () {
      final marked = appendOcrpdfMarker(_seed(), illustrations: const <OcrpdfIllustration>[
        OcrpdfIllustration(page: 2, xref: 3, bbox: <double>[10, 20, 110, 120]),
      ]);
      final path = _writeTemp(marked, 'marked.pdf');
      final nodes = readOutline(path);
      expect(nodes.length, 2);
      expect(nodes.map((n) => n.title).toList(), <String>['A', 'B']);
      final engine = PdfiumFfi.instance;
      engine.initLibrary();
      final native = path.toNativeUtf8();
      final doc = engine.api.FPDF_LoadDocument(native.cast(), nullptr);
      try {
        expect(doc.address, isNot(0));
        expect(engine.api.FPDF_GetPageCount(doc), 3);
      } finally {
        if (doc.address != 0) engine.api.FPDF_CloseDocument(doc);
        calloc.free(native);
      }
    }, skip: skip);

    test('渠道 1：FPDF_GetMetaText(Producer) 读到含 OCRPDF 的合并值', () {
      final marked = appendOcrpdfMarker(_seed());
      final p = _producerViaPdfium(_writeTemp(marked, 'p1.pdf'));
      expect(p, isNotNull);
      expect(p, contains('OCRPDF'));
      expect(p, contains('ForeignTool'));
    }, skip: skip);

    test('未打标记的文件：Producer 读起来还是原值（不误报处理过）', () {
      final p = _producerViaPdfium(_writeTemp(_seed(), 'plain.pdf'));
      expect(p, isNotNull);
      expect(p, isNot(contains('OCRPDF')));
    }, skip: skip);

    test('渠道 2 佐证：pdfium 打开的同份文件，COS 里 Catalog /OCRPDF 也在', () {
      final marked = appendOcrpdfMarker(_seed(), backdrops: const <OcrpdfBackdrop>[
        OcrpdfBackdrop(page: 1, xref: 3),
      ]);
      _writeTemp(marked, 'p2.pdf');
      final doc = pd.PdfDocument.open(marked);
      final raw = doc.cos.catalog[kOcrpdfCatalogKey];
      final obj = raw is cos.CosReference ? doc.cos.resolve(raw) : raw;
      expect(obj, isA<cos.CosDictionary>());
      final m = obj as cos.CosDictionary;
      expect((m['Backdrops'] as cos.CosArray).items.length, 1);
    }, skip: skip);
  });
}