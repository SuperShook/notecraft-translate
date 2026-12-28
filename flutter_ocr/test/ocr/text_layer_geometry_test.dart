import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/rgb_image.dart';
import 'package:flutter_ocr/ocr/text_layer_geometry.dart';

RgbImage lineImage({int count = 40, int pitch = 30}) {
  final width = 60 + count * pitch;
  final rgb = Uint8List(width * 32 * 3)..fillRange(0, width * 32 * 3, 255);
  final image = RgbImage(width, 32, rgb);
  for (var i = 0; i < count; i++) {
    for (var x = 30 + i * pitch + 2; x < 30 + (i + 1) * pitch - 2; x++) {
      for (var y = 5; y < 26; y++) image.setPixel(x, y, 0, 0, 0);
    }
  }
  return image;
}

void main() {
  test('measures character pitch from pixels instead of a global correction', () {
    for (final pitch in [18, 24, 30]) {
      final image = lineImage(pitch: pitch);
      final box = refineCjkTextLayerBox(
        image: image,
        bboxPx: [31.5, 2, 31.5 + 40 * pitch * 0.9843, 30],
        text: '测' * 40,
      );
      expect(box, isNotNull);
      expect(box![0], closeTo(30, 0.1));
      expect(box[2], closeTo(30 + 40 * pitch, 0.1));
      expect(box[1], 2);
      expect(box[3], 30);
    }
  });

  test('correct boxes remain at their measured grid', () {
    final box = refineCjkTextLayerBox(
      image: lineImage(), bboxPx: [30, 2, 1230, 30], text: '测' * 40,
    );
    expect(box, [30, 2, 1230, 30]);
  });

  test('does not extrapolate an OCR insertion or deletion into a wrong width', () {
    for (final count in [39, 41]) {
      expect(refineCjkTextLayerBox(
        image: lineImage(), bboxPx: [30, 2, 1230, 30], text: '测' * count,
      ), isNull);
    }
  });

  test('proportional text, spaces, short labels and invalid boxes fall back', () {
    final image = lineImage();
    for (final text in ['hello proportional text', '测' * 11, '测' * 20 + ' ' + '测' * 19,
      '测' * 20 + 'A' + '测' * 19]) {
      expect(refineCjkTextLayerBox(image: image,
        bboxPx: [30, 2, 1230, 30], text: text), isNull);
    }
    for (final box in <List<double>>[[30, 2, 1230], [double.nan, 2, 1230, 30],
      [1230, 2, 30, 30], [30, 30, 1230, 2], [30, 2, 1230, 100]]) {
      expect(refineCjkTextLayerBox(image: image, bboxPx: box, text: '测' * 40), isNull);
    }
  });

  test('blank or touching glyphs do not provide evidence of a grid', () {
    final blank = RgbImage(1300, 32, Uint8List(1300 * 32 * 3)
      ..fillRange(0, 1300 * 32 * 3, 255));
    final black = RgbImage(1300, 32, Uint8List(1300 * 32 * 3));
    for (final image in [blank, black]) {
      expect(refineCjkTextLayerBox(image: image,
        bboxPx: [30, 2, 1230, 30], text: '测' * 40), isNull);
    }
  });
}
