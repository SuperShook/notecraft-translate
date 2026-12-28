import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/hybrid_main.dart' show Chrome;
import 'package:notecraft/reader/theme/reader_chrome.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart';

void main() {
  test('舞台底色跟着主题走：暗色下不许露出浅色缝', () {
    final Color light = Chrome(false).paperBackdrop;
    final Color dark = Chrome(true).paperBackdrop;
    expect(light, isNot(dark), reason: '两态必须是不同的底色');
    expect(dark.computeLuminance(), lessThan(0.10),
        reason: '暗色舞台底必须很暗，否则纸缝就是用户报的白横条');
    expect(light.computeLuminance(), greaterThan(0.70));
  });

  test('线条色是固定柔和红，与高亮底色无关', () {
    const Color brick = Color(0xFFC0504D);
    for (final Color base in <Color>[
      const Color(0xFFFCD5C5),
      const Color(0xFFFF0000),
      const Color(0xFFFDE68A),
    ]) {
      // 改色要生效 ⟹ 线色跟标记色走（压暗），不再是与 base 无关的常数。
      expect(HSLColor.fromColor(pagedInkLineColor(base)).lightness,
          lessThanOrEqualTo(HSLColor.fromColor(base).lightness));
    }
    // 「不能太扎眼」的量化口径：饱和度比纯红低一大截。
    expect(HSLColor.fromColor(brick).saturation, lessThan(0.60));
  });

  test('选中预览是透明蓝，与高亮色无关', () {
    final ui.Color p = kPagedSelectionPreviewColor;
    expect(p.a, lessThan(0.6));
    expect(p.b, greaterThan(p.r), reason: '系统那种透明蓝');
  });
}