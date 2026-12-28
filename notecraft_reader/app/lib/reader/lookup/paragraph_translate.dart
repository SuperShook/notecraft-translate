/// 逐段翻译：把长文本切成段落、逐段调用 provider、**按原结构拼回去**。
///
/// 为什么要它（用户 2026-11-14）：「AI 时代最想要 AI 翻译」，但 AI 一次翻整章会
/// 漏段、改分段、甚至自己加小标题。逐段翻译 + 结构保留是最小代价的解法。
///
/// 体积控制：这里**只有切分与拼接**，不引任何依赖、不碰网络（provider 由外部传）。
library;

import 'json_text.dart';
import 'lookup_models.dart';

/// 一段待翻译文本。[index] 是它在原文里的段号（用于失败时原位保留）。
class TranslateSegment {
  const TranslateSegment(this.index, this.text, {this.para = 0});

  final int index;
  final String text;

  /// 属于原文的第几段。**同一段被切开的多片共享同一个 para** ——
  /// 拼回时同段用换行、不同段用空行，否则长段落会被拆成好几个"段落"。
  final int para;
}

/// 把正文切成段落：按空行分段；单段过长（AI 上下文/token 限制）时再按句子切。
///
/// 规则刻意简单（不做 Markdown 解析）：
/// - 连续两个以上换行 = 段边界；
/// - 单段超过 [maxChars] 时，按句末标点（。！？.!?）切，切不动就硬切。
List<TranslateSegment> splitSegments(
  String text, {
  int maxChars = 1800,
}) {
  final String normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final List<String> blocks = <String>[];
  for (final String block in normalized.split(RegExp(r'\n{2,}'))) {
    final String t = block.trim();
    if (t.isEmpty) continue;
    blocks.add(t);
  }

  final List<TranslateSegment> out = <TranslateSegment>[];
  int index = 0;
  int para = 0;
  for (final String block in blocks) {
    if (block.length <= maxChars) {
      out.add(TranslateSegment(index++, block, para: para++));
      continue;
    }
    for (final String piece in _splitLong(block, maxChars)) {
      out.add(TranslateSegment(index++, piece, para: para));
    }
    para++;
  }
  return out;
}

bool _isHighSurrogate(int u) => u >= 0xD800 && u <= 0xDBFF;
bool _isLowSurrogate(int u) => u >= 0xDC00 && u <= 0xDFFF;

/// 极简 JSON 字符串转义（不引依赖）。
String _json(String v) {
  final StringBuffer b = StringBuffer('"');
  for (final int r in v.runes) {
    switch (r) {
      case 0x22:
        b.write(r'\"');
      case 0x5C:
        b.write(r'\\');
      case 0x0A:
        b.write(r'\n');
      case 0x0D:
        b.write(r'\r');
      case 0x09:
        b.write(r'\t');
      default:
        if (r < 0x20) {
          b.write('\\u${r.toRadixString(16).padLeft(4, '0')}');
        } else {
          b.writeCharCode(r);
        }
    }
  }
  b.write('"');
  return b.toString();
}

/// 长段落按句子切；句子本身仍超长就硬切。
List<String> _splitLong(String block, int maxChars) {
  // **maxChars 必须为正**：等于 0 时下面那个 while 永远不前进（substring(0,0)
  // 是空串、buffer 长度不变）⟹ 死循环。这里夹到 ≥1 并向上取整，
  // 让"有人传 0/负数"变成一个确定的安全值，而不是挂死 UI。
  final int limit = maxChars < 1 ? 1 : maxChars;
  final List<String> pieces = <String>[];
  final RegExp sentenceEnd = RegExp(r'(?<=[。！？!?；;])');
  String buffer = '';
  for (final String sentence in block.split(sentenceEnd)) {
    if (sentence.isEmpty) continue;
    if ((buffer + sentence).length <= limit) {
      buffer += sentence;
    } else {
      if (buffer.isNotEmpty) pieces.add(buffer.trim());
      buffer = sentence;
      while (buffer.length > limit) {
        // **切点不能落在代理项对中间**：切在两半之间，两个半字符会在下游
        // 清洗时各被丢弃（emoji 变没了），也可能让 JSON 转义出孤儿转义。
        int cut = limit;
        if (cut > 0 &&
            cut < buffer.length &&
            _isHighSurrogate(buffer.codeUnitAt(cut - 1)) &&
            _isLowSurrogate(buffer.codeUnitAt(cut))) {
          cut -= 1;
        }
        if (cut <= 0) cut = limit; // 极端情况（buffer 全是代理项）也不许停住
        pieces.add(buffer.substring(0, cut).trim());
        buffer = buffer.substring(cut);
      }
    }
  }
  if (buffer.trim().isNotEmpty) pieces.add(buffer.trim());
  return pieces;
}

