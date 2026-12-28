// R07：written==0 的页不能报成「已写入」。
//
// 零宽 bbox 会让 layoutSpan 全部返回空，一个字都写不进去；原来的统计仍然
// 把这类页算进 pagesStamped，用户看到「N 页写入」但选中什么都拿不到。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_ocr/pdf/inject.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late String input;
  late String spans;
  late String output;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('stamp_empty');
    input = dir.path + Platform.pathSeparator + 'in.pdf';
    spans = dir.path + Platform.pathSeparator + 'spans.json';
    output = dir.path + Platform.pathSeparator + 'out.pdf';
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('零宽 bbox 的页计进 pagesEmptyStamp，而不是当成写成功', () {
    // 用产品自带的空白页夹具：只要页数对得上，写层不需要真实扫描图。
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
            // 零宽：layoutSpan 排不出任何字符。
            'bbox_px': <double>[100, 100, 100, 120],
          },
        ],
      },
    ]));

    final stats = injectTextLayer(
      inputPath: input,
      spansJson: spans,
      outputPath: output,
    );

    expect(stats.pagesStamped, 1, reason: '仍然尝试了这一页');
    expect(stats.pagesEmptyStamp, 1, reason: '但一个字都没写进去');
    expect(
      stats.warnings.any((w) => w.contains('没有任何字符写入')),
      isTrue,
      reason: '必须留下可见的诊断',
    );
  });
}
