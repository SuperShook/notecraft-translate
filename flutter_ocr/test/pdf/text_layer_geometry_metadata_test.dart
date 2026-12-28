import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/pdf/layout.dart';

class _Meter implements GlyphMeter {
  _Meter({this.unequal = false});
  final bool unequal;
  @override
  int width1000(String ch) => unequal && ch == '量' ? 500 : 1000;
  @override
  int get descent1000 => -140;
}

List<GlyphPlacement> place(Map<String, dynamic> span, {bool unequal = false}) =>
    layoutSpan(span, dpi: 200, displayHeightPt: 100,
        meter: _Meter(unequal: unequal));

void main() {
  test('valid metadata supplies measured advance without changing characters', () {
    final span = <String, dynamic>{
      'text': '测量' * 20,
      'bbox_px': [31.5, 2, 1212.66, 30],
      'text_layer_bbox_px': [30, 2, 1230, 30],
    };
    final glyphs = place(span);
    expect(glyphs.map((g) => g.ch).join(), span['text']);
    for (var i = 0; i < glyphs.length; i++) {
      expect(glyphs[i].xBu, closeTo((30 + 30 * i) * 0.36, 0.04));
    }
  });

  test('malformed metadata retains every original placement', () {
    final span = <String, dynamic>{
      'text': '测量' * 20, 'bboxPx': [31.5, 2, 1212.66, 30],
    };
    final original = place(span);
    for (final invalid in <Object>[
      [double.nan, 2, 1230, 30], [30, 2, double.infinity, 30],
      [30, 2, 1230], ['30', 2, 1230, 30], [1230, 2, 30, 30],
      [30, 30, 1230, 2], 'not a box',
    ]) {
      span['text_layer_bbox_px'] = invalid;
      final actual = place(span);
      expect(actual.length, original.length);
      for (var i = 0; i < actual.length; i++) {
        expect(actual[i].xBu, original[i].xBu);
        expect(actual[i].yBu, original[i].yBu);
        expect(actual[i].sizePt, original[i].sizePt);
      }
    }
  });

  test('unequal custom font advances retain original layout', () {
    final span = <String, dynamic>{
      'text': '测量' * 20, 'bbox_px': [31.5, 2, 1212.66, 30],
    };
    final original = place(span, unequal: true);
    span['text_layer_bbox_px'] = [30, 2, 1230, 30];
    final actual = place(span, unequal: true);
    for (var i = 0; i < actual.length; i++) {
      expect(actual[i].xBu, original[i].xBu);
      expect(actual[i].sizePt, original[i].sizePt);
    }
  });
}
