import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/ink_pad.dart';

PadStroke line(double y, {int n = 40, double w = 10}) {
  final PadStroke s = PadStroke(width: w, brush: 0);
  for (int i = 0; i < n; i++) {
    s.add(Offset(100 + i * 10.0, y), 0.8, 0.0, 0.0);
  }
  return s;
}

void main() {
  test('擦空白不计入', () {
    final List<PadStroke> list = <PadStroke>[line(100)];
    // 在远处擦
    final int hit = padApplyErase(list, const Offset(1000, 1000), 10, mask: true);
    expect(hit, 0);
    expect(list.length, 1);
    expect(list.first.erased.isEmpty, isTrue);
  });

  test('擦一笔的一部分：不删除', () {
    final List<PadStroke> list = <PadStroke>[line(100)];
    final int hit = padApplyErase(list, const Offset(150, 100), 10, mask: true);
    expect(hit, 1);
    expect(list.length, 1, reason: '只擦掉一小段，不该删整笔');
    expect(list.first.erased.length, 1);
    expect(padStrokeFullyErased(list.first), isFalse);
  });

  test('擦完整条：删掉笔迹', () {
    final List<PadStroke> list = <PadStroke>[line(100)];
    // 沿整条扫一遍
    for (int i = 0; i < 40; i++) {
      padApplyErase(list, Offset(100 + i * 10.0, 100), 10, mask: true);
    }
    expect(list.isEmpty, isTrue, reason: '整条被遮罩盖住就应该删掉');
  });

  test('整笔模式：命中即删', () {
    final List<PadStroke> list = <PadStroke>[line(100), line(200)];
    final int hit = padApplyErase(list, const Offset(150, 100), 10, mask: false);
    expect(hit, 1);
    expect(list.length, 1);
    expect(list.first.pts.first.dy, 200);
  });

  test('单笔点数上限：超上限后间距放大', () {
    final PadStroke s = PadStroke(width: 10, brush: 0);
    // 密集点：每 0.5px 一个，远小于 kMinStep
    for (int i = 0; i < 30000; i++) {
      s.add(Offset(100 + i * 0.5, 100), 0.8, 0.0, 0.0);
    }
    // kMinStep=1.2 时最多 ~12500 点；超软上限后间距放大，点数被压住
    expect(s.pts.length, lessThan(20000),
        reason: '点数不该无界增长');
  });
}
