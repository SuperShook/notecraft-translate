import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/state/pane_state_transition.dart';
import 'package:notecraft/reader/state/reading_state.dart';

void main() {
  test('switch waits for persistence before reading incoming state', () async {
    final saved = Completer<void>();
    bool incomingRead = false;
    final Future<int> switching = () async {
      await saveLeavingBookState(() => saved.future);
      incomingRead = true;
      return 7;
    }();
    await Future<void>.delayed(Duration.zero);
    expect(incomingRead, isFalse);
    saved.complete();
    expect(await switching, 7);
    expect(incomingRead, isTrue);
  });

  test('mixed PDF page 140 survives short EPUB theme/image dim swap', () {
    final int pdfCount = themePageCountForSlot(null);
    final int epubCount = themePageCountForSlot(30);
    expect(139.clamp(0, pdfCount - 1), 139);
    expect(29.clamp(0, epubCount - 1), 29);
    expect(40.clamp(0, epubCount - 1), 29);
  });

  test('c0 report updates source slot while c1 is active in either pane', () {
    for (final int pane in [0, 1]) {
      final slots = List<ReadingState>.filled(4, const ReadingState(page: 90));
      slots[pdfReportedSlot(pane, 0)] = const ReadingState(page: 12);
      expect(slots[pane * 2].page, 12);
      expect(slots[pane * 2 + 1].page, 90);
    }
  });

  for (final bool separate in [false, true]) {
    test(
      'A to B to A before debounce preserves newest state (separate=$separate)',
      () async {
        int archiveSlot(int slot) => separate ? slot : slot % 2;
        expect(archiveSlot(0), 0);
        expect(archiveSlot(2), separate ? 2 : 0);
        final disk = <String, BookReadingState>{
          'A': BookReadingState.empty.withSlot(
            archiveSlot(2),
            const ReadingState(page: 2),
          ),
        };
        var currentBook = 'A';
        var live = const ReadingState(page: 139, zoom: 1.4, followsFit: false);
        final events = <String>[];
        Future<ReadingState> switchTo(String next) async {
          await saveLeavingBookState(() async {
            events.add('save:$currentBook');
            disk[currentBook] = (disk[currentBook] ?? BookReadingState.empty)
                .withSlot(archiveSlot(2), live);
          });
          events.add('read:$next');
          return (disk[next] ?? BookReadingState.empty).slot(archiveSlot(2));
        }

        final latestA = live;
        live = await switchTo('B');
        currentBook = 'B';
        expect(disk['A']!.slot(archiveSlot(2)), latestA);
        live = const ReadingState(page: 8);
        live = await switchTo('A');
        currentBook = 'A';
        expect(live, latestA);
        expect(disk['B']!.slot(archiveSlot(2)).page, 8);
        expect(events, ['save:A', 'read:B', 'save:B', 'read:A']);
      },
    );
  }
}
