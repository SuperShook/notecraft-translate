/// AI 翻译的**预设列表**与设置模型。
///
/// 用户 2026-11-14：「AI 时代不需要传统翻译网站，我最想要的就是 AI 翻译；
/// 要多方法可选。」所以这里把常见服务做成**一键可选**：用户只要选一个、
/// 填 key（本机模型连 key 都不用），剩下的我们拼好。
///
/// 全部走 OpenAI 兼容的 `/chat/completions`（见 `providers/ai_translate.dart`），
/// 所以新增一个服务 = 加一行预设，不需要新代码。
library;

import 'dart:convert';

import 'providers/ai_translate.dart';

/// 一个 AI 服务预设。
class AiPreset {
  const AiPreset({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.defaultModel,
    this.requiresKey = true,
    this.note = '',
  });

  final String id;
  final String name;
  final String baseUrl;
  final String defaultModel;

  /// 本机模型（Ollama / LM Studio）不需要 key。
  final bool requiresKey;

  final String note;

  AiTranslateConfig toConfig({
    String? model,
    String apiKey = '',
    String targetLang = 'zh-CN',
  }) => AiTranslateConfig(
    baseUrl: baseUrl,
    model: (model == null || model.trim().isEmpty)
        ? defaultModel
        : model.trim(),
    apiKey: apiKey,
    targetLang: targetLang,
  );
}

/// 预设表：**国内优先**（用户在国内，直连可用最重要）。
const List<AiPreset> kAiPresets = <AiPreset>[
  AiPreset(
    id: 'deepseek',
    name: 'DeepSeek',
    baseUrl: 'https://api.deepseek.com/v1',
    defaultModel: 'deepseek-chat',
    note: '国内直连、便宜、中文译文好（推荐）',
  ),
  AiPreset(
    id: 'kimi',
    name: '月之暗面 Kimi',
    baseUrl: 'https://api.moonshot.cn/v1',
    defaultModel: 'moonshot-v1-8k',
    note: '长文本强',
  ),
  AiPreset(
    id: 'zhipu',
    name: '智谱 GLM',
    baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
    defaultModel: 'glm-4-flash',
    note: '有免费/低价模型',
  ),
  AiPreset(
    id: 'qwen',
    name: '通义千问（兼容模式）',
    baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    defaultModel: 'qwen-plus',
    note: '阿里云账号，有免费额度',
  ),
  AiPreset(
    id: 'siliconflow',
    name: '硅基流动',
    baseUrl: 'https://api.siliconflow.cn/v1',
    defaultModel: 'Qwen/Qwen2.5-7B-Instruct',
    note: '聚合平台，注册送额度',
  ),
  AiPreset(
    id: 'openrouter',
    name: 'OpenRouter',
    baseUrl: 'https://openrouter.ai/api/v1',
    defaultModel: 'deepseek/deepseek-chat',
    note: '需要外网，含少量免费模型',
  ),
  AiPreset(
    id: 'ollama',
    name: 'Ollama（本机）',
    baseUrl: 'http://127.0.0.1:11434/v1',
    defaultModel: 'qwen2.5',
    requiresKey: false,
    note: '完全免费、不联网、隐私最好（需本机安装）',
  ),
  AiPreset(
    id: 'lmstudio',
    name: 'LM Studio（本机）',
    baseUrl: 'http://127.0.0.1:1234/v1',
    defaultModel: 'local-model',
    requiresKey: false,
    note: '完全免费、不联网',
  ),
  // TRANSVIEW: 自建中转/网关用这一档：没有预设默认，模型 + Base URL 必须自己填。
  AiPreset(
    id: 'custom',
    name: '自定义（OpenAI 兼容）',
    baseUrl: '',
    defaultModel: '',
    note: '接中转/自建网关：下面填 模型 + Base URL（不带 /chat/completions）+ 密钥',
  ),
];

