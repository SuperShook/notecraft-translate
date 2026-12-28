/// 查词 / 翻译的结果模型与 provider 抽象。
///
/// 用户 2026-11-13 的定位：
/// · **不内置词典**（占体积），但**允许用户导入第三方词典**（欧路就是这么做的）；
/// · 内置只做"免费、免 key 的在线源"+"本机应用桥接"；
/// · 悬停取词只是 UI，真正干活的是这里定义的 provider。
///
/// 设计约束（都是为了"换引擎不改 UI"）：
/// 1. 一个 provider 只回答"这段文字是什么词/什么意思"，不关心谁调用它；
/// 2. 失败返回 [LookupResult.empty]，**不抛异常**（查不到是常态）；
/// 3. 所有 provider 都必须有超时；链式调用按顺序降级。
library;

/// 一条释义（来自某个 provider）。
class LookupEntry {
  const LookupEntry({
    required this.source,
    required this.word,
    this.phonetic = '',
    this.definitions = const <String>[],
    this.translation = '',
    this.examples = const <String>[],
  });

  /// 来源标识：`youdao` / `google` / `local:xxx` / `bridge:eudic`。
  final String source;

  /// 命中的词（可能与查询词不同，例如词形还原后）。
  final String word;

  /// 音标，例如 `/həˈləʊ/`。
  final String phonetic;

  /// 释义行（词性 + 解释）。
  final List<String> definitions;

  /// 整句翻译结果（查词时为空）。
  final String translation;

  /// 例句（可选）。
  final List<String> examples;

  bool get isEmpty =>
      definitions.isEmpty && translation.isEmpty && examples.isEmpty;
}

/// 一次查询的结果：可能命中多个来源（链式 provider 会收集成功的那些）。
class LookupResult {
  const LookupResult({
    required this.query,
    required this.entries,
    this.error = '',
  });

  const LookupResult.empty(String query, {String error = ''})
      : this(query: query, entries: const <LookupEntry>[], error: error);

  final String query;
  final List<LookupEntry> entries;

  /// 失败原因（成功时为空）。给人看的一句话，例如"AI：401 密钥无效"。
  ///
  /// 为什么放在结果里而不是抛异常：查不到是**常态**，抛异常会让每个调用点都写 try；
  /// 但 UI 又需要"为什么没查到"，所以用这个字段带回去。
  final String error;

  bool get isEmpty => entries.isEmpty;
}

/// 发请求前清洗文本 —— **PDF 文本踩过的坑**。
///
/// pdfium 抽出来的文字偶尔带**孤立代理项**（0xD800–0xDFFF）或控制字符，
/// Dart 把它们编码成 UTF-8 时会抛：
///   `Invalid argument (string): Contains invalid characters.`
/// 表现就是"EPUB 能翻、PDF 不能翻"（同一套侧栏、同样的调用）。
///
/// 处理：丢掉孤立代理项、控制字符（保留 \t \n \r）、替换字符 U+FFFD。
String sanitizeForRequest(String text) {
  final StringBuffer b = StringBuffer();
  for (final int r in text.runes) {
    if (r >= 0xD800 && r <= 0xDFFF) continue; // 孤立代理项
    if (r == 0xFFFD) continue; // 替换字符
    if (r < 0x20 && r != 0x09 && r != 0x0A && r != 0x0D) continue; // 控制符
    if (r == 0x7F) continue;
    b.writeCharCode(r);
  }
  return b.toString();
}

