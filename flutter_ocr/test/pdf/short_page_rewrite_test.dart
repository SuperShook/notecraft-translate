// R08：短页（OCR 本身只有几个字）连写两次，不能叠加。
//
// 旧行为是「已有字符数 > 25 才跳过」，所以 5 个字符的页每次都重写一遍，
// 对象和字体越攒越多。新行为是逐页「先删旧文字、再写新的」。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_ocr/pdf/inject.dart';
import 'package:flutter_ocr/pdf/text_spans.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late String input;
  late String spans;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('short_page_rewrite');
    input = dir.path + Platform.pathSeparator + 'in.pdf';
    spans = dir.path + Platform.pathSeparator + 'spans.json';
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('5 个字符的页连写两次，字符数保持 5', () {
    final blank = File('../fixtures/F1_p1.pdf');
    if (!blank.existsSync()) {
      markTestSkipped('缺少 fixtures/F1_p1.pdf');
      return;
    }
    blank.copySync(input);
    File(spans).writeAsStringSync(jsonEncode(<Map<String, dynamic>>[
      <String, dynamic>{
        'schema': 'ocrpdf.spans/1',
        'page_index': 0,
        'source': <String, dynamic>{'kind': 'pdf', 'dpi': 200},
        'media_box': <double>[0, 0, 595, 842],
        'rotation': 0,
        'display': <String, dynamic>{'width_pt': 595.0, 'height_pt': 842.0},
        'spans': <Map<String, dynamic>>[
          <String, dynamic>{
            'text': 'ABCDE',
            'bbox_px': <double>[100, 100, 200, 120],
          },
        ],
      },
    ]));

    final first = dir.path + Platform.pathSeparator + 'first.pdf';
    final second = dir.path + Platform.pathSeparator + 'second.pdf';

    injectTextLayer(inputPath: input, spansJson: spans, outputPath: first);
    final afterFirst = scanTextLayer(first).charCounts.fold<int>(0, (a, b) => a + b);
    expect(afterFirst, 5, reason: '第一次应当写入 5 个字符');

    injectTextLayer(inputPath: first, spansJson: spans, outputPath: second);
    final afterSecond =
        scanTextLayer(second).charCounts.fold<int>(0, (a, b) => a + b);
    expect(afterSecond, 5, reason: '重写而不是叠加：第二次仍然是 5 个字符');
  });

  test('replaceExistingText=false 时保留旧行为（有文字就跳过）', () {
    final blank = File('../fixtures/F1_p1.pdf');
    if (!blank.existsSync()) {
      markTestSkipped('缺少 fixtures/F1_p1.pdf');
      return;
    }
    blank.copySync(input);
    File(spans).writeAsStringSync(jsonEncode(<Map<String, dynamic>>[
      <String, dynamic>{
        'schema': 'ocrpdf.spans/1',
        'page_index': 0,
        'source': <String, dynamic>{'kind': 'pdf', 'dpi': 200},
        'media_box': <double>[0, 0, 595, 842],
        'rotation': 0,
        'display': <String, dynamic>{'width_pt': 595.0, 'height_pt': 842.0},
        'spans': <Map<String, dynamic>>[
          <String, dynamic>{
            'text': 'ABCDE',
            'bbox_px': <double>[100, 100, 200, 120],
          },
        ],
      },
    ]));

    final first = dir.path + Platform.pathSeparator + 'keep_first.pdf';
    final second = dir.path + Platform.pathSeparator + 'keep_second.pdf';

    injectTextLayer(inputPath: input, spansJson: spans, outputPath: first);
    final stats = injectTextLayer(
      inputPath: first,
      spansJson: spans,
      outputPath: second,
      replaceExistingText: false,
    );
    // 5 个字符低于阈值，所以仍然会写；这里只锁住「开关能透传」。
    expect(stats.pagesStamped + stats.pagesSkipped, 1);
  });
}