/// 把"语言码或 prompt 名"归一成语言码（`zh-CN` / `en` / `ja` …）。
///
/// 为什么需要：早期版本把 `'Chinese'` 这种 prompt 名当语言码存进了设置，
/// 请求时变成 `tl=Chinese` —— Google 会**原样返回原文**、MyMemory 直接报错，
/// 表现就是"翻译失败/翻译不对"。
String normalizeLangCode(String? raw) {
  final String v = (raw ?? '').trim();
  if (v.isEmpty) return 'zh-CN';
  const Map<String, String> aliases = <String, String>{
    'chinese': 'zh-CN',
    'simplified chinese': 'zh-CN',
    'simplifiedchinese': 'zh-CN',
    'traditional chinese': 'zh-TW',
    'english': 'en',
    'japanese': 'ja',
    'korean': 'ko',
    'french': 'fr',
    'german': 'de',
    'spanish': 'es',
    'russian': 'ru',
    'arabic': 'ar',
    'zh': 'zh-CN',
    'zh-cn': 'zh-CN',
    'zh-tw': 'zh-TW',
    'cn': 'zh-CN',
  };
  final String? hit = aliases[v.toLowerCase()];
  if (hit != null) return hit;
  // 已经是合法码（en / ja / zh-CN …）就原样返回
  if (RegExp(r'^[a-zA-Z]{2}(-[a-zA-Z]{2})?$').hasMatch(v)) return v;
  return 'zh-CN';
}

/// 按 id 找预设；找不到返回 null（设置里存过旧 id 时降级用）。
AiPreset? aiPresetById(String id) {
  for (final AiPreset p in kAiPresets) {
    if (p.id == id) return p;
  }
  return null;
}

/// 翻译设置（要落盘的全部内容都在这里）。
///
/// 为什么不直接存文件：保持"纯数据 + 编解码"两件事，落盘由宿主决定
/// （和仓库里 `reading_state.dart` 的做法一致，方便单测）。
class TranslateSettings {
  const TranslateSettings({
    this.providerId = 'ai',
    this.presetId = 'deepseek',
    this.model = '',
    this.apiKey = '',
    this.baseUrl = '',
    this.targetLang = 'zh-CN',
    this.hoverEnabled = true,
    this.hoverDelayMs = 320,
    this.autoTranslateSelection = false,
    this.glossary = '',
    this.proxy = '',
    this.autoTranslateDelayMs = 300,
    this.aiPrompt = '',
    this.glossaryPostProcess = false,
    this.wantAlternatives = true,
    this.wantNote = true,
    this.useContext = false,
    this.transBatchItems = 12,
    this.transBatchChars = 2400,
    this.transConcurrency = 3,
    this.transFocusDebounceMs = 600,
    this.transKeepStyle = true,
    this.transSourceLang = 'auto',
    this.transFontPath = '',
    this.transFontLabel = '',
    this.transFontPercent = 100,
    this.transHoverSync = true,
    this.transContextMode = 'needed',
    this.transGlossaryMode = 'matched',
    this.transMemoryMode = 'matched',
    this.transPreScan = false,
    this.transReview = false,
    this.transPageReview = false,
    this.transWireProtocol = 'openai',
  });

  /// `ai` / `google` / `mymemory` / `deepl` / `youdao`。
  final String providerId;

  /// 仅当 providerId == 'ai' 时有效。
  final String presetId;

  /// 空 = 用预设的默认模型。
  final String model;

  final String apiKey;

  /// 非空则覆盖预设的 baseUrl（自定义网关/代理）。
  final String baseUrl;

  /// 目标语言（给 AI 的 prompt 和传统接口共用）。
  final String targetLang;

  final bool hoverEnabled;

  final int hoverDelayMs;

  /// 「选中即翻译」：选中文字后自动打开侧栏翻译（默认关）。
  final bool autoTranslateSelection;

  /// 术语表（用户填的原文本）：每行 `术语 = 译法`。AI 翻译会拼进提示词。
  final String glossary;

