import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/notes/annotation_layout.dart';

void main() {
  group('批注框落位：不出界、不重叠、跟着高亮', () {
    test('互不重叠', () {
      final List<AnnotationPlacement> out = placeAnnotationBoxes(
        preferredCenters: <double>[100, 105, 110],
        heights: <double>[60, 60, 60],
        top: 0,
        bottom: 600,
      );
      expect(out.length, 3);
      final List<AnnotationPlacement> sorted = <AnnotationPlacement>[...out]
        ..sort((AnnotationPlacement a, AnnotationPlacement b) =>
            a.top.compareTo(b.top));
      for (int i = 1; i < sorted.length; i++) {
        expect(sorted[i].top, greaterThanOrEqualTo(sorted[i - 1].bottom));
      }
    });

    test('全部在上下边界内', () {
      final List<AnnotationPlacement> out = placeAnnotationBoxes(
        preferredCenters: <double>[560, 580],
        heights: <double>[80, 80],
        top: 0,
        bottom: 600,
      );
      for (final AnnotationPlacement p in out) {
        expect(p.top, greaterThanOrEqualTo(0));
        expect(p.bottom, lessThanOrEqualTo(600.5));
      }
    });

    test('理想位置被尊重（不重叠时几乎不动）', () {
      final List<AnnotationPlacement> out = placeAnnotationBoxes(
        preferredCenters: <double>[200],
        heights: <double>[60],
        top: 0,
        bottom: 600,
      );
      expect(out.single.top, closeTo(170, 0.01));
    });

    test('很多框挤在小空间：仍然全部可见且高度 > 0', () {
      final List<AnnotationPlacement> out = placeAnnotationBoxes(
        preferredCenters: List<double>.generate(8, (int i) => 50.0 + i * 10),
        heights: List<double>.filled(8, 100),
        top: 0,
        bottom: 300,
      );
      expect(out.length, 8);
      for (final AnnotationPlacement p in out) {
        expect(p.height, greaterThan(0));
        expect(p.top, greaterThanOrEqualTo(0));
        expect(p.bottom, lessThanOrEqualTo(301));
      }
    });

    test('空输入 → 空输出', () {
      expect(
          placeAnnotationBoxes(
              preferredCenters: <double>[],
              heights: <double>[],
              top: 0,
              bottom: 100),
          isEmpty);
    });
  });
}
