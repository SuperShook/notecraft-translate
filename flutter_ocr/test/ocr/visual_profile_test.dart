import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/rgb_image.dart';
import 'package:flutter_ocr/ocr/translate/visual_profile.dart';

RgbImage _fill(int w, int h, int r, int g, int b) {
  final img = RgbImage(w, h, Uint8List(w * h * 3));
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      img.setPixel(x, y, r, g, b);
    }
  }
  return img;
}

void main() {
  group('sampleBlockColors 视觉采样', () {
    test('白底黑字：背景白、文字黑', () {
      final img = _fill(200, 100, 255, 255, 255);
      for (var y = 40; y < 60; y++) {
        for (var x = 60; x < 160; x++) {
          img.setPixel(x, y, 0, 0, 0);
        }
      }
      final c = sampleBlockColors(img, const <double>[50, 30, 170, 70]);
      expect(c.backgroundRgb, 0xFFFFFF);
      expect(c.textRgb, 0x000000);
    });

    test('深底浅字：背景取暗色、文字取亮色（不是硬编码黑字）', () {
      final img = _fill(200, 100, 24, 24, 28);
      for (var y = 40; y < 60; y++) {
        for (var x = 60; x < 160; x++) {
          img.setPixel(x, y, 230, 230, 230);
        }
      }
      final c = sampleBlockColors(img, const <double>[50, 30, 170, 70]);
      final bgR = (c.backgroundRgb >> 16) & 0xFF;
      final txR = (c.textRgb >> 16) & 0xFF;
      expect(bgR, lessThan(48), reason: '背景应采样到深色');
      expect(txR, greaterThan(200), reason: '文字应采样到浅色');
    });

    test('均匀页/坏框：文字落到对比色；空框返回默认', () {
      final img = _fill(100, 100, 255, 255, 255);
      final c = sampleBlockColors(img, const <double>[10, 10, 90, 90]);
      expect(c.backgroundRgb, 0xFFFFFF);
      expect(c.textRgb, 0x000000, reason: '找不到异色像素 → 用对比色');
      expect(sampleBlockColors(img, const <double>[1, 2, 3]), kDefaultBlockColors);
    });
  });

  group('sampleBackgroundGrid 扫描页局部背景补丁', () {
    test('横向渐变：左列接近左边框外色、右列接近右边框外色（不是单色）', () {
      const w = 80, h = 60;
      final rgb = Uint8List(w * h * 3);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final i = (y * w + x) * 3;
          rgb[i] = x * 3;
          rgb[i + 1] = 100;
          rgb[i + 2] = 50;
        }
      }
      final img = RgbImage(w, h, rgb);
      final grid = sampleBackgroundGrid(img, const <double>[20, 20, 60, 40]);
      expect(grid, isNotNull);
      expect(grid!.length, 16);
      int rOf(int v) => (v >> 16) & 0xFF;
      int gOf(int v) => (v >> 8) & 0xFF;
      int bOf(int v) => v & 0xFF;
      expect(rOf(grid[0]), lessThan(95), reason: '左上格接近 x=20 的 r=60');
      expect(rOf(grid[3]), greaterThan(150), reason: '右上格接近 x=60 的 r=180');
      expect(rOf(grid[12]), lessThan(95));
      expect(rOf(grid[15]), greaterThan(150));
      expect(gOf(grid[0]), 100);
      expect(bOf(grid[0]), 50);
    });

    test('均匀页：各格都等于底色；整框在页外 -> null', () {
      final img = _fill(60, 40, 240, 232, 216);
      final grid = sampleBackgroundGrid(img, const <double>[10, 10, 50, 30]);
      expect(grid, isNotNull);
      for (final c in grid!) {
        expect((c >> 16) & 0xFF, 240);
        expect((c >> 8) & 0xFF, 232);
        expect(c & 0xFF, 216);
      }
      final tiny = RgbImage(10, 10, Uint8List(10 * 10 * 3));
      expect(sampleBackgroundGrid(tiny, const <double>[20, 20, 40, 40]), isNull);
    });
  });
}