  /// HTTP 代理（可选），例如 `http://127.0.0.1:7897`。
  ///
  /// 为什么需要：桌面应用里 `dart:io` 的 HttpClient **不会自动继承系统代理**，
  /// 用户挂了 Clash 也照样连不上 Google/OpenAI ⟹ "所有 API 都不通"。
  final String proxy;

  /// 「选中即翻译」的防抖时长（毫秒）。用户嫌 600 慢，改成可调，默认 300。
  final int autoTranslateDelayMs;

  /// 自定义 AI 提示词（留空 = 用内置默认提示词）。`{target}` 会替换成目标语言。
  final String aiPrompt;

  /// 术语表**后处理**开关（默认关）。
  ///
  /// 默认关的原因：机翻的语序/词形与术语表不总对得上，盲替换会改坏句子。
  /// 打开后只对**译文**做字符串替换，不动原文；AI 翻译本来就用提示词遵守术语表，
  /// 不需要这个开关。
  final bool glossaryPostProcess;

  /// 要"备选译文"吗（结构化输出字段；关掉可省 token）。
  final bool wantAlternatives;

  /// 要"译注"吗（关掉可省 token）。
  final bool wantNote;

  /// 翻译时**是否附带上下文**（当前页可见文本）。
  ///
  /// 默认关：会显著增加 token 消耗；打开后代词/歧义词才翻得准。
  final bool useContext;

  /// ── 译文视图（PDF 全文翻译）专用参数 ──────────────────────────────
  /// 每批送给翻译接口的段落条数（一页的 item 按批发；越大越快、失败重发越贵）。
  final int transBatchItems;

  /// 每批的字数上限（防止一批太大被截断）。
  final int transBatchChars;

  /// 同时在飞的批量请求数（1-4；照 PaperBridge limiter <=3）。
  final int transConcurrency;

  /// 翻页优先的防抖时间（ms）：翻到新页后要停留这么久才把翻译顺序切到当前页，
  /// 快速翻页途中不来回抢占。0 = 立即切换。
  final int transFocusDebounceMs;

  /// 保留原文的字符级样式（颜色/粗体/斜体）——用 <sN> 样式段随文本送译。
  final bool transKeepStyle;

  /// 译文视图源语言：'auto' = 自动识别（默认，含法语等第三语言）；或 '英语'/'法语' 等。
  final String transSourceLang;

  /// 译文视图嵌入 PDF 的字体（.ttf 路径，独立于阅读器正文字体设置）；空 = 默认系统黑体。
  final String transFontPath;

  /// 字体显示名（只用于设置面板按钮文字）。
  final String transFontLabel;

  /// 译文字号比例（百分比，默认 100 = 原字号起排并自适应缩到框内；>100 更大更满）。
  final int transFontPercent;

  /// 悬停句对照（对照模式下鼠标悬停原文或译文的句子，另一侧同句自动高亮；默认开）。
  final bool transHoverSync;

  /// RetainPDF 三个高级选项（control_context）：
  ///  · contextMode: 'needed'（仅半句/短块等需要时）/ 'all' / 'off'
  ///  · glossaryMode: 'matched'（只注入本批原文命中的术语）/ 'all' / 'off'
  ///  · memoryMode: 'matched'（按关键词从已译内容取参考）/ 'broad'（最近页）/ 'off'
  final String transContextMode;
  final String transGlossaryMode;
  final String transMemoryMode;

  /// RetainPDF 译前准备：全书术语预扫+审定、领域推断、风格指南（默认关：
  /// 会多花几次模型调用；开启后本任务术语表/提示词自动带上结果）。
  final bool transPreScan;

  /// RetainPDF 审校+定点修订+QA（默认关：每页多 1~2 次模型调用；只采纳合法
  /// 最小编辑且真的改了才重渲该页）。
  final bool transReview;