/// 判断"这段文字是不是根本没法翻"。
///
/// 场景（用户 2026-11-14 问的）：有些原生 PDF 的字体**没有 ToUnicode 表**，
/// 抽出来的文字全是方块/乱码（复制出来也是方块）。这种文本发给翻译引擎，
/// 只会得到一段同样没意义的译文，还白花钱。
///
/// **判据必须保守**（宁可放过不可误杀）：早先用"有效字符占比 < 30%"，
/// 会把"数字/符号多的表格选区"误判成乱码。现在只认三种**确凿**情况：
/// 1. 一个字母/数字/汉字/假名/谚文都没有；
/// 2. 替换字符 U+FFFD 占比 > 10%；
/// 3. 方块/几何图形字符（■□▪▫●○◆◇ 等）占比 > 30%。
bool looksLikeUnusableText(String text) {
  final String t = text.trim();
  if (t.isEmpty) return true;
  int total = 0;
  int useful = 0;
  int broken = 0;
  int boxes = 0;
  for (final int r in t.runes) {
    if (r == 0x20 || r == 0x09 || r == 0x0A || r == 0x0D) continue;
    total++;
    if (r == 0xFFFD) {
      broken++;
      continue;
    }
    final bool letter = (r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A);
    final bool digit = r >= 0x30 && r <= 0x39;
    final bool cjk = (r >= 0x4E00 && r <= 0x9FFF) ||
        (r >= 0x3040 && r <= 0x30FF) ||
        (r >= 0xAC00 && r <= 0xD7AF) ||
        (r >= 0x3400 && r <= 0x4DBF);
    if (letter || digit || cjk) {
      useful++;
      continue;
    }
    // 方块 / 几何图形 / 杂项符号：字体缺表时最常见的"豆腐块"
    if ((r >= 0x25A0 && r <= 0x25FF) ||
        (r >= 0x2580 && r <= 0x259F) ||
        (r >= 0x2B00 && r <= 0x2BFF) ||
        (r >= 0x25A1 && r <= 0x25A1)) {
      boxes++;
    }
  }
  if (total == 0) return true;
  if (useful == 0) return true; // 一个能认的字都没有
  if (broken / total > 0.10) return true;
  if (boxes / total > 0.30) return true;
  return false;
}

/// provider 能力声明：UI 据此决定"显示词卡"还是"显示译文"。
enum LookupKind {
  /// 词典（给词 → 释义、音标）。
  dictionary,

  /// 翻译（给句子 → 译文）。
  translation,
}

/// 查词/翻译只有一个入口。
abstract class LookupProvider {
  /// 稳定标识，设置里存它。
  String get id;

  /// 展示名。
  String get name;

  LookupKind get kind;

  /// 查询。[text] 已由调用方 trim；超时由实现自己保证（见 [withTimeout]）。
  Future<LookupResult> lookup(String text, {String? from, String? to});
}

/// 给 provider 统一加超时：超时就当"没查到"，不把异常抛给 UI。
Future<LookupResult> withTimeout(
  Future<LookupResult> Function() task,
  Duration timeout,
  String query,
) async {
  try {
    return await task().timeout(timeout);
  } catch (_) {
    return LookupResult.empty(query);
  }
}

/// 链式 provider：按顺序尝试，**第一个有结果的赢**，其余跳过（省流量、快）。
///
/// 为什么不是"全部并发取并集"：查词场景要的是**快**，用户鼠标停在词上等 300ms
/// 就想要结果；并发多个源会让最慢的那个决定体验。以后需要"多源对照"再加一个
/// [LookupStrategy.merge]。
class ChainProvider implements LookupProvider {
  ChainProvider(this.providers, {this.timeout = const Duration(seconds: 3)});

  final List<LookupProvider> providers;
  final Duration timeout;

  @override
  String get id => 'chain';

  @override
  String get name => '链式查询';

  @override
  LookupKind get kind => LookupKind.dictionary;

  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    for (final LookupProvider p in providers) {
      final LookupResult r =
          await withTimeout(() => p.lookup(text, from: from, to: to), timeout, text);
      if (!r.isEmpty) return r;
    }
    return LookupResult.empty(text);
  }
}

/// 极简内存缓存：同一个词在 [ttl] 内不重复请求。
///
/// 悬停取词会**反复**查同一个词（鼠标在词上抖一下就是两次），没有缓存会把
/// 免费接口打限流。
class LookupCache {
  LookupCache({this.ttl = const Duration(hours: 1), this.maxEntries = 200});

  final Duration ttl;
  final int maxEntries;
  final Map<String, ({LookupResult result, DateTime at})> _map =
      <String, ({LookupResult result, DateTime at})>{};

  LookupResult? get(String query) {
    final ({LookupResult result, DateTime at})? hit = _map[query];
    if (hit == null) return null;
    if (DateTime.now().difference(hit.at) > ttl) {
      _map.remove(query);
      return null;
    }
    return hit.result;
  }

  void put(String query, LookupResult result) {
    if (_map.length >= maxEntries) {
      _map.remove(_map.keys.first); // 简易 FIFO，够用
    }
    _map[query] = (result: result, at: DateTime.now());
  }
}
