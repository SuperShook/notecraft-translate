import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_ocr/ocr/latin_spacing.dart';
import 'package:flutter_ocr/ocr/rgb_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  final fixture = Directory('../fixtures/latin-spacing');
  final png = img.decodePng(
    File('${fixture.path}/profiles.png').readAsBytesSync(),
  )!;
  final image = RgbImage(
    png.width,
    png.height,
    Uint8List.fromList(png.getBytes(order: img.ChannelOrder.rgb)),
  );
  final rows =
      (jsonDecode(File('${fixture.path}/profiles.json').readAsStringSync())
              as Map<String, dynamic>)['rows']
          as List;

  test('Independent printed serif/sans/monospace scans select advances', () {
    for (final row in rows) {
      expect(
        inferLatinSpacing(
          image: image,
          bboxPx: List<double>.from(row['bbox_px']),
          text: row['text'],
        ),
        row['expected'],
        reason: row['text'],
      );
    }
  });

  test(
    'Blank, clipped, repeated-space and mixed-script inputs keep baseline',
    () {
      final row = rows.first;
      final bbox = List<double>.from(row['bbox_px']);
      final blank = RgbImage(
        image.width,
        image.height,
        Uint8List(image.rgb.length)..fillRange(0, image.rgb.length, 255),
      );
      expect(
        inferLatinSpacing(image: blank, bboxPx: bbox, text: row['text']),
        isNull,
      );
      for (final text in [
        'DNA',
        '中英文 with three word spaces',
        'ＡＢＣ with three word spaces',
        'Bad  repeated spaces are table cells',
      ]) {
        expect(
          inferLatinSpacing(image: image, bboxPx: bbox, text: text),
          isNull,
        );
      }
      expect(
        inferLatinSpacing(
          image: image,
          bboxPx: [-100, -100, -50, -50],
          text: row['text'],
        ),
        isNull,
      );
      expect(
        inferLatinSpacing(
          image: image,
          bboxPx: [0, 0, double.nan, 20],
          text: row['text'],
        ),
        isNull,
      );
    },
  );

  test('Nearby small inline labels retain previous extraction spacing', () {
    final row = rows.first;
    final bbox = List<double>.from(row['bbox_px']);
    expect(
      inferLatinSpacing(
        image: image,
        bboxPx: bbox,
        text: row['text'],
        neighborBboxes: [
          [bbox[2] + 2, bbox[1] + 10, bbox[2] + 8, bbox[3] - 10],
        ],
      ),
      isNull,
    );
  });

  test('Weak page votes do not alternate font resources', () {
    final spans = <Map<String, dynamic>>[
      {'text_layer_spacing': 'serif'},
      {'text_layer_spacing': 'sans'},
    ];
    retainDominantLatinSpacing(spans);
    expect(spans.every((s) => !s.containsKey('text_layer_spacing')), isTrue);
    spans.addAll([
      for (var i = 0; i < 4; i++) {'text_layer_spacing': 'sans'},
    ]);
    spans.add({'text_layer_spacing': 'serif'});
    retainDominantLatinSpacing(spans);
    expect(spans.where((s) => s['text_layer_spacing'] == 'sans'), hasLength(4));
    expect(
      spans.where((s) => s.containsKey('text_layer_spacing')),
      hasLength(4),
    );
  });
}
