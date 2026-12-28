// Four real defects regression tests (pure Dart, no pdfium/OCR).
import 'package:flutter_ocr/toc/toc.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _span(String text, double x0, double y0, double x1, double y1) =>
    <String, Object?>{'text': text, 'bbox_px': <double>[x0, y0, x1, y1]};

Map<String, Object?> _page(List<Object?> spans) => <String, Object?>{'spans': spans};

List<Object?> _tocLine(String title, String? num, double y) => <Object?>[
  _span(title, 100, y, 600, y + 30),
  if (num != null) _span(num, 840, y, 900, y + 30),
];

Map<String, Object?> _tocLikePage() {
  final spans = <Object?>[];
  for (var i = 0; i < 10; i++) {
    spans.addAll(_tocLine('1.' + (i + 1).toString() + ' sec', (10 + i).toString(), 300 + i * 60.0));
  }
  return _page(spans);
}

void main() {
  group('defect 1 keyword + geometry', () {
    test('english Contents page detected', () {
      final pages = <Object?>[
        _page(<Object?>[_span('Contents', 100, 100, 300, 140)]),
        _page(<Object?>[_span('1.1 Introduction', 100, 300, 900, 340)]),
      ];
      expect(findTocPages(pages).map((p) => p + 1).toList(), <int>[1]);
    });
    test('multi-language keywords', () {
      for (final kw in <String>['Sommaire', 'Inhalt', 'Index', 'Contents']) {
        final pages = <Object?>[_page(<Object?>[_span(kw, 100, 100, 300, 140)])];
        expect(findTocPages(pages), <int>[0], reason: kw);
      }
    });
    test('full-width U+3000 separator detected', () {
      final pages = <Object?>[_page(<Object?>[_span('mulu', 100, 100, 300, 140)])];
      pages[0] = _page(<Object?>[_span('\u76ee\u3000\u5f55', 100, 100, 300, 140)]);
      expect(findTocPages(pages), <int>[0]);
    });
    test('non-breaking space U+00A0 separator detected', () {
      final pages = <Object?>[_page(<Object?>[_span('\u76ee\u00A0\u5f55', 100, 100, 300, 140)])];
      expect(findTocPages(pages), <int>[0]);
    });
    test('geometry-only page detected without keyword', () {
      expect(findTocPages(<Object?>[_tocLikePage()]), <int>[0]);
    });
    test('contents substring inside a sentence is not a keyword', () {
      final pages = <Object?>[
        _page(<Object?>[_span('the contents of the book are here', 100, 100, 900, 140)]),
      ];
      expect(findTocPages(pages), isEmpty);
    });
  });
  group('defect 3 two-phase scan', () {
    test('TOC page beyond page 20 found by geometry', () {
      final pages = <Object?>[];
      for (var i = 0; i < 30; i++) {
        pages.add(_page(<Object?>[_span('body para ' + (i + 1).toString(), 100, 100 + i * 40, 900, 140 + i * 40)]));
      }
      pages[25] = _tocLikePage();
      expect(findTocPages(pages).map((p) => p + 1).toList(), <int>[26]);
    });
    test('maxScan still limits the scan', () {
      final pages = <Object?>[
        _page(<Object?>[_span('preface', 100, 100, 300, 140)]),
        _page(<Object?>[_span('Contents', 100, 100, 300, 140)]),
      ];
      expect(findTocPages(pages, maxScan: 1), isEmpty);
      expect(findTocPages(pages, maxScan: 2), <int>[1]);
    });
  });
  group('defect 2 page calibration', () {
    test('garbage readings in band do not corrupt the segment table', () {
      final pages = <Object?>[];
      for (var p = 1; p <= 20; p++) {
        final printed = p - 5;
        final cx = p.isOdd ? 900.0 : 100.0;
        pages.add(_page(<Object?>[
          _span('body', 100, 100, 900, 1800),
          _span('999', 500, 1820, 560, 1850),
          _span(printed.toString(), cx - 20, 1880, cx + 20, 1920),
        ]));
      }
      final segs = buildPageMapFromSpans(pages);
      expect(segs.length, 1);
      expect(segs.single.offset, 5);
    });
    test('folioMajorityOffset ignores a minority of garbage readings', () {
      final pages = <Object?>[];
      for (var p = 1; p <= 20; p++) {
        final printed = p - 7;
        final cx = p.isOdd ? 900.0 : 100.0;
        pages.add(_page(<Object?>[
          _span('body', 100, 100, 900, 1800),
          _span(printed.toString(), cx - 20, 1880, cx + 20, 1920),
        ]));
      }
      for (var p = 21; p <= 23; p++) {
        pages.add(_page(<Object?>[
          _span('body', 100, 100, 900, 1800),
          _span('9999', 500, 1880, 560, 1920),
        ]));
      }
      final f = folioMajorityOffset(pages);
      expect(f, isNotNull);
      expect(f!.offset, 7);
    });
    test('folioMajorityOffset can exclude pages', () {
      final pages = <Object?>[];
      for (var p = 1; p <= 6; p++) {
        final printed = p - 3;
        final cx = p.isOdd ? 900.0 : 100.0;
        pages.add(_page(<Object?>[_span(printed.toString(), cx - 20, 1880, cx + 20, 1920)]));
      }
      for (var p = 7; p <= 10; p++) {
        final printed = p - 7;
        final cx = p.isOdd ? 900.0 : 100.0;
        pages.add(_page(<Object?>[_span(printed.toString(), cx - 20, 1880, cx + 20, 1920)]));
      }
      expect(folioMajorityOffset(pages)!.offset, 3);
      expect(folioMajorityOffset(pages, excludePages: <int>[0, 1, 2, 3, 4, 5])!.offset, 7);
    });
  });
}
