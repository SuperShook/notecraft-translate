// 多 wire 协议适配（RetainPDF provider_runtime 的简化版）：
//   · openai    ：POST {base}/chat/completions，choices[0].message.content
//   · anthropic ：POST {base}/messages，x-api-key + anthropic-version，content[0].text
//   · responses ：POST {base}/responses，output_text 或 output[].content[].text
// 纯函数（请求构造 / 响应解析）便于单测；网络仍由宿主注入的 postJson 负责。
library;

enum WireProtocol { openai, anthropic, responses }

WireProtocol wireProtocolFromString(String? raw) {
  final String s = (raw ?? '').trim().toLowerCase();
  if (s == 'anthropic' || s == 'claude') return WireProtocol.anthropic;
  if (s == 'responses' || s == 'openai-responses')
    return WireProtocol.responses;
  return WireProtocol.openai;
}

String wireEndpoint(String baseUrl, WireProtocol p) {
  String base = baseUrl.trim();
  while (base.endsWith('/')) {
    base = base.substring(0, base.length - 1);
  }
  switch (p) {
    case WireProtocol.anthropic:
      return base + '/messages';
    case WireProtocol.responses:
      return base + '/responses';
    case WireProtocol.openai:
      return base + '/chat/completions';
  }
}

Map<String, String> wireHeaders(
  WireProtocol p,
  String apiKey, {
  bool stream = false,
}) {
  final String key = apiKey.replaceAll(RegExp(r'\s+'), '');
  final Map<String, String> h = <String, String>{
    'Content-Type': 'application/json',
  };
  switch (p) {
    case WireProtocol.anthropic:
      if (key.isNotEmpty) h['x-api-key'] = key;
      h['anthropic-version'] = '2023-06-01';
      break;
    case WireProtocol.openai:
    case WireProtocol.responses:
      if (key.isNotEmpty) h['Authorization'] = 'Bearer ' + key;
      if (stream) h['Accept'] = 'text/event-stream';
      break;
  }
  return h;
}

Map<String, Object?> wireBody(
  WireProtocol p, {
  required String model,
  required String system,
  required String user,
  double temperature = 0.2,
  bool stream = false,
  int maxTokens = 4096,
}) {
  switch (p) {
    case WireProtocol.openai:
      return <String, Object?>{
        'model': model,
        'temperature': temperature,
        'stream': stream,
        'messages': <Object?>[
          <String, Object?>{'role': 'system', 'content': system},
          <String, Object?>{'role': 'user', 'content': user},
        ],
      };
    case WireProtocol.anthropic:
      return <String, Object?>{
        'model': model,
        'max_tokens': maxTokens,
        'temperature': temperature,
        'system': system,
        'messages': <Object?>[
          <String, Object?>{'role': 'user', 'content': user},
        ],
      };
    case WireProtocol.responses:
      return <String, Object?>{
        'model': model,
        'temperature': temperature,
        'input': <Object?>[
          <String, Object?>{'role': 'system', 'content': system},
          <String, Object?>{'role': 'user', 'content': user},
        ],
      };
  }
}

/// 从响应 JSON 里取文本；结构不对返回 null（调用方抛「响应里没有 content」）。
String? parseWireContent(WireProtocol p, Object? raw) {
  if (raw is! Map) return null;
  switch (p) {
    case WireProtocol.openai:
      final Object? choices = raw['choices'];
      if (choices is! List || choices.isEmpty) return null;
      final Object? first = choices.first;
      if (first is! Map) return null;
      final Object? msg = first['message'];
      final Object? content = msg is Map ? msg['content'] : null;
      return content is String && content.trim().isNotEmpty ? content : null;
    case WireProtocol.anthropic:
      final Object? content = raw['content'];
      if (content is List) {
        final StringBuffer b = StringBuffer();
        for (final Object? c in content) {
          if (c is Map && c['type'] == 'text' && c['text'] is String) {
            b.write(c['text'] as String);
          }
        }
        final String s = b.toString();
        return s.trim().isEmpty ? null : s;
      }
      return null;
    case WireProtocol.responses:
      final Object? ot = raw['output_text'];
      if (ot is String && ot.trim().isNotEmpty) return ot;
      final Object? output = raw['output'];
      if (output is List) {
        final StringBuffer b = StringBuffer();
        for (final Object? o in output) {
          if (o is! Map) continue;
          final Object? content = o['content'];
          if (content is! List) continue;
          for (final Object? c in content) {
            if (c is Map && c['type'] == 'output_text' && c['text'] is String) {
              b.write(c['text'] as String);
            }
          }
        }
        final String s = b.toString();
        return s.trim().isEmpty ? null : s;
      }
      return null;
  }
}
