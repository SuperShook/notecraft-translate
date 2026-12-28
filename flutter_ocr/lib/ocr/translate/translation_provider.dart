// ocr/translate/translation_provider.dart
// P1：翻译通道的接口。实现可以是 HTTP API，也可以是本地模型。
//
// 为什么要接口（实施指导 §4.3）：体积硬约束是 66MB。翻译模型 1.5-2GB，
// 不能进主包。所以编排层只认接口，运行时再决定用哪个实现。
library;

import '../translate_block.dart';
import 'batch_translate.dart';

/// 一次翻译请求。
///
/// 字段按实施指导 §4.2 设计：源语言、目标语言、块类型、术语表、
/// 前后各一块作为上下文（防断句）。
class TranslateRequest {
  TranslateRequest({
    required this.blockId,
    required this.sourceText,
    required this.kind,
    required this.sourceLang,
    required this.targetLang,
    this.glossary = const <String, String>{},
    this.customPrompt = '',
    this.prevContext,
    this.nextContext,
    this.feedback,
  });

  final String blockId;
  final String sourceText;
  final BlockKind kind;
  final String sourceLang;
  final String targetLang;

  /// 论文级术语表。键是原文，值是译法。用户可改。
  final Map<String, String> glossary;

  /// 用户自定义提示词（设置里的「AI 提示词」；留空用内置默认）。
  final String customPrompt;

  /// 前一块的原文（没有就 null）。只用于让模型看到断句上下文，不译它。
  final String? prevContext;
  final String? nextContext;

  /// 上一次尝试被校验打回的原因（重试时带上，让模型知道改什么）。
  /// 抄 retain-pdf 的 issue 反馈重试与 PageBridge 的「只改确证问题」。
  final String? feedback;
}

/// 一次翻译结果。
class TranslateResult {
  TranslateResult(this.text, {this.providerNote});
  final String text;

  /// 诊断用：哪个实现产出的、耗时、token 数等。不参与业务判断。
  final String? providerNote;
}

/// 翻译通道。所有实现都必须满足：不抛异常时返回非空文本。
abstract class TranslationProvider {
  /// 实现的名字，用于日志。
  String get name;

  /// 这个实现当前能不能用（例如 API 需要 key、本地模型需要下载完）。
  Future<bool> isAvailable();

  /// 翻译一个块。失败应抛 [TranslationException]。
  Future<TranslateResult> translate(TranslateRequest request);
}

/// 支持批量翻译的 provider（一次请求多个块，按 item_id 对账）。
/// 编排器发现 provider 实现了它，就走批量路径；否则退回单块。
abstract class BatchTranslationProvider {
  Future<BatchParseResult> translateBatch(BatchTranslateRequest request);
}

/// 翻译失败。编排层捕获后按策略重试或标记。
class TranslationException implements Exception {
  TranslationException(this.message, {this.retryable = true});
  final String message;

  /// 可重试：网络超时、限流。不可重试：鉴权失败、内容被拒。
  final bool retryable;
  @override
  String toString() => 'TranslationException: ' + message;
}
