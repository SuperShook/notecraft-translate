/// Notecraft 数据层 · 搜索索引（M1 内存实现）
///
/// 设计口径见 notecraft/design/DECISIONS-search-v2.md 的 D1/D2/D3。三条要点：
///
/// 1) **索引是派生数据，不是资产**。任何一条都能从主库原文重算出来（10 万条
///    全量重建实测 0.6 秒），所以凡是拿不准的情形一律选择重建，不要为省半秒
///    写复杂逻辑。
/// 2) **一条摘录是一张卡片**：父级原文与每个子块各自进索引，索引记录都带
///    ownerId（= 摘录 id）。命中按 ownerId 去重 —— 用户看到的是整张卡片。
/// 3) **删不是全表扫描**：按被删那段文本重新切出片段，逐个片段把 id 摘掉。
///    墓碑（软删除）是 SQLite FTS5 的内部实现细节，内存实现不需要。
library;

import 'models.dart';

/// 查询前 / 入库前都要走这一个函数，否则「ＡＩ」搜不到「AI」。
///
/// 做三件事：全角 ASCII 转半角、全角空格转半角、丢掉零宽字符与 BOM。
/// 不用 Unicode NFKC 全表：中文字库里那些兼容字符（如 ㈱）极少出现在摘录里，
/// 为它引一个依赖不值。
String normalizeForSearch(String input) {
  final StringBuffer buf = StringBuffer();
  for (final int r in input.runes) {
    int c = r;
    if (c >= 0xFF01 && c <= 0xFF5E) {
      c -= 0xFEE0;
    } else if (c == 0x3000) {
      c = 0x20;
    } else if (c == 0x200B ||
        c == 0x200C ||
        c == 0x200D ||
        c == 0xFEFF ||
        c == 0x2060) {
      continue;
    }
    buf.writeCharCode(c);
  }
  return buf.toString().toLowerCase();
}

/// 切片段：从第 1 个字起取 3 个字，往后挪 1 格再取 3 个，直到末尾。
/// 不判断词边界、不需要懂中文 —— 这条规则用户能拿笔在纸上验算。
///
/// 例：「权力的合法性来自同意」→ 权力的 / 力的合 / 的合法 / 合法性 / 法性来 /
/// 性来自 / 来自同 / 自同意（8 个）。不足 3 字的文本不产生片段。
Iterable<String> trigramsOf(String text) sync* {
  final List<int> rs = text.runes.toList();
  if (rs.length < 3) return;
  final bool bmp = rs.length == text.length;
  for (int i = 0; i + 3 <= rs.length; i++) {
    yield bmp ? text.substring(i, i + 3) : String.fromCharCodes(rs, i, i + 3);
  }
}

/// 索引里一条记录属于哪一类。单字查询只在 [SearchKind.meta] 里查（D2 第二道防线）。
enum SearchKind {
  /// 摘录父级原文（书上的字）。
  annotation,
  /// 摘录的子块（自己的理解、粘贴的 AI 对话……）。
  block,
  /// 书名 / 作者 / 标签 / 文件夹名这类「小域」文本。
  meta,
}

