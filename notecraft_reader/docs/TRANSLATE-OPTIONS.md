# 翻译引擎选型表（2026-11 现状）

> 用户定位（2026-11-14）：「AI 时代不需要传统翻译网站，我最想要的就是 **AI 翻译**；
> 但要有多种方法可选；免费的优先；实在没有就爬。」
>
> 结论先给：**AI 翻译做主角，传统接口做兜底**。下面是把可选的东西一次列清。

---

## 一、AI 翻译（推荐的主力）

只要对方兼容 **OpenAI 的 `/chat/completions`**，我们就用同一段代码接上（`AiTranslateProvider` 已经实现）。

| 服务 | Base URL 示例 | 模型示例 | 费用 | 说明 |
|---|---|---|---|---|
| **DeepSeek** | `https://api.deepseek.com/v1` | `deepseek-chat` | 极便宜（按量） | 国内直连、中文译文质量好，**首选** |
| **月之暗面 Kimi** | `https://api.moonshot.cn/v1` | `moonshot-v1-8k` | 便宜 | 长文本强 |
| **智谱 GLM** | `https://open.bigmodel.cn/api/paas/v4` | `glm-4-flash` | 有免费模型 | `glm-4-flash` 常可免费/极低价 |
| **通义千问（DashScope 兼容模式）** | `https://dashscope.aliyuncs.com/compatible-mode/v1` | `qwen-plus` | 有免费额度 | 阿里云账号 |
| **硅基流动 SiliconFlow** | `https://api.siliconflow.cn/v1` | 多种开源模型 | 有免费模型 | 聚合平台，注册送额度 |
| **OpenRouter** | `https://openrouter.ai/api/v1` | 多种（含免费） | 部分模型免费 | 需要外网 |
| **Ollama（本机）** | `http://127.0.0.1:11434/v1` | `qwen2.5` / `llama3.1` | **完全免费** | 不联网、不花钱、隐私最好，需本机装 |
| **LM Studio（本机）** | `http://127.0.0.1:1234/v1` | 任意 GGUF | 完全免费 | 同上 |

**为什么 AI 适合翻译**：能保留原文语气/术语/格式（代码块、列表），能按段落对齐，还能加"术语表"。
传统机翻做不到这些。代价：**按 token 付费**（DeepSeek 翻一本书通常几毛到几块）。

> **注意**：AI 翻译有"幻觉"风险（漏译、擅自改写）。所以要做两件事：
> ① **逐段翻译**（不要整章一把梭）＋ ② **回填时保留原文分段结构**，方便用户对照。

---

## 二、传统接口：官方免费额度（要申请 key）

| 服务 | 免费额度（约） | 需要 | 质量 | 备注 |
|---|---|---|---|---|
| **DeepL API Free** | 50 万字符/月 | 注册 key | ★★★★★ | 欧洲语言最好；中文一般 |
| **Azure Translator (F0)** | 200 万字符/月 | key | ★★★★ | 额度大，中文不错 |
| **百度翻译开放平台** | 5 万字符/月（标准版） | appid + 密钥 | ★★★ | 国内直连稳；超额要充值 |
| **有道智云** | 新用户试用额度 | appKey | ★★★ | 之后按量付费；查词接口另有免 key 的半官方端点 |
| **腾讯云 TMT** | 100 万字符/月（体验） | SecretId/Key | ★★★ | 需签名字典较麻烦 |
| **阿里云机器翻译** | 有免费额度 | AccessKey | ★★★ | 需签名 |
| **Yandex Translate** | Yandex Cloud 提供试用额度 | key/folderId | ★★★ | Readest 用的就是它；国内需代理 |

---

## 三、免 key 的接口（半官方/网页端，会失效，做兜底）

| 端点 | 能力 | 稳定性 | 备注 |
|---|---|---|---|
| `translate.googleapis.com/translate_a/single?client=gtx` | 整句/整段 | 中 | 国内需代理；**已实现** |
| `api.mymemory.translated.net/get` | 整句 | 中 | 每日额度小；**已实现** |
| `dict.youdao.com/suggest?doctype=json` | 查词（不是整句） | 中 | **已实现** |
| `fanyi.youdao.com/translate?doctype=json` | 整句 | 低 | 现在多数情况要签名/风控 |
| `cn.bing.com/ttranslatev3` | 整句 | 低 | 需先取页面 token |
| `translate.yandex.net/api/v1/tr.json/translate` | 整句 | 低 | 需 srv 参数（网页端生成） |
| `fanyi.baidu.com/transapi` | 整句 | 低 | 需 cookie/sign |
| `www.zdic.net` / `dict.cn` | 查字词 | 低 | HTML 解析，改版就坏 |

**爬虫/半官方接口的定位**：**只做兜底**，永不作为默认。理由：改版/风控/封 IP 都会让用户以为"软件坏了"。

---

## 四、建议的落地策略

```
默认：AI 翻译（用户自己填 baseUrl/model/key；没填就用内置免费通道）
链式降级（按顺序，谁成功用谁）：
  1. AI（如果已配置）
  2. Google gtx（免 key，需网络）
  3. MyMemory（免 key）
  4. 用户自建 LibreTranslate（可选，本地/自托管）
查词（悬停）：有道 suggest → 用户导入的本地词典（StarDict，后续）
```

**分阶段**：
1. ✅ 已实现：AI / Google / MyMemory / DeepL / 有道查词；
2. 下一步：**AI 预设列表**（把上表做成一键选择，用户只填 key）；
3. 再下一步：百度 / Azure（官方 key，签名实现）；
4. 最后：Yandex、以及网页端半官方接口（只在用户显式开启时用）。

## 五、AI 翻译的工程细节（避免"翻得对但看着乱"）

1. **逐段翻译**：按段落（不是整章）发请求，段落之间串行或小并发（3~5）；
2. **保留结构**：原文有几个段落，译文就几个段落，空行位置一致；
3. **术语表**（可选）：用户可以在设置里指定"专有名词 → 固定译法"；
4. **可对照**：译文默认显示在侧栏/浮窗，点一下才替换原文（不破坏原文）；
5. **成本可见**：记录每次翻译的字符数，设置里显示"本月已用 X 字"。
