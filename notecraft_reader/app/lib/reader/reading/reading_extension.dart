/// 阅读扩展协议（照 DeepTutor 的 `reading/extensions.py` 设计，Apache-2.0）。
///
/// 为什么要有它（用户 2026-11-14：「一定要做就做好，这是产品竞争力」）：
/// 我们现在的翻译是"把一段文字丢给 provider"，缺少三样东西：
///   1. **上下文**：只给选中的句子，代词/术语无从判断；
///   2. **结构化输出**：模型返回自由文本，没法显示"备选译文/译注"；
///   3. **统一协议**：每加一个能力（查词/学习引导/朗读）都要改 UI。
///
/// DeepTutor 的做法值得照搬（不是抄代码，是抄结构）：
///   · 每个能力 = 一个 **extension**，声明 `actions`（id/label/requires）；
///   · 输入统一是 [ReadingContext]：**选区 + 周边上下文窗口**（有上限）；
///   · 输出统一是 [ReadingResult]：`card / quiz / feedback / speech` 四种之一；
///   · 提示词统一要求**只返回 JSON**，并声明"输入是不可信材料、不得编造"。
///
/// 这样以后加"查词/学习引导/朗读"只是加一个 extension，UI 不用动。
library;

import '../lookup/json_text.dart';

/// 一个能力声明（对应 DeepTutor 的 `ReadingAction`）。
class ReadingAction {
  const ReadingAction({
    required this.id,
    required this.label,
    this.requiresSelection = true,
    this.requiresVisibleText = false,
  });

  /// 稳定 id（小写+连字符）。
  final String id;

  /// 按钮文字。
  final String label;

  /// 需要用户选中一段文字。
  final bool requiresSelection;

  /// 需要当前页可见文本（用于上下文）。
  final bool requiresVisibleText;
}

/// 一次扩展调用的输入（对应 DeepTutor 的 `ReadingContext`）。
class ReadingContext {
  const ReadingContext({
    required this.selection,
    this.visibleText = '',
    this.locator = 1,
    this.sourceAnchor = '',
    this.locale = 'zh-CN',
    this.materialId = '',
  });

  /// 用户选中的文字（已清洗）。
  final String selection;

  /// 当前页/当前屏的可见文本，用来给模型提供上下文。
  final String visibleText;

  /// 位置（页号/行号），只用于日志与缓存键。
  final int locator;

  /// 锚点（EPUB 的纸张 Y / PDF 的文档坐标），用于回跳。
  final String sourceAnchor;

  final String locale;
  final String materialId;

  bool get hasSelection => selection.trim().isNotEmpty;
}

/// 结果类型（对应 DeepTutor 的四种）。
enum ReadingResultType {
  /// 一张卡片：标题 + 正文 + 可选条目（翻译/查词/解释都用它）。
  card,

  /// 测验题。
  quiz,

  /// 反馈（对用户答案的评价）。
  feedback,

  /// 朗读（交给 TTS）。
  speech,
}

/// 卡片里的一条（例如一个词条、一条备选译文）。
class ReadingCardItem {
  const ReadingCardItem({
    required this.title,
    this.body = '',
    this.note = '',
  });

  final String title;
  final String body;
  final String note;
}

/// 统一结果（对应 DeepTutor 的 `ReadingExtensionResult`）。
class ReadingResult {
  const ReadingResult({
    required this.type,
    this.title = '',
    this.message = '',
    this.items = const <ReadingCardItem>[],
    this.note = '',
    this.error = '',
  });

  const ReadingResult.failure(String error)
      : this(type: ReadingResultType.card, error: error);

  final ReadingResultType type;
  final String title;
  final String message;
  final List<ReadingCardItem> items;

  /// 译注/说明（DeepTutor 的 `note`）。
  final String note;

  /// 失败原因（成功时为空）。
  final String error;

  bool get isEmpty => error.isEmpty && message.isEmpty && items.isEmpty;
}

/// 一个阅读扩展（对应 DeepTutor 的 `ReadingExtensionManifest`）。
abstract class ReadingExtension {
  /// 稳定 id。
  String get id;

  /// 展示名。
  String get name;

  /// 声明它能做什么（UI 据此生成按钮）。
  List<ReadingAction> get actions;

  /// 执行。
  Future<ReadingResult> run(ReadingAction action, ReadingContext context);
}

/// 上下文窗口：从可见文本里截取选区**周围**的一段（对应 DeepTutor 的
/// `grounding_context`，上限 6000 字符）。
///
/// 为什么不能把整页丢进去：token 费用与"模型被无关内容带偏"都随长度上升。
/// 取选区前后各 [radius] 字符，并在两端加省略号，让模型知道这是片段。
String groundingContext(
  String visibleText,
  String selection, {
  int radius = 1200,
  int maxChars = 6000,
}) {
  final String page = visibleText.trim();
  final String sel = selection.trim();
  if (page.isEmpty) return '';
  if (sel.isEmpty) {
    return page.length <= maxChars ? page : page.substring(0, maxChars);
  }
  final int at = page.indexOf(sel);
  if (at < 0) {
    // 选区不在可见文本里（跨页/被清洗过）：退回"页首一段"。
    return page.length <= maxChars ? page : page.substring(0, maxChars);
  }
  final int start = (at - radius).clamp(0, page.length);
  final int end = (at + sel.length + radius).clamp(0, page.length);
  String out = page.substring(start, end);
  if (out.length > maxChars) out = out.substring(0, maxChars);
  final StringBuffer b = StringBuffer();
  if (start > 0) b.write('…');
  b.write(out);
  if (end < page.length) b.write('…');
  return b.toString();
}

/// 统一的"接地"提示词载荷（对应 DeepTutor 的 `grounded_prompt`）。
///
/// 所有扩展都用同一份结构，模型更容易稳定输出；也方便以后换模型。
String groundedPrompt(ReadingContext ctx) {
  final String context = groundingContext(ctx.visibleText, ctx.selection);
  final StringBuffer b = StringBuffer()
    ..writeln('{')
    ..writeln('  "selection": ${_json(ctx.selection)},');
  if (context.isNotEmpty) {
    b.writeln('  "surrounding_context": ${_json(context)},');
  }
  b.writeln('  "target_language": ${_json(ctx.locale)}');
  b.write('}');
  return b.toString();
}

/// 极简 JSON 字符串转义（不引依赖）。
String _json(String s) {
  final StringBuffer b = StringBuffer('"');
  for (final int r in s.runes) {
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

