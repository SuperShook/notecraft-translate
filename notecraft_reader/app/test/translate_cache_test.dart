// 翻译缓存：上限、清空、并发读改写不丢条目。
//
// 这些以前只能靠实机观察 —— 宿主泵不起来。现在缓存是独立类，
// 用内存 KV 就能把「并发写不丢 key」这条钉死。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/translate_cache.dart';
import 'package:notecraft/reader/notes/notes_store.dart' show MemoryNotesKv;

void main() {
  test('写进去能读出来', () async {
    final MemoryNotesKv kv = MemoryNotesKv();
    final TranslateCache c = TranslateCache(kv: kv);
    await c.write('k1', 'v1');
    expect(await c.read('k1'), 'v1');
  });

  test('没写过的 key 读回 null', () async {
    final TranslateCache c = TranslateCache(kv: MemoryNotesKv());
    expect(await c.read('nope'), isNull);
  });

  test('清空之后读不到，索引也清掉', () async {
    final MemoryNotesKv kv = MemoryNotesKv();
    final TranslateCache c = TranslateCache(kv: kv);
    await c.write('k1', 'v1');
    await c.write('k2', 'v2');
    await c.clear();
    expect(await c.read('k1'), isNull);
    expect(await c.read('k2'), isNull);
    expect(await kv.read(TranslateCache.indexKey), isNull);
  });

  test('超过上限丢最旧，条目与索引一起丢（不泄漏）', () async {
    final MemoryNotesKv kv = MemoryNotesKv();
    final TranslateCache c = TranslateCache(kv: kv);
    for (int i = 0; i < kTranslateCacheLimit + 3; i++) {
      await c.write('k$i', 'v$i');
    }
    // 最旧三条被丢：条目没了，索引里也不该再有。
    expect(await c.read('k0'), isNull);
    expect(await c.read('k1'), isNull);
    expect(await c.read('k2'), isNull);
    // 最新的还在。
    expect(await c.read('k${kTranslateCacheLimit + 2}'), 'v${kTranslateCacheLimit + 2}');
    final String idx = (await kv.read(TranslateCache.indexKey))!;
    expect(idx.contains('k0'), isFalse);
    expect(idx.contains('k${kTranslateCacheLimit + 2}'), isTrue);
  });

  test('并发写不丢 key（串行队列的意义）', () async {
    final MemoryNotesKv kv = MemoryNotesKv();
    final TranslateCache c = TranslateCache(kv: kv);
    // 同时发起 20 个写：没有串行队列时，读改写会互相覆盖索引。
    await Future.wait<void>(<Future<void>>[
      for (int i = 0; i < 20; i++) c.write('p$i', 'v$i'),
    ]);
    final String idx = (await kv.read(TranslateCache.indexKey))!;
    for (int i = 0; i < 20; i++) {
      expect(idx.contains('p$i'), isTrue, reason: 'p$i 丢了');
      expect(await c.read('p$i'), 'v$i');
    }
  });

  test('migrateOnce 只跑一次', () async {
    final MemoryNotesKv kv = MemoryNotesKv();
    final TranslateCache c = TranslateCache(kv: kv);
    await c.write('old', 'v');
    await c.migrateOnce();
    expect(await c.read('old'), isNull);
    // 再写一条，第二次 migrateOnce 不该清掉它。
    await c.write('new', 'v2');
    await c.migrateOnce();
    expect(await c.read('new'), 'v2');
  });
}