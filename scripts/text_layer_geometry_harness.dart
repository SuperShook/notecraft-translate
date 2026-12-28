// Standalone validation of production Dart geometry and PDF writing.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../flutter_ocr/lib/ocr/rgb_image.dart';
import '../flutter_ocr/lib/ocr/text_layer_geometry.dart';
import '../flutter_ocr/lib/ocr/preprocess.dart';
import '../flutter_ocr/lib/ocr/det_postprocess.dart';
import '../flutter_ocr/lib/pdf/inject.dart';
import '../flutter_ocr/lib/pdf/layout.dart';
import '../flutter_ocr/lib/pdf/font_coverage.dart';
import '../flutter_ocr/lib/pdf/ttf_builder.dart' hide isCjkCodePoint;

class _UnequalMeter implements GlyphMeter {
  @override
  int width1000(String ch) => ch == '量' ? 500 : 1000;
  @override
  int get descent1000 => -140;
}

RgbImage readImage(Map<String, dynamic> row) => RgbImage(
  row['width'] as int, row['height'] as int, File(row['rgb'] as String).readAsBytesSync());
void check(bool value, String label) {
  if (!value) throw StateError(label);
}
void main(List<String> args) {
  if (args[0] == 'refine') {
    final rows = jsonDecode(File(args[1]).readAsStringSync()) as List;
    final result = <Object>[];
    for (final raw in rows) {
      final row = raw as Map<String, dynamic>;
      final image = readImage(row);
      final spans = row['spans'] as List;
      final refined = <Object>[];
      for (final s in spans) {
        final span = s as Map<String, dynamic>;
        final b = refineCjkTextLayerBox(image: image,
          bboxPx: (span['bbox_px'] as List).map((v) => (v as num).toDouble()).toList(),
          text: cleanSpanText(span['text'] as String));
        refined.add({...span, if (b != null) 'text_layer_bbox_px': b});
      }
      result.add({...row, 'spans': refined});
    }
    print(jsonEncode(result));
  } else if (args[0] == 'inject') {
    print(injectTextLayer(inputPath: args[1], spansJson: args[2], outputPath: args[3]));
  } else if (args[0] == 'det-preprocess') {
    final row = jsonDecode(File(args[1]).readAsStringSync()) as Map<String, dynamic>;
    final image = readImage(row);
    final plan = const DetPreprocess().plan(image.width, image.height);
    final tensor = image.resize(plan.capW, plan.capH).resize(plan.dstW, plan.dstH)
      .toCHWFloat([0.5, 0.5, 0.5], [0.5, 0.5, 0.5]);
    File(args[2]).writeAsBytesSync(tensor.buffer.asUint8List());
    print(jsonEncode({'capW': plan.capW, 'capH': plan.capH, 'dstW': plan.dstW,
      'dstH': plan.dstH, 'ratioW': plan.ratioW, 'ratioH': plan.ratioH}));
  } else if (args[0] == 'det-postprocess') {
    final bytes = File(args[1]).readAsBytesSync();
    final p = jsonDecode(File(args[2]).readAsStringSync()) as Map<String, dynamic>;
    final boxes = DetPostProcess()(Float32List.view(bytes.buffer, bytes.offsetInBytes),
      p['dstH'] as int, p['dstW'] as int, p['capW'] as int, p['capH'] as int);
    print(jsonEncode(boxes.map((b) => [for (var i = 0; i < b.points.length; i++)
      b.points[i] * (i.isEven ? p['ratioW'] as num : p['ratioH'] as num)]).toList()));
  } else if (args[0] == 'font') {
    final bytes = buildMinimalTtf(src: staticFontMetrics,
      codepoints: args[1].runes.toList(), includeMissingCodepoints: true);
    File(args[2]).writeAsBytesSync(bytes);
  } else if (args[0] == 'unit') {
    for (final pitch in [18, 24, 30]) {
      final width = 60 + 40 * pitch;
      final raster = RgbImage(width, 32, Uint8List(width * 32 * 3)
        ..fillRange(0, width * 32 * 3, 255));
      for (var i = 0; i < 40; i++) {
        for (var x = 32 + i * pitch; x < 28 + (i + 1) * pitch; x++) {
          for (var y = 5; y < 26; y++) raster.setPixel(x, y, 0, 0, 0);
        }
      }
      final measured = refineCjkTextLayerBox(image: raster,
        bboxPx: [31.5, 2, 31.5 + 40 * pitch * 0.9843, 30], text: '测' * 40);
      check(measured != null && (measured[0] - 30).abs() < 0.1 &&
        (measured[2] - 30 - 40 * pitch).abs() < 0.1, 'multiple pitches');
    }
    final image = RgbImage(1260, 32, Uint8List(1260 * 32 * 3)
      ..fillRange(0, 1260 * 32 * 3, 255));
    for (var i = 0; i < 40; i++) {
      for (var x = 32 + i * 30; x < 58 + i * 30; x++) {
        for (var y = 5; y < 26; y++) image.setPixel(x, y, 0, 0, 0);
      }
    }
    final b = refineCjkTextLayerBox(image: image,
      bboxPx: [31.5, 2, 1212.66, 30], text: '测' * 40);
    check(b != null && (b[0] - 30).abs() < 0.1 && (b[2] - 1230).abs() < 0.1,
      'measured pitch and origin');
    for (final n in [39, 41]) {
      check(refineCjkTextLayerBox(image: image, bboxPx: [30, 2, 1230, 30],
        text: '测' * n) == null, 'OCR count guard');
    }
    for (final text in ['hello proportional text', '测' * 11, '测' * 20 + ' ' + '测' * 19]) {
      check(refineCjkTextLayerBox(image: image, bboxPx: [30, 2, 1230, 30],
        text: text) == null, 'ineligible text guard');
    }
    final span = <String, dynamic>{'text': '测' * 40, 'bbox_px': [31.5, 2, 1212.66, 30],
      'text_layer_bbox_px': b};
    final placements = layoutSpan(span, dpi: 200, displayHeightPt: 100, meter: staticFontMetrics);
    for (var i = 0; i < placements.length; i++) {
      check((placements[i].xBu - (30 + i * 30) * 0.36).abs() < 0.04, 'layout coordinates');
    }
    span['text_layer_bbox_px'] = [double.nan, 0, 100, 10];
    final fallback = layoutSpan(span, dpi: 200, displayHeightPt: 100, meter: staticFontMetrics);
    check((fallback.first.xBu - 31.5 * 0.36).abs() < 1e-6, 'invalid metadata fallback, unequal font');
    final unequal = <String, dynamic>{'text': '测量' * 20,
      'bbox_px': [31.5, 2, 1212.66, 30], 'text_layer_bbox_px': b};
    final custom = layoutSpan(unequal, dpi: 200, displayHeightPt: 100, meter: _UnequalMeter());
    unequal.remove('text_layer_bbox_px');
    final original = layoutSpan(unequal, dpi: 200, displayHeightPt: 100, meter: _UnequalMeter());
    for (var i = 0; i < original.length; i++) {
      check(custom[i].xBu == original[i].xBu && custom[i].sizePt == original[i].sizePt,
        'unequal font must retain original geometry');
    }
    print('PASS: raster pitch, OCR count, eligibility, production layout, metadata fallback, unequal font');
  } else {
    throw ArgumentError('unknown command');
  }
}
