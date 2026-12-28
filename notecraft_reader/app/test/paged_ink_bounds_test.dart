import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

/// 用户的要求：「当笔迹超过页面范围时，断绝输入。只有后续的超链接笔可以豁免。」
void main() {
  const Size paper = Size(420, 630);

  test('纸内的点在范围内', () {
    expect(pagedInsidePaper(const Offset(10, 10), paper), isTrue);
    expect(pagedInsidePaper(const Offset(419, 629), paper), isTrue);
    expect(pagedInsidePaper(Offset.zero, paper), isTrue);
  });

  test('越界的点判为不在范围内（不是夹回去继续画）', () {
    expect(pagedInsidePaper(const Offset(-5, 100), paper), isFalse);
    expect(pagedInsidePaper(const Offset(425, 100), paper), isFalse);
    expect(pagedInsidePaper(const Offset(100, -5), paper), isFalse);
    expect(pagedInsidePaper(const Offset(100, 640), paper), isFalse);
  });

  test('零点几像素的抖动不算越界（否则笔在纸边会疯狂断笔）', () {
    expect(pagedInsidePaper(const Offset(-0.3, 100), paper), isTrue);
    expect(pagedInsidePaper(const Offset(420.3, 100), paper), isTrue);
  });

  test('量不到纸时放行 —— 拒绝一切输入比越界更难查', () {
    expect(pagedInsidePaper(const Offset(9999, 9999), Size.zero), isTrue);
    expect(pagedInsidePaper(const Offset(-9999, 0), const Size(double.infinity, 1)),
        isTrue);
  });

  test('超链接笔豁免越界；其余产墨工具越界即断', () {
    expect(pagedBreaksOnLeavingPaper(InkTool.link), isFalse,
        reason: '超链接本来就要能拖出纸外去连目标');
    for (final InkTool t in <InkTool>[
      InkTool.pen,
      InkTool.highlighter,
      InkTool.line,
      InkTool.rect,
      InkTool.oval,
      InkTool.lasso,
    ]) {
      expect(pagedBreaksOnLeavingPaper(t), isTrue, reason: '${t.name} 越界应断');
    }
  });
}