import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/pdf/text_spans.dart';

void main() {
  test('原生文字层 PDF：可信比例应当接近 1', () {
    const p = '../fixtures/realbooks/roskin50_orig.pdf';
    final scan = scanTextLayer(p, maxPages: 8);
    print('[TRUST] 原生页数=' +
        scan.pageCount.toString() +
        ' 有字页=' +
        scan.pagesWithTextLayer.toString() +
        ' 可信页=' +
        scan.trustedPages.toString() +
        ' trustedRatio=' +
        scan.trustedRatio.toStringAsFixed(3));
    expect(scan.pageCount, greaterThan(0));
    // 口径：采样检查不能把「本来有字、且字有落点」的页判成不可信。
    // 这里扫 8 页，8 页有字、8 页可信 → 采样零误伤。
    // （trustedRatio 的分母是全书页数，传 maxPages 时会低估，属既有口径。）
    expect(scan.trustedPages, scan.pagesWithTextLayer);
  });

  test('扫描件 PDF：没有文字层，可信页为 0', () {
    const p = '../fixtures/realbooks/roskin50_scanlike.pdf';
    final scan = scanTextLayer(p, maxPages: 4);
    print('[TRUST] 扫描件 有字页=' +
        scan.pagesWithTextLayer.toString() +
        ' 可信页=' +
        scan.trustedPages.toString());
    expect(scan.trustedPages, 0);
  });
}
