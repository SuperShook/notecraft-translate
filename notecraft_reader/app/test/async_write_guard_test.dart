// 第二批异步迟到写回保护：换格书代次/退出取消、旧 PDF 目录身份、字号重排槽所有者。
// 2026-12-21 审计与代码契约：旧请求完成不得覆盖新书/新格，也不得把旧书页码写进新书。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final String host = File('lib/hybrid_main.dart').readAsStringSync();
  final String flat = host.replaceAll(RegExp(r'\s+'), ' ');

  String between(String a, String b) {
    final int ai = host.indexOf(a);
    expect(ai, greaterThanOrEqualTo(0), reason: 'missing: $a');
    final int bi = host.indexOf(b, ai + a.length);
    expect(bi, greaterThan(ai), reason: 'missing: $b');
    return host.substring(ai, bi);
  }

  test('按格换书有请求代次，进退双书作废在途请求', () {
    expect(host, contains('final List<int> _paneLoadSeq = <int>[0, 0];'));
    expect(host, contains('bool _paneLoadCurrent(int pane, int seq) =>'));
    final String toggle = between('void _toggleDualBook() {', 'if (next) {');
    expect(toggle, contains('_paneLoadSeq[0]++;'));
    expect(toggle, contains('_paneLoadSeq[1]++;'));
    final String load = between('Future<void> _loadBookIntoPane(int pane, DemoBook book) async {', 'Future<void> _loadPdfOutlineOf(');
    expect(load, contains('final int loadSeq = ++_paneLoadSeq[p];'));
    expect(RegExp(r'if \(!_paneLoadCurrent\(p, loadSeq\)\) return;').allMatches(load).length, greaterThanOrEqualTo(3));
    expect(RegExp(r'if \(!_paneLoadCurrent\(p, loadSeq\)\) \{').allMatches(load).length, greaterThanOrEqualTo(4));
    // 拿到的 PDF 源若已过期，必须释放而不是提交。
    expect(RegExp(r'if \(!_paneLoadCurrent\(p, loadSeq\)\) \{ (?:src\.dispose\(\)|_disposeEpubSource\(src\)); return; \}').allMatches(flat).length, greaterThanOrEqualTo(4));
  });

  test('迟到的 PDF 目录只能写给仍在格里的同一个源', () {
    final String outline = between('Future<void> _loadPdfOutlineOf(', 'Future<void> _openBookMenu() async {');
    expect(outline, contains('final List<TocEntry> toc = await src.outline();'));
    expect(outline, contains('if (!identical(_pdfByPane[p], src)) return;'));
    final int guard = outline.indexOf('if (!identical(_pdfByPane[p], src)) return;');
    final int write = outline.indexOf('_pdfOutlineByPane[p] = toc;');
    expect(write, greaterThan(guard), reason: '先验源身份再写格目录');
  });

  test('字号重排只有最后一次能提交；旧槽所有者变了不写页号；未采用的新源被释放', () {
    final String re = between('Future<void> _relayoutEpubForFontSize() async {', '// ── 翻页');
    expect(re, contains('final int request = ++_fontRelayoutSeq;'));
    expect(RegExp(r'if \(!mounted \|\| request != _fontRelayoutSeq\)').allMatches(re).length, greaterThanOrEqualTo(3));
    expect(re, contains('final List<bool> slotStillOwned = <bool>['));
    final int guard = re.indexOf('if (!slotStillOwned[slot]) continue;');
    final int write = re.indexOf('_epubPages[slot] = page;');
    expect(guard, greaterThan(0));
    expect(write, greaterThan(guard), reason: '槽所有者变了不写页号');
    expect(re, contains('bool installedAny = false;'));
    expect(re, contains('if (installed) installedAny = true;'));
    expect(re, contains('if (!installed) {\n          e.value.dispose();\n          continue;\n        }'));
    // 旧写法无条件把所有旧源 dispose；新写法必须区分采用/未采用。
    expect(re.contains('for (final EpubBookSource o in swapped.keys) {'), isFalse);
    final String boot = between('Future<void> _boot({DemoBook? switchTo}) async {', '// **换书必须先摘掉钉住的表格浮窗**');
    expect(boot, contains('_fontRelayoutSeq++;'));
  });
}