/// 逐段翻译结果。
class ParagraphTranslation {
  const ParagraphTranslation({
    required this.pieces,
    required this.failures,
    this.paras = const <int>[],
    this.error = '',
    this.alternatives = const <String>[],
    this.notes = const <String>[],
  });

  /// 备选译文（跨段汇总，最多 3 条）。
  final List<String> alternatives;

  /// 译注（跨段汇总，最多 3 条）。
  final List<String> notes;

  /// 失败原因（取最后一次失败的那句，给人看）。
  final String error;

  /// 与 [splitSegments] 一一对应的译文（失败的段放原文）。
  final List<String> pieces;

  /// 与 [pieces] 一一对应的段号（拼回时决定用换行还是空行）。
  final List<int> paras;

  /// 失败的段号。
  final List<int> failures;

  /// 拼回整段文本：**同一段被切开的片用换行接，不同段之间空一行**。
  ///
  /// 早先一律用 `\n\n` 拼，长段落会被拆成好几个段落（看起来像被模型擅自分段）。
  String join() {
    if (pieces.isEmpty) return '';
    if (paras.length != pieces.length) return pieces.join('\n\n');
    final StringBuffer b = StringBuffer(pieces.first);
    for (int i = 1; i < pieces.length; i++) {
      b.write(paras[i] == paras[i - 1] ? '\n' : '\n\n');
      b.write(pieces[i]);
    }
    return b.toString();
  }

  bool get allFailed => pieces.isNotEmpty && failures.length == pieces.length;
  bool get hasFailure => failures.isNotEmpty;
}

/// 逐段翻译器：串行调用（免费接口并发会被限流），失败**保留原文**继续。
///
/// [onProgress] 每完成一段回调一次（UI 可以显示 3/12）。
Future<ParagraphTranslation> translateParagraphs(
  String text, {
  required LookupProvider provider,
  String? from,
  String? to,
  int maxChars = 1800,
  /// 当前页可见文本（只用于消歧，不翻译）。空串 = 不带上下文。
  String context = '',
  void Function(int done, int total)? onProgress,
}) async {
  final List<TranslateSegment> segments = splitSegments(text, maxChars: maxChars);
  if (segments.isEmpty) {
    return const ParagraphTranslation(pieces: <String>[], failures: <int>[]);
  }

  final List<String> pieces = <String>[];
  final List<int> paras = <int>[];
  final List<int> failures = <int>[];
  final List<String> alternatives = <String>[];
  final List<String> notes = <String>[];
  String lastError = '';
  for (int i = 0; i < segments.length; i++) {
    final TranslateSegment seg = segments[i];
    String out = seg.text;
    try {
      // **带上下文时**发一个小 JSON：selection 要翻，surrounding_context 只读。
      // 只发选区时模型会瞎猜代词（"it/this/that" 在书里几乎无解）。
      final String input = context.trim().isEmpty
          ? seg.text
          : '{"selection":${_json(seg.text)},"surrounding_context":${_json(context.length > 4000 ? context.substring(0, 4000) : context)}}';
      final LookupResult r =
          await provider.lookup(input, from: from, to: to);
      if (!r.isEmpty) {
        final String translated = r.entries.first.translation;
        // **结构化输出**：模型可能返回 {"translation":…,"alternatives":…,"note":…}。
        // 解析成功就取译文并收集备选/译注；解析失败（或本来就是纯文本）就用原文返回。
        final Map<String, Object?>? json = parseJsonObject(translated);
        if (json != null && json['translation'] is String) {
          final String core = (json['translation']! as String).trim();
          if (core.isNotEmpty) out = core;
          final Object? alts = json['alternatives'];
          if (alts is List) {
            for (final Object? a in alts) {
              if (a is! String) continue;
              final String v = a.trim();
              if (v.isEmpty || alternatives.length >= 3) continue;
              // 去重：同一句在多个分片里重复给出时不重复显示。
              if (!alternatives.contains(v)) alternatives.add(v);
            }
          }
          final Object? note = json['note'];
          if (note is String) {
            final String v = note.trim();
            if (v.isNotEmpty && notes.length < 3 && !notes.contains(v)) {
              notes.add(v);
            }
          }
        } else if (translated.trim().isNotEmpty) {
          out = translated.trim();
        }
      } else if (r.error.isNotEmpty) {
        lastError = r.error;
      }
      if (out == seg.text) failures.add(seg.index);
    } catch (_) {
      failures.add(seg.index);
    }
    pieces.add(out);
    paras.add(seg.para);
    onProgress?.call(i + 1, segments.length);
  }
  return ParagraphTranslation(
    pieces: pieces,
    paras: paras,
    failures: failures,
    error: lastError,
    alternatives: alternatives,
    notes: notes,
  );
}
