// 单书换书的保存顺序：先把旧书位置 flush 到旧书键，再把当前书切成新书。
// 2026-12-21 日志实证：选择 fogg 时 _openBookMenu 先 `_book = v` 再 `_boot()`，
// `_boot` 的 `_flushViewState` 于是用新书键同步/保存旧书的槽数组，fogg 被写成
// countries 的 288 页（STATE-MISMATCH book=fogg want=288 arrays=425）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final String host = File('lib/hybrid_main.dart').readAsStringSync();

  test('_boot 接收 switchTo，并在 flush 旧书之后才修改 _book', () {
    const String sig = 'Future<void> _boot({DemoBook? switchTo}) async {';
    final int a = host.indexOf(sig);
    expect(a, greaterThanOrEqualTo(0), reason: '_boot 必须接收目标书');
    final int b = host.indexOf('// **换书必须先摘掉钉住的表格浮窗**', a);
    expect(b, greaterThan(a));
    final String bootHead = host.substring(a, b);
    final int flush = bootHead.indexOf('await _flushBookData();');
    final int guard = bootHead.indexOf('if (switchTo != null && !identical(switchTo, _book)) {');
    final int write = bootHead.indexOf('setState(() => _book = switchTo);');
    expect(flush, greaterThanOrEqualTo(0));
    expect(guard, greaterThan(flush), reason: '旧书 flush 必须先于换 _book');
    expect(write, greaterThan(guard));
    expect(
      RegExp(r'setState\(\(\) => _book = switchTo\);').allMatches(bootHead).length,
      1,
    );
  });

  test('所有单书换书入口统一走 _boot(switchTo:)，不再提前改 _book', () {
    for (final String old in <String>[
      'setState(() => _book = chosen);',
      'setState(() => _book = next);',
      'setState(() => _book = v);',
      'setState(() => _book = DemoBook.byKey(arg));',
      'setState(() => _book = book);',
    ]) {
      expect(host.contains(old), isFalse, reason: '换书入口不能再先写 _book: $old');
    }
    for (final String call in <String>[
      'await _boot(switchTo: DemoBook.byKey(arg));', // 自动化脚本
      'await _boot(switchTo: next);', // NC_SWITCH
      'await _boot(switchTo: chosen);', // 跨书笔记 / 书单
      'await _boot(switchTo: v);', // 标签栏书单
      'await _boot(switchTo: book);', // 本地文件 / _loadBookIntoPane 单书分支
    ]) {
      expect(host, contains(call));
    }
    // 本地文件（PDF 路径 / EPUB 字节）与 _loadBookIntoPane 单书分支共三处。
    expect(
      RegExp(r'await _boot\(switchTo: book\);').allMatches(host).length,
      3,
    );
  });
}
