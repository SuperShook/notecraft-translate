/// 内置在线 provider：有道 suggest（查词）+ Google 翻译（整句）。
///
/// 两者都是**免费、免 key** 的公开接口：
/// · 有道：`dict.youdao.com/suggest?doctype=json`（返回 JSON，无需登录）；
/// · Google：`translate.googleapis.com/translate_a/single?client=gtx`（无需 key）。
///
/// 风险如实写在这里：这类接口**不是官方承诺的开放 API**，随时可能改版/限流。
/// 所以它们都实现同一个 [LookupProvider] 接口 —— 坏了只换实现，不动 UI。
library;

import '../lookup_models.dart';

/// HTTP 取 JSON 的抽象（宿主注入真实实现，测试注入假实现，**测试不打外网**）。
typedef JsonGetter = Future<Object?> Function(Uri uri);

/// 有道 suggest：英文/中文查词。
class YoudaoSuggestProvider implements LookupProvider {
  YoudaoSuggestProvider(this.getJson, {this.lang = 'en'});

  final JsonGetter getJson;
  final String lang;

  @override
  String get id => 'youdao';

  @override
  String get name => '有道词典';

  @override
  LookupKind get kind => LookupKind.dictionary;

  /// 仅本地拼 URL，便于测试断言。
  Uri endpointFor(String word) => Uri.https(
        'dict.youdao.com',
        '/suggest',
        <String, String>{'num': '5', 'doctype': 'json', 'q': word},
      );

  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    final String q = text.trim();
    if (q.isEmpty) return LookupResult.empty(text);
    final Object? raw = await getJson(endpointFor(q));
    if (raw == null) {
      return LookupResult.empty(q, error: '网络错误或接口不可用');
    }
    return _parse(raw, q);
  }

  LookupResult _parse(Object? raw, String query) {
    if (raw is! Map) return LookupResult.empty(query);
    final Object? result = raw['result'];
    if (result is! Map) return LookupResult.empty(query);
    final Object? data = result['data'];
    if (data is! List) return LookupResult.empty(query);

    final List<LookupEntry> entries = <LookupEntry>[];
    for (final Object? item in data) {
      if (item is! Map) continue;
      final Object? entry = item['entry'];
      final Object? explain = item['explain'];
      if (entry is! String || explain is! String || explain.trim().isEmpty) {
        continue;
      }
      entries.add(LookupEntry(
        source: 'youdao',
        word: entry,
        definitions: <String>[
          for (final String line in explain.split('\n'))
            if (line.trim().isNotEmpty) line.trim(),
        ],
      ));
      if (entries.length >= 3) break; // 词条候选最多 3 个，够用
    }
    if (entries.isEmpty) return LookupResult.empty(query);
    return LookupResult(query: query, entries: entries);
  }
}

/// Google 翻译（免费 gtx 通道）：整句/整段翻译。
class GoogleTranslateProvider implements LookupProvider {
  GoogleTranslateProvider(this.getJson, {this.to = 'zh-CN'});

  final JsonGetter getJson;
  final String to;

  @override
  String get id => 'google';

  @override
  String get name => 'Google 翻译';

  @override
  LookupKind get kind => LookupKind.translation;

  Uri endpointFor(String text, {String? toLang}) => Uri.https(
        'translate.googleapis.com',
        '/translate_a/single',
        <String, String>{
          'client': 'gtx',
          'sl': 'auto',
          'tl': toLang ?? to,
          'dt': 't',
          'q': text,
        },
      );

  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    final String q = text.trim();
    if (q.isEmpty) return LookupResult.empty(text);
    final Object? raw = await getJson(endpointFor(q, toLang: to));
    return _parse(raw, q);
  }

  /// 返回结构：`[[["译文","原文",…], […] ], null, "源语言"]`
  LookupResult _parse(Object? raw, String query) {
    if (raw is! List || raw.isEmpty) return LookupResult.empty(query);
    final Object? segs = raw.first;
    if (segs is! List) return LookupResult.empty(query);

    final StringBuffer buffer = StringBuffer();
    for (final Object? seg in segs) {
      if (seg is! List || seg.isEmpty) continue;
      final Object? piece = seg.first;
      if (piece is String) buffer.write(piece);
    }
    final String translated = buffer.toString().trim();
    if (translated.isEmpty) return LookupResult.empty(query);
    return LookupResult(query: query, entries: <LookupEntry>[
      LookupEntry(source: 'google', word: query, translation: translated),
    ]);
  }
}