  /// PaperBridge 页级上下文复核（默认关，每页多 1 次模型调用：整页一起复核，
  /// 纠错 JSON，逐条校验不回退才采纳）。
  final bool transPageReview;

  /// 接口协议：'openai'（默认兼容）/ 'anthropic' / 'responses'（仅译文任务用）。
  final String transWireProtocol;

  /// 组装 AI 配置：预设 + 用户覆盖。
  AiTranslateConfig toAiConfig() {
    final AiPreset preset = aiPresetById(presetId) ?? kAiPresets.first;
    return AiTranslateConfig(
      baseUrl: baseUrl.trim().isEmpty ? preset.baseUrl : baseUrl.trim(),
      model: model.trim().isEmpty ? preset.defaultModel : model.trim(),
      // 粘贴的密钥可能带换行/空格（实测带 \r\r → Authorization 头非法）；
      // 这里统一去掉所有空白，密钥本身没有空白字符。
      apiKey: apiKey.replaceAll(RegExp(r'\s+'), ''),
      targetLang: targetLang,
      wireProtocol: transWireProtocol,
    );
  }

  TranslateSettings copyWith({
    String? providerId,
    String? presetId,
    String? model,
    String? apiKey,
    String? baseUrl,
    String? targetLang,
    bool? hoverEnabled,
    int? hoverDelayMs,
    bool? autoTranslateSelection,
    String? glossary,
    String? proxy,
    int? autoTranslateDelayMs,
    String? aiPrompt,
    bool? glossaryPostProcess,
    bool? wantAlternatives,
    bool? wantNote,
    bool? useContext,
    int? transBatchItems,
    int? transBatchChars,
    int? transConcurrency,
    int? transFocusDebounceMs,
    bool? transKeepStyle,
    String? transSourceLang,
    String? transFontPath,
    String? transFontLabel,
    int? transFontPercent,
    bool? transHoverSync,
    String? transContextMode,
    String? transGlossaryMode,
    String? transMemoryMode,
    bool? transPreScan,
    bool? transReview,
    bool? transPageReview,
    String? transWireProtocol,
  }) => TranslateSettings(
    providerId: providerId ?? this.providerId,
    presetId: presetId ?? this.presetId,
    model: model ?? this.model,
    apiKey: apiKey ?? this.apiKey,
    baseUrl: baseUrl ?? this.baseUrl,
    targetLang: targetLang ?? this.targetLang,
    hoverEnabled: hoverEnabled ?? this.hoverEnabled,
    hoverDelayMs: hoverDelayMs ?? this.hoverDelayMs,
    autoTranslateSelection:
        autoTranslateSelection ?? this.autoTranslateSelection,
    glossary: glossary ?? this.glossary,
    proxy: proxy ?? this.proxy,
    autoTranslateDelayMs: autoTranslateDelayMs ?? this.autoTranslateDelayMs,
    aiPrompt: aiPrompt ?? this.aiPrompt,
    glossaryPostProcess: glossaryPostProcess ?? this.glossaryPostProcess,
    wantAlternatives: wantAlternatives ?? this.wantAlternatives,
    wantNote: wantNote ?? this.wantNote,
    useContext: useContext ?? this.useContext,
    transBatchItems: transBatchItems ?? this.transBatchItems,
    transBatchChars: transBatchChars ?? this.transBatchChars,
    transConcurrency: transConcurrency ?? this.transConcurrency,
    transFocusDebounceMs: transFocusDebounceMs ?? this.transFocusDebounceMs,
    transKeepStyle: transKeepStyle ?? this.transKeepStyle,
    transSourceLang: transSourceLang ?? this.transSourceLang,
    transFontPath: transFontPath ?? this.transFontPath,
    transFontLabel: transFontLabel ?? this.transFontLabel,
    transFontPercent: transFontPercent ?? this.transFontPercent,
    transHoverSync: transHoverSync ?? this.transHoverSync,
    transContextMode: transContextMode ?? this.transContextMode,
    transGlossaryMode: transGlossaryMode ?? this.transGlossaryMode,
    transMemoryMode: transMemoryMode ?? this.transMemoryMode,
    transPreScan: transPreScan ?? this.transPreScan,
    transReview: transReview ?? this.transReview,
    transPageReview: transPageReview ?? this.transPageReview,
    transWireProtocol: transWireProtocol ?? this.transWireProtocol,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'providerId': providerId,
    'presetId': presetId,
    'model': model,
    'apiKey': apiKey,
    'baseUrl': baseUrl,
    'targetLang': targetLang,
    'hoverEnabled': hoverEnabled,
    'hoverDelayMs': hoverDelayMs,
    'autoTranslateSelection': autoTranslateSelection,
    'glossary': glossary,
    'proxy': proxy,
    'autoTranslateDelayMs': autoTranslateDelayMs,
    'aiPrompt': aiPrompt,
    'glossaryPostProcess': glossaryPostProcess,
    'wantAlternatives': wantAlternatives,
    'wantNote': wantNote,
    'useContext': useContext,
    'transBatchItems': transBatchItems,
    'transBatchChars': transBatchChars,
    'transConcurrency': transConcurrency,
    'transFocusDebounceMs': transFocusDebounceMs,
    'transTuningV2': true,
    'transKeepStyle': transKeepStyle,
    'transSourceLang': transSourceLang,
    'transFontPath': transFontPath,
    'transFontLabel': transFontLabel,
    'transFontPercent': transFontPercent,
    'transHoverSync': transHoverSync,
    'transContextMode': transContextMode,
    'transGlossaryMode': transGlossaryMode,
    'transMemoryMode': transMemoryMode,
    'transPreScan': transPreScan,
    'transReview': transReview,
    'transPageReview': transPageReview,
    'transWireProtocol': transWireProtocol,
  };

