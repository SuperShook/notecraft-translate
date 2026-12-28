# 从 zotero-pdf-translate 抄什么（翻译 provider 的接口设计）

> 来源：[windingwind/zotero-pdf-translate](https://github.com/windingwind/zotero-pdf-translate)
> （Zotero 的 PDF 翻译插件，40+ 翻译服务，TypeScript）
>
> 用户 2026-11-14：「这玩意让我大开眼界，你直接抄它的 api 实现方式不就可以了」。
> 下面只抄**结构与取舍**，不抄代码（它是 AGPL/自定义协议，抄代码有传染风险）。

## 一、它的结构（值得抄）

```
src/modules/services/
  base.ts        ← 接口定义 TranslateService
  _template.ts   ← 新增服务的模板（带 8 步注释）
  index.ts       ← 注册表：把每个服务 import 进来放进 register 数组
  baidu.ts / deepl.ts / gpt.ts / libretranslate.ts …   ← 一个服务一个文件
```

`base.ts` 的核心（照抄这个形状）：

```ts
interface TranslateService {
  id: string;                  // 小写+连字符
  name?: string;
  type: "word" | "sentence";   // 查词 / 整句
  helpUrl?: string;            // 设置里出现"帮助"按钮
  defaultSecret?: string;      // 密钥**格式**示例，如 "appid#key"
  secretValidator?: (secret) => { status, info };   // 返回人话提示
  translate: (data) => Promise<void>;               // 失败就 throw，成功写 data.result
  config?: (settings) => void; // 额外配置（endpoint/model/下拉）
  requireExternalConfig?: boolean;                  // 需要用户先装/部署（打 📍 标）
}
```

## 二、六个要抄的点

| # | 它怎么做 | 我们照做 |
|---|---|---|
| 1 | **一个服务 = 一个文件 + 注册表一条** | `provider_meta.dart` 的 `kProviderMetas` + `providers/xxx.dart` |
| 2 | **密钥是一个字符串，格式写在 `defaultSecret`**（百度 `appid#key#action`，DeepL 一串 key） | `ProviderMeta.secretFormat` + `secretHint`；UI 只放一个输入框 |
| 3 | **`secretValidator` 返回人话提示**（"格式应为 AppID#Key，当前 1 段"） | `checkSecret()` 返回 `SecretCheck{ok, hint, preview}` |
| 4 | **失败直接 throw**，由上层统一提示 | provider 返回空结果 + 我们记录原因（UI 显示"翻译失败：额度用完/密钥错误"） |
| 5 | **`config(settings)` 声明式配置**（文本框/下拉），不是每个服务写一套界面 | `ProviderMeta` 后续加 `configFields`（endpoint/model/语言），设置页按数据渲染 |
| 6 | **AI 服务支持自定义 endpoint / 模型 / 自定义参数与请求头** | 我们的 `AiPresets`（8 个预设）+ `baseUrl/model/apiKey` 覆盖，等价能力 |

## 三、它还有什么值得留意的

- **服务分组**：免费 / 需要 key / 需要外部部署（自建 DeepLX、自建 LibreTranslate 打 📍）；
- **`type: word | sentence`**：查词与整句翻译是两个入口（我们对应 `ProviderKind` / `LookupKind`）；
- **半官方/网页端点**也放进同一条接口（如 `huoshanweb`、`youdaozhiyunllm`），只是标注为"可能失效"；
- **AI 服务**已有 `chatgpt / claude / gemini / qwenmt / azuregpt`，思路与我们"OpenAI 兼容 + 自定义 baseUrl"一致，
  它更进一步支持 **Responses API** 与**自定义请求头/参数 JSON**（我们可以后补）。

## 四、不抄的

- 它依赖 Zotero 的 `Zotero.HTTP` / `getPref` / 本地化框架 —— 我们用自己的注入式 HTTP 与设置模型；
- 它的 UI 构建 API（`AllowedSettingsMethods`）—— 我们是 Flutter，按数据渲染即可；
- 它的 AGPL/自定义授权代码本体。

## 五、我们已经落地的部分

| 文件 | 内容 |
|---|---|
| `lookup/provider_meta.dart` | `ProviderMeta`（id/name/kind/helpUrl/secretFormat/secretHint/free）+ `kProviderMetas` 注册表 + `checkSecret()` |
| `lookup/providers/libretranslate.dart` | 自建/公共实例（免 key），作为"再加一个 provider"的模板 |
| `lookup/providers/ai_translate.dart` | AI（OpenAI 兼容）+ MyMemory + DeepL |
| `lookup/providers/online_providers.dart` | Google gtx + 有道 suggest |
| `lookup/ai_presets.dart` | 8 个 AI 预设 + `TranslateSettings` |
| `lookup/paragraph_translate.dart` | 逐段翻译（结构保留） |
| `assistant/assistant_panel.dart` | 右侧侧栏（翻译，后续同栏接 AI 助手） |

## 六、新增一个翻译服务的步骤（目标：4 步、只改两处）

1. 在 `lookup/providers/` 新建一个文件，实现 `LookupProvider`（约 40–80 行）；
2. 在 `lookup/provider_meta.dart` 的 `kProviderMetas` 加一条（name/kind/secretFormat/hint）；
3. 在设置页（后续做）按 meta 自动渲染"一个密钥输入框 + 帮助链接 + 校验提示"；
4. 写 2–3 条单测（成功解析 / 失败返回空 / 密钥格式）。

> 这套结构的好处：**加服务不改 UI、不改设置存储格式**，只需要加一条数据。
