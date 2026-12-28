// 第三批双书收尾：缺栏存档不清旧值、退出双书按保留书键同步、PDF 选区固定格+栏与超时、拖入父树稳定。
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

  test('存档缺一栏时新书该栏重置为默认，不继承旧书状态', () {
    final String apply = between('bool _applyStoredStatesToSlots(', 'Future<void> _mergeBookNotesRoot(');
    expect(apply, contains('if (st == null) {'));
    expect(apply, contains('_slots[slot] = const ReadingState();'));
    expect(RegExp(r'_slots\[slot\] = const ReadingState\(\);').allMatches(apply).length, 1);
  });

  test('退出双书保留右格：槽同步显式写保留书的键，不写旧左格书', () {
    final String exit = between('if (keepPane != 0) {', '// 提升后清空两格的格内拆分');
    expect(exit, contains('_syncReadingState(notesBookKeyOf(keep), dst, isPdf: keep.isPdf);'));
    final String retire = between('void _retirePaneIntoMain(DemoBook keep) {', '// ── 按书读写');
    expect(retire, contains('_syncReadingState(notesBookKeyOf(keep), dst, isPdf: keep.isPdf);'));
  });

  test('PDF 原生选区按格+栏固定所有者：重试不漂移，布局补喂只回目标槽，清退清四槽', () {
    expect(host, contains('int _pdfFeedCol = 0;'));
    final String set = between('void _pdfSetNativeRange(', 'void _pdfFeedRetry(');
    expect(set, contains('final int atCol = (col ?? _activeColOf(atPane)).clamp(0, 1);'));
    expect(set, contains('_pdfFeedCol == atCol'));
    expect(set, contains('if (_dualBook && _paneBookKey(p) != targetKey) continue;'));
    expect(set, contains('for (int c = 0; c < 2; c++) {'));
    expect(set, contains('_pdfFeedCol = atCol;'));
    final String retry = between('void _pdfFeedRetry(', 'void _pdfApplyRange(');
    expect(retry, contains('_pdfCtrls[_slotKey(_pdfFeedPane, _pdfFeedCol)]'));
    expect(retry.contains('_activeColOf(_pdfFeedPane)'), isFalse);
    final String params = between('layoutStrategy: HostPdfLayoutStrategy(', 'calculateCurrentPageNumber:');
    expect(params, contains('_pdfFeedPane == pane'));
    expect(params, contains('_pdfFeedCol == col'));
    expect(params, contains('feedToken != _pdfFeedToken'));
    final String clear = between('void _pdfClearNativeOwnerSelection(', '/// 这条标记属于哪一格');
    expect(clear, contains('for (int p = 0; p < 2; p++)'));
    expect(clear, contains('for (int c = 0; c < 2; c++)'));
    final String act = between('void _pdfActivatePane(int pane, int? col) {', '/// 清掉可能持有 pdfrx 原生选区');
    expect(act, contains('final int c = (col ?? _paneActiveCol[p]).clamp(0, 1);'));
  });

  test('笔记跳转等目标栏就绪；超时返回不写页号不选中', () {
    final String wait = between('Future<bool> _waitPdfSlotLayout(int pane, int col) async {', 'Future<void> _openNotesBookIfNeeded(');
    expect(wait, contains('return true;'));
    expect(wait, contains('Log.instance.warn(\'handle\', \'NOTE-JUMP wait timeout slot=\$slot\');'));
    expect(wait, contains('return false;'));
    final String open = between('Future<void> _openNotesBookIfNeeded(', '/// 点一条笔记 = 打开它指向的那本书');
    expect(open, contains('final bool ready = await _waitPdfSlotLayout(pane, noteCol);'));
    expect(open, contains('final bool ready = await _waitPdfSlotLayout(destPane, destCol);'));
    expect(RegExp(r'if \(!ready\) return;').allMatches(open).length, greaterThanOrEqualTo(2));
    expect(open.contains('final String slot = _slotKey(pane, 0);'), isFalse);
  });

  test('T02 点双书按钮在旁边弹出非模态选书浮层：主题色、可滚动、不自动装书', () {
    final String pick = between('Future<void> _pickSecondBook() async {', '/// 把 [book] 装进第 [pane] 格');
    expect(pick, contains("PICK-SECOND open pane=1"));
    expect(pick, contains('_dualPickerOpen = true;'));
    expect(pick.contains('_titleMenuPane = 1'), isFalse);
    final String pickCode = pick
        .split('\n')
        .where((String l) => !l.trimLeft().startsWith('//'))
        .join('\n');
    expect(pickCode.contains('showMenu'), isFalse);
    expect(pickCode.contains('_loadBookIntoPane(1'), isFalse);
    expect(host, contains('dualBookAnchorKey: _dualBtnKey,'));
    expect(host, contains('if (_dualPickerOpen)'));
    expect(host.contains('_dualPickerOpen && _dualBook'), isFalse, reason: '文件夹按钮单书也要能弹自己的列表');
    expect(host, contains('_dualBookPickerOverlay(c),'));
    final String overlay = between('Widget _dualBookPickerOverlay(Chrome c) {', '/// 悬浮的书籍列表');
    expect(overlay, contains('final GlobalKey anchorKey ='));
    expect(overlay, contains('_pickerFromOpenFile ? _openFileBtnKey : _dualBtnKey;'));
    expect(overlay, contains('anchorKey.currentContext?.findRenderObject()'));
    expect(overlay, contains('key: _dualPickerKey,'));
    expect(overlay, contains('constraints: BoxConstraints(maxHeight: maxH),'));
    expect(overlay, contains('Scrollbar('));
    expect(overlay, contains('controller: _dualPickerScroll,'));
    expect(overlay, contains('thumbVisibility: true,'));
    expect(overlay, contains('SingleChildScrollView('));
    expect(overlay, contains('color: c.panel,'));
    expect(overlay, contains('border: Border.all(color: c.line),'));
    expect(overlay, contains('_bookListRow(c, _pickerPane, b, leftKey, rightKey)'));
    expect(overlay, contains('if (_pickerFromOpenFile) _bookPickerImportRow(c),'));
    expect(overlay.contains("'选择书籍'"), isFalse);
    expect(overlay.contains("'选择右格书籍'"), isFalse);
    expect(overlay, contains("final String leftKey = _dualBook ? (_paneBooks[0]?.key ?? '') : _book.key;"));
    expect(overlay, contains("final String rightKey = _dualBook ? (_paneBooks[1]?.key ?? '') : '';"));
    expect(overlay, contains('final List<DemoBook> books = _notebookBooks;'));
    expect(overlay.contains('b.key != (_paneBooks[0]?.key ?? _book.key)'), isFalse,
        reason: '双书列表不能自动剔除已打开的书');
    final String pickOpen = host.substring(
      host.indexOf('Future<void> _openLibraryMenu() async {'),
      host.indexOf('Future<void> _pickSecondBook() async {'),
    );
    expect(pickOpen, contains('_pickerFromOpenFile = true;'));
    expect(pick, contains('_pickerFromOpenFile = false;'));
    final int rowAt = host.indexOf('Widget _bookListRow(');
    expect(rowAt, greaterThan(0));
    final String row = host.substring(rowAt, host.indexOf('/// 当前操作格的低辨识度焦点框', rowAt));
    expect(row, contains('_dualPickerOpen = false;'));
    expect(row, contains('unawaited(_loadBookIntoPane(pane, b));'));
    final String toggleTop = between('void _toggleDualBook() {', 'if (next) {');
    expect(toggleTop, contains('_dualPickerOpen = false;'));
    final String dismiss = between('void _dismissBookMenuDown(PointerDownEvent e) {', '/// 这个笔记本里的书');
    expect(dismiss, contains('if (_dualPickerOpen) {'));
    expect(dismiss, contains('_dualPickerKey.currentContext?.findRenderObject()'));
    final String shell = File('lib/reader/shell/shell_chrome.dart').readAsStringSync();
    expect(shell, contains('this.dualBookAnchorKey,'));
    expect(shell, contains('dualBookAnchorKey ?? const ValueKey<String>(\'dual-book\')'));
    // 用户澄清：不要放大工具栏按钮，要放大的是书单列表行（两个按钮的列表统一）。
    expect(shell.contains('large: true'), isFalse);
    expect(shell.contains('this.large = false'), isFalse);
    expect(row, contains('height: 44,'));
    expect(row, contains('fontSize: 14'));
    expect(row, contains('size: 18,'));
    final String importRow = between('Widget _bookPickerImportRow(Chrome c) {', 'Widget _bookListRow(');
    expect(importRow, contains('height: 44,'));
    expect(importRow, contains('fontSize: 14'));
  });

  test('拖入提示父树恒为 Stack；舞台外落点返回 -1 且不强行落书', () {
    final String at = between('int _dropPaneAt(Offset global) {', '/// 从磁盘挑一本本地书。');
    expect(at, contains('if (!_dualBook) return -1;'));
    expect(at, contains('if (l.dx < 0 ||'));
    expect(at, contains('return -1;'));
    expect(at.contains('_activePane.clamp(0, 1)'), isFalse);
    final String dt = between('return DropTarget(', 'child: ScrollConfiguration(');
    expect(dt, contains('if (_dualBook && pane < 0) {'));
    expect(dt, contains('_snack(\'请把文件拖到左窗格或右窗格\');'));
    final String dp = between('Widget _dualPane(Chrome c, int pane) {', '/// EPUB 舞台：不拆分就是一格满舞台');
    expect(dp, contains('return Stack('));
    expect(dp, contains('fit: StackFit.expand,'));
    expect(dp, contains('if (_dragging && _dropPane == pane)'));
    expect(dp.contains('return paneView;'), isFalse);
  });
}
