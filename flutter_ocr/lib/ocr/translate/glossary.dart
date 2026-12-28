// ocr/translate/glossary.dart
// P1：论文级术语表。
//
// 为什么要在编排层做（实施指导 §4.2）：同一篇论文里同一个术语必须一致。
// 用户改一个译法后，只重译「用到这个词」的块（PaperDuet 0.8.11 的行为）。
library;

import '../translate_block.dart';

/// 术语表：原文 -> 译法。
class Glossary {
  Glossary([Map<String, String>? initial])
      : _map = <String, String>{...?initial};

  final Map<String, String> _map;

  Map<String, String> get entries => Map<String, String>.unmodifiable(_map);
  bool get isEmpty => _map.isEmpty;
  int get length => _map.length;

  /// 新增或更新一条。返回 true 表示值真的变了（需要重译受影响的块）。
  bool put(String source, String target) {
    final s = source.trim();
    if (s.isEmpty) return false;
    final t = target.trim();
    if (t.isEmpty) {
      return _map.remove(s) != null;
    }
    if (_map[s] == t) return false;
    _map[s] = t;
    return true;
  }

  /// 删除一条。返回 true 表示真的删了。
  bool remove(String source) => _map.remove(source.trim()) != null;

  /// 哪些块用到了这个术语。
  ///
  /// 用于「改一个译法只重译受影响的块」。匹配用「原文包含这个词」，
  /// 大小写不敏感；中文没有大小写，不受影响。
  List<TranslateBlock> blocksUsing(
    String term,
    List<TranslateBlock> blocks,
  ) {
    final t = term.trim().toLowerCase();
    if (t.isEmpty) return const <TranslateBlock>[];
    return blocks
        .where((b) => b.sourceText.toLowerCase().contains(t))
        .toList();
  }

  /// 请求时用的一份拷贝（避免实现被外部改动）。
  Map<String, String> snapshot() => Map<String, String>.of(_map);
}
