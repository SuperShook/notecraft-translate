import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/leader_rows.dart';
import 'package:flutter_ocr/ocr/onnx_ocr.dart' show OcrBox;

OcrBox _box(double x0, double y0, double x1, double y1, String t) => OcrBox(
      <double>[x0, y0, x1, y0, x1, y1, x0, y1],
      t,
      0.95,
    );

void main() {
  test('目录行三个碎片合并成一整行', () {
    // 实测自合成目录页 p0：第二章那行是 3 个碎片，同一基线
    //   '第二章'[160,383,262,426]  '材料与方法'[313,384,478,424]  '15'[1416,387,1462,426]
    final boxes = [
      _box(160, 383, 262, 426, '第二章'),
      _box(313, 384, 478, 424, '材料与方法'),
      _box(1416, 387, 1462, 426, '15'),
    ];
    final out = mergeLeaderFragments(boxes);
    expect(out.length, 1);
    expect(out.first.text, '第二章材料与方法15');
    expect(out.first.bbox[0], 160);
    expect(out.first.bbox[2], 1462);
  });

  test('只有两个碎片时不合并（保守，避免误伤两段并排正文）', () {
    // 实测：'第一章'[161,301,263,343] + '绪论'[315,302,387,341]，页码被 det 漏掉
    final boxes = [
      _box(161, 301, 263, 343, '第一章'),
      _box(315, 302, 387, 341, '绪论'),
    ];
    final out = mergeLeaderFragments(boxes);
    expect(out.length, 2);
  });

  test('正文两列不会被合并（碎片不足 3 个）', () {
    final boxes = [
      _box(60, 100, 300, 130, '左栏这一行文字比较长'),
      _box(340, 100, 580, 130, '右栏这一行文字也比较长'),
    ];
    final out = mergeLeaderFragments(boxes);
    expect(out.length, 2);
  });

  test('同基线的长文本不合并（超过 8 字判为正文）', () {
    final boxes = [
      _box(60, 100, 250, 130, '这一段是连续的正文内容'),
      _box(300, 101, 520, 131, '同一行的另一段正文内容'),
      _box(560, 100, 700, 130, '第三段正文内容'),
    ];
    final out = mergeLeaderFragments(boxes);
    expect(out.length, 3);
  });

  test('碎片之间没有大空隙时不合并', () {
    final boxes = [
      _box(100, 100, 160, 130, '甲'),
      _box(165, 100, 225, 130, '乙'),
      _box(230, 100, 290, 130, '丙'),
    ];
    final out = mergeLeaderFragments(boxes);
    expect(out.length, 3);
  });
}
