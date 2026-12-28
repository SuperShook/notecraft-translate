/// 按设置**构造具体 provider**——UI 与网络层之间唯一的一层。
///
/// 为什么单独一个文件：设置页、侧栏、测试连通都走这里，避免"三处各写一个 switch"。
/// 新增服务 = 在 [buildProvider] 里加一行 + `provider_meta.dart` 加一条元数据。
library;

import 'ai_presets.dart';
import 'glossary.dart';
import 'lookup_models.dart';
import 'providers/ai_translate.dart';
import 'providers/libretranslate.dart';
import 'providers/online_providers.dart';

/// HTTP 注入（宿主用 dart:io 实现；测试用假实现）。
typedef GetJson = Future<Object?> Function(Uri uri);
typedef PostJson = Future<Object?> Function(
    Uri uri, Map<String, String> headers, Object body);
typedef PostForm = Future<Object?> Function(
    Uri uri, Map<String, String> headers, Map<String, String> form);

/// 缓存键用的**配置指纹**（不含任何密钥）。
///
/// 覆盖会改变译文的每一项：服务、模型、端点主机、提示词版本、术语表是否参与、
/// 是否带上下文。**不含 apiKey** —— 密钥换了但模型没变时译文不变，缓存可复用。
String translateConfigKey(TranslateSettings s, {int promptVersion = 3}) {
  String host = '';
  final String base = s.baseUrl.trim();
  if (base.isNotEmpty) {
    host = Uri.tryParse(base)?.host ?? base;
  }
  final List<String> parts = <String>[
    s.providerId,
    s.model.trim(),
    host,
    'p$promptVersion',
    if (s.glossary.trim().isNotEmpty) 'g${s.glossary.length}',
    if (s.useContext) 'ctx',
  ];
  return parts.where((String e) => e.isNotEmpty).join('|');
}

/// 按设置构造 provider；返回 null = 这个服务还没实现（UI 应显示"暂不可用"）。
LookupProvider? buildProvider(
  TranslateSettings s, {
  required GetJson getJson,
  required PostJson postJson,
  required PostForm postForm,
}) {
  final TargetLangCode t = TargetLangCode.of(s.targetLang);
  switch (s.providerId) {
    case 'google':
      return GoogleTranslateProvider(getJson, to: t.google);
    case 'mymemory':
      return MyMemoryProvider(getJson, to: t.plain);
    case 'ai':
      // 术语表只对 AI 生效：拼进 system prompt，由模型遵守（不破坏原文语序）。
      final List<GlossaryTerm> terms = parseGlossary(s.glossary);
      final AiTranslateConfig rawCfg =
          s.toAiConfig().copyWith(targetLang: t.promptName);
      final String autoPrompt = buildTranslatePrompt(
        wantAlternatives: s.wantAlternatives,
        wantNote: s.wantNote,
        useContext: s.useContext,
      );
      final AiTranslateConfig base = s.aiPrompt.trim().isEmpty
          ? AiTranslateConfig(
              baseUrl: rawCfg.baseUrl,
              model: rawCfg.model,
              apiKey: rawCfg.apiKey,
              targetLang: rawCfg.targetLang,
              temperature: rawCfg.temperature,
              systemPrompt: autoPrompt,
            )
          : AiTranslateConfig(
              baseUrl: rawCfg.baseUrl,
              model: rawCfg.model,
              apiKey: rawCfg.apiKey,
              targetLang: rawCfg.targetLang,
              temperature: rawCfg.temperature,
              systemPrompt: s.aiPrompt,
            );
      return AiTranslateProvider(
        postJson,
        AiTranslateConfig(
          baseUrl: base.baseUrl,
          model: base.model,
          apiKey: base.apiKey,
          targetLang: base.targetLang,
          temperature: base.temperature,
          systemPrompt: withGlossary(base.systemPrompt, terms),
        ),
      );
    case 'deepl':
      return DeepLTranslateProvider(postForm, apiKey: s.apiKey, to: t.deepl);
    case 'libretranslate':
      return LibreTranslateProvider(postJson,
          baseUrl: s.baseUrl.isEmpty
              ? 'https://libretranslate.com'
              : s.baseUrl,
          to: t.plain,
          apiKey: s.apiKey);
    case 'youdao':
      return YoudaoSuggestProvider(getJson);
    default:
      // 注册表里有、但还没实现（例如 baidu 需要签名）。
      return null;
  }
}

/// 目标语言在四个体系里的写法（集中一处，避免各 provider 各转一次）。
class TargetLangCode {
  const TargetLangCode({
    required this.google,
    required this.plain,
    required this.deepl,
    required this.promptName,
  });

  final String google; // zh-CN
  final String plain; // zh
  final String deepl; // ZH
  final String promptName; // Simplified Chinese

  static TargetLangCode of(String code) {
    // **先归一**：'Chinese' 这种 prompt 名不能直接当语言码发给服务端
    // （`tl=Chinese` 无效 ⟹ Google 原样返回、MyMemory 报错）。
    final String c = normalizeLangCode(code);
    final String plain = c.split(RegExp(r'[-_]')).first;
    final String upper = c.toUpperCase();
    final String deepl = (upper == 'ZH-CN' || upper == 'ZH-TW')
        ? 'ZH'
        : (upper == 'EN' ? 'EN-US' : upper);
    const Map<String, String> names = <String, String>{
      'zh-CN': 'Simplified Chinese',
      'zh-TW': 'Traditional Chinese',
      'en': 'English',
      'ja': 'Japanese',
      'ko': 'Korean',
      'fr': 'French',
      'de': 'German',
      'es': 'Spanish',
      'ru': 'Russian',
      'ar': 'Arabic',
    };
    return TargetLangCode(
      google: c,
      plain: plain,
      deepl: deepl,
      promptName: names[c] ?? 'Chinese',
    );
  }
}
