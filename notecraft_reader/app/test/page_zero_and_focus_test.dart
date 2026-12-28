import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';

/// 用户 2026-11-07 三问里的两条回归守卫：
///   1. EPUB 笔记的 target.page 恒 -1，别把它当「第 0 页」写进撤销提示；
///   2. 弹窗关掉后焦点要还给阅读区，否则方向键翻页失声（老毛病）。
String read(String rel) => File(rel).readAsStringSync();

void main() {
  test('撤销提示：没有页号就不带页号（EPUB 的 -1 不许算成第 0 页）', () {
    final String h = read('lib/hybrid_main.dart');
    expect(h.contains('pages: <int>{if (n.target.page >= 0) n.target.page},'),
        isTrue, reason: 'EPUB 的 target.page 恒 -1（notes_model.dart:123）');
    expect(h.contains('pages: <int>{n.target.page},'), isFalse,
        reason: '-1 + 1 = 0，提示条会写「第 0 页」');
    expect(h.contains('if (own != null && own >= 0) return own;'), isTrue,
        reason: '_pageOfNote 也不许把 -1 当页号');
  });

  test('提示条本身：pages 为空时笔记类动作不写页码', () {
    final String d = UndoAction(
      verb: '撤销',
      what: '调整截图框',
      pages: const <int>{},
      books: const <String>{},
      noteLabel: '行为三要素',
    ).describe(bookLabel: '福格行为模型');
    expect(d.contains('第'), isFalse, reason: '没有页号就别硬凑：$d');
    expect(d.contains('行为三要素'), isTrue);
  });

  test('弹窗关掉后把焦点还给阅读区（搜索/设置/边距/跳页/删除确认）', () {
    final String h = read('lib/hybrid_main.dart');
    expect('_readerFocus.requestFocus()'.allMatches(h).length, greaterThanOrEqualTo(8),
        reason: '三处旧回收点 + 五个弹窗各一处');
    for (final String fn in <String>[
      'Future<void> _openSearchDialog() async {',
      'Future<void> _showSettingsDialog() async {',
      'Future<void> _askMargin() async {',
      'Future<void> _askPdfPage() async {',
      'Future<void> _askEpubPage() async {',
    ]) {
      final int i = h.indexOf(fn);
      expect(i, greaterThan(0), reason: '函数名变了就同步这条守卫：$fn');
      // 函数体到下一个顶层成员为止（设置弹窗有上万字符，不能按固定窗口量）。
      int end = h.length;
      for (final String next in <String>[
        '\n  Future<',
        '\n  void ',
        '\n  Widget ',
        '\n  static ',
      ]) {
        final int k = h.indexOf(next, i + 1);
        if (k > i && k < end) end = k;
      }
      final int j = h.indexOf('if (mounted) _readerFocus.requestFocus();', i);
      expect(j, greaterThan(i), reason: '缺焦点回收：$fn');
      expect(j, lessThan(end), reason: '焦点回收要在这个函数里：$fn');
    }
  });
}