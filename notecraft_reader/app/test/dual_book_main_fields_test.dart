// 双书健壮性：主字段 = 左格；换主题/字号按槽；dispose 守卫；笔记跳转不走 _boot。
//
// 2026-12-20 实证：`_loadBookIntoPane(0,…)` 双书三个分支只写格表、不写主字段
// （_book/_epubBook/_pdf/...），左格换书后 `_book` 停在旧书 → `_epubPaged`、
// `_hasPagedMarkLayer`、`_dismissSelection` 等几十处判据错。
// 换主题/字号原来 `readerViewSlotIndexOf(i, 0)` 把 i 当 pane，得槽 0,2,2,2：
// 槽 1/3 丢、槽 2 被覆盖三次；`_epubJumpPaperY[i]` 也写错槽；换字号只重排主书。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final String host = File('lib/hybrid_main.dart').readAsStringSync();

  // 只检查代码行（注释里会提到旧写法 `readerViewSlotIndexOf(i, 0)`）。
  String codeOnly(String s) =>
      s.split('\n').where((String l) => !l.trimLeft().startsWith('//')).join('\n');

  String between(String a, String b) {
    final int ai = host.indexOf(a);
    expect(ai, greaterThanOrEqualTo(0), reason: 'missing: $a');
    final int bi = host.indexOf(b, ai + a.length);
    expect(bi, greaterThan(ai), reason: 'missing: $b');
    return host.substring(ai, bi);
  }

  test('主字段=左格：_mirrorPane0ToMain 在双书装载的三个分支都调用（p==0）', () {
    final String body = between(
      'Future<void> _loadBookIntoPane(int pane, DemoBook book) async {',
      'Future<void> _loadPdfOutlineOf(',
    );
    expect(
      RegExp(r'if \(p == 0\) _mirrorPane0ToMain\(book\);').allMatches(body).length,
      3,
      reason: 'PDF / 共享 EPUB / 独立 EPUB 三个分支都要镜像主字段',
    );
    final String mirror = between(
      'void _mirrorPane0ToMain(DemoBook book) {',
      'Future<void> _loadBookIntoPane(',
    );
    expect(mirror, contains('_book = book;'));
    expect(mirror, contains('_epubBook = _epubByPane[0];'));
    expect(mirror, contains('_epubPagedToc = _epubTocByPane[0];'));
    expect(mirror, contains('_pdf = _pdfByPane[0];'));
    expect(mirror, contains('_pdfBytes = _pdfBytesByPane[0];'));
    expect(mirror, contains('_pdfOutline = _pdfOutlineByPane[0];'));
    expect(mirror, contains('if (_pdf != null && !identical(_pdf, before)) _pdfDocEpoch++;'));
    expect(mirror, contains('_adoptCurrentBookKey(book);'));
  });

  test('共享 EPUB 分支：旧实例只释放无其他持有者的（与独立分支同一条）', () {
    final String body = between(
      'notesBookKeyOf(otherBook) == notesBookKeyOf(book)) {',
      'final EpubBookSource src = opening = await _openEpubSourceFor(',
    );
    expect(body, contains('final EpubBookSource? oldEpub = _epubByPane[p];'));
    expect(body, contains('final PdfBookSource? oldPdf = _pdfByPane[p];'));
    expect(body, contains('!identical(oldEpub, shared)'));
    expect(body, contains('!identical(oldEpub, _epubByPane[other])'));
    expect(body, contains('!identical(oldEpub, _epubBook)'));
    expect(body, contains('_disposeEpubSource(oldEpub);'));
    expect(body, contains('oldPdf.dispose();'));
  });

  test('左格 PDF 目录就绪后同步主目录（只认同一个 src）', () {
    final String o = between(
      'Future<void> _loadPdfOutlineOf(int pane, PdfBookSource src) async {',
      'Future<void> _openBookMenu() async {',
    );
    expect(o, contains('if (p == 0 && identical(_pdfByPane[0], src)) _pdfOutline = toc;'));
  });

  test('换主题：_prepareEpubTheme/_applyEpubSwap 逐槽（不再 0,2,2,2）', () {
    final String prep = between(
      'Future<_ThemeSwap?> _prepareEpubTheme(bool dark) async {',
      '/// 底部一条短提示',
    );
    expect(codeOnly(prep).contains('readerViewSlotIndexOf(i, 0)'), isFalse);
    expect(prep, contains('for (int slot = 0; slot < _epubPages.length; slot++)'));
    expect(prep, contains('final EpubBookSource? bOld = _epubOf(slot ~/ 2);'));
    expect(prep, contains('return _pageAt(slot).clamp(0, count - 1);'));
    final String swap = between(
      'void _applyEpubSwap(_ThemeSwap? prepared) {',
      '/// 「图片变暗」开关',
    );
    expect(codeOnly(swap).contains('readerViewSlotIndexOf(i, 0)'), isFalse);
    expect(swap, contains('_epubPages[slot] = prepared.pages[slot];'));
  });

  test('换字号：两本 EPUB 各自重排，逐槽锚点/页号/落点', () {
    final String f = between(
      'Future<void> _relayoutEpubForFontSize() async {',
      '// ── 翻页 ──',
    );
    expect(codeOnly(f).contains('readerViewSlotIndexOf(i, 0)'), isFalse);
    expect(f, contains('for (int pane = 0; pane < 2; pane++)'));
    expect(f, contains('for (final EpubBookSource o in live)'));
    expect(f, contains('EpubBookSource.reflowWith('));
    expect(f, contains('o.parsedBook,'));
    expect(f, contains('for (int slot = 0; slot < _epubPages.length; slot++) _epubOf(slot ~/ 2)'));
    expect(f, contains('_syncSlot(slot);'));
    expect(f, contains('if (top != null) _epubJumpPaperY[slot] = top;'));
    expect(f, contains("'RELAYOUT-ANCHOR slot='"));
    expect(f, contains('_pagedJumpTokens[i]++;'));
    expect(f, contains('for (final MapEntry<EpubBookSource, EpubBookSource> e in swapped.entries)'));
    expect(f, contains('e.value.dispose();'));
    expect(f, contains('_disposeEpubSource(e.key);'));
    expect(f, contains('for (final EpubBookSource fresh in installedFresh)'));
  });

  test('方案 A：双书「关」换右格并跳右格（左格永不动）；单书仍原地换书；不走 _boot', () {
    final String j = between(
      'final DemoBook chosen = target;',
      'await _ensureMarksLoadedFor(bk);',
    );
    expect(j, contains('int destPane = 0;'));
    expect(j, contains('if (_dualBook) {'));
    expect(j, contains('destPane = 1;'));
    expect(j, contains('await _loadBookIntoPane(1, chosen);'));
    expect(j, contains('_setActivePane(1);'));
    expect(j, contains('} else if (chosen.key != _book.key) {'));
    expect(j.contains('_loadBookIntoPane(0, chosen)'), isFalse);
    final String tail = between(
      'await _ensureMarksLoadedFor(bk);',
      '_restoreShotBoxFor(n, bk, shotRect);',
    );
    expect(tail, contains('final int destCol = _activeColOf(destPane);'));
    expect(tail, contains('await _goPdfPane(destPane, col: destCol);'));
    expect(tail, contains('_setEpubPage(atPageC, pane: destPane, col: destCol);'));
    expect(tail, contains('_dualBook ? destPane : null,'));
  });

  test('PDF 图片笔记渲染 future 按 key 复用（不再每次 build 新建 → 渲染死循环）', () {
    expect(host, contains('final Map<String, Future<Uint8List?>> _nativeImagePdfFutures ='));
    expect(host, contains('Future<Uint8List?> _nativeImagePdfFuture('));
    expect(host, contains('final Future<Uint8List?> f = _renderNativeImagePdf(ref, bookKey: bookKey);'));
    expect(host, contains('_nativeImagePdfFutures[key] = f;'));
    expect(host, contains('_nativeImagePdfFutures.remove(key);'));
    expect(
      RegExp(r'future: _nativeImagePdfFuture\(key, ref, n\.target\.bookKey\),')
          .allMatches(host)
          .length,
      2,
      reason: '详情区与缩略图两处都要复用 future',
    );
    expect(host, contains('_nativeImagePdfFutures.clear();'));
  });

  test('退出双书：保留左格路径也释放被丢格子的源并清空格表；两条路都清目录副本', () {
    final String exitBody = between(
      '// **被丢掉的右格那本书要释放**',
      '_setPaneInnerMode(1, null);',
    );
    expect(exitBody, contains('for (final EpubBookSource? s in <EpubBookSource?>['));
    expect(exitBody, contains('if (s != null && !identical(s, _epubBook)) _disposeEpubSource(s);'));
    expect(exitBody, contains('if (s != null && !identical(s, _pdf)) s.dispose();'));
    expect(exitBody, contains('_epubByPane[0] = null;'));
    expect(exitBody, contains('_pdfByPane[1] = null;'));
    final String retire = between('void _retirePaneIntoMain(DemoBook keep) {', '// ── 按书读写');
    expect(retire, contains('_pdfParams.clear();'));
    expect(retire, contains('_epubTocByPane[0] = const <TocEntry>[];'));
    expect(retire, contains('_pdfOutlineByPane[1] = const <TocEntry>[];'));
  });

  test('页码标签取活动格那本书的总数；预渲染接受任一格的实例', () {
    final String st = between('String _pagedStageLabel() {', '// ── 分页标记的选中态');
    expect(st, contains('_epubOf(_epubActiveIndex)?.pageCount'));
    final String pf = between('Future<void> _prefetchPages(', 'Future<void> ');
    expect(pf, contains('identical(_epubByPane[0], book)'));
    expect(pf, contains('identical(_epubByPane[1], book)'));
  });

  test('双书 PDF viewer 身份用每源序号（Expando），不跟全局 _pdfDocEpoch', () {
    expect(host, contains("final Expando<int> _pdfDualSerialMap = Expando<int>('pdfDualSerial');"));
    expect(host, contains('int _pdfDualSerialOf(PdfBookSource src) =>'));
    expect(host, contains('_pdfDualSerialMap[src] ??= ++_pdfDualSerialSeq;'));
    final String slotFn = between('Widget _pdfDualSlot(Chrome c, int pane, {int col = 0}) {', '// 单变量实验');
    expect(codeOnly(slotFn).contains('_pdfDocEpoch'), isFalse,
        reason: '双书 srcName 不许含全局 epoch：左格换书递增它会把右格 viewer 也重建');
    expect(slotFn, contains('_pdfDualSerialOf(srcForName)'));
  });

  test('换书/进退双书清掉视口尺寸与已应用倍率（防 goToPage 空断言）', () {
    expect(host, contains('void _resetPdfViewCaches(int pane) {'));
    expect(host, contains('_pdfViewSizes.remove(slot);'));
    expect(host, contains('_pdfAppliedZoom.remove(slot);'));
    final String load = between('Future<void> _loadBookIntoPane(int pane, DemoBook book) async {', 'Future<void> _loadPdfOutlineOf(');
    expect(RegExp(r'_resetPdfViewCaches\(p\);').allMatches(load).length, 3);
    final String td = between('void _toggleDualBook() {', 'unawaited(_flushBookData());');
    expect(td, contains('_resetPdfViewCaches(0);'));
    expect(td, contains('_resetPdfViewCaches(1);'));
  });

  test('跳页失败不许掐断调用方；等待循环要等布局（_pdfViewSizes 非空）', () {
    final String go = between('Future<void> _goPdfPane(int pane', '// ── 笔迹 ──');
    expect(go, contains('try {'));
    expect(go, contains('await ctrl.goToPage(pageNumber: page + 1, duration: Duration.zero);'));
    expect(go, contains('} catch (e) {'));
    expect(
      go,
      matches(RegExp(r"Log\.instance\.warn\(\s*'turn',\s*'goToPage failed target=")),
    );
    final String wait = between('Future<bool> _waitPdfSlotLayout(int pane, int col) async {', 'Future<void> _openNotesBookIfNeeded(');
    expect(wait, contains('if (c != null && c.isReady && _pdfViewSizes[slot] != null) return true;'));
    expect(wait, contains('Log.instance.warn(\'handle\', \'NOTE-JUMP wait timeout slot=\$slot\');'));
    expect(wait, contains('return false;'));
    final String open = between('Future<void> _openNotesBookIfNeeded(', '/// 点一条笔记 = 打开它指向的那本书');
    expect(open, contains('final bool ready = await _waitPdfSlotLayout(pane, noteCol);'));
    expect(open, contains('final bool ready = await _waitPdfSlotLayout(destPane, destCol);'));
    expect(RegExp(r'if \(!ready\) return;').allMatches(open).length, greaterThanOrEqualTo(2),
        reason: '超时未布局不写页号、不进入选中态');
  });
}
