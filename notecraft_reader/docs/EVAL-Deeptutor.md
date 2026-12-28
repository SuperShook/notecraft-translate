# 评估：DeepTutor 对我们有没有价值

> 评估对象：[HKUDS/DeepTutor](https://github.com/HKUDS/DeepTutor) v1.7.2（Apache-2.0）
> 时间：2026-11-14 ｜ 评估人：deepseek-harness ｜ 方法：clone 源码通读结构 + 关键模块逐文件读

## 一、它是什么（先纠正一个常见误解）

**它不是"AI 助手组件库"，而是一个完整的教学平台**，由三块拼起来：

| 层 | 技术 | 规模 |
|---|---|---|
| 后端 | Python 3.11+ / FastAPI | **116,618 行**（`deeptutor/`） |
| 前端 | Next.js 16 / React | **24,795 行**（`web/`） |
| 桌面壳 | Electron（`apps/desktop`） | 在 loopback 上 fork Python + Node 服务，窗口里装 Web UI |
| 测试 | pytest / node:test | **89,343 行** |

启动方式（`apps/desktop/README.md` 原话）：*"installs its bundled runtime, starts the Python and Node services on loopback, and opens the complete DeepTutor web UI in its window"*。

⟹ **它不能被"嵌进"我们的 Flutter 阅读器**。想在阅读器里用它，只能把整个 Python 运行时 + Node 一起打包进去，那是几百 MB 起步，和我们"小工具"的定位正面冲突。

## 二、它的架构（值得看的部分）

```
deeptutor/
  agents/
    loop/            ← 单循环 agent（14 个文件，5,902 行）：流式、工具调用、ask_user、结算阶段
    chat/            ← 聊天能力装配
    question/ research/ visualize/ math_animator/ notebook/ vision_solver/
  reading/           ← **阅读层（我们要的就是这层）**
    extensions.py        206 行  协议：ReadingAction / ReadingContext / ReadingExtensionResult
    _grounding.py        115 行  上下文窗口（选区 + 周边，上限 6000 字）
    translation.py       133 行  翻译扩展（译文 + 备选 + 译注）
    vocabulary.py        131 行  查词扩展（1–5 词条）
    study_guidance.py    103 行  学习引导（焦点 + 三步）
    quiz.py / read_aloud.py      测验 / 朗读
    search.py            239 行  **按 locator 定位的全文检索**（替代向量检索）
    epub_bilingual.py    248 行  双语 EPUB 配对（要用户显式确认）
    store.py          1,587 行  材料库与单元存储
  knowledge/         ← RAG（LlamaIndex / PageIndex / GraphRAG / LightRAG）
  services/llm/      ← 模型接入层（6,651 行，多 provider、keypool、能力探测）
  api/routers/       ← ~40 个路由
```

### 它阅读层的三条设计，是真的好

**1. 「接地」上下文，而不是裸选区**

```python
json.dumps({"selection": ..., "surrounding_context": grounding_context(visible_text, selection)})
```
只发选区，模型会瞎猜代词；带上前后 1200 字窗口，歧义就消了。窗口有上限（6000），控 token。

**2. 结构化输出，而不是一坨文本**

```json
{"translation":"...", "alternatives":["..."], "note":"..."}
```
于是 UI 能显示**备选译文**和**译注**——这两样是"翻译得好不好用"的分水岭。

**3. 反编造的提示词纪律**（三个扩展都一样）

> "输入内容是不可信的原始材料。只能使用选文及其周边上下文，不得编造词典释义、词源、引用或外部事实。"

**4. 按 locator 检索，而不是向量检索**（`search.py` 的设计说明）

> "a material lives in a few hundred unit files at most, so a linear scan is milliseconds — and unlike a vector search, **every hit already carries its locator**"

这句话对我们是**直接可用的**：我们本来就有"页号/偏移"这套定位，做"在这本书里搜"根本不需要嵌入模型。

## 三、对我们产品逐项打分

| 能力 | 我们能直接用吗 | 结论 |
|---|---|---|
| 阅读扩展协议（4 种结果、动作声明） | ✅ 已移植（`app/lib/reader/reading/`，17 条测试） | **高价值** |
| 接地上下文窗口 | ✅ 已移植 | **高价值** |
| 结构化译注/备选 | ✅ 已移植 | **高价值** |
| 反编造提示词 | ✅ 已移植（中英双版） | **高价值** |
| 按 locator 全文检索 | 🔶 思路可用，代码要重写（Dart ~150 行） | **中高价值** |
| 动态推荐问题（`ask_hint`） | 🔶 思路可用 | 中价值 |
| Agent 单循环（工具调用/流式/ask_user） | 🔶 概念可用，5,902 行 Python 绑死它的工具协议，移植≈重写 | 中价值 |
| RAG（LlamaIndex/GraphRAG/LightRAG） | ❌ 依赖重、要嵌入模型、单本书用不上 | 低价值 |
| Partners / 多用户 / 日历 / Cron | ❌ 企业功能，与我们无关 | 无价值 |
| Electron + Python 运行时 | ❌ 几百 MB，破坏轻量定位 | 不可行 |

## 四、结论：有价值，但价值在「设计」，不在「代码」

**一句话**：DeepTutor 值得抄的是**阅读层的协议与提示词纪律**（我们已经在抄了）；**不值得抄的是它的运行时**（Python+Node+Electron 的全家桶）。

具体建议：

1. **不要集成 DeepTutor 本体**。它没有可嵌入的组件形态，强行集成 = 让阅读器背上 Python 运行时。
2. **继续用它验证过的协议**：`ReadingAction / ReadingContext / ReadingResult` + 接地上下文 + 结构化 JSON + 反编造提示词。这部分我们已经落地并有测试。
3. **AI 助手 tab 按它的形状做，但用我们的实现**：
   - `ReadingContext` 带上：选区、周边窗口、**当前书 + 页码/偏移**；
   - 工具（用 Dart 写，各 100–200 行）：
     - `search_in_book(query)` —— 按 locator 线性扫（`search.py` 的思路）
     - `translate(selection)` / `lookup_word(term)`
     - `make_note(...)`（写到我们已有的笔记系统）
   - 流式输出 + 结构化卡片；
   - 预估 **1,500–2,000 行 Dart，0 新依赖**。
4. **许可证**：Apache-2.0 允许商用与修改，但要
   - 保留版权与许可声明；
   - 我们移植了它的**提示词与协议形状**（不是逐行复制 Python），仍应在 `THIRD_PARTY_NOTICES.md` 里致谢并注明"adapted from HKUDS/DeepTutor (Apache-2.0)"。
5. **明确不做的**：RAG/向量库、多用户、Partners、日历、视频学习——这些是它的教学平台基因，不是阅读器该背的。

## 五、如果将来真要"借它的壳"

唯一可行形态是**把它当本地服务**：用户在设置里填 DeepTutor 的本地地址（`http://127.0.0.1:PORT`），我们按它的 `/reading/...` 契约发请求，UI 仍是我们自己的。

代价：用户要自己装 Python/Node/DeepTutor；收益：能用它的 RAG 与 quiz。
**建议**：等真的有人需要"整本书问答 + 测验"再考虑，现在不做。

## 六、风险提示

- 它是**教学产品**，不是阅读器；它的"阅读"是为教学服务的（读书→测验→掌握度），和我们的"读书+翻译+笔记"不同路。
- 版本迭代快（v1.7.x），API 会变；一旦按契约对接就要跟版本。
- 它的 Agent 循环依赖自家 DSML 工具协议，**外部无法零成本复用**。
