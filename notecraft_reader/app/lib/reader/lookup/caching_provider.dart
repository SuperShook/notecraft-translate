/// 翻译结果的**缓存装饰器**：同一段文字不重复请求（省时间、省额度）。
///
/// 为什么不塞进各个 provider：缓存是横切关注点，装饰在最外层最省事，
/// 换 provider / 加 provider 都不用管它（开闭原则）。
///
/// 两层缓存：
/// 1. 内存 LRU（当前会话，毫秒级命中）；
/// 2. 可选磁盘缓存（宿主注入读写函数，跨会话命中；没注入就只有内存）。
///
/// 键 = `providerId|targetLang|文本的稳定哈希`。
///
/// **必须用自己算的稳定哈希**：Dart 的 `String.hashCode` 在不同进程之间
/// **不保证一致**（哈希种子会变），拿它当缓存键会串数据 —— 实测出现过
/// "Countries and Concepts…" 被翻成另一段毫不相干的文字，就是键撞了。
library;

import 'dart:convert';

import 'lookup_models.dart';

/// 磁盘缓存读写（宿主注入；返回 null = 没命中）。
typedef CacheRead = Future<String?> Function(String key);
typedef CacheWrite = Future<void> Function(String key, String value);

class CachingProvider implements LookupProvider {
  CachingProvider({
    required this.inner,
    this.targetLang = 'zh-CN',
    this.maxEntries = 400,
    this.ttl = const Duration(days: 7),
    this.read,
    this.write,
    this.configKey = '',
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final LookupProvider inner;
  final String targetLang;
  final int maxEntries;
  final Duration ttl;
  final CacheRead? read;
  final CacheWrite? write;

  /// **决定译文的服务配置指纹**（不含密钥）。
  ///
  /// 为什么必须有：`inner.id` 对 AI 服务永远是 `ai` —— 换模型、换端点、
  /// 换提示词之后 id 不变，同一段文字会命中**旧配置**的译文，用户根本没法
  /// 比较新配置。源语言（[from]）同样会改变译文，也必须进键。
  ///
  /// 由构造处（宿主）一次生成，例如 `ai|deepseek-chat|api.deepseek.com|p3`。
  final String configKey;

  /// 时钟（测试注入；生产就是 `DateTime.now`）。
  final DateTime Function() _clock;

  final Map<String, ({LookupResult result, DateTime at})> _mem =
      <String, ({LookupResult result, DateTime at})>{};

  @override
  String get id => inner.id;

  @override
  String get name => inner.name;

  @override
  LookupKind get kind => inner.kind;

  /// 稳定键：provider + 目标语言 + 文本长度 + **FNV-1a 哈希** + 前 24 字。
  ///
  /// FNV-1a 是自己算的，跨进程/跨平台一致；再带上长度与前 24 字，
  /// 碰撞概率低到可以忽略（真撞了也只是缓存命中错，不会写坏数据）。
  String keyFor(String text, {String? to, String? from}) {
    final String t = text.trim();
    final String head = t.length <= 24 ? t : t.substring(0, 24);
    final String cfg = configKey.isEmpty ? inner.id : '$inner.id~$configKey';
    return '$cfg|${from ?? 'auto'}>${to ?? targetLang}|${t.length}|'
        '${stableHash(t)}|$head';
  }

  /// FNV-1a 32 位：稳定、无依赖、够快。
  static String stableHash(String s) {
    int h = 0x811C9DC5;
    for (final int c in s.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return h.toRadixString(16);
  }

  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    final String t = text.trim();
    if (t.isEmpty) return LookupResult.empty(text);
    final String key = keyFor(t, to: to, from: from);

    final ({LookupResult result, DateTime at})? mem = _mem[key];
    if (mem != null && _clock().difference(mem.at) < ttl) {
      return mem.result;
    }

    // 磁盘层（跨会话）
    final CacheRead? rd = read;
    if (rd != null) {
      try {
        final String? raw = await rd(key);
        if (raw != null) {
          final LookupResult? r = decodeEnvelope(raw, t);
          if (r != null) {
            _remember(key, r);
            return r;
          }
        }
      } catch (_) {/* 缓存坏了就当没命中 */}
    }

    final LookupResult result = await inner.lookup(t, from: from, to: to);
    // **坏结果不进缓存**：译文等于原文（没翻）、或明显是错误串（含 INVALID/ERROR），
    // 缓存下来会一直返回同一个坏值，用户看到的就是"翻译有问题"。
    final bool bad = result.isEmpty ||
        result.entries.first.translation.trim() == t ||
        result.entries.first.translation.toUpperCase().contains('INVALID') ||
        result.entries.first.translation.toUpperCase().contains('ERROR');
    if (!result.isEmpty && !bad) {
      _remember(key, result);
      final CacheWrite? wr = write;
      if (wr != null) {
        try {
          await wr(key, encodeEnvelope(result));
        } catch (_) {}
      }
    }
    return result;
  }

  /// 磁盘信封：**把写入时间存进去**，否则"读出来就当新的"会让 TTL 永远不生效
  /// （T07 Q21：内存过期后能从同一条磁盘条目立刻续命，跨会话有效期形同虚设）。
  String encodeEnvelope(LookupResult r) => jsonEncode(<String, Object?>{
        'v': 1,
        'at': _clock().millisecondsSinceEpoch,
        'e': encode(r),
      });

  /// 解信封；过期/无时间戳（旧格式）/坏数据一律返回 null = 缓存未命中。
  ///
  /// 旧格式（没 `at`）**只失效一次**：不让 7 天前的老译文继续冒充新结果。
  LookupResult? decodeEnvelope(String raw, String query) {
    Object? dec;
    try {
      dec = jsonDecode(raw);
    } catch (_) {
      return decode(raw, query); // 兼容极老格式（裸条目）
    }
    if (dec is! Map) return null;
    final Object? at = dec['at'];
    if (at is! int) return null; // 旧格式无时间戳 → 判失效
    final int ageMs = _clock().millisecondsSinceEpoch - at;
    if (ageMs < 0 || ageMs > ttl.inMilliseconds) return null; // 未来/过期都当无效
    final Object? body = dec['e'];
    if (body is! String) return null;
    return decode(body, query);
  }

  void _remember(String key, LookupResult r) {
    if (_mem.length >= maxEntries) {
      _mem.remove(_mem.keys.first); // 简易 FIFO
    }
    _mem[key] = (result: r, at: _clock());
  }

  /// 只存"第一条译文 + 来源"，够用且小。
  String encode(LookupResult r) => jsonEncode(<String, Object?>{
        'source': r.entries.first.source,
        'word': r.entries.first.word,
        'translation': r.entries.first.translation,
        'definitions': r.entries.first.definitions,
      });

  LookupResult? decode(String raw, String query) {
    try {
      final Object? d = jsonDecode(raw);
      if (d is! Map) return null;
      final Object? translation = d['translation'];
      final Object? definitions = d['definitions'];
      return LookupResult(query: query, entries: <LookupEntry>[
        LookupEntry(
          source: (d['source'] as String?) ?? 'cache',
          word: (d['word'] as String?) ?? query,
          translation: translation is String ? translation : '',
          definitions: definitions is List
              ? <String>[
                  for (final Object? x in definitions)
                    if (x is String) x,
                ]
              : const <String>[],
        ),
      ]);
    } catch (_) {
      return null;
    }
  }
}
