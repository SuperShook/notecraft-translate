// PDF 页内图片对象：命中 / 去重的纯几何判据。
//
// 这一层不碰 pdfium，所以能在 test 里直接构数据。钉住四条会发生实际错误的规则：
//   1. 边界点算命中 —— 用户正好点在图片框线上，不能判「点空了」。
//   2. 嵌套取最内层 —— 整页底图 + 页内插图时，双击语义是里面那张。
//   3. 去重要按四边 ≤ 0.5pt —— image + SMask 是两条 rect 相同的对象，
//      不去重就会出现两层一模一样的「图」，双击后可能拿到蒙版那条。
//   4. 合并时保留原图字节 —— 蒙版那条通常没有字节，真图才有。

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/pdf_image_objects.dart';

const _outer = PdfImageObject(left: 0, top: 0, right: 200, bottom: 300, index: 0);
const _inner = PdfImageObject(left: 10, top: 20, right: 60, bottom: 80, index: 1);

void main() {
  group('pdfImageHitAt', () {
    test('single object is hit inside its rect', () {
      final hit = pdfImageHitAt(const [_outer], const Offset(100, 150));
      expect(hit, isNotNull);
      expect(hit!.index, 0);
    });

    test('point outside returns null', () {
      expect(pdfImageHitAt(const [_outer], const Offset(250, 150)), isNull);
      expect(pdfImageHitAt(const [_outer], const Offset(-1, 150)), isNull);
    });

    test('empty list returns null', () {
      expect(pdfImageHitAt(const [], Offset.zero), isNull);
    });

    test('point exactly on any edge counts as hit', () {
      const p = PdfImageObject(left: 10, top: 20, right: 60, bottom: 80, index: 0);
      for (final point in const [
        Offset(10, 20),
        Offset(60, 20),
        Offset(10, 80),
        Offset(60, 80),
        Offset(10, 50),
        Offset(35, 20),
        Offset(60, 50),
        Offset(35, 80),
      ]) {
        expect(pdfImageHitAt(const [p], point), isNotNull, reason: 'point $point should hit');
      }
    });

    test('nested rects pick the smallest (innermost)', () {
      final hit = pdfImageHitAt(const [_outer, _inner], const Offset(30, 40));
      expect(hit, isNotNull);
      expect(hit!.index, 1, reason: 'inner rect is smaller');
    });

    test('point only inside the outer picks the outer', () {
      final hit = pdfImageHitAt(const [_outer, _inner], const Offset(150, 200));
      expect(hit!.index, 0);
    });

    test('equal area tie picks the larger index (painted later, on top)', () {
      const a = PdfImageObject(left: 0, top: 0, right: 50, bottom: 50, index: 2);
      const b = PdfImageObject(left: 0, top: 0, right: 50, bottom: 50, index: 5);
      expect(pdfImageHitAt(const [a, b], const Offset(25, 25))!.index, 5);
      expect(pdfImageHitAt(const [b, a], const Offset(25, 25))!.index, 5);
    });
  });

  group('pdfImageObjectsDedup', () {
    test('identical rects collapse to one', () {
      const a = PdfImageObject(left: 10, top: 20, right: 60, bottom: 80, index: 0);
      const b = PdfImageObject(left: 10, top: 20, right: 60, bottom: 80, index: 1);
      expect(pdfImageObjectsDedup(const [a, b]).length, 1);
    });

    test('rects within 0.5pt collapse to one', () {
      const a = PdfImageObject(left: 10, top: 20, right: 60, bottom: 80, index: 0);
      const b = PdfImageObject(left: 10.5, top: 19.5, right: 59.5, bottom: 80.5, index: 1);
      expect(pdfImageObjectsDedup(const [a, b]).length, 1);
    });

    test('rects 0.6pt apart stay two', () {
      const a = PdfImageObject(left: 10, top: 20, right: 60, bottom: 80, index: 0);
      const b = PdfImageObject(left: 10.6, top: 20, right: 60, bottom: 80, index: 1);
      expect(pdfImageObjectsDedup(const [a, b]).length, 2);
    });

    test('merge keeps first rect/index and takes source bytes from the duplicate', () {
      final masked = PdfImageObject(
        left: 10,
        top: 20,
        right: 60,
        bottom: 80,
        index: 3,
        sourceBytes: Uint8List.fromList(const [1, 2, 3, 4]),
      );
      const mask = PdfImageObject(
        left: 10,
        top: 20,
        right: 60,
        bottom: 80,
        index: 4,
        pixelWidth: 8,
        pixelHeight: 8,
      );
      final merged = pdfImageObjectsDedup([mask, masked]);
      expect(merged.length, 1);
      expect(merged.single.index, 3, reason: 'lowest index wins');
      expect(merged.single.sourceBytes, Uint8List.fromList(const [1, 2, 3, 4]));
      expect(merged.single.hasSourceBytes, isTrue);

      final mergedReverse = pdfImageObjectsDedup([masked, mask]);
      expect(mergedReverse.single.sourceBytes, isNotNull, reason: 'bytes survive either order');
    });

    test('non-overlapping rects keep their original order', () {
      final out = pdfImageObjectsDedup(const [
        PdfImageObject(left: 0, top: 0, right: 10, bottom: 10, index: 0),
        PdfImageObject(left: 50, top: 50, right: 60, bottom: 60, index: 1),
        PdfImageObject(left: 0, top: 0, right: 10, bottom: 10, index: 2),
      ]);
      expect(out.length, 2);
      expect(out[0].left, 0);
      expect(out[1].left, 50);
    });
  });

  group('pdfImageObjectForPoint', () {
    test('dedup then hit returns one object, the one carrying source bytes', () {
      final objs = [
        const PdfImageObject(left: 0, top: 0, right: 200, bottom: 300, index: 0),
        const PdfImageObject(left: 10, top: 20, right: 60, bottom: 80, index: 1),
        PdfImageObject(
          left: 10,
          top: 20,
          right: 60,
          bottom: 80,
          index: 2,
          sourceBytes: Uint8List.fromList(const [9, 9]),
        ),
      ];
      final hit = pdfImageObjectForPoint(objs, const Offset(30, 40));
      expect(hit, isNotNull);
      expect(hit!.index, 1);
      expect(hit.sourceBytes, isNotNull);
      expect(hit.hasSourceBytes, isTrue);
    });

    test('empty list and miss both return null', () {
      expect(pdfImageObjectForPoint(const [], const Offset(1, 1)), isNull);
      expect(pdfImageObjectForPoint(const [_outer], const Offset(500, 500)), isNull);
    });
  });

  group('PdfImageRect', () {
    test('area/width/height/rect are derived from the four edges in top-left origin', () {
      const r = PdfImageRect(left: 10, top: 20, right: 60, bottom: 80);
      expect(r.width, 50);
      expect(r.height, 60);
      expect(r.area, 3000);
      expect(r.rect.left, 10);
      expect(r.rect.top, 20);
    });

    test('isApproxSame uses four-edge tolerance', () {
      const a = PdfImageRect(left: 0, top: 0, right: 10, bottom: 10);
      const b = PdfImageRect(left: 0.4, top: 0.4, right: 10.4, bottom: 10.4);
      const c = PdfImageRect(left: 0.6, top: 0, right: 10, bottom: 10);
      expect(a.isApproxSame(b), isTrue);
      expect(a.isApproxSame(c), isFalse);
    });
  });
}
