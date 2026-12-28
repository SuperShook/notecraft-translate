// 双书存档：按书 + 开关（同一本书开在两格时是否各记各的位置）。
//
// 用户 2026-12-18：默认关（共享一份位置）；开关打开才按 pane*2+col 槽各记各的。
// 这里钉住：键映射、读档走 rs（不是只读旧数组）、独立 EPUB 不再无条件清零。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final String host = File('lib/hybrid_main.dart').readAsStringSync();
  // dart format 会把长调用拆行；源码契约断言只关心代码结构，不关心换行。
  final String flat = host.replaceAll(RegExp(r'\s+'), ' ');

  test('存档键映射：开关关=按栏，开=按槽', () {
    final int a = host.indexOf('int _archiveKeyOfSlot(int slot) {');
    expect(a, greaterThanOrEqualTo(0));
    final String body = host.substring(a, host.indexOf('}', a) + 1);
    expect(body, contains('_sameBookSeparatePositions ? slot : col'));
  });

  test('写档按书记录：_viewStateJsonOf 从这本书的记录派生旧键 + rs', () {
    expect(host, contains('Map<String, Object?> _viewStateJsonOf(String bookKey, {required bool isPdf})'));
    expect(host, contains('_sameBookSeparatePositions ? rec.slot(i) : rec.slot(i % 2)'));
    expect(host, contains('data.addAll(_viewStateJsonOf(bookKey, isPdf: isPdf));'));
    expect(host, contains('data.addAll(_viewStateJsonOf(mainKey, isPdf: isPdf));'));
  });

  test('落盘只写活槽且按栏/槽同步，不再把主书四槽广播给所有书', () {
    expect(host, contains('List<int> _liveSlots()'));
    expect(host.contains('_syncReadingState(key, readerViewSlotIndexOf(p, c), isPdf: isPdf)'), isFalse);
    expect(flat, contains('_dualBook ? _paneBookKey(0) : notesBookKeyOf(_book)'));
  });

  test('读档 priority=rs，先按栏/槽、再退旧槽位', () {
    expect(host, contains('List<ReadingState?> _readStoredStatesForPane('));
    final int a = host.indexOf('List<ReadingState?> _readStoredStatesForPane(');
    final String body = host.substring(a, host.indexOf('Future<List<ReadingState?>?> _readPaneStoredStatesForBook(', a));
    expect(body, contains("dec['rs']"));
    expect(body, contains('_sameBookSeparatePositions'));
    expect(body, contains('<int>[own, c, other]'));
    expect(body, contains('<int>[c, own, other]'));
    expect(
      host,
      matches(RegExp(r'_readStoredStatesForPane\(\s*m,\s*p,\s*isPdf:\s*isPdf,?\s*\)')),
    );
  });

  test('三处分支都有存档守卫（_applyStoredStatesToSlots），且存档在换书同一帧写 _slots', () {
    expect(host.contains('_paneResetSuppressed'), isFalse);
    final int a = host.indexOf('Future<void> _loadBookIntoPane(int pane, DemoBook book) async {');
    final int b = host.indexOf('Future<void> _loadPdfOutlineOf(', a);
    final String body = host.substring(a, b);
    expect(body, contains('final List<ReadingState?>? stored = await _readPaneStoredStatesForBook('));
    // 读档严格只读：不能提前写 _slots（否则中间任何 _syncSlot 会把新书状态记到旧书名下）。
    expect(body.contains('_applyStoredStateToPane'), isFalse);
    final int indep = body.indexOf('_openEpubSourceFor(');
    expect(indep, greaterThan(0));
    final String tail = body.substring(indep);
    expect(tail, contains('_resetPaneSlotsForNewBook(p);'));
    expect(
      RegExp(
        r'if \(!_applyStoredStatesToSlots\(\s*p,\s*book\.key,\s*stored,\s*isPdf: book\.isPdf,?\s*\)\) \{',
      ).allMatches(body).length,
      3,
    );
    // 三处换书成功的 setState 里都要把该格两栏同步进新书
    expect(RegExp(r'_syncSlot\(readerViewSlotIndexOf\(p, 0\)\);').allMatches(body).length, 3);
  });

  test('开关在全局设置里有状态、有设置面板项、默认关', () {
    expect(host, contains('bool _sameBookSeparatePositions = false;'));
    expect(host, contains('_sameBookSeparatePositions = s.sameBookSeparatePositions;'));
    expect(host, contains('sameBookSeparatePositions: _sameBookSeparatePositions'));
    expect(host, contains('a.sameBookSeparatePositions == b.sameBookSeparatePositions'));
    expect(host, contains("'同一本书开在两格时各记各的位置'"));
  });
}
