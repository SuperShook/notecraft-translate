/// Provider 元数据与"密钥串"校验——**照抄 zotero-pdf-translate 的接口设计**。
///
/// 参考：[windingwind/zotero-pdf-translate](https://github.com/windingwind/zotero-pdf-translate)
/// 的 `src/modules/services/base.ts`。它把"一个翻译服务"抽象成一个对象：
///
/// ```ts
/// interface TranslateService {
///   id: string;
///   type: "word" | "sentence";     // 查词 / 整句翻译
///   helpUrl?: string;              // 设置里显示"帮助"按钮
///   defaultSecret?: string;        // 密钥的**格式**示例，如 "appid#key"
///   secretValidator?: (secret) => { status, info };   // 返回人话提示
///   translate(data);               // 失败就 throw
///   config?(settings);             // 额外配置项（endpoint/model/下拉）
/// }
/// ```
///
/// 我们照搬的三个要点：
/// 1. **密钥是一个字符串**，格式写进 `secretFormat`/`secretHint`（百度 `appid#key`、DeepL 一串 key），
///    UI 只放一个输入框 —— 不用为每个服务做一套表单；
/// 2. **校验函数返回人话提示**（"格式应为 appid#key"），而不是只返回 true/false；
/// 3. **注册表 + 模板**：新增服务 = 加一条 [ProviderMeta] + 一个 provider 实现。
library;

/// 查词还是翻译（对应 zotero 的 `word` / `sentence`）。
enum ProviderKind { word, sentence }

/// 一个 provider 的元数据（UI 用它渲染，不需要为每个服务写死界面）。
class ProviderMeta {
  const ProviderMeta({
    required this.id,
    required this.name,
    required this.kind,
    this.helpUrl = '',
    this.secretFormat = '',
    this.secretHint = '',
    this.free = false,
    this.note = '',
  });

  final String id;
  final String name;
  final ProviderKind kind;

  /// 官网/文档地址（设置里显示"帮助"）。
  final String helpUrl;

  /// 密钥格式示例，例如 `appid#key`；空 = 不需要密钥。
  final String secretFormat;

  /// 给用户看的填写说明（一行话）。
  final String secretHint;

  /// 免 key（不需要 secret）。
  final bool free;

  final String note;

  bool get needsSecret => !free && secretFormat.isNotEmpty;
}

/// 校验结果：**必须带人话提示**，UI 直接显示。
class SecretCheck {
  const SecretCheck({required this.ok, required this.hint, this.preview = ''});

  final bool ok;
  final String hint;

  /// 解析出来的关键片段（例如 AppID），给用户确认"我填对了"。
  final String preview;
}

/// 按 [meta.secretFormat] 校验密钥串。
///
/// 规则只用格式本身（`a#b` 就是两段），不做业务合法性判断 —— 对不对只有服务端知道。
SecretCheck checkSecret(ProviderMeta meta, String secret) {
  final String s = secret.trim();
  if (!meta.needsSecret) {
    return const SecretCheck(ok: true, hint: '这个服务不需要密钥');
  }
  if (s.isEmpty) {
    return SecretCheck(ok: false, hint: '还没填密钥，格式：${meta.secretFormat}');
  }
  final int want = meta.secretFormat.split('#').length;
  final List<String> parts = s.split('#');
  if (parts.length != want || parts.any((String p) => p.trim().isEmpty)) {
    return SecretCheck(
      ok: false,
      hint: '格式应为 ${meta.secretFormat}（用 # 分隔，当前 ${parts.length} 段）',
    );
  }
  // 展示第一段（通常是 AppID/账号），不泄露后续的 key。
  return SecretCheck(ok: true, hint: '格式正确', preview: parts.first.trim());
}

/// 注册表：新增服务只需要往这里加一条 + 写一个 provider 实现。
///
/// 顺序就是设置界面里的顺序：**免费/本机在前，要 key 的在后**。
const List<ProviderMeta> kProviderMetas = <ProviderMeta>[
  ProviderMeta(
    id: 'google',
    name: 'Google（免费通道）',
    kind: ProviderKind.sentence,
    free: true,
    note: '免 key；国内需代理',
  ),
  ProviderMeta(
    id: 'mymemory',
    name: 'MyMemory',
    kind: ProviderKind.sentence,
    free: true,
    note: '免 key，有每日额度',
  ),
  ProviderMeta(
    id: 'ai',
    name: 'AI 翻译',
    kind: ProviderKind.sentence,
    free: false,
    secretFormat: 'apiKey',
    secretHint: '填 API Key；本机模型（Ollama/LM Studio）留空即可',
    helpUrl: 'https://api.deepseek.com',
    note: 'OpenAI 兼容；baseUrl/model 在预设里选',
  ),
  ProviderMeta(
    id: 'deepl',
    name: 'DeepL',
    kind: ProviderKind.sentence,
    secretFormat: 'apiKey',
    secretHint: '填 DeepL-Auth-Key（免费档 50 万字符/月）',
    helpUrl: 'https://www.deepl.com/pro-api',
  ),
  ProviderMeta(
    id: 'libretranslate',
    name: 'LibreTranslate（自建/公共实例）',
    kind: ProviderKind.sentence,
    free: true,
    note: '免 key；可自建，隐私最好',
    helpUrl: 'https://libretranslate.com',
  ),
  ProviderMeta(
    id: 'youdao',
    name: '有道（查词）',
    kind: ProviderKind.word,
    free: true,
    note: '免 key 的 suggest 接口，可能失效',
  ),
  ProviderMeta(
    id: 'baidu',
    name: '百度翻译',
    kind: ProviderKind.sentence,
    secretFormat: 'appid#key',
    secretHint: '开放平台给的 AppID 和密钥，用 # 连接',
    helpUrl: 'https://fanyi-api.baidu.com',
    note: '5 万字符/月免费额度',
  ),
];

/// 按 id 找元数据。
ProviderMeta? providerMetaById(String id) {
  for (final ProviderMeta m in kProviderMetas) {
    if (m.id == id) return m;
  }
  return null;
}
