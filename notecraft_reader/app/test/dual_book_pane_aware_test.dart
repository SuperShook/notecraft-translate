// 双书完整性复查：主字段=左格之后，还有哪些判据仍按「主书」而不是「这一格的书」。
// 2026-12-20 复查发现并修复：本地文件导入 / 书单 / 笔记本书目、本地路径 PDF 进格、
// 字号门控、搜索跳页、TOC 导入、批注/选区色/缩放提交/方向键 等按格判格式。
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

  test('双书导入本地文件/拖入：不再改 _book + _boot（会拆掉左格源），按 pane 装载', () {
    expect(host, contains('Future<void> _pickFile({int? pane}) async {'));
    expect(host, contains('await _acceptLocalPath(f.name, f.path, pane: pane);'));
    final String acc = between('Future<void> _acceptLocalPath(String name, String path, {int? pane}) async {', 'Future<void> _acceptFile(');
    expect(acc, contains('if (_dualBook) {'));
    expect(acc, contains('await _loadBookIntoPane((pane ?? _activePane).clamp(0, 1), book);'));
    final String accf = between('Future<void> _acceptFile(String name, Uint8List bytes, {int? pane}) async {', '// ── 外壳');
    expect(accf, contains('if (_dualBook) {'));
    expect(accf, contains('await _loadBookIntoPane((pane ?? _activePane).clamp(0, 1), book);'));
    final String drop = between('Future<void> _dropFiles(List<XFile> files, {int? pane}) async {', 'Future<void> _acceptLocalPath(');
    expect(drop, contains('pane: pane ?? _activePane'));
    final String lib = between('Future<void> _openLibraryMenu() async {', 'Future<void> _pickSecondBook() async {');
    expect(lib, contains('OPEN-FILE-MENU open pane=\$pane'));
    expect(lib, contains('_pickerFromOpenFile = true;'));
    expect(lib, contains('_pickerPane = pane;'));
    expect(lib, contains('_dualPickerOpen = true;'));
    final String libCode = lib
        .split('\n')
        .where((String l) => !l.trimLeft().startsWith('//'))
        .join('\n');
    expect(libCode.contains('showMenu'), isFalse);
    expect(host, contains('_bookPickerImportRow(c)'));
    expect(host, contains('unawaited(_pickFile(pane: pane));'));
    final String obm = between('Future<void> _openBookMenu() async {', 'Widget _icon(');
    expect(obm, contains('await _pickFile(pane: _dualBook ? _activePane : null);'));
    expect(obm, contains('await _loadBookIntoPane(_activePane.clamp(0, 1), v);'));
  });

  test('双书 PDF 装格支持 localPath（openFile）；旧 rootBundle.load 只给内置/字节书', () {
    final String load = between('Future<void> _loadBookIntoPane(int pane, DemoBook book) async {', 'Future<void> _loadPdfOutlineOf(');
    expect(load, contains('final String? diskPath = book.localPath;'));
    expect(load, contains('? await PdfBookSource.openFile(diskPath, titleHint: book.title)'));
    expect(load, contains('? null'), reason: '本地路径书不再强制读字节');
  });

  test('_notebookBooks 收两格里的本地书（双书右格导入的书也列进书单/能跳转）', () {
    final String nb = between('List<DemoBook> get _notebookBooks {', '/// 文件夹按钮的二级菜单');
    expect(nb, contains('final List<DemoBook> out = <DemoBook>[...DemoBook.all];'));
    expect(nb, contains('add(_paneBooks[0]);'));
    expect(nb, contains('add(_paneBooks[1]);'));
    expect(nb, contains('add(_book);'));
  });

  test('字号：按「有没有活的 EPUB 实例」重排（左格 PDF、右格 EPUB 时也要重排）', () {
    final String fs = between('Future<void> _setFontSize(double v) async {', 'Future<void> _setReadingFont(');
    expect(fs, contains('if (_epubOf(0) != null || _epubOf(1) != null) {'));
    expect(fs.contains('if (_epubPaged && !_book.isPdf) {'), isFalse);
  });

  test('搜索跳页与 TOC 导入按活动格那本书（双书不再写进主书/左格）', () {
    final String j = between('void _jumpToBookPage(int page) {', '/// 笔记跳到它自己那条高亮所在的页。');
    expect(j, contains('final int pane = _activePane.clamp(0, 1);'));
    expect(j, contains('if (_isPdfPane(pane)) {'));
    expect(j, contains('_setEpubPage(page, pane: pane, col: _activeColOf(pane));'));
    final String imp = between('void _importTocToNotes() {', '/// 目录节点点击');
    expect(imp, contains('final int pane = _activePane.clamp(0, 1);'));
    expect(imp, contains('final String rootId = bookIdFor(notesBookKeyOf(_paneBookOf(pane)));'));
    expect(imp, contains('final String parentId = idStack.isEmpty ? rootId : idStack.last;'));
    final String impFlat = imp.replaceAll(RegExp(r'\s+'), ' ');
    expect(impFlat, contains('final List<TocEntry> src = _dualBook ? _pdfOutlineByPane[pane] : _pdfOutline;'));
    expect(impFlat, contains('_dualBook ? _epubTocByPane[pane] : _epubPagedToc;'));
  });

  test('双书拖入：按光标所在格显示提示并装进那一格（不再只看激活格）', () {
    expect(host, contains('int _dropPane = -1;'));
    expect(host, contains('int _dropPaneAt(Offset global) {'));
    final String at = between('int _dropPaneAt(Offset global) {', '/// 从磁盘挑一本本地书。');
    expect(at, contains('if (!_dualBook) return -1;'));
    expect(at, contains('_paneKeyOf(p).currentContext?.findRenderObject()'));
    expect(at, contains('if (r.contains(global)) return p;'));
    expect(at, contains('_splitRatio * 1000'));
    expect(at, contains('l.dx < stage.size.width * f ? 0 : 1'));
    expect(at, contains('if (l.dx < 0 ||'));
    expect(at.contains('return _activePane.clamp(0, 1);'), isFalse);
    expect(at, contains('return -1;'));
    final String dt = between('return DropTarget(', 'child: ScrollConfiguration(');
    expect(dt, contains('onDragEntered: (DropEventDetails d) {'));
    expect(dt, contains('_dropPane = _dualBook ? _dropPaneAt(d.globalPosition) : -1;'));
    expect(dt, contains('onDragUpdated: (DropEventDetails d) {'));
    expect(dt, contains('if (p != _dropPane) setState(() => _dropPane = p);'));
    expect(dt, contains('final int pane = _dualBook ? _dropPaneAt(d.globalPosition) : 0;'));
    expect(dt, contains('if (_dualBook && pane < 0) {'));
    expect(dt, contains("_snack('请把文件拖到左窗格或右窗格');"));
    expect(dt, contains('unawaited(_dropFiles(d.files, pane: pane));'));
    final String df = between('Future<void> _dropFiles(List<XFile> files, {int? pane}) async {', 'Future<void> _acceptLocalPath(');
    expect(df, contains('pane: pane ?? _activePane'));
    final String dp = between('Widget _dualPane(Chrome c, int pane) {', '/// EPUB 舞台：不拆分就是一格满舞台');
    expect(dp, contains('return Stack('));
    expect(dp, contains('fit: StackFit.expand,'));
    expect(dp, contains('if (_dragging && _dropPane == pane)'));
    expect(dp, contains('IgnorePointer(child: _dropPaneHint(c))'));
    expect(dp.contains('return paneView;'), isFalse, reason: '不能按拖入状态切换父树类型（会重挂 viewer）');
    expect(host, contains('if (_dragging && !_dualBook)'));
    expect(host, contains('Widget _dropPaneHint(Chrome c) {'));
  });

  test('其余按主书判格式的地方改成按格：批注/选区色/缩放提交/方向键/显示比例', () {
    expect(host, contains('final Rect? paper = _isPdfPane(pane)'));
    expect(host, contains('_isPdfPane(pane)\n                      ? (_pdfPaperOnStage(pane, col, p) ?? Rect.zero)'));
    expect(host, contains('final Rect? paperBox = _isPdfPane(boxPane)'));
    expect(host, contains('_activePaneIsPdf ? _scaleForBox(_pdfFocusBox) : _epubPaneScale;'));
    expect(host, contains('? _isPdfPane(_markPaneOf(_pagedSelectedMark!))'));
    expect(host, contains('if (!_isPdfPane(p.index)) p.committed = _epubPaneScaleFor(p.index);'));
    expect(
      RegExp(r'if \(!_isPdfPane\(_activePane\) &&').allMatches(host).length,
      greaterThanOrEqualTo(2),
      reason: '上下方向键两处',
    );
    expect(host, contains('final int annoPage = _activePaneIsPdf'));
    expect(host, contains('final double paperW = _activePaneIsPdf'));
  });
}
