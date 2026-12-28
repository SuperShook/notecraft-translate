import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/notes/annotation_layout.dart';

void main() {
  group('批注栏 x：贴纸不算舞台，且夹在舞台内', () {
    const Rect paper = Rect.fromLTWH(200, 0, 600, 900);
    const double stageW = 1200;
    const double railW = 160;

    test('右侧 = 纸右缘 + 8', () {
      expect(
        annotationRailX(
            right: true, paper: paper, stageWidth: stageW, railWidth: railW),
        closeTo(808, 0.01),
      );
    });

    test('左侧 = 纸左缘 - 栏宽 - 8', () {
      expect(
        annotationRailX(
            right: false, paper: paper, stageWidth: stageW, railWidth: railW),
        closeTo(32, 0.01),
      );
    });

    test('纸很靠右时右侧夹回舞台内', () {
      const Rect farRight = Rect.fromLTWH(900, 0, 280, 900);
      final double x = annotationRailX(
          right: true, paper: farRight, stageWidth: stageW, railWidth: railW);
      expect(x, lessThanOrEqualTo(stageW - railW - 6));
    });

    test('纸很靠左时左侧不小于 6', () {
      const Rect farLeft = Rect.fromLTWH(0, 0, 600, 900);
      final double x = annotationRailX(
          right: false, paper: farLeft, stageWidth: stageW, railWidth: railW);
      expect(x, greaterThanOrEqualTo(6));
    });

    test('量不到纸（首帧）退回舞台边缘', () {
      expect(
        annotationRailX(
            right: true,
            paper: Rect.zero,
            stageWidth: stageW,
            railWidth: railW),
        closeTo(stageW - railW - 6, 0.01),
      );
      expect(
        annotationRailX(
            right: false,
            paper: Rect.zero,
            stageWidth: stageW,
            railWidth: railW),
        6,
      );
    });
  });
}
