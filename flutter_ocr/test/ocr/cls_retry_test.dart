// test/ocr/cls_retry_test.dart
// cls 方向复核：候选筛选 + 采纳规则（纯函数）。
//
// 背景（S8 行距 2.0× 漏行 + v6 崩行）：cls 输入固定 48x192，正文行框宽高比常在
// 30-45，横向被压十几倍后偶尔被判成 180°（实测 logit 0.90-0.99）。v4 对倒置字
// 只给 0.46（空手而归，旧判据可救）；v6_small 对倒置乱码给 0.53-0.79 高分
// （癌病书 p50 整行只剩「众/-」），旧判据永不触发。现在凡被旋转的框都复核，
// 采纳权交给 clsRetryShouldAdopt 的置信度比较。
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/onnx_ocr.dart';

void main() {
  test('凡按 cls 转过 180° 的框都进复核（无论 rec 是否空手）', () {
    final texts = <String>['abc', '', '', 'de'];
    final rot = <bool>[true, true, false, false];
    expect(clsRetryCandidates(texts, rot), <int>[0, 1]);
  });

  test('未旋转的框永不进复核（绝大多数 span 逐位不变的前提）', () {
    expect(clsRetryCandidates(<String>['x', 'y'], <bool>[false, false]), isEmpty);
    expect(clsRetryCandidates(<String>['', ''], <bool>[false, true]), <int>[1]);
  });

  test('空页 / 长度不一致时不越界', () {
    expect(clsRetryCandidates(const <String>[], const <bool>[]), isEmpty);
    expect(clsRetryCandidates(<String>[''], <bool>[]), isEmpty);
    expect(clsRetryCandidates(<String>['', ''], <bool>[true]), <int>[0]);
  });

  test('采纳规则：v4 空手误旋 → 替换（与旧行为一致）', () {
    expect(clsRetryShouldAdopt(0.98, 0.0, 0.5), isTrue);
  });

  test('采纳规则：v6 高分乱码误旋 → 替换（旧判据救不到的那批）', () {
    expect(clsRetryShouldAdopt(0.99, 0.62, 0.5), isTrue);
    expect(clsRetryShouldAdopt(0.98, 0.79, 0.5), isTrue);
  });

  test('采纳规则：真倒置页保留旋转结果', () {
    // 旋转方向正确读数 0.92，原方向乱码 0.85：差 0.07 < margin 0.10 → 不换
    expect(clsRetryShouldAdopt(0.85, 0.92, 0.5), isFalse);
    // 原方向没过 textScore → 永不换
    expect(clsRetryShouldAdopt(0.45, 0.10, 0.5), isFalse);
  });

  test('采纳规则：margin 边界', () {
    expect(clsRetryShouldAdopt(0.60, 0.50, 0.5), isFalse); // 恰好 +0.10 不算明显
    expect(clsRetryShouldAdopt(0.61, 0.50, 0.5), isTrue);
  });
}
