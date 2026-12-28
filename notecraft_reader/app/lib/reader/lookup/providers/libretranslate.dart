/// LibreTranslate：**可自建**的免费翻译服务（对应 zotero 插件的 `libretranslate`）。
///
/// 为什么值得加：
/// · 官方实例免 key（有速率限制），**自建则完全免费、隐私最好**（不出本机网络）；
/// · 接口极简（POST JSON），是"再加一个 provider"最好的模板。
///
/// 照 zotero 的做法：新服务 = 一个文件 + 注册表里加一条元数据（见 `provider_meta.dart`）。
library;

import '../lookup_models.dart';

/// POST JSON 的抽象（宿主注入；测试注入假实现）。
typedef JsonPost = Future<Object?> Function(
  Uri uri,
  Map<String, String> headers,
  Object body,
);

class LibreTranslateProvider implements LookupProvider {
  LibreTranslateProvider(
    this.postJson, {
    this.baseUrl = 'https://libretranslate.com',
    this.to = 'zh',
    this.apiKey = '',
  });

  final JsonPost postJson;

  /// 自建实例地址，例如 `http://127.0.0.1:5000`。
  final String baseUrl;

  /// LibreTranslate 用两字母语言码：zh / en / ja。
  final String to;

  /// 部分公共实例要求 key（可在设置里填）。
  final String apiKey;

  @override
  String get id => 'libretranslate';

  @override
  String get name => 'LibreTranslate';

  @override
  LookupKind get kind => LookupKind.translation;

  Uri get endpoint {
    final String base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return Uri.parse('$base/translate');
  }

  Map<String, Object?> bodyFor(String text, {String? toLang}) =>
      <String, Object?>{
        'q': text,
        'source': 'auto',
        'target': _short(toLang ?? to),
        'format': 'text',
        if (apiKey.isNotEmpty) 'api_key': apiKey,
      };

  /// `zh-CN` → `zh`（这个服务只认两位）。
  String _short(String lang) {
    final String l = lang.trim().toLowerCase();
    if (l.length <= 2) return l;
    return l.split(RegExp(r'[-_]')).first;
  }

  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    final String q = text.trim();
    if (q.isEmpty) return LookupResult.empty(text);
    final Object? raw = await postJson(
      endpoint,
      const <String, String>{'Content-Type': 'application/json'},
      bodyFor(q, toLang: to),
    );
    if (raw is! Map) return LookupResult.empty(q);
    final Object? translated = raw['translatedText'];
    if (translated is! String || translated.trim().isEmpty) {
      return LookupResult.empty(q);
    }
    return LookupResult(query: q, entries: <LookupEntry>[
      LookupEntry(
          source: 'libretranslate', word: q, translation: translated.trim()),
    ]);
  }
}
