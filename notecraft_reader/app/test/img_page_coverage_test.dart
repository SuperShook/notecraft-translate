import 'dart:ui' show Rect, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/img_page_coverage.dart';

void main() {
  const Size page = Size(400, 600);

  test('整页扫描图（占满）算满页图', () {
    expect(imgCoversPage(const Rect.fromLTWH(0, 0, 400, 600), page), isTrue);
  });

  test('带 4% 白边的扫描图仍算满页图', () {
    expect(imgCoversPage(const Rect.fromLTWH(8, 12, 384, 576), page), isTrue);
  });

  test('正常插图（占一半）不算满页图', () {
    expect(imgCoversPage(const Rect.fromLTWH(40, 120, 320, 300), page), isFalse);
  });

  test('零面积与空页不误判', () {
    expect(imgCoversPage(Rect.zero, page), isFalse);
    expect(imgCoversPage(const Rect.fromLTWH(0, 0, 400, 600), Size.zero), isFalse);
  });

  test('阈值边界', () {
    // 0.85 × 400 × 600 = 204000；384×531=203904 差一点 -> false。
    expect(imgCoversPage(const Rect.fromLTWH(0, 0, 384, 531), page), isFalse);
    expect(imgCoversPage(const Rect.fromLTWH(0, 0, 384, 532), page), isTrue);
  });
}
