import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final String host = File('lib/hybrid_main.dart').readAsStringSync();

  test(
    'book switch unmounts old source before opening and uses its loading view',
    () {
      final int bootStart = host.indexOf('Future<void> _boot({DemoBook? switchTo}) async {');
      final int closeOld = host.indexOf('await _closeEpub();', bootStart);
      final int branch = host.indexOf('if (_book.isPdf) {', bootStart);
      expect(
        host.indexOf('_beginBookSwitchLoading(', bootStart),
        greaterThanOrEqualTo(bootStart),
      );
      expect(closeOld, greaterThanOrEqualTo(0));
      expect(
        branch,
        greaterThan(closeOld),
        reason: 'close prior EPUB before opening either file type',
      );
      expect(
        host.indexOf('_bookSwitchLoading', bootStart),
        greaterThanOrEqualTo(bootStart),
      );
      expect(host.indexOf('_loadingBookView(c)'), greaterThanOrEqualTo(0));
      expect(
        host.indexOf('Widget _loadingBookView(Chrome c)'),
        greaterThanOrEqualTo(0),
      );
      final int readerStart = host.indexOf('Widget _readerBody(Chrome c) {');
      final int toolsStart = host.indexOf('Widget _toolStrip()', readerStart);
      final String readerBody = host.substring(readerStart, toolsStart);
      expect(
        readerBody,
        contains(
          'TapRegion(groupId: kSelectionTapGroup, child: _notesPanel())',
        ),
      );
      expect(readerBody.indexOf('_bookSwitchLoading'), greaterThanOrEqualTo(0));
      expect(
        readerBody.indexOf('_loadingBookView(c)'),
        greaterThanOrEqualTo(0),
      );
      expect(
        readerBody.contains('KeyedSubtree(key: _tocKey, child: _epubToc(c))'),
        isTrue,
      );
      expect(host.contains('child: const SizedBox.expand()'), isTrue);
    },
  );

  test('book switch keeps notebook roots and defers mark projection until owner loads', () {
    final int bootStart = host.indexOf('Future<void> _boot({DemoBook? switchTo}) async {');
    final int bootEnd = host.indexOf('// ── 双书：按格', bootStart);
    final String boot = host.substring(bootStart, bootEnd);
    final int loadStart = host.indexOf(
      'Future<void> _loadBookData(int seq) async {',
    );
    final int loadEnd = host.indexOf('int _inkSignature()', loadStart);
    final String load = host.substring(loadStart, loadEnd);
    final int syncStart = host.indexOf('void _syncNotesIfNeeded() {');
    final int syncEnd = host.indexOf('void _togglePinNote(', syncStart);
    final String sync = host.substring(syncStart, syncEnd);
    final int paneStart = host.indexOf(
      'Future<void> _loadBookIntoPane(int pane, DemoBook book) async {',
    );
    final int paneEnd = host.indexOf(
      'Future<void> _loadPdfOutlineOf(int pane, PdfBookSource src) async {',
      paneStart,
    );
    final String paneLoad = host.substring(paneStart, paneEnd);

    expect(boot, isNot(contains('_notes = NotesTree.empty;')));
    expect(boot, isNot(contains('_notesSelId = null;')));
    expect(boot, isNot(contains('_noteBody.clear();')));
    expect(load, contains('notesSplitByBook(_notes)'));
    expect(load, contains('retainedTrees[bk]'));
    expect(load, contains('others.addAll(retainedTrees)'));
    expect(load, contains('retainedTrees[key]'));
    expect(sync, contains('if (_dataKey == null) return;'));
    expect(host, contains('if (_bookSwitchLoading) return (null, null);'));
    expect(paneLoad, contains('_beginPaneBookSwitchLoading(p,'));
    expect(paneLoad, contains('_endPaneBookSwitchLoading(p);'));
    expect(
      RegExp(r'await _mergeBookNotesRoot\(book\);').allMatches(paneLoad).length,
      3,
      reason: 'PDF, shared EPUB, and newly laid-out EPUB panes all load their note root',
    );
    final int epubTocStart = host.indexOf('Widget _epubToc(Chrome c) {');
    final int pdfTocStart = host.indexOf(
      'Widget _pdfToc(Chrome c) {',
      epubTocStart,
    );
    final String epubToc = host.substring(epubTocStart, pdfTocStart);
    final int tocPanelEnd = host.indexOf('Widget _tocShell(', pdfTocStart);
    final String pdfToc = host.substring(pdfTocStart, tocPanelEnd);
    expect(epubToc, contains('_bookSwitchLoading'));
    expect(epubToc, contains('_tocShell('));
    expect(pdfToc, contains('_bookSwitchLoading'));
    expect(pdfToc, contains('_tocShell('));
    expect(host, contains('_isPaneBookSwitchLoading(pane)'));
    expect(host, contains('Widget _paneLoadingBookView(Chrome c, int pane)'));
  });
}
