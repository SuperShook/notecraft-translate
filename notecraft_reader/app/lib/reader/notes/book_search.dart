// Notecraft · 搜索的两块纯逻辑：书正文按页索引 + 笔记过滤
//
// 为什么单独成文件、而且刻意 **不** import 具体的书实现（EpubBookSource /
// PdfBookSource），也不 import 笔记模型：
//   * 正文索引只用到「页数 + 第 N 页的文本」两件事，用回调注入就够了。
//     绑死具体实现的话，单测得伪造整条 EPUB 排版链（慢且脆）；
//     而笔记模型那个文件正在被别人重写，绑它等于把编译挂在别人的改动上。
//   * 这里不碰 UI、不碰 hybrid_main，所以两样东西都能纯单测。
//
// 口径（已定，别在实现里偷偷升级）：
//   * 匹配 = 大小写不敏感的子串；中文与英文都不做词形/分词处理，不引新依赖。
//   * page 一律 0 基（和 BookSource.textAt 一致），UI 显示时自己 +1。

import '../../engines/book_model.dart';

/// 一条正文命中。
///
/// [startInPage] 是命中在**该页原文**里的下标（UTF-16 code unit，不是字节）。
/// 留着它是为了让 UI 以后能做「跳到该处并高亮」——只回 snippet 的话，
/// 跳页之后用户还得自己再找一遍，命中就没有意义了。
class BookHit {
  const BookHit({
    required this.page,
    required this.snippet,
    required this.startInPage,
  });

  /// 0 基页码。
  final int page;

  /// 命中位置前后的上下文，已去换行、压空白。
  final String snippet;

  /// 命中在原文中的起始下标。
  final int startInPage;

  @override
  String toString() =>
      'BookHit(page: $page, start: $startInPage, snippet: "$snippet")';
}

/// 一本书正文的按页子串索引。
///
/// 用「页数 + 取文本的回调」构造而不是直接收一个 BookSource：
/// 测试可以塞一本假书（三页字符串），不必启动真 EPUB 解析；
/// 宿主那边用 [BookSearchIndex.ofSource] 一行就能接上。
///
/// 懒加载的语义：构造时**不读任何正文**，第一次 [search] 才开始逐页取，
/// 取到的小写文本按页缓存。不这么做的话，打开一本 PDF 会在主线程上
/// 立刻抽几百页文字——用户看到的就是「打开就卡住」。
class BookSearchIndex {
  BookSearchIndex({
    required this.pageCount,
    required Future<String> Function(int page) textOf,
    // 为什么不用 this._textOf：命名参数不许以下划线开头，而 _textOf 必须私有
    // （外面只该通过 pageCount + textOf 构造，不该顺手把回调读出去），
    // 所以只能手写赋值。
    // ignore: prefer_initializing_formals
  }) : _textOf = textOf;

  /// 直接拿一本 [BookSource] 建索引。
  /// 只依赖抽象接口，所以 PDF / EPUB 都能用，也不会引入具体实现。
  factory BookSearchIndex.ofSource(BookSource source) => BookSearchIndex(
        pageCount: source.pageCount,
        textOf: source.textAt,
      );

  /// 总页数。翻页器/进度条的上限就是它。
  final int pageCount;

  final Future<String> Function(int page) _textOf;

  /// 页 → 小写原文，匹配用。判「这页已经索引过」也靠它。
  final Map<int, String> _lowered = <int, String>{};

  /// 页 → 原文，切 snippet 用。
  /// 为什么不在小写串上切：个别字符（如 U+0130）小写后长度会变，
  /// 下标就对不上原文了，snippet 会从半截字开始。
  final Map<int, String> _original = <int, String>{};

  /// 正在取的页。两个 search 并发时（比如用户连按两次搜索）
  /// 靠它避免同一页被抓两遍、调用次数翻倍。
  final Map<int, Future<void>> _inflight = <int, Future<void>>{};

