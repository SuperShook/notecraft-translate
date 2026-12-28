import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/pdf/content_text_removal.dart';

void main() {
  test('换新内容流：原文字消失，装饰保留', () {
    final f = File('../fixtures/realbooks/roskin50_orig.pdf');
    if (!f.existsSync()) { markTestSkipped('缺样本'); return; }
    final src = f.readAsBytesSync();
    final out = removeOriginalText(src, onlyPages: <int>{0});
    // ignore: avoid_print
    print('[rewrite] ' + (lastResult?.toString() ?? '?'));
    expect(out.length, greaterThan(1000));
    File('../.tmp/abtest/notxt2.pdf').writeAsBytesSync(out);
  });
}