/// 索引里的一条记录。
class SearchDoc {
  SearchDoc({
    required this.id,
    required this.ownerId,
    required this.kind,
    required this.text,
    this.blockId,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? DateTime.now();

  /// 这条记录自己的 id：父级原文用摘录 id，子块用子块 id。
  final String id;

  /// 展示单位：命中的是哪张卡片。父级原文与它的所有子块共用这个值。
  final String ownerId;

  final SearchKind kind;

  /// 已归一化的文本。存归一化后的，查询也走同一个函数，两边才对得上。
  final String text;

  /// 子块记录指向子块 id；父级原文记录为 null。
  final String? blockId;

  final DateTime updatedAt;
}

/// 一条命中。展示用 [ownerId] 去重后的卡片。
class SearchHit {
  SearchHit({
    required this.ownerId,
    required this.kind,
    required this.text,
    this.blockId,
  });

  final String ownerId;
  final SearchKind kind;
  /// 命中的那段原文（父级原文或子块文本），用来在结果里做高亮。
  final String text;
  /// 命中的子块 id；命中父级原文时为 null。
  final String? blockId;

  bool get isBlock => kind == SearchKind.block;
}

/// 一次查询的结果。
class SearchResult {
  SearchResult({
    required this.hits,
    required this.total,
    required this.offset,
    required this.limit,
  });

  static SearchResult empty() =>
      SearchResult(hits: const <SearchHit>[], total: 0, offset: 0, limit: 0);

  final List<SearchHit> hits;

  /// 去重后的总命中数（不是本页条数）。
  final int total;
  final int offset;
  final int limit;

  /// 还有下一页。界面靠它决定要不要显示「加载更多」。
  bool get hasMore => offset + hits.length < total;
}

/// 搜索接口。M1 是内存实现；M4 换 SQLite FTS5 时实现同一个接口即可，
/// 调用方（界面）不用改。
abstract class SearchIndex {
  /// 新增或**覆盖**一条。覆盖 = 先按 id 删旧、再按新文本增（先死而后生）。
  void upsert(SearchDoc doc);

  /// 按记录 id 删。文本拿得到，所以是精确删除，不需要全表扫描。
  void remove(String docId);

  /// 按卡片删：摘录被删时，父级原文和它所有子块一起走。
  void removeOwner(String ownerId);

  void clear();

  int get length;

  /// [limit] 是硬上限（D2 第一道防线）；排序确定：updatedAt 倒序、同时间按 id。
  SearchResult search(String query, {int limit = 100, int offset = 0});
}

/// 内存实现。
///
/// 结构就是一张「片段 → 记录 id 集合」的表，加上 id → 记录。
/// 10 万条摘录实测：建索引 0.6 秒，查询 0.14 毫秒。
class InMemorySearchIndex implements SearchIndex {
  final Map<String, Set<String>> _postings = <String, Set<String>>{};
  final Map<String, SearchDoc> _docs = <String, SearchDoc>{};
  final Map<String, Set<String>> _byOwner = <String, Set<String>>{};

  @override
  int get length => _docs.length;

  @override
  void clear() {
    _postings.clear();
    _docs.clear();
    _byOwner.clear();
  }

  @override
  void upsert(SearchDoc doc) {
    if (_docs.containsKey(doc.id)) remove(doc.id);
    _docs[doc.id] = doc;
    (_byOwner[doc.ownerId] ??= <String>{}).add(doc.id);
    for (final String key in trigramsOf(doc.text)) {
      (_postings[key] ??= <String>{}).add(doc.id);
    }
  }

  @override
  void remove(String docId) {
    final SearchDoc? doc = _docs.remove(docId);
    if (doc == null) return;
    for (final String key in trigramsOf(doc.text)) {
      final Set<String>? ids = _postings[key];
      if (ids == null) continue;
      ids.remove(docId);
      // 空行要删掉：留着的话查询会白翻一堆空集合，而且看不出哪里漏了。
      if (ids.isEmpty) _postings.remove(key);
    }
    final Set<String>? owned = _byOwner[doc.ownerId];
    if (owned != null) {
      owned.remove(docId);
      if (owned.isEmpty) _byOwner.remove(doc.ownerId);
    }
  }

  @override
  void removeOwner(String ownerId) {
    final Set<String>? ids = _byOwner[ownerId];
    if (ids == null) return;
    for (final String id in ids.toList()) {
      remove(id);
    }
  }

  /// 某个卡片在索引里的记录（调试与测试用）。
  List<SearchDoc> docsOfOwner(String ownerId) {
    final Set<String>? ids = _byOwner[ownerId];
    if (ids == null) return const <SearchDoc>[];
    return ids.map((String id) => _docs[id]!).toList();
  }

  @override
  SearchResult search(String query, {int limit = 100, int offset = 0}) {
    final String q = normalizeForSearch(query).trim();
    if (q.isEmpty) return SearchResult.empty();

    final List<SearchDoc> candidates;
    if (q.runes.length == 1) {
      // D2 第二道防线：单字只在书名 / 作者 / 标签 / 文件夹名这类小域里查。
      candidates = _docs.values
          .where((SearchDoc d) => d.kind == SearchKind.meta && d.text.contains(q))
          .toList();
    } else if (q.runes.length < 3) {
      // 不足 3 字切不出片段：直接过滤。10 万条这个量级实测 2 毫秒，
      // 为它另建一张二字片段表，收益抵不过「多一套要维护的索引」。
      candidates = _docs.values
          .where((SearchDoc d) => d.text.contains(q))
          .toList();
    } else {
      final List<String> keys = trigramsOf(q).toList();
      Set<String>? hit;
      for (final String key in keys) {
        final Set<String>? ids = _postings[key];
        if (ids == null || ids.isEmpty) return SearchResult.empty();
        hit = hit == null ? <String>{...ids} : hit.intersection(ids);
        if (hit.isEmpty) return SearchResult.empty();
      }
      candidates = (hit ?? const <String>{})
          .map((String id) => _docs[id]!)
          // 多个片段求交集时可能出现「碎片都对、连起来不对」，这里核对一次原文。
          // 单个片段（正好 3 字）本身就是精确键，不必核对。
          .where((SearchDoc d) => keys.length == 1 || d.text.contains(q))
          .toList();
    }

    // 按卡片去重：同一张卡片的父级原文和子块都命中时，只出一条，
    // 优先保留子块（用户搜的往往是自己写的字）。
    final Map<String, SearchDoc> byOwner = <String, SearchDoc>{};
    for (final SearchDoc d in candidates) {
      final SearchDoc? prev = byOwner[d.ownerId];
      if (prev == null ||
          (prev.kind != SearchKind.block && d.kind == SearchKind.block) ||
          (prev.kind == d.kind && d.updatedAt.isAfter(prev.updatedAt))) {
        byOwner[d.ownerId] = d;
      }
    }

    final List<SearchDoc> sorted = byOwner.values.toList()
      ..sort((SearchDoc a, SearchDoc b) {
        final int c = b.updatedAt.compareTo(a.updatedAt);
        // 必须带 id 兜底：只按时间排的话，同一毫秒写入的两条会在翻页时跳动、
        // 甚至一页里出现两次、下一页彻底漏掉。
        return c != 0 ? c : a.id.compareTo(b.id);
      });

    final int total = sorted.length;
    final int start = offset.clamp(0, total);
    final int end = (start + limit).clamp(0, total);
    final List<SearchHit> page = <SearchHit>[];
    for (final SearchDoc d in sorted.sublist(start, end)) {
      page.add(SearchHit(
        ownerId: d.ownerId,
        kind: d.kind,
        text: d.text,
        blockId: d.blockId,
      ));
    }
    return SearchResult(hits: page, total: total, offset: start, limit: limit);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 与模型接线：一张摘录卡片 = 父级原文 + N 个子块
// ─────────────────────────────────────────────────────────────────────────────

/// 把一条摘录（父级原文 + 所有子块）整体写进索引。
///
/// 语义是「这条卡片现在长这样」，不是「追加几条」。所以先把这张卡片原有的
/// 记录全删掉再重写 —— 少了这一步，删掉一个子块之后它的字还能被搜到，
/// 用户点进去却找不到那段话（索引指向了一段已经不存在的文本）。
void indexMarkup(SearchIndex index, Markup m, {DateTime? now}) {
  index.removeOwner(m.id);
  final DateTime at = now ?? m.updated;
  if (m.text.trim().isNotEmpty) {
    index.upsert(SearchDoc(
      id: m.id,
      ownerId: m.id,
      kind: SearchKind.annotation,
      text: normalizeForSearch(m.text),
      updatedAt: at,
    ));
  }
  for (final MarkupBlock b in m.blocks) {
    if (b.text.trim().isEmpty) continue;
    index.upsert(SearchDoc(
      id: b.id,
      ownerId: m.id,
      kind: SearchKind.block,
      text: normalizeForSearch(b.text),
      blockId: b.id,
      updatedAt: b.updated,
    ));
  }
}

/// 删一张卡片：父级原文与它所有子块一起走（级联删除的索引侧）。
void unindexMarkup(SearchIndex index, String markupId) =>
    index.removeOwner(markupId);

/// 按整个库重建索引。**这是兜底手段**：索引写坏了、版本升级换了切分规则、
/// 或者用户点了「重建索引」，都走它。
void rebuildIndex(SearchIndex index, Library library) {
  index.clear();
  // 摘录的家在全库表上（跟着书走），不在笔记本里：遍历笔记本的 markups 只会
  // 重建出一份空索引，用户点「重建索引」之后一个字都搜不到。
  for (final Markup m in library.markups) {
    indexMarkup(index, m);
  }
  // 小域：笔记本名 / 标签 / 文件夹名，单字查询靠它们。
  for (final Notebook nb in library.notebooks) {
    index.upsert(SearchDoc(
      id: 'meta_nb_${nb.id}',
      ownerId: nb.id,
      kind: SearchKind.meta,
      text: normalizeForSearch(nb.name),
      updatedAt: nb.lastOpenedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
    ));
    for (final String tag in nb.tags) {
      index.upsert(SearchDoc(
        id: 'meta_nb_${nb.id}_tag_$tag',
        ownerId: nb.id,
        kind: SearchKind.meta,
        text: normalizeForSearch(tag),
        updatedAt: nb.lastOpenedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
      ));
    }
  }
  for (final BookFolder f in library.folders) {
    index.upsert(SearchDoc(
      id: 'meta_folder_${f.id}',
      ownerId: f.id,
      kind: SearchKind.meta,
      text: normalizeForSearch(f.name),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
    ));
  }
}
