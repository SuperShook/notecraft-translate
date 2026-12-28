import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/insert_image.dart';

/// 插入图片初始尺寸的规则测试（用户裁定 2026-11-06：上限 = 页面面积的 1/4，且绝不放大）。
void main() {
  // A4 页面（pt），常见落点。
  const Size a4 = Size(595, 842);
  const double maxArea = 595 * 842 * 0.25;

  group('fitInitialInsert', () {
    test('大图：等比缩到面积恰为上限，比例不变', () {
      final Size? s = fitInitialInsert(imgPx: const Size(3000, 2000), pagePt: a4);
      expect(s, isNotNull);
      expect(s!.width * s.height, closeTo(maxArea, 1e-6));
      expect(s.width / s.height, closeTo(3 / 2, 1e-9));
      // 换算后的原始面积是 2250×1500，必须被缩小而不是保持或放大。
      expect(s.width, lessThan(2250));
      expect(s.height, lessThan(1500));
    });

    test('小图：原尺寸显示，绝不放大', () {
      final Size? s = fitInitialInsert(imgPx: const Size(100, 80), pagePt: a4);
      expect(s, const Size(75, 60)); // 100×0.75, 80×0.75
      expect(s!.width, 75);
      expect(s.height, 60);
    });

    test('恰等边界：原尺寸返回，不做二次缩放', () {
      // 全是 2 的幂，浮点精确相等：自然面积 192×192 = 36864 = 384×384×0.25。
      final Size? s =
          fitInitialInsert(imgPx: const Size(256, 256), pagePt: const Size(384, 384));
      expect(s, const Size(192, 192));
      expect(s!.width, 192);
      expect(s.height, 192);
    });

    test('极端长条：仍等比、面积=上限、宽高比 40:1', () {
      final Size? s = fitInitialInsert(imgPx: const Size(4000, 100), pagePt: a4);
      expect(s, isNotNull);
      expect(s!.width * s.height, closeTo(maxArea, 1e-6));
      expect(s.width / s.height, closeTo(40.0, 1e-9));
    });

    test('非法输入一律 null', () {
      const List<Size> bad = <Size>[
        Size(0, 100),
        Size(100, 0),
        Size(-3000, 2000),
        Size(3000, -1),
        Size(double.nan, 2000),
        Size(3000, double.nan),
        Size(double.infinity, 2000),
        Size(3000, double.infinity),
      ];
      for (final Size b in bad) {
        expect(fitInitialInsert(imgPx: b, pagePt: a4), isNull,
            reason: 'imgPx=${b.width}×${b.height}');
      }
      const List<Size> badPage = <Size>[
        Size(0, 842),
        Size(595, 0),
        Size(-595, 842),
        Size(double.nan, 842),
        Size(595, double.infinity),
      ];
      for (final Size p in badPage) {
        expect(fitInitialInsert(imgPx: const Size(3000, 2000), pagePt: p), isNull,
            reason: 'pagePt=${p.width}×${p.height}');
      }
    });
  });
}
