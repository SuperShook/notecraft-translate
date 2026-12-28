import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/translate_view/translation_journal.dart';

void main() {
  test('journal 路径：按书键/语言命名、非法字符归一、长度截断', () {
    final String p = translationJournalPath(
      exeBaseDir: 'C:/app',
      bookKey: '@trans:countries:zh',
      lang: 'zh-tw',
    );
    expect(
      p.endsWith(
        'transview' +
            Platform.pathSeparator +
            'trans_journal__trans_countries_zh_zh-tw.jsonl',
      ),
      isTrue,
    );
    expect(sanitizeJournalKey(''), 'book');
  });

  test('summary：dispatch/done 配对、坏行/半行忽略、未确认页数 unmatched', () {
    const String text =
        '{"op":"dispatch","page":1,"items":["a"],"at":1}\n'
        '{"op":"done","page":1,"items":["a"],"at":2}\n'
        '{"op":"dispatch","page":2,"items":["b"],"at":3}\n'
        '{"op":"done","page":3,"items":["c"],"at":4}\n'
        '{"op":"dispatch","page":4,"items":["d"],"at":5}\n'
        '{"op":"done","page":4,"items":["d"],"at":6}\n'
        '{"op":"dispatch","page":5,"items":["e"],"at":7}\n'
        'broken half line';
    final JournalSummary s = summarizeJournal(text);
    expect(s.records, 7);
    expect(s.dispatched, 4);
    expect(s.done, 3);
    expect(s.pagesDone, <int>{1, 3, 4});
    expect(s.unmatched, 2);
  });

  test('append/read 往返：追加 dispatch/done 记录后可读回并汇总', () {
    final Directory dir = Directory.systemTemp.createTempSync('nc_journal_');
    try {
      final String path = translationJournalPath(
        exeBaseDir: dir.path,
        bookKey: 'countries',
        lang: 'zh',
      );
      expect(readTranslationJournal(path).records, 0);
      appendJournalRecord(
        path,
        journalDispatchRecord(7, <String>['p7_b0'], atMs: 100),
      );
      appendJournalRecord(
        path,
        journalDoneRecord(7, <String>['p7_b0'], atMs: 200),
      );
      final JournalSummary s = readTranslationJournal(path);
      expect(s.records, 2);
      expect(s.dispatched, 1);
      expect(s.done, 1);
      expect(s.pagesDone, <int>{7});
      expect(s.unmatched, 0);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });
}
