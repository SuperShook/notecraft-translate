// 页码列首位数字被吃掉时的「唯一解」修复（toc_parse_v2.dart 的
// _repairLossyPageNumbers）。只认「页码只增不减」：可疑读数补一个前导数字后
// 若能让序列重新单调，且候选唯一，才补；否则原值不动。
import 'package:flutter_ocr/toc/toc_parse_v2.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> span(String text, double x0, double y, double x1) =>
    <String, dynamic>{
      'text': text,
      'bbox_px': <double>[x0, y, x1, y + 20],
    };

/// 三行目录：标题片段 + 行尾页码片段（x 上留 12px 空隙，单栏）。
List<Map<String, dynamic>> rows(List<(String, String)> pairs) {
  final out = <Map<String, dynamic>>[];
  var y = 100.0;
  for (final p in pairs) {
    out.add(span(p.$1, 100, y, 500));
    out.add(span(p.$2, 512, y, 560));
    y += 40;
  }
  return out;
}

List<int?> pages(List<Map<String, dynamic>> spans) =>
    parseTocPageV2(spans).map((e) => e.printPage).toList();

void main() {
  test('中间读数比前一条小一个数量级：唯一解 50 -> 150', () {
    expect(
      pages(rows(<(String, String)>[
        ('第1章 概述', '135'),
        ('第2章 传导', '50'),
        ('第3章 递质', '180'),
      ])),
      <int?>[135, 150, 180],
    );
  });

  test('两个候选都能让序列单调：不补，保留原值', () {
    expect(
      pages(rows(<(String, String)>[
        ('第1章 概述', '135'),
        ('第2章 传导', '50'),
        ('第3章 递质', '282'),
      ])),
      <int?>[135, 50, 282],
    );
  });

  test('末位丢字（26 真值 262）：补前导数字无解，保留原值', () {
    expect(
      pages(rows(<(String, String)>[
        ('第1章 概述', '239'),
        ('第2章 传导', '26'),
        ('第3章 递质', '271'),
      ])),
      <int?>[239, 26, 271],
    );
  });

  test('单字符读数不参与（部/卷重排时页码本来会重新开始）', () {
    expect(
      pages(rows(<(String, String)>[
        ('第1章 概述', '100'),
        ('第2章 传导', '5'),
        ('第3章 递质', '120'),
      ])),
      <int?>[100, 5, 120],
    );
  });

  test('本来就单调的序列一字不改', () {
    expect(
      pages(rows(<(String, String)>[
        ('第1章 概述', '10'),
        ('第2章 传导', '120'),
        ('第3章 递质', '130'),
      ])),
      <int?>[10, 120, 130],
    );
  });
}