  /// 已处理过的页数（读取失败的页也算处理过，理由见 [_load]）。
  int get indexedPages => _lowered.length;

  /// 索引进度 0..1。UI 画进度条 / 判断要不要显示「正在建立索引」用。
  double get progress {
    if (pageCount <= 0) return 1;
    final double value = _lowered.length / pageCount;
    return value > 1 ? 1 : value;
  }

  /// 全书都试过一遍了（含失败的页）。
  bool get done => pageCount <= 0 || _lowered.length >= pageCount;

  /// 在正文里找 [query]，返回按页码升序的命中。
  ///
  /// [limit] 是总命中数上限——列表只渲染前几条，翻完 300 页再截断是白干。
  /// [pagesPerTick] 是每次让出事件循环前最多连读多少页：整本索引可能要几十秒，
  /// 一口气 await 到底的话 UI 连 progress 都读不到，用户以为卡死。
  Future<List<BookHit>> search(
    String query, {
    int limit = 50,
    int pagesPerTick = 40,
  }) async {
    final String needle = query.trim().toLowerCase();
    // 空/全空白 query 直接返回，**一个 textOf 都不许调**：
    // 搜索框每敲一个字符就会触发一次，空串去建整本索引等于白白解压一本 EPUB。
    if (needle.isEmpty || limit <= 0 || pageCount <= 0) return <BookHit>[];

    final int perTick = pagesPerTick <= 0 ? 1 : pagesPerTick;
    final List<BookHit> hits = <BookHit>[];
    int sinceYield = 0;

    for (int page = 0; page < pageCount; page++) {
      if (hits.length >= limit) break;
      await _indexPage(page);
      if (++sinceYield >= perTick) {
        sinceYield = 0;
        await Future<void>.delayed(Duration.zero);
      }

      final String? lowered = _lowered[page];
      if (lowered == null || lowered.isEmpty) continue;
      final String original = _original[page] ?? '';

      // 一页里出现多次就回多条命中：用户要的是「第几页的哪一处」。
      int from = 0;
      while (hits.length < limit) {
        final int at = lowered.indexOf(needle, from);
        if (at < 0) break;
        hits.add(BookHit(
          page: page,
          startInPage: at,
          snippet: _snippetAround(original, at, at + needle.length),
        ));
        // +1 而不是 +needle.length：重叠命中（如 'aa' 在 'aaaa' 里）也要算。
        from = at + 1;
      }
    }
    return hits;
  }

  /// 确保第 [page] 页已索引；已索引过就立刻返回。
  Future<void> _indexPage(int page) {
    if (_lowered.containsKey(page)) return Future<void>.value();
    final Future<void>? running = _inflight[page];
    if (running != null) return running;
    final Future<void> future = _load(page);
    _inflight[page] = future;
    return future;
  }

  Future<void> _load(int page) async {
    String raw;
    try {
      raw = await _textOf(page);
    } catch (_) {
      // 单页坏掉（EPUB 某章 XHTML 解析抛异常、PDF 某页抽不出字）不该废掉
      // 整本搜索：记成空串，等同「这页没有命中」，继续往下走。
      // 记账是必要的——不记的话每次 search 都会重试这个坏页，越搜越慢。
      raw = '';
    } finally {
      // _inflight 的值类型是 Future，于是 Map.remove 的返回值也是个 Future。
      // 这一行只是注销登记，不是要等它（等它的是 _indexPage 的调用方），
      // 所以刻意丢弃返回值。
      // ignore: unawaited_futures
      _inflight.remove(page);
    }
    _lowered[page] = raw.toLowerCase();
    _original[page] = raw;
  }
}

/// snippet 上下文长度：命中前后各取约 24 个字。
/// 再长列表放不下，再短看不出语义。
const int _snippetPad = 24;

