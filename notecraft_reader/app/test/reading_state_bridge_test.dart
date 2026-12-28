import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/state/reading_state.dart';
import 'package:notecraft/reader/state/reading_state_bridge.dart';

class _Arrays {
  _Arrays()
      : pdfPages = List<int>.filled(4, 0),
        epubPages = List<int>.filled(4, 0),
        zoomMul = List<double>.filled(4, 1.0),
        followsFit = List<bool>.filled(4, true),
        pdfDoc = List<Offset?>.filled(4, null),
        epubY = List<double?>.filled(4, null),
        pageAnchors = List<Offset?>.filled(4, null);

  final List<int> pdfPages;
  final List<int> epubPages;
  final List<double> zoomMul;
  final List<bool> followsFit;
  final List<Offset?> pdfDoc;
  final List<double?> epubY;
  final List<Offset?> pageAnchors;

  ReadingState read(int slot, {required bool isPdf}) => stateFromArrays(
        slot: slot,
        isPdf: isPdf,
        pdfPages: pdfPages,
        epubPages: epubPages,
        zoomMul: zoomMul,
        followsFit: followsFit,
        pdfDocAnchor: pdfDoc,
        epubAnchorY: epubY,
        pageAnchors: pageAnchors,
      );

  void write(ReadingState s, int slot, {required bool isPdf}) =>
      applyStateToArrays(
        state: s,
        slot: slot,
        isPdf: isPdf,
        pdfPages: pdfPages,
        epubPages: epubPages,
        zoomMul: zoomMul,
        followsFit: followsFit,
        pdfDocAnchor: pdfDoc,
        epubAnchorY: epubY,
        pageAnchors: pageAnchors,
      );

  String? mismatch(ReadingState s, int slot, {required bool isPdf}) =>
      stateMismatch(
        state: s,
        slot: slot,
        isPdf: isPdf,
        pdfPages: pdfPages,
        epubPages: epubPages,
        zoomMul: zoomMul,
        followsFit: followsFit,
        pdfDocAnchor: pdfDoc,
        epubAnchorY: epubY,
        pageAnchors: pageAnchors,
      );
}

void main() {
  group('数组 ↔ ReadingState 双向桥', () {
    test('EPUB：写进去再读出来一致', () {
      final _Arrays a = _Arrays();
      const ReadingState s =
          ReadingState(page: 12, anchorY: 345.5, zoom: 1.25, followsFit: false);
      a.write(s, 0, isPdf: false);
      expect(a.read(0, isPdf: false), s);
      expect(a.mismatch(s, 0, isPdf: false), isNull);
    });

    test('pageAnchor 优先于旧 anchorY/docAnchor 并可回写', () {
      final _Arrays a = _Arrays();
      const ReadingState s = ReadingState(
        page: 8,
        pageAnchor: Offset(12, 34),
        anchorY: 999,
        docAnchor: Offset(77, 88),
        zoom: 1.5,
        followsFit: false,
      );
      a.write(s, 1, isPdf: false);
      final ReadingState back = a.read(1, isPdf: false);
      expect(back.pageAnchor, const Offset(12, 34));
      expect(back.anchorY, 999);
      expect(back.docAnchor, const Offset(77, 88));
      expect(a.pageAnchors[1], const Offset(12, 34));
    });

    test('PDF：写进去再读出来一致', () {
      final _Arrays a = _Arrays();
      const ReadingState s = ReadingState(
          page: 7,
          pageAnchor: Offset(1, 2),
          docAnchor: Offset(10, 20),
          zoom: 2,
          followsFit: false);
      a.write(s, 2, isPdf: true);
      expect(a.read(2, isPdf: true), s);
      expect(a.mismatch(s, 2, isPdf: true), isNull);
    });

    test('只写目标槽：别的槽不受影响（这是"一本书一条"的关键）', () {
      final _Arrays a = _Arrays();
      a.write(const ReadingState(page: 5, pageAnchor: Offset(0, 25)), 0,
          isPdf: false);
      a.write(const ReadingState(page: 40, pageAnchor: Offset(0, 240)), 2,
          isPdf: false);
      expect(a.read(0, isPdf: false).page, 5);
      expect(a.read(0, isPdf: false).pageAnchor, const Offset(0, 25));
      expect(a.read(2, isPdf: false).page, 40);
      expect(a.read(2, isPdf: false).pageAnchor, const Offset(0, 240));
      expect(a.read(1, isPdf: false).page, 0);
      expect(a.read(1, isPdf: false).pageAnchor, isNull);
    });

    test('PDF 与 EPUB 的锚点互不污染', () {
      final _Arrays a = _Arrays();
      a.write(const ReadingState(page: 1, anchorY: 99), 0, isPdf: false);
      a.write(const ReadingState(page: 2, docAnchor: Offset(3, 4)), 0,
          isPdf: true);
      // 写 PDF 之后，EPUB 的 Y 被清掉（同一个槽只属于一种格式）
      expect(a.epubY[0], isNull);
      expect(a.pdfDoc[0], const Offset(3, 4));
    });

    test('mismatch 能报出不一致（双写期靠它发现漏改）', () {
      final _Arrays a = _Arrays();
      const ReadingState s = ReadingState(page: 9);
      // 故意只写一半：模拟"某条路径还在写旧槽"
      a.epubPages[1] = 3;
      final String? m = a.mismatch(s, 1, isPdf: false);
      expect(m, isNotNull);
      expect(m, contains('slot=1'));
    });

    test('越界槽号不崩', () {
      final _Arrays a = _Arrays();
      a.write(const ReadingState(page: 1), 99, isPdf: false);
      expect(a.read(99, isPdf: false).page, 0);
    });
  });
}
