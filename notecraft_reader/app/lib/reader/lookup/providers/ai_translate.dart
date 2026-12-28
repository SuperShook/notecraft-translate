/// 更多翻译 provider：**AI 翻译** / MyMemory / DeepL。
///
/// 用户在 2026-11-14 的要求：「词典不重要，翻译才重要；翻译一定要有多种方法可选；
/// 尤其想支持 AI 翻译。」
///
/// 参考 Readest 的做法（[官方文档](https://www.readest.com/docs/translate)）：
/// 请求**直接从设备发往 provider**，provider 可插拔、各自在设置里配 key。
/// 所以我们这里也是同一个思路：一个 provider = 一个可选方法。
///
/// 三种都实现 [LookupProvider]，HTTP 全部注入（测试不打外网）。
library;

import '../lookup_models.dart';

import 'package:flutter_ocr/ocr/translate/wire_protocol.dart';

/// 发 POST 的抽象（宿主注入真实 http，测试注入假实现）。
typedef JsonPoster = Future<Object?> Function(
  Uri uri,
  Map<String, String> headers,
  Object body,
);

/// **默认**翻译提示词：要求结构化 JSON（译文 + 备选 + 译注）。
///
/// 为什么要 JSON 而不是纯文本：结构化之后侧栏才能显示**备选译文**与**译注**，
/// 这两样是"翻译好不好用"的分水岭（照 DeepTutor 的做法）。
/// 模型不听话时逐段翻译会降级成纯文本，不会显示空白。
const String kStructuredTranslatePrompt = '''
You are a professional translator. Translate the user text into {target}.

Return ONLY this JSON object, nothing else:
{"translation":"the translation","alternatives":["optional alternative"],"note":"optional translator note"}

Rules for the content:
- Translate the whole text; keep the same number of paragraphs and line breaks.
- Keep Markdown syntax intact (**, *, #, -, >, |). Keep code blocks and inline `code` unchanged.
- Do NOT translate code, identifiers, URLs, file paths, math formulas, or names conventionally left as-is.
- Keep numbers, units and citation markers exactly as written.
- If a sentence is already in the target language, keep it unchanged.
- Provide 0 to 3 alternatives ONLY when they materially change meaning or register.
- Put a short note only when a term needs explanation; otherwise use "".
''';

/// 按开关生成提示词：要不要备选、要不要译注、要不要上下文。
///
/// 为什么动态生成而不是写死：备选/译注/上下文**都花 token**，
/// 用户要能自己关（用户 2026-11-14：「这玩意不应该直接交给 ai 提示词吗」——
/// 对，所以这里就是把开关直接映射成提示词里的字段要求）。
String buildTranslatePrompt({
  bool wantAlternatives = true,
  bool wantNote = true,
  bool useContext = false,
}) {
  final List<String> fields = <String>[
    '"translation":"the translation"',
    if (wantAlternatives) '"alternatives":["optional alternative"]',
    if (wantNote) '"note":"optional translator note"',
  ];
  final StringBuffer b = StringBuffer()
    ..writeln('You are a professional translator.')
    ..writeln()
    ..writeln('Return ONLY this JSON object, nothing else:')
    ..writeln('{${fields.join(',')}}')
    ..writeln()
    ..writeln('Rules for the content:')
    ..writeln(
      '- Translate the whole text; keep the same number of paragraphs and line breaks.',
    )
    ..writeln(
      '- Keep Markdown syntax intact (**, *, #, -, >, |). Keep code blocks and inline `code` unchanged.',
    )
    ..writeln(
      '- Do NOT translate code, identifiers, URLs, file paths, math formulas, or names conventionally left as-is.',
    )
    ..writeln('- Keep numbers, units and citation markers exactly as written.')
    ..writeln(
      '- If a sentence is already in the target language, keep it unchanged.',
    );
  if (wantAlternatives) {
    b.writeln(
      '- Provide 0 to 3 alternatives ONLY when they materially change meaning or register.',
    );
  } else {
    b.writeln(
      '- Do not provide alternative translations; omit that field entirely.',
    );
  }
  if (wantNote) {
    b.writeln(
      '- Put a short "note" only when a term needs explanation; otherwise use an empty string.',
    );
  } else {
    b.writeln('- Do not provide a translator note; omit that field entirely.');
  }
  if (useContext) {
    b.writeln();
    b.writeln(
      'The input is a JSON object with "selection" (translate this) and '
      '"surrounding_context" (read it only to disambiguate pronouns and terms; '
      'never translate it).',
    );
  }
  return b.toString().trimRight();
}

