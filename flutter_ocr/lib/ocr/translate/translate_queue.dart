// ocr/translate/translate_queue.dart
// P1：翻译队列。
//
// 优先级按实施指导 §4.1：
//   标题 -> 正文（按阅读顺序，自然就是摘要/引言/正文/参考文献）-> 图注/表格
//
// 标题先译的理由（文档原话）：侧栏大纲立刻变成译文，体验价值高、成本几乎为零。
//
// 「双击某块提到队首」也在这里：PaperDuet 的插队就是这个行为。
library;

import '../translate_block.dart';

/// 队列状态。
enum QueueState { pending, running, done, failed }

/// 队列中的一项。
class QueueItem {
  QueueItem(this.block);
  final TranslateBlock block;
  QueueState state = QueueState.pending;
  String? error;
  int attempts = 0;
}

/// 翻译队列。
///
/// 只排「可翻译的块」（[BlockKind.translatable]）；`table` / `other` 直接跳过。
class TranslateQueue {
  TranslateQueue(List<TranslateBlock> blocks) {
    final order = <BlockKind, int>{
      BlockKind.title: 0,
      BlockKind.text: 1,
      BlockKind.aside: 2,
      BlockKind.caption: 3,
      BlockKind.footnote: 4,
    };
    final kept = blocks.where((b) => b.kind.translatable).toList();
    // 稳定排序：同优先级保持原顺序（span 的阅读顺序）。
    final indexed = <MapEntry<int, TranslateBlock>>[
      for (var i = 0; i < kept.length; i++) MapEntry<int, TranslateBlock>(i, kept[i]),
    ];
    indexed.sort((a, b) {
      final pa = order[a.value.kind] ?? 9;
      final pb = order[b.value.kind] ?? 9;
      if (pa != pb) return pa.compareTo(pb);
      return a.key.compareTo(b.key);
    });
    for (final e in indexed) {
      _items.add(QueueItem(e.value));
    }
  }

  final List<QueueItem> _items = <QueueItem>[];

  /// 全部项（含已完成），按当前队列顺序。
  List<QueueItem> get items => List<QueueItem>.unmodifiable(_items);

  int get total => _items.length;
  int get doneCount =>
      _items.where((e) => e.state == QueueState.done).length;
  int get failedCount =>
      _items.where((e) => e.state == QueueState.failed).length;
  bool get isFinished => _items.every((e) =>
      e.state == QueueState.done || e.state == QueueState.failed);

  /// 取下一个待处理的项。没有就返回 null。
  QueueItem? next() {
    for (final e in _items) {
      if (e.state == QueueState.pending) {
        e.state = QueueState.running;
        e.attempts += 1;
        return e;
      }
    }
    return null;
  }

  /// 取最多 [n] 个待处理项，一起标成 running 并累加 attempts（批量请求用）。
  List<QueueItem> nextBatch(int n) {
    final out = <QueueItem>[];
    if (n <= 0) return out;
    for (final e in _items) {
      if (out.length >= n) break;
      if (e.state == QueueState.pending) {
        e.state = QueueState.running;
        e.attempts += 1;
        out.add(e);
      }
    }
    return out;
  }

  /// 双击插队：把这一项移到「下一个待处理」的位置（已完成的忽略）。
  ///
  /// 返回 true 表示真的移动了。
  bool promote(String blockId) {
    final idx = _items.indexWhere((e) => e.block.id == blockId);
    if (idx < 0) return false;
    final item = _items[idx];
    if (item.state == QueueState.done) return false;
    // 已经排在「待处理第一位」就不用动。
    final firstPending = _items.indexWhere((e) => e.state == QueueState.pending);
    if (firstPending >= 0 && firstPending == idx) return false;
    _items.removeAt(idx);
    var insertAt = _items.indexWhere((e) => e.state == QueueState.pending);
    if (insertAt < 0) insertAt = _items.length;
    _items.insert(insertAt, item);
    return true;
  }

  /// 标记成功。
  void complete(String blockId, String targetText) {
    final item = _find(blockId);
    if (item == null) return;
    item.block.translatedText = targetText;
    item.state = QueueState.done;
    item.error = null;
  }

  /// 标记失败。可重试的（[retryable]）放回 pending，否则置 failed。
  void fail(String blockId, String reason, {bool retryable = true}) {
    final item = _find(blockId);
    if (item == null) return;
    item.error = reason;
    if (retryable && item.attempts < maxAttempts) {
      item.state = QueueState.pending;
    } else {
      item.state = QueueState.failed;
    }
  }

  /// 单个块最多尝试几次（含首次）。
  static const int maxAttempts = 3;

  QueueItem? _find(String id) {
    for (final e in _items) {
      if (e.block.id == id) return e;
    }
    return null;
  }
}
