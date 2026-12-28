// Experimental managed mode also trims the native paragraph LRU from 400 to
// 128. OFF/default must stay 400; changing the bound only drops LRU references
// and a rebuilt TextItem must keep identical text and line geometry.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => painterPoolSetCap(kPainterPoolCap));

  test('default paragraph pool remains 400; managed experiment cap is 128', () {
    expect(kPainterPoolCap, 400);
    expect(kManagedExperimentPainterPoolCap, 128);
    expect(painterPoolCap, kPainterPoolCap);
    expect(kManagedExperimentPainterPoolCap, lessThan(kPainterPoolCap));
  });

  test('switching to 128 trims only LRU references; rebuilt fragments/text/geometry stay identical and restoring 400 does not refill', () async {
    final Object owner = Object();
    final StringBuffer body = StringBuffer('<html><body>');
    for (int i = 0; i < 180; i++) {
      body.write('<p>可调段落池第$i条：缩小缓存只丢引用，不改变字形和断行。</p>');
    }
    body.write('</body></html>');
    final ChapterLayout layout = await layoutChapter(
      content: parseChapterHtml(
        body.toString(),
        basePath: 'OEBPS/paintercap.xhtml',
        resolveHref: resolveHref,
      ),
      paper: PageSize.a4,
      typo: EbookTypo.forLanguage('zh'),
      colors: _colors,
      imageLoader: (String p) async => null,
      poolOwner: owner,
    );
    final List<TextItem> items = <TextItem>[
      for (final LaidOutPage p in layout.pages)
        for (final PageItem it in p.items)
          if (it is TextItem) it,
    ];
    expect(items.length, greaterThanOrEqualTo(180));
    for (final TextItem it in items.take(180)) {
      it.paintFragments;
    }
    expect(painterPoolCountOwnedBy(owner), 180);
    expect(painterPoolSize, greaterThanOrEqualTo(180));
    final TextItem oldest = items.first;
    final List<TextPaintFragment> before = List<TextPaintFragment>.of(
      oldest.paintFragments,
    );
    final List<String> beforeText = before
        .map((TextPaintFragment f) => f.painter.plainText)
        .toList();
    final List<double> beforeHeights = before
        .map((TextPaintFragment f) => f.painter.height)
        .toList();
    final List<double> beforeWidths = before
        .map((TextPaintFragment f) => f.painter.width)
        .toList();
    final TextPainter oldNative = before.first.painter;
    // Capturing `oldest` above made it most-recently used. Touch enough other
    // entries so the held oldest entry is genuinely the LRU victim at cap 128.
    for (final TextItem it in items.skip(1).take(130)) {
      it.paintFragments;
    }

    painterPoolSetCap(kManagedExperimentPainterPoolCap);
    expect(painterPoolCap, 128);
    expect(painterPoolSize, 128);
    expect(painterPoolCountOwnedBy(owner), 128);
    // Dropping from the LRU must not dispose a native Paragraph an existing
    // caller/Picture still owns; our held references remain readable.
    expect(oldNative.plainText, beforeText.first);
    expect(oldNative.height, beforeHeights.first);

    final List<TextPaintFragment> rebuilt = oldest.paintFragments;
    expect(
      rebuilt.map((TextPaintFragment f) => f.painter.plainText).toList(),
      beforeText,
    );
    expect(
      rebuilt.map((TextPaintFragment f) => f.painter.height).toList(),
      beforeHeights,
    );
    expect(
      rebuilt.map((TextPaintFragment f) => f.painter.width).toList(),
      beforeWidths,
    );
    expect(
      identical(rebuilt.first.painter, oldNative),
      isFalse,
      reason: 'LRU entry was evicted and rebuilt on demand',
    );
    expect(
      painterPoolSize,
      128,
      reason: 'one rebuilt entry still bounded at 128',
    );
    expect(
      rebuilt.map((TextPaintFragment f) => f.painter.plainText).join(),
      oldest.text,
    );

    painterPoolSetCap(kPainterPoolCap);
    expect(painterPoolCap, 400);
    expect(
      painterPoolSize,
      lessThanOrEqualTo(128),
      reason: 'raising the bound does not eagerly recreate entries',
    );
    // A subsequent miss may grow again toward 400.
    for (int i = 1; i < items.length && i < 150; i++) {
      items[i].paintFragments;
    }
    expect(painterPoolSize, greaterThan(128));
    expect(painterPoolSize, lessThanOrEqualTo(400));
    painterPoolPurge(owner);
    expect(painterPoolCountOwnedBy(owner), 0);
  });

  test(
    'invalid experimental cap is rejected without changing current bound',
    () {
      expect(painterPoolCap, 400);
      for (final int bad in <int>[0, -1, -128]) {
        expect(() => painterPoolSetCap(bad), throwsArgumentError);
        expect(painterPoolCap, 400);
      }
    },
  );

  test('host syncs cap only with live managed renderers and restores 400 on release/dispose-all', () {
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    expect(host, contains('_syncManagedPainterPoolPolicy();'));
    final String sync = host.substring(
      host.indexOf('void _syncManagedPainterPoolPolicy()'),
      host.indexOf('void _releaseManagedRendererForSource('),
    );
    expect(sync, contains('_managedRenderers.isEmpty'));
    expect(sync, contains('? kPainterPoolCap'));
    expect(sync, contains(': kManagedExperimentPainterPoolCap'));
    expect(sync, contains('painterPoolSetCap('));
    final String bind = host.substring(
      host.indexOf('EpubManagedPageRenderer? _managedRendererFor('),
      host.indexOf('void _syncManagedPainterPoolPolicy()'),
    );
    expect(bind, contains('EpubManagedPageRenderer.forSource(book)'));
    expect(bind, contains('_managedRenderers[book] = r;'));
    expect(bind, contains('_syncManagedPainterPoolPolicy();'));
    final String release = host.substring(
      host.indexOf('void _releaseManagedRendererForSource('),
      host.indexOf('void _disposeEpubSource('),
    );
    expect(release, contains('_syncManagedPainterPoolPolicy();'));
  });
}