/// 纯文本翻译提示词（老路径，保留给"不要 JSON"的场合）。
///
/// 要点（都是实际翻译文档时踩出来的）：
/// 1. 只输出译文，不要解释/不要加"译文："；
/// 2. **保留 Markdown 与代码块**：代码、变量名、URL、行内代码不翻译；
/// 3. **保留分段与换行**：原文几段译文几段；
/// 4. 术语表由调用方追加（见 `glossary.dart`）；
/// 5. 目标语言用自然语言名（Chinese/Japanese…），比语言码更不容易被误解。
const String kDefaultTranslatePrompt = '''
You are a professional translator. Translate the user text into {target}.

Hard rules:
- Output ONLY the translation. No explanations, no notes, no "Translation:" prefix.
- Preserve the original structure: same number of paragraphs and line breaks.
- Keep Markdown syntax intact (**, *, #, -, >, |). Keep code blocks and inline `code` unchanged.
- Do NOT translate: code, identifiers, URLs, file paths, math formulas, proper nouns that are conventionally left as-is.
- Keep numbers, units and citation markers exactly as they are.
- If a sentence is already in the target language, keep it unchanged.
- If the text is a single word or phrase, give the most natural dictionary-style translation.
''';

/// AI 翻译配置（OpenAI 兼容的 `/chat/completions`）。
///
/// 之所以选 OpenAI 兼容协议：**一次实现，多个后端可用**——
/// DeepSeek、Moonshot、通义、OpenRouter、以及本机 **Ollama / LM Studio**（baseUrl 指向 localhost 即可）。
/// 这就是"AI 翻译"最省事的落地方式：用户自己填 baseUrl / model / key。
class AiTranslateConfig {
  const AiTranslateConfig({
    required this.baseUrl,
    required this.model,
    this.apiKey = '',
    this.targetLang = 'Chinese',
    this.temperature = 0.2,
    this.systemPrompt = kStructuredTranslatePrompt,
    this.wireProtocol = 'openai',
  });

  /// 例如 `https://api.deepseek.com/v1`、`http://127.0.0.1:11434/v1`（Ollama）。
  final String baseUrl;

  final String model;

  /// Ollama 等本地服务可以留空。
  final String apiKey;

  final String targetLang;

  final double temperature;

  final String systemPrompt;

  /// 接口协议：'openai'（默认 chat/completions）/ 'anthropic'（messages）/ 'responses'。
  final String wireProtocol;

  Uri get endpoint =>
      Uri.parse(wireEndpoint(baseUrl, wireProtocolFromString(wireProtocol)));

  String get systemText => systemPrompt.replaceAll('{target}', targetLang);

  AiTranslateConfig copyWith({String? targetLang, String? wireProtocol}) =>
      AiTranslateConfig(
        baseUrl: baseUrl,
        model: model,
        apiKey: apiKey,
        targetLang: targetLang ?? this.targetLang,
        temperature: temperature,
        systemPrompt: systemPrompt,
        wireProtocol: wireProtocol ?? this.wireProtocol,
      );
}

/// AI 翻译（OpenAI 兼容协议）。
class AiTranslateProvider implements LookupProvider {
  AiTranslateProvider(this.postJson, this.config);

  final JsonPoster postJson;
  final AiTranslateConfig config;

  @override
  String get id => 'ai';

  @override
  String get name => 'AI 翻译（${config.model}）';

  @override
  LookupKind get kind => LookupKind.translation;

  Map<String, String> get headers => <String, String>{
    'Content-Type': 'application/json',
    if (config.apiKey.isNotEmpty) 'Authorization': 'Bearer ${config.apiKey}',
  };

  Map<String, Object?> bodyFor(String text) => <String, Object?>{
    'model': config.model,
    'temperature': config.temperature,
    'stream': false,
    'messages': <Object?>[
      <String, Object?>{'role': 'system', 'content': config.systemText},
      <String, Object?>{'role': 'user', 'content': text},
    ],
  };

  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    final String q = text.trim();
    if (q.isEmpty) return LookupResult.empty(text);
    final Object? raw = await postJson(config.endpoint, headers, bodyFor(q));
    if (raw == null) {
      return LookupResult.empty(q, error: '网络错误 / 密钥无效 / 额度用完');
    }
    final String out = _extract(raw);
    if (out.isEmpty) return LookupResult.empty(q, error: '模型没有返回内容');
    return LookupResult(
      query: q,
      entries: <LookupEntry>[
        LookupEntry(source: 'ai', word: q, translation: out),
      ],
    );
  }

  /// 取 `choices[0].message.content`，并清掉模型偶尔加的引导语/引号。
  String _extract(Object? raw) {
    if (raw is! Map) return '';
    final Object? choices = raw['choices'];
    if (choices is! List || choices.isEmpty) return '';
    final Object? first = choices.first;
    if (first is! Map) return '';
    final Object? message = first['message'];
    if (message is! Map) return '';
    final Object? content = message['content'];
    if (content is! String) return '';
    return cleanTranslation(content);
  }
}

