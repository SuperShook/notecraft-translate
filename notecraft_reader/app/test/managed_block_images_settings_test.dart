// Stage-11: persistent experimental switch defaults OFF + formal wiring audit.
// Pure settings tests + static host wiring assertions (no real prefs/process).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/settings/global_settings.dart';

void main() {
  test('managedBlockImages default false; old JSON missing key -> false; bad type -> false', () {
    const GlobalSettings d = GlobalSettings();
    expect(d.managedBlockImages, isFalse);
    expect(d.toJson()['managedBlockImages'], isFalse);
    expect(GlobalSettings.fromJson(<String, Object?>{}).managedBlockImages, isFalse);
    expect(
      GlobalSettings.fromJson(<String, Object?>{'fontSize': 120}).managedBlockImages,
      isFalse,
      reason: 'old prefs without new key remain OFF',
    );
    for (final Object? bad in <Object?>['true', 1, 0, <String, Object?>{}, null]) {
      expect(
        GlobalSettings.fromJson(<String, Object?>{'managedBlockImages': bad})
            .managedBlockImages,
        isFalse,
        reason: 'bad value $bad falls back to default OFF',
      );
    }
  });

  test('managedBlockImages roundtrip preserves true and does not disturb other fields', () {
    const GlobalSettings on = GlobalSettings(
      managedBlockImages: true,
      sameBookSeparatePositions: true,
      lowRender: true,
    );
    final Map<String, Object?> j = on.toJson();
    expect(j['managedBlockImages'], isTrue);
    final GlobalSettings back = GlobalSettings.fromJson(j);
    expect(back.managedBlockImages, isTrue);
    expect(back.sameBookSeparatePositions, isTrue);
    expect(back.lowRender, isTrue);
    final GlobalSettings offBack =
        GlobalSettings.fromJson(GlobalSettings.fromJson(j).toJson());
    expect(offBack.managedBlockImages, isTrue);
  });

  test('hybrid wiring: persistent field/load/save/UI + managed only when bound ON + shared per source + prefetch skip ON + export HD fallback', () {
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    final String settings =
        File('lib/reader/settings/global_settings.dart').readAsStringSync();
    // Persistent settings plumbing.
    expect(settings, contains('this.managedBlockImages = false'));
    expect(settings, contains("'managedBlockImages': managedBlockImages"));
    expect(settings, contains("managedBlockImages: b('managedBlockImages', d.managedBlockImages)"));
    expect(host, contains('bool _managedBlockImages = false;'));
    expect(host, contains('_managedBlockImages = s.managedBlockImages;'));
    expect(host, contains('a.managedBlockImages == b.managedBlockImages;'));
    expect(host, contains('managedBlockImages: _managedBlockImages,'));
    expect(host, contains("'节省图片内存（实验）'"));
    expect(host, contains("'SET-MANAGED-BLOCK-IMAGES v='"));
    // One renderer per bound source identity, shared by all PagedPageView panes.
    expect(host, contains('final Set<EpubBookSource> _epubManagedBound'));
    expect(host, contains('final Map<EpubBookSource, EpubManagedPageRenderer> _managedRenderers'));
    expect(host, contains('EpubManagedPageRenderer? _managedRendererFor(EpubBookSource book)'));
    expect(host, contains('EpubManagedPageRenderer.forSource(book)'));
    expect(host, contains('managedRenderer: _managedRendererFor(book)'));
    // Settings change does not hot-flip existing bound source.
    final int bindIdx = host.indexOf('EpubManagedPageRenderer? _managedRendererFor(EpubBookSource book)');
    final int toggleIdx = host.indexOf('SET-MANAGED-BLOCK-IMAGES');
    expect(bindIdx, greaterThan(0));
    expect(toggleIdx, greaterThan(bindIdx));
    // ON skips old prefetch; OFF retains old code below the guard.
    expect(host, contains('EPUB-PREFETCH-SKIP managed=1'));
    final int prefetchIdx = host.indexOf('Future<void> _prefetchPages(EpubBookSource book');
    final int guardIdx = host.indexOf('if (_managedRendererFor(book) != null)', prefetchIdx);
    final int oldPrefetchIdx = host.indexOf('PagedVectorCache', guardIdx);
    expect(guardIdx, greaterThan(prefetchIdx));
    expect(oldPrefetchIdx, greaterThan(guardIdx));
    // Lifecycle release hooks.
    expect(host, contains('_disposeAllManagedRenderers();'));
    expect(host, contains('_disposeEpubSource(old);'));
    expect(host, contains('_releaseManagedRendererForSource(o);'));
    // Export uses managed HD store for ON, never soft preview; null aborts PNG.
    final int capIdx = host.indexOf('Future<Uint8List?> _capturePngForEpub(');
    final int capEnd = host.indexOf('CapturedRect? _rectHitOf(', capIdx);
    final String cap = host.substring(capIdx, capEnd);
    expect(cap, contains('_managedRenderers[exportSrc]'));
    expect(cap, contains('managedExport.store.acquire('));
    expect(cap, contains('hdBorrow.resource'));
    expect(cap, contains('if (exportHdMissing)'));
    expect(cap, contains('EPUB managed export aborted: HD block image unavailable'));
    expect(cap, contains('return null;'));
    // Only one PagedPageView construction in host, now wired.
    final int occurrences = 'PagedPageView('.allMatches(host).length;
    expect(occurrences, 1);
  });
}
