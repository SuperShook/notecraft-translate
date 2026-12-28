/// 语言表：**自动识别源语言 + 多目标语言**。
///
/// 用户 2026-11-14：「翻译要支持自动识别（默认中英）、多语种。」
///
/// 各家的语言码不一样，这里做**唯一映射**（同一语义只允许一处转换）：
///   · Google  : `zh-CN` / `en` / `ja` …
///   · DeepL   : `ZH` / `EN-US` / `JA`（大写）
///   · LibreTranslate : `zh` / `en`（两位）
///   · AI      : 自然语言名（"Chinese" / "Japanese"），写进 prompt
library;

/// 一个可选目标语言。
class TargetLang {
  const TargetLang({
    required this.code,
    required this.label,
    required this.promptName,
  });

  /// 我们内部统一用 BCP-47 风格：`zh-CN` / `en` / `ja` …
  final String code;

  /// UI 显示名（中文）。
  final String label;

  /// 给 AI prompt 用的英文名。
  final String promptName;

  /// DeepL 用大写语言码。
  String get deeplCode {
    final String c = code.toUpperCase();
    if (c == 'ZH-CN' || c == 'ZH-TW') return 'ZH';
    if (c == 'EN') return 'EN-US';
    return c;
  }

  /// LibreTranslate 只认两位。
  String get twoLetter => code.split(RegExp(r'[-_]')).first;

  /// Google 通道直接用 code（zh-CN / en / ja）。
  String get googleCode => code;
}

/// 常用目标语言（顺序即下拉顺序）。
const List<TargetLang> kTargetLangs = <TargetLang>[
  TargetLang(code: 'zh-CN', label: '简体中文', promptName: 'Simplified Chinese'),
  TargetLang(code: 'zh-TW', label: '繁體中文', promptName: 'Traditional Chinese'),
  TargetLang(code: 'en', label: 'English', promptName: 'English'),
  TargetLang(code: 'ja', label: '日本語', promptName: 'Japanese'),
  TargetLang(code: 'ko', label: '한국어', promptName: 'Korean'),
  TargetLang(code: 'fr', label: 'Français', promptName: 'French'),
  TargetLang(code: 'de', label: 'Deutsch', promptName: 'German'),
  TargetLang(code: 'es', label: 'Español', promptName: 'Spanish'),
  TargetLang(code: 'ru', label: 'Русский', promptName: 'Russian'),
  TargetLang(code: 'ar', label: 'العربية', promptName: 'Arabic'),
];

/// 按 code 找语言；找不到回退到简体中文（默认中英场景）。
TargetLang targetLangByCode(String? code) {
  if (code != null && code.isNotEmpty) {
    for (final TargetLang l in kTargetLangs) {
      if (l.code == code) return l;
    }
  }
  return kTargetLangs.first;
}

/// 自动识别源语言：所有 provider 都支持（Google `sl=auto`、MyMemory `auto|`、
/// DeepL 省略 `source_lang`、LibreTranslate `source: auto`、AI prompt 里说明"自动识别"）。
///
/// 这里只做**判断**，不做识别本身 —— 识别交给 provider（它们都自带）。
enum SourceLangMode {
  /// 交给服务端识别（默认，中英混排也够用）。
  auto,

  /// 用户固定指定（少数场景：术语表/对齐翻译）。
  fixed,
}

/// 目标语言名（给 AI prompt）。
String promptNameForCode(String code) => targetLangByCode(code).promptName;