/// 清掉模型常见的越界输出（引号包裹、前缀"译文："）。
String cleanTranslation(String raw) {
  String s = raw.trim();
  // 去掉整体包裹的引号（中英文都处理）
  for (final (String left, String right) in <(String, String)>[
    ('"', '"'),
    ('“', '”'),
    ("'", "'"),
  ]) {
    if (s.length > 1 && s.startsWith(left) && s.endsWith(right)) {
      s = s.substring(left.length, s.length - right.length).trim();
    }
  }
  // 去掉一行式前缀
  for (final String prefix in <String>[
    '译文：',
    '翻译：',
    'Translation:',
    'Translated text:',
  ]) {
    if (s.toLowerCase().startsWith(prefix.toLowerCase())) {
      s = s.substring(prefix.length).trim();
    }
  }
  return s;
}

/// MyMemory：免费、免 key 的翻译接口（有每日额度，适合兜底）。
class MyMemoryProvider implements LookupProvider {
  MyMemoryProvider(this.getJson, {this.to = 'zh-CN'});

  final Future<Object?> Function(Uri uri) getJson;
  final String to;

  @override
  String get id => 'mymemory';

  @override
  String get name => 'MyMemory';

  @override
  LookupKind get kind => LookupKind.translation;

  /// MyMemory **不支持 `auto`** 作为源语言（会回 "AUTO IS AN INVALID SOURCE LANGUAGE"）。
  /// 所以这里按字符粗略判断源语言：含中日韩字符 → zh-CN，否则 en。
  static String guessSource(String text) {
    for (final int r in text.runes) {
      if ((r >= 0x4E00 && r <= 0x9FFF) || // 汉字
          (r >= 0x3040 && r <= 0x30FF) || // 日文假名
          (r >= 0xAC00 && r <= 0xD7AF)) {
        return 'zh-CN';
      }
    }
    return 'en';
  }

  Uri endpointFor(String text, {String? toLang}) {
    final String t = toLang ?? to;
    final String src = guessSource(text);
    // 源与目标相同会让它报错，这时换一个方向（英文原文就翻成中文）。
    final String dst = src == t ? (t.startsWith('zh') ? 'en' : 'zh-CN') : t;
    return Uri.https('api.mymemory.translated.net', '/get', <String, String>{
      'q': text,
      'langpair': '$src|$dst',
    });
  }

  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    final String q = text.trim();
    if (q.isEmpty) return LookupResult.empty(text);
    final Object? raw = await getJson(endpointFor(q, toLang: to));
    if (raw is! Map) return LookupResult.empty(q);
    final Object? data = raw['responseData'];
    if (data is! Map) return LookupResult.empty(q);
    final Object? translated = data['translatedText'];
    if (translated is! String || translated.trim().isEmpty) {
      return LookupResult.empty(q, error: '没有返回内容');
    }
    final String out = translated.trim();
    // MyMemory 失败时会把错误信息塞进 translatedText（例如
    // "'AUTO' IS AN INVALID SOURCE LANGUAGE ..."），不能当译文显示。
    final String upper = out.toUpperCase();
    if (upper.contains('INVALID') ||
        upper.contains('QUERY LENGTH LIMIT') ||
        upper.contains('MYMEMORY WARNING') ||
        upper.contains('ERROR')) {
      return LookupResult.empty(
        q,
        error: out.length > 80 ? out.substring(0, 80) : out,
      );
    }
    return LookupResult(
      query: q,
      entries: <LookupEntry>[
        LookupEntry(source: 'mymemory', word: q, translation: out),
      ],
    );
  }
}

/// DeepL：质量最好（需要免费 key，50 万字符/月）。
class DeepLTranslateProvider implements LookupProvider {
  DeepLTranslateProvider(this.postForm, {required this.apiKey, this.to = 'ZH'});

  /// 发送表单并取 JSON。
  final Future<Object?> Function(
    Uri uri,
    Map<String, String> headers,
    Map<String, String> form,
  )
  postForm;

  final String apiKey;

  /// DeepL 用大写语言码：`ZH` / `EN` / `JA`。
  final String to;

  @override
  String get id => 'deepl';

  @override
  String get name => 'DeepL';

  @override
  LookupKind get kind => LookupKind.translation;

  Uri get endpoint => Uri.https('api-free.deepl.com', '/v2/translate');

  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    final String q = text.trim();
    if (q.isEmpty) return LookupResult.empty(text);
    final Object? raw = await postForm(
      endpoint,
      <String, String>{'Authorization': 'DeepL-Auth-Key $apiKey'},
      <String, String>{'text': q, 'target_lang': to ?? this.to},
    );
    if (raw is! Map) return LookupResult.empty(q);
    final Object? tr = raw['translations'];
    if (tr is! List || tr.isEmpty) return LookupResult.empty(q);
    final Object? first = tr.first;
    if (first is! Map) return LookupResult.empty(q);
    final Object? t = first['text'];
    if (t is! String || t.trim().isEmpty) return LookupResult.empty(q);
    return LookupResult(
      query: q,
      entries: <LookupEntry>[
        LookupEntry(source: 'deepl', word: q, translation: t.trim()),
      ],
    );
  }
}
