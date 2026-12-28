import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/pdf/text_spans.dart';
import 'package:flutter_ocr/toc/toc_parser.dart';

/// 端到端：从「我们自己 OCR 写出的文字层」里读 span，喂给自动识别。
/// 这就是产品里 findTocPages 的真实输入。
void main() {
  test('合成目录页：自动识别命中', () {
    const p = '../.tmp/abtest/MG_toc_textlayer.pdf';
    final spans = spansFromTextLayer(p, 0);
    print('[E2E] 目录页 span 数 = ' + spans.length.toString());
    for (final s in spans.take(6)) {
      print('[E2E]   ' + (s['text'] as String? ?? ''));
    }
    final pages = <Object?>[
      <String, Object?>{'spans': spans},
    ];
    final hits = findTocPages(pages);
    print('[E2E] findTocPages 结果 = ' + hits.toString());
    expect(hits, isNotEmpty);
  });

  test('中文正文页：不应被判成目录页', () {
    const p = '../.tmp/abtest/GD_zh_textlayer.pdf';
    final spans = spansFromTextLayer(p, 0);
    final pages = <Object?>[
      <String, Object?>{'spans': spans},
    ];
    final hits = findTocPages(pages);
    print('[E2E] 正文页 span 数 = ' +
        spans.length.toString() +
        '  findTocPages = ' +
        hits.toString());
    expect(hits, isEmpty);
  });
}