/// 从 [text] 的 [start]..[end] 这段命中周围取上下文，去换行、压空白。
///
/// 为什么不直接按 start-24 / end+24 切一刀就返回：
///   * 正文里的换行/连续空格原样塞进列表会撑乱行高，所以要压成单个空格；
///   * 下标会越界（命中在页首/页尾），必须先夹住——这里抛异常会让整条命中
///     变成搜索失败；
///   * 中文是单个 code unit，按 String 切不会劈错；但 emoji 是代理对，
///     切在代理对中间就是乱码，所以边界各让一步。
String _snippetAround(String text, int start, int end, {int pad = _snippetPad}) {
  if (text.isEmpty) return '';
  int from = start - pad;
  if (from < 0) from = 0;
  int to = end + pad;
  if (to > text.length) to = text.length;
  if (from > to) from = to;
  if (from > 0 && from < text.length && _isLowSurrogate(text.codeUnitAt(from))) {
    from++;
  }
  if (to > from && _isHighSurrogate(text.codeUnitAt(to - 1))) to--;
  if (to <= from) return '';
  return text.substring(from, to).replaceAll(RegExp(r'\s+'), ' ').trim();
}

bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;

bool _isLowSurrogate(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;

/// 笔记侧过滤要用的**最小**字段集。
///
/// 为什么不直接收 NotesNote：那个模型正被另一个人改（抽宿主、加 body）。
/// 搜索只认这四个 getter，谁 implements NoteRecord 谁就能被过滤，
/// 于是这边编译不会因为别人的模型改动而红。
/// [page] 不参与匹配（过滤逻辑用不到），但调用方要把命中映射回原页，
/// 所以留在接口里。
abstract class NoteRecord {
  String get id;

  String get label;

  String get body;

  int? get page;
}

/// 一条笔记命中。
class NoteHit {
  const NoteHit({required this.id, required this.inBody, this.snippet});

  /// 对应 [NoteRecord.id]，调用方拿它回查原笔记。
  final String id;

  /// 命中上下文；允许 null 是为了让实现方省事（比如 label 命中时可以不给）。
  final String? snippet;

  /// true = 只有正文命中；false = 标题(label)命中。
  final bool inBody;

  @override
  String toString() => 'NoteHit($id, inBody: $inBody)';
}

/// 按 [query] 过滤笔记，**纯函数**：不读盘、不改入参、可重复调用。
///
/// 排序规则：label 命中的排在 body 命中的前面。
/// 为什么不是按笔记原顺序：label 是摘录/标题，命中它通常就是用户要找的那条；
/// 混在一起排的话，正文里随便一句「的」就能把真正的目标顶下去。
/// 一条笔记最多回一条命中（label 命中就不再看 body），避免同一笔记刷屏。
List<NoteHit> filterNotes(
  Iterable<NoteRecord> notes,
  String query, {
  int limit = 50,
}) {
  final String needle = query.trim().toLowerCase();
  if (needle.isEmpty || limit <= 0) return <NoteHit>[];

  final List<NoteHit> labelHits = <NoteHit>[];
  final List<NoteHit> bodyHits = <NoteHit>[];

  for (final NoteRecord note in notes) {
    final String label = note.label;
    final int labelAt = label.toLowerCase().indexOf(needle);
    if (labelAt >= 0) {
      labelHits.add(NoteHit(
        id: note.id,
        inBody: false,
        // label 通常很短，命中处取上下文就等于 label 本身；仍走统一清洗，
        // 免得 label 里带换行（用户手输的）时列表被撑开。
        snippet: _snippetAround(label, labelAt, labelAt + needle.length),
      ));
      continue;
    }
    final String body = note.body;
    final int bodyAt = body.toLowerCase().indexOf(needle);
    if (bodyAt >= 0) {
      bodyHits.add(NoteHit(
        id: note.id,
        inBody: true,
        snippet: _snippetAround(body, bodyAt, bodyAt + needle.length),
      ));
    }
  }

  final List<NoteHit> merged = <NoteHit>[...labelHits, ...bodyHits];
  return merged.length <= limit ? merged : merged.sublist(0, limit);
}
