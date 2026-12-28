import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_selection.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart';
import 'package:notecraft/reader/paged/pdf_mark_projection.dart';
import 'package:pdfrx/pdfrx.dart';

Uint8List _pdfWithLines(List<String> lines) {
  final List<String> obj = <String>[];
  final StringBuffer stream = StringBuffer('BT /F1 12 Tf 20 TL 40 720 Td ');
  for (final String l in lines) {
    stream.write('(' + l + ') Tj T* ');
  }
  stream.write('ET');
  obj.add('<< /Type /Catalog /Pages 2 0 R >>');
  obj.add('<< /Type /Pages /Kids [4 0 R] /Count 1 >>');
  obj.add('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
  obj.add(
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] '
    '/Resources << /Font << /F1 3 0 R >> >> /Contents 5 0 R >>',
  );
  obj.add(
    '<< /Length ' +
        stream.length.toString() +
        ' >>\nstream\n' +
        stream.toString() +
        '\nendstream',
  );
  final StringBuffer pdf = StringBuffer('%PDF-1.4\n');
  final List<int> offsets = <int>[0];
  for (var i = 0; i < obj.length; i++) {
    offsets.add(pdf.length);
    pdf.write((i + 1).toString() + ' 0 obj\n' + obj[i] + '\nendobj\n');
  }
  final int xref = pdf.length;
  pdf.write('xref\n0 ' + offsets.length.toString() + '\n0000000000 65535 f \n');
  for (final int off in offsets.skip(1)) {
    pdf.write(off.toString().padLeft(10, '0') + ' 00000 n \n');
  }
  pdf.write(
    'trailer\n<< /Size ' +
        offsets.length.toString() +
        ' /Root 1 0 R >>\nstartxref\n' +
        xref.toString() +
        '\n%%EOF\n',
  );
  return Uint8List.fromList(pdf.toString().codeUnits);
}

Future<PdfPageText> _pageText(Uint8List bytes) async {
  final PdfDocument doc = await PdfDocument.openData(
    bytes,
    sourceName: 'pmt-' + DateTime.now().microsecondsSinceEpoch.toString(),
    useProgressiveLoading: false,
  );
  try {
    return await doc.pages.first.loadStructuredText();
  } finally {
    doc.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
    await pdfrxInitialize();
  });

  test('PDF 摘录投影：按当前页 charRects 重算矩形；文字/矩形未变时返回同一对象', () async {
    final PdfPageText pt = await _pageText(
      _pdfWithLines(<String>[
        'alpha beta gamma delta',
        'epsilon zeta eta theta',
      ]),
    );
    const String phrase = 'beta gamma';
    final int a = pt.fullText.indexOf(phrase);
    expect(a, greaterThanOrEqualTo(0));
    final PagedMarkSegment seg = PagedMarkSegment(
      page: 0,
      rects: const <Rect>[],
      text: phrase,
      from: PagedTextHit(page: 0, itemIndex: 0, charOffset: a),
      to: PagedTextHit(page: 0, itemIndex: 0, charOffset: a + phrase.length),
    );
    final PagedMarkSegment out = projectPdfMarkSegment(seg, pt, 800)!;
    expect(out.rects, isNotEmpty);
    expect(out.rects, pdfRectsForCharRange(pt, a, a + phrase.length - 1, 800));
    expect(out.from!.charOffset, a);
    expect(out.to!.charOffset, a + phrase.length);
    expect(identical(projectPdfMarkSegment(out, pt, 800), out), isTrue);
  });

  test('PDF 摘录投影：换行重排后按文字找回摘录并重算矩形/字符锚点', () async {
    final PdfPageText ptA = await _pageText(
      _pdfWithLines(<String>[
        'alpha beta gamma delta',
        'epsilon zeta eta theta',
      ]),
    );
    final PdfPageText ptB = await _pageText(
      _pdfWithLines(<String>[
        'alpha beta',
        'gamma delta epsilon zeta',
        'eta theta',
      ]),
    );
    final int a0 = ptA.fullText.indexOf('delta');
    final int a1 = ptA.fullText.indexOf('epsilon') + 'epsilon'.length;
    final String recorded = ptA.fullText.substring(a0, a1);
    final PagedMarkSegment segA = PagedMarkSegment(
      page: 0,
      rects: pdfRectsForCharRange(ptA, a0, a1 - 1, 800),
      text: recorded,
      from: PagedTextHit(page: 0, itemIndex: 0, charOffset: a0),
      to: PagedTextHit(page: 0, itemIndex: 0, charOffset: a1),
    );
    final PagedMarkSegment proj = projectPdfMarkSegment(segA, ptB, 800)!;
    final int expA = ptB.fullText.indexOf('delta');
    final int expB = ptB.fullText.indexOf('epsilon') + 'epsilon'.length;
    expect(proj.from!.charOffset, expA);
    expect(proj.to!.charOffset, expB);
    expect(proj.rects, pdfRectsForCharRange(ptB, expA, expB - 1, 800));
    expect(proj.text, recorded);
    expect(identical(projectPdfMarkSegment(proj, ptB, 800), proj), isTrue);
  });

  test('PDF 摘录投影：新页找不到原摘录文字时不动（返回 null）；无端点也不动', () async {
    final PdfPageText pt = await _pageText(
      _pdfWithLines(<String>['only these words appear here']),
    );
    final PagedMarkSegment missing = PagedMarkSegment(
      page: 0,
      rects: <Rect>[Rect.fromLTWH(1, 2, 3, 4)],
      text: 'not present in page',
      from: const PagedTextHit(page: 0, itemIndex: 0, charOffset: 0),
      to: const PagedTextHit(page: 0, itemIndex: 0, charOffset: 5),
    );
    expect(projectPdfMarkSegment(missing, pt, 800), isNull);
    final PagedMarkSegment noEnds = PagedMarkSegment(
      page: 0,
      rects: <Rect>[Rect.fromLTWH(1, 2, 3, 4)],
      text: 'only',
    );
    expect(projectPdfMarkSegment(noEnds, pt, 800), isNull);
  });
}
