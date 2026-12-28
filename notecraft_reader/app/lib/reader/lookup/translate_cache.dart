// 翻译结果的磁盘缓存（跨会话命中，省 API 钱）。
//
// 为什么单独成文件：这是**纯 IO + 序列化**，不碰任何 UI 状态。
// 留在 25k 行宿主里时，「写条目 → 读索引 → 追加 → 写回」这段读改写
// 只能靠实机观察；提出来之后可以用内存 KV 直接测并发与上限。
//
// 键的算法在调用方（`CachingProvider` 的 configKey + targetLang + 原文），
// 本类只负责「按 key 存取」和「维护一张能清空的索引」。
library;

import 'dart:convert';

import '../../app/log.dart';
import '../notes/notes_store.dart' show PrefsNotesKv, NotesKv;
import 'serial_queue.dart';

/// 缓存条目上限。超出丢最旧 —— 索引是有序的，`removeAt(0)` 就是最旧。
const int kTranslateCacheLimit = 500;

/// 翻译结果缓存。
///
/// 写/清空走**串行队列**：
/// "写条目 → 读整张索引 → 追加 → 写回"是读改写，两个请求并发时各读到旧索引、
/// 各写一份，后写的把另一条 key 抹掉（条目还在磁盘，索引里却没有 ⟹ 泄漏，
/// 上限与「清缓存」都再也找不到它）。
class TranslateCache {
  TranslateCache({NotesKv? kv}) : _kv = kv ?? PrefsNotesKv();

  static const String prefix = 'notecraft.transcache.v1.';
  static const String indexKey = 'notecraft.transcache.v1.index';

  final NotesKv _kv;
  final SerialQueue _queue = SerialQueue();

  Future<String?> read(String key) async {
    try {
      return await _kv.read('$prefix$key');
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String key, String value) =>
      _queue.run<void>(() => _writeLocked(key, value));

  Future<void> _writeLocked(String key, String value) async {
    try {
      await _kv.write('$prefix$key', value);
      // 维护索引，供「清缓存」用；上限 kTranslateCacheLimit 条，超出丢最旧。
      final String? raw = await _kv.read(indexKey);
      List<String> idx = <String>[];
      if (raw != null) {
        final Object? d = jsonDecode(raw);
        if (d is List) {
          idx = <String>[for (final Object? x in d) if (x is String) x];
        }
      }
      if (!idx.contains(key)) {
        idx.add(key);
        while (idx.length > kTranslateCacheLimit) {
          final String drop = idx.removeAt(0);
          await _kv.remove('$prefix$drop');
        }
        await _kv.write(indexKey, jsonEncode(idx));
      }
    } catch (_) {/* 缓存失败不影响翻译 */}
  }

  Future<void> clear() => _queue.run<void>(_clearLocked);

  Future<void> _clearLocked() async {
    try {
      final String? raw = await _kv.read(indexKey);
      if (raw != null) {
        final Object? d = jsonDecode(raw);
        if (d is List) {
          for (final Object? x in d) {
            if (x is String) await _kv.remove('$prefix$x');
          }
        }
      }
      await _kv.remove(indexKey);
    } catch (_) {}
  }

  /// 一次性迁移：清掉旧版翻译缓存（键算法变了 + 旧数据里有坏结果）。
  ///
  /// 用 flag 键保证只跑一次；flag 写不进去时下次还会重跑，
  /// 但清空本身是幂等的，所以无害。
  Future<void> migrateOnce() async {
    const String flag = 'notecraft.transcache.v2.migrated';
    try {
      if (await _kv.read(flag) == '1') return;
      await clear();
      await _kv.write(flag, '1');
      Log.instance.info('translate', 'CACHE-MIGRATE cleared legacy entries');
    } catch (_) {}
  }
}