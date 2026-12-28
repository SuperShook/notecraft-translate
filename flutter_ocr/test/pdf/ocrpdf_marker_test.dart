// OCRPDF 文件级标记的生死验证：阅读器只能用 pdfium 的 FPDF_GetMetaText 读
// Producer、用 COS 读 Catalog /OCRPDF，所以必须钉死三件事——
//   1. 标记段追加在书签段之后，pdfium 仍把这份多段增量文件当合法文档打开；
//   2. Producer 能被 pdfium 一次读到（他们的渠道 1）；
//   3. Catalog /OCRPDF 清单读回条数 / 页号 / BBox 一致，且原有书签 / 页数不动。
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_ocr/pdf/ocrpdf_marker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_cos/pdf_cos.dart' as cos;
import 'package:pdf_document/pdf_document.dart' as pd;

Uint8List _pdf(List<String> bodies, {String trailerExtra = ''}) {
  final out = BytesBuilder(copy: false);
  out.add(ascii.encode('%PDF-1.7' + '\n'));
  final offsets = <int>[];
  for (var i = 0; i < bodies.length; i++) {
    offsets.add(out.length);
    out.add(
      ascii.encode((i + 1).toString() + ' 0 obj' + '\n' + bodies[i] + '\nendobj\n'),
    );
  }
  final xrefAt = out.length;
  out.add(ascii.encode('xref\n0 ' + (bodies.length + 1).toString() + '\n'));
  out.add(ascii.encode('0000000000 65535 f \n'));
  for (final offset in offsets) {
    out.add(ascii.encode(offset.toString().padLeft(10, '0') + ' 00000 n \n'));
  }
  out.add(
    ascii.encode(
      'trailer\n<< /Size ' +
          (bodies.length + 1).toString() +
          ' /Root 1 0 R ' + trailerExtra + ' >>\nstartxref\n' +
          xrefAt.toString() +
          '\n%%EOF\n',
    ),
  );
  return out.takeBytes();
}

/// 3 页、两条书签、**已有 /Info（Producer=ForeignTool）**。
Uint8List _withInfo() => _pdf(<String>[
  '<< /Type /Catalog /Pages 2 0 R /Outlines 6 0 R >>',
  '<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 >>',
  for (var i = 0; i < 3; i++)
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 210 420] /Resources << >> >>',
  '<< /Type /Outlines /First 7 0 R /Last 8 0 R /Count 2 >>',
  '<< /Title (A) /Parent 6 0 R /Next 8 0 R /Dest [3 0 R /Fit] >>',
  '<< /Title (B) /Parent 6 0 R /Prev 7 0 R /Dest [4 0 R /Fit] >>',
  '<< /Producer (ForeignTool) /CreationDate (D:20260101) >>',
], trailerExtra: '/Info 9 0 R');

cos.CosDictionary _markerOf(cos.CosDocument doc) {
  final raw = doc.catalog[kOcrpdfCatalogKey];
  final obj = raw is cos.CosReference ? doc.resolve(raw) : raw;
  return obj as cos.CosDictionary;
}

void main() {
  test('mergeOcrpdfProducer：保留出处、幂等、缺 Info 时直接给标记', () {
    expect(mergeOcrpdfProducer('ScannerX 2.1'), 'ScannerX 2.1; OCRPDF 1.0');
    expect(mergeOcrpdfProducer('ScannerX; OCRPDF 1.0'), 'ScannerX; OCRPDF 1.0');
    expect(mergeOcrpdfProducer(null), 'OCRPDF 1.0');
    expect(mergeOcrpdfProducer('   '), 'OCRPDF 1.0');
  });

  test('有 /Info 的输入：Producer 合并、其它键不动、trailer /Info 同号', () {
    final out = appendOcrpdfMarker(_withInfo(), illustrations: [
      const OcrpdfIllustration(page: 7, xref: 3, bbox: <double>[10, 20, 110, 120]),
    ]);
    final doc = pd.PdfDocument.open(out);
    expect(doc.info['Producer'], 'ForeignTool; OCRPDF 1.0');
    expect(doc.info['CreationDate'], 'D:20260101');
    expect(doc.pageCount, 3);
    expect(pd.PdfOutline.of(doc).items.length, 2);
    // 输入字节是输出的逐字节前缀（增量段只追加）
    final Uint8List src = _withInfo();
    for (var i = 0; i < src.length; i++) {
      expect(out[i], src[i], reason: 'byte $i changed');
    }
  });

  test('没有 /Info 的输入：新建 Info 并把 trailer /Info 指过去', () {
    final Uint8List src = _pdf(<String>[
      '<< /Type /Catalog /Pages 2 0 R >>',
      '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 210 420] /Resources << >> >>',
    ]);
    final out = appendOcrpdfMarker(src);
    final doc = pd.PdfDocument.open(out);
    expect(doc.info['Producer'], 'OCRPDF 1.0');
    expect(_markerOf(doc.cos)['Processed'], const cos.CosBoolean(true));
  });

  test('Catalog 清单读回：条数 / 页号 / XObject 号 / BBox 逐条一致', () {
    final out = appendOcrpdfMarker(
      _withInfo(),
      backdrops: const <OcrpdfBackdrop>[
        OcrpdfBackdrop(page: 1, xref: 3),
        OcrpdfBackdrop(page: 2, xref: 4),
      ],
      illustrations: const <OcrpdfIllustration>[
        OcrpdfIllustration(page: 1, xref: 5, bbox: <double>[9.5, 20.25, 100.0, 180.75]),
      ],
    );
    final doc = pd.PdfDocument.open(out);
    final cos.CosDictionary m = _markerOf(doc.cos);
    expect(m['Version'], const cos.CosInteger(1));
    expect(m['PageBase'], const cos.CosInteger(1));
    expect((m['CoordSystem'] as cos.CosName).value, 'BottomLeft');
    final List<cos.CosObject> bd = (m['Backdrops'] as cos.CosArray).items;
    expect(bd.length, 2);
    final cos.CosDictionary b0 = doc.cos.resolve(bd[0]) as cos.CosDictionary;
    expect(b0['Page'], const cos.CosInteger(1));
    expect((b0['XObject'] as cos.CosReference).objectNumber, 3);
    final List<cos.CosObject> il = (m['Illustrations'] as cos.CosArray).items;
    expect(il.length, 1);
    final cos.CosDictionary i0 = doc.cos.resolve(il[0]) as cos.CosDictionary;
    expect(i0['Page'], const cos.CosInteger(1));
    final List<double> box = <double>[
      for (final cos.CosObject o in (i0['BBox'] as cos.CosArray).items)
        (o is cos.CosReal ? o.value : (o as cos.CosInteger).value).toDouble(),
    ];
    expect(box.length, 4);
    expect(box[0], closeTo(9.5, 0.01));
    expect(box[3], closeTo(180.75, 0.01));
    expect(pd.PdfOutline.of(doc).items.length, 2);
  });

  test('重复调用不叠加、不把 Producer 拼长', () {
    final once = appendOcrpdfMarker(_withInfo(), backdrops: const <OcrpdfBackdrop>[
      OcrpdfBackdrop(page: 1, xref: 3),
    ]);
    final twice = appendOcrpdfMarker(once, backdrops: const <OcrpdfBackdrop>[
      OcrpdfBackdrop(page: 1, xref: 3),
    ]);
    final doc = pd.PdfDocument.open(twice);
    expect(doc.info['Producer'], 'ForeignTool; OCRPDF 1.0');
    expect((_markerOf(doc.cos)['Backdrops'] as cos.CosArray).items.length, 1);
  });
}