  String encode() => jsonEncode(toJson());

  static String _modeOf(Object? raw, Set<String> allowed, String fallback) {
    if (raw is String && allowed.contains(raw)) return raw;
    return fallback;
  }

  /// 坏数据一律回退默认值（设置坏了不该让阅读器起不来）。
  static TranslateSettings decode(String? raw) {
    if (raw == null || raw.isEmpty) return const TranslateSettings();
    try {
      final Object? dec = jsonDecode(raw);
      if (dec is! Map) return const TranslateSettings();
      const TranslateSettings d = TranslateSettings();
      final Object? delay = dec['hoverDelayMs'];
      // 译文批量参数一次性迁移（v2）：旧默认 6 块/1800 字/并发 2 是主要速度瓶颈；
      // 只有「未迁移 + 仍是旧默认」才升级为 12/2400/3，用户自定义值保留。
      final bool tuningV2 = dec['transTuningV2'] == true;
      final int rawItems = dec['transBatchItems'] is int
          ? dec['transBatchItems']! as int
          : 6;
      final int rawChars = dec['transBatchChars'] is int
          ? dec['transBatchChars']! as int
          : 1800;
      final int rawConc = dec['transConcurrency'] is int
          ? dec['transConcurrency']! as int
          : 2;
      final bool oldDefaults =
          !tuningV2 && rawItems == 6 && rawChars == 1800 && rawConc == 2;
      final int batchItems = oldDefaults ? 12 : rawItems.clamp(1, 24);
      final int batchChars = oldDefaults ? 2400 : rawChars.clamp(400, 6000);
      final int conc = oldDefaults ? 3 : rawConc.clamp(1, 8);
      return TranslateSettings(
        providerId: dec['providerId'] is String
            ? dec['providerId']! as String
            : d.providerId,
        presetId: dec['presetId'] is String
            ? dec['presetId']! as String
            : d.presetId,
        model: dec['model'] is String ? dec['model']! as String : d.model,
        apiKey: dec['apiKey'] is String ? dec['apiKey']! as String : d.apiKey,
        baseUrl: dec['baseUrl'] is String
            ? dec['baseUrl']! as String
            : d.baseUrl,
        // **历史值归一**：早期版本把 prompt 名（'Chinese'）当语言码存了，
        // 直接拿去请求会得到 `tl=Chinese`（无效）⟹ Google 原样返回、MyMemory 报错。
        targetLang: normalizeLangCode(
          dec['targetLang'] is String ? dec['targetLang']! as String : null,
        ),
        hoverEnabled: dec['hoverEnabled'] is bool
            ? dec['hoverEnabled']! as bool
            : true,
        hoverDelayMs: delay is int ? delay.clamp(120, 2000) : d.hoverDelayMs,
        autoTranslateSelection: dec['autoTranslateSelection'] is bool
            ? dec['autoTranslateSelection']! as bool
            : false,
        glossary: dec['glossary'] is String ? dec['glossary']! as String : '',
        proxy: dec['proxy'] is String ? dec['proxy']! as String : '',
        autoTranslateDelayMs: dec['autoTranslateDelayMs'] is int
            ? (dec['autoTranslateDelayMs']! as int).clamp(0, 2000)
            : 300,
        aiPrompt: dec['aiPrompt'] is String ? dec['aiPrompt']! as String : '',
        glossaryPostProcess: dec['glossaryPostProcess'] is bool
            ? dec['glossaryPostProcess']! as bool
            : false,
        wantAlternatives: dec['wantAlternatives'] is bool
            ? dec['wantAlternatives']! as bool
            : true,
        wantNote: dec['wantNote'] is bool ? dec['wantNote']! as bool : true,
        useContext: dec['useContext'] is bool
            ? dec['useContext']! as bool
            : false,
        transBatchItems: batchItems,
        transBatchChars: batchChars,
        transConcurrency: conc,
        transFocusDebounceMs: dec['transFocusDebounceMs'] is int
            ? (dec['transFocusDebounceMs']! as int).clamp(0, 3000)
            : d.transFocusDebounceMs,
        transKeepStyle: dec['transKeepStyle'] is bool
            ? dec['transKeepStyle']! as bool
            : d.transKeepStyle,
        transSourceLang:
            dec['transSourceLang'] is String &&
                (dec['transSourceLang']! as String).isNotEmpty
            ? dec['transSourceLang']! as String
            : d.transSourceLang,
        transFontPath: dec['transFontPath'] is String
            ? dec['transFontPath']! as String
            : d.transFontPath,
        transFontLabel: dec['transFontLabel'] is String
            ? dec['transFontLabel']! as String
            : d.transFontLabel,
        transFontPercent: dec['transFontPercent'] is int
            ? (dec['transFontPercent']! as int).clamp(70, 160)
            : d.transFontPercent,
        transHoverSync: dec['transHoverSync'] is bool
            ? dec['transHoverSync']! as bool
            : d.transHoverSync,
        transContextMode: _modeOf(dec['transContextMode'], const <String>{
          'needed',
          'all',
          'off',
        }, d.transContextMode),
        transGlossaryMode: _modeOf(dec['transGlossaryMode'], const <String>{
          'matched',
          'all',
          'off',
        }, d.transGlossaryMode),
        transMemoryMode: _modeOf(dec['transMemoryMode'], const <String>{
          'matched',
          'broad',
          'off',
        }, d.transMemoryMode),
        transPreScan: dec['transPreScan'] is bool
            ? dec['transPreScan']! as bool
            : d.transPreScan,
        transReview: dec['transReview'] is bool
            ? dec['transReview']! as bool
            : d.transReview,
        transPageReview: dec['transPageReview'] is bool
            ? dec['transPageReview']! as bool
            : d.transPageReview,
        transWireProtocol: _modeOf(dec['transWireProtocol'], const <String>{
          'openai',
          'anthropic',
          'responses',
        }, d.transWireProtocol),
      );
    } catch (_) {
      return const TranslateSettings();
    }
  }
}
