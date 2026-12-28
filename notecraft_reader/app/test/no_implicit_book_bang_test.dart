// 铁律 2.2 的机器可查形式：EPUB 渲染路径禁止对主书字段做非空断言（_epubBook!）。
//
// 实机崩溃（logs 2026-10-25 12:41）：双书 pane0 装另一本 EPUB，主书是别的格式，
// _pagedPaneBody 里 `_epubBook!.pageSizeAt(cur)` 直接空指针 ⟹ 界面灰屏。
// 渲染层必须按格显式取书（_epubOf(pane)），这个测试把那条老路钉死为非法。

import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('EPUB 渲染路径禁止 _epubBook! 非空断言（按格取书铁律）', () {
    final File f = File('lib/hybrid_main.dart');
    expect(f.existsSync(), isTrue, reason: '在 app/ 目录下跑');
    final List<String> lines = f.readAsLinesSync();
    final List<int> offenders = <int>[];
    for (int i = 0; i < lines.length; i++) {
      if (lines[i].contains('_epubBook!')) offenders.add(i + 1);
    }
    expect(offenders, isEmpty,
        reason: '渲染路径出现 _epubBook! —— 双书下主书可能为空/不是这一格的书，'
    );
  });
}