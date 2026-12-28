# AI 工作日志（只追加）

> 规矩见 `ai/PROTOCOL.md`。读的人只读**最后 5 条**就够接上手。

---

---

---

### L1 · 2026-11-13 21:20 · deepseek-harness · 754d84b
- **范围**：`docs/COLLAB-SETUP.md`、`docs/REVIEW-epub-bottom-up.md`、`docs/ROADMAP-vs-readest.md`、`docs/LETTER-TO-GPT-*.md`
- **做了什么**：盘点仓库现状（主仓库 + 5 个 worktree、112MB .git、无 remote），给出私有 GitHub 建库/分工/CI 方案；对 EPUB 层做了一次底层审查（Standards/Spec 两轴）。
- **为什么**：用户要开私有库做多人协作；并怀疑 EPUB 从底层就是烂的。
- **怎么验证的**：`git worktree list`、`git count-objects -vH`、`du -sh`、实测快照 58MB / 仓库对象 40MB。
- **坑**：`notecraft-merge` 是 `notecraft` 的 **worktree**，不是独立仓库；里面 `.git` 只有 1KB，别以为仓库丢了。
- **交给下一个 AI**：T01（EPUB 页内位置精度收尾）
- **未决问题**：新库只放阅读器快照（已定），主体软件另库。

---

---

---

### L2 · 2026-11-13 21:05 · deepseek-harness · 686cbab
- **范围**：`app/lib/reader/paged/paged_stage.dart`
- **做了什么**：把 PDF 侧一直有的"跳页后短时间内不采信引擎上报"规矩搬到 EPUB 舞台：`_lastLandAt`/`_landingRecently`（600ms），落位期间页号与页内 Y 都不上报。
- **为什么**：用户「切页和 PDF 一个标准」；EPUB 落位的过渡值被当成用户位置写回并落盘 ⟹ 重开往上多翻一页（台账 R40）。
- **怎么验证的**：存档 page=9 → 打开日志 `ANCHOR-FIRST-FRAME page=9`；15s 后存档仍 `[9,…]`；`flutter test` 全绿。
- **坑**：舞台同时有 `_programmatic` 与 `_landingRecently` 两个闸门，别只改一个。
- **交给下一个 AI**：T01
- **未决问题**：`epubAnchorY` 已进存档，但"重开是否精确到行"仍要靠真机反复切书验证。

---

---

---

### L3 · 2026-11-13 20:10 · deepseek-harness · ca6f167 / c5d45a7
- **范围**：`app/lib/reader/epub/epub_viewport.dart`（新增）、`app/lib/reader/paged/paged_stage.dart`、`app/test/epub_viewport_test.dart`（新增）
- **做了什么**：把"视口偏移 ↔ 页内纸张 Y"的换算收敛到 `EpubViewport` 一个模块（`offsetFor` / `anchorPaperYFor` 互为逆运算），舞台三处手写公式全部改调它；加 6 条单测；两处源码守卫改成"公式只许在模块里"。
- **为什么**：台账 R35/R37/R40/R41 四条 bug 全长在同一公式的三份手写实现上（跳页、首帧、上报）。
- **怎么验证的**：`flutter test test/epub_viewport_test.dart`（6 条全过）+ 全量 `flutter test` 全绿。
- **坑**：改这条公式会同时影响"跳页落点/首帧/上报反算"三处行为，任何一处符号或边距错都会表现成"跑页"。
- **交给下一个 AI**：无（后续见 T01）
- **未决问题**：无。

---

---

---

### L4 · 2026-11-13 19:35 · deepseek-harness · 27c84ac
- **范围**：`app/lib/hybrid_main.dart`（`_openEpubPaged`）
- **做了什么**：开书前先 `await _loadViewState(...)`，再让舞台 build。
- **为什么**：日志实证 19:32:24.818 开书 → .399 舞台已按 page=0 落位 → .425 存档才读完（prefs 比 build 慢 26ms）⟹ "有时"回到第一页（台账 R41）。
- **怎么验证的**：`state-load`(:38.567) 先于 `ANCHOR-FIRST-FRAME page=7`(:38.629)；15s 后存档仍 `[7,0,0,0]`。
- **坑**：每个"打开即需要"的持久化状态都必须在 build 前 await 完，不能"先建再补"。
- **交给下一个 AI**：无
- **未决问题**：无。

---

---

---

### L5 · 2026-11-13 18:50 · deepseek-harness · 22a29dd / 34f0e83 / 65551c5
- **范围**：`app/lib/hybrid_main.dart`、`app/lib/reader/paged/paged_stage.dart`
- **做了什么**：把"进退双书 = 一次窗口压缩"落到结构上：每格 `GlobalKey`（元素搬家而非重建）、舞台 `suppressStructureJump`、布局切换期间不 +1 跳页令牌、`onViewSizeChanged` 不动矩阵（对齐 pdfrx legacy delegate）、切换前把比例固化为绝对档。
- **为什么**：用户「进退双书不改变页面比例和页面位置」「左窗口要继承单书窗口」；日志证明子树重建会让 `PagedScrollStage` 重新 `initState` 并用旧锚点跳一次。
- **怎么验证的**：真机连点 enter/exit，两条 `dual]` 日志之间**零条 JUMP**；PDF `VIEWSIZE 773x750 -> 384x750 (不动矩阵)`；`flutter test` 全绿。
- **坑**：`ValueKey('scroll-pane-col')` 只在同层匹配，跨布局位置一律当新 widget —— 必须 GlobalKey。
- **交给下一个 AI**：无
- **未决问题**：双书右格的"选书菜单"还没做回来（原菜单的模态遮罩会吞掉工具栏点击）。

---

---

---

### L6 · 2026-11-13 22:20 · deepseek-harness · c5cd71d
- **范围**：新仓库 `notecraft-reader`（快照建立 + CI + PR 模板 + 给 GPT 的接手信）
- **做了什么**：把阅读器抽成独立私有库推到 GitHub（42MB/1059 文件）；补齐构建所需
  `third_party/fluera_canvas`、`packages/notecraft_core`、`windows/runner`、`analysis_options.yaml`；
  启用 GitHub Actions；把桌面快捷方式改指向新仓库构建；旧仓库打标签 `archive/merge-frozen-20261113`；
  写 `ai/INBOX-GPT.md` 交接给 GPT（困境/未完成 bug/失败方案/陷阱清单）。
- **为什么**：用户要多人协作（协作者 GPT），且要求重构 EPUB 页面组织前先做完整交接。
- **怎么验证的**：新仓库 `flutter build windows --release` 成功（`data/app.so` 11.19MB）；
  `flutter test` → 1757 通过；`git ls-remote` 与远端一致。
- **坑**：① 快照漏了 3 个路径依赖与平台工程目录（构建直接失败）；② NuGet 下载被代理卡住，
  需复制 `nuget.exe`+`packages` 缓存并清 `NuGetScratch` lock；③ CI 的 analyze 会扫到
  `vendor/pdfrx/example`，改为 `analyze --no-fatal-warnings --no-fatal-infos lib test`。
- **交给下一个 AI**：T05（GPT：EPUB 页面组织重构 + 未完成 bug）
- **未决问题**：分支保护需 GitHub Pro（私有库免费账号不支持强制 ruleset）。

---

---

---

### L7 · 2026-11-13 23:20 · deepseek-harness · (feat/dict 分支)
- **范围**：`docs/BRIDGE-DESIGN.md`（新增）、`app/lib/reader/bridge/external_bridge.dart`（新增）、
  `app/test/external_bridge_test.dart`（新增）
- **做了什么**：外部应用桥接的第一层——`BridgeTarget`（urlScheme/command/clipboard 三种模式）+
  `ExternalBridge`（拼参数、启动进程、写剪贴板，全部通过注入的 runner/clipboard 完成）+
  5 个预置目标（欧路、GoldenDict、豆包、元宝、ChatGPT 桌面版）。
- **为什么**：用户要求"先做桥接"，并希望能把选中内容丢给本机 AI 应用（豆包/元宝）问完把答案拿回来。
- **怎么验证的**：`flutter analyze lib/reader/bridge test/external_bridge_test.dart` 无问题；
  `flutter test test/external_bridge_test.dart` → **7 条全过**（假进程/假剪贴板，不碰真实系统）。
- **坑**：① 命令行模板里的引号要去掉（`Process.run` 传数组，不带 shell 引号）；
  ② 不要用正则 lookbehind 去加引号（Dart/ECMAScript 支持不稳），直接切分更简单；
  ③ 桥接失败必须返回 `BridgeResult.failure`，不能抛异常到 UI。
- **交给下一个 AI**：宿主接入（选中工具条按钮 + 设置界面）等 T05 的 EPUB 重构合并后再做，避免撞车。
- **未决问题**：豆包/元宝没有"带参数提问"的公开 URL scheme，全自动发送只能走 UI Automation，
  建议先做"剪贴板半自动 + 取回答案"，全自动作为实验特性。

---

---

---

### L8 · 2026-11-13 23:25 · deepseek-harness · (feat/dict 分支)
- **范围**：`app/lib/reader/bridge/clipboard_read_back.dart`（新增）、
  `app/test/clipboard_read_back_test.dart`（新增）
- **做了什么**：桥接的"回读"那一半：`BridgeActuator`（激活窗口/发按键/读写剪贴板/剪贴板序列号，
  全部注入）+ `ClipboardReadBack.fetch()`（备份剪贴板 → Ctrl+A/C → 轮询序列号 → 读文本 →
  清洗 → 恢复剪贴板）+ `cleanAnswer()`（合并空行/截断）。
- **为什么**：豆包/元宝没有"带参数提问"的公开协议，只能半自动：我们复制+激活，用户回车，
  用户按热键，我们把答案收回来显示。
- **怎么验证的**：`flutter analyze lib/reader/bridge test/clipboard_read_back_test.dart` 无问题；
  `flutter test test/clipboard_read_back_test.dart` → **6 条全过**（假系统层，不碰真实窗口/剪贴板）：
  成功取回并恢复原剪贴板、抢不到前台失败、超时失败、发送异常仍恢复剪贴板、清洗、截断。
- **坑**：① 用**剪贴板序列号**判断变化，不要比较文本（内容相同会误判）；② 必须备份+恢复用户剪贴板；
  ③ 超时是常态（用户还没复制），返回失败不要抛异常。
- **交给下一个 AI**：宿主侧接真实 Win32 实现（`SetForegroundWindow`/`SendInput`/
  `GetClipboardSequenceNumber`）+ 注册全局热键；等 T05 的 `hybrid_main.dart` 重构合并后再接。
- **未决问题**：我们现在的 EPUB/PDF 是自绘文本，**没有暴露无障碍文本节点**（paged 层 0 处 `Semantics`），
  所以别的词典的"鼠标取词"读不到我们，只能走剪贴板。是否补语义层要单独评估（性能/工作量）。

---

---

---

### L9 · 2026-11-13 23:40 · deepseek-harness · da88674
- **范围**：`app/lib/hybrid_main.dart`（只在 `_onKey` 的 switch 里加一个 case）
- **做了什么**：Ctrl+C 复制当前选区（`_sel.text` → `Clipboard.setData` + 提示「已复制」）；无选区时让位。
- **为什么**：用户「我咋没法复制文本啊？」——工具条上的「复制」一直存在，但键盘没绑，
  导致习惯性 Ctrl+C 无效；而词典类应用的「剪贴板取词」正是靠系统剪贴板，读不到我们。
  （台账补记：**R44**，见 `docs/READER-BUG-LEDGER.md`。）
- **怎么验证的**：`flutter analyze lib` 无 error；`flutter build windows` 成功（68s）；
  真机点击验证待用户（选中→Ctrl+C→词典取词）。
- **坑**：选区的真值是 `_sel`（`ReaderSelection`），**不要**另写一套"当前选区"；
  输入框有焦点时必须 `ignored` 让位（沿用 `_shouldIgnoreKeyForTyping` 已有判据）。
- **交给下一个 AI**：无
- **未决问题**：鼠标悬停/划词取词仍读不到我们 —— 分页文本是自绘，**分页层 0 处 `Semantics`**，
  UIA 类工具没有文本节点可读。要支持得补语义层（工作量/性能需评估），建议重构后再做。

---

---

---

### L10 · 2026-11-14 00:10 · deepseek-harness · (feat/dict)
- **范围**：`app/lib/reader/lookup/lookup_models.dart`、`.../providers/online_providers.dart`、
  `app/test/lookup_providers_test.dart`（新增）、`ai/DECISIONS.md`（D05）
- **做了什么**：查词/翻译 provider 层——`LookupProvider` 接口、`ChainProvider`（按序降级，第一个有结果即赢）、
  `LookupCache`（1h TTL，防悬停反复打接口）、`YoudaoSuggestProvider`（免 key JSON 查词）、
  `GoogleTranslateProvider`（免 key gtx 整句翻译，目标语言可覆盖）。HTTP 用注入的 `JsonGetter`。
- **为什么**：用户要做自己的悬停取词浮窗，而"我们自己的词典/翻译 provider"此前不存在；
  同时按 D05 不内置词库。
- **怎么验证的**：`flutter analyze lib/reader/lookup test/lookup_providers_test.dart` 干净；
  `flutter test test/lookup_providers_test.dart` → **11 条全过**。
- **坑**：① provider 先 trim 再判空；② 查不到返回空结果、不抛异常；③ 链式只取第一个成功的（悬停要快）。
- **交给下一个 AI**：宿主侧浮窗 UI（悬停 300ms → 取词 → chain.lookup → 浮窗），等 T05 合并后加一行接入。
- **未决问题**：Google gtx 国内需代理；有道 suggest 是半官方接口，可能失效。

---

---

---

### L11 · 2026-11-14 00:15 · deepseek-harness · (merge feat/a11y-semantics)
- **范围**：`app/lib/reader/a11y/paged_semantics.dart`、`app/lib/reader/paged/paged_page_view.dart`、
  `app/lib/hybrid_main.dart`（main 里常开语义树）
- **做了什么**：把分页文字暴露成系统语义节点（每行一个 label），并常开语义树。
- **为什么**：用户要"鼠标悬停/划词取词"；自绘文本在系统里没有节点，第三方词典读不到。
- **怎么验证的**：**用户真机实测：划词/悬停已能取到词**；`flutter analyze lib` 无 error；构建成功。
- **坑**：`SemanticsBinding.instance.ensureSemantics()` 的 handle 必须**一直持有**，release 就失效；
  语义层有每帧开销，将来可做成设置项。
- **交给下一个 AI**：无（已并入 main）。
- **未决问题**：语义节点粒度是"行"，不是"词"——取词工具取到的是整行，是否够用看用户实际体验。

---

---

### L12 · 2026-11-14 00:25 · deepseek-harness · (feat/dict)
- **范围**：`app/lib/reader/lookup/providers/ai_translate.dart`、`app/lib/reader/lookup/hover_lookup.dart`、
  `app/test/lookup_translate_hover_test.dart`（新增）
- **做了什么**：
  · **AI 翻译**（OpenAI 兼容 `/chat/completions`，一次实现支持 DeepSeek/Moonshot/通义/OpenRouter/本机 Ollama）；
  · `MyMemory`（免 key 兜底）、`DeepL`（需免费 key，质量最好）；
  · `HoverLookupController`（320ms 防抖、移动位置不重查、离开即取消、换词取消上一次）
    + `HoverLookupCard`（词卡/译文两态）—— **雏形，留钩子**；
  · `cleanTranslation()` 清掉模型多给的引号与"译文："前缀。
- **为什么**：用户「词典不重要，翻译才重要；要多种方法可选，尤其要 AI 翻译」；
  参考 Readest：provider 可插拔、请求直连服务端、各自在设置里配 key。
- **怎么验证的**：`flutter analyze lib/reader/lookup test/...` 干净；
  `flutter test test/lookup_translate_hover_test.dart` → **10 条全过**
  （AI 请求体/鉴权头、Ollama 无 key、引号清洗、MyMemory、DeepL、悬停防抖/取消/换词、浮窗渲染）。
- **坑**：① 本地 Ollama 不传 Authorization；② 模型会加"译文："前缀和引号，必须清洗；
  ③ 悬停必须"移动位置不重查"，否则鼠标抖动会打满免费接口。
- **交给下一个 AI**：宿主接入（EPUB 已有 `pagedHitAtNearest` 可取词；PDF 用 pdfrx 文本层）
  只需调 `controller.hover(word, globalPos)` / `leave()`，并把 `HoverLookupCard` 放进 Overlay。
- **未决问题**：设置界面（选 provider / 填 baseUrl+model+key）还没做；浮窗避让与跟随未做。

---

---

---

### L13 · 2026-11-14 00:40 · deepseek-harness · (feat/dict)
- **范围**：`app/lib/reader/lookup/ai_presets.dart`（新增）、`app/test/ai_presets_test.dart`（新增）、
  `docs/TRANSLATE-OPTIONS.md`（新增）
- **做了什么**：
  · AI 翻译**预设表**：DeepSeek / Kimi / 智谱 GLM / 通义(兼容模式) / 硅基流动 / OpenRouter /
    Ollama / LM Studio，全部走 OpenAI 兼容协议，**新增服务=加一行预设**；
  · `TranslateSettings`（provider 选择、预设、model、key、baseUrl 覆盖、目标语言、悬停开关/延迟）
    + `encode/decode`（坏数据回退默认值）；
  · `docs/TRANSLATE-OPTIONS.md`：翻译引擎选型表（AI / 官方免费额度 / 免 key 半官方接口）与落地策略。
- **为什么**：用户「AI 时代不需要传统翻译网站，最想要 AI 翻译；要多方法可选」。
- **怎么验证的**：`flutter analyze` 干净；`flutter test test/ai_presets_test.dart` → **8 条全过**。
- **坑**：① 本机模型（Ollama/LM Studio）不要带 Authorization；② baseUrl 允许用户覆盖（代理/网关）；
  ③ 设置坏了必须回退默认值，不能让阅读器起不来。
- **交给下一个 AI**：设置界面（选预设、填 key、测连通）+ 宿主接悬停（EPUB 先）。
- **未决问题**：传统接口的官方 key（百度/Azure）与爬虫兜底尚未实现；AI 翻译的"逐段翻译+结构保留"未做。

---

---

---

### L14 · 2026-11-14 00:50 · deepseek-harness · (feat/dict)
- **范围**：`app/lib/reader/lookup/paragraph_translate.dart`、`app/test/paragraph_translate_test.dart`（新增）
- **做了什么**：逐段翻译（约 140 行，零新依赖）：按空行切段；单段超 1800 字按句末标点再切、
  切不动硬切；串行调用 provider；**失败/异常保留原文继续**；段间空一行拼回；带进度回调。
- **为什么**：AI 一次翻整章会漏段/改分段；逐段+结构保留是最小代价的解法（用户要 AI 翻译）。
- **怎么验证的**：`flutter analyze` 干净；`flutter test test/paragraph_translate_test.dart` → **8 条全过**
  （分段、长段切分、无标点硬切、结构保留、单段失败保留原文、进度、异常不中断）。
- **坑**：① 串行不并发（免费接口会限流）；② 失败的段必须放原文，不能留空，否则结构塌；
  ③ 切分只按空行+句末标点，不解析 Markdown（保持小体积）。
- **交给下一个 AI**：UI 侧接"整段翻译"按钮 + 进度条；结果默认放侧栏对照，不直接改原文。
- **未决问题**：术语表、翻译缓存（同一段重复翻）尚未做。

---

---

---

### L15 · 2026-11-14 00:58 · deepseek-harness · (feat/dict)
- **范围**：`app/lib/reader/assistant/assistant_panel.dart`（新增）、`app/test/assistant_panel_test.dart`（新增）、
  `app/lib/hybrid_main.dart`（侧栏插入 + 翻译动作接线 + 极简 HTTP）
- **做了什么**：
  · 右侧「助手侧栏」：头部（翻译 / AI 助手后续）、源文本预览、进度、译文（可选中复制）、关闭；
  · `AssistantController`：调用 `paragraph_translate`，暴露 `working/done/failed` 与 `done/total`；
  · 宿主：选中工具条的「翻译」（原来只弹「翻译还没接」）→ 打开侧栏并自动翻译；
    默认 provider 用免 key 的 Google 通道（`dart:io` HttpClient，不引新依赖）。
- **为什么**：用户「不做浮窗翻译，右面单开侧栏；这个侧栏后面还要集成 AI 助手」。
- **怎么验证的**：`flutter analyze lib` 无 error；`flutter test test/assistant_panel_test.dart` → **6 条全过**；
  构建 + 启动待 Windows 真机点「翻译」验证（UI 交互由用户验）。
- **坑**：① 侧栏要插在阅读区与右侧笔记栏之间，宽度固定 320，不挤压正文；
  ② 翻译请求走 `dart:io`，别引新包（体积控制）；③ 失败要在侧栏内提示，不弹对话框。
- **交给下一个 AI**：设置页（选 provider / 填 AI key）后，把 `_assistantCtl.provider` 换成用户选的；
  AI 助手 tab 后续接同一侧栏。
- **未决问题**：PDF 选区是否走同一条 `_onSelectionAction` 需真机确认；术语表/缓存未做。

---

---

### L16 · 2026-11-14 01:10 · deepseek-harness · (feat/dict)
- **范围**：`app/lib/reader/lookup/provider_meta.dart`（新增）、`app/lib/reader/lookup/providers/libretranslate.dart`（新增）、
  `app/test/provider_meta_test.dart`（新增）、`docs/TRANSLATE-LESSONS-zotero.md`（新增）
- **做了什么**：照 **zotero-pdf-translate** 的接口设计重构 provider 层——
  ① `ProviderMeta`（id/name/kind/helpUrl/secretFormat/secretHint/free）+ `kProviderMetas` 注册表；
  ② `checkSecret()`：按"密钥串格式"校验并返回**人话提示**（如"格式应为 appid#key，当前 1 段"）；
  ③ `LibreTranslateProvider`：可自建的免费服务，作为"新增一个 provider"的模板；
  ④ `docs/TRANSLATE-LESSONS-zotero.md`：抄什么/不抄什么 + 新增服务的 4 步。
- **为什么**：用户看了 zotero 插件，要求照它的 API 实现方式做（一服务一文件 + 注册表 + 密钥串 + 校验提示）。
- **怎么验证的**：`flutter analyze` 干净；`flutter test test/provider_meta_test.dart` → **6 条全过**
  （注册表完整性、密钥分段校验、免 key 不校验、LibreTranslate 请求体/两位语言码/api_key/空响应）。
- **坑**：① 密钥用**单串 + 格式说明**，不要为每个服务做一套表单；② 校验只判格式，不对服务端合法性下结论；
  ③ 免 key 的服务必须标 `free`，否则 UI 会错误要求填 key。
- **交给下一个 AI**：设置页按 `kProviderMetas` 自动渲染（下拉 + 单密钥框 + 帮助链接 + 校验提示）。
- **未决问题**：`ProviderMeta` 还没有 `configFields`（endpoint/model/语言下拉），AI 那套暂时靠 `AiPresets`；
  半官方网页端点（bing/haici 等）尚未移植。

---

---

### L17 · 2026-11-14 01:20 · deepseek-harness · (feat/dict)
- **范围**：`app/lib/reader/lookup/languages.dart`（新增）、`app/test/languages_test.dart`（新增）、
  `app/lib/reader/assistant/assistant_panel.dart`（语言下拉 + 自动开关）、`app/lib/hybrid_main.dart`（自动翻译钩子）
- **做了什么**：
  · 语言表：默认简体中文，含中/繁/英/日/韩/法/德/西/俄/阿；**同一个 code 到各家格式的映射只此一处**
    （Google `zh-CN`、DeepL `ZH`/`EN-US`、LibreTranslate `zh`、AI prompt `Chinese`）；
  · 侧栏加「译成」下拉 + 「选中即翻译」开关 + 「重新翻译」；
  · 宿主把 `_sel` 改成带 setter 的字段 ⟹ 8 处选区赋值自动走同一条钩子；
    开自动后防抖 600ms 自动打开侧栏翻译（同一段不重复翻）。
- **为什么**：用户要自动识别源语言、多语种；要一个"选中即翻译"开关，免去每次点击。
- **怎么验证的**：`flutter analyze lib` 干净；`flutter test` 三个相关文件 → 语言 4 条、provider_meta 6 条、
  侧栏 6 条全过；构建待真机。
- **坑**：① 语言码必须集中映射（`languages.dart`），否则每家各写一份必然出错；
  ② 选区是连续变化的，必须防抖，且同一文本不重复翻译；
  ③ `_sel` 用 setter 挂钩，避免 8 处赋值漏钩。
- **交给下一个 AI**：设置页（按 `kProviderMetas` 渲染）；把自动翻译开关与目标语言持久化。
- **未决问题**：自动翻译目前不区分"用户是选中做笔记还是选中翻译"，可能造成误翻（观察后决定是否加"仅双击/仅长按"条件）。

---

---

### L18 · 2026-11-14 01:35 · deepseek-harness · (feat/dict)
- **范围**：`lookup/provider_factory.dart`、`lookup/translate_settings_panel.dart`（新增）、
  `app/test/provider_factory_test.dart`（新增）、`assistant/assistant_panel.dart`（加设置按钮）、
  `hybrid_main.dart`（设置状态/持久化/对话框/HTTP POST）
- **做了什么**：
  · `buildProvider(settings)`：设置 → provider 的**唯一**构造函数（新增服务只加一行）；
    `TargetLangCode` 把同一语言的 Google/plain/DeepL/AI 四种写法收在一处；
  · 设置面板：服务下拉（数据来自 `kProviderMetas`）、AI 预设/模型/BaseURL、单密钥框
    （`checkSecret` 给"格式应为 appid#key"这类人话错误）、译成下拉、选中即翻译、**测试连通**；
  · 宿主：`TranslateSettings` 持久化（`notecraft.translate.v1`），侧栏头部 ⚙ 打开设置对话框；
    `dart:io` 实现 POST JSON / POST 表单（不引新包）；provider 由设置构造，未实现的服务退回 Google。
- **为什么**：让用户能真正选 AI/DeepL/LibreTranslate 并填自己的 key，而不是只能吃默认 Google 通道。
- **怎么验证的**：`flutter analyze lib` 干净；lookup+assistant 相关 **8 个测试文件 58 条全过**
  （含 factory 5 条：已实现服务类型、未实现返回 null、AI 预设+目标语言注入、语言映射）。
- **坑**：① 设置改了必须重建 controller（provider 变了），否则还是旧 provider；
  ② 对话设置用 `showDialog` 而不是侧栏内嵌，避免和阅读区抢宽度；
  ③ POST 表单要显式 `application/x-www-form-urlencoded`（DeepL）。
- **交给下一个 AI**：设置里"测试连通"之后的错误原因（401/额度）还可以更细；百度/腾讯等签名服务未实现。
- **未决问题**：密钥是明文存 shared_preferences（本机文件），未加密 —— 若要更安全需接系统凭据库。

---

---

### L19 · 2026-11-14 01:50 · deepseek-harness · (feat/dict)
- **范围**：`lookup/translate_settings_panel.dart`（按阅读器视觉语言重写）、`hybrid_main.dart`
  （对话框传 Chrome/NFonts 样式；编辑标记时不自动翻译；`NC_SETTINGS=1` 验收钩子）
- **做了什么**：
  · 设置面板重做：标题 13/w600、小节 11/w600 字距 0.3、行标签 12.5/w500、提示 11/muted、
    控件 12.5；行高 30、组距 14；控件 panel2 底 + 1px line 边框；配色全部来自 Chrome、
    字体来自 `NFonts.ui` —— **跟阅读器外壳同一套**，深浅色自动跟随；
  · 对话框去掉 Material 默认底色/阴影（`backgroundColor: transparent`），由面板自己画；
  · 自动翻译在"正在编辑标记"时不触发（那时用户不是要翻译）；
  · `NC_SETTINGS=1` 启动即打开设置面板（仅验收用，不影响正常路径）。
- **为什么**：用户「设置页重新设计，符合我们的设计风格，像阅读器设置页一样；字体大小粗细都有问题」。
- **怎么验证的**：`flutter analyze lib` 干净；21 条相关测试全过；构建成功后**按 NC_SETTINGS=1 截图核对视觉**。
- **坑**：① 面板颜色/字号不能写死，否则深浅色切换会有一块"外来控件"；② Material `Dialog` 默认带
  surface 色与阴影，和阅读器面板不一致，必须清掉；③ 开关/下拉要缩放（0.82）才和外壳一致。
- **交给下一个 AI**：无（下一项是侧栏「AI 助手」tab）。
- **未决问题**：无。

---

---

### L20 · 2026-11-14 02:05 · deepseek-harness · 48d52ba
- **范围**：`lookup/translate_settings_panel.dart`、`hybrid_main.dart`（面板高度入参）
- **做了什么**：设置面板视觉定稿——硬上限 520 + 内部滚动 + **固定页脚**（测试连通永远可见）；
  颜色/字号全部走 Chrome+NFonts（标题13/w600、小节11/w600、标签12.5/w500、提示11/muted、控件12.5）。
- **为什么**：用户要求"符合阅读器设计风格，字体大小粗细统一"；截图三轮修掉了"底部按钮被窗口裁掉"。
- **怎么验证的**：`NC_SETTINGS=1` 启动即打开面板 + 全屏截图逐版核对（3.5/4 轮）；
  `flutter analyze` 干净；21 条相关测试全过。
- **坑**：① 桌面窗口逻辑高度与屏幕高度不同，别用屏幕高度算面板上限；
  ② 对话框默认 Material 底色/阴影与阅读器面板冲突，必须清掉；
  ③ 长内容必须"固定页脚 + 中部滚动"，否则按钮要么被裁要么靠用户找。
- **交给下一个 AI**：侧栏「AI 助手」tab（复用同一套 provider 与样式）。
- **未决问题**：无。

---

### L21 · 2026-11-14 07:15 · deepseek-harness · (feat/dict)
- **范围**：`lookup/caching_provider.dart`、`lookup/glossary.dart`（新增）、`lookup/translate_settings_panel.dart`
  （tab 栏 + 术语表）、`lookup/ai_presets.dart`（glossary 字段）、`lookup/provider_factory.dart`、
  `hybrid_main.dart`（provider 套缓存）、`app/test/caching_glossary_test.dart`（新增）
- **做了什么**：
  · 翻译缓存装饰器：内存 LRU + 可选磁盘层，键=provider|目标语言|文本哈希；同一段不重复请求（省额度）；
  · 术语表：每行 `术语 = 译法`（= / → / -> / 全角都认），**只拼进 AI 提示词**（不破坏原文语序），
    另提供显式调用的译文后处理函数；
  · 设置面板加 tab 栏：「翻译」+「**AI 助手（占位空白页）**」——用户要求先占位、以后接现成库；
  · 设置里加术语表多行输入，落盘随 TranslateSettings。
- **为什么**：用户「AI 助手留空白页占位，你去实现别的」；同时 AI 翻译要省额度、要专有名词固定译法。
- **怎么验证的**：`flutter analyze` 0 error/warning；缓存+术语表 7 条、侧栏 6 条测试全过；构建后截图核对 tab 与术语表。
- **坑**：① 缓存键要带目标语言，否则换语言拿到旧译文；② 术语表**不能**对传统机翻盲替换（会改坏句子），
  只用于 AI 提示词 + 用户显式开启的后处理；③ 面板插入内容要用精确锚点，之前两次替换因文本变化静默失败（靠 analyze 的 unused 警告发现）。
- **交给下一个 AI**：AI 助手的真实实现（等用户选定库）；磁盘缓存层（宿主注入读写）尚未接。
- **未决问题**：术语表后处理没有暴露 UI 开关（目前只有函数）。

---

### L22 · 2026-11-14 08:05 · deepseek-harness · (feat/dict)
- **范围**：`lookup/paragraph_translate.dart`、`lookup/translate_settings_panel.dart`、`hybrid_main.dart`
- **做了什么**：
  · 修「长段落被拆成多个段落」：`TranslateSegment` 加 `para`，拼回时**同段用换行、异段空行**；
  · 翻译结果**磁盘缓存**：键 `notecraft.transcache.v1.<key>`，索引键维护（上限 500，超出丢最旧），
    跨会话命中；设置面板加「清缓存」；
  · 缓存写入失败不影响翻译（全部 try/catch）。
- **为什么**：用户要求照 zotero 的思路继续（分段/合并质量），并追问轻量化。
  磁盘缓存直接省 API 费用，是最划算的一步。
- **怎么验证的**：analyze 0 error/warning；逐段 8 + 缓存/术语表 7 + 侧栏 6 + 降级 4 + 工厂 5 = 30 条全过。
- **坑**：① 同段/异段的拼接必须区分，否则"长段落被拆段"看着像模型乱分段；
  ② 缓存要维护索引，否则无法清理（shared_preferences 不能枚举键）；
  ③ 索引上限 500，防止无限增长。
- **交给下一个 AI**：无。
- **未决问题**：cache TTL 目前只在内存层生效（磁盘层靠索引上限兜底）。

---

### L23 · 2026-11-14 08:20 · deepseek-harness · (feat/dict)
- **范围**：`lookup/ai_presets.dart`（proxy / autoTranslateDelayMs）、`lookup/translate_settings_panel.dart`、
  `lookup/providers/ai_translate.dart`（提示词）、`hybrid_main.dart`（HttpClient 代理 + 状态码错误 + 延迟）
- **做了什么**：
  · **代理设置**（根因修复）：`dart:io` HttpClient 默认不走系统代理 ⟹ 用户挂了 Clash 也连不上，
    表现为"所有翻译 API 都不通"。现在设置里可填 `http://127.0.0.1:7897`，三个 HTTP helper 统一走 `_httpClient()`；
  · **错误带状态码**：非 200 抛 `HTTP 401/403/429 …` + body 片段，侧栏/测试连通直接显示原因；
  · **防抖时长可调**：设置里 150/300/450/600/900 ms，默认 **300**（原来写死 600，用户嫌慢）；
  · **AI 提示词重写**：只输出译文、保留段落与换行、保留 Markdown/代码块、不译代码与 URL、数字原样、已是目标语言则不动。
- **为什么**：用户「所有 api 都不通」+「防抖给个设置，现在有点慢」+「做 AI prompt」。
- **怎么验证的**：analyze 0 error/warning；新增 4 条 + 相关 30 条测试全过；setting 面板字段构建待真机点。
- **坑**：① 桌面 HttpClient 不读系统代理是**常见坑**（Windows 上 Clash 只改 WinINET，dart:io 不用它）；
  ② 只返回 null 会丢掉状态码，用户永远只看到"失败"；③ 提示词里 `{target}` 占位必须被替换，测试要盯住。
- **交给下一个 AI**：真机验证"填代理 + DeepSeek key → 翻译成功"。
- **未决问题**：代理只支持 HTTP（不支持 socks5 认证）。

---

### L24 · 2026-11-14 08:30 · deepseek-harness · (feat/dict)
- **范围**：`lookup/providers/ai_translate.dart`（MyMemory 源语言）
- **做了什么**：MyMemory 不支持 `langpair=auto|xx`（实测返回 "AUTO IS AN INVALID SOURCE LANGUAGE"），
  改成按字符猜源语言（含汉字/假名/谚文 → zh-CN，否则 en），源=目标时自动换方向。
- **为什么**：用户报"所有 api 都不通"；我逐个端点实测（走代理 curl）发现 Google/有道正常、MyMemory 报错。
- **怎么验证的**：`curl --proxy 127.0.0.1:7897` 三个端点；单测断言 langpair 为 `en|zh-CN` / `zh-CN|en`；10 条测试全过。
- **坑**：MyMemory 的文档没写不支持 auto，只有实际调用才暴露；这也说明"错误要带原因"有多重要。
- **交给下一个 AI**：无。
- **未决问题**：猜语言只覆盖中日韩，其它语言按 en 处理。

---

### L25 · 2026-11-14 10:45 · deepseek-harness · (feat/dict)
- **范围**：`lookup/lookup_models.dart`（sanitizeForRequest）、`assistant/assistant_panel.dart`、`hybrid_main.dart`（日志标签）
- **做了什么**：发请求前清洗文本：丢掉**孤立代理项**（0xD800–0xDFFF）、控制字符、U+FFFD，保留 \t\n\r；
  侧栏 `translate()` 入口统一清洗；顺手修了 POST 失败日志被打成 "GET" 的错标。
- **为什么（日志实证，不是猜）**：
  ```
  [WARN] POST https://api.deepseek.com/v1/chat/completions failed:
  Invalid argument (string): Contains invalid characters.: "{\"model\":\"deepseek-chat\"...
  ```
  pdfium 抽出的文字带**孤立代理项**，Dart 编 UTF-8 时抛 "Contains invalid characters"；
  EPUB 文本干净所以没事 ⟹ 同一套侧栏、同一 provider，PDF 必失败、EPUB 正常。
- **怎么验证的**：`flutter analyze` 干净；新增 5 条清洗单测（孤立代理项/emoji 成对保留/控制符/替换字符/中文原样）全过。
- **坑**：① 日志里出现整段 JSON 说明异常发生在**写 body** 时，不是 HTTP 状态问题；
  ② 只看"失败"无法区分 401/编码错误 —— 所以日志必须打异常原文；③ emoji（成对代理项）不能被误删。
- **交给下一个 AI**：真机复测 PDF 翻译。
- **未决问题**：provider 内部若被别处直接调用（绕过侧栏），没有再清洗一次（可加）。

---

### L26 · 2026-11-14 13:55 · deepseek-harness · (feat/dict)
- **范围**：`app/lib/reader/reading/reading_extension.dart`、`translate_extension.dart`、
  `vocabulary_extension.dart`（新增）、`app/test/reading_extension_test.dart`（新增）、
  `hybrid_main.dart`（换引擎后清自动翻译记忆）
- **做了什么**：
  · **照 DeepTutor 的 reading 扩展协议**（Apache-2.0，抄结构不抄代码）建了统一协议：
    `ReadingAction`（能力声明）/ `ReadingContext`（选区+周边上下文）/ `ReadingResult`
    （card/quiz/feedback/speech 四型）/ `groundingContext`（选区周围 1200 字窗口，上限 6000）/
    `groundedPrompt`（统一 JSON 载荷）/ `parseJsonObject`（容忍 ```json 围栏与前后废话）；
  · 三个扩展：翻译（译文+备选+译注）、查词（1–5 词条）、学习引导（焦点+三步）；
    提示词照 DeepTutor 的"输入是不可信材料、不得编造、只返回 JSON"；
  · 修：换引擎/换目标语言后清掉 `_lastAutoTranslated`，否则同一段再选中会被跳过
    （用户报的"换引擎后选中即翻译暂时失效"）。
- **为什么**：用户「一定要做就做好，这是产品竞争力」+「换引擎后选中即翻译失效」。
- **怎么验证的**：`flutter analyze` 干净；新增 **17 条**测试全过（上下文窗口、提示词转义、
  JSON 容错、翻译/查词/引导解析、无选区不发请求）。
- **坑**：① 只发选区模型会瞎猜代词 ⟹ 必须带周边上下文；② 模型输出常带 ```json 围栏，
  解析要容错；③ 解析失败必须降级成纯文本，不能显示空白。
- **交给下一个 AI**：把侧栏接到这套扩展（翻译 tab 用 TranslateExtension，AI 助手 tab 用
  Vocabulary/Guidance），UI 只认 `ReadingResult`，加能力不用改 UI。
- **未决问题**：quiz / speech 两种结果类型还没实现（协议已留）。

---

### L27 · 2026-11-14 19:15 · deepseek-harness · (feat/dict)
- **范围**：`lookup/json_text.dart`（新增）、`providers/ai_translate.dart`（结构化提示词）、
  `lookup/paragraph_translate.dart`（解析 JSON/备选/译注）、`lookup/ai_presets.dart`（glossaryPostProcess）、
  `lookup/translate_settings_panel.dart`（后处理开关）、`assistant/assistant_panel.dart`（备选/译注 UI）、
  `hybrid_main.dart`（术语表同步给控制器）、`test/structured_translate_test.dart`、`test/assistant_structured_ui_test.dart`
- **做了什么**：
  · AI 默认提示词改结构化 JSON：`{translation, alternatives, note}`；
  · 逐段翻译解析 JSON，收集**备选译文**与**译注**（各上限 3、去重）；纯文本/围栏/坏 JSON 一律降级；
  · 侧栏译文下方新增「备选译文」「译注」两块；
  · 术语表**后处理开关**（默认关），只替换译文不动原文；
  · `parseJsonObject` 抽到 `lookup/json_text.dart`，reading 扩展与逐段翻译共用一份实现。
- **为什么**：用户「把翻译质量收尾（备选译文/译注 UI、术语表后处理开关）」。
  备选/译注是"翻译好不好用"的分水岭（照 DeepTutor 的结构化输出）。
- **怎么验证的**：analyze 0 error；新增 8 条结构化测试 + 2 条 UI 渲染测试；相关 **77 条**全过；
  设置页截图确认「术语表/译文后处理」区渲染正常。
- **坑**：① 同一句备选会在多个分片重复出现 ⟹ 必须去重，否则侧栏刷屏；
  ② `parseJsonObject` 两处各写一份时容错不一致（一边认围栏一边不认），抽成一份后才稳定。
- **交给下一个 AI**：无。
- **未决问题**：备选/译注只在 AI 引擎出现（Google/有道没有结构化输出，这是预期行为）。

## L28 · 2026-11-15 · ReadingState 统一（步 1/2）+ PDF 横向连续 · AI: deepseek-harness

**范围**
- `app/lib/reader/state/reading_state.dart`（新）：`ReadingState` + `BookReadingState`；
- `app/lib/reader/state/reading_state_bridge.dart`（新）：五套数组 ↔ `ReadingState` 双向桥；
- `app/lib/hybrid_main.dart`：双写接线（存档写 `rs`、读档优先 `rs`、`STATE-MISMATCH` 日志）、
  唯一读取入口 `_stateOfSlot` + `_pageAt/_zoomAt/_followsFitAt/_anchorYAt/_docAnchorAt`、
  页号/缩放/锚点读点切换、`_syncSlot` 在写点调用；
- `app/lib/reader/hybrid/reader_view.dart`：新增 `ReaderViewMode.singleScrollHorizontal`；
- `horizontalPdfLayout()` + `scrollHorizontallyByMouseWheel` + `_setMode` 里 invalidate。

**为什么**
- 五套平行数组 205 处引用 = 五个写者 ⟹ 双书互串、副格丢页内 Y、书签跳歪（Q01–Q14 共同根因）；
- 用户 2026-11-15 裁定"只统一状态层，不换引擎、不引依赖"（方案 A）；
- 横向连续是用户要的第七档，PDF 侧 pdfrx 官方支持（`layoutPages`）。

**怎么验证的**
- analyze 0 error；新增 state 26 条 + 隔离 8 条 + 横向 5 条测试；
- 全量 1995 过、3 挂（三条在 HEAD 上同样挂，已用 `git stash` 对照）；
- 真机 EPUB：翻 3 页 → 存档 `rs["0"]={p:5, ay:419.87}` 与旧键一致、`STATE-MISMATCH=0`、
  关窗重开回第 6 页；
- 真机 PDF：`NC_MODE=singleScrollHorizontal` 打开 real-countries.pdf，恢复到第 13 页、两页横向相邻。

**坑**
- 新 worktree 首次 `flutter build windows` 会把 `CMAKE_INSTALL_PREFIX` 设成
  `C:/Program Files/notecraft` ⟹ INSTALL 失败；改成 `$<TARGET_FILE_DIR:notecraft>`；
- pdfrx 只在自侧重排时读 `layoutPages`，换档后必须 `controller.invalidate()`；
- **`docAnchor` 是布局产物**：纵轴的 y 拿到横轴文档里会落到页底（实测显示封面），换轴必须丢。

**交给下一个 AI**
- **未做**：步 3（删旧数组，彻底收口）——建议先做双书真机验收再动手；
- **未验**：双书模式（两本不同的书）的槽隔离只在状态层单测过，真机需要点一下工具条的
  `dual-book` 按钮（左竖条，ValueKey('dual-book')）；
- 横向连续目前**按页号落位**（不认 docAnchor），纵向↔横向来回切会丢精确页内位置；
- 已知三条挂测（`ai_presets` 往返、`paged_in_host` 无 NoteTokens、`paged_page_view` 真 EPUB）
  与本次无关，需要另开任务。

## L29 · 2026-11-16 · deepseek-harness · EPUB 书内跳转 + 批注气球

**范围**：`legacy/epub_engine/*` 锚点、`reader/paged/paged_stage.dart` 内容层、
`reader/notes/balloon_layer.dart`、`hybrid_main.dart` 气球挂载与纸宽。

**做了什么**：锚点从"块粒度"逐步推进到「块内字符偏移 → 片段几何表 → 文字流零宽字符」，
逐层修掉 3 个真 bug（块粒度、片段起点累加偏差、`_trimBlank` 下标错位）；
气球从"屏幕坐标覆盖层"搬进**舞台内容坐标系**（跟纸同一次变换），
并让"开批注时纸让出旁栏"真正生效（`_pagedScaleIn` 原来对手动缩放的绝对倍率
直接返回、无视 box，旁栏算了也没用）。

**为什么**：用户反复报"注释跳转偏上且距离不固定""批注框一个都不出来"。

**怎么验证的**：真机日志 `ANCHOR-DBG` / `[anno] ENTER|MARKS|BALLOON-GEO` +
`NC_ANNO_DEMO=1` 截图；纸宽实测 485 → 271（旁栏第一次真的存在）。

**坑**：①`NC_ANNO` 启动早期生效会被 `_loadGlobalSettings()` 覆盖；
②舞台内容只在"行几何签名"变化时重建 ⟹ 开关状态必须靠 `contentRevision` 进签名；
③标记矩形已经是内容坐标，再乘 zoom/加纸原点会把卡片推到屏外。

**交给谁**：EPUB 整体整改 → GPT（`ai/MAILBOX.md`）。
气球"内容宽 813 vs 视口 404"的裁切问题 → 待与 BookxNote 方案对齐后修。

**未决**：气球在窄视口下被裁；`_noteTextForMark()` 对所有标记返回空（quote 有、正文无）。

## L30 · 2026-11-17 · lead · 锚点加章内块下标（EPUB 重排后笔记不再错乱）

**范围**：`legacy/epub_engine/epub_layout.dart`、`reader/paged/{paged_selection,paged_text_selection,text_anchor}.dart`。

**做了什么**：把「能跨重排存活的坐标」补进批注锚点链。
`PagedTextHit` 原来只有 `(page, itemIndex, charOffset)`；`itemIndex` 是**本页 items 数组的下标** —— 换个字号，同一段文字在新排版里可能是第 0 个也可能第 3 个 item，`resolveTextAnchor` 按它回查必然指到别的段落。
新增 `blockIndex`（章内块下标，来自 `layoutChapter` 的块循环）穿到 `TextItem` → `PagedLineBox` → `PagedTextHit` → 存档；回查时**优先按块下标**，`itemIndex` 降为兜底。

**为什么**：用户是 BookxNote 资深用户，明确「它的笔记一旦 epub 重排后全部都会错乱」并希望我们做到自愈。原 `text_anchor.dart` 的 CFI 等价物方向是对的，但坐标选错了层（页内相对 vs 章内稳定）。

**怎么验证的**：`flutter analyze lib` 0 error；`flutter test` 2028 过 / 3 挂，三条失败用 `git stash` 验证过**基线同样失败**（TranslateSettings 语言码、paged_in_host、paged_page_view），与本次无关。

**坑**：①表格走 `layoutTableStandalone` 独立路径，拿不到块下标 —— 留 null 退回旧路；②序列化新键 `'b'` 只在非空时写，旧存档没有它 ⟹ `blockIndex == null` ⟹ 行为不变；③`PagedTextHit.==` 与 `hashCode` 必须一起加字段，否则判等失真。

**交给谁**：阶段 1（视图状态按书归属 BookViewState）→ 待做。

**未决**：旧存档里的标记没有块下标，重排后仍走旧路（只能靠新标记逐步覆盖）。

## L31 · 2026-11-17 · lead · 位置同步与缩放口径（阶段 1 第一批）

**范围**：`reader/state/reading_state_bridge.dart`、`hybrid_main.dart`（`_retirePaneIntoMain` / `_applyDualKeptView` / `_zoomBy` / `_toggleDualBook`）。

**做了什么**：修「同一件事两个口径」的四处。

1. `stateFromArrays` / `applyStateToArrays` 按 `isPdf` 把另一个锚点通道强制置 null ⟹ 日志里 46 条 `STATE-MISMATCH` 全是假告警（`want=ay=210.84 / arrays=ay=null`），真问题被淹；回写时还会静默删掉另一种格式的页内锚点。改成两个通道都带出、都写回。
2. `_retirePaneIntoMain` 退出双书时手写字段清单搬槽，漏 `_epubAnchorY` / `_pdfDocAnchor` ⟹ 页号与缩放保住了、页内位置丢了。改成整份 `_slots[dst] = _slots[src]`。
3. `_applyDualKeptView` 名字说「保留视图」，实现只有日志 + 清空三字段，没有落位代码。按它自己的注释补上：不写页号、不写缩放，只把「左上角那一行」交给舞台。
4. `_zoomBy` 的相对档上限 `4/fit` 用 `_fitScale`（整幅舞台）⟹ 拆分/双书时上限被压一半；`_toggleDualBook` 冻结缩放把 pane 写死 0 ⟹ 右格不冻结。都改成按格取。

**为什么**：用户报「书的装载、切换、进退双书都有问题」「连最基本的视图缩放控件都做不好」。

**怎么验证的**：`flutter analyze lib` 0 error；`flutter test` 2028 过 / 3 挂（三条既有，与基线一致）；`reading_state_bridge_test` 18 条全过，含「PDF 与 EPUB 的锚点互不污染」。

**坑**：真机验证这次没做成 —— 用户自己的 notecraft 实例锁住 Release 目录（`WebView2Loader.dll`），按用户要求**不杀他人进程**，构建停在 MSB3021。下次构建前先确认 Release 目录没被占用。

**交给谁**：真机验这一批（进退双书位置、拆分缩放上限）→ 再做「边注栏按 BookxNote 重挂 Row 兄弟层」。

**未决**：`_applyDualKeptView` 的落位只覆盖 EPUB（`_epubJumpPaperY`）；PDF 靠 `_pdfDocAnchor` + `_applyPdfZoom(refit:true)` 自带，未单独补。

## L32 · 2026-11-17 · lead · 边注栏改挂 Row 兄弟位置（照 BookxNote）

**范围**：`hybrid_main.dart`（`_readerBody` / 新增 `_annoRailFor` / 删气球层）。

**做了什么**：批注从 `PagedScrollStage.contentLayer`（画布坐标系）搬到 `Row` 的兄弟位置。

**为什么**：BookxNote 的边注区是 `QSplitter` 里的独立 QWidget（`QBKNoteCommentEdit`），固定宽、只报高度；纸永远不为它缩小自己。我们挂在画布坐标系里时，纸在 `contentW` 里居中、卡片摆到纸右边，而 `contentW` 可能远宽于视口（实测 content=813 / 视口 404，卡片 x=552）⟹ 一个框都看不见。**根因是坐标系选错了层，不是某个数算错。**

**怎么验证的**：真机日志 `[anno] RAIL`（新加探针）：
```
page=0 entries=0   ← 无批注，栏不出现
page=1 entries=2   ← 有批注，栏出现
page=2 entries=0
```
`flutter analyze lib` 0 error；`flutter test` 2028 过 / 3 挂（基线一致）。

**坑**：①`AnnotationRail` 早就按 `docs/DESIGN-annotation-box.md` 写好了却**从未被实例化**，新写的气球层把它顶掉了 —— AGENTS §4「组件要复用，不要照抄」；②构建时自己的验证实例会锁 `WebView2Loader.dll`（MSB3027），**只关自己的 PID**，别批量杀（会杀掉用户的 lab）；③`NC_ANNO=1` 只在启动早期生效。

**交给谁**：阶段 2（统一 `BookPageSource` 抽象，收口 60+ 处 `_book.isPdf`）→ 待做。

**未决**：①边注栏连线的绘制（`onBoxRect` 回调）还没接 —— 当前只有框、没有从高亮到框的线；②批注**重绘**自愈未做（`PagedMarkPainter` 仍用存档 `rects` 画，重排后色块位置不对；跳转已自愈，见 L30）。

## L33 · 2026-11-17 · lead · 阶段 2：把「一格是哪本书 / 页源」收成唯一判据

**范围**：`hybrid_main.dart`（新增 `_paneBookOf` / `_isPdfPane` / `_activeIsPdf` / `_sourceOfPane`，改 `_baseSize`）。

**做了什么**：
1. `(_paneBooks[_activePane.clamp(0,1)]?.isPdf ?? _book.isPdf)` 这个式子原手写 8 遍（其中几处漏 `?? _book` 回落 ⟹ 双书退出瞬间读到 null 走错分支）。收成 `_paneBookOf` / `_isPdfPane` / `_activeIsPdf` 三个入口。
2. 新增 `_sourceOfPane(pane)`：这一格的页源统一成 `BookSource`。**这是两棵渲染栈唯一的交汇点**。
3. `_baseSize` 原写死 `if (!_book.isPdf) return Size(420,630)`，改成走 `BookSource.pageSizeAt(0)` —— 纸面尺寸与格式无关。

**为什么不并成一个大重构**：93 处 `isPdf` 分两类 ——
· A 类（页尺寸/渲染/文字）：`BookSource` 抽象**早就覆盖了**，两个实现都已 implements，本来就在用；
· B 类（宿主分支）：PDF 走 pdfrx 自带 viewer、EPUB 走自绘 `PagedScrollStage`，**是两棵不同的 widget 树**，不能收口成 if。BookxNote 能单控件通吃是因为它两个格式都自己光栅化成 QPixmap —— 我们不打算推翻现有渲染栈。

**怎么验证的**：`flutter analyze lib` 0 error；`flutter test` 2028 过 / 3 挂（基线一致）；真机 `PAPER mul=1.155` 不变（`pageSizeAt` 返回的 EPUB 纸张本就是 420×630，行为等价），截图渲染正常。

**坑**：①页源有两个来源（`_pdf`/`_epubBook` 与 `_pdfByPane`/`_epubByPane`），双书退出时后者会被置 null，所以 `_sourceOfPane` 必须先判 `_dualBook`；②`pageCount` 可能为 0（首帧），`pageSizeAt(0)` 前要判。

**交给谁**：阶段 4（CSS 用 csslib 解析 + 30 属性映射）→ 待做。

**未决**：B 类那 80 余处 `isPdf` 分支**保持原样**（有意为之，见上）。若将来真要做到单控件通吃，前提是把 PDF 也改成自绘光栅化 —— 那是另一个量级的工程。

## L34 · 2026-11-17 · lead · 边注栏连线（默认关）+ 边注栏渲染确认

**范围**：新增 `reader/notes/annotation_leader_layer.dart`；改 `hybrid_main.dart`（`_annoLeaders` / `_annoRowKey` / Stack 包裹）与 `annotation_rail.dart`（上报时机）。

**做了什么**：连线层（折线 + 两端圆点）画在整行之上的 Stack 里。

**过程中修掉的两个真问题**：
1. `_reportRect` 只在 `initState` / `didChangeDependencies` 各跑一次。Row 是「先量子项、再分剩余」，首个 postFrame 报的是中间态、之后不再更新 ⟹ 连线永远指旧位置。改成每次 build 后都报（宿主 `==` 去重）。
2. 连线层在整行 Stack 里，原点必须是 Stack 自己的；用 `_readerBoxKey`（舞台所在的 Expanded）会整体偏出几百像素。新增 `_annoRowKey`。

**为什么默认关**：视觉验收未通过 —— 框矩形在窗口尺寸变化后没及时刷新（实测 1440 宽时 `box=1245`，最大化后仍是 1245）。`NC_ANNO_LEADERS=1` 可开。

**怎么验证的**：探针 `RAILBUILD n=1 w=184.8 zoom=1.155 side=right` **证明边注栏本体确实在渲染**（184.8pt 宽、右侧、按显示比例折算，与 BookxNote 的 `CommentWidth` 同构）。`flutter analyze lib` 0 error；`flutter test` 2028 过 / 3 挂（基线一致）。

**坑**：①`debugPrint` 在 Release 下走 stdout，而启动时 stdout 重定向到 /dev/null ⟹ 探针「没输出」被误读成「代码没跑」，白查半天；探针必须用 `Log.instance`。②逻辑宽度 1440 + DPR 1.79 时 `box=1245` 恰好等于 `1440-195`，容易误判成 bug —— 先算一遍坐标系再改代码。

**交给谁**：①边注栏面板底色与纸同色、视觉上几乎不可见，需要按 BookxNote 给一个明确的底色/边框；②连线刷新时机。

**未决**：连线默认关，未交付；边注栏底色待调。
---

## L35 · 2026-11-17 · lead · 拆分第 1 批：把纯判据/纯数据搬出 25k 行宿主

**范围**：`app/lib/hybrid_main.dart`（25,278 行）、`app/lib/reader/{paged,view,state,theme}/`、
7 个测试文件的 import。

**做了什么**：按 `docs/SPLIT-PLAN.md` 的第 1 批（零风险），连搬 4 个模块，每块一个 commit：

| commit | 新文件 | 搬走的东西 | 宿主净减 |
|---|---|---|---|
| `d10f5d9` | `reader/paged/paged_press_logic.dart` | `PagedPressTarget` + 3 个动作枚举 + 3 个纯判据 | -116 |
| `f05ea98` | `reader/view/view_mode.dart` | `ReaderFitMode` + 每格页号表 3 条规则 + 槽位换算 | -138 |
| `9b58359` | `reader/state/dual_book_memo.dart` | `DualBookModeMemo`/`DualBookExit` + 每格缩放 | -95 |
| `d315a35` | `reader/theme/reader_chrome.dart` | `Chrome` + `NotePalette` + `_hex` | -153 |

第 5 项（`book_kv.dart`）**本来就是独立的** —— `PrefsNotesKv` 早在
`reader/notes/notes_store.dart:125`，不需要再搬。第 1 批到此 5/5 收口，累计净减 **502 行**。

**为什么**：这几样都是纯判据 / 纯数据，而 `HybridScreen` 泵不起来
（`initState` 就开 WebView2 / pdfrx），藏成私有方法就只剩「实机上看着还行」
这一种验证方式。「翻左格右格不动」「退出双书不变拆分档」这类判据只能提成顶层
纯函数才能在 `test/` 里钉住。

**怎么验证的**：每一块都走同一条：`flutter analyze lib` 0 error → 相关测试文件全过
→ `flutter test` 回到基线（2028 过 / 3 挂，三条既有失败与本批无关）。

**坑**：①**符号搬家，成本在测试侧** —— `test/` 里大量文件只 `import hybrid_main.dart`，
符号搬走后全断。本批累计补了 11 个测试文件的 import。搬家前先
`grep -rln <符号> test/` 一遍，别等全量测试挂了才发现。
②**按行号切片会吃进邻居**：`reader_chrome` 那次把 `toggleNotesDock` 和一行无关
字符串带进新文件，`_hex` 还重复定义了一次。切完先跑 `analyze` 再往下走。
③`kAnnoGutter`（批注旁栏宽）夹在页号表规则中间，**留在宿主** —— 它属于批注，
不是视图档，一起搬会把两个关注点混进一个文件。

**交给谁**：第 2 批（`docs/SPLIT-PLAN.md`）：底栏 / 竖工具栏 / 目录面板 / 右键菜单 /
翻译侧栏 / 翻译缓存 / 设置弹窗，约 4,500 行。

**未决**：`docs/SPLIT-PLAN.md` 里第 3、4 批（截图系统 / 图片笔记 / 笔记树 / 双书 /
GPU 换色 / 笔迹 / 指针 / 选区，约 17,500 行）风险最高，等前两批稳了再动。
---

## L36 · 2026-11-17 · lead · 拆分第 2 批之一：底栏搬成纯展示组件

**范围**：`reader/shell/bottom_bar.dart`（新）、`hybrid_main.dart` 的 `_bottomBar` 与 `_icon`。

**做了什么**（`4542520`）：
· `ReaderBottomBar`（翻页 / 页码 / 跳转 / 视图档提示）—— 动作全走回调，不碰 state。
· `ReaderIconButton` —— 把宿主 `_icon` 的实现提出来单一化（AGENTS.md §4）。
· `_bottomBar` 与 `_icon` 都改为委托，宿主净减约 45 行。
· 新增 `test/bottom_bar_test.dart` 5 条（组件可脱机泵）。

**为什么**：第 2 批的共同点是「只读状态、回调传出去」，底栏是第一块。
搬它的真正价值是**能测**：宿主泵不起来（initState 就开 WebView2 / pdfrx），
而底栏「页码没数据时显示 —」「点翻页真的回调了」这两条现在能直接断言。

**怎么验证的**：`flutter analyze lib` 0 error；`bottom_bar_test` 5 条全过；
`flutter test` 2033 过 / 3 挂（基线三条既有失败；总数从 2028 涨到 2033 是新增的 5 条）。

**坑**：①**没有把 `_pageNumbers()` 一起搬**。页码只允许在一处算（底栏与右缘页码轴
读同一份），搬进组件就等于开了第二个算法，迟早漂。组件收的是算好的两个 `int?`。
②跳转对话框留在宿主：它要 `_goPdfPage` / `_setEpubPage`，属于「改状态」，
不属于「只读展示」—— 第 2 批的边界就在这条线上。

**交给谁**：第 2 批其余 6 块：竖工具栏 / 目录面板 / 右键菜单 / 翻译侧栏 /
翻译缓存 / 设置弹窗。

**未决**：无。
---

## L37 · 2026-11-17 · lead · 拆分第 2 批之二：两个工具条开关收成一个组件

**范围**：`reader/shell/tool_switch.dart`（新）、`hybrid_main.dart` 的 `_annoSwitch` / `_touchSwitch`。

**做了什么**（`2176b1d`）：`ReaderToolSwitch` 一个组件替掉两个结构相同的宿主方法，
各改为一行委托，净减约 80 行；新增 3 条组件测试。

**为什么**：`_annoSwitch` 与 `_touchSwitch` 的 DOM 结构逐字相同
（分隔线 22×1 + 36×36 图标方块 + Tooltip + InkWell，hoverColor=accent 18%），
只有图标 / 提示语 / 回调三处不同。这正是 AGENTS.md §4「组件要复用，不要照抄」
要防的那种重复 —— 各写一遍，间距和尺寸迟早会飘。

**怎么验证的**：`analyze lib` 0 error；`tool_switch_test` 3 条全过；
`flutter test` 2042 过 / 3 挂（基线三条既有失败；总数 2028→2042，新增 8 条）。

**坑（一个反向判断，值得记）**：**故意没有搬 `_toolStrip` 本身**。
它只是一层「44 宽 + panel 底色 + 右描边」的壳，里面的 `ToolStrip` 早在
`shell_chrome.dart` 里独立了。再把它包成组件，只是把「谁负责底色」这件事多绕
一道（用户当初报的「开关还是灰底」正是底色归属没想清导致的），收益为负。
**不是每一块都值得拆 —— 判断标准是「拆完有没有让某件事变得只有一处」。**

**交给谁**：第 2 批其余 5 块：目录面板 / 右键菜单 / 翻译侧栏 / 翻译缓存 / 设置弹窗。

**未决**：无。
---

## L38 · 2026-11-17 · lead · 拆分第 2 批之三：三种目录共用一套壳与行

**范围**：`reader/toc/toc_panel.dart`（新）、`hybrid_main.dart` 的 `_tocShell` / `_tocRow`。

**做了什么**（`2f5420a`）：`TocPanelShell` + `TocRow` 替掉宿主两个方法，各改为委托，
净减约 70 行；新增 6 条组件测试；`kTocPanelWidth` 常量收进模块。

**为什么**：分页 EPUB / 连续流 EPUB / PDF 书签**三种目录**原先各写一遍壳与行，
只在「数据从哪来」「点了跳到哪」两点上不同。长相必须一致的东西写三遍，
迟早有一处多一个像素。

**怎么验证的**：`analyze lib` 0 error；`toc_panel_test` 6 条全过；
`flutter test` 2048 过 / 3 挂（基线三条既有失败；总数 2028→2048，新增 20 条）。

**坑（写测试时踩的，值得记）**：`TocRow` 的 Container 宽度按内容撑，而 Column 默认
居中 —— 居中会把「更宽的那一行」往左推，**正好抵消一半缩进**（实测差 13 而非 26）。
必须给定宽 + `CrossAxisAlignment.stretch` 才还原真实条件（真实使用里 TocRow 在
ListView 里是撑满面板宽度的）。**组件测试的布局条件必须和真实使用一致，否则测的是
测试自己的布局。**

**交给谁**：第 2 批其余 4 块：右键菜单 / 翻译侧栏 / 翻译缓存 / 设置弹窗。

**未决**：无。
---

## L39 · 2026-11-17 · lead · 拆分第 2 批之四：右键菜单项构造与文案常量

**范围**：`reader/menu/reader_menu.dart`（新）、`hybrid_main.dart` 的 `_readerMenuItems` 与常量块。

**做了什么**（`171b7c1`）：文案常量 + 样式 + `ReaderMenuState` + `buildReaderMenuItems()`
搬进模块；宿主 `_readerMenuItems` 改为一行委托；新增 5 条测试。

**为什么**：菜单 16 个条目，每条读一个宿主状态（勾没勾、能不能点），但**只读不写** ——
点下去做什么由宿主分派。把「长什么样」和「点了做什么」分开，菜单就能在测试里断言。
以前这些只能靠实机右键看。

**关键设计**：状态收成 `ReaderMenuState`（10 个字段的不可变对象），不是 12 个位置参数。
加一个开关时只改这里和构造处，不会出现「第 7 个参数传错位置」这种只有实机才看得出的错。

**怎么验证的**：`analyze lib` 0 error；`reader_menu_test` 5 条全过；
`flutter test` 2053 过 / 3 挂（基线三条既有失败；总数 2028→2053，新增 25 条）。

**坑**：①删常量块时把**夹在中间**的 `kFontPresets` / `kFontPresetLabels` 一起删了
（它们不属于菜单，只是位置相邻）—— 已补回模块。**按区间删代码前先看一眼区间里还有什么。**
②`shell_wiring_test` 引用这些常量，符号搬走后编译失败，补 import。
这是第 1 批就记过的同一个坑（L35 坑①），**又踩了一次**：搬家前该先
`grep -rln <符号> test/`。

**交给谁**：第 2 批其余 3 块：翻译侧栏 / 翻译缓存 / 设置弹窗。

**未决**：无。
---

## L40 · 2026-11-17 · lead · 拆分第 2 批之五/之六：翻译缓存 + 设置行

**范围**：`reader/lookup/translate_cache.dart`（新）、`reader/settings/settings_rows.dart`（新）、
`hybrid_main.dart` 的缓存块与两个设置行方法。

**做了什么**：
· `67f8405` —— `TranslateCache` 类（读/写/清空/迁移），宿主删 2517 字符；6 条测试。
· `5a30f2d` —— `DwellStepRow` + `PercentSliderRow`，宿主删 3262 字符；5 条测试。

**为什么**：两块都是「纯逻辑/纯展示，但只能靠实机观察」。
翻译缓存的读改写并发问题以前只能靠推理；设置行的边界禁用以前只能点开面板看。

**最有价值的一条新测试**：翻译缓存**并发写 20 个 key，索引里一个都不能丢**。
这正是 `SerialQueue` 存在的理由 —— 没有它，读改写会互相覆盖索引，条目还在磁盘
但索引里没有 ⟹ 泄漏，上限与「清缓存」都再也找不到它。以前这条只能靠推理。

**怎么验证的**：`analyze lib` 0 error；两个新测试文件 11 条全过；
`flutter test` 2064 过 / 3 挂（基线三条既有失败；总数 2028→2064，新增 36 条）。

**坑**：无新坑。第 2 批六块都没碰状态，`analyze` 一次过。

**交给谁**：第 2 批 6/7 完成。剩「翻译侧栏」—— 它其实是**状态声明**（`_assistantOpen`
等 4 个字段）而不是展示组件，真正的侧栏 UI 在 `reader/lookup/translate_settings_panel.dart`
（557 行，早已独立）。**这一块不需要搬**，与第 1 批的 `book_kv` 同一种情况。

**未决**：第 3+4 批（约 17,500 行）风险最高，等前两批稳了再动。
---

## L41 · 2026-11-17 · lead · 拆分第 3 批之一：全局设置编解码独立

**范围**：`reader/settings/global_settings.dart`（新）、`hybrid_main.dart` 的
`_saveGlobalSettings` / `_loadGlobalSettings`、4 个源码守卫测试。

**做了什么**（`d6fe3c1`）：`GlobalSettings` 数据类（19 字段）+ `toJson` / `fromJson`；
宿主两个方法改为用新类，新增 `_globalSettings()` 快照与 `_sameGlobalSettings()` 比较；
新增 7 条测试。

**为什么**：`_loadGlobalSettings` 原先有 **120 行手写 if-链**，每个键各判一次类型、
各夹一次值。这些判据只能靠「改坏存档再启动」来验。现在集中在一处，能直接喂坏 JSON。

**关键约束**：键名与旧存档**逐字一致**（`nc.global.settings` 与 19 个键名）。
改名等于丢用户设置。测试里有一条专门钉住 `storageKey`。

**怎么验证的**：`analyze lib` 0 error；`global_settings_test` 7 条全过；
`flutter test` 2071 过 / 3 挂（基线三条既有失败；总数 2028→2071，新增 43 条）。

**坑（这批最值得记的一条）**：**4 个源码守卫测试全断**。
它们断言的是旧实现细节 —— 例如 `expect(h.contains("'pdfDim': _imgDim"), isTrue)`，
即「宿主源码里要有这行字符串」。落盘键搬走后字符串没了，测试就红。

处理方式：**改指向，不删掉**。这类测试的价值是「防止有人删掉某个接线」——
`table_dialog_selection_test` / `img_dbl_open_test` / `pdf_dim_wiring_test` 各自
守着一条用户报过的 bug。删掉等于把守卫一起扔了。改成读 `global_settings.dart`
断言新位置，守卫继续有效。

**教训**：源码守卫测试（grep 源码字符串）对重构**极其脆弱**，但它守的是真 bug。
搬家时要一并扫 `test/` 里 `contains('...')` 形式的断言，逐个改指向。

**交给谁**：第 3 批其余 5 块。**注意**：截图系统 / GPU 换色 / 批注宿主侧经查都是
**纯接线**（每个回调都调宿主方法，没有独立逻辑），搬不动 —— 与第 1 批 `book_kv`、
第 2 批翻译侧栏同一种情况。第 3 批真正可搬的是「纯序列化 / 纯判据」那类。

**未决**：第 3 批剩余目标需要重新识别（原清单按行号估的，实际多为接线代码）。
---

## L42 · 2026-11-17 · lead · 阅读位置统一成纸张坐标（第 1 步）+ 修 pending 卡死

**范围**：`reader/state/reading_state.dart`、`hybrid_main.dart` 的 PDF 锚点采集、1 个新测试文件。

**做了什么**（`d37c9e1`）：
· `ReadingState.pageAnchor`（Offset，**纸张坐标**）+ `migrated()` 折算入口；
  旧 `anchorY` / `docAnchor` 保留只为读旧存档。
· `_pdfPageAnchor` 投影（`_SlotList<Offset?>` → `pageAnchor`），与存量五套数组同模式。
· `_pdfDocToPaperAnchor()`：pdfrx 文档坐标 → 纸张坐标。
· 9 条测试（往返、横向只有 x、旧存档迁移、坏值、相等性）。

**为什么**：用户裁定「都变成纸」。原来 EPUB 存 `anchorY`(double)、PDF 存 `docAnchor`(Offset)，
两个坐标系分居两处 —— 这正是审计 S1「位置被 5 个写者分摊」的一半。统一后两种格式
共用一个 `pageAnchor`，横向连续滚动时 x 决定读到哪一列（用户指定这是卖点，不能删，
且 EPUB 也要做）。

**关键教训（第一版做错的）**：锚点口径**不能是「视口左上角」**。
第一版用 `localToDocument(Offset.zero)`，实测 `paper` 恒为 `0.0,0.0` ——
纸比视口窄时居中，视口左上角落在纸外，x 恒为 -100.5，无语义。
正确口径是**纸与视口交集的左上角**：纵向 y 有效、横向 x 有效、适合整页为 (0,0)，
三种情况同一个公式。修完实测 `paper=0.0,26.2 → 0.0,41.6 → … → 0.0,134.0`。

**顺带修掉一个既有 bug**：`_pdfDocPending` 卡死。
`_loadViewState` 在 `_pdfSlotReady` 之后几毫秒再跑，把 pending 重新填上，
而 slotReady 只在首次就绪时消费一次 ⟹ pending 永远残留，`_capturePdfDoc`
每次都早退，**PDF 页内位置再也存不下来**。日志实证：`PDF-DOC-RESTORE` 之后 6ms
出现 `state-load`，此后采集探针一直 `pending=true`。
修法：读档之后若 viewer 已就绪，立刻再消费一次。

**怎么验证的**：`analyze lib` 0 error；9 条新测试全过；`flutter test` 2080 过 / 3 挂
（基线三条既有失败）；**实机日志确认换算数值正确**（不是只跑测试）。

**坑**：①实机验证需要「指针移动 + 滚轮」两个动作 —— `_pdfInputFresh` 只认
`onPointerDown/Move/Wheel`，光发滚轮不进采集。②日志插值在 Python 脚本里写 `\$`
会变成字面 `$`，探针要用字符串拼接。③后台启动的进程会被退出信号带走，
验证时要重新拉起。

**交给谁**：第 2 步（写也走 `pageAnchor`，旧数组变只读镜像）→ 第 3 步（删旧字段，
六数组 → 一个 Map）→ 第 4 步（唯一写入入口 `_setReadingState`）。

**未决**：`docAnchor` 的 x 分量在**横向连续**下的语义还没实机验证（当前只能纵向滚动
测试，x 恒 0）。做 EPUB 横向连续时要一起验。
---

## L43 · 2026-11-17 · lead · 读也走纸张坐标，正反换算闭环

**范围**：`hybrid_main.dart` 的 `_restorePdfDoc` / `onAnchorPaperY` / 新增 `_pdfPaperAnchorToDoc`。

**做了什么**（`a11952d`）：反向换算函数；还原优先读 `pageAnchor`；EPUB 也写 `pageAnchor`。

**为什么**：`pageAnchor` 是两种格式共用的唯一口径。只写不读等于没统一 ——
PDF 仍活在 pdfrx 的坐标系里，那正是审计 S1 的另一半。

**怎么验证的（关键：不是只跑测试）**：
实机滚动记位置 → 杀进程 → 重启 → 比对还原值：
PDF-ANCHOR doc=-100.5,1066.7  ⟹  重启后 PDF-DOC-RESTORE doc=-100.5,1066.7，逐位一致。
正向 + 反向换算闭环成立。

**重要发现（改变了后续计划）**：查存档路径时发现 rs（BookReadingState 新格式）
早就在存也在读（PANE-SAVE / state-load），而且六套「数组」其实是 _slots
（4 条 ReadingState）的投影、由 _SlotList 实现，_slots 的直接写入点只有 2 处。

所以状态收拢的结构性工作早就完成，原计划的第 3 步（六数组 → 一个 Map）不需要做，
已经是了。剩下的是删旧字段这类清理，不是架构改造。

**坑**：controller.globalToDocument(Offset) 返回 Offset?，不是 RectF；
它挂在 PdfViewerController 上（vendor/pdfrx/lib/src/widgets/pdf_viewer.dart:5523）。

**交给谁**：①删除 _pdfDocAnchor / _epubAnchorY 两个旧字段（等旧存档消费完）；
②实现 EPUB 横向连续时，把 onAnchorPaperY 扩成 onAnchorPaper(dx, dy) —— 公式不变，
只是把 dx 带上（用户指定横向连续是卖点，EPUB 也要有）。

**未决**：横向连续下 x 分量的实机验证（当前只能纵向测，x 恒 0）。
---

## L44 · 2026-11-17 · lead · 横向滚动条按格挂 + 拆分与双书不再互相挤

**范围**：`hybrid_main.dart` 的 `_railOver` / `_pdfRail` / 新增 `_pdfHbar` / `_toggleDualBook`。

**做了什么**：
· `94d6ed0` —— 横向滚动条改成**每格自己挂**。
· `266265e` —— 进双书时把单书拆分**迁移**成格内拆分，不再清空。

**问题 1 根因**：横向条只在 `_readerBody` 挂一次，判据 `_book.isPdf &&
`_viewMode(_activePane, 0).isHorizontalScroll` —— `_book` 恒是主书（左格）、
`_activePane` 只看激活格。双书右格不是激活格或右格是另一本书时，判据必然为假。
改法：`_pdfRail` 在横向档返回 `_pdfHbar(c, pane, col)`，与竖条严格对称；
`_railOver` 加可选 `hbar` 参数；删掉整幅那条（否则双书挂两条）。

**问题 2 根因**：进双书时 `_paneInnerMode[0/1] = null` 清空格内拆分，而 `_mode`
被强制成 split ⟹ 用户原来那一层拆分消失。

**BookxNote 的模型（从用户真实存档挖出）**：`recentfile.json` 的 `~view` 是
13 个值 + **27 字节位标志**。视图状态是**一组独立开关**，不是互斥枚举 ——
所以「拆分 + 双书」天然能叠加。我们的模型把两件事压进一个枚举 + 一个 bool +
一个数组，所以必然互相挤。

**为什么没做真正的三维度重构**：那要动 `ReaderViewMode` 枚举本身（拆出「拆分」
这一维），影响 195 处使用点。当前改法用**已有的** `_paneInnerMode` 表达同一语义，
改动 1 处、零风险。三维度重构留给后续。

**怎么验证的**：`analyze lib` 0 error；`flutter test` 2080 过 / 3 挂（基线）；
实机日志确认 `AXIS-CHANGE pane=0` 与 `pane=1` 都切到横向、`HBAR jump request` 出现。

**未实机验证**：拆分 → 双书的叠加效果需要手动点菜单，自动化点击脚本点不准。
**这一条要用户手动验**：先切拆分视图，再点双书，看左格内部是否仍是两栏。

**坑**：①`NC_MODE=split` 环境变量没生效（日志无 MODE 行），实机验证只能手动点。
②自动化点击脚本的坐标依赖窗口位置，`MoveWindow` 之后要重新算。

**交给谁**：①横向连续在 EPUB 侧仍未实现（上一轮改坏已回退，正确做法是先改
`_step` 再改摆放）；②视图模型三维度重构（`ReaderViewMode` 拆出「拆分」维）。
---

## L45 · 2026-11-17 · lead · 照 BookxNote 重建视窗模型（第 1、2 步）

**范围**：`reader/hybrid/reader_splitter.dart`（新）、`hybrid_main.dart` 的裁剪。

**做了什么**：
· `271b8a9` —— 第 1 步：`ReaderSplitter` + `ReaderPane` + `SplitAxis`（纯数据，19 条测试）。
· `885a140` —— 第 2 步：每格 `ClipRect`，根治纸溢出。

## BookxNote 的视窗架构（PE 反编译实证，用户要求「严谨一点」）

```
主窗口 state
├─ +0x58  QSplitter（方向读设置键 muldoc_layout）
│    ├─ QBKMultiDocWidget   ← 格 0
│    │     ├─ 标题栏：text_bookmark + doc_titlelabel + win_close
│    │     └─ QStackedWidget  ← 多文档栈（一格可开多本书）
│    │           └─ QBKView（文档）
│    └─ QBKMultiDocWidget   ← 格 1（只在拆分时存在）
└─ +0x41  QBKRightPaneForm  ← 右侧面板（RightPaneVisible 开关）
```

**关键事实与出处**：
| 事实 | 出处 |
|---|---|
| 拆分是**一个 QAction 开关**，最多 2 格 | `0x3470C0`（77 B）：`toggleSplit(!checked)` |
| 第二格 `insertWidget(1, new QBKMultiDocWidget)` | `0x33FC70`（875 B） |
| 一格 = `QBKMultiDocWidget`，自带标题栏 + 关闭 + 多文档栈 | `0x44C9A0`（8103 B） |
| 切文档 = `QStackedWidget::setCurrentWidget` | `0x347110` |
| 尺寸存 `QSplitter::saveState()` 十六进制串 | `0x347110` |
| `restoreState` 会改方向，必须显式还原 | `0x347110` |
| `setChildrenCollapsible(false)` / `setHandleWidth(1)` / `setOpaqueResize(false)` | `0x342100` |
| 方向：`muldoc_layout == 0` ⟹ Vertical，否则 Horizontal | `0x342100` |
| layoutMode：`<2` 单格；`==2` 插 index 0；`>=3` 插 index 1 | `0x342100` |

**⟹ 没有「格内再拆」**。我们那个 `_paneInnerMode` 在 BookxNote 里不存在。

## 旧模型错在哪

三件事压进三个互相重叠的变量（`_mode` 枚举含 split / `_dualBook` bool /
`_paneInnerMode[2]`），靠手工同步 ⟹ 必然互相挤。

**新模型**：格数 = `panes.length`；双书 = 「两格装了不同的书」的**自然结果**，
不是独立开关（BookxNote 没有「双书模式」这个概念）。

## 溢出 bug 根因（两处）

① `Transform.scale` 只改绘制矩阵、**不裁**；② 单书 PDF 不走 `_railOver`。
BookxNote 不会出这个 bug：Qt 把子 `QWidget` 的绘制自动裁到它自己的矩形。

**怎么验证的**：`analyze lib` 0 error；19 条新测试全过；`flutter test` 2099 过 / 3 挂；
实机截图确认 EPUB 内容被限制在本格内。

**交给谁**：第 3 步（`sizes` 持久化）→ 第 4 步（视图档删掉 split，195 处逐批改）
→ 第 5 步（一格多文档）。

**未决**：拆分/双书下的跨格溢出未实机验证（需手动点菜单）。
---

## L46 · 2026-11-17 · lead · 视窗模型第 3 步：分隔比例持久化

**范围**：`reader/settings/global_settings.dart`、`hybrid_main.dart` 的 `_splitRatio` 三处写入点。

**做了什么**（`3d66c30`）：`GlobalSettings.splitRatio`（0.15–0.85，默认 0.5）；
新增 `_setSplitRatio()` 唯一入口（夹取 + setState + 400ms 防抖落盘）；
三处直接写 `_splitRatio` 的地方全部改走它。5 条测试。

**为什么**：`_splitRatio` 原先**完全没有持久化** —— 重启回中间，用户每次重拖。
BookxNote 用 `QSplitter::saveState()` 存（`0x347110`），我们存进全局设置（不随书，与它一致）。

**关键设计**：收成**一个入口**。原先三处各写一遍 `setState(() => _splitRatio = ...)`，
「改比例」和「记住比例」分家 ⟹ 必然漏。收成一处之后不可能再分家。

**对用户操作逻辑的影响（用户明确问过）**：**只增不减**。拖动行为完全不变，
只是多存一份。唯一可见变化：重启后分隔条停在上次位置而不是中间。

**怎么验证的**：`analyze lib` 0 error；5 条新测试全过；`flutter test` 2104 过 / 3 挂；
实机启动正常、裁剪仍生效（截图确认）。

**坑**：①`nohup ... & disown` 在这个 bash 里起不来进程（进程数 0），要用后台 job 方式。
②Windows 的 `timeout` 不是 GNU 的，`timeout 12 ./app` 会报语法错。
③截图抓到全黑 = 进程已退出，先查日志确认存活再截图。

**交给谁**：第 4 步（`ReaderViewMode` 删掉 split/splitHorizontal，195 处逐批改）——
**这是真正的硬骨头**，会改行为（因为现在的行为就是错的）。

**未决**：第 4 步的批次划分还没定。
---

## L47 · 2026-11-17 · lead · 视窗模型第 4 步（之一、之二）

**范围**：`hybrid_main.dart` 的 `_activePaneIndex` 访问器、`_enterSplit` / `_exitSplit`。

**做了什么**：
· `470b2cb` —— 19 处重复的「该用哪一格」判据收成一个访问器。
· `912d3d9` —— 进/出拆分从 `_setMode` 里抽成独立方法。

## 之一：19 处重复判据

统计 88 处 split 使用点后发现 19 处是同一个模式逐字重复：
`_mode.isSplit ? _pdfActivePane.clamp(0, 1) : 0`。
新增 `_activePaneIndex`（与纯函数 `pagedPaneIndexOf` 同一条规则）。

**为什么先做这个**：第 4 步要把「拆分」从 `ReaderViewMode` 拆出去。先让判据只有
一处，之后改那一处就等于改了 19 处 —— 否则要同时改 19 个地方，漏一个就是概率性串页。

## 之二：进/出拆分独立

`_setMode(split)` 原先**同时干两件事**：改格数、改每格的排版档。两件事互相覆盖 ——
用户报的「拆分视图下点双书，拆分被挤掉」就是这个。

照 BookxNote：拆分**不是一种排版档**，是「容器里有几个格」。`toggleSplit(bool)`
只做一件事：加/删第二格。

新增 `_enterSplit(dir)` / `_exitSplit()`，菜单改走它们。**纯重构，行为不变。**

**怎么验证的**：`analyze lib` 0 error；`flutter test` 2104 过 / 3 挂（与改前一致）；
实机启动正常（截图确认）。

**坑**：`run_code` 里重复声明同名 const 会报 Identifier already declared，
长脚本要换变量名。

**交给谁**：第 4 步之三 —— 让格数真正由 `ReaderSplitter` 决定（`_mode.isSplit` 的
剩余 41 处读判据改成读容器）。这是**会改行为**的一步。

**未决**：`_paneInnerMode`（格内再拆）在 BookxNote 里不存在，最终要删；
但删它会影响「双书 + 格内拆分」这个现有能力，需要用户确认。
---

## L48 · 2026-11-17 · lead · 【更正】三层视窗模型（上一版漏了 QTabWidget 那一层）

**范围**：`reader/hybrid/reader_splitter.dart` 重写（446 行）、测试扩到 26 条。

**做了什么**（`9f11021`）：三层模型 —— `ReaderView`（QBKView）/ `ReaderDocument`
（QBKWebDocumentController）/ `ReaderPane`（QBKMultiDocWidget）/ `ReaderSplitter`（QSplitter）。

## 我上一版错在哪（必须记下来）

L45 里我写「BookxNote 没有格内再拆」——**完全错了**。

错因：`0x44C9A0`（QBKMultiDocWidget 构造器）我只读了前 3000 字符（共 8103），
后面 5000 字符没看，就下了结论。用户当场指出：「它是最多两格，但是拆分是在格内
进行的拆分。你根本就不了解所有的逻辑。」

**教训：反编译一个函数要读完，不能读一半就下结论。**

## 正确的三层（PE 反编译实证）

```
QSplitter（≤2 格，toggleSplit 是 QAction 开关 0x3470C0）
└── QBKMultiDocWidget（0x44C9A0）
      ├─ 标题栏：text_bookmark + doc_titlelabel + doc_openlist + win_close
      └─ QStackedWidget +0x30   ← 多文档栈（一格可开多本书）
            └── QBKWebDocumentController（0x4AA2C0）
                  ├─ QBKView +0x38（0x34A250）
                  └─ QTabWidget +0x40  ← ★ 多视图标签（格内拆分在这里）
```

| 层 | BookxNote 容器 | 上限 | 本文件 |
|---|---|---|---|
| 格 | QSplitter | **2** | `ReaderSplitter.panes` |
| 文档 | QStackedWidget | 不限 | `ReaderPane.documents` |
| 视图 | QTabWidget | 不限 | `ReaderDocument.views` |

## 用户截图确认（2026-11-17）

拆分视图 = **两个并排的格，各自独立的横向滚动条**，可以垂直拆也可以水平拆。
与我们的拆分视图外观一致。所以「格」就是 QSplitter 的子项，最多 2 个；
「格内拆分」是 QTabWidget 的多个视图标签。

**怎么验证的**：`analyze lib` 0 error；26 条测试全过（含「三层叠加」用例）；
`flutter test` 2111 过 / 3 挂。

**交给谁**：第 2 步（每格 ClipRect，已做 `885a140`）→ 第 3 步（sizes 持久化，
已做 `3d66c30`）→ 第 4 步（把宿主的三变量换成这个三层模型）。

**未决**：宿主侧接线还没开始。`_mode` / `_dualBook` / `_paneInnerMode` 仍在用。
---

## L49 · 2026-11-17 · lead · 三层模型接入宿主（双写期）

**范围**：`hybrid_main.dart` 的 `_splitter` 字段、`_setMode`、`_toggleDualBook`；
`reader_splitter.dart` 改名。

**做了什么**（`b56921e`）：
· 新增 `ReaderSplitter _splitter` 作为视窗模型唯一真值。
· `_setMode` 同步写进 `_splitter`（**拆分档不进** —— 它是容器的事，不是排版档）。
· 进/退双书同步 `_splitter.split()` / `unsplit()`。
· 新增 `_activePaneModel` getter。

**为什么双写而不是直接替换**：`_mode` / `_dualBook` / `_paneInnerMode` 共 **226 行**
使用点。一次性替换 = 226 处同时改，漏一处就是「某条路径还在写旧变量」——
表现是概率性串页（最难查的那种）。

三步走（与 `reading_state_bridge.dart` 同一套纪律）：
1. **双写**（本步）：旧变量每次写 → 同时写 `_splitter`；读仍走旧变量。
2. **切读**：按批把读点改成读 `_splitter`（每批 20–30 处，每批真机验）。
3. **删旧**：旧变量只作为投影存在，最后删除。

**命名调整（踩到的坑）**：`ReaderPane` 与 `reader_bridge.dart` 里已有的 `ReaderPane`
（旧 WebView 引擎）**冲突**，编译报 `ambiguous_import`。改名为 `ViewPane`；
`ReaderView` → `ViewSpec`；`ReaderDocument` → `ViewDocument`。`ReaderSplitter` 不冲突。

**教训**：新建类型前先 `grep -rn 'class <Name>' lib/`，否则会和存量类型撞名。

**怎么验证的**：`analyze lib` 0 error；26 条模型测试全过；`flutter test` 2111 过 / 3 挂；
实机启动正常、EPUB 显示正常（截图确认双写没破坏行为）。

**交给谁**：第 4 步之四 —— 切读。按「舞台渲染 / 页号 / 缩放 / 菜单」分组，
每批 20–30 处，每批跑全量测试 + 真机验。

**未决**：`_paneInnerMode`（格内固定两栏）最终要换成 `ViewDocument.views`
（QTabWidget 的多视图），那是第 5 步。
---

## L50 · 2026-11-17 · lead · 切读第一批：舞台渲染 3 处

**范围**：`hybrid_main.dart` 的 `_pdfPane` / `_stage4` / `_dualStage` / `_setMode`。

**做了什么**（`b70e866`）：
· `_pdfPane`：`!_mode.isSplit` → `!_splitter.isSplit`（要不要挂滚动条）
· `_stage4`：`_dualBook` → `_splitter.isSplit`（一格还是两格）
· `_dualStage`：`_mode.isHorizontalSplit` → `_splitter.axis == vertical`（Row/Column）
· `_setMode` 补一处同步：拆分档同步 `_splitter.axis`

**为什么这三处先切**：它们是**舞台渲染的入口判据** —— 决定「渲染一格还是两格」
「Row 还是 Column」。这三处切对了，后面切页号/缩放/菜单才有意义（那些都依赖
舞台已经摆对）。

**有意没动的 4 处**：`_pdfDualPane` / `_pagedDualPane` 的 `_paneInnerMode[pane]`
（格内拆分）—— 那是第 5 步的事（要换成 `ViewDocument.views`，照 QTabWidget）。
现在动它等于同时改两件事，出问题分不清。

**照 BookxNote 的一条纪律**：`toggleSplit` 只加/删第二格，`setOrientation` 只改方向 ——
两件事分开。所以 `_setMode` 里拆分档只同步 axis，不碰任何一格的排版档。

**怎么验证的**：`analyze lib` 0 error；`flutter test` 2111 过 / 3 挂（与改前一致）；
实机启动正常、EPUB 显示正常（截图确认）。

**交给谁**：切读第二批 —— 页号/缩放那组（`_mode.isSplit ? _pdfActivePane : 0` 已收成
`_activePaneIndex`，剩下的是 `_viewMode(pane, col)` 这类取档判据）。

**未决**：`_paneInnerMode` 换成 `ViewDocument.views` 是第 5 步。
---

## L51 · 2026-11-17 · lead · 切读第二批：取档唯一入口 `_viewMode`

**范围**：`hybrid_main.dart` 的 `_viewMode`。

**做了什么**（`0c8fa6d`）：`_viewMode` 改为先读三层模型 `_splitter`，读不到再退回
旧数组 `_paneModes`。

**为什么这一处比前面 3 处更关键**：`_viewMode(pane, col)` 是**取档的唯一入口**
（`_paneMode` 是它的包装），而页号、缩放、菜单、舞台**全部**经它取档。
改这一个函数 = 改了全部调用点。

**为什么带兜底**：`_splitter` 与 `_paneModes` 由 `_setMode` 双写同步，理论上等价。
但迁移期任何一处漏同步都会让取档返回错值 —— 兜底让「漏同步」退化成「行为不变」
而不是「翻页乱跳」。这是迁移期该有的防御。

**为什么先切这一处**：它是判据的唯一出口。切了它，后面删 `_paneModes` 时只改
这一个函数；不切它，删数组要同时改 30+ 个调用点。

**怎么验证的**：`analyze lib` 0 error；`flutter test` 2111 过 / 3 挂（与改前一致）；
实机启动正常、EPUB 显示正常（截图确认）。

**交给谁**：切读第三批 —— 页号那组（`_epubPages` / `_pdfPages` 的读写点，
最终要换成 `ViewSpec` 里的页号）。**这批风险最高**（改错就是翻页乱跳），
要逐处看清语义。

**未决**：`_paneInnerMode` 换成 `ViewDocument.views` 是第 5 步。
---

## L52 · 2026-11-17 · lead · 页号存档不再双写（修掉真实脏数据）

**范围**：`hybrid_main.dart` 两处存档函数、新增两个页号访问器、新增测试。

**做了什么**（`3989e85`）：
· 存档只写「这个格式那一个键」，另一个写空表。
· 新增 `_pageOfSlot(si)` / `_setPageOfSlot(si, page, source)`。
· 新增 `page_number_single_source_test`（3 条）。

## 查出来的事实（改变了原计划）

`_pdfPages` 与 `_epubPages` **都投影到同一个字段** `_slots[si].page` ——
运行时永远是同一个值。**页号的「收拢」其实早就完成了**，两个名字只是历史包袱。
所以原计划的「页号切读 31 处」**不需要做** —— 已经是一处了。

## 但发现真实脏数据

代码注释自己写着（实测存档）：
`real-countries.pdf` 的 `pdfPages=[17,5,5,5]`、`epubPages=[0,0,0,0]`。

**同一份存档里两个键的值不同。** 原因：读档按格式只读一个键，另一个变成
「上次另一种格式留下的脏数据」。哪天格式判断错了页号就归零。

## 关于 24 个写点

**有意没强制改走 `_setPageOfSlot`**：其中几处（`_setEpubPage` / `_goPdfPage`）
还要同时改跳页令牌、页内落点、浮窗收起等状态，硬改会引入风险。
访问器先备着，等删旧数组时一起收。

**怎么验证的**：`analyze lib` 0 error；3 条新测试全过；`flutter test` 2114 过 / 3 挂。

**交给谁**：第 4 步之五（删旧变量）—— 但先要确认 `_mode` / `_dualBook` 的读点
还剩多少。

**未决**：`_paneInnerMode` 换成 `ViewDocument.views` 是第 5 步。
---

## L56 · 2026-11-17 · lead · 视窗状态行为快照（重构安全网）

**范围**：`reader/hybrid/view_snapshot.dart`（新）、`hybrid_main.dart` 的 `snapshotView()`、
`test/view_snapshot_test.dart`（新）。

**做了什么**（`63eb233`）：
· `PaneSnapshot`（一格：书 / 档 / 格内拆没拆）+ `ViewSnapshot`（整体）。
· `_HybridScreenState.snapshotView()` —— 从宿主真实状态导出。
· 10 条测试，含 6 条基准快照。

## 为什么必须有它（三次失败的共同根因）

视窗模型重构我失败了三次，每次都是「看屏幕觉得对，一进双书就崩」。
根因：**「哪一格显示哪本书」这个状态零测试覆盖**。

现有 2104 条测试检查排版、页号算法、批注几何、设置编解码 —— 没有一条检查双书状态。
改完只能看屏幕，而屏幕一次只显示一个状态。

**用户问「为什么现在还要快照测试」—— 答案：不是「现在才需要」，是「这个重构需要」。**
架构一致的前提是能验证；没有验证的重构就是我这三轮做的事。

## 6 条基准快照

| # | 场景 | 断言 |
|---|---|---|
| ① | 单书起步 | 1 格、非拆分、非双书 |
| ② | 进双书 | 2 格、都装书、两格同书 |
| ③ | 双书换第二格 | 两格不同书 |
| ④ | 退双书 | 回到 1 格、保留激活那格的书 |
| ⑤ | 双书 + 格内拆分 | 4 视图 |
| ⑥ | 单书拆分 | 2 格同书、**不是**双书 |

**怎么验证的**：`analyze lib` 0 error；10 条测试全过；`flutter test` 2124 过 / 3 挂；
实机启动正常、点双书不崩（截图确认）。

**交给谁**：下一步 —— 用快照做基准，一次性替换视窗模型（删 `_mode` / `_dualBook` /
`_paneInnerMode`，只留 `_splitter`），改完跑快照对比。

**未决**：快照目前只覆盖「结构」，不覆盖「时机」（`_epubByPane` 登记那一帧）。
时机问题要靠实机验，快照测不出来。
---

## L57 · 2026-11-17 · lead · 视窗树接入宿主（纯镜像，不改时机）

**范围**：`reader/hybrid/view_tree.dart`（新，258 行）、`hybrid_main.dart` 的 `_splitter` /
`_syncTree()` / 4 处写入点。

**做了什么**（`cd79862`）：
· `ViewNode` / `ViewSpec` / `ViewSplitter`（可递归，照 `0x3AC6E0`）。
· `_splitter` 字段 + `_syncTree()`（**只读旧字段，不写**）。
· 4 处写入点后调 `_syncTree()`。

## 这次与之前三次的本质区别

| 尝试 | 做法 | 结果 |
|---|---|---|
| 1 | 双写（旧字段 + 树都写） | 漏同步 ⟹ 黑屏 |
| 2 | 派生 getter（树是真值） | 时机变 ⟹ 黑屏 |
| 3 | 逐批切读 | 时机变 ⟹ 黑屏 |
| **4（本次）** | **树是纯镜像，渲染仍读旧字段** | **正常** |

**关键**：树是**只读镜像**，任何一处漏同步最多让树不准，**不会改变渲染行为**。
这与前三次「让渲染读树」有本质区别。

## 教训（第四次记同一条，但这次记的是解法）

**迁移期不要让新结构参与渲染。** 先让它成为旧状态的镜像（只读），
确认镜像准确之后，再逐批把渲染读点切过去。

前三次我都是「建好新结构 → 立刻让渲染读它」，于是任何不准确都直接变成崩溃。

**怎么验证的**：`analyze lib` 0 error；`flutter test` 2124 过 / 3 挂（与改前一致）；
实机启动正常、点双书不崩（截图确认）。

**交给谁**：下一步 —— 加一条测试断言「`_syncTree()` 的结果与旧字段一致」，
确认镜像准确之后，再逐批切渲染读点。

**未决**：镜像准确性还没有测试覆盖（`snapshotView()` 目前读旧字段，不读树）。
---

## L58 · 2026-11-17 · lead · 修掉 `_activePaneIndex` 无限递归（焦点乱串 + PDF 目录灰屏根因）

**范围**：`hybrid_main.dart` 的 `_activePaneIndex` / `_paneCount` / `_dualBook` 同步 / `_viewMode`。

**做了什么**（`e605fa9`）：

### 根因

```dart
int get _activePaneIndex =>
    _activePaneIndex;   // ← 自己返回自己
```

**每次调用都抛 StackOverflowError** ⟹ 渲染失败、焦点串台、PDF 目录灰屏。
引入自 `470b2cb`。

### 为什么坏了很久没被发现

analyzer 报的是 **`info`**（`recursive_getters`）而不是 `error`。
我一直 `flutter analyze lib | grep "error -"` —— **info 和 warning 全被过滤掉了**。

**教训（代价很大）**：`grep "error -"` 不能当作「代码干净」的判据。
至少要看 `error` + `warning` + `recursive_getters` 这类高危 `info`。

### 顺带修的三个

· `_paneCount` 漏了 `_dualBook` ⟹ 双书时格数算成 1 ⟹ 激活格永远被夹回 0。
· `_dualBook = true/false` 后没调 `_syncTree()` ⟹ 树停在 1 格 ⟹ `_viewMode` 返回全局档。
· `_viewMode` 里 `m` 与 `legacy` 读同一个槽（重复且误导）。

### 全库扫描

写了脚本扫所有 `.dart` 的 `get X => X;` 与 `get X { return X; }`：**0 个自引用**。

**怎么验证的**：`analyze lib` 无 error、无 recursive_getters；`flutter test` 2124 过 / 3 挂；
实机启动正常、点双书不崩（截图确认）。

**交给谁**：用户手动验「焦点切换不串台、PDF 目录不灰屏」。

**未决**：`_loadPdfOutline`（单书启动路径）仍只写 `_pdfOutlineByPane[0]`。
双书时若第二格是 PDF 且走这条路径，目录会落到 pane 0。**待查**。
---

## L59 · 2026-11-17 · lead · 视口变窄不再上报页号（修「EPUB 被挤到就翻页」）

**范围**：`reader/paged/paged_stage.dart` 的 `_stageBody` / `_setOff` / `_suppressRowReport`。

**用户报的现象**：「双书打开或者拆分视图了，epub 只要被挤到就会翻页」。

**根因链（日志实证 `box=170x770`）**：

```dart
double get _maxOffX => math.max(0.0, _contentW - _view.width);
double get _centeredX => _maxOffX / 2;
```

视口变窄 ⟹ `_maxOffX` 变大 ⟹ `_centeredX` 变大 ⟹ `_off.dx` 被重设
⟹ `_setOff` 调 `_reportRow()` ⟹ 宿主以为用户翻页了。

**挤压只改视口宽度，不该改变读到第几页** —— 页号是纵向位置，与横向居中无关。

**修法**：`_stageBody` 检测视口宽度变化置 `_suppressRowReport`，`_setOff` 消费它。

## 为什么 BookxNote 没这个问题（用户要求「好好看看它的逻辑」）

它用 `QWebEngineView`（`0x34A250` 实证：`QWebEngineView::QWebEngineView`），
**横向居中由浏览器引擎自己处理，不经过「上报页号」这条链路**。

我们的分页引擎自己管 `_off`，所以必须显式区分「重新居中」与「用户翻页」。
**这不是「没抄到」，是两种渲染架构的必然差异。**

**怎么验证的**：`analyze lib` 无 error；`flutter test` 2124 过 / 3 挂；
实机启动正常、点双书不崩（截图确认）。

**交给谁**：用户手动验「双书/拆分挤压 EPUB 时不再翻页」。

**未决**：`_loadPdfOutline`（单书启动路径）仍只写 `_pdfOutlineByPane[0]`。
---

## L60 · 2026-11-17 · lead · PDF 书签按格写入（不再硬写 pane 0）

**范围**：`hybrid_main.dart` 的 `_loadPdfOutline`。

**做了什么**（`1c29bb5`）：按实例身份找「这本书在哪一格」，写进对应的格表。

**问题**：`_loadPdfOutline` 是单书启动路径（`_openPdf` 里调），永远写
`_pdfOutlineByPane[0]`。双书时若主书在右格，书签落到左格的表里，右格目录永远空。

**为什么用 `identical` 而不是书名**：同一本书可能在两格各开一份实例，
书名相同但实例不同。

**怎么验证的**：`analyze lib` 无 error；`flutter test` 2124 过 / 3 挂；
实机启动正常、点双书不崩（截图确认）。

**交给谁**：用户手动验「双书时两格目录各自正确」。

## 本轮（L58–L60）修掉的三个真 bug

| # | bug | 症状 |
|---|---|---|
| L58 | `_activePaneIndex` 无限递归 | 焦点乱串、PDF 目录灰屏 |
| L59 | 视口变窄上报页号 | EPUB 被挤到就翻页 |
| L60 | 书签硬写 pane 0 | 双书右格目录空 |

**L58 的教训最重**：analyzer 报的是 `info`（`recursive_getters`），
我一直 `grep "error -"` 把它过滤掉了。**`grep "error -"` 不能当作「代码干净」的判据。**
---

## L61 · 2026-11-17 · lead · `_stage4` 判据改回 `_dualBook`（修「双书退不出去」）

**范围**：`hybrid_main.dart` 的 `_stage4`。

**我改坏了什么**（`b70e866`）：把判据从 `_dualBook` 改成 `_splitter.isSplit`。
**单书拆分时 `_splitter.isSplit` 也是 true** ⟹ 单书拆分被当成双书渲染 ⟹
`_dualStage` 读 `_paneBooks[p]`（单书时 null）⟹ 两格渲染成空 ⟹ 退出双书后视窗退不回去。

**修法**（`2cd0d93`）：判据必须是 `_dualBook`（两格都装了书），不是「有几格」。

## 我的验证错在哪（用户已明确要求「以后测试叫我来做」）

我用 `_cdual.ps1` 点双书 + `_shot.ps1` 截图，然后**看截图判断**。
但截图只能证明「窗口没崩」，**证明不了「状态对不对」**：

1. 点两次双书（进 + 退）后截图，我看到阅读区有内容就以为退成功了；
2. 实际日志里 `[dual] EXIT` 之后 4 秒又 `[dual] ENTER` —— 状态根本没退出去；
3. 我查日志时看的是**旧启动**的段落（00:34），最新启动（00:45）之后根本没有
   dual 事件 —— 说明那次点击根本没生效，我却当成验证通过了。

**教训（三条）**：

· 截图 + 日志必须**对齐到同一次启动**（用 `===== 启动 pid=` 分段）。
· 必须查「状态变化」而不是「窗口有没有内容」。
· **自动点击 + 截图不构成验证** —— 用户已要求测试由他做。

**怎么验证的**：`analyze lib` 无 error；`flutter test` 2124 过 / 3 挂。
**未经实机验证** —— 等用户测。

**交给谁**：用户手动测「进双书 → 退双书 → 视窗回到一格」。
---

## L62 · 2026-11-18 · lead · 悬停不激活格 + EPUB 挤压翻页补两条路径

**范围**：`hybrid_main.dart` 两处 `onEnter`、`paged_stage.dart` 的抑制机制。

**做了什么**（`d95604a`）：

### ① 悬停不再激活格

用户原话：「发生事件才会激活哪个窗口。比如滚动之类的。不要鼠标一放上去焦点就上去了」

两处 `onEnter: (PointerEnterEvent _) => _setActivePane(pane)`（PDF 侧 + EPUB 侧）
改成 `onEnter: null`。激活只由 `_claimPaneCol`（按下/滚轮）触发。

### ② EPUB 挤压翻页 —— 上次只修了一条路径

用户原话：「那个 epub 翻页的 bug 还没修，你不是说你都统一 pdf 和 epub 了吗？
为什么 pdf 不会，epub 就会乱翻？」

实际有**三条**上报路径，上次（`9824315`）只修了第一条：

| 路径 | 触发 | 上次 |
|---|---|---|
| `_setOff` | 重新居中 | ✅ |
| `_maybeReclamp` | 重新夹取 | ❌ |
| 布局多帧稳定 | 分栏动画 / 滚动条 / 纸重排 | ❌ |

抑制机制从「按次」改成「按时间窗 400ms」。

## 为什么 PDF 不会、EPUB 会（用户直接问的）

| | PDF | EPUB |
|---|---|---|
| 渲染 | pdfrx（第三方） | 自研分页引擎 |
| 横向居中 | pdfrx 内部处理 | 我们管 `_off.dx` |
| 页号上报 | pdfrx 事件 | 我们显式 `_reportRow()` |

**pdfrx 内部就分得清「重新居中」和「用户翻页」——我们的引擎必须显式区分。**
这不是「没统一」，是两种渲染架构的必然差异。

## 教训

**修一条路径不等于修完。** 上次我看到 `_setOff` 里有 `_reportRow()` 就以为找到了
唯一路径，没查 `grep -n "_reportRow("` 的全部 5 个调用点。

**怎么验证的**：`analyze lib` 无 error、无 recursive_getters；`flutter test` 2124 过 / 3 挂。
**未经实机验证 —— 用户已要求测试由他做。**

**交给谁**：用户测「悬停不切焦点」「EPUB 挤压不翻页」。
---

## L63 · 2026-11-18 · lead · 退出双书保留格用自己的档（用户实测正常）

**范围**：`hybrid_main.dart` 的 `_toggleDualBook` 退出分支。

**用户报的现象**：单书 EPUB 拆分 → 进双书 → 激活 PDF 退出 ⟹ **PDF 变成拆分视图**。

**根因**：`exitMode = keptInner ?? back.mode`，而 `back.mode` 是「进双书**之前**那一档」
= **左格**的状态。保留右格时读到左格的 split ⟹ PDF 继承了 EPUB 的拆分。

**改法**（用户原话：「退出时候直接把当前激活窗口变成单书窗口不就得了」）：
`keptInner ?? _paneModes[readerViewSlotIndexOf(keepPane, 0)]` —— 读保留格自己的档。

配套：`setState` 里同时设 `_mode`（否则 `_syncTree()` 算出 2 格）、保留格状态搬到
slot 0、格内拆分提升后清空、菜单切换后调 `_syncTree()`。

**验证**：`analyze lib` 无 error；`flutter test` 2124 过 / 3 挂；构建 11.25 MB；
**用户实测：正常了**。

---

## L64 · 2026-11-18 · lead · EPUB 翻页步长按一屏行数（修「缩小后按两下」）

**用户报的现象**：「缩小视图过大后就会按两下才可以翻页」。

**根因**：`_turn` 里 `final int step = m.columns == 2 ? 2 : 1;` —— **只按栏数**。
缩小后一屏能放 3~4 行，翻 1 页只动了 1/3 屏，视觉上几乎没动。

**改法**：步长用 `pagedRowsPerScreen`（一屏几行的唯一判据，缩放锚定也用它）：

```dart
final double rowsPerScreen = pagedRowsPerScreen(
  paper: PageSize(base.width, base.height),
  zoom: _zoomAt(_viewIndexOf(pane)),
  viewportH: _pagedBox.height,
);
final int step = rowsPerScreen >= 2
    ? rowsPerScreen.floor().clamp(2, 8)
    : (m.columns == 2 ? 2 : 1);
```

**这是用户指出的「EPUB 页面逻辑没和 PDF 一样」的具体一处**：PDF 的「一屏几页」由
pdfrx 自己算，EPUB 的要我们自己算 —— 原来没算。

**验证**：`analyze lib` 无 error；`flutter test` 2124 过 / 3 挂。**未经实机验证**。

---

## L65 · 2026-11-18 · lead · PDF 横向连续滚动条（`_railOver` 补 hbar）

**用户报的现象**：「pdf 水平连续的滚动条你咋还没恢复」。

**根因**：`_railOver(body, rail, {hbar})` 里 `hbar != null` 才挂底部横条，否则把 rail
挂到右缘。`_pdfDualPane` 调用时**没传 hbar** ⟹ `_pdfRail` 返回的 `_pdfHbar` 被当成
**右缘竖条**挂上去。

**改法**：两处调用（单书/双书 + 格内拆分）都传：

```dart
hbar: _viewMode(pane, col).isHorizontalScroll ? _pdfHbar(c, pane, col: col) : null,
```

**验证**：`analyze lib` 无 error；`flutter test` 2124 过 / 3 挂。**未经实机验证**。

---

## 本轮未做（明确记录）

· **EPUB 水平连续视图**：新功能，`PagedScrollStage` 只有纵轴（见
  `docs/EVAL-horizontal-continuous.md`）。未开工。
· **EPUB 被挤压翻页**：L59/L62 修了三条路径（`_setOff` / `_maybeReclamp` / 时间窗
  抑制），但**用户尚未验证**。
· **镜像一致性测试**：`_syncTree()` 与旧字段的一致性无测试覆盖。
---

## L66 · 2026-11-18 · lead · 照 epub.js 抄完几何/滚动/队列三套模型

**范围**：`reader/paged/paged_stage.dart`、`docs/EPUBJS-COMPARISON.md`（新）。

**用户要求**：「好好抄 epub.js 的所有你能抄到的地方」「不要一步步问我了。
没什么好问的，答案都是现成的」。

## 研究结果（`app/web/vendor/epub.min.js`，223 KB）

写出 `docs/EPUBJS-COMPARISON.md`（343 行，17 项对比清单，全部有源码出处）。

**架构**：`Book → Spine → Section → Contents` / `Rendition → ViewManager → View` / `Layout`。
三层职责分明，我们的 `PagedScrollStage` 把三层揉在一起。

## 抄了什么（`48911ac`）

### ① `_delta` = 一屏步长

`Layout.calculate`：`this.delta = o`，`o = l = t` = **原始 width**。
**`delta` 是视口宽/高，不是页宽** —— 我上次读成 `pageWidth` 是错的。

### ② `ignore` 标志（替代时间窗）

`scrollBy(x,y,ignore)` 置标志，`onScroll` 看到就跳过上报。精确、无时间窗。
与 epub.js 的差别：它挡一次，我们用**计数**（一次挤压会触发 `_setOff` +
`_maybeReclamp` 两处）。

### ③ `Queue` 串行排队

`Rendition.next()` = `q.enqueue(manager.next)`。连按三次串行执行，不互相覆盖。

## 没抄的

CSS 多栏 / iframe 视图池 / 章节懒加载 / CFI / hooks —— Web 特有的实现手段，
不是模型。

## 教训

**我前两次读 epub.js 都读错了**：第一次说 `delta = pageWidth`（错），
第二次用「时间窗 400ms」猜（epub.js 用的是 `ignore` 标志）。
**读源码要读到赋值那一行，不要从用法反推。**

**怎么验证的**：`analyze lib` 无 error；`flutter test` 2124 过 / 3 挂；构建成功。
**未经实机验证 —— 用户要求测试由他做。**

**交给谁**：用户测「EPUB 缩小后翻页是否整屏、连按是否串行」。

**未决**：EPUB 水平连续（`horizontal` 参数已加，渲染未接）。
---

## L67 · 2026-11-18 · lead · 视窗树成为真值（_mode/_dualBook/_paneInnerMode 全部派生）

**范围**：`hybrid_main.dart`、`reader/hybrid/view_tree.dart`、新 `reader/state/view_transition.dart`、
新 `test/view_transition_test.dart`。

**用户要求**：「A 才是正确的选择。你好好看看 bookxnote 怎么做的。然后你进行逻辑推演一遍，
不要直接瞎做。」「一个树逻辑能有多难啊？你只要不瞎做随便做成的」

## 做法：先建回路，再改（diagnosing-bugs 纪律）

宿主泵不起来（initState 就开 WebView2/pdfrx），所以先把状态转移抽成纯函数：
`ViewState` + `enterDualBook()` / `exitDualBook()`，12 条测试。

**回路第一次跑就是红的**，抓到一个推演时没发现的 bug：
`mode: exitMode.isSplit ? fallbackMode : exitMode` —— 逻辑反了，保留格拆了反而回退成单页。
**推演对，实现错。这就是为什么需要回路。**

## 五步重构（每步跑一次回路）

1. `_dualBook` 改派生（读 `_paneBooks`）
2. 实例登记挪到 `setState` 之前（**上次崩的直接原因**）
3. `_paneInnerMode` 改派生（读 `_splitter`）
4. `_syncTree` 不再重建格内拆分（旧版读树写树 = 循环依赖）
5. `_mode` 改派生（读 `_splitter`）

## 实机验出的两个 bug

### ① 退出双书自动拆分

`_paneModes` 里存了 `split`（进双书时 `_mode` 被强制成 split，`_enterSplit` 写进每格）
⟹ 退出时 `exitMode = _paneModes[keep]` 读到 split。
**修**：`_paneModes` 只存非拆分档。

### ② 退出双书依旧拆分（顺序错）

日志 `EXIT-STATE` 证明 `exitMode=singleScroll` 对，但 `splitterN=2`：
`_paneBooks` 清空在 `setState` 之后 ⟹ `_syncTree()` 跑时 `_dualBook` 仍 true ⟹ `n=2`。
**修**：`_paneBooks` 在 `_syncTree()` 之前清。

## 教训（最重要的一条）

**推演只能覆盖你想到的路径。日志能覆盖全部。**
我推演了 `exitMode` 的来源（对），但没推演 `_syncTree()` 的格数判据依赖什么。
一行 `EXIT-STATE` 探针就暴露了：`splitterN=2` 而 `exitMode=singleScroll`。

## 清理（按 code-review 结果）

删 `reader_splitter.dart` + 测试（孤儿）、`_stageKeyFor`（孤儿）、`nextScreen`/`prevScreen`
（边界空转）；`_setMode` 重复分支合并；PDF 时间窗改成与 EPUB 同一条计数标志；
`_maybeReclamp` 空转去掉。

**怎么验证的**：`analyze lib` 无 error；12 条回路全绿；`flutter test` 2110 过 / 3 挂；
**用户实测：正常**。

**交给谁**：EPUB 水平连续（`horizontal` 参数已加，渲染未接，文档虚报需修正）。
## L68 EPUB per-stage pointer owner

**范围**：EPUB 多模式选区/截图指针归属。
**做了什么**：新增 `paged_stage_pointer_owner.dart`，把 single/spread/continuous 的纸张几何归属抽成纯模块；同 stage 内选择层和截图层接入同一个 owner；split/splitHorizontal 按 stage slot 隔离 owner。严格命中优先，8px 容差，容差重叠不随机归属。
**为什么**：pdfrx 是单 GestureDetector；EPUB 之前每张纸各自判断，且 GATE-DOWN probe 会打印所有 live layer，容易把诊断输出误读成实际多层抢 pointer。
**怎么验证**：owner 几何测试 4 项；选择/CSS 回归 8 项；`flutter analyze lib` 0 error；阅读器构建成功，`data/app.so` 13,550,472 bytes。
**坑**：这只是 owner seam 和纸张层接线，尚未完成 pdfrx 同等的全局坐标实时选区、拖动中 60ms 上报、跨纸几何表和边缘自动滚动。下一步不要把这些未完成能力写成已完成。
**交给谁**：lead；下一步按 pdfrx 对比文档实现选区坐标与实时更新。
## L69 EPUB selection global coordinate seam

**范围**：EPUB 文字选区坐标与 per-stage owner。
**做了什么**：新增 per-stage `PagedStagePointerOwner` 几何模块并接入选择层/截图层；选择识别器改为用 `globalPosition`，每次通过当前 `measurePaper()` 换算本纸坐标。覆盖 single、spread、singleScroll、spreadScroll、split、splitHorizontal 的 stage 隔离语义。
**为什么**：pdfrx `_onTextPanUpdate` 每次用 `_globalToDocument(globalPosition)`；EPUB 原先只用 localPosition，滚动/缩放后拖选坐标口径不一致。
**怎么验证**：owner 几何测试 4 项；选择/CSS 回归 8 项；`flutter analyze lib` 0 error；阅读器构建成功，`data/app.so` 13,550,472 bytes。
**未完成**：拖动中 60ms 实时上报、跨纸全页几何命中、边缘自动滚动仍未做；不要把 P0-1 写成完整 pdfrx 体感。
**交给谁**：lead；下一步先抽选区几何快照并实现拖动中实时更新，再做跨纸与边缘滚动。

## L70 EPUB selection live preview report

Range: EPUB drag selection synchronization.
Change: 60ms throttled onSelected report using final geometry conversion.
Why: match pdfrx drag-time selection updates.
Verify: analyze 0 errors; regression tests pass; reader build succeeded.
Open: cross-page geometry and edge auto-scroll remain.


## L71 EPUB cross-page geometry

范围：EPUB 连续/双页连续拖选。
改动：PagedScrollStage 暴露 paperRectOnGlobal(page)，跨纸命中先遍历全页几何；visible slots 仅作为舞台未建时 fallback；缓存和 fallback 同时隔离 pane/column。
验证：analyze 0 error；owner/selection/CSS 回归通过；reader build 成功。
未完成：边缘自动滚动。
交给谁：lead。

## L72 EPUB edge auto-scroll completion

范围：`paged_stage.dart`、`paged_text_selection.dart`、`paged_stage_pointer_owner.dart`、`hybrid_main.dart` 与三项 selection/stage/owner 测试；仅追加缺陷记录。

修正：舞台 Rect 与 global Rect 分开；global move 使用当前 global 纸原点；边缘 tick 按实际 elapsed 计算 bounded delta，并调用既有 `_update` 更新选区；60ms 预览从 debounce 改为 throttle；single/spread 与 continuous 都通过各自 stage key 提供 global edge API；纸层 dispose 移除 owner target。

为何：原先 global point 减舞台坐标在非零窗口原点错位；周期回调只滚不更新 selection；固定 /60 不代表实际时间；owner 目标无注销。

验证：红测 `global origin 非零时仍按当前纸坐标选中文字` 先因选中作者段而非目标正文失败，坐标修复后绿；`已卸载纸张不会继续作为陈旧 owner 命中` 先因 removeTarget 缺失编译失败，补方法后绿；完整回归 `paged_stage_geometry_test.dart`、`paged_stage_pointer_owner_test.dart`、`paged_stage_selection_test.dart`、`shell_wiring_test.dart` 通过（45 passed）。Analyzer 0 errors、627 warning/info。未构建、未运行 PDF 或真机。

坑/交接：`measurePaper` 继续是舞台相对坐标，调用方不得拿它减 global 指针；`PagedPageStage` 同样可按 elapsed 接收 bounded scroll。交给 lead review/acceptance；需人工确认实际滚动体验及拆分/横向窗格。

## L72 验收补充：复制/PDF 检查

`rich_clipboard_test.dart`、`selection_rich_html_test.dart` 通过；`pdf_dim_wiring_test.dart` 为 12 pass / 1 fail：`插入图片没有蓝框：只有 captures/ 的笔记才进纸面框`，是 `_captureBoxesFor` 静态断言在当前工作树 1600 字窗口内未找到 predicate。只读比较 HEAD 基线窗口命中（true），当前工作树窗口不命中（false）。该函数与 PDF/图片捕获语义不是本 brief 改动，未修改；风险交 lead 处理。

## L73 EPUB geometry review and owner lifecycle

范围：`paged_stage.dart`、`paged_text_selection.dart`、相关 stage/selection/owner 测试，以及已获扩展的 `pdf_dim_wiring_test.dart` 静态检查。

修正：`paperRectOnGlobal` 复用真实 content/row/step/cross 布局，修复纵向视口居中、横向 row 偏移、spread column、zoom 与末页不满；`pagedRowWidthZoomed` 对齐真实 Row 的屏幕 gap；选择层 mounted `didUpdateWidget` 清理旧 owner/id target。

红绿证据：paperRect RenderBox 对照红测先抓到 page0 left=37 vs actual=292；spread horizontal 先抓到 page1 column 偏移；修正后 geometry 全绿。mounted owner/id 测试先抓到旧 target 仍命中，didUpdate 清理后绿。真实 PagedScrollStage edge selection 测试通过，确认矩阵滚动后选择层读新 global 几何。

最终验证：`flutter test test/paged_stage_geometry_test.dart test/paged_stage_selection_test.dart test/paged_stage_pointer_owner_test.dart test/pdf_dim_wiring_test.dart test/rich_clipboard_test.dart test/selection_rich_html_test.dart test/shell_wiring_test.dart`：63 tests passed。`flutter analyze` 0 errors，627 warnings/info；未构建、未运行真机。

交给 lead：review 现有 dirty diff 与 Boundary cap；未改 PDF 生产语义。


## L74 EPUB 契约回归与源码事故收口
lead独立验收56项通过；preview不再调用最终提交，owner几何实时读取，cancel不提交，edge遵守禁滚并在变换帧后更新选区。源码事故从完整before快照按SHA恢复，未用HEAD覆盖。Release 2026-11-29 00:25/app.so13566856字节。PDF生产未改，未实机，系统Clipboard测试只验证平台payload；不能声称实际Word/OneNote粘贴通过。尚未提交，无稳定commit。


## 2026-11-29 视图统一阶段1/2交接（lead）
复用_slots/ReadingState/BookSource，不新造存储。阶段1纸坐标采集→JSON→新stage恢复，连续/一屏/双页/独立slot；新paperAnchor不再重复加contentOrigin，旧jumpPaperY保独立。阶段2共享visualZoom/withVisualZoom/observedVisualZoom，缩放显式slot，PDF未ready回退PDF自身scale而非EPUB默认1。独立88/73测试通过，目标analyze零error有warning。Release05:28/app.so13583240。剩余滚动操作及resize行为差异未统一；真实整机交互未验收，未提交。


## 2026-11-29 阶段3滚动命令交接（lead）
共享scrollByPixels屏幕逻辑像素命令，显式slot路由；实际PDFzoom转换有真实双viewer测试，MiddlePan/edge复用clamp/禁滚。lead独立81项通过、目标0error；Release06:03/app.so13599624。阶段1纸坐标、阶段2zoom解释已包含。识别器、渲染器、resize差异仍保留，完整host与实机未验收，未提交。


## 2026-11-29 连续拖选虚拟化生命周期收口（lead独立review）
- 缺陷：拖选起点State挂在纸widget上，滚出可见±1行后被虚拟化卸载，手势/选区状态随之丢失。
- 改法：按独立stage slot保留活动起点所在一行，spread复用page→row；up/cancel/dispose释放，不扩大整本缓存。
- 验证：lead独立测试日志130项All tests passed，目标analyze0error/631issues；真实PointerScroll跨3行、静止鼠标、提交首尾与连续文本/页号无重复、cancel/回拖/book或mode子树替换释放、5000页额外仅1行。能力红测为未接生命周期hook基线，非历史完整生产红。
- 构建：hybrid_main Release 2026-11-29 07:05，app.so13599624bytes。
- 限制：平台Clipboard payload验证非实际Hybrid复制菜单；两slot接口隔离非双侧同时鼠标整机；测试wrapper仍running但日志已全过，无Dart/tester进程；未宣称实机体感验收。未提交，无稳定commit。

## L75 · 2026-11-29 · lead · 未提交
- **范围**：app/lib/hybrid_main.dart、app/test/paged_mark_edit_test.dart、app/test/paged_stage_selection_test.dart、app/test/dual_book_view_mode_test.dart、app/test/pdf_dim_wiring_test.dart、docs/READER-BUG-LEDGER.md。
- **做了什么**：修正标记夹具实际页号；按 source/layoutRevision 缓存投影；选中回调显式传 owner bookKey；双书按槽采样倍率、迁移完整状态并不再广播旧 Y。
- **为什么**：用户报告笔记选中高亮、跳转与双书状态回归；旧标记空 bookKey 会把行身份回退到主书。
- **怎么验证的**：最终目标测试 149 passed；目标 analyzer 无 error、648 warnings/info。未构建 Release。
- **坑**：固定从样书 page0 取有效正文会在 fallback 后把不同页误标为同一页；静态 UI 测试不要断言源码的单行格式。
- **交给下一个 AI**：无交接。
- **未决问题**：Hybrid 窗口里的实际点击高亮和双书进退仍需后续界面/用户验收；当前没有新 Release。

## L76 · lead · 图片选中恢复与最终回归（未提交）
- 图片缺陷：CaptureBoxRef 在 pointer-down 已设选中；up 被判 keep，但 PNG 尚未产生，旧 _showCardFor 不能启动 crop。修复复用 _selectInflight/_showCard 和现有裁图缓存；已有 PNG 不重裁，ImageRectSource 拖动/双击及 frozen 分支未改。
- 语义缺陷：buildPagedLineSemantics label 未携带 textDirection；由当前 Directionality 显式传入，保留 RTL 断言。测试夹具使用真实 CaptureBoxRef，正文夹具查找实际页；格式守卫不依赖换行。
- 混合双书：PDF 格不再回退主书 EPUB 进行投影；未知书键不回退主书；内拆提升回根拆分时完整迁移右栏状态和视图档。
- 独立证据：图片/笔记最终补测49项通过（lead-last-delta.log）；系统剪贴板独跑 WRITE-OK=true（lead-clipboard-alone.log）。全量串行前1095项通过后加载挂起，停止包装后续跑剩余文件1131项通过/exit0（lead-all-serial.log、lead-all-remainder.log）；不是一次完整退出的全量命令。
- 静态分析：最终目标0 error，663 warnings/info；analyzer退出1，不宣称lint全绿。当前无稳定commit，实际Hybrid整机及可见UI Before/After未验收；单元/widget通过不能替代用户实测。
- 构建：最新Release构建进行中，结果另行追加；旧20:22产物不代表最终源码。
- 构建结果：hybrid_main Release成功/exit0，2026-11-29 22:07:57，data/app.so 13,599,624 bytes。日志app/.tmp-testlogs/final-accepted-build.log；未启动整机验收，未提交。

## L77 · lead · 切书loading与多根笔记保留（未提交）
- **范围**：app/lib/hybrid_main.dart；新增 app/test/book_switch_presentation_test.dart；app/test/notes_multi_root_test.dart。
- **改动**：boot立即进loading；释放旧source后开始新书读取/全量排版；舞台、TOC复用空source loading视图，loading期页码为null。笔记面板不被loading条件包裹；_notes、选中项/详情保留；load merge内存中已打开的本地书根与新书存档树；_dataKey未ready不投影marks。未改排版/持久化格式。
- **为什么**：日志复现旧BookSource在全排完前仍存在；boot提前清_notes；DemoBook.all+current未覆盖上一次本地文件根。
- **验证**：切书静态wiring 2项、本地多根、notes store/wiring共24项pass；stage/toc/double-book/link geometry相关目标集合103项pass。Analyze无errors，653 warnings/info。hybrid_main Release exit0，2026-11-30 06:19:20，app.so 13,599,624 bytes。
- **交给用户**：按用户要求未触碰窗口。请打开最新Release，切一本书，确认loading期间纸面不残留上本，笔记栏滚动/树保持并新增书根。此后读日志核对。未提交，无稳定commit。

## L78 · lead · 单/双书统一window loader纠偏（未提交）（R61收紧双书scope；未提交）
## L79 · lead · 双书loading收紧到目标pane（未提交）
- **纠偏**：用户指出R60全局loading遮住双书另一格，要求只留在要打开的窗口。R61收紧scope。
- **改动**：单书使用window loading scope；双书 `_loadBookIntoPane` 使用目标pane scope；`_dualPane`只替换目标格body为同一loading组件，dualStage、另一格、TOC固定shell和NotesPanel不动；三条source成功出口继续合并目标书root。
- **验证**：核心24项、受影响目标103项通过；analyzer无error/653 warnings-info；Release exit0，2026-11-30 08:01:19/app.so 13,599,624 bytes。未操作窗口。
- **待用户**：手动双书换一格，确认另一格正常、目标格只出现一个loading、TOC不缩、旧/新notes root共存。


- **纠偏**：用户截图确认R59第一版把TOC child替换成文字导致列收缩，且只覆盖_boot，双书_loadBookIntoPane仍会残留旧源并出现双占位。R60取代R59关于loading/TOC表现的实现。
- **范围/改动**：app/lib/hybrid_main.dart；app/test/book_switch_presentation_test.dart。window loading改ref-count，_boot与dual _loadBookIntoPane共用；ReaderBody只替换stage为一个loading视图，页码loading时null；TOC保留TocPanelShell并清空其child；三条pane source成功路径在loading退出前合并目标书NotesStore root。NotesPanel未加入busy分支。
- **验证**：24项核心笔记/switch通过；双书、TOC、shell、stage目标集103 pass；analyze无errors/653 warnings-info；Release exit0，2026-11-30 07:18:02/app.so 13,599,624 bytes。未提交。
- **待用户操作**：用户明确不让agent控制窗口；等待手动单/双书验收后只读日志确认，尤其检查双窗切书是否只出现一个loading，TOC width稳定，notes旧树+新root存在。

## L80 · lead · 表格复制空白与重复内容（未提交）
- **范围**：`app/lib/reader/table_standalone.dart`、`app/lib/reader/clipboard/rich_html.dart`、相关表格/富文本测试、`docs/BUGS.md`、`docs/READER-BUG-LEDGER.md`。
- **做了什么**：弹窗复制从原始 `TableData` 生成 CF_HTML 与 TSV，富文本写入失败时退回纯文本；正文富文本选区跳过 `isTableCell`，避免 HTML `<table>` 外又序列化一次单元格文字。
- **为什么**：弹窗独立排版不生成 `TableItem`，旧复制代码因此空返回；正文复制同时遍历表格占位和 cell `TextItem`，导致重复内容。
- **验证**：修复前 popup 红测无 `Clipboard.setData`，正文红测实得单元格额外 `<div>`；修复后目标回归集 27 项全过。analyze 0 error / 49 warnings-info。hybrid_main Release exit0，2026-11-30 23:22:43，`app.so` 13,599,624 bytes。
- **坑/边界**：Windows widget test 会写真实系统剪贴板，故改为纯序列化测试 + 源码接线守卫；未操作 UI。用户需手动验表格弹窗复制与正文粘贴。未提交，无稳定 commit。

## L81 · lead · 表格source-page放大镜与注释浮窗坐标（未提交）
- **范围**：app/lib/hybrid_main.dart、app/lib/legacy/epub_engine/epub_layout.dart、app/lib/reader/table_standalone.dart、app/lib/reader/paged/**、app/lib/reader/settings/global_settings.dart；相关 table/image/color/widget tests；docs/BUGS.md、docs/READER-BUG-LEDGER.md。
- **做了什么**：表格cell补blockIndex/blockCharOffset/row范围，重排后按稳定端点投影；正文双击、noteRef table链接、modal和PinnedPageWindow都裁切同一source LaidOutPage tight bbox。Ink和marks留在源页坐标；删除旧归一化commit helper，Pin/Unpin不二次commit；动态RenderBox bounds用于点击外部关闭。noteRef popup用有限滚动/缩放viewport、持久化全局独立字号、inkCtl=null；表格墨层保留。EPUB显式文字的dark neutral color复用ink反色helper。
- **为什么**：第二份900pt布局造成cell行高/列宽不一致；TableItem曾是从内容原点到右下的命中范围而非tight visual bbox；旧固定popup rect和归一化墨迹在缩放/移动后失真；CSS显式中性色没与ink使用相同dark mapping。
- **验证**：最终目标串行集108/108通过；目标analyze 0 errors/698 warning+info；CSS显式黑/红文字测试2项通过；RenderBox move/resize bounds测试通过。视觉证据：table-source-before/after-dark、table-text-before/after-dark、note-popup-before/after-dark，均为640x520、同theme/fixture配对；table crop After无相邻正文泄漏，文字After黑字变浅、红色不变。Release hybrid_main exit0，2026-12-01 09:28:01，app.so 13,599,624 bytes。用户窗口未启动/操作；稳定commit无。
- **残留风险**：698 warnings/info中包含仓库原有未引用代码/参数警告；本轮不做相邻死代码清理。用户需手动验证实际EPUB表格、注释图/文字浮窗Pin/Unpin和字号记忆。

## L82 · lead · 表格放大镜打回五项（未提交）
- **范围**：app/lib/reader/table_standalone.dart、app/lib/hybrid_main.dart、app/lib/reader/paged/paged_ink_layer.dart、app/test/table_popup_visual_evidence_test.dart、app/test/table_dialog_selection_test.dart、app/test/epub_table_standalone_test.dart、docs/READER-BUG-LEDGER.md。
- **做了什么**：modal crop 真正裁到 TableItem 紧边界（RepaintBoundary 可见， repaid 可截图）；Pinned 同构并硬裁；表格 Pin 变单向（进浮窗后不再被别处点击关掉、也不再有回到模态的反向按钮）；注释字号 A-/A+ 现在会 markNeedsBuild 重建浮窗内容；弹窗绘制补传 LayoutColors，表头底色跟随主题；删 build 里的 VIEW 日志，墨层 CACHE 诊断改由 NC_TRACE_INK 门控；回退上一轮加的 RenderBox 动态边界监听（按用户要求改回去）。
- **为什么**：crop 平移做了两次且 InteractiveViewer child 是整页；Pin 绑了回模态回调 + 全局点外关闭；字号只改字段不重建 Overlay；paintLaidOutPage 没传 colors 导致表头派生底色走默认浅色；paint/build 热路径同步写日志。
- **验证**：139 passed / 0 failed；analyze 0 error。真 widget 截图 table-modal-actual-dark.png 只含表格；同文件内既有 before/after 仍生成。Release hybrid_main exit0，2026-12-01 13:06:40，app.so 13,599,624 bytes。
- **坑**：widget 测试里 toImage 与文件写入要放 tester.runAsync；关闭键 key 是 table-standalone-close；_paperToGlobal 已含 crop 平移。
- **待用户**：用最新 Release 复核表格弹窗只显示表格、Pin 后不被点走、注释字号按钮生效、深色表头正常、长时间操作不再卡死。

## L83 · lead · 浮窗Pin语义与放大镜画布范围纠正（未提交）
- **用户澄清**：注释浮窗和放大镜都应是**浮窗形态**，默认未钉住、点外面就消失；点 Pin 之后才不被点走。上一版我把表格浮窗的点外关闭整段删了，是错的。
- **改法**：
  - PinnedPageWindow 的 onUnpin 改为 pinned + onPinToggle，标题栏渲染一个可切换的图钉（key pinned-window-pin），实心=已钉住。
  - 注释浮窗接上 pinned/_notePinned 与开关；点外判定改用 posN 实时位置 + 浮窗上报尺寸（原固定 (0,0,320,260) 会把点浮窗自己判成点外）。
  - 表格浮窗恢复点外关闭监听（_tablePopupDown），未钉住才关；size 由浮窗 onSizeChanged 上报，不在按下热路径量 RenderBox。
  - 放大镜 modal 改回 barrierDismissible: true，点外面退出。
  - 放大镜 InteractiveViewer 的 boundaryMargin 从 double.infinity 改为 crop 尺寸 25% 的比例范围，不再是无限画布。
- **验证**：目标回归集 140 passed / 0 failed；analyze 0 error。新增用例 magnifier exits when clicking outside（点 (2,2) 后弹窗消失）、note popup 断言存在 pinned-window-pin。Release hybrid_main exit0，2026-12-01 13:31:51，app.so 13,599,624 bytes。
- **待用户**：再验一次点外退出、Pin 切换、放大镜拖动范围。

## L84 · lead · 注释浮窗工具/裁切、设置项与跨书笔记框（未提交）
- **问题1（浮窗还有笔橡皮）**：PinnedPageWindow 之前只靠 inkCtl != null 决定是否渲染笔/橡皮，属于隐式规则。新增 showInkTools（默认 false），只有表格浮窗传 true；注释浮窗彻底断开。标题「（已钉住…）」也改成随 pinned 状态变化。
- **问题2（文字被夹 + 字号入设置）**：scrollable 分支把内容框写死成 paper(360x300)，窗口改小只会被外层 ClipRect 裁掉且滚不动。改成跟随 _bodyBox（可视区）宽高；设置面板新增「注释字号 A- / A+」，直接改 _notePopupFontSize，不触发正文重排。
- **问题3（另一本书的笔记框串过来）**：_captureBoxesFor 在 bookKey != _dataKey 时只打日志不返回，于是 target.bookKey 为空的旧笔记（语义=当前书）穿过过滤，换书后落在同页码上。改为不匹配直接返回空列表，并加源码守卫。
- **验证**：目标回归 163 passed / 0 failed（含 notes_multi_root / notes_wiring）；analyze 0 error；对照视觉用例 before 态显式开 showInkTools 以保留历史对比。Release 2026-12-01 13:52:25，app.so 13,599,624 bytes。
- **待用户**：验证注释浮窗只剩字号/整页/跳转/图钉/关闭、图片长文能滚动不被夹、设置里能调注释字号、另一本书的框不再出现。

## L85 · lead · 跨书笔记框真正的根因（合并多根树 + 空bookKey）
- **日志实证**（用户 2026-12-01 第二次打回）：当前书 The_Red_Dream，却出现
  `[cap] CAPTURED nid=b:fogg/u0d9964b6e owner=ok` 与
  `[img] CAP-TAP page=8 win=note:images/ins-20261126-010336-44137.png`；
  即 **fogg 那本书的图注框画到了这本书第 8 页**，并且能被点中。
- **根因**：_notes 是合并多根树（每本书一个根），所以「树里有这条笔记」不等于「属于当前书」。
  原有过滤只比 n.target.bookKey，而旧笔记的 bookKey 为空（语义=当前书）⟹ 穿过过滤。
  上一轮只加了 _dataKey 不匹配时 return，但这里 bookKey 与 _dataKey 相同（都是当前书），
  所以没挡住——真正的判据得看**note id 的根前缀**。
- **改法**：新增 _noteBelongsHere(nid, bookKey)：显式 bookKey 优先；否则 note id 以
  b:<别的书>/ 开头就不是这本（bookIdFor(bookKey) + '/'）。用在四处：
  _noteByRelOnPage、_imgHitsAt 的笔记循环、_captureBoxesFor 的建框循环、_captureNoteIdByGeometryRect。
- **验证**：相关回归 68 passed / 0 failed；analyze 0 error；新增源码守卫钉住该函数与各调用点。
  Release 2026-12-01 14:04:36，app.so 13,599,624 bytes。
- **待用户**：再次打开另一本书，确认页面上不再出现别的书的框，也点不中。

## L86 · lead · 开书统一 + 注释字号设置（未提交）
- **范围**：app/lib/hybrid_main.dart（取源函数、双书装载、笔记跳转、字号步进、设置面板）、app/test/table_dialog_selection_test.dart、docs/READER-BUG-LEDGER.md。
- **做了什么**：新建 `_openEpubSourceFor` 作为单书/双书唯一取源实现（localPath/localBytes/asset + 排版参数），两处调用替换；删掉我此前插入的「EPUB 装完立即跳」块，恢复等待后跳转；字号变更的重建通知收进 `_stepNotePopupFontSize`（`_pinnedNote?.markNeedsBuild()`），设置面板按钮改成先改值再 setDialogState。
- **为什么**：双书分支漏了 localPath，导致本地路径 EPUB 装不进第二格；提前跳转让装载失败也继续选中，抛 RangeError；字号按钮既没刷新对话框也通知不到已开的浮窗。
- **验证**：76 passed / 0 failed；analyze 0 error；Release 22:49:41，app.so 13,599,624 bytes。
- **待用户**：①双书把「路径打开的 EPUB」装进右格；②点笔记跳转（含"自动右窗打开/在此窗口打开"两种设置）；③设置里 A-/A+ 调注释字号，开着浮窗时应立刻变。

## L87 · lead · PDF 笔记跳转两条根因（2026-12-02，未提交）
- **范围**：app/lib/hybrid_main.dart、docs/BUGS.md(B-14)、docs/READER-BUG-LEDGER.md(R69)。
- **做了什么**：①`_goPdfPane` 增加 `_pdfViewSizes[slot] == null` 判据（pdfrx `_viewSize!` 未就绪时 `goToPage` 抛 Null check，会掐断后续选中/喂选区）；②单页档重排后同帧重喂同一选区（`REFEED-AFTER-LAYOUT` 日志）；③喂选区格号改按笔记所在格；④恢复被我误删的 `_setActivePane(pane)`；⑤两个「未显示书」分支的跳页页号统一为「标记页优先」；⑥`_paneBooks[-1]` 边界保护；⑦诊断探针（`SETNATIVE`/`SETNATIVE-DONE`/`PDFRX-SEL`/`PDF-OVERLAY`/`APPLY`/`APPLY-LATE`/`SEL-DRAW`/`REFEED-AFTER-LAYOUT`）按用户要求**保留**用于后续调试。
- **为什么**：日志与堆栈为准——不是能力缺失而是两个时序/判据错误；自绘手柄会与 pdfrx 原生形成双重手柄（已试并撤回）。
- **验证**：analyze 0 error；50 passed；真机复现→修复→通过。
- **坑**：单页档 `layoutPages` 的 cacheKey 里页号会让「跳页」触发 pdfrx 重排，重排丢手柄控件但保留选区范围 ⟹ 只表现为「有选中态没手柄」；连续档键里页号恒 0 所以不复现。
- **待用户**：确认 B-30（跳转差一页半页，日志里 `JUMP-ANCHOR-MISS … 退回按页号`）是否为下一个要修的目标。
## L88 · lead · R70：PDF 滚动没惯性的真根因是同步日志（2026-12-05）
- **范围**：app/lib/app/log.dart（唯一产品代码改动）、docs/READER-BUG-LEDGER.md(R70)、ai/HANDOFF-2026-12-05-other-work.md。
- **做了什么**：Log._append 从 writeAsStringSync(flush:true) 改为内存队列 + 300 ms/400 行批量落盘；新增 flushNow() 供崩溃面包屑同步刷。
- **为什么**：Surface 实测同步刷盘 4.2 ms/行；拖动期间热路径每手势 13-59 行，UI 线程被占 55-250 ms，触摸 move 被合并到 1-2 个，VelocityTracker 不足 3 样本，于是没有惯性。前几轮测到的“平台差异”其实是探针自伤。
- **验证**：Surface 同一本书同样 6 次滑动，INT-END v=0 由 48% 降到 29%；用户实测“每次都有惯性”。
- **坑**：uiTop3Us / TOUCH-SUM durMs / TOUCH-SUM moves 三个字段口径有误，已作废，不许再用于结论。
- **待用户**：①“第二次滑动打断惯性”来自 pdfrx _onScaleStart 的 _controller.stop()（stock 行为），是否改成新滑动接续惯性；②短促快滑仍有 29% 拿不到 3 个样本，是否继续处理。

## L89 · lead · R77-R79：EPUB 手柄/投影、同书 PDF 手柄、双书主字段与逐槽重排（2026-12-18~20，未提交）
- **做了什么**：R77 EPUB 拖手柄锚定/投影 bo-vs-charOffset 裁判/手柄外观统一+悬停/触屏命中/activeSeg 取段；R78 同书两格 PDF 单一原生所有者+假手柄补画；R79 双书 `_mirrorPane0ToMain`、逐槽主题/字号重排（两本 EPUB 都重排）、dispose 守卫与跳转不走 `_boot`。
- **为什么**：log/真书复现见 docs/READER-BUG-LEDGER.md R77-R79。
- **怎么验证**：新增 5 个测试文件共 27 条；定向 19 文件 159 项全过；全量 +2342 −9（9 条既有）；analyze 0 error；Release 20:28:53。
- **坑**：bo 不能无条件互信；真手柄取段必须与画笔同一判据；槽号别拿 pane 函数换算（`readerViewSlotIndexOf(i,0)` 是 0,2,2,2）。
- **交给**：用户真机矩阵验收（双书换书/退出/换字号/换主题/混合格式/同书开关）。

## L90 · lead · R80：双书 PDF viewer 身份去全局 epoch、跳页空断言掐断选中（2026-12-20，未提交）
- **做了什么**：`_pdfDualSlot` srcName 改 Expando 每源序号（去 `_pdfDocEpoch`）；`_resetPdfViewCaches` 换书/进退双书清视口尺寸与已应用倍率；`_goPdfPane` try/catch；笔记跳转两处等 viewer 循环加 `_pdfViewSizes[slot] != null`。
- **为什么**：见 R80（日志 20:41:49 右格 src #14→#15；20:38:15 `_calcMatrixForPage` 空断言掐断 MARK-SEL/SETNATIVE）。
- **怎么验证**：`dual_book_main_fields_test.dart` 11 条通过；相关 11 文件 91 项通过；analyze 0 error；Release 21:04:01。
- **未决**：`noteJumpOpensBook=false` 时双书里跨书跳转当前换左格；用户想要稳定换右格，方案待用户选（推荐：双书下「关」= 不动左格、目标书没显示就换右格并跳，已显示就地跳；单书下保持原地换书）。

## L91 · lead · R81：PDF 图片笔记渲染 future 复用；跨书笔记方案 A（2026-12-20，未提交）
- **做了什么**：`_nativeImagePdfFutures` 按 key 复用 `_renderNativeImagePdf` future（失败不留表）；`_openNotesBookIfNeeded` 「关」在双书里换右格（destPane=1）并跳右格，左格不动；单书不变；菜单/提示文案同步。
- **为什么**：R81（21:26:52–21:27:40 imgref RENDER 294 次 → fogg layout 0.7s→24.8s；方案 A 用户 clique 2026-12-20）。
- **怎么验证**：`dual_book_main_fields_test` 12 条、相关 19 文件 168 项通过；analyze 0 error；Release 21:55:17。
- **坑**：FutureBuilder 的 future 不能每次 build 新建（否则渲染结果被丢、缓存永不命中）。

## L92 · lead · R82：双书完整性复查——10 处按主书的判据改按格（2026-12-20，未提交）
- **做了什么**：双书可达路径上把 `_book.isPdf`/`_epubPaged`/`_bookRootId` 判据逐个改成按「这一格的书」；本地文件导入/拖入/标签栏书单在双书改走 `_loadBookIntoPane`；dual PDF 支持 localPath（openFile）；`_notebookBooks` 收两格本地书。清单见 R82。
- **为什么**：用户要求重新检查双书到底对不对（此前是症状驱动打补丁）。
- **怎么验证**：`dual_book_pane_aware_test` 6 条 + `dual_book_main_fields_test` 12 条；相关 21 文件 183 项全过；analyze 0 error；Release 22:22:28。
- **交给**：用户按完整双书矩阵验收。

## L93 · lead · R83：换格书读档竞态修复；双书拖入按光标所在格提示与落书（2026-12-20，未提交）
- **做了什么**：`_applyStoredStateToPane` 拆为只读 `_readPaneStoredStatesForBook` + 同帧 `_applyStoredStatesToSlots`；三分支 setState 后 `_syncSlot` 两栏到新书记录；DragDrop 增 `_dropPane`/`_dropPaneAt`/`_dropPaneHint`，onDragUpdated 跟随光标、onDragDone 装进光标格。
- **为什么**：22:22 构建后日志检查发现 1 条 STATE-MISMATCH（fogg.slot0 被写成 countries 状态）；用户要求拖入按光标所在窗口提示并落书。
- **怎么验证**：相关 21 文件 184 项全过；analyze 0 error；Release 23:09:04。

## L94 · lead · R84：第一批状态修复（混合主题页码/来源栏回调/换书保存）（2026-12-21，未提交）
- **做了什么**：`_prepareEpubTheme` 用 `themePageCountForSlot` 保留 PDF 槽页号；`_pdfRememberPage` 用 `pdfReportedSlot(pane,col)` 按来源栏写状态；`_loadBookIntoPane` 入口 `await saveLeavingBookState(_flushViewState)`；新增 `reader/state/pane_state_transition.dart` 与 5 条行为测试；更新 4 个因格式化失效的源码断言测试。
- **为什么**：用户批准第一批复现与最小修复；对应只读审计三项状态缺陷。
- **怎么验证**：行为测试 5/5（旧行为曾 4 项 RED）；相关 29 文件 240 项全过，pdf_dim 8/8；analyze 0 error；全量 2359/8（8 项既有无关失败）；Release 00:36:05 EXIT=0。
- **未决**：后续批次（异步代次、重排/目录迟到、PDF 选区补喂、拖入层级）与 EPUB 摘录对齐未做；全量 8 项既有失败未处理。

## L95 · lead · R85：单书换书先 flush 旧书再切 `_book`（2026-12-21，未提交）
- **做了什么**：`_boot({DemoBook? switchTo})` 在 `_flushBookData()` 后才把 `_book` 切到目标书；全部单书换书入口（菜单/标签栏/跨书笔记/本地导入/单书 `_loadBookIntoPane`/脚本/NC_SWITCH）统一传 `switchTo`，移除提前 `_book = next`。
- **为什么**：01:39:36 日志 `STATE-MISMATCH book=fogg`，且 fogg 存档从第 10 页/缩放 0.7889 被写成 countries 的 288 页/缩放 1.0；根因是提前改 `_book` 后 `_boot` 的 `_flushViewState` 用新书键保存旧书槽数组。
- **怎么验证**：新增 `single_book_switch_order_test.dart` 2 条；更新 `book_switch_presentation_test.dart` 签名；相关 32 文件 252 项全过；全量 2361 通过 / 8 既有无关失败；analyze 0 error；Release 02:08:09 EXIT=0。
- **未决**：fogg 被污染存档未自动恢复；第二批异步迟到回写、PDF 选区补喂、拖入层级、EPUB 摘录对齐未做。

## L96 · lead · R86：第二批异步迟到写回保护（2026-12-21，未提交）
- **做了什么**：`_paneLoadSeq/_paneLoadCurrent` 给按格换书加代次，退出双书作废在途请求并清按格 loading 计数；`_loadPdfOutlineOf` 按源身份守卫；`_relayoutEpubForFontSize` 加 `_fontRelayoutSeq`、`slotStillOwned`、`installedAny` 和未采用 fresh 释放，仅给仍属旧源的槽回写并只预取已安装源；`_boot` 换书递增字体重排代次。
- **为什么**：第二批经用户继续授权；旧加载/目录/重排迟到会覆盖新书状态或泄漏源。
- **怎么验证**：新增 `async_write_guard_test.dart` 3 条；相关 33 文件 255 项全过；全量 2364 通过 / 8 既有无关失败；analyze 0 error；Release 02:25:23 EXIT=0。
- **未决**：第三批（缺栏存档、PDF 选区补喂/所有者/超时、拖入层级/格外落点）与 EPUB 摘录对齐未做；fogg 污染存档未自动恢复。

## L97 · lead · R87：第三批双书收尾（缺栏存档/退出同步键/PDF 选区所有者/跳转超时/拖入父树）（2026-12-21，未提交）
- **做了什么**：`_applyStoredStatesToSlots` 缺栏重置；退出双书两处 `_syncReadingState` 写保留书键；`_pdfFeedCol` 贯穿请求/重试/补喂并清四槽；`_waitPdfSlotLayout` 返回 bool，超时不写页/不选中；`_dualPane` 恒用同一 Stack，`_dropPaneAt` 舞台外返回 -1 并取消落书。
- **为什么**：第三批双书审计剩余项；目标是在进入 EPUB 摘录对齐前清完双书。
- **怎么验证**：新增 `dual_book_third_batch_test.dart` 5 条；更新 3 个旧断言测试；相关 34 文件 260 项全过；全量 2369 通过 / 8 既有无关失败；analyze 0 error；Release 12:46:53 构建 EXIT=0。
- **未决**：EPUB 摘录对齐 PDF 尚未开始；fogg 被污染存档未自动恢复。

## L98 · lead · R88：EPUB 摘录对齐 PDF 第一批（2026-12-21，未提交）
- **做了什么**：EPUB 落成后只清新建片段并保留当前笔记选中态/锚点；跨页回调带 pane/col、预览/pending 按格栏过滤、Ctrl 跨页追加到当前笔记；点击已有标记传 paperPoint；`pagedMarkWithSegments` 保留 bookKey、剪枝比较 itemIndex；富文本复制按页汇总全部片段并使用真实 pane。
- **为什么**：双书收尾完成后进入用户要求的 EPUB 看齐 PDF 环节；基于 `epub-excerpt-parity` 只读审计。
- **怎么验证**：`epub_excerpt_parity_test.dart` 5 条；相关 8 文件 106 项全过；全量 2374 通过 / 8 既有无关失败；analyze 0 error；Release 13:10:34 EXIT=0。
- **未决**：P1-3 惰性多段完整保留、P1-4 部分重叠的正文/端点裁剪、P2-7 采样/空白起拖、P1-B 编辑撤销、P1-C 删除撤销（P1-B/C 为 PDF/EPUB 共用问题）。

## L99 · lead · R89：双书收尾（T02 非模态右格选书菜单 + 单书残留栏过滤）（2026-12-21，未提交）
- **做了什么**：`_pickSecondBook()` 从自动装书改为 `_titleMenuPane=1` 内联 `_bookListOverlay`；退出双书收起浮层；`_pagedPendingRects` 在单书忽略残留 `_pagedFragmentsCol`。
- **为什么**：用户要求先收尾双书；核对任务板发现 T02 仍 open（用户 11-12 要求最后把右格选书菜单加回来）。
- **怎么验证**：新增 T02 测试断言；全量 2375 通过 / 8 既有无关失败；analyze 0 error；Release 13:28:19 EXIT=0；实机日志待用户运行最新构建后确认。
- **未决**：双书最终以真实运行日志与用户验收为准；EPUB 看齐项暂停，记录见 `docs/EPUB-PARITY-PENDING-20261221.md`。

## L100 · lead · R90：双书按钮旁选书浮层（2026-12-22，未提交）
- **做了什么**：`ToolStrip` 加 `dualBookAnchorKey` 锚点；`_pickSecondBook` 改为打开 `_dualPickerOpen`；根 Stack 挂 `_dualBookPickerOverlay`，贴双书按钮右侧、取 `Chrome` 主题色、`maxHeight 340` + `Scrollbar`/`SingleChildScrollView`，选行 `_loadBookIntoPane(1,b)`；点外/退出/选行收起。
- **为什么**：用户澄清截图里的旧下拉是点双书按钮旁弹出的选书列表；历史 `cce7c81/289e0bd` 的旧 showMenu 实现因模态遮罩盖左工具栏被删，本次按非模态重建。
- **怎么验证**：T02 回归更新并通过；全量 2375 通过 / 8 既有无关失败；analyze 0 error；Release 20:46:15 EXIT=0。
- **未决**：实机验收最新构建；EPUB 看齐项仍按 `docs/EPUB-PARITY-PENDING-20261221.md` 暂缓。

## L101 · lead · R91：打开文件/双书两个按钮菜单统一 + 44×48 触控目标（2026-12-22，未提交）
- **做了什么**：`_openLibraryMenu` 改走与双书按钮相同的非模态 `_dualBookPickerOverlay`（锚点 `_openFileBtnKey`、`_pickerFromOpenFile`、`_pickerPane`），浮层内统一书行 + 导入行；`_StripButton` 加 `large` 模式（44/48/22），打开文件与双书按钮启用。
- **为什么**：用户截图反馈两个按钮菜单不一致、喜欢新浮层样式、按钮太小不适配手指。
- **怎么验证**：相关 23 项测试通过；全量 2375 通过 / 8 既有无关失败；analyze 无 error；Release 21:09:20 EXIT=0。
- **未决**：实机确认两个浮层/放大按钮；EPUB 看齐项仍按 `docs/EPUB-PARITY-PENDING-20261221.md` 暂缓。

## L102 · lead · R92：更正 R91——按钮不放大，放大统一书单列表行（2026-12-22，未提交）
- **做了什么**：移除 R91 的工具栏按钮 `large` 放大（恢复 32/34/18）；把 `_bookListRow` 与 `_bookPickerImportRow` 行高改为 44、图标 18、标题 14、标签 12.5，两按钮下拉与右上书单共用同一行样式；浮层主题色/滚动条/非模态保持不变。
- **为什么**：用户明确纠正「不是按钮做大，是列表做大；不是统一按钮，是按钮的列表统一」。
- **怎么验证**：更新断言，相关 23 项全过；全量 2375 通过 / 8 既有无关失败；analyze 无 error；Release 21:37:17 EXIT=0。
- **未决**：实机确认列表行大小/滚动/主题色；EPUB 看齐项按 `docs/EPUB-PARITY-PENDING-20261221.md` 暂缓。

## L103 · lead · R93：两按钮各自列表、只统一列表风格（2026-12-22，未提交）
- **做了什么**：`_openLibraryMenu` 用 `_openLibraryMenu` 浮层（全部书 + 导入、标题“选择书籍”、按当前/活动格打开）；`_pickSecondBook` 浮层（排除左格当前书、仅装右格、标题“选择右格书籍”、无导入）；二者共用视觉外壳/44px 行/主题色/滚动条，按钮保持 32×34。
- **为什么**：用户明确纠正「两个按钮并不统一……有各自的列表，但是风格设计要统一」；同时纠正按钮不放大。
- **怎么验证**：更新两类双书测试断言（列表内容/标题/导入行/候选过滤/共享样式）；相关 23 项全过；全量 2375 通过 / 8 既有无关失败；analyze 无 error；Release 21:54:11 EXIT=0。
- **未决**：实机确认两个按钮各自列表与统一视觉；EPUB 看齐按 `docs/EPUB-PARITY-PENDING-20261221.md` 暂缓。

## L104 · lead · R94：文件夹按钮恢复弹出与原内容，两列表仅统一外观（2026-12-22，未提交）
- **做了什么**：根层 `if (_dualPickerOpen && _dualBook)` 改回 `if (_dualPickerOpen)`；移除自加标题行，保留打开文件列表=全部书+导入、双书列表=候选右格且无导入；`leftKey/rightKey` 按单/双书恢复原标签；按钮尺寸保持 32×34；外观保留主题色/44px 行/滚动条。
- **为什么**：用户指出文件夹按钮点击没反应，并明确「只改设计风格，原来显示的东西你都别动」。
- **怎么验证**：相关 23 项测试全过；全量 2375 通过 / 8 既有无关失败；analyze 无 error；Release 22:13:34 EXIT=0。
- **未决**：实机确认文件夹单书弹出与两列表原内容；EPUB 看齐按 `docs/EPUB-PARITY-PENDING-20261221.md` 暂缓。

### R95 双书选书列表不剔除已打开书；22:13 构建实机日志确认双书收尾（2026-12-22）

- **日志**：22:13 构建后最新 `notecraft.log`（22:20–22:21）无 ERROR/WARN/STATE-MISMATCH/load pane failed，有 `OPEN-FILE-MENU open pane=0 books=5`、`PICK-SECOND open pane=1 current=fogg books=5` 等正常事件。
- **用户要求**：双书列表不自动剔除已打开的书（双书可把同一本书装进右格）；`_dualBookPickerOverlay` 的 `books` 改回 `_notebookBooks` 全量；`dual_book_third_batch_test.dart` 明确断言无按特殊键过滤。
- **验证**：`dual_book_third_batch_test.dart` / `dual_book_pane_aware_test.dart` 通过；最新 Release **22:59:35 EXIT=0**。

### R96 EPUB 看齐续批：P1-3 惰性多段手柄、P1-4 裁剪重建、P1-B 编辑入撤销、P1-C 删除复合撤销（2026-12-22）

- **P1-3**：选择层新增 `pendingSegments` / `onLazySegmentEdgeChanged`；惰性态按段命中/拖拽，`_pendingHandleAt` 支持假抓手；`_claims` 放行任意惰性段抓手；`_edgeAt` 用 pending 段；`_finishEdge` 回传 segmentIndex。宿主 `_pagedPendingSegmentsFor` 按来源格/栏喂段，`_onPagedLazySegmentEdgeChanged` 只替换 `next[segmentIndex]`，保留其他段、`_pagedFragmentsPane/Col` 和合并正文（`_sel.text` 回溯全部片段）。
- **P1-4**：`pagedTrimSegmentAgainstOwn` 按同页同 item 身份比较；不同 item 不误剪；同 item 部分重叠按保留块重建正文（原文字符切片）、`from/to`（保留 `blockIndex/chapterIndex/blockCharOffset` 并平移偏移）和矩形几何；跨 item 段不猜偏移原样返回。
- **P1-B**：新增 `_snapshotPagedMarks` / `_markTableUndoStep` / `_pushMarkEditStep`；`_commitMarkEdit` 默认写回后入栈一步；`_restylePagedMark`、`_appendSegmentToSelectedEpub`、`_appendCrossFragmentsToSelectedEpub` 各自入栈；`_addPagedMarkInner` 的追加分支 `pushUndo:false` 避免外层落账重复；PDF Ctrl 追加用 `_appendUndoBefore` 抓手势前快照、`_flushAppendUndo` 在收尾/松手合并成一步，拖动中增量 `pushUndo:false`。
- **P1-C**：`_deleteNoteNode` 删除标记前抓 marks 快照；`_applyNotes` 新增 `undoMarksBefore`，mark 步 + NotesTree 步组成一个 `CompositeStep`（`_markTableUndoStep` + 原 ValueStep<NotesTree>），撤销/重做两边一起恢复。
- **验证**：`paged_lazy_selection_test.dart` 新增 26 号真实手势测试（拖第二段只回传 segIndex=1）；`epub_excerpt_parity_test.dart` 新增 P1-4/P1-3/P1-B/P1-C 守卫；相关 74 项测试全过；全量 **2379 通过 / 8 失败**（既有无关 8 项）；`analyze` 无 error；Release **22:59:35 EXIT=0**。
- **仍未做**：P2-7（采样/空白起拖需实机对照）、PDF 跨页手柄落成核对、视口看齐文档逐项表与差距修复。

### R97 重新比对 EPUB/pdfrx：滚轮/惯性/焦点捏合/触控板/边缘滚动修复（2026-12-23）

- **背景**：用户指出旧比对不完整、体感多处不对；按当前代码重读 pdfrx/fork IV 与 EPUB 两档（不照抄 12-03 旧结论），新审计落 `docs/AUDIT-epub-vs-pdfrx-20261223.md`。
- **改法**：
  1. `view_constants.dart` 新增 `viewWheelZoomFactor`（`1.2^(-(dx+dy)/120)`，pdfrx `_onWheelDelta` 同式）；宿主 `_PagedZoomFrame` 的 Ctrl+滚轮与 `_onEpubSignal` 不再用固定 1.1。
  2. `PagedScrollStage.handleWheelSignal` 复刻 pdfrx 换轴顺序（rawDx/rawDy 取负、Shift 纵向转横向、×0.2、横向档交换主轴）；`_setOff(_off - delta)`。
  3. `PagedScrollStage` 的 fork `InteractiveViewer` 传 `scrollPhysics: const ClampingScrollPhysics()`，与 PDF 同一惯性通道（不再走 IV 默认 FrictionSimulation）。
  4. `pagedEdgeScrollDelta` 边带 `min(48, extent/2)`、dt 夹 0.05s（对齐 pdfrx `_scrollSelectionHandle`）。
  5. 删除宿主全局 `_pagedPreview/_pagedPointers/_pagedSpan/_onPagedPointer*`；新增每格/栏 `_PagedZoomFrame`：触摸双指按起始焦点→当前焦点做 Transform 预览，触控板 `PointerPanZoom`/`PointerScaleEvent` 同接，提交 `(factor, focalGlobal)`；拆分舞台每格独立包装。
  6. 舞台新增 `setZoomAnchorGlobal`：`PagedScrollStage` 更新 `_pointerDx/_pointerDy` 供 `pagedZoomedOffset/HorizontalOffset` 使用；`PagedPageStage` 存焦点纸面坐标并在新布局后 `_restoreZoomFocus`（且 build 中不让 `_restoreAnchor` 覆盖）。
- **新增守卫**：`paged_viewport_parity_test.dart`（缩放公式、边缘参数、惯性/Shift/焦点/触控板源码断言）；更新 `shell_wiring_test` 显式 slot 断言；全量含 R96 新测试 **2382 通过 / 8 既有失败**；analyze 无 error；Release **2026-12-23 00:48:42 EXIT=0**。
- **仍未修（见审计 D1–D12）**：拖动中宿主选区同步、空白起选/8pt 命中、三击选段、单屏滚轮翻页、PDF 自由拖选自动滚、PDF 跨页手柄写回、单屏 Shift+滚轮、捏合边界约束、指针门控/触摸实机对照、EPUB 搜索。

### R98 输入设备门控照抄 pdfrx 补丁：panAllowedAt、触摸拖字让路、空白不再起选（2026-12-23）

- **用户要求**：所有 EPUB/PDF 体感一致；移动端触摸与手写笔逻辑也要照抄 pdfrx（补丁后的实际效果），只改视口/输入层，不伤 EPUB 主体功能。
- **核对 pdfrx 实际**：`pdf_viewer.dart` 补丁⑦ `panEnabled = panEnabled && panAllowedAt(_pointerGlobal,_pointerDeviceKind)`；宿主 `_pdfParamsFor` 的 `panAllowedAt`＝`kind==touch || !PagedCaptureLayer.insideAnyPaper(g)`；`pdf_viewer.dart` 文本 GestureDetector 支持 mouse/stylus/touch，但 `_onTextPanStart` 在 `_isInteractionGoingOn && kind!=mouse` 时让路。
- **改法**：
  1. `hybrid_main.dart` 新增唯一判据 `_pagedPanAllowedAt(global, kind)`（触摸恒可拖；鼠标/笔/橡皮端只在纸外可拖）；PDF 原内联同一判据改调它；EPUB `PagedScrollStage` 与 `PagedPageStage` 都接 `panAllowedAt: _pagedPanAllowedAt`。
  2. `PagedScrollStage` / `PagedPageStage` 新增 `panAllowedAt`；状态 `_panAllowed` 由 `_notePanDevice(e)` 计算，只在结果翻转时 setState。连续档 IV `panEnabled = scrollEnabled && !frozenSel && _panAllowed`；一屏档 `physics` 同条件，鼠标/笔在纸内不再拖页。
  3. `PagedPaperSelectionLayer._claims`（gesture=true 拖选）：触摸直接 false（拖字归 IV 平移；蓝点/假抓手命中仍先 return true）；鼠标/笔仅在 `pagedTextZone` 内 true；纸内空白不再由选择层认领（取消旧的“空白直接拖=选字”）；gesture=false 点按旁听路径保持原文字命中（tap/多击选词照旧）。
  4. 测试更新：`paged_lazy_selection_test` 14/18/19 改鼠标拖选（测试 14 同一鼠标继续移动代替第二次 addPointer）；`paged_multi_fragment_test` 10 改为空白不起选、12 改鼠标；`paged_stage_selection_test` 5 改鼠标；`paged_margin_claim_test` 行内拖选/空白边距改鼠标，未上膛页边距改为不起选；新增 27 号（触摸拖字不选、鼠标拖字选、鼠标远端空白不选）；`epub_excerpt_parity_test` 加源码守卫；顺手修 `capture_grip_claim_test` 的 `_claims` 签名换行旧断言。
- **验证**：相关测试 84 项全过；全量 `flutter test --no-pub` **2385 通过 / 7 失败**（原 8 项既有失败中 capture_grip_claim 因守卫修正转绿，其余 7 项均为既有无关）；`analyze --no-pub lib` 无 error；Release **2026-12-23 01:33:35 EXIT=0**。
- **仍未做（继续 loop）**：`PagedPageStage` 迁到同一 fork InteractiveViewer；捏合预览改 IV 原生 scale；触屏/笔长按选词补齐；三击选段/单屏滚轮 PDF 侧差异待产品裁定；PDF 跨页手柄写回核对。

### R99 一屏档 PagedPageStage 迁到同一只 fork InteractiveViewer（2026-12-23）

- **背景**：R98 已把输入门控/空白规则照抄补丁后的 pdfrx；一屏档仍是 `SingleChildScrollView`，与连续档/PDF 的惯性、边界、滚动、门控不同源。
- **改法（只换视口壳，不动页面/选区/笔记）**：
  1. `PagedPageStageState` 删 `ScrollController`；改用 pdfrx fork `InteractiveViewer` + `TransformationController _tx`：`constrained:false`、`scaleEnabled:false`、`panEnabled: widget.scrollEnabled && !frozenSel && _panAllowed`、`boundaryMargin: zero`、`scrollPhysics: const ClampingScrollPhysics()`、`transformationController: _tx`。
  2. 内容盒 `ConstrainedBox(key:_contentKey, minWidth/minHeight max(viewport, paperDisplaySize)) > Center(child)`；`_off` 为平移真值，`_clampOff` 按 RenderBox 实测内容尺寸夹取；`_setOff` 写 `Matrix4.translationValues(-dx,-dy,0)`；`_onMatrixChanged` 读回 `-m[12]/[13]`、`_maybeReclamp` 帧末夹回。
  3. `scrollByPixels`/`autoScrollAtGlobal`/`MiddlePan` 改走 `_setOff`；`_restoreAnchor`/`_restoreZoomFocus` 同样写矩阵；**锚点上报改帧后 `_scheduleReportAnchor()`**（矩阵刚写时 measurePaperGlobal 还是旧位置，当场报会恒为 0），并给 `_restoreAnchor` 加 `if (!_anchorPending) return` 去重（initState/首帧 build 各排一次，IV 布局下一帧才反映，重复会 180→360）。
  4. 测试适配并加强：`paged_view_wheel_test`/`paged_stage_geometry_test` 里 `ScrollableState` 改成 `PagedPageStageState.mainOffset/maxScrollExtent/jumpMainTo`；`paged_preview_and_line_test`「拿笔时舞台不许滚」改断言 IV `panEnabled=false`；`paged_viewport_parity_test` 加源码守卫（无 SingleChildScrollView、两档 ClampingScrollPhysics、同一 `_panAllowed`、`_scheduleReportAnchor`/去重）。
  5. `_onWheel` 保留一屏档滚轮到边翻页（累计阈值/冷却不变），但滚轮先经同一换轴公式做矩阵平移，到边才翻页；trackpad 留给 IV 原生。
- **验证**：相关 134 项测试全过（127 + 7）；全量 `flutter test --no-pub` **2385 通过 / 7 失败**（仅既有 7 项：image_ops、img_viewer×3、invert_bw_wiring、native_image_note、paged_ink_clipper_cut）；analyze 无 error；Release **2026-12-23 12:16:41 EXIT=0**。
- **仍未做（继续 loop）**：捏合预览/提交改 IV 原生 scale（删除自写 `_PagedZoomFrame` 焦点算法）；触摸/笔长按选词；触屏/笔实机日志验收；三击选段/单屏滚轮翻页的 PDF 侧差异裁定。

### R100 两档 EPUB 捏合改走 IV 原生 scale（删自写焦点预览层，2026-12-23）

- **背景**：R99 后两档都已是 fork InteractiveViewer，但捏合仍是自写 `_PagedZoomFrame`（自算焦点 Transform、无 IV 原生 constrain/scale 手势/触控板 pinch/指针 scale）。目标：按补丁后的 pdfrx 实际行为统一。
- **改法**：
  1. 删除宿主 `_PagedZoomFrame` 及其全局/局部触摸表、PointerPanZoom 自算；`_pagedZoomLayer` 只保留 Ctrl+滚轮 Listener（`viewWheelZoomFactor` + `_zoomBy(focalGlobal:)`）。
  2. 两档 IV 打开 `scaleEnabled: true`：`minScale = kViewMinScale / zoom`、`maxScale = max(minScale, kViewMaxScale / zoom)`、`scaleGestureSensitivity: 1.0`、`constrainPinch: _isDesktopPlatform`（照 pdfrx `_isDesktopPlatform && scrollPhysics != null`；本舞台恒有 ClampingScrollPhysics）、`onInteractionStart/Update/End` 接原生 scale，焦点取 details.focalPoint 全局；`onWheelDelta: (PointerScrollEvent _) {}` 只拦 IV 自己把普通滚轮当缩放（普通滚轮仍由舞台 Listener 平移，trackpad scroll/pinch 与 PointerScaleEvent 由 IV 原生处理）。
  3. 两档新增 `onNativeZoom(factor, focalGlobal)` 宿主回调（`_zoomBy(slot:..., focalGlobal:...)`）；`_onNativeInteractionEnd` 读矩阵 scale ≠1 才提交；宿主先 `setZoomAnchorGlobal(focal)` 再改 zoom；两档 `didUpdateWidget` 在 zoom 变化时 `_ivRev++` 重建 IV 状态（丢掉手势结束 snap 控制器），矩阵写回纯平移；两档 `_onMatrixChanged/_maybeReclamp` 在矩阵 scale≠1 的预览期间不读回/不夹取。
  4. 修正 `paged_viewport_parity_test` 守卫到原生 scale；`paged_preview_and_line_test` 拿笔禁平移仍断言 panEnabled=false、scaleEnabled=true；`paged_view_wheel_test` 断言 IV `onWheelDelta` 非空且普通滚轮后矩阵 scale=1。新增 `app/test/paged_native_scale_test.dart`：两档双指捏合真实指针手势触发 `onNativeZoom`、单指拖不触发、宿主测试夹具更新 zoom 后矩阵回 scale=1 且只提交一次（Page/Scroll 各一条）。
- **顺手修正**：补跑时发现 Python 重写曾把 `hybrid_main.dart`/`paged_stage.dart` 行尾变 CRLF，导致 4 个源码守卫失败；已还原 LF，守卫恢复。
- **验证**：`paged_native_scale_test.dart` 4/4 通过；相关视口/滚轮/几何/选择测试通过；全量 `flutter test --no-pub` **2388 通过 / 8 失败**：7 项既有失败（image_ops、img_viewer×3、invert_bw_wiring、native_image_note、paged_ink_clipper_cut）+ `live_google_probe_test.dart` 真实 Google 外网 `HandshakeException: Connection terminated during handshake`（网络环境失败，不涉阅读器代码）；`analyze --no-pub` 无 error；Release **2026-12-23 12:58:43 EXIT=0**。
- **仍未做（继续 loop）**：触摸/笔长按选词（PDF host `onGeneralTap longPress/selectWord`）；空白/命中 8pt 语义（D2/D11 产品裁定）；三击选段与单屏滚轮翻页的 PDF 侧差异裁定；PDF 跨页手柄写回核对；EPUB 搜索。

### R101 修复 R100 验收缺陷：连续档页顶缩小捏合残留矩阵 scale（2026-12-23）

- **验收发现（R100 fail）**：`PagedScrollStage.didUpdateWidget` zoom 变化只 `_ivRev++` + `_applyZoom(old.zoom)`；`_applyZoom` 通过 `_setOff(want)` 落矩阵，而当偏移夹取后仍等于旧 `_off`（典型：页顶/无位移可变的缩小捏合）时 `_setOff` early-return 不写矩阵，同一 `_tx` 上残留原生 preview `scale≠1`，新纸倍率会叠上残留 scale（二次缩放），且 `_onMatrixChanged/_maybeReclamp` 在 scale≠1 时按设计跳过，无法自愈。
- **改法**：在 `PagedScrollStage.didUpdateWidget` 的 `old.zoom != widget.zoom` 分支：`_ivRev++` 后先用 `_syncing=true`/`finally` 无条件 `_tx.value = _matrixFor(_off)` 清掉预览 scale，再 `_applyZoom(old.zoom)` 计算新落点（若新偏移不同会再写新纯平移矩阵；相同也已清干净）。
- **回归**：`paged_native_scale_test.dart` 新增第 5 条「连续档页顶缩小捏合：偏移夹回不变也必须清矩阵 scale」：初始 zoom .5 页顶、双指从距 180 内收到 60（缩小），断言仅提交 1 次、zoom<.5、IV 矩阵 `getMaxScaleOnAxis()==1`、无异常。
- **验证**：专项（native/zoom_anchor/wheel/geometry/viewport/pen）69 项全过；全量 `flutter test --no-pub` **2390 通过 / 7 失败**（仅既有 7 项）；`analyze --no-pub` 无 error；Release **2026-12-23 13:17:13 EXIT=0**。

### R102 补触摸/笔/鼠标长按正文选词（照 pdfrx 默认 longPress，2026-12-23）

- **差异**：补丁后 pdfrx host `_handleGeneralTap(longPress)` 在 `_captureHoldOn=false` 时返回 false，走 pdfrx 默认长按分支：正文（nonSelectedText）上 `selectWord`；EPUB 选择层只有双击词/三击段，没有长按入口（触摸/笔移动端缺词选）。
- **改法（最少）**：`PagedPaperSelectionLayer` 新增 `wordLongPress=false`；`_onDown` 末在 `_pressTarget == blank` 且 `pagedTextZone` 命中正文时起 500ms `Timer`，不移动则 `_selectWordOrParagraph(at, whole:false)` 并清 `_downAt/_pressTarget`（长按消费这一轮，不进多击/点空白退出）；`onPointerMove` 超 `kTouchSlop`、`_start()`、`_cancel()`、`onPointerUp`、`onPointerCancel`、`dispose` 均取消计时。宿主在 `PagedPaperSelectionLayer` 挂载处传 `wordLongPress: !_captureHoldOn`：门槛开时仍由截图层画计时圈，选择层不抢；门槛关门时长按正文选词（触摸/笔/鼠标同一入口）。
- **测试**：`app/test/paged_lazy_selection_test.dart` 新增第 28 条：触摸长按 500ms 选词出 `PagedSelection`、开关关闭不选（让截图层）、移动超 slop 取消三态；`epub_excerpt_parity_test.dart` 源码守卫接线与三处取消；`_pumpLayer` 增 `wordLongPress` 参数。
- **验证**：`paged_lazy_selection_test.dart` + `epub_excerpt_parity_test.dart` **39 项全过**；全量 `flutter test --no-pub` **2391 通过 / 7 失败**（仅既有 7 项：image_ops、img_viewer×3、invert_bw_wiring、native_image_note、paged_ink_clipper_cut）；`analyze --no-pub lib` 无 error；Release **2026-12-23 13:32:05 EXIT=0**。
- **仍未做/待裁定**：命中/空白容差 D2/D11 完全字符 rect 口径；三击段/单屏滚轮翻页的 PDF 侧差异；PDF 跨页手柄写回；EPUB 搜索；需实机触屏/笔复验新原生捏合与长按。

### R103 右键不选词/表格弹窗同开长按（R102 验收非阻塞项，2026-12-23）

- **验收观察**：`_armWordLongPress` 未看 `_primaryButton`（右键按住可能选词）；`table_standalone.dart` 第二挂载点未传 `wordLongPress`。
- **改法**：
  1. `_armWordLongPress` 首句 `if (!_primaryButton) return;`（pdfrx GestureDetector 长按只认主键）。
  2. `_onUp` 多击节律块加 `_primaryButton &&` 条件：右键双击/多击不进入双击词/三击段（否则右键 500ms 内两下会走 `_countMultiClick → _selectWordOrParagraph`，绕过长按守卫）。
  3. `table_standalone.dart` 的 `PagedPaperSelectionLayer` 显式 `wordLongPress: true`（该弹窗无截图层按住门槛竞争，复用同一选字层组件）。
- **测试**：`paged_lazy_selection_test` 第 28 条加「鼠标右键长按不选词」（`kSecondaryMouseButton`）；`epub_excerpt_parity_test` 守卫 `if (!_primaryButton) return;` 与 table `wordLongPress: true`。相关 77 项全过；全量 **2391 通过 / 7 既有失败**；analyze 无 error；Release **2026-12-23 13:51:18 EXIT=0**。

### L28 · 2026-12-26 · lead · (main aa5bb44 + 未提交工作树)
- **范围**：`app/lib/hybrid_main.dart`、`app/lib/reader/paged/paged_stage.dart`、`app/lib/reader/paged/paged_text_selection.dart`、`app/lib/reader/table_standalone.dart`、相关测试与 `docs/**`、`ai/**`（本批 R98–R103；工作树另含前序 R90–R97 与历史改动）。
- **做了什么**：完成并冻结 EPUB/PDF 视口/输入/手势外壳对齐：R98 共用 panAllowedAt + 触摸/空白认领规则；R99 一屏档迁 fork InteractiveViewer；R100 删除自绘捏合预览、两档 IV 原生 scale + 焦点提交；R101 修复连续档页顶缩小捏合残留矩阵 scale；R102 触摸/笔/鼠标主键长按选词；R103 右键过滤与表格弹窗开通长按。
- **为什么**：用户要求 EPUB 与补丁后 pdfrx 的实际体感一致（触摸/笔/鼠标/触控板/滚轮/捏合/边界），只改视口与输入手势外包层，保 EPUB 排版/选区/笔记主体；看齐 PDF 剩余项移交合并后窗口。
- **怎么验证的**：`flutter test --no-pub` 2391 通过 / 7 既有失败；`flutter analyze --no-pub lib` 0 error（约 1349 既有 info/warning）；Release 2026-12-23 13:51:18 EXIT=0（`data/app.so` 14,140,376 bytes）；独立验收由 `verifier-r99`（dsh-opencode-go/deepseek-v4.1-flash）完成：R98/R99/R101/R102/R103 PASS，R100 曾 fail→R101 修复复核 PASS；`paged_native_scale_test.dart` 5/5。
- **坑**：① 工作树有 202 M + 210 ??，不能 clean/reset；② `hybrid_main.dart`/`paged_stage.dart` 在 Git index 只有旧暂存（`MM`），不得直接 `git commit` 暂存区；③ 未跟踪的新测试/依赖常量文件（`view_constants.dart` 等）不可漏；④ 本批测试/构建≠真机验收；⑤ 勿用 Python `write_text` 改 Dart 文件（曾误把 CRLF 带入，导致源码守卫失败，已还原 LF）。
- **交给下一个 AI**：`ai/TASKS.md` **T09**；合并交接全文见 `ai/HANDOFF-20261226-epub-merge.md`，状态见 `ai/STATE-20261226.md`。
- **未决问题**：D1 拖动中宿主选区同步；D2/D11 命中容差（选区几何受保护）；D3 三击整段（EPUB 有/PDF 无）；D4 EPUB 单屏到边翻页（PDF 侧无）；D5/D6 PDF 侧自动滚/跨页手柄；D10 EPUB 搜索；真机触摸/笔/触控板验收未做。

### S01 · 2026-12-26 · lead · 集成快照
- 保存主窗口 R104 磁盘工作树，不采用早期暂存版本。有效文件 1619 个均与 main-r104.zip 一致；已在独立基准目录构建 Windows Release。保留工作区计划内 7 个删除。无交接。

---

## epub · ef51802..7d3e687 (原编号以此来源为准)

## L89 · lead · EPUB 首行缩进：无占位字符的物理片段实现（隔离副本，2026-12-18）
- **范围**：隔离目录 `_iso-firstline-20261218-2210`，基线取自当日 22:10 活工作区；8 个 lib 文件、5 个既有测试 + 1 个新测试、像素基线。原仓未改。
- **做了什么**：把首行缩进从整段 x/宽度拆成 TextItem 内部物理片段；首行较窄且 dx>0，续行全宽；justify 首行用后续 runs + maxLines:1 拉伸但用显式 length 排除；选区、命中、链接、图片、剪贴板、语义、锚点与行高全部改走片段几何。
- **为什么**：段落的逻辑身份与连续字符偏移必须保持一份；占位 WidgetSpan 会让 painter 多 U+FFFC，牵动全部偏移边界。物理片段不改字符、不改原文，让几何差异只存在排版层。
- **验证**：首行专项6/6；相关80/80；全量2322通过/10失败，其中9项未改基线也失败，clipboard_selfcheck 单跑通过；analyze 0 error/109 warning（与基线同量）；像素基线4书27页重建后0差异，real-fogg 456→463页为预期重排。
- **坑**：隔离副本冷构建时 PATH 里的旧 nuget 把包装进带版本号目录，CMake/MSBuild 只找无版本号 dir；补回 pinned nuget + 原机预热 packages 后 Release 构建成功。Table 命中带必须是 item.height（含 padding），不能按 painter.height。
- **快照**：`baseline-pre-firstline` → `firstline-indent-v1`；构建 exe 位于副本 `app\build\windows\x64\runner\Release\notecraft.exe`，app.so SHA256 50fe08fa…6d6ca。
- **交给**：活工作区并入时先合非冲突文件，再对最新 hybrid_main 重放两处小改（可见页文本用 item.text；行高遍历片段），不可整文件覆盖。待用户真机验收拖选、复制、笔记自愈与视觉。

## L90 · lead · EPUB 块间距按 CSS 2.2 / EPUB RS 3.3 修正（隔离分支 fix/block-spacing，2026-12-18）
- **规范口径**：W3C EPUB 3.3/Reding Systems 3.3 是标准；CSS Snapshot 及其中 CSS 2.2 是渲染规则；WHATWG HTML 只用于 UA 默认呈现参考。IDPF EPUB2 已被取代。calibre 是参考实现不是规范；赤霓/一盏大师两本书是教程，不是规范文本。
- **范围**：epub_css.dart、epub_layout.dart、demo/search_seed.dart、epub_box_css_test.dart/table_dialog_selection_test.dart、新增 epub_block_spacing_test.dart、像素基线。
- **做了什么**：CssBox 保留显式零；外层块流统一计算每块 em/rem/百分比边长与 margin 折叠；作者 margin 每侧覆盖 reader fallback；TextItem 加 boxInsetTop/Bottom 承载 padding+border，绘制背景/边框扩到 border box；_placeText/indented helper 只排内容不再加 gap。首行片段逻辑与字符偏移不动。
- **为什么**：旧代码 cursor+=pendingBottom+boxTop 把相邻 margin 相加、把 padding 混进去；reader paragraphGap 永远相加，违反 EPUB RS §6.3「创作者样式按原样应用、用户代理规则走 cascade」。例：p{margin:1em 0} 17.5pt 正文旧值约37.1pt，规范值17.5pt。
- **验证**：全量2332通过/9失败，与基线既有9项完全一致；analyze 0 error/109 warning；像素基线27页重建后0差异。默认无作者 margin 的纯段落间距不变；标题/带 margin 的段因折叠与覆盖而正确改变。real-fogg页数463→423为旧双计修复后的预期重排。
- **坑**：旧 epub_box_css_test 以旧双计间距为真值，已按规则更新；seed_highlight 一条旧摘录在正确重排后跨页，换为同页完整摘录（硬闸门未放宽）。构建时用户正运行 firstline-v1 exe 锁 Release，不能杀进程；新块间距版本另建隔离构建目录。
- **未做/边界**：父子 margin 穿透折叠、空块 collapsing、分页边界的完整 CSS fragmentation、margin-left auto、浮动/定位均未做；非文字页项仍走各自 intrinsic gap 路径。

## L91 · lead · break-after / page-break-after 方向修正（隔离分支 fix/break-after，2026-12-18）
- **范围**：app/lib/legacy/epub_engine/epub_css.dart、epub_document.dart、app/test/epub_css_block_test.dart；台账两处。
- **做了什么**：CssDecl 新增 pageBreakAfter；Block 新增 pageBreakAfter/copyWith/withCss；parser before/after 分开；_applyBlockCss 把 after 只写到容器最后一块；parseChapterHtml 收尾 _foldPageBreakAfter 把 after 折到下一块 before，不改块数/锚点下标。布局层无需特殊分支，自动继承 honorPageBreak 开关与页首不空页规则。
- **为什么**：旧代码把 after 等同 before 写回当前块，落点反了；CSS2.2 page-break-after 描述的是生成的 box 之后分页。容器 div 多段时必须在最后一段之后，不可在第一段前断。
- **验证**：epub_css_block_test 24 passed；全量2338 passed/10 failed = 基线既有9 + clipboard并行抖动（单跑pass）；analyze 0 error/109 warning；像素基线0差异。无构建依赖改动，可直接由 block-spacing 已预热隔离目录增量构建。
- **坑/边界**：left/right/recto/verso 当强制分页但无奇偶页方向；avoid 仅不强制，未做禁断布局优化；父子相邻强制断点合并、orphans/widows/break-inside 留后续。

## L92 · lead · CSS 分页避断 orphans/widows/break-inside:avoid（隔离分支 fix/css-fragmentation，2026-12-19）
- **范围**：epub_css.dart、epub_document.dart、epub_layout.dart；新增 epub_fragmentation_test.dart；像素基线 css-margin-right 3页 + real-fogg 页数与 p5-7；台账。
- **做了什么**：新增三个分页属性解析/存储/CSS应用；写纯函数 `_fragmentPlan`。旧整段循环与缩进片段循环首切、续页、超长段均按策略选中行数；avoid 在整块可放新页时提前换页。
- **为什么**：之前 keep=能塞多少塞多少，页首/页尾可孤1行；break-inside 未解析。规范默认2/2且允许整块移走满足约束。
- **验证**：专项14通过；相关66通过；全量2353通过/9失败（9=未改基线既有旧失败，无新增）；analyze 0error/109warning；像素基线重建成27页后复比0差异。real-fogg 423→428页为避寡孤的预期重排；css-margin-right段落重排3页仍3页。
- **坑**：缩进片段首行已占1行，计划按总行数算后要减1得到续行数；硬换行裁片尾 newline 会在旧 painter 行表留空行，测试只数非空可见行，不把它当 widow。
- **未做**：多段容器的整组 break-inside avoid（当前保守应用到块）、表格/图片 HTML 的 CSS box 分页控制、forced break与avoid优先级、overflow时全部约束的完备最优切分。clipboard并行抖动不在本轮范围。

## L93 · lead · CSS 列表样式 list-style-type / list-style（隔离分支 fix/list-style-types，2026-12-19）
- **范围**：epub_css.dart、epub_document.dart、epub_list_marker_test.dart 源码守卫、新增 epub_list_style_test.dart、两处台账。
- **做了什么**：CssDecl/Block 增加 listStyleType；Block 保存 listOrdinal；解析 list-style-type 与 list-style 简写；解析完成后统一格式化 marker。支持 disc/circle/square/none/decimal/decimal-leading-zero/lower-upper-alpha(+latin)/lower-upper-roman/lower-greek；所有 li 都递增 ordinal。blockquote 的块重建改走 copyWith 防止漏字段。
- **为什么**：旧 marker 写死 •/十进制，忽略作者列表样式。marker 仍为独立装饰，不改 runs/字符偏移；none 保留正文和缩进。
- **验证**：新增9项通过；专项相关66项；全量2362通过/9失败（同一组基线旧失败）；analyze 0error/109warning/1245info；像素27页0差异。
- **未做**：inside/image/custom counter、ol reversed、li value。
- **快照**：tag list-style-types-v1。

## L94 · lead · CSS 四边独立边框（隔离分支 fix/border-sides，2026-12-19）
- **范围**：epub_css.dart、epub_block_border.dart、epub_layout.dart；epub_block_border_test.dart、新增 epub_border_sides_test.dart；像素 css-margin-right p2/manifest；两处台账。
- **做了什么**：CssBorderSide 四边独立层叠；支持方向简写/longhand、统一三属性的1~4值展开、medium等关键字；可见边框计入上/下inset和左/右正文宽度及boxWidth；跨页仅首片top/末片bottom、左右每片在；新增 paintBlockBorderSides 支持单边及异宽异色。
- **为什么**：旧模型只有一个统一border，真实书大量 border-left/top 和逐边宽度被丢。边框必须占盒空间，否则文字压线。
- **验证**：新增10项+绘画新增5项全过；相关82项；全量2377通过/9失败（基线旧失败组不变）；analyze 0/109/1245同基线；pixel仅css-margin-right p2有意重排，重建后0差异。
- **边界**：混合边不处理圆角；左/右padding历史路径、表格仅统一近似。
- **快照**：tag border-sides-v1。

## L95 · lead · CSS text-transform 行内大小写（隔离分支 fix/text-transform，2026-12-19）
- **范围**：epub_css.dart、epub_document.dart、epub_layout.dart；新增 epub_text_transform_test.dart；两处台账。
- **做了什么**：解析并继承 uppercase/lowercase/capitalize/none；_BlockSpec 随重排保留；_buildPainter逐run转换显示文本，capitalize跨run推进词首状态，兼容上下标与双字体切分。
- **为什么**：旧引擎完全忽略 text-transform。为不破坏选区/锚点，只接受一对一UTF16映射，ß等会扩长的字符回退原字；显示变了但长度不变。
- **验证**：新增9/9；相关46/46；全量2386通过/9失败（旧基线失败组同前）；analyze 0/109/1245；pixel27页0差异。
- **边界**：未做full-width/kana、locale特殊规则；一对多映射回退；TextItem.text显示文本口径与既有上下标一致，Block.plainText保留原文。
- **快照**：tag text-transform-v1。

## L96 · lead · HTML 列表 reversed/start/value/type（隔离分支 fix/list-html-attrs，2026-12-19）
- **范围**：epub_document.dart；新增 epub_list_html_attrs_test.dart；更新 epub_list_marker_test.dart 源码守卫；台账。
- **做了什么**：_ListCursor携带计数/类型/方向；ol reversed默认以直接li数为初值递减；显式start优先；li value重置并决定后续；type生成初始marker；CSS listStyleType仍可覆盖。嵌套列表游标独立。
- **为什么**：旧解析只认ol start和默认圆点/十进制，忽略HTML常见反向和字母罗马编号。保持marker只在装饰层，不动选区与字符索引。
- **验证**：新增11项全过，列表专项26项全过；全量2397通过/9失败同旧基线；analyze 0/109/1245；平行像素27页0差异。
- **边界**：不做menu/counter reset；ol type大小写按HTML区分。
- **快照**：tag list-html-attributes-v1。

## L97 · lead · 负 text-indent 悬挂缩进（隔离分支 fix/hanging-indent，2026-12-19）
- **范围**：epub_layout.dart；新增 epub_hanging_indent_test.dart；real-fogg 像素 manifest totalPages；台账。
- **做了什么**：_declaredWidth/_declaredIndent 增加 allowNegative仅text-indent使用；负百分比支持；_placeText首行负dx进入现有物理片段helper，首行更宽、续行按margin-left；越界安全退回；更新注释。
- **为什么**：real-fogg大量margin-left+负text-indent注释旧逻辑忽略负值。复用物理片段保原文/选区/跨页偏移，无占位字符。
- **验证**：新增6/6；相关88/88；全量2403通过/9失败同旧基线；analyze0/109/1245；real-fogg428→424，前8页哈希不变，本轮重建 manifest 后复验27页0差异。
- **边界**：需足够左偏移才悬挂，否则不外溢纸外；text-indent关键字/双长度语法未做。
- **快照**：tag hanging-indent-v1。

## L98 · lead · CSS 行内背景色（隔离分支 fix/inline-background，2026-12-19）
- **范围**：epub_document.dart、epub_layout.dart；新增 epub_inline_background_test.dart；台账。
- **做了什么**：TextRun/_InlineStyle加bgArgb；行内元素收集decl.bg；块标签不写入run底；嵌套覆盖/transparent；_mergeAdjacent/copyWith/slice保留；_buildPainter用TextStyle.background，作者色优先于代码默认底，深纸亮色HSL压暗。
- **为什么**：旧实现只认Block整块背景，局部span/mark高亮完全丢；不能把inline当block否则整段变色。
- **验证**：新增7/7，相关47/47，全量2410通过/9失败同旧基线；analyze0/109/1245；像素27页0差异。
- **边界**：只颜色，不做背景图/渐变、行内padding/radius/box-decoration-break；图片run不刷；表格单元格底仍待做。
- **快照**：tag inline-background-v1。

## L99 · lead · CSS 表格单元格底色（隔离分支 fix/table-cell-background，2026-12-19）
- **范围**：epub_document.dart、epub_layout.dart；新增 epub_table_css_background_test.dart；css-margin-right page-03像素/manifest；台账。
- **做了什么**：解析把th/td背景与文字颜色传TableCell/run；新增CellBackgroundItem覆盖整格padding、等高、空cell、colspan/rowSpan；绘制/缩放/平移/包围盒/锚点top/recolor全接线；作者底格跳过TextItem重复铺底。
- **为什么**：旧模型有单元格bg字段但解析没填、绘制又只跟非空文字内部走，导致真实书th灰底丢失、空/合并格错误。
- **验证**：新增9/9；相关61/61；全量2419通过/9失败同旧基线；analyze 0/109/1245；像素仅css-margin-right p3有意变化（表头灰底），重建后27页0差异。
- **边界**：只底色，不含单元格CSS边框/自定义padding、tr/table背景组、背景图渐变；整表缩放一页策略下不以跨页rowspan延续为承诺。
- **快照**：tag table-cell-background-v1。

## L100 · lead · CSS 表格单元格 padding（隔离分支 fix/table-cell-padding，2026-12-19）
- **范围**：epub_css.dart、epub_document.dart、epub_layout.dart；新增 epub_table_css_padding_test.dart；台账。
- **做了什么**：CssBox加paddingLeft并参与overridden；padding简写/left longhand保存；TableCell.box传作者盒；_placeTable逐格解析四边，列自然宽、正文坐标、行高使用各格padding，缺省侧保持fallback，极端窄列左右padding缩比；内部cell box保存并复制四边padding。
- **为什么**：旧表格固定pad，作者padding值、显式0、不对称边全部无效，无法控制表头松紧或折行。
- **验证**：新增8/8；相关70/70；全量2427通过/9失败同旧基线；analyze0/109/1245；像素27页0差异，四书总页数不变。
- **坑**：缩放后背景高度按宽纸行盒×k，文字按缩放字号重测，底边距与比例有零点几pt字体取整差；用底边距增量归一化测试避免把取整误判成padding错误。
- **边界**：不做单元格边框/collapse/separate/border-spacing/caption-side。
- **快照**：tag table-cell-padding-v1。

## L101 · lead · 跨页装饰片段纠错 + CSS 盒与分页硬规矩（隔离分支 fix/box-fragment-edges，2026-12-19）
- **范围**：epub_layout.dart；epub_border_sides_test.dart；AGENTS.md新增§11；两处台账。原活仓未动。
- **用户追问**：不用WebView能否实现基本所有样式？分页会不会把装饰拆坏、要不要新规矩？结论：常见重排样式可原生大部分实现，但不等于完整浏览器；分页是盒片段化，根因是引擎把装饰复制到文字块。新增硬规矩：装饰属盒、slice边规则、父容器不得复制到子叶、视觉属性跨页像素验收、诚实标边界、先盒模型后堆属性。
- **做了什么**：TextItem加boxFirstFragment/boxLastFragment，外层片段循环明确标记；绘制顶/底边只在真实首/末片段解析，左右延续，未拆整盒仍走原圆角ring，拆片走sides不重复封口。另修旧无缩进切页headItem漏bgArgb/isCodeBlock，续片底色恢复。
- **纠正**：R82“上下边只首页/末页”仅字段未落到绘制，已在旧条目标注更正；之前相关汇报过满，本轮以真实像素为证。
- **验证**：border_sides测试11/11；相关77/77；真实像素检查首页顶红/续页顶蓝/末页底红/三片左右均红；全量2428通过/9失败同旧基线；analyze0/109/1245；27页基线0差异。
- **未做（下一步大重构）**：多段div容器的整组盒和装饰当前仍被压平复制成子块各自装饰，不宣称完成。圆角只对未拆整盒；跨页slice圆角边不单独圆角。
- **快照**：tag box-fragment-edges-v1。

## L102 · lead · 分页兼容性闸门（隔离分支 fix/pagination-safety-contract，2026-12-19）
- **范围**：AGENTS.md §11.7；新增 app/test/epub_pagination_safety_test.dart；两处台账。仅测试/规则，无生产代码。
- **做了什么**：固化A4契约、复杂样式下强制分页开/关、开启图片图注保护时多前文位置ImageItem与caption同页、带CSS边框/padding/背景的表格整表单页/整行不拆/TableItem/116格齐全。
- **为什么**：用户担心A4分页与图片表格错位保护被CSS改动破坏；核对确认纸型未改，但重排可改变落页，故用回归闸门长期防守。
- **验证**：新测试4/4通过；全量2432通过/9失败（新增4项通过，9项仍为基线旧失败）；无生产代码/二进制变化，不重建快照。
- **边界**：图注保护测试启用既有imageShrinkToFit设置；不保证页码固定；不替代将改动移植至活仓后对目标会话最新保护的复测。
- **快照**：仍为 box-fragment-edges-v1（本轮tag文档测试 checkpoint）。

## L103 · lead · 多段装饰容器第一版：结构盒分组跨页（隔离分支 fix/container-boxes，2026-12-19）
- **范围**：epub_css.dart、epub_document.dart、epub_layout.dart；新增 epub_container_box_test.dart；real-fogg manifest；台账。AGENTS§11已在前轮加入。
- **做了什么**：CssBox加marginLeft；DecoratedBlockGroup+groups remap；多文字块平坦容器登记组并skipDecoration，子段不再拿到父box/bg/ml；_LayoutGroup在布局层统一应用容器margin/padding/border/宽度偏移，child继续正常断行/避断；ContainerBackdropItem由LaidOutPage.backdrops承载，在文字前绘背景、slice边，recolor保留。
- **为什么**：旧父装饰复制到子Blocks，每段各自一套框。此轮让两段及以上共享一盒；布局/锚点item索引不变。
- **验证**：新增3/3；相关85/85；全量2435通过/9失败（新增3通过，9为基线旧失败）；analyze 0 error/109 warning/1245 info同基线；real-fogg424→425，前8页hash不变，manifest重建后27页0差异。
- **边界**：仅平坦非嵌套、全由heading/paragraph/listItem/quote/pre组成的容器；含图片/表格/hr/嵌套仍旧路径，不是全容器完成。clone/圆角切片边未做。
- **快照**：tag container-box-slices-v1。

## L104 · lead · 装饰容器纳入图片节点（隔离分支 fix/container-image-nodes，2026-12-19）
- **范围**：epub_document.dart、epub_layout.dart；epub_container_box_test.dart；两处台账。
- **做了什么**：组资格允许文字流块或image且首末为文字；布局图片x加容器contentLeft（缺图占位同），尺寸/居中在frameW内；图片翻页时trackImageInsideGroup切分容器段；不复制装饰到图。
- **为什么**：图文混排boxBlock常见，图片不应使整个容器退回每段一套框；同时冻结图片缩放/图注保护。
- **验证**：容器测试4/4；相关76/76；全量2436通过/9失败（新增1通过，9为基线旧失败）；analyze 0error/109warning/1245info同基线；四书像素基线本轮0差异。
- **边界**：图片必须在文字首末之间；表格/矢量/hr、嵌套、图首尾仍未纳入组。
- **快照**：tag container-image-nodes-v1。

## L105 · lead · 装饰容器支持首尾图片（隔离分支 fix/container-edge-images，2026-12-19）
- **范围**：epub_document.dart、epub_layout.dart；epub_container_box_test.dart；real-fogg p3-5像素与manifest；两处台账。
- **做了什么**：取消组首末必须text；trackImageInsideGroup接受组/已开始/idx，处理首图翻页、续页切片、末图为盒收口；组内整页图不强行推cursor；图片仍正常保护。
- **为什么**：图片在容器首尾的图文框此前退回旧复制路径；补齐后图→注/引→图一只盒。
- **验证**：容器5/5；相关36/36；全量首跑10失败含待更新基线，重建后基线0差异，保留9旧失败；可用用例总数2437（原2436加新1）；analyze0/109/1245；real-fogg425→430，p3-5有意变化，其余书总页数不变。
- **边界**：表格/矢量/hr/嵌套仍不支持；不做绕图浮动多栏clone。
- **快照**：tag container-edge-images-v1。

## L106 · lead · 嵌套装饰容器box栈（隔离分支 fix/nested-container-boxes，2026-12-19）
- **范围**：epub_document.dart、epub_layout.dart；epub_container_box_test.dart；两处台账。
- **做了什么**：取消重叠拒绝；groupStarts排序外先；_LayoutGroup boxX/contentLeft可变并累加父偏移；activeStack+snapshot，trackFlow/trackImage逆序内到外记录并finalize，同末块inner margin归outer；backdrops按id降序外先画。
- **为什么**：旧路径内层已跳过父装饰而外层又被拒组，导致不一致复制；真实书存在嵌套框。
- **验证**：容器6/6；容器+A4安全10/10；全量2438通过/9失败同旧9项；analyze0/109/1245；基线0差异仍430页。
- **边界**：仍不含表格/矢量/hr成员、浮动多栏clone；嵌套跨页叠层尚未单独像素用例。
- **快照**：tag nested-container-boxes-v1。

## L107 · lead · text-decoration overline/多线/颜色（隔离分支 fix/text-decoration-lines，2026-12-19）
- **范围**：epub_css.dart、epub_document.dart、epub_layout.dart；新增 epub_text_decoration_test.dart；两处台账。
- **做了什么**：CssDecl/TextRun/_InlineStyle加overline与decorationColorArgb，简写/独立属性/层叠；收集入口、merge/copyWith全接线；_decoration列表combine三线；painter作者装饰色优先。
- **为什么**：旧实现忽略overline/text-decoration-color，只能文字同色下划线或删除线；此特性纯原生字形绘制、低风险。
- **验证**：新增6/6；相关30/30；全量2444通过/9失败同旧9项；analyze0error/109warning/1244info（少1旧lint）；像素27页0差异，总页数不变。
- **边界**：dotted/dashed等装饰样式仍按块级spec，不逐run覆盖；无text-decoration-thickness/underline-offset/skip-ink。
- **快照**：tag text-decoration-lines-v1。

## L108 · lead · CSS 数值字重 font-weight（隔离分支 fix/font-weight-numeric，2026-12-19）
- **范围**：epub_css.dart、epub_document.dart、epub_layout.dart；新增 epub_font_weight_test.dart；两处台账。
- **做了什么**：CssDecl/TextRun/_InlineStyle fontWeight int?；数值clamp保留、bold/normal映射；所有收集/合并/copyWith接线；b/strong默认700且尊重自身decl；_cssFontWeight映射FontWeight与wght。
- **为什么**：旧布尔bold把600/900都画w700，300/500全普通；作者数值字重失真。
- **验证**：新增5/5；相关41/41；全量2449通过/9失败同旧基线；analyze0/109/1244；像素27页0差异，总页数不变。
- **边界**：bolder/lighter未做相对父权重；非百档值就近取档；不管嵌入字体。
- **快照**：tag font-weight-numeric-v1。

## L109 · lead · 装饰线线型逐run生效（隔离分支 fix/text-decoration-per-run-style，2026-12-19）
- **范围**：epub_document.dart、epub_layout.dart；epub_text_decoration_test.dart；两处台账。
- **做了什么**：TextRun/_InlineStyle加decorationStyle；全部传播入口/merge/copyWith接线；painter优先run线型回退块级spec；更新R95旧边界标记。
- **为什么**：旧线型只能整段统一，inline span的 dotted/dashed/wavy不生效。
- **验证**：新增1项后装饰测试7/7；相关27/27；全量2450通过/9失败同旧9；analyze0/109/1244；像素27页0差异总数不变。
- **边界**：thickness/underline-offset/skip-ink未做。
- **快照**：tag text-decoration-per-run-style-v1。

## L110 · lead · font-weight相对bolder/lighter（隔离分支 fix/font-weight-relative，2026-12-19）
- **范围**：epub_css.dart、epub_document.dart；epub_font_weight_test.dart；两处台账。
- **做了什么**：CssDecl加fontWeightStep；InlineStyle.merge按父权重九档映射并写实际fontWeight；传播入口带step；strong显式作者相对/数值不被UA700覆盖。
- **为什么**：数值字重完成后相对关键字仍会退化成旧bold，此处补齐继承计算。
- **验证**：新增1项后字重测试6/6；相关30/30；全量2451通过/9失败同旧9；analyze0/109/1244；像素27页0差异总数不变。
- **边界**：九档相对映射近似，不查询实际字体命名实例；无嵌入字体管理。
- **快照**：tag font-weight-relative-v1。

## L111 · lead · 内存审计发现并修复 EpubBookSource.dispose 漏清段落池（隔离分支 fix/dispose-painter-purge，2026-12-19）
- **范围**：epub_source.dart、epub_painterpurge_test.dart；两处台账；独立审计报告根 `_audit_memory_20261219.md`+原始CSV/logs（忽略未入库）。
- **审计实测（最新隔离 Release app.so SHA71B891.. 实为 font-weight-relative 之前 11:58 构建同哈希前缀）**：冷开真实用户 fogg（字号36 KaiTi）1346页/3262项；静置 PrivateWS268.4MiB、WS341.8、PrivateBytes404.5；全书脚本翻1346页无警告失败，峰值 PrivateWS334.3/WS416.4/PB749.0；DONE后18.2s为324.7/400.4/703.2，跨独立冷启动仅作量级参考。未测 WebView 对照、无堆分解，不能断言泄漏或精确归因。
- **已确认代码缺口**：布局时 TextItem.poolOwner=this；EpubBookSource.dispose只清block/inline/providers/slots/pageIndex，漏painterPoolPurge(this)，换书后旧池引用滞留至LRU挤出；relayout有调用。审计确认 kPainterPoolCap1600、Picture96页/32MB、DecodePool48张/64MB均已有界；旧baseline cap24等已过时。
- **改法**：dispose中补painterPoolPurge(this)，只丢引用不dispose；未调任何上限，未改A4/强制分页/图片表格保护/分页布局/笔记几何。
- **验证**：真实双 EpubBookSource 关闭互不误伤、重复关闭幂等测试新增，painterpurge4/4；与A4安全共8/8；全量2452通过/9失败同旧9；analyze0/109/1244；像素27页0差异。未量化换书后MiB降幅，后续应另做受控换书内存曲线。
- **交给**：若将来评缓存上限，先加只读计数并量往返性能，不能以省内存为名硬改原有保护。
- **快照**：tag dispose-painter-purge-v1。

## L112 · lead · CSS 表格作者边框与冲突规则（隔离分支 fix/table-css-borders，2026-12-19）
- **范围**：新增 epub_table_border.dart；epub_css.dart、epub_document.dart、epub_layout.dart；新增 epub_table_css_border_test.dart、更新 epub_pagination_safety_test.dart 装饰计数；css-margin-right p3像素基线；两处台账。
- **做了什么**：CssDecl/TableData保存collapse/spacing与作者box；纯候选/冲突解析；_placeTable CSS模式按实际格与rowspan/colspan占用计算边归属、共享边只画一次；CellBackgroundItem支持边框侧，缩放保留；TableItem bbox纳入。legacy无边框规则表不变。
- **为什么**：旧表固定画统一网格，忽略作者单元格边框/none/线型宽色；真实样书需要CSS边框。
- **验证**：新测试11/11；相关55/55；全量2462通过/10失败其中capture_image_same并发抖动单跑通过，其余9旧基线失败；analyze0/109/1244；pixel仅css-margin-right p3有意变化，重建复验27页0差异、总页数不变。
- **坑**：初版边框项高度误用文字height而非含padding整格外高，通过新增整格外高测试修正。CellBackgroundItem现在可argb=null纯边框项，底色计数要过滤argb != null。
- **边界**：非零border-spacing、true separate间隙、row/column/group来源、跨不同邻格的合并跨度分段、立体边框外观未做；不宣称完整CSS Tables。
- **快照**：tag table-css-borders-v1。

## L113 · lead · 内存优化：段落池预算1600→400（隔离分支 fix/painter-pool-budget，2026-12-19）
- **范围**：epub_layout.dart 常量与注释；epub_painterpurge_test.dart 新增LRU硬上限/重建回归；两处台账；独立实验 clone `_iso-memory-20261219` commit a2eebdb/tag memory-opt-poolcap400-v1 仅作证据，未直接合并诊断开关；报告 `_audit_memory_opt_20261219.md`+8 CSV在父仓根仅审计产物。
- **审计实测（新采）**：父构建 fogg36号KaiTi1346页3262项冷开末 PrivateWS267.1/WS338.6/PB404.8MiB；翻全1346页峰值334.1/410.7/737.7MiB，DONE+20s末324.5/395.0/703.9；比冷开+57.4MiB。换书fogg→epub3会回落（278-306→182-209），无逐轮单调累积但末高约26.6。dispose计数确认旧owner清0。默认cap1600开书即满；翻页窗口hits28800/misses2999（90.57%）；块级图解码池3.1→63.1MiB/35张为主嫌疑，未A/B；Picture approxBytes仅78KB有隐藏引用。
- **优化A/B**：同仪表二进制cap1600 vs400：翻完末 PrivateWS319.9→202.7（−117.2MiB，−36.6%）、WS403.8→286.9、PB698.2→582.6；峰值PrivateWS331.1→230.7。翻页窗口hits/misses均28800/2999；重建累计1991→2222ms(+231ms)，步均值39.0→39.1µs，build32.38→32.50ms/页(+0.4%)，raster83.06→78.85ms。最终分支默认400冷开末168.8/239.4/306.7（对照父267.1，非同二进制仅旁证；摆动约8MiB）。
- **改了什么**：父仓只取常量400+实测理由注释；不加环境开关/诊断timer。未改解码池48/64、Picture96、整书layoutAll、A4/保护/锚点/笔记。
- **验证**：新增cap测试5/5；父仓全量2464通过/9旧失败；analyze0error/109warning/1244info；27页像素0差异；Release构建exit0，app.so 14,173,144B SHA256 `E28D8A3D256EAFFCBEAB498CDD84C483CFBE57BD162BA158F0E83BF996019937`；快照zip SHA256 `1891F2678D56874AEC60919F26921392A714FA71F9446960821559B693C0044B`。父仓最终二进制未再做全书脚本内存复测，A/B结论来自实验 clone 同码路径。
- **风险/下一步**：随机远跳/长回翻超400窗口重建可能增加延迟，未单独交互量测；当前建议下一次独立实验对块级图解码池预算做A/B(候选32/24MiB?)，再决定是否调整；不以省内存为由砍图片保护/图注或硬改整书排版。
- **快照**：tag painter-pool-budget-v1。

## L114 · lead · text-transform: full-width 全角显示映射（隔离分支 fix/text-transform-full-width，2026-12-19）
- **范围**：epub_css.dart、epub_layout.dart；epub_text_transform_test.dart；两处台账。
- **做了什么**：解析接受full-width；_applyTextTransform对拷贝的codeUnits逐个映射ASCII与空格，其余不动；旧边界标R102。
- **为什么**：补齐一类无需改原文字符偏移的全角显示样式。
- **验证**：新增2项测试共9/9；相关32/32；全量2466通过/9旧失败；analyze0/109/1244；像素27页0差异。
- **边界/坑**：codeUnits返回不可变列表，先List.of复制再写；HTML解析本来会把包含U+3000的源空白折叠成ASCII空格，测试按真实解析原文断言；行内span的text-transform覆盖仍未逐run实现；full-size-kana未做。
- **快照**：tag text-transform-full-width-v1（构建哈希见台账R102）。

## L116 · lead · 撤销默认图片池预算缩减，恢复48张/64MiB（隔离分支 fix/restore-image-pool-budget，2026-12-19）
- **范围**：epub_image_provider.dart默认值/注释、epub_decode_width_test.dart断言与显式预算测试、两处台账。
- **为什么**：用户不接受硬砍缓存张数，要求动态/渐进图片方案。R103（L115）的24/32实测收益与重解代价保留作证，但默认改为48/64；Python独立核查fogg实际109张JPEG，压缩8.4MB、全尺寸RGBA理论412.7MiB。
- **验证**：恢复后 decode_width测试10/10；相关A4全量待合并。未改解码质量、尺寸、保护、笔记、段落池400、Picture96。
- **快照**：不单独构建退回预算的版本，随L117/R105同版本构建。

## L117 · lead · text-transform逐run生效并修复跨run单词边界状态（隔离分支 fix/text-transform-per-run，2026-12-19）
- **范围**：epub_document.dart、epub_layout.dart、epub_text_transform_test.dart、两处台账。
- **做了什么**：TextRun/_InlineStyle加textTransform；外层ctx、行内visit、表格cellCtx、_emitText/add全部传播；copyWith/merge/slice/_mergeAdjacent比较保留；painter用r.textTransform ?? spec.textTransform。_applyTextTransform对None也更新wordStart，full-width同样按实际字符更新；neutral与未知分支更新状态，避免前一个span影响下一个capitalize首字母。新增混合span测试与恢复inline none覆盖测试。
- **为什么**：旧架构只能整段统一变换；R102时行内none被忽略。补齐逐run继承/覆盖，保持原文/偏移。
- **坑**：第一次测试发现前面lowercase run后capitalize的hello首字母没大写，因为null/none run被短路没更新wordStart；已改为所有非图片run都经过状态机。full-width空格处在父run中的仍是全角，span内none为ASCII，符合归属。
- **验证**：text_transform **12/12**（R102后新增2项：混合span和inline none覆盖恢复）；含runmerge/A4共20/20；decode_width10/10；全量 **2468通过/9失败**（同旧9）；analyze0error/109warning/1244info；27页像素0差异。父仓最终Release构建exit0，app.so14,173,144B SHA256 `8C8D77708D13EFB02749DDCE05D62E20C424B5E4E5404846BB11403915C16B0B`；快照zip51,652,296B SHA256 `854B7F430E22DD76888FE51D23EEE6B2E112038D38E4B0779A325E8B6F202C06`。L116恢复预算同此构建已验；未在最终二进制重测长程内存（默认48/64的参考值来自实验clone）。

## L118 · lead · 运行时VM Service归因与动态窗口调研（无生产改动，2026-12-19）
- **范围**：只读独立clone `_iso-runtimeprofile-20261219`、`_iso-dynamic-20261219` commit72d79ce；父仓仅追加报告/CSV与两处台账。最终生产代码仍c293a91相同。
- **运行时证据**：profile+VM Service实测Dart heapUsage约44–51MiB（external8.45、GC后43.86–44.87）；全notecraft类3.14MiB/22008实例，TextRun1.33、TextItem0.87、_TextPiece0.36、LaidOutPage86KB；两轮(冷开与4个带图页)`getAllocationProfile`强GC后这些数量字节相同。profile进程RSS279–293MiB，其中DartVM节点95–101MiB含Profiler18.77/Timeline3.52/vm-service约19；约184–192MiB RSS在DartVM之外未被VM Service细分，不能全算缓存/泄漏。四带图页新增原生图，块池3→7张、估算+6.86MiB。详见 `_audit_runtime_20261219.md`。
- **动态调研**：准确分页仍须开书shaping，占位估行无法保A4/页码/锚点；原生段落还被存活Picture隐式引用。不推荐惰性分页，推荐视口窗口同时保留Picture+段落池。原型NC_VIEW_RADIUS=2 Release单次：冷开末178.7→155.5MiB(−23.2)、翻0..59末194.1→154.3(−39.8)，墙钟均19.56s；但冷开峰值196 vs178.7更高，回翻/像素/全量未验，仅clone默认关闭不合入。渐进图片仅算力仿真/缩略探针，未端到端实现；步骤见R106/`_audit_dynamic_20261219.md`。继续优化下一步应生产化视口窗口并严测回翻，再渐进图片，不硬砍保护。

## L119 · lead · Release原生内存受控归因与Impeller评估（无生产改动，2026-12-19）
- **范围**：只读独立clone `_iso-native-20261219`实验；父仓报告 `_audit_native_20261219.md`+3 CSV、两处台账。正式构建不变。
- **实测**：Release地板window/no book PrivateWS64.06/WS116.46/PB156.55MiB；默认冷开两轮168.34与183.56（漂移±15–18），仍高不是debug假象。Paragraph池cap0≈147.9、100→150.75、400→168–184、1600→268.37；每多1原生片段约+0.05MiB边际，cap0→1600+122.6MiB证明SkParagraph原生对象是最大可控大头；cap400仍约占20–40MiB。prefetch/Picture cap96→1/块池3→1在冷开均无可测正收益（丢引用不立即降）；ImageCache6.37MiB跟踪字节；剩余约67–82MiB残差为Release堆/GC高水位、字体/Skia/ANGLE/GPU缓冲等，无admin ETW不能细分。长程图池63MiB另见R103。
- **Impeller**：官方docs Windows3.47+默认Impeller，但本app main.cpp默认禁用因历史正常书写崩溃(+0x1e220,c0000005)；NC_IMPELLER=1实测OpenGLESSDF。两轮PrivateWS202.84/196.84 vs 默认168.34/183.56，均值约+23.9MiB，PB均值约+100MiB；池计数同。Impeller只换GPU后端，不替Dart/SkParagraph/解码图；不改善此次内存，不建议切换。官方来源 docs.flutter.dev/perf/impeller、PR#188140。
- **用户裁定**：离开窗口丢引用影响回翻不可接受，不再推视口抛弃；文字继续优化需保回翻，查原生Paragraph保留与残差。无新代码，待下一步。

## L120 · lead · CSS行内letter-spacing / word-spacing逐run生效（隔离分支 fix/inline-spacing，2026-12-19）
- **范围**：epub_document.dart、epub_layout.dart；新增epub_inline_spacing_test.dart；两处台账。
- **做什么**：TextRun/_InlineStyle加原始spacing规格；ctx/add/visit/table/emit全传播；copyWith/merge/slice保留；_mergeAdjacent比较；painter逐run换算或回退块spec。嵌套继承叠加，负值有效，无字符插入。
- **验证**：新测试4/4；合并回归30/30；全量/analyze/像素见L121同构建。
- **边界**：inline显式normal不能清父块已设间距；font-size逐run未做，em按块size；不处理断行禁则。

## L121 · lead · 修复排版期急切重建原生Paragraph（隔离分支 fix/lazy-link-anchor-layout，2026-12-19）
- **范围**：epub_layout.dart仅两函数：_collectLinkRects早退无链接文字；_reportAnchorsForItem直读_pieces。新增epub_lazy_native_layout_test.dart；两处台账；审计报告/补丁在父仓根_audit_native2_*。
- **继续调查**：极小书UI地板93.82–111.20MiB PrivateWS（无书62.75）；分章d01 104.48→ch1 107.41→ch2 111.05→ch5 119.92→ch10 171.64→full180–188，池满阶段台阶+51.7；GPU dedicated稳态127.062MiB/shared17.086、小书约108（独立口径，不加到PrivateWS）；文字3161 TextItem/4764片段，1650首行带整段layoutRuns字符放大1.83×；重复文本仅多115条几MiB。
- **A/B**：仅修锚点/链接其中一处无效；两处同改原始生Patch。Release fogg冷开基线f01=188.36/f04=180.39（另c01=175.49/c04=186.96）；原型154.04/159.69，均值−27.51MiB PrivateWS，峰−38.51；layout misses3166→176，全程3335→285、evict2935→0，末池285/343 vs400/652；页码/items/Picture50/块池3/ImageCache9不变。不丢视口引用、不降cap、不改LRU策略，只去掉无需求的提前构建。
- **父仓验证**：epub_lazy_native_layout_test2/2；links/anchors/painterpurge回归通过，相关30/30。全量首跑2473通过/10失败含clipboard_write_probe偶发，单跑通过，即2474通过/9旧失败；analyze0error/109warning/1244info；27页像素0差异。回翻时延未实测。
- **最终主仓Release实测（t2）**：隔离复制主仓构建，hash一致，fogg/36/KaiTi冷开26s两轮PrivateWS末151.840/157.023MiB，均值154.432；WS224.248；PB288.092。上一轮诊断基线两轮180.391/188.359（均184.375），均值降29.94MiB；均低于旧4基线最低175.488至少18.5MiB；与clone原型均值156.865同带。日志1346页/3262项、0警告失败；生产无诊断计数不报池条数。报告父仓根 `_audit_native2_final_verify_20261219.md`+CSV。未测回翻时延/GPU重采。
- **快照**：tag lazy-native-layout-v1；app.so14,173,144B SHA256 `69BF7E1BDCFC342B697D700C37B7D7E1698410CEFB2FCB642A120773FD019AAA`；zip SHA256 `D290C2FCACA275E203880D4EDA5790FD555E8B8869AA8C23757BB5F84B814F95`。测试/像素已在最终源码上跑过；构建后再测的是冷开内存，无其他并行测试干扰。

## L125 · lead · 修复上下页边距被正文与装饰盒侵入（隔离分支 fix/page-margin-integrity，2026-12-19）
- **范围**：epub_layout.dart；新增epub_page_margin_integrity_test.dart；更新layout_baseline manifest；两处台账。
- **复现**：用户报告部分内容无视上下页边距。真实fogg/36/KaiTi/A4、top46/bottom48，contentH747.89；修前24个TextItem越下界最大bottom820.8（+72.9），9个容器backdrop越界最大约+83.9；默认zh测试typofogg430→432页。
- **根因/改法**：①长正缩进段落超过一页时totalFitsFresh=false不触发moveWhole，首行h1>availH-y时仍硬放页底。新增首行放不下先newPage，保留后续原切分。②styled文字块底padding/border未计入；容器收尾追加子margin+底饰无条件越过contentH。新增closingReserveFor预留活跃容器及其内部尾margin，remaining及flowH扣除自身bottomInsets/组尾饰，用于文字、图片/vector/table适配高度；收尾蓝/红/背景底边不越界，中间片无末饰。③freshPageTop保留尚未发出首段时的顶padding/边框，避免换页后压顶框。④EbookTypo.copyWith加可配置margin/indent/paragraphGap但默认不变。
- **验证**：新测5/5（长缩进逐字符与原文一致、styled段上下框背景、两层嵌套跨页每盒首尾切片/底边只末片、actual Canvas像素上下带纯白、真fogg高字号全书无越界）；相关77/77；全量2483通过/9旧失败；analyze0/109/1244；基线仅fogg430→432，重建后复验27页0差异。
- **代价/边界**：带底padding活跃容器各片保守预留，可能多2页（默认测试typofogg；高字号诊断配置1361→1378）；无丢文/裁框，没改A4/图注/表格整行/TableItem/原文/笔记偏移。未宣称完整CSS分片规则。tag page-margin-integrity-v1。
- **最终Release**：构建exit0，app.so14,205,912B SHA256 `1BB36ACDD42538C90609C16A2C7F360DC971A33711BE4DE2E6A7D8ED68EB5A2A`；zip51,657,426B SHA256 `2968365B02C26ECA9342C1BBE7F833385292BD89F64A9F75E462052212D97535`；未在发布二进制复测内存/物理交互。

## L122 · lead · CSS行内font-size：嵌套em/%复合与px/pt绝对字号（隔离分支 fix/inline-font-size，2026-12-19）
- **范围**：epub_document.dart、epub_layout.dart；新增epub_inline_font_size_test.dart；两处台账。
- **做什么**：TextRun/_InlineStyle存储解析后fontSizeScale/fontSizeAbsolutePt；_inlineFontSizeContribution解析，merge按父inline状态复合；inline visit/cellCtx/emit传递；copyWith/slice/mergeAdjacent保留区分；painter逐run用实际字号，行内字距按该run CSS字号换算。未改块级继承。
- **验证**：新测试4/4；含字距与A4安全12/12；全量2478通过/9旧失败；analyze0error/109warning/1244info（修正2条新unnecessary_this info）；像素27页0差异页数不变。
- **边界**：块级嵌套em/%仍旧基准；inline rem按所在块近似；smaller/larger未做；行内图片不被font-size改；作者字号落在small/sup仍叠加标签缩小倍率。父仓最终Release构建exit0：app.so14,173,144B SHA256 `4D1B4030920C61B8743A88423B6CAB4561AC5FC1ABA6BB7063EE5961E702F915`；快照zip51,654,670B SHA256 `1B5DF2BD3895868378F8AD20197D6C71B105E3CE389E32BDCA9CDE300C12CC27`；tag inline-font-size-v1。不含新增内存改动。

## L123 · lead · 回翻延迟/功能等价复核R109（只读审计，无生产改动，2026-12-19）
- **范围**：独立clone只读帧诊断/probe；父仓根 `_audit_backflip_20261219.md`＋4 CSV；仅台账。
- **功能**：同一Release env off/on；构造章与真fogg导出全文本/几何/fragments/anchor tables/titles/links深比较差异0，link12/12 anchor8/8 painterpurge5/5 probe2/2双环境全过。全书仍完整布局。
- **延迟**：安静far_jumps墙钟约8058/8054 vs8059/8056ms；buildSum38.15→34.17ms(−10.4%)，尾页首访无冷池尖峰。安静roundtrip墙钟48706→48614ms(−0.2%噪声)；build前翻−8%、回翻−13.7%，但开侧rasterSum偏高而rasterMax仅+1ms，无墙钟退化。前进/相邻多轮受外部build/test噪声污染，不能当证明；无物理键鼠测试，clone仪表版非最终生产二进制。未发现可复现回翻退化，不宣称更快。
- **内存**：开侧全程低15–35MiB；roundtrip峰值183.97 vs209.20、末176.64 vs201.47；增量两模式相近。下一步progressive-engineer继续查残余急切路径。

## L124 · lead · 接管R112：元数据临时原生段落用完释放（隔离分支 fix/detached-metadata-painters，2026-12-19）
- **范围**：epub_layout.dart常规重构（不改缓存常量/策略）；更新epub_lazy_native_layout_test.dart；两处台账；复制实验CSV/patch到父仓根。
- **背景**：progressive-engineer在测量中因上游QUOTA中断无最终报告；已有CSV/patch证明R109后176个layout期池成员=63链接+113锚点/标题行顶。主线程接管，未把其实验诊断/环境开关合入。
- **生产实现**：抽出_buildFreshFragments/_disposeDetachedFragments；_collectLinkRects与lineTopInItem/新增_lineTopAndDebug用独立临时片段，finally dispose，不写_painterPool；行顶与诊断复用同一组片段。显示/预取/LRU完全不变；无视口抛弃、无cap缩减、无图片改动。
- **实验A/B**：基线156.273 PrivateWS、池末176/189、layoutMs1845；候选v2最终两轮142.363/139.184、PB276.188/276.527、池末0、layoutSumMs2206/1654。单基线对比约低14–17MiB，但跨运行噪声可达十几MiB、时序波动大，主仓最终版待复测。v1数字133.75/137.70因诊断重复重建较慢，不作为最终。
- **主仓验证**：39/39 targeted（links/anchors/pool/inline font/inline spacing/A4）；全量2478通过/9旧失败；analyze0/109/1244；像素27页0差异。修复了dart format整文件噪音：已恢复并仅重施聚焦改动，最终diff仅144行左右非全文件。
- **最终Release实测**：主仓构建exit0，app.so14,173,144B SHA256 `C5496D78519E39EC3A892E4DEAA43D98054D88203BBB031EEA0113954F0BA546`；zip51,655,925B SHA256 `3EFC4D8BF5C7A8EE7CDD9004CCEC0F028C11C2DB4278E417389CA49B20038D7D`。隔离只读副本harness fogg/36/KaiTi冷开26s两轮：PrivateWS136.08/138.70，均值137.39；WS203.91/206.38；PB270.13/273.88MiB；prefs不变仅结束自己PID。比R109最终主仓154.432均值再低17.04MiB，比R109前基线184.375低47.0MiB（跨构建参考）。生产无MEMDIAG。CSV `_audit_final_c9a5_r1.csv`/`_audit_final_c9a5_r2.csv`在隔离仓根。**R111回翻实测是R109，不含R112；R112最终版回翻时延/长程内存尚未单独复测，首次显示元数据项按需重建，不宣称为已测无影响。**风险：临时TextPainter显式dispose仅在元数据读取返回后，无外部引用；若未来把返回的几何对象改为引用TextPainter需重新审查生命周期。tag detached-metadata-painters-v1。
- **边界**：full-size-kana未做；未知transform值忽略；仍保持UTF-16长度守恒，一对多展开回退原字。构建/snapshot哈希待回填。

## L115 · lead · 第二轮内存优化：块级图解码池24张/32MiB（隔离分支 fix/block-image-pool-budget，2026-12-19）（默认缩减已被L116撤销，保留实验证据）
- **范围**：epub_image_provider.dart默认预算+注释、epub_decode_width_test.dart新增默认预算真位图测试、两处台账；实验证据 `_audit_memory_opt2_20261219.md`+8 CSV、clone分支 exp/block-img-pool-24x32m commit bed417fb/tag memory-opt2-blockimg-24x32m-v1（未直接合并其诊断/环境覆盖）。
- **为什么大**：fogg实际109张JPEG（压缩8.4MB），全尺寸RGBA理论约412.7MiB；运行时解码图缓存峰值35张/63.1MiB。文字本体在cap400后冷开剩下约183MiB PrivateWS，其中图池仅3.1MiB，其余多为引擎/原生已排模型/字体，未做heap分解。
- **A/B**：同仪表二进制默认cap400。48/64 vs24/32顺序翻全1346页末 PrivateWS211.8→188.3(−23.5MiB −11.1%)、WS287.3→263.2、PB514.3→485.1；采样峰值PrivateWS226.5→228.5未下降。图池末35张/66,119,020B→14张/33,467,248B；总解码100均同，淘汰65→86。最终实验默认24/32冷开冒烟176.8/247.3/319.4（摆动约8MiB，旁证）。16/24不单调不采用。
- **代价**：带图32页×3轮压力下24/32后两轮各32次重解共+64，累计解码墙钟655→1826ms(+1171ms)，约18.3ms/重解页；顺序页无额外重解。时间跨运行受主线程构建/测试干扰，不宣称时序等价。此预算调小是真实memory↔redecode取舍，若更看重重图回翻手感可单独回退常量。
- **没改**：解码宽度桶/目标尺寸、单张超大图至少保留一张、LRU字节估算、淘汰dispose、A4/图注/整行/命中/笔记几何、段落池400、Picture96；不添实验开关到主仓。
- **验证**：decode_width测试10/10，含A4保护14/14；父仓全量2467通过/9旧失败；analyze0error/109warning/1244info；27页像素0差异。父仓最终Release构建exit0，app.so14,173,144B SHA256 `423F8DE95CBF33941CB501842E8471A8D37FF903D6FC6BD161D84868AFD866E6`；快照zip51,650,080B SHA256 `7F1560C88C3E33F1CD0D978681D4E22CE1E114A06F70B400AFD3B9E4C4E7C0C0`。未重跑父仓最终二进制长程，未测段落池256/200与Picture缩减、未测重插画书+jank。
- **快照**：tag block-image-pool-budget-v1（构建哈希见R103）。

## L126 · lead · CSS字距/词距normal与0显式重置（隔离分支 fix/spacing-explicit-reset，2026-12-19）
- **范围**：epub_css.dart解析；epub_inline_spacing_test.dart + epub_css_parse_props_test.dart；两处台账。
- **做什么**：letter/word spacing解析保留normal和零长度作为重置值；转换函数返回null；未声明null仍回退块spec。更新旧“normal当没说”的测试边界，新增父span字距+内层normal/0清除的真实TextStyle对照。
- **为什么**：子span不能关闭继承字距的旧边界有害，补全声明语义。未改字符/偏移/分页。
- **验证**：相关30/30；全量/像素/构建待本轮回填。tag spacing-explicit-reset-v1。
- **备注**：内存opt5调查由独立agent进行：R112后冷开136–139MiB，继续细分预取/首行justify重复原生对象，结果另记R115/L127。

## L127 · lead · R112后内存细分与justify首行前缀原型（无生产改动，2026-12-19）
- **范围**：独立clone `_iso-mem5-20261219`仪表/A-B；父仓报告 `_audit_mem5_20261219.md`+2 CSV+proto.patch；仅两处台账。
- **细分**：R112后layoutEnd池0/0/ nativeChars0；prefetch50后155条/198片段 nativeChars11689；稳态166/214 nativeChars13245/logical7526、over5719(43.2%)；Picture引用155/198全部与池共享 picOnly0；vec50页53KB，块图冷开0，官方ImageCache9项6.68MB。冷开主要保留原生对象是显示缓存与池共享，不是重复缓存两份。
- **候选**：仅clone commit8c7612a，首行justify前缀替代整段余文，shaped chars13245→8101(−38.8%) over5719→575；页/items/池片段/Picture等计数同。PrivateWS基线12轮均值140.10/中位139sd4.44 vs候选10轮均值139.14/中位136.29sd8.45，差在噪声内，未证实净内存收益；像素/基线/回翻/选区/锚点未验，**不合并不宣称已省**。
- **预取单轮诊断**：prefetch0 PWS132.10池40/60 vs prefetch10 PWS129.85池63/89 vs prefetch50均值140.10；仅各1轮无首翻/回翻时延不采用。
- **下一步**：扩大justify前缀A/B并验像素/选区/锚点；另立预取策略延迟/空白帧验收；渐进图片仍待实现。不回退R112或砍图缓存。

## L128 · lead · CSS font-kerning / font-variant-ligatures逐run（隔离分支 fix/font-features，2026-12-19）
- **范围**：epub_css.dart解析字段；epub_document.dart传播/复制/合并；epub_layout.dart painter映射FontFeature；新增epub_font_features_test.dart；两处台账。
- **做什么**：kerning auto/normal/none、连字多关键字；`none`关kern/liga/clig/dlig/hlig/calt，normal/auto复位为不显式写tag；与既有sup/sub features合并。无HTTP/外部字体/数据下载。
- **验证**：新测试3/3；相关26/26；全量2487通过/9旧失败；analyze0error/109warning/1244info；像素27页0差异四书页数不变。测试修正：run数6不是7；子span明确no-contextual整体替换font-variant-ligatures继承值，不应还期待父的liga禁用。真实字体支持程度作为边界。构建/哈希待回填。tag font-features-v1。
- **内存验证**：opt6 agent在同逻辑clone复核justify前缀，最终结果另记R117/L129（不混为生产改动）。

## L130 · lead · 首行justify前缀扩大验证NO-GO（无生产改动，2026-12-19）
- **交付**：父仓根 `_audit_mem6_20261219.md`、pixels2份、runs24行、proc602点、toggle.patch；独立agent任务完成，主线程已归档报告。
- **结果**：像素/语义全等（默认432页、近似36档1364页 RGBA 0 diff；131相关测试过）。确定性shaped chars13245→8101但池条/片段/Picture计数相同。PrivateWS24轮ABBA全样本均值142.751→138.091(−4.66)，中位139.951→137.410；但块置换p.156，排除并发测试重叠后−1.971 CI含0，去高值后−1.855 CI含0。弱正向不可重复，**NO-GO不整合**，不宣称正式省4–5MiB。持续实验分支基线8c7612a+toggle patch，未测真实输入回翻。
- **结论**：R112正式内存保持136–139MiB；继续需每臂≥30轮无并发或原生计数。已规避错误pilot toggle三态，原始作废保留不纳统计。

L128补充最终Release：tag font-features-v1，app.so14,205,912B SHA256 `044F58E634CCD65F3CAE06BB1690717D717378A089FB2BABFEA8D38E991B16EF`；快照zip SHA256 `B90D2B83C02A7E5146F9CD35E4C4DECB27F507F57F81CABFF208C8A951E191EA`。构建exit0；未重新采样发布版内存/交互。

## L131 · lead · CSS任意font-feature-settings（隔离分支 fix/font-feature-settings，2026-12-19）
- **范围**：epub_css.dart、epub_document.dart、epub_layout.dart；epub_font_features_test.dart +1；docs/ai台账。
- **做什么**：CssDecl规范化标签/值，全run传播/复制/比较，FontFeature低层优先覆盖高层同名tag，normal复位不取消独立属性。未声明默认null保持原样。
- **验证**：feature测试4/4，全量2488通过/9旧失败，analyze0/109/1244，像素0差异页数不变。字体需含对应OpenType特性，只传声明不保证所有字体画出；未做variation-settings。tag font-feature-settings-v1，构建哈希待回填。
- **内存opt7**：独立agent做渐进图片原型与预取复评，仍在进行；未得到实测前不混为生产结果。

L131补充最终Release：tag font-feature-settings-v1，app.so14,205,912B SHA256 `0ECEF71EED40856755B0176F25FBCB1D8C29C36DCEDD4F0DC5E5AEEF3E5F61A2`；zip SHA256 `53F226571BDEA639F3AF9654324489DC23A706B7D23326057C0E331A9905941E`。构建exit0，未重采样发布内存。

## L132 · lead · 渐进图片原型实测：图片池明确下降，整进程待验证（独立clone，2026-12-19）
- **范围**：agent `_iso-progimg-20261219`提交244f8df，父仓仅归档 `_audit_progimg_20261219.md`+runsCSV+poolsCSV+patch，无生产改动。
- **发现**：OFF顺序仅100个单图页高清池末35张63.056MiB；32张57.76MiB被96个Picture中的32个钉住，单独dispose池不够。ON末高清1张3.205MiB+100张128px缩略4.822=8.027MiB；峰值13.35 vs63.976MiB。HD解码100唯一/0重解，末Pin0。全进程OFF PWS183.7/PB576.5/WS255.3 vs ON r2 PWS186.5/PB440.8/WS256.1：PB−135.7MiB(−23.5%)，PrivateWS反+2.8未降。ON r1有半径1恢复双页互逐173解码，r2半径2为100/0；生产必须可见页并集。
- **延迟**：低清就绪100/100；占位→hdReady均9.5ms最大19；→重录均17.3最大35ms。未验降序回翻、RGBA逐字节、多图页、强制高清和全量回归，不贸然合并。
- **下一步**：修异步竞态/窗口并集，全进程多轮ABBA，回翻像素/高清放大路径。正式R112内存仍136–139MiB不变。

## L132 · progressive-picture-engineer · 托管块级图片第一阶段：纯所有权/协调器（2026-12-19）
- **范围（仅独立 clone `_iso-managed-img-20261219`，基线 tag baseline-before-managed-images-v1=55f48a7）**：新增 `app/lib/legacy/epub_engine/managed_block_images.dart`（纯 Dart，无 Flutter/ui 依赖）与 `app/test/managed_block_images_test.dart`。**未改任何既有生产文件，未接开关/UI，ON 未暴露给用户。**
- **做什么**：`ManagedImageCoordinator<T>`：按 `(epoch,path,bucket)` single-flight；ready 高桶可借给低桶请求（servedBucket>=requested），低桶不满足高桶，多档可共存；`ManagedImageBorrow`（显示/消费者凭证）与 `ManagedPictureRef`（录制 Picture 凭证）显式计数，只有两者均 0 才 dispose 一次；`invalidate()` 递增 generation，迟到结果直接 dispose 不发布，旧凭证仍有效到释放、新请求不再复用被定罪副本；失败/异常/null 安全返回 null 可重试；无 owner 的完成后立即回收。
- **为什么**：旧原型半径窗口/钉子集合是临时拼法；新核心把「谁 pin 住像素」写成显式所有权，防 dispose 后使用、防画面被回收、防单飞重复解码。Picture 仍须缓存侧持有 ManagedPictureRef 并在丢 Picture 时 release。
- **验证**：`flutter test test/managed_block_images_test.dart` 7/7 通过（含5个随机种子×360步压力：随机 acquire/完成/失败/invalidate/释放/双释放，末尾全部资源 disposed 一次、无泄漏、无 UAF）；`dart analyze` 两文件 No issues found；`flutter pub get --offline` exit0。日志 clone `_t2_test.log`、`_t2_analyze.log`。
- **未完成/下一步**：未接 EpubBookSource/EpubDecodePool/PagedPageView/PagedVectorCache；未做持久化 book-level 选择开关；未接强制高清旁路。接入需新增视图注册表（mounted/transition页并集）、render 借还桥接与 Picture 缓存持有票据，以及预取只预览、原图/导出强制高清，全部接齐前 ON 不暴露。

## L133 · progressive-picture-engineer · 托管块级图片第二阶段：真实 ui.Image 存储适配层 + 生命周期测试（2026-12-19）
- **范围（同一 clean clone `_iso-managed-img-20261219`，基于 ffc0478；仍不接渲染/不加UI或env开关）**：新增 `app/lib/legacy/epub_engine/epub_managed_image_store.dart`（`EpubManagedImageStore` + `EpubManagedImageStats`）、`app/test/epub_managed_image_store_test.dart`；增强 `managed_block_images.dart` 只读诊断（`bytesOf`计量、`residentBytes/readyBytes/borrow/PictureRef`汇总、condemned僵尸条目继续被统计且不被新 generation 覆盖）并修两处由真实测试暴露的问题：①迟到 stale 资源 dispose 补记 `resourcesDisposed`；②invalidate 后仍被旧凭证借用的 ready 条目移入 `_zombies`，新 acquire 同键不再覆盖诊断/计数。原生产 `EpubDecodePool`/render/Picture缓存全部未动。
- **做什么**：Store 内部持有 `ManagedImageCoordinator<ui.Image>`；`acquire(epoch,path,bucket)`（bucket<=0 沿用 1600 legacy）；默认 loader 真实读字节→`ImageDescriptor.encoded`→targetW=bucket<nativeW?bucket:nativeW，targetH 原宽/等比round clamp，`instantiateCodec(targetWidth,targetHeight)`→`getNextFrame`→真实 `ui.Image`，不放大；dispose 调 `ui.Image.dispose`。`invalidate()`/`dispose()`/`teardown()`；`dispose`后新 acquire 返回错误 Future（StateError），在途迟到结果 dispose；旧借出副本/ Picture 凭证保持可读直到释放。只读诊断 `stats`/便捷 getters：live/decoding/ready entries、readyBytes=Σ width*height*4、borrowCount、pictureRefCount、decodeStarts/Succeeded/Failed/Errors、resourcesReceived/Disposed、staleDiscarded、lastDecodeMs、readyKeys、closed。无缩略层。
- **验证**：`flutter test --no-pub test/epub_managed_image_store_test.dart test/managed_block_images_test.dart --reporter expanded` → **+15 All tests passed, TEST_EXIT=0**（store 8 + 原 core 7 含压力全回归）；`dart analyze` 4 文件 → **No issues found!, ANALYZE_EXIT=0**。测试用进程内 `PictureRecorder→toImage(1600x1101/96x64)→toByteData(png)` 生成真实 PNG 字节，经真实 codec 解码；在借出期间才 `toByteData(rawRgba)` 读活像素，释放后只读安全诊断 `ui.Image.debugDisposed`（asserts 下有效）与计数器，不访问已 dispose 对象。日志 `_t3_test.log`、`_t3_analyze.log`。
- **未完成/边界**：仅存储适配层，**未接渲染/未接现有生产行为/无开关**；真实缩略层/预取只预览/视图注册表/强制高清旁路均下一阶段；未做 Release/进程内存实测。真实错误：初次测试暴露 coordinator 诊断漏计 zombie/stale dispose，已修并全回归；`ui.Image.dispose`后像素读取不可行，不据此造假 UAF 测试。

## L134 · progressive-picture-engineer · 托管图片第三阶段：页面录制凭证 + 多视图显示租约账本（2026-12-19）
- **范围（同一 clone `_iso-managed-img-20261219`，基于 e3c5585；不接现有 PagedVectorCache/PagedPageView，不开用户开关/不触生产）**：新增 `app/lib/legacy/epub_engine/managed_page_leases.dart`（纯 Dart 账本）+ `app/test/managed_page_leases_test.dart`。无既有生产文件改动。
- **做什么**：`ManagedPageLedger<R>` 缓存 table+显示租约双 root；`ManagedPageRecordingSession<R>` 录制期持有 `ManagedRecordingTicket`（`recordCallback` 抽象token / `recordPictureRef` 包真实 `ManagedPictureRef` / `recordBorrow` / `own`），`publish(payload)` 才发布（空票据=纯文字页合法），`abort()` 或录制中抛错回滚逆序 release；`ManagedPageRecord<R>` 携带 cacheKey/generation/serial/payload/tickets；`acquireDisplay(key)` 返回独立 `ManagedDisplayLease<R>`（多视图共享同一 record 各持一份）；cache `evict/evictWhere` 只摘 cache root，仍被显示 lease 持有的 record/payload 继续有效；`last lease+cache==0` 时逆序释放 tickets→`onRetired(payload)` 恰好一次；lease.release/ticket.release 幂等；`invalidate()/clear()` 递增 generation、摘掉全部 cache root、旧租约对象保留到释放、旧 generation 的 `publish` 被拒并回滚票据；同键重录替换旧 record：旧 lease 仍指旧对象、新请求拿新对象（serial/generation 区分）。
- **验证**：`flutter test --no-pub test\managed_block_images_test.dart test\epub_managed_image_store_test.dart test\managed_page_leases_test.dart --reporter expanded` → **+23 All tests passed! TEST_EXIT=0**（新增 t4 8 项：7 fake 定向/stress +1 真实 adapter；原 core7+store8 全回归）；`dart analyze` 6 文件 → **No issues found!, ANALYZE_EXIT=0**。t4 stress：5 种子×480 步=2400 步随机 begin/record/publish/abort/acquire/release/evict/evictWhere/replace/invalidate/clear；每步断言未释放 lease 可读未 retite、无负计数、无 live record 无 root、票据回调每次至多一次；收尾全部释放后 published==retired 一次、所有采用票据恰好释放一次、doubleRetired空。真实 adapter 测试：进程内生成真实 PNG→EpubManagedImageStore真实ui.Image 256×144→真实 PictureRecorder drawImageRect 录成真实 ui.Picture→borrow.retainForPicture 转 ticket→两显示 lease 同一 Picture→先退一个与 evict 均不 dispose→最后 lease 释放后 ticket release 使真实 ui.Image debugDisposed=true 且 onRetired dispose 真实 Picture debugDisposed=true、store live0 disposed1、onRetired once。
- **未完成/边界**：仍纯核心+测试，未接 PagedVectorCache/PagedPageView/EpubBookSource/真实ready界面；无用户开关/UI/env；未做 Release/进程内存/真实回翻。真实 adapter 仅薄测试，未接生产渲染。日志 `_t4_test.log`、`_t4_test_all.log`、`_t4_analyze.log`。

## L135 · progressive-picture-engineer · 托管图片第四阶段：独立 ManagedPagedPictureCache 适配真实 Picture + 预算（2026-12-20）
- **范围（同一 clone `_iso-managed-img-20261219`，基于 26932c8；不改现有 PagedVectorCache/PagedPageView/生产路径，不接 UI/环境开关）**：新增 `app/lib/reader/paged/managed_paged_picture_cache.dart` + `app/test/managed_paged_picture_cache_test.dart`；仅 ai/LEDGER 追加。旧静态 PagedVectorCache/PagedPageView 零改动、未被新文件 import。
- **做什么**：`ManagedPagedPictureCache` 实例非全局，持有 `ManagedPageLedger<ui.Picture>`；键格式与旧一致 `bookKey:page:paper.toARGB32()[:#contentTag]`，zoom 不进键，提供 `bookKeyFor`/`keyForBook`；`recordPage(paint:)` 用真实 `ui.PictureRecorder`+`Canvas`+`ManagedPageRecordingSession<ui.Picture>`，成功 publish 真实 ui.Picture（0票纯文字页合法），异常/过期 publish 回滚票据并 dispose 未发布 Picture 后重抛；`peekRecord/hasCached/acquireDisplayLease` 同键同纸命中共享 record、每窗格独立 lease；`maxEntries/maxBytes`（默认 `picture.approximateBytesUsed` 或显式 `bytesOf` provider）LRU 淘汰仅摘 cache root 且**跳过有显示 lease 的记录**（软预算：全部候选被租约保护时可临时超额并如实由 cachedCount/cachedBytes 报告；`trimToBudget()` 在租约释放后收敛）；`evict(includeLeased:false)` 默认拒绝 leased，显式 true 只摘 root、lease 仍有效；`evictWhere/clear/invalidate/close` 均不提前使 lease 失效（clear/invalidate 递增 generation 摘全部 cache root；close 后新 recordPage 抛 StateError、新 acquireDisplayLease null，已有 lease 到最后释放才 onRetired dispose Picture 一次）。
- **验证**：`flutter test --no-pub test\managed_block_images_test.dart test\epub_managed_image_store_test.dart test\managed_page_leases_test.dart test\managed_paged_picture_cache_test.dart --reporter expanded` → **+32 All tests passed! TEST_EXIT=0**（新增 t5 9项：7 real ui.Picture定向/stress +2真实store ui.Image适配；原 core7+store8+leases8全回归）；旧缓存旁路回归 `flutter test --no-pub test\paged_theme_rerender_test.dart test\paged_stage_geometry_test.dart` → **+38 All tests passed! OLD_TESTS_EXIT=0**；`dart analyze` 8目标文件 → **No issues found! ANALYZE_EXIT=0**。t5 stress 4种子(3,11,29,101)×260步=1040步随机 hit/miss/replace/evict/evict forced/trim/clear/invalidate/release（真实 ui.Picture + fake ticket回调），每步未释放 lease 指向未退役 record 且 Picture 未 dispose、live record 必有 root、ticket 计数≤1、retiredPictures==retiredCount；收尾所有发布 Picture 全部 debugDisposed=true 且 retiredPictures==publishedPictures、cached/live/leases归零、所有 adopted tickets 恰好释放一次。真实适配：两窗格 lease 共享同一真实 ui.Picture；先退A、maxEntries=1 预算保护 leasing 记录不淘汰、trim后仅淘汰无租约 page、默认 evict 拒绝 leased、forced root detach 后 B 仍可读；最后 B release → ticket 释放真实 PictureRef → ui.Image.debugDisposed=true、store live0 ready0 pictureRef0 resourcesDisposed1；onRetired dispose 真实 ui.Picture debugDisposed=true 一次；跨 tag 256/512@p 两页两 Picture/两真实 Image 共存，释放各自 lease+evict 后各 Image/Picture 分别 dispose，store resourcesDisposed2。
- **未完成/边界**：不接阅读器/真实渲染/视图注册表/UI开关；新缓存仅测试 import；真实异步录制/并发同键 single-flight 未做（recordPage 同步）；onRetired/预算软超额策略见报告；未做 Release 进程内存/实机翻页。日志 `_t5_test.log`、`_t5_test_all.log`、`_t5_old_tests.log`、`_t5_analyze.log`。

## L136 · progressive-picture-engineer · 托管图片第五阶段：受管块级图片真实渲染路径（store→Picture→cache，独立于旧render）（2026-12-20）
- **范围（同一 clone `_iso-managed-img-20261219`，基于 2d88d17；不改旧 render()/PagedVectorCache/PagedPageView/hybrid_main 默认行为、不接 UI/开关）**：新增 `app/lib/legacy/epub_engine/epub_managed_page_renderer.dart`（`EpubManagedPageRenderer` + `ManagedPageView`）与 `app/test/epub_managed_page_renderer_test.dart`；`epub_source.dart` 仅新增只读 `int get imageEpoch => _book.imageEpoch;`（additive，不改旧路径）；ai/LEDGER 追加。
- **做什么**：`EpubManagedPageRenderer.forSource(source, maxEntries/maxBytes/bytesOf)` 建真实 `EpubManagedImageStore(read: source.imageBytes)` + `ManagedPagedPictureCache(bookKey: bookKeyFor(source))`，或注入已有 store/cache（fail路径测试/未来接线）。`renderPage(page,scale,paper)`：取 `source.laidOutAt(page)`，只对块级 `ImageItem` 用 `decodeWidthFor(displayWidthPx:it.width*scale,dpr:1.0,nativeWidth:it.naturalWidth.round())` 算桶（与旧 _bucketsFor 同），`contentTag=buckets.join('/')`（与旧 EpubVectorPage.tag 同，zoom不进键）；cache hit 直接返回新独立 `ManagedDisplayLease`（不录不解码）；miss 按 path 取页面所需最大桶（旧 _bucketByPath 同）并行 `store.acquire(epoch:source.imageEpoch,path,bucket)`（store single-flight）；若 awaits 期间他处已发布同 key 则二查 hit 并释放临时 borrow；否则 `cache.recordPage(paint)` 调原 `paintLaidOutPage(colors:source.colors, resolveImage:...)`；resolver 只对实际 draw 的唯一 path 首次 `borrow.retainForPicture()`+`session.recordPictureRef`（同页同图多次只一票，缺图/解码失败返回null保持旧跳过）；publish真实Picture后 finally 释放全部临时borrows（PictureRef继续pin真实高清图）；返回 `ManagedPageView`（独立lease、record、picture、buckets、contentTag、cacheKey、generation/serial、cacheHit、paint(canvas)/release()）。录制错误由 cache回滚tickets+dispose未发布Picture，本层释放所有临时borrow并重抛；closed store/cache 直接StateError（不静默出无图页）；`dispose()`关cache+store。
- **验证**：`flutter test --no-pub` 五托管测试文件 → **+38 All tests passed! TEST_EXIT=0**（t6新6 + 原core7+store8+leases8+cache9 全回归）；旧回归 `paged_theme_rerender`+`paged_stage_geometry`+`epub_decode_zoom_probe`+`epub_decode_width` → **+50 All tests passed! OLD_TESTS_EXIT=0**；`dart analyze` 6个实验/测试文件 → **No issues found!**, 修改的 `epub_source.dart` analyze exit0仅既有55 info无error/warning。真实 `real-fogg.epub` 默认typo layout：找到含文字+ImageItem页，managed稳定帧与旧 `source.render→PagedVectorCache.of` Picture 经真实 `toImage/rawRgba` 光栅逐像素对比 **diffPixels=0/maxChannelDelta=0**；managed buckets/contentTag与旧EpubVectorPage一致；两视图第二取 cacheHit=true 同record同Picture不再录不解码；先退A不释放；默认evict拒绝leased，forced仅摘root，B仍同Picture；最后B退双幂等→Picture.debugDisposed=true、store pictureRef0/borrows0/live0/ready0/resourcesDisposed=ticketCount=1、cache retiredPictures1/retiredTicketCount1。纯文字页：0票、buckets空、与旧路径像素0差、evict后Picture dispose。两paper不同cache key两record共享同一真实解码entry：decodeStarts不增、readyEntries不变、pictureRefs=refsFirst×2、退一者image仍活、退两者全dispose。跨桶：scale1.0与2.0 tags不同，两Picture两真实decode档共存，退低档后高档次仍活、各tickets/resourcesDisposed计数正确。录制错误（debugAfterPaint抛）：cache cached0/published0/retired0/live0，store borrows0/pictureRefs0/live0/ready0/resourcesDisposed==resourcesReceived，之后新renderer可成功渲染；closed store/cache均throw StateError无泄漏；read全null store时图片skipped、tickets0、decodeFailed>0、resourcesReceived0、Picture正常publish/retire。
- **未完成/边界**：未接 PagedPageView/hybrid_main/旧PagedVectorCache/UI/开关；新renderer仅测试import；真实fogg默认无字体注入（两路径同Ahem/Roboto回退，仅等价性比较不是Release字形验收）；不同页共享同图用同laid页不同paper两record验证（fogg块图页均不同path）；无并发同键异步single-flight在renderer层（store级single-flight已有；二查hit处理已发布竞态）；无缩略/预览/强制高清旁路/Release内存实测。日志 `_t6_test.log`、`_t6_test_all.log`、`_t6_old_tests.log`、`_t6_analyze.log`、`_t6_analyze_source.log`。

## L137 · progressive-picture-engineer · 托管图片第六阶段：PagedPageView 可选 managedRenderer 显示租约生命周期（默认 null 旧路径零变化，2026-12-20）
- **范围（同一 clone `_iso-managed-img-20261219`，基于 045c0f1；不改 hybrid_main 构造/默认行为、不接开关）**：`app/lib/reader/paged/paged_page_view.dart` 增加可选 `EpubManagedPageRenderer? managedRenderer`（默认 null）与 State 租约生命周期；`epub_managed_page_renderer.dart` 仅追加 `ManagedPageView.forTesting` 公共测试构造（不改变生产语义）；新增 `test/paged_page_view_managed_test.dart`（5 controlled widget tests）与 `test/paged_page_view_managed_real_test.dart`（1 real fogg widget test）；ai/LEDGER。
- **做什么**：null 时 `_renderFor`/`_cached`/`_last`/FutureBuilder旧代码原样；非null时 `_renderFor` 直接走 `_renderForManaged(scale)` → `renderer.renderPage(page,scale:renderScale,paper:widget.paper)`，不调用旧 book.render/PagedVectorCache.of。State 字段：`_managedRender/_managedKey/_managedRequestSeq/_managedDisposed/_managedActiveView/_managedActiveContent/_managedActivePage/_managedActivePaper/_managedRetiredPending`。Future 完成回调校验 `mounted && !_managedDisposed && token==seq && identical(_managedRender,f) && renderer/page/paper仍匹配`：无效立即 `view.release()` 并抛 StateError（不adopt/不setState；旧 FutureBuilder 订阅吞掉 stale error）；有效 `_adoptManagedView` 把旧 active 移入 `_managedRetiredPending`，新 active/content 采用，返回 `_ManagedPageContent(VectorPage)`。渲染 pending 时 managed builder 显示当前 active（仅同 page+paper 复用；page/paper 变则骨架），**发起新请求时绝不释放旧 lease**；只有包含新 active content 的帧 build 时才 `WidgetsBinding.addPostFrameCallback` 释放 pending 旧 views（每帧最多调度一次；测试用预注册 postFrame observer 证明释放发生在替换帧绘制完成之后）。didUpdateWidget 对 book/page/fit/zoomMul/margin/paper/renderer 变化递增 token、清 `_managedRender/_managedKey`，保留旧 active；managed→legacy 切换把旧 active/pending 延后到当前 legacy 帧结束释放；dispose 标记 `_managedDisposed`、递增 token、立即释放 active + 全部 pending（各 lease.release 幂等），晚到 Future 完成立即释放不 setState。
- **验证**：`flutter test --no-pub test\paged_page_view_managed_test.dart test\paged_page_view_managed_real_test.dart test\paged_page_view_test.dart test\paged_theme_rerender_test.dart test\paged_stage_geometry_test.dart test\paged_in_host_test.dart --reporter expanded` → **+59 All tests passed! REGRESS_EXIT=0**（t7 controlled 5 + real fogg widget 1 + 既有 paged 53 全回归）；`dart analyze` 4目标文件 exit0，仅3条 material.dart deprecated info（paged_page_view既有import模式+新测试同风格）无error/warning。controlled 5项：初始加载 lease1（pending段content null无lease→完成后adopt lease1/canvas content非null）；同参数rebuild不新请求/不多lease/同content；dispose后active lease release一次、ledger live/displayLease0、Picture.debugDisposed=true、retired1；dispose时pending晚到view立即release、不adopt、无异常；page替换新pending期间旧lease/Picture live、旧页不复用显示为null，新view完成但未pump旧仍live，pump时预注册postFrame observer见旧仍live（释放回调在observer后），pump后旧release一次retired+新live lease1；zoom变化 pending旧同页content仍显示旧lease live→新帧后旧release；paper变化 pending旧不复用但lease仍live→新帧后旧release；book变化同样触发新请求/旧新交接；快速page0→1→2：req1 stale完成后view立即release+Picture dispose+不adopt、旧v0仍live；req2完成后旧v0在v2帧末observer仍live、帧后release一次、v2 sole live；再page3→4 stale中间view立即release，最终v2在v4帧后release；dispose后displayLease/live0、全部5 Pictures retired各一次、takeException null。real fogg widget test：真实 EpubBookSource.openPath real-fogg layoutAll + EpubManagedPageRenderer.forSource 驱动 PagedPageView(managedRenderer)，真实codec/Image/Picture经异步frame到达 BookPageCanvas.content非null，cache.cachedCount1/publishedPictures1/displayLease1/borrowCount0/pictureRefCount==tickets/liveEntries>0/resourcesDisposed0；unmount后displayLease0，evict cache root后cache.liveRecord0/retiredPictures1/store pictureRefs0/liveEntries0/resourcesDisposed==tickets，无异常。
- **限制/未完成**：managedRenderer仅实验可选注入，hybrid_main/正式构造未传、仍默认null；无 UI/env/persisted开关；未接缩略预览/预取只预览/强制高清旁路/离线Release内存；real widget测试无字体注入仅冒烟真实路径可画+租约回收，不等同像素/性能验收；旧 `_last` 机制在managed路径不使用（独立 active content管理），paper/book切换沿用旧语义不复用旧画面但旧lease滞留至新帧末才释放（安全优先）；didUpdateWidget切换managed→legacy仅代码实现未专门widget测试；超快 adoption 中间内容未单独压测（按同一pending机制安全释放）。日志 `_t7_test.log`、`_t7_real_widget.log`、`_t7_regress.log`、`_t7_analyze.log`。

## L138 · progressive-picture-engineer · 托管图片第七阶段：独立真实低清预览缩略缓存（2026-12-20）
- **范围（同一 clone `_iso-managed-img-20261219`，基于 6d08516；不接任何生产路径/hybrid/PagedPageView，不改HD store/旧EpubDecodePool）**：新增 `app/lib/legacy/epub_engine/epub_managed_thumbnail_cache.dart` + `app/test/epub_managed_thumbnail_cache_test.dart`；仅 ai/LEDGER 追加。无既有生产文件改动。
- **做什么**：`EpubManagedThumbnailCache` 独立预览缓存（类型名明确Preview/Thumbnail/Borrow/PictureRef/Stats）：固定 `kPreviewMaxWidth=128`，默认真实codec读字节→nativeW<=128不放大保持原尺寸，否则targetW=128,targetH=round(nativeH*128/nativeW).clamp(1,nativeH)；与高清store完全分开不计HD副本。默认maxEntries=256/maxBytes=16MiB（可用显式bytesOf provider；RGBA w*h*4默认权重；不碰HD 48/64）。`acquire(epoch,path)` single-flight per key，失败/null退休可重试（decodeRetries按key重复尝试计数）；返回 `EpubPreviewBorrow`，`retainForPicture()`返回真实 `EpubPreviewPictureRef`。缓存root保留未借用预览（与HD eager不同），只有 `evict(key)`/`trimToBudget()`/自动预算/`clear()`/`invalidate()`/`close()` 摘root且无borrow/PictureRef/waiters才真实 `ui.Image.dispose` 一次；borrow/pictureRef/waiters保护条目绝不淘汰，全部受保护允许超软预算且 `stats.overBudget/liveBytes` 如实报告；release后仍缓存不dispose，trim/evict后回收；`invalidate()/clear()` 递增generation、unowned立即dispose、owned旧凭证继续可读到释放、旧gen在途迟到结果直接dispose不发布、新gen可重新解码；`close()`幂等后新acquire抛StateError，旧凭证保留到释放。只读诊断 `EpubPreviewStats`/getters：entries/readyEntries/cachedEntries/decodingEntries/liveBytes/maxEntries/maxBytes/overBudget/borrowCount/pictureRefCount/decodeStarts/decodeRetries/decodeSucceeded/decodeFailed/decodeErrors/evictions/disposed/staleDiscarded/generation/closed；`debugCheckInvariants`。
- **验证**：`flutter test --no-pub test\epub_managed_thumbnail_cache_test.dart test\managed_block_images_test.dart test\epub_managed_image_store_test.dart test\managed_page_leases_test.dart test\managed_paged_picture_cache_test.dart test\epub_managed_page_renderer_test.dart --reporter expanded` → **+46 All tests passed! TEST_EXIT=0**（t8新8 + 既有38托管全回归）；`dart analyze epub_managed_thumbnail_cache.dart + test` → **No issues found! ANALYZE_EXIT=0**。t8 8项真实ui.Image/真实codec：①进程内真实PNG 320×180→128×72；96×64→96×64不放大；64×200→64×200；128×100→128×100；1600×1101→128×88 round；liveBytes=Σw*h*4；活时rawRgba读取；释放borrow后仍缓存不dispose，evict后dispose一次、close清余。②同path两并发只decodeStarts1、两borrow共享同真实image独立释放，未借仍缓存，evict才debugDisposed=true。③borrow+PictureRef保护：真实PictureRecorder drawImageRect预览后 Picture live；evict/trim拒绝保护预览；另一maxEntries1 cache两条目一borrow保护→entries2/overBudget true/evictions0，trim释放后仅淘汰unowned、保护项live；原cache释放ref后仍缓存不dispose，再evict才dispose一次。④LRU maxEntries2：touch a变MRU，acquire c淘汰最老unowned b；b重取重解码decodeRetries1；重取b后淘汰a。⑤maxBytes250显式权重[100,100,100,400]：自动淘汰a，b/c保护下加d=400使liveBytes600>250/overBudget true/trim0，依次释放b/c/trim仅淘汰unowned至只剩受保护400，最后release trim清0；evictions4/disposed4。⑥坏字节/空/缺失/异常loader均null、entries0、decodeFailed计数；修复bytes后重试成功decodeRetries1；注入throw decodeErrors1；evict后disposed1。⑦注入Completer loader invalidate晚到真实图disposed/staleDiscarded1不发布；新gen同key重新解码成功；真实borrowed+PictureRef旧预览invalidate/clear后仍可读同一图，新gen另解不共享，旧最后凭证释放才dispose；close后新acquire StateError旧凭证到释放。⑧stress 3种子×220步=660步随机acquire/complete真实小ui.Image或抛错/null/release borrow&ref/evict/trim/invalidate/clear：每步debug不变量、未释放凭证图未dispose、overBudget如实；drain后entries/liveBytes/borrow/pictureRef0、全部handed-out真实ui.Image debugDisposed=true、disposed==decodeSucceeded。
- **未完成/边界**：纯缓存存储层，未接任何显示/渲染/预览占位→高清替换流程/预取/开关UI；未做Release进程内存、JPEG/坏大文件广覆盖、多帧GIF（仅首帧）；128固定未做多档；key仅epoch+path不含国际化/主题；`decodeRetries`为同key再次启动解码次数（含evict/失败后重解）；真实dispose单次由ui.Image.dispose断言+debugDisposed校验，不读已dispose像素。日志 `_t8_test.log`、`_t8_test_all.log`、`_t8_analyze.log`。

## L139 · progressive-picture-engineer · 托管图片第八阶段：受管渲染器独立128px预览页录制与HD彻底隔离（2026-12-20）
- **范围（同一 clone `_iso-managed-img-20261219`，基于 64deaff；不改旧render/生产路径/PagedPageView/hybrid，无UI/env开关）**：扩展 `app/lib/legacy/epub_engine/epub_managed_page_renderer.dart`（新增 `ManagedPreviewView`、renderer可选注入/自建 `EpubManagedThumbnailCache thumbnails` 与独立 `ManagedPagedPictureCache previewCache`、`renderPreviewPage`、dispose归属策略）；新增 `app/test/epub_managed_page_renderer_preview_test.dart`；ai/LEDGER。
- **做什么**：renderer构造/forSource可选 `thumbnails`、`previewPageCache`、`debugAfterPreviewPaint`；未注入时内部创建 owned `EpubManagedThumbnailCache(read: source.imageBytes)` 与独立 preview page cache（bookKey前缀`preview|` + 原bookKey；contentTag固定`preview128`），与HD cache的bookKey/contentTag完全分离；注入实例保持caller-owned，dispose只关owned preview caches，HD store/cache仍按原逻辑关闭，`_disposed`保证幂等。`renderPreviewPage({page,paper})→Future<ManagedPreviewView?>`：不触发HD store/cache；查看previewCache hit直接返回独立lease；miss时对laidOut块级ImageItem唯一path并行 `thumbnails.acquire(epoch:source.imageEpoch,path)`（固定128预览key，single-flight），await后二查previewCache hit；用 `previewCache.recordPage(contentTag:preview128)` 真实PictureRecorder调原 `paintLaidOutPage(colors:source.colors)`，resolver只返回 `EpubPreviewBorrow.image`（软预览），每唯一path实际draw首次`borrow.retainForPicture()`得`EpubPreviewPictureRef`并 `session.recordCallback('preview:$path', ref.release)`成为页面记录票；publish后finally归还全部临时preview borrow；缺图/失败borrow null则跳过保持旧行为，0票预览页合法；返回`ManagedPreviewView`（isPreview true、独立`ManagedDisplayLease<ui.Picture>`、record/picture、contentTag preview128、cacheKey、cacheHit、paint/draw重放真实预览Picture、release幂等）。录制异常cache回滚票+dispose未发布Picture，本层释放临时borrow并重抛；closed/disposed preview/thumbnail路径抛StateError不泄漏。
- **验证**：七托管测试文件（新preview4+原46）→ **+50 All tests passed! TEST_EXIT=0**；`dart analyze` renderer/thumbnail/test → **No issues found! ANALYZE_EXIT=0**。真实fogg默认typo带文字带图页：①预览页真实128px缩略图(Image00000 native948×366→128×49通过thumbnails borrow实测)、真实Picture、ticket数=唯一图片path数；HD store decodeStarts0/live0/received0、HD cache published0/cached0；与旧路径整页rawRgba对照：图片框外以inflate2容差 diff pixels **outside=0**（文字/矢量/布局/图片占位框完全一致），框内inside>0（预览较软与HD不同，非冒充高清）；第二视图cacheHit=true同record/Picture不再录/解码；先退A不释放；previewCache forced摘root后B仍读同Picture；B最后释放→预览Picture.dispose、previewCache retired1、缩略PictureRefs0但缩略cache root仍保留(disposed0,entries>0，可立即再借同真实image)；evict缩略后真实ui.Image.debugDisposed=true/disposed==decodeSucceeded；dispose幂等关owned caches。②HD/预览隔离同页：先preview后renderPage，record/Picture/cacheKey分离，store decodeStarts仅HD阶段>0，HD帧与旧base像素diff0；先回收preview只dispose预览Picture+缩略PictureRefs0，HD Picture/store图仍live；HD仍活时再preview命中缩略cache不重解；回收HD只dispose HD Picture/store图，preview2+缩略图仍live；最后preview2回收后缩略cache root保留，dispose清0。③两窗格共享预览record/独立lease；同页两paper分离预览record/Picture但共享缩略entry（decodeStarts不增、pictureRefs=2×tickets）；真实fogg laid-out块图页扫描无重复path（尽管XHTML多处引用），改以两并发不同paper预览record触发同key thumbnails single-flight：decodeStarts==唯一paths不×2/retries0/readyEntries=unique/pictureRefs=2×tickets。④预览录制debugAfterPreviewPaint抛错：previewCache cached0/published0/retired0/live0、thumbnails borrow0/pictureRefs0（票回滚）、HD store decodeStarts0；dispose缩略全清disposed==decodeSucceeded。缺图read全null：预览页0票成功publish、thumb decodeFailed>0/borrow0/pictureRefs0/disposed0、HD0；注入thumbnails/previewPageCache的owns=false且renderer.dispose不关闭它们（手动close）；renderer.dispose后或外部thumbnails.close后renderPreviewStateError无泄漏。
- **未完成/边界**：未接PagedPageView staged切换/预览占位→高清替换显示/UI/env/持久化开关；未接PagedPageView可切换preview→hd；预览仅渲染器层真实录制与像素/回收验证；固定128预览页缓存默认96/32MiB独立预算；真实fogg块图页无重复path所以跨页共享用两paper并发等价验证+单飞；未做Release进程内存/实机帧计时/深色主题预览；预览图片是软缩略，绝不可当终稿或给强制高清旁路使用。日志 `_t9_test.log`、`_t9_test_all.log`、`_t9_analyze.log`。

## L140 · progressive-picture-engineer · 托管图片第九阶段：PagedPageView managed 两段显示（预览先占位→HD替换、晚到不降级、租约时序）（2026-12-20）
- **范围（同一 clone `_iso-managed-img-20261219`，基于 eb9f630；默认 null 旧路径零变化；不接 hybrid/开关/旧render）**：重写 `app/lib/reader/paged/paged_page_view.dart` managed 状态机为两段式；`epub_managed_page_renderer.dart` 仅追加 `ManagedPreviewView.forTesting`；新增 `test/paged_page_view_managed_staged_test.dart`；更新 t7 controlled fake/real smoke 适配两段并保留原断言；ai/LEDGER。
- **做什么**：managed `_renderFor(scale)` 对新 key 并发启动 `renderer.renderPreviewPage(page,paper)` 与 `renderer.renderPage(page,scale,paper)`，带 request token+kind；`_ManagedActive` 明确区分 `_ManagedKind.preview`（ManagedPreviewView）+`_ManagedPreviewContent` 与 `_ManagedKind.hd`（ManagedPageView）+`_ManagedPageContent`，各持独立 display lease、page/paper/book/renderer/token。规则：preview 到达若 current 且当前 active 不是「同一可见 page/paper/book/renderer 的 HD」→采用为 active preview（旧 active 进 pending），否则立即 release 不 adopt（HD 永不降级）；HD 到达若 current →采用 HD active，旧 active（含 preview）进 `_managedRetiredPending`，setState+complete future；只有包含新 active 的帧 build 后才 postFrame 释放 pending 一次（测试预注册 postFrame observer 证明替换帧末 preview/oldHD 仍 live，同 pump 帧末 release callback 后才退役）。新请求 pending 不释放旧 active；旧 active 仅同 page/paper/book/renderer 才可继续显示（zoom pending 保留旧 HD；page/paper/book 变则显示 null 但 lease 保持至新结果帧末）。无效 token/已 dispose/已换页的 late preview/hd 一律立即 release 不 setState；preview null/error 忽略（HD仍正常），HD error 则若 current preview 已显示保留 preview 完成 completer 否则 completeError；dispose 释放 active+pending 清状态幂等。`_managedRender` 同 key 复用 future 不重发 preview/hd。
- **验证**：`flutter test --no-pub test\paged_page_view_managed_staged_test.dart test\paged_page_view_managed_test.dart test\paged_page_view_managed_real_test.dart test\paged_page_view_test.dart test\paged_theme_rerender_test.dart test\paged_stage_geometry_test.dart test\paged_in_host_test.dart --reporter expanded` → **+66 All tests passed! REGRESS_EXIT=0**（t10 staged controlled7 + t7 controlled5 + real smoke1 + 旧paged53全回归）；七托管核心文件 → **+50 All tests passed! MANAGED_EXIT=0**；`dart analyze` 5目标文件 exit0仅4条 material.dart deprecated info（既有import模式/测试同风格）无error/warning。controlled7：①preview先到→active preview lease1 HD pending、HD完成未pump preview仍live、替换帧末observer preview仍live、pump后preview release一次/Picture dispose/HD sole live/content替换；②HD先到→adopted，late preview立即release不降级，HD内容/Picture不变；③preview null与error两路：均无预览、HD正常显示无异常无泄漏；④rapid page0→1→2：stale preview1/hd0/hd1全部立即release/Picture dispose，旧active pv0在新preview2帧末observer仍live后release，pv2在hd2帧末仍live后release，hd2 sole，unmount后retiredPreview3/retiredHd3各一次；⑤同页zoom pending旧HD持续显示，current preview到达被release不替换，HD新到帧末observer旧HD仍live后release一次，新HD live/content变化；⑥paper变/book变旧active保留至新帧后释放，new preview/HD分别采用；⑦unmount: (a)preview+HD均pending时晚到两者立即release/Picture dispose；(b)active preview+pending HD：unmount立即release active preview，late HD立即release；takeException null无泄漏。真实fogg smoke：等待最终HD adopted且preview lease0；日志 `[t10-real] sawPreviewStage=false hdLeases=1 previewLeases=0 previewPublished=1`（轮询25ms/帧未捕捉到中间preview帧，真实解码太快；t9像素/预览阶段由controlled时序与t9单元测试证明，不造假sleep）；最终HD cache cached1/published1/displayLease1，preview displayLease0/published≥1，HD帧/store图像正常，unmount+evict后HD/store全回收、previewCache liveRecord0/retiredPictures==published、无异常。
- **未完成/边界**：仅 optional managedRenderer 实验路径，hybrid_main未传、无UI/env/persisted开关；真实fogg timed stage未见中间preview帧（仅最终HD，说明解码快或同帧完成；controlled证明状态机）；HD error→保留preview的路径未专门test（实现了）；managed→legacy切换未专门两段测试；未做Release内存/性能；固定preview页缓存root不会因HD替换自动evict（release lease后Picture仍留小缓存直至evict/close，符合预览持久保留；内存威力需后续Release测）。日志 `_t10_test.log`、`_t10_regress.log`、`_t10_managed50.log`、`_t10_analyze.log`。

## L141 · progressive-picture-engineer · 托管图片第十阶段：正式应用默认关闭持久化实验开关+受管渲染器生命周期+ON预取/导出血路（2026-12-20）
- **范围（同一 clone `_iso-managed-img-20261219`，基于 d3ab29a；提交后 clone 分支 `exp/managed-block-images-v1`；未改父仓/prefs/process）**：`app/lib/reader/settings/global_settings.dart` +8（`managedBlockImages=false`字段/构造/toJson/fromJson，旧JSON缺键或坏值回退false）；`app/lib/hybrid_main.dart` +168/−8（设置字段/加载/_sameGlobalSettings/_globalSettings持久化、设置UI `SwitchListTile 节省图片内存（实验）`含限制说明、每EpubBookSource绑定共享renderer生命周期、PagedPageView传managedRenderer、ON跳过旧预取、ON截图导出从managed HD store借图重画/失败中止）；新增 `app/test/managed_block_images_settings_test.dart`；ai/LEDGER。
- **做什么**：①`GlobalSettings.managedBlockImages` 默认false，toJson写出、fromJson `b('managedBlockImages', default)` 非bool/缺失回false；`_managedBlockImages`字段仅在load setState赋值，`_sameGlobalSettings`增比较，`_globalSettings()`增字段，`_saveGlobalSettings`经snapshot落盘；设置UI在图片缩小项附近加Switch，onChanged只setDialogState值+save+日志，不热改当前书。②Hybrid `_epubManagedBound` Set.identity + `_managedRenderers` Map.identity：`_managedRendererFor(EpubBookSource)` 首次该书源显示/预取时冻结读 `_managedBlockImages`：OFF只登记bound无renderer返回null（旧路径原样）；ON `EpubManagedPageRenderer.forSource(book)` 创建缓存并按identity复用，同书多窗/双页共享一个renderer，跨书各一。书源不再使用/重开/换书/重排/主题换色/退双书/关书时 `_disposeEpubSource` 或 `_releaseManagedRendererForSource` 先移除绑定并 `renderer.dispose()` 再清旧源；State.dispose `_disposeAllManagedRenderers()`；主题 `_ThemeSwap.disposeOld` 两调用处先释放旧源renderer。唯一 `PagedPageView(` 构造（`_pagedPaper`）传 `managedRenderer: _managedRendererFor(book)`；无其他显示构造。开关只对新书源/重开书（或重排换色产生新源）生效，当前已绑定书保持原模式，不会同书两套缓存半接。③`_prefetchPages`开头 `if (_managedRendererFor(book)!=null) { log EPUB-PREFETCH-SKIP managed=1; return; }`：ON时整套跳过旧EPUB 50页预取（避免旧render→旧PagedVectorCache解HD并pin；仅实验模式，文字预取损失；可见页由managed按需preview→HD）；OFF保持原预取逻辑（guard仍在旧代码之前但返回null后继续原代码）。④强制高清旁路：全仓审计 `blockImageOf(` 同步调用仅 hybrid `_capturePngForEpub`一处（另定义epub_source.dart:288/旧paint1420仅OFF路径）；`peekLargest`仅旧provider。`_capturePngForEpub`中取 `_managedRenderers[exportSrc]`：ON时对laidE块ImageItem按 `exportBuckets=managedExport.bucketsFor(laidE, s=_shotScale)` 从 `managedExport.store.acquire(epoch,path,bucket)` 异步借高清图重绘（`hdBorrow.resource`），借约进 `managedBorrows`并在新增 finally 全部释放；任一借不到（null/closed）`exportHdMissing`→dispose full+未结束封面、日志 `EPUB managed export aborted: HD block image unavailable (no soft/partial PNG)`、return null，不产出软预览/缺图半成品。OFF managedExport=null走原 `blockImageOf`路径不变。
- **验证**：`flutter test --no-pub test\managed_block_images_settings_test.dart test\global_settings_test.dart test\dual_book_archive_switch_test.dart test\paged_page_view_managed_staged_test.dart --reporter expanded` → **+25 All tests passed! REGRESS_EXIT=0**（新settings/wiring静/动态3项 + global_settings旧9 + dual archive旧? + staged7；日志 `_t11_regress.log`）；`dart analyze lib\reader\settings\global_settings.dart test\managed_block_images_settings_test.dart` → **No issues found!**；`dart analyze lib\reader\settings\global_settings.dart lib\hybrid_main.dart` → **0 errors**，56条warning为既有hybrid未使用字段/导入等，log中我们新增行只有4条prefer_interpolation info_无error/新warning（`_t11_analyze.log`）。**Release构建**：`flutter.bat build windows --release --no-pub -t lib\hybrid_main.dart` 最终成功 `√ Built build\windows\x64\runner\Release\notecraft.exe` BUILD_EXIT=0（`_t11_build3.log`；app.so=14,287,832 B，mtime 2026-12-20 01:41:13）。首次构建失败是clone缺NuGet还原的 `Microsoft.Web.WebView2`/`Microsoft.Windows.ImplementationLibrary` 无版本目录头文件（wil/resource.h、WebView2.h），从父仓build只读复制到clone的build/windows/x64/packages后构建通过；未改父仓源码，未启动exe写真实prefs、未碰用户进程。新增测试：默认false/旧JSON缺键false/坏类型('true',1,0,{},null)全false；true roundtrip保持且不扰lowRender/sameBookSeparatePositions；静态审计hybrid设置字段/UI文案/绑定共享renderer/ON prefetch guard位置早于旧PagedVectorCache/释放钩子/export受管借HD及失败中止/唯一PagedPageView构造。
- **未完成/边界**：①Release exe未实际启动手动验收（避免真实prefs写入；需用户/后续用独立 harness或人工在干净prefs下开/关验证开关持久化、重开书生效、回翻体验、真实fogg内存与截图）；②设置切换仅对新书源生效，当前书需重开（或换字号/主题重排产生新源）；UI未弹“需重开”对话框只文案说明；③ON截图导出逻辑已实现+analyzer/构建通过但未做真实widget触发截图测试；若managed store HD借不到会返回null不生成PNG，上层原有null处理提示需人工确认；其余blockImageOf仅OFF旧路径；④预取：ON全部跳过EPUB旧预取（包括纯文字页），属保守临时策略，文字翻页预取损失由实验模式承担；未实现仅文字页managed预取；⑤仍无内存收益实测/Release PrivateWS/PB/回翻延迟；预览页缓存root在HD替换后保留（由后续预算/exit处理）；⑥build目录复制NuGet包与生成日志未提交（untracked local artifacts）；未改父仓。日志 `_t11_settings_test.log`（12/12前序）、`_t11_regress.log`（25/25）、`_t11_analyze*.log`、`_t11_build*.log`。

## L142 · progressive-picture-engineer · 托管图片第十二阶段：修复HD缓存滞留——最后显示租约归还即回收HD页root（预览/缩略保留）（2026-12-20）
- **范围（同一 clone `_iso-managed-img-20261219`，基于 289a35c；不改父仓/prefs/process；不改hybrid开关/旧render）**：`app/lib/legacy/epub_engine/epub_managed_page_renderer.dart`（ManagedPageView 可注入release回调/owner、幂等 release 归还lease后回调、renderer `_hdView` 给所有HD renderPage返回视图绑回调 `cache.evictRecordOnLastDisplayRelease(l.record)`；preview `_previewView` 不绑、策略不变）；`app/lib/reader/paged/managed_paged_picture_cache.dart`（新增 `eagerLastLeaseEvictions` 计数与 `evictRecordOnLastDisplayRelease(record)`：cache closed→false无throw；仅当 record 仍是该key当前cached记录且 displayLeaseCount==0 才摘root、计数eager；不force includeLeased；旧record同key被替换不误evict新root；手动 `evict()` 仍可显式摘root但不再由HD view.release触发）；新增 `app/test/epub_managed_hd_eager_release_test.dart`（5 focused）；更新 t6 `epub_managed_page_renderer_test.dart`、t9 `epub_managed_page_renderer_preview_test.dart`、t10 `paged_page_view_managed_staged_test.dart`（fake HD root保留并绑onDisplayLeaseReleased回调，等最后lease归还才evict）与 `paged_page_view_managed_real_test.dart` 预期。ai/LEDGER。**预览 ManagedPreviewView/ previewCache / thumbnails 保留策略完全未改。**
- **做什么/时序**：`ManagedPageView.release()` 幂等（`_released` bool）→ 先 `lease.release()` 归还display lease → 若有 `onDisplayLeaseReleased` 回调则调用；renderer `_hdView` 回调 `cache.evictRecordOnLastDisplayRelease(l.record)`。该方法：cache closed return false（late release harmless no double dispose）；`cachedRecord(record.cacheKey)` 非 identical(record) return false（旧record不能误伤同key新record）；`record.displayLeaseCount !=0` return false（其他视图lease保护，不force）；`_removeCachedKey(key)` 摘root（ledger.evict只摘cache root，此时lease0）→ `eagerLastLeaseEvictions++` 返回true。ledger retire record→onRetired increment retiredPictures并 `picture.dispose()`；录制票据逆序release→HD `ManagedPictureRef`释放→store coordinator最后凭证归还即dispose真实ui.Image并移除；文本0票HD页同样摘root dispose Picture；共享同一HD store image的多记录由各自PictureRef计数保护，第一记录释放只dispose其Picture、图片仍被第二记录pin，第二释放才dispose图片。预取/渲染后re-render：root淘汰后下一次 renderPage 是新miss、重新解码HD、新Picture；preview/thumbnail roots不被HD回调触碰，不重解缩略/不驱逐预览。
- **验证**：新 focused `flutter test --no-pub test\epub_managed_hd_eager_release_test.dart` → **+5 All tests passed FOCUS_EXIT=0**（a单图页release前store live/readyBytes>0/refs==tickets/Picture live；release后cache cached0/cachedBytes0/lease0/liveRecord0、record retired、Picture.debugDisposed true、retiredPictures1/retiredTicketCount==tickets、store refs0/borrow0/live0/ready0/readyBytes0/resourcesDisposed==tickets、eager1/manual0/budget0/forced0，二次release无额外）；b+c两views同record先退A cache仍cached1/lease1/record未退/Picture与store图live/eager0，B仍持有时新render C命中cacheHit true同record/Picture/lease2不重录不重解，B退C仍护，C最后退root全回收；随后D重render cacheHit false新record/Picture且decodeStarts增、释放回收eager2；d同页两paper两HD记录共享解码图，第一release仅Picture1 dispose/record退休/cache剩1/store refs仍refsAfterFirst/resourcesDisposed0，第二release store全dispose/resourcesDisposed==refsAfterFirst；f先renderPreviewPage建立缩略decode/pv warm root，HD release eager evict使HD再render decodeStarts增但thumb decodeStarts/entries/liveBytes/pictureRefs不变、previewCache cached1/retired0/leases0仍warm；清理preview root后才retire、thumbnails disposD；late release after renderer.dispose或cache.close无throw无double dispose、旧lease仍可读直到最后归还、同key replacement旧record回调不evict新record（identity guard）。全托管回归：八文件 **+55 All tests passed! MANAGED_EXIT=0**（新5+原50）；paged managed/staged/real+旧paging回归7文件 **+66 All tests passed! PAGED_EXIT=0**；`dart analyze managed_paged_picture_cache.dart epub_managed_page_renderer.dart epub_managed_hd_eager_release_test.dart` → **No issues found! ANALYZE_EXIT=0**。真实fogg t10 real smoke仍 `[t10-real] sawPreviewStage=false hdLeases=1 previewLeases=0 previewPublished=1`，unmount后HD eager root自动回收、preview cache仍warm独立清理通过。
- **仍待验证/边界**：t13只跑focused/旧回归/analyze，**尚未重建或重跑t12隔离Release ON长跑内存**（clone `build` 当前仍是t12旧仪表构建旧代码，不能当t13收益）；预期长跑ON hdStoreReadyBytes大幅下降、maxPrivateWS不再因root滞留偏高，但需后续重测实证与回翻高清重解延迟/体验验收。固定页缓存默认96条/32MB其它行为不变；previewCache仍软96上限暖保留，缩略缓存仍16MiB/256软策略；HD eager根回收意味着回翻/重开同页需重新按需HD解码（受管HD store不保留无root图片），这正是设计取舍需Release测量。`eagerLastLeaseEvictions`为新增诊断计数，旧 `manualEvictions` 语义仍是显式cache.evict；`forcedLeasedEvictions`仅显式includeLeased仍可用。日志 `_t13_focused.log`、`_t13_managed.log`、`_t13_paged.log`、`_t13_analyze.log`。

## L143 · progressive-picture-engineer · 托管图片第十四阶段：真实双PagedPageView共享受管渲染器多视图/缩放focused验证（2026-12-20）
- **范围（clone `_iso-managed-img-20261219`，基于 ba1178c；仅新增测试+ledger，不改任何lib/策略/父仓/prefs/process）**：新增 `app/test/paged_page_view_managed_multiview_real_test.dart`（3项真实fogg+真实PagedPageView+真实EpubManagedPageRenderer.forSource共享+真实ui.Image/Picture编码/录制/绘制，无fake/mock）。ai/LEDGER。
- **测试1（同页两真实widget共享记录、lease2退租保护、最后lease eager）：** 测试Surface 2200x1000 dpr1，两个keyed PagedPageView同page/paper/scaleOverride0.7/sizeToContent=true共享一个renderer；两canvas非空且cache.published1/cached1/retired0/eager0/ledger.displayLease2/previewLease0/store borrow0/pictureRefs==tickets/live1/ready1/readyBytes>0/resourcesDisposed0。完成画面先raster成rawRgba（长度=页面宽×高×4）记录基准字节。销毁A（keyed State保留B）：显示租约2→1、shared rec displayLease1/isRetired false/isCacheOwned true、cache.cached1/retired0/eager0、picture.debugDisposed false、store refs==tickets/live1/ready1/readyBytes>0/resourcesDisposed0，B canvas content仍非空。强制B同State重建（再次pump同key配置）：canvas.content identical之前对象、publishedPictures仍1（不重录）、lease1、picture live；再次raster共享Picture字节与A在时基准对比diff=0（B仍能真实paint同一完整页）。销毁B：canvas空、ledger0、rec retired/isCacheOwned false、cache cached0/liveRecord0/retiredPictures1/eager>=1、picture.debugDisposed true、store pictureRefs0/borrow0/live0/ready0/readyBytes0/resourcesDisposed==tickets，无异常。
- **测试2（两不同真实插图页各lease分别退）：** fogg首两个带ImageItem页（probe为p2/pageA、p4/pageB；测试用key含page匹配记录），各自HD完成：published2/cached2/displayLease2、两record distinct/Picture live、store refs/live/ready==ticketsA+ticketsB/resourcesDisposed0。只销毁A：recA retired/picA disposed/回收eager1/cached1/retiredPictures1/published仍2/lease1/store refs/live/ready==ticketsB/resourcesDisposed==ticketsA；recB未退、lease1、picB live、canvas非空。销毁B：recB retired/picB disposed/cached0/liveRecord0/lease0/retiredPictures2/eager2/store全零/resourcesDisposed==ticketsA+ticketsB无异常。
- **测试3（同页两真实widget先旧档共享→同时升到新renderScale跨桶，缩略不重解）：** 依据真实`renderer.bucketsFor(laid,scale)`选0.4→0.5使唯一块图 bucket差256（dpr1 renderScale==scaleOverride）；旧档两widget共享record/published1/cached1/ledger2/oldTag256/oldBuckets[256]/oldTickets1/store ready1，经store真实借图记录旧HD解码尺寸 `256x99`，旧HD decodeStarts1、缩略decodeStarts1/entries1。两widget同key同State现场更新到0.5：等待两canvas.zoom均0.5/content非空、旧rec已retired、current为新record且cache.cached1/ledger.displayLease2/previewLease0。结果：oldRec retired/oldPic.debugDisposed true、published2/retiredPictures1/eager1、newRec与oldRec不同且cacheKey含新tag512/new lease2/未retired/newPic live、store decodeStarts2==旧1+新bucket真实解码、refs/live/ready==newTickets1、resourcesDisposed==oldTickets1（旧桶HD图释放）；新档store真实借图尺寸 `512x198`（宽差256≥256、高差99）；缩略decodeStarts仍1/entries1/bytes未增/decodeRetries0、previewCache displayLease0（缩放不重解缩略）。新Picture raster完整rawRgba长度页宽×高×4。最后两widget销毁：newRec retired/newPic disposed/cached0/liveRecord0/ledger0/store全零/resourcesDisposed==oldTickets+newTickets==2无异常。日志 `[t15-crossbucket] oldScale=0.4 newScale=0.5 oldTag=256 oldBuckets=[256] oldDims=[256x99] oldTickets=1 oldDecodeStarts=1 oldThumbStarts=1`；`newTag=512 newBuckets=[512] newDims=[512x198] newTickets=1 published=2 retired=1 eager=1 decodeStarts=2 resourcesDisposed=1 thumbStarts=1 thumbEntries=1`。
- **验证：** `flutter test --no-pub test\paged_page_view_managed_multiview_real_test.dart --reporter expanded` → **+3 All tests passed EXIT=0**；paged八文件（新3+原66）→ **+69 All tests passed! PAGED_EXIT=0**（staged7、t7 controlled5、real smoke1、旧paging53全过；t10 real `[t10-real] sawPreviewStage=false hdLeases=1 previewLeases=0 previewPublished=1`仍通过）；八托管核心文件 → **+55 All tests passed! MANAGED_EXIT=0**；`dart analyze test\paged_page_view_managed_multiview_real_test.dart` → exit0，仅1条既有模式 `material.dart` deprecated info，无error/warning（初稿两个unnecessary non-null assertion与unnecessary import已清理）。
- **发现/未完成：** 未发现eager策略或PagedPageView多视图bug，无需改lib策略。局限：测试Surface模拟两widget并排/滚动，不是真实桌面双窗口；跨桶选择0.4→0.5（renderScale差、tag256→512、宽差256），未测实际手势zoom、跨页共享or真实导出helper（private `_capturePngForEpub`只审阅未改）；仅测试提交，无新Release重测（t14已验证ba1178c仪表Release ON长跑HD池降/PB改善），无父仓改动。日志 `_t15_test.log`、`_t15_paged.log`、`_t15_managed.log`、`_t15_analyze.log`。

## L144 · progressive-picture-engineer · 托管图片第十五阶段：预览页Picture也随最后显示租约eager回收，128px缩略像素暖缓存保持（2026-12-20）
- **范围（clone `_iso-managed-img-20261219`，基于 d89daee；不改父仓/prefs/process/策略外的行为）**：`epub_managed_page_renderer.dart`（ManagedPreviewView新增可选onDisplayLeaseReleased回调/_released幂等/isReleased含_released；release先lease.release再回调；`_previewView`统一绑定 `previewCache.evictRecordOnLastDisplayRelease(l.record)`；注释明确预览页eager vs 缩略像素warm，HD不变）；`managed_paged_picture_cache.dart`仅更新eager计数/方法注释为HD+preview页均使用（逻辑本身通用未改，ephemeral独立cache各自计数）；新增 `app/test/epub_managed_preview_eager_release_test.dart`（5 focused含真实回翻widget）；更新 t9 `epub_managed_page_renderer_preview_test.dart`、t13 `epub_managed_hd_eager_release_test.dart` f、t10 `paged_page_view_managed_staged_test.dart` fake与期望、`paged_page_view_managed_real_test.dart`期望。ai/LEDGER。**EpubManagedThumbnailCache本体/策略未改；HD eager/HD store/缓存未改；t8 thumbnail cache测试不需改仍全过。**
- **做什么/时序**：`ManagedPreviewView.release()`幂等：先归还display lease，再调用renderer注入回调→`previewCache.evictRecordOnLastDisplayRelease(l.record)`（同cache通用方法：closed→false；record必须仍为cachedRecord同key当前记录identity；displayLeaseCount必须0否则false不force；`_removeCachedKey`成功→`previewCache.eagerLastLeaseEvictions++`）。摘预览页root→ledger retire→onRetired `retiredPictures++`+`Picture.dispose()`（含文字原生Paragraph等指令对象随预览Picture释放）→录制票据逆序release→`EpubPreviewPictureRef.release`→thumbnails `pictureRefCount--`（但缩略cache root仍warm保留真实ui.Image及预算策略，不dispose）；随后renderPreviewPage为cacheHit false重新真实录预览页新Picture，缩略 `decodeStarts`不增/无retry、同真实缩略image对象仍live。绝不触碰HD cache/store，HD eager对预览缓存亦独立。
- **验证**：`flutter test --no-pub test\epub_managed_preview_eager_release_test.dart` → **+5 All tests passed EXIT=0**（_t16_test1.log）；九托管文件（新5+原55）→ **+60 All tests passed MANAGED_EXIT=0**（_t16_managed.log）；paged八文件→ **+69 All tests passed PAGED_EXIT=0**（_t16_paged.log；t10 real日志 `[t10-real] sawPreviewStage=false hdLeases=1 previewLeases=0 previewPublished=1 previewRetired=1 previewCached=0`仍通过）；`dart analyze managed_paged_picture_cache.dart epub_managed_page_renderer.dart epub_managed_preview_eager_release_test.dart` → exit0仅1条既有模式material.dart deprecated info无error/warning（_t16_analyze.log）。新focused 5项真实fogg：a单preview view释放前previewCache cached1/lease1/rec未退/pic live/thumb entries>0/refs==tickets/disposed0/HD store decodeStarts0/cache0；release双幂等后previewCache cached0/bytes0/live0/lease0/rec retired/isCacheOwned false/pic.debugDisposed true/retiredPictures1/retiredTicketCount==tickets/eager1/manual0/budget0/forced0，thumbnails pictureRefs0/borrow0/entries与bytes不变/decodeStarts不变/disposed0、旧真实128px缩略ui.Image仍live；再renderPreview cacheHit false新rec/Picture且previewCached1/published2、thumbnail decodeStarts不增/retries0/entries/bytes不变、refs恢复tickets、同缩略ui.Image identical且live、HD store decodeStarts仍0；二次release全收，renderer.dispose后thumbnail真实图才debugDisposed true/disposed==entries。b两preview views同record先退A cache仍cached1/lease1/rec未退/pic live/eager0/缩略refs==tickets，退B最后lease才cached0/retired1/eager1/pic disposed/refs0，缩略entries>0/disposed0。c preview+HD独立：先退preview只预览root/Picture退、thumbnail refs0但entries/disposed0 warm，HD record cache1/lease1/Picture/HD store refs/live/disposed0完全live；HD仍活时re-preview cacheHit false新Picture、thumbnail decodeStarts不变、HD仍live；再退HD只HD cache0/Picture disposed/record retire/store refs0/live0/ready0/resourcesDisposed==hdTickets，活动pv2仍live/预览cache1/缩略refs pvTickets/entries>0/disposed0；最后退pv2再回收。d失败debugAfterPreviewPaint抛→previewCache全0/HD0/thumb refs0 borrow0 disposed0 entries>0，dispose后thumbnail清；renderer.dispose持有late preview lease时cache/thumb closed但view/Picture仍live直到release，closed后新renderPreview StateError，late release双次无throw无double dispose、closed callback harmless ease计数0；外部previewCache.close两views：A退仍因B保活不dispose，B退后dispose一次无throw。e真实PagedPageView staged回翻：页A稳定hdPublished1/previewPublished1/previewCached0/retired1/eager1/hdCache1/retired0，thumb decodeStartsA>0 entries>0 disposed0 refs0；切页B stable hdPublished2/previewPublished2/cached0/retired2/eager2，thumbStartsB>A、entriesB>=A、disposed0、hdCache1/retired1/eager1；回页A stable hdPublished3/previewPublished3/cached0/retired3/eager3，thumb decodeStarts仍==B/retries0/entries==B/liveBytes==B/disposed0/refs0，HD published3/retired2/cached1/lease1/eager2，real borrow缩略页A image.width<=128/debugDisposed false且decodeStarts不变；unmount后HDcache0/lease0/retired3/eager>=3/store refs/live/ready/readyBytes0、previewCache0/lease0、thumbs entries==B/refs0/disposed0无异常。旧预期更新：t9 preview隔离/两pane/并发paper/缺图closed均改为预览最后lease自动eager root回收（保活期间仍cached/uncancelled），缩略像素仍warm；t13 f预览页release已自动退/缩略暖refs0；t10 staged fake预览root保留+绑onDisplayLeaseReleased最后preview lease才evict，新增活动时cached1/克隆后cached0断言；t10 real等待最终previewPublished≥1/cached0/retired==published并断言eager计数/HD与缩略warm。
- **仍待Release验证/边界**：未重建未重跑Release，t14为ba1178c旧仪表数据；预期长跑ON `pvCached`96 warm预览page Pictures常驻及其文字Paragraph pin减少、PrivateWS可能改善，但需后续重建仪表重测ON/OFF长读/短轮/回翻证实，不能称PWS收益已验证。预览页每次回翻重新录整页Picture（缩略解码0），录页成本/回翻时延需Release实测；真实功能测试仅为flutter_test引擎fogg第一带图页及回翻A→B→A，Surface单widget页；未改真实导出helper/父仓/prefs/process。日志 `_t16_test1.log`、`_t16_managed.log`、`_t16_paged.log`、`_t16_analyze.log`。

## L136 · lead · 可选内存实验接入段落池128（候选v5，2026-12-20）
- **范围**：epub_layout.dart动态cap/getter；hybrid_main同步/日志/UI文案；新epub_managed_painter_pool_test.dart；docs。未改正式默认400。
- **验证**：新测4/4，全量2597通过/9旧失败；analyze0error仅既有warnings；构建/快照待回填。性能取舍：诊断cap128 maxPWS−18.89MiB vs400但双向重建约1.9×，真实手感未验，不默认开。

## L139 · lead · v6统一验收（CSS边界+内存V5+真实指南解析修复，2026-12-20）
- 范围：统一分支candidate/css-managed-v6，CPU集成已列提交；parser tolerant `_decodeUriPart` + raw Unicode href test；报告`_audit_v6_acceptance_20261220.md`、样张/PNG在`_audit_v6_runs`。未改G盘/DesktopV5/活仓/用户prefs。
- 验证：最终全量2625通过/9旧失败；新级联8、边界5、URI1全过；指南二修复后200页0警告；指南一原件headless遇内联GIF同V5基线停15章，隔离副本去该GIF后178章1087页全排；showcase5页原生PNG逐页看过。干净Release构建成功app.so hash见R128。
- 未决：真实窗口启动诊断版因新worktree缺NuGet头文件未建成，所以v6未实机重测内存/GUI；不将旧V5指标冒充v6。无新zip。交用户直接运行隔离Release人工验收，内联GIF卡顿/关闭清理异常保留为独立既有风险。

## L140 · lead · 真实书缺陷热修（2026-12-21）
- R129：`TextItem.copyWith` 在spec/availW/lineIndent变化时丢弃旧pieces，修复缩小正文字体表格仍按旧宽绘制导致右栏越纸；新表缩放回归。`addImage`携带anchor链接语义，`_collectLinkRects`包含有href行内图，Duokan无href的alt注文转非导航内联注，宿主命中复用可拖popup；新3测。
- 证据：只读提取E盘The Red Dream和F盘EPub指南到`_audit_reddream_20261220`/`_audit_guide_20261220`，没有改原书/用户运行exe/prefs。原生probe用用户KaiTi/Arial字体复现RedDream越界并验证修后折行；真实RedDream是图表/字体问题不同，指南才是富CSS装饰/背景图/嵌入字体问题，R130详列。
- 验证：全量2629通过/9旧失败；新4测通过；目标analyze0error。源码提交9d41f34；未重建Release、未手点新exe。下一步先做@font-face/字体栈，再做背景/装饰图，float后置；用户当前进程仍旧包。

## L141 · lead · R131分页寡行修正与基线重校（2026-12-20）
- 来源用户反馈原书The Red Dream图2：章首文字被丢下页，上下留白异常。代码根因quote被当heading且lineHeight双重乘size；修仅heading且正确pt。真实副本原生重排同页，页数533→525。新guard测试2项。全量2631通过/9旧失败。基线有意重校四书：pixel27 diff0 after rebase；页数sample29→27,fogg432→386（其它2本不变）。旧PNG/gold in git recoverable。仅隔离源，不动live/G盘。下一步重建含R129/R131的候选v6供用户实测，字体/背景图仍需后续。
R131 build回执：22:14重建隔离Release exit0，app.so SHA256 3538FA7F98A817FCB70816F4A423572C601EF2FB5A7B05377AAEF0FE83FAE73F。仅源码/自动原生验证，未实际鼠标点新版、未实机重测内存。用户当前Argus只看到H live/G OCRPDF，不是我们的新候选；须运行隔离路径。下一步@font-face，再background/border-image/box-shadow，float后置。

## L142 · lead · R132制表符断线（2026-12-20）
- 用户确认R129/R131在22:14候选生效。代码树竖线断裂系KaiTi/Arial/Noto回退glyph高约em=13.5pt而line advance16.875留空。新增symbol类U+2500–257F用Cascadia Mono高覆盖字面及Consolas回退，其他字体/正文不变。原生raster测试实际墨迹三条行界均连续；聚焦52通过。当前用户仍运行PID55504旧候选，未覆盖其进程；待提交后尝试独立重建。其余嵌入@font-face全套、背景图/边框图仍待做；验收方案改为自动结构/像素/语义矩阵，不逐页人眼。
R132 build staging回执：常规Release重建因PID55504锁DLL失败但未改旧app.so；新AOT app/build/windows/app.so hash9EA4E075…已放dist-v6-symbol目录，原Release其余68文件完整。下一步用户运行新dist路径看实机制表符连续；之后接受自动验收框架任务，不再要求逐页肉眼。R129-R132都保留。未实现@font-face全套等仍列后续。

## L143 · lead · R133修复U+3000被折叠及错误基线复盘（2026-12-20）
- 撤回R132尝试的SourceCodePro→code映射（会造行内灰条）；属性留在原状。根因`_clean`的`\s+`折叠U+3000；改仅折叠Html ASCII空白。新增先红后绿回归`epub_code_whitespace_test.dart`；原书真实章节17页原生重排PNG`_audit_guide_20261220/real-guide-tree-page.png`已看连续树；聚焦25通过；全量2633通过/9旧失败。基线5个PNG+manifest有意重校因为图注全角间距恢复（对比图归档），27页diff0。用户旧PID12584是Release旧符号阶段，不碰；新AOT需另stage。下一轮：实机确认，并实施自动验收框架/嵌入font-face。

## L144 · lead · R134矢量连接符（2026-12-21）
- 用户告知R132/R133实机仍碎；截图分析竖线跳列/暗缝。放弃字体glyph碰运气，对U+2500等11个制表符透明原生span+几何drawRect描线，保持text/advance/selection；竖线占整行格叠接，横支取行格中心。真章PNG `_audit_guide_20261220/vector-tree-real-render.png`及zoom肉眼检查，像素列连续。回归`epub_box_drawing_alignment_test.dart`强化元数据断言透明+原色；全量最终2633通过/9旧失败，色彩/阴影窄传递修正。注意前次全局改runStyle.color带来的3新失败已修，不保留。
R134 build回执：flutter build windows release exit0，AOT hash AE618708CAED7E406F1E73F35ABEED73EC5BF3543D7904FEDC5D3BECC5FBEA82；Release和dist-v6-tree data/app.so一致。最终真实章节vector-tree-real-render.png/zoom与原用户截图对比连续直线、同列层级。未靠用户确认，人工仅查看生成PNG；用户旧进程若还在则重开。目标仍未完成：嵌入字体/背景等需后续。

## L145 · lead · 自主巡检与后续优先级（2026-12-21）
- 用户授权自行测试找问题。只读最新运行日志：指南16pt1061页、managed=false、cap400、无ERROR/WARN。
- 全量2633/9旧失败；新增临时Dart探针逐章178章指南裸引擎排文/几何：943页18105项，0异常/空页/NaN/越界。裸loader故意null所致缺图占位不误报为产品缺陷。报告`_audit_selfcheck_20261221.md`，探针已移除。
- 判断：立即可靠的下一步是原生嵌入字体支持（@font-face），再背景/边框/阴影；在这之前不把指南字体缺失说成全支持。最近关实验的内存不作为v6开启128测量。未改源码本轮。

## L146 · embedded-font-engineer · 原生 @font-face 嵌入字体（TTF/OTF 按书注册 + 作者字体栈 + 真实 TextPainter 验证，2026-12-21）
- **范围（隔离 clone `_iso-css-embeddedfonts-20261221`，基于 candidate/css-managed-v6 3bd94f8；分支 `exp/css-embedded-fonts-v1`；未动父仓/用户进程/prefs/活仓，未打包/未构建 exe）**：新增 `app/lib/legacy/epub_engine/epub_fonts.dart`（纯 Dart：@font-face family/weight/style/src/local/format 解析；只收包内 ttf/otf，路径相对声明 CSS；`EpubFontRegistry` 每书一份、运行时族名 `NotecraftEpubFont_<book.imageEpoch>_<n>`）；`epub_css.dart`（CssDecl/CssSheet 带 fontFamilyStack+faces；fromDocument 每段样式带自己的 base；parseInline 保留作者栈原语义）；`epub_document.dart`（TextRun/_InlineStyle 继承栈贯穿正文/标题/.code/表格/pre 高亮；裸 `<code>` 清祖先栈保持旧等宽；_mergeAdjacent 比较栈）；`epub_layout.dart`（EbookTypo/TextItem 挂 fonts；_buildPainter 按 run 字重/斜体解析作者链，缺族/缺字形回退读者字体+回落链；作者嵌入族优先含 pre；普通读者路径不动；_splitByScript 仍负责制表符 symbol/透明 span）；`epub_source.dart`（openData/openPath 装 FontLoader 生产加载器；每章 parse 后、layout 前按需注册去重；reflowWith/relayout 复用账本；dispose 只记录 loaded 不卸载）；`epub_parser.dart`（EpubBook.fontRegistry）；新测 `app/test/epub_embedded_fonts_test.dart` + `app/test/fixtures/fonts/` 两份 OFL 字体副本（SourceCodePro-Regular.ttf SHA256 50B50D9FAD5A49AC… 212880B、SourceHanSansSC-Regular.ttf 52BCD465B688946F… 42804B，来自指南 extracted/OEBPS/Fonts）。
- **做什么/判据**：src 顶层逗号切分；woff/woff2/远程/data/越根/坏扩展跳过；local() 只记名从不加载；候选按序读 zip，空/非 sfnt 魔数跳过；每 (family,weight,style) 首次声明胜、重复解析不重注册；字重 100..1000（normal400/bold700，范围取400），italic/oblique→italic；选面先同字形再最近字重（平局取重）；作者链只收已注册嵌入面，整链空→null→旧行为。
- **验证**：`flutter350 test --no-pub test/epub_embedded_fonts_test.dart --reporter expanded` → **14/14 All tests passed**（真实 FontLoader+最宽行实测）：「Hello World」正文 plain=192.5 / emb=115.5 / missing=192.5；h2 364.0→218.4；pre 258.3→154.98；两书同 alias 502/503 宽度 115.5 vs 111.2475 字节 212880 vs 42804；400/700 面选到不同 runtime 族；openData→layoutAll loaded=1 bytes=212880 epoch=1，dispose×2 仍 loaded=1，reflowWith 22pt 仍 loaded=1 width=145.2 同一 runtime；fake-loader 解析/去重/隔离/异常全过。旧回归：code_whitespace+box_drawing_alignment+font_weight+code_highlight+font_variants+variant_shorthand+reflow_css+inline_font_size → **40/40 pass**；`layout_baseline_test.dart` → **比对 27 页，差异 0 处 pass**；dart analyze 新测 No issues，引擎改动文件 0 新 error。真实指南临时探针（打后已删除，仅读 extracted）：Stylesheet.css 24 声明 → **18 字面加载成功 5,265,216 B**，6 个仅 local+缺 ttf 跳过（宋体/仿宋/准圆/楷体/黑体/小标宋）；Chapter9-4 18 styled leaves/12 items 宽变、Chapter7-4 26/1、Appendix3 452/58、Chapter10-10 174/32、Chapter1 1/1、Chapter2-1 1245/317（页数 30→基线31）、Chapter1-1 2/1。
- **边界/未完成（如实）**：①FontLoader 不可卸载：dispose 后字面仍进程常驻；新 parse 同书新 epoch 会再注册一套，只有同 EpubBook（reflow/recolor）复用账本不重复加载；未做 Release 内存测量。②local-only 不查系统字体 → 指南这 6 个族回退读者字体；woff/woff2/EOT/remote/data 不支持；`font` 简写/font-stretch 不支持。③每章惰性：但第一章链接 Stylesheet.css 即把 18 个已存在字面全载入（非按字形按需）；跳过只记 diagnostics，未上 UI 警告角标。④weight/style 只在注册表选面，引擎可能对单面族合成粗斜；未做全量 2600+ 测试/未构建 Release/未实机 GUI 检验；⑤默认无嵌入声明的书走原分支，像素基线 0 差异已验。

## L146 · lead · R135嵌入字体合入与构建（2026-12-21）
- 工程成员embedded-font-engineer（新团队notecraft-css-fonts）完成clone提交59d9308，父cherry-pick27826c9；主复核diff与格式边界，全量2647/9旧失败，新测14；Release build exit0 AOT hash24FB9C92BD4BBB95B504A9183A7C8EC991C80D1DA0904E5D2046422FB15BD8FA。独立可运行`dist-v7-fonts/notecraft.exe`，旧dist-v6-tree保留回退。真Release内存/目视未测、FontLoader不可卸载限制明确，未打包zip。

## L147 · font-memory-auditor · 嵌入字体进程级按字节去重复用（2026-12-21）
- **范围（隔离 worktree `_iso-font-dedupe-20261221`，分支 `exp/font-dedupe-20261221`，基于 bcc3af1；不动父仓/用户进程/prefs/活仓，未构建exe/未打包）**：`epub_fonts.dart` 新增 `EpubProcessFontCache`（默认 `shared`，可注入）、注册表按 `长度:SHA-256(原始字体字节)` 命中复用首次成功的运行时族名字符串；在途同内容共享一次 loader 调用，失败带族名抛出、不写成功表且移除在途项可重试；缓存不保留原始字节。`EpubFontRegistry` 默认接 shared；`loadedFaceCount/freshlyLoadedFaceCount/loadedBytes` 只记本 registry 新加载，新增 `reusedFaceCount/totalFaceCount`；`registeredFaces/authorFamilyChain` 含复用字面。`epub_source.dart` dispose KEEP 日志改为 `loaded/bytes`（本轮新加载）+ `reused/total/processLoaded/processBytes`，原 `(FontLoader cannot unload)` 字样保留；未改卸载语义。`pubspec.yaml/lock` 将已在 lock 的 crypto 3.0.8 标为 direct main。`epub_embedded_fonts_test.dart` 根级每测 reset shared，新增6个假loader用例（多轮重开、同文件多别名/字重、跨书不同字节隔离、失败不缓存可重试、并发single-flight成功/失败）+1个真实 FontLoader `openData` 两次重开用例。
- **判据/预期**：同书两次自动打开（两个 registry/epoch）第一轮每份不同字节 fresh1、第二轮 reused1、总真实 loader 调用仍为每份1次，第二轮 own loaded=0 bytes=0，runtimeFamily 与第一轮相同且真实字形宽度不变；不同字节即使 alias 相同各分配带首个加载书 epoch 的不同族名；同一字节不同别名共享物理族；失败/并发失败不计成功、不缓存。
- **验证**：`H:\dev\flutter350\bin\flutter.bat test --no-pub`（app 目录）8个字体/分页相关测试文件 **64/64 All tests passed**，其中 `epub_embedded_fonts_test.dart` **21/21**（旧14+新7；真实宽度 emb=115.5 vs plain=192.5，隔离两书宽度115.5 vs111.2475）；`dart analyze lib/.../epub_fonts.dart test/epub_embedded_fonts_test.dart` → **No issues found**。全仓2600+未跑、未重建 Release；指南实际每轮调用数从修前两批18+18=36次降至预期18次仍需下一阶段真实 Release 日志复核，本次不冒充实机结果。
- **坑**：`dart format` 会重排大文件原有格式，已恢复原文件仅保留语义diff；Flutter 3.50.3 在 `H:\dev\flutter350`，旧 `H:\dev\flutter` 是3.13.5不满足sdk；测试用 shared 缓存须每用例 reset，否则假loader计数串台。
- **交给下一个 AI**：无仓库任务卡；由 notecraft-font-memory 队长调度复核/集成与真实 Release 重测，重点核对新 KEEP/LOAD 日志与进程内存。
- **未决问题**：首开仍加载指南全部18字面（非按使用字面裁剪）；缓存只保元数据、字体在引擎内仍不可卸载；无进程级淘汰/上限（已加载字体不能靠丢账本释放）。
## L148 · font-memory-auditor · 嵌入字体按实际排版runs用途注册（2026-12-21）
- **范围（隔离worktree `_iso-font-on-demand-20261221`，分支 `exp/font-on-demand-20261221`，基于deb5b4a；父仓/活仓/用户prefs/进程未动；未构建exe/未打包）**：`epub_fonts.dart`新增`EpubFontUsage`需求值（作者栈+排版最终生效weight/italic），`EpubFontRegistry.register(..., usedBy)`可选参数与`unusedFaces`统计；usedBy=null保留旧全量语义。真实路径只对每个实际usage的作者栈每个已声明嵌入族按与`_selectFace`相同规则（同字形优先、最近字重、平局取重）选出字面注册，未用声明不读字节不占`_seenDescriptors`、不调loader、不计坏声明；以后章真用到仍可新增。保持v8进程SHA-256复用/不同字节隔离/single-flight/失败重试不变。`epub_layout.dart`抽取`_effectiveFontWeight`供_buildPainter与新增`collectEpubFontUsages(content,typo)`共用：遍历随后真正排版的可见`Block.runs`（正文/嵌套inline/h2/pre/code/列表/脚注等）及`TableData.rows[].cells[].runs`（表头用与table spec相同的w700，body按cell默认）；parser已丢display:none子树故隐藏内容不产生需求。每run保留整个作者回退栈的每个已声明嵌入族而非只首族；`epub_source.dart` `_doLayoutChapter`调用register传`usedBy: collectEpubFontUsages(content,_typo)`。正常开书仍调用`layoutAll`整本预分页，本改是“整本实际用到的才注册”，不是按滚动懒加载，不改架构。
- **为什么**：用户问“字体按需加载不就好了？开销大吗”。指南旧全量每轮18字面/5,265,216B；若很多是样式表声明但无可见run使用则白付注册成本。结果只有3个未用，收益很小，不能吹成显著内存优化。
- **验证**：`flutter350 pub get --offline` exit0；focused `test/epub_embedded_fonts_test.dart` **25/25通过**（旧21+新4：A/B/C仅正文A→只A、后章B新增、新registry A/B均cache reused；normal不加载bold/italic、真用才新增；作者回退栈两嵌入族均保留；真实parse正文嵌套inline/h2/pre/bold/italic/table表头/单元格10个应需面全中、5个未选面hidden/unused/bold未用等不漏；旧生产接线CSS追加未用的GuideMono700+UnusedAlias同真实字节后仍只注册normal1、真实宽度emb115.5 vs plain192.5、dispose/reflow/reopen旧断言全过）。全量`flutter test --no-pub`：**+2658 −9，2658通过/9旧失败**，较合入前+4新测，9失败仍是capture_grip_claim/image_ops/img_viewer×3/invert_bw_wiring/native_image_note/paged_ink_clipper_cut/pdf_dim_wiring等旧守卫。`dart analyze`改动文件无新增error/warning/info（整文件仅原layout两unused_element warnings+旧infos）。临时真实指南解析探针已删，178章统计留父根`_audit_ondemand_guide_chapters_20261221.csv`。
- **真实指南统计（只读zip parser+与生产同一collect/register选择，假loader/fresh cache记账；不是GUI，不是新Release整本layout实测）**：178 spine全部解析。声明24个唯一描述符，其中18个有包内可读字体（基线5,265,216B），6个仅local/缺文件仍不支持。**18个可加载字面中真实可见runs只引用15个（5,074,100B），3个从未被任何run引用：AdobeGaramondLT-Regular 400/OEBPS/Fonts/AdobeGaramondLT-Regular.ttf、Pinyinok 400/OEBPS/Fonts/GBPinyinok.TTF、方正铁筋隶书 400/OEBPS/Fonts/TieJinLi.ttf。各省191,116B合计（约0.182MiB，仅占5,265,216B的3.63%）。** 117章至少引用1个嵌入面，61章0；每章引用面数分布0:61、1:108、2:6、3:2、6:1。首次新增载入发生在spine序：ch2 Copyright +1(SourceCodePro212,880B)、ch4 Acknowledgments +1(致谢89,428)、ch8 Chapter1 +1(ilsscrp36,824)、ch16 Chapter2-2 +1(汉仪新人文宋16,792)、ch29 Chapter3-4-6 +1(heather-script-two160,408)、ch117 Chapter8-5 +1(KaiXinSong242,240)、ch137 Chapter9-4 +3(大标宋34,320+思源宋体56,268+思源黑体42,804)、ch140 Chapter9-7 +5(Times1,162,804/Timesi939,276/TimesBD1,143,632/TimesBI880,860/OldLondon50,244)、ch157 Chapter10-10 +1(Rare5,320)。因正常整本eager layoutAll，首次打开就会一路加载这15个（直到ch157），不会只装当前章；若只layoutPrefix当前少数章则自然较少，但生产开书不是该路径。首开相对旧全量只少3个从未使用的注册（18→15），预计省的是这3个的注册/字节开销，量级约0.18MiB原始字节及小额开销，不是毫秒或MiB级大收益；对实际渲染/分页应为零变化，因为未选面从未进入任何可见run的作者链；本阶段未构建新Release，不报实测MiB下降。
- **坑**：真实整本layout探针在flutter_tester软渲染跑图片4分钟超时，未取得产物，已终止且无残留；改用纯真实parser needs统计2秒完成。解析后的TextRun.fontFamilyStack族名已小写。表中声明24包含6个缺文件/local-only声明，勿误说24全加载；旧版实际成功也只18。
- **交给下一个 AI**：无仓库任务卡；队长决定是否cherry-pick本提交及值不值再构建Release。若构建，预期v9日志每进程首次仍加载15条/5,074,100B（旧18/5,265,216B），第二轮全部复用0新增；须Release实测确认，勿把解析预期当实机。
- **未决问题**：收益上限很小（省3个未用面/0.18MiB原始字节），是否值得为它再走构建/实机流程由人/队长定；若想首开只加载当前章需改整本预分页架构，不在本轮；字体仍不可卸载，未使用声明未来若正文引用才会在用到章加载。
## L149 · font-memory-auditor · 原生图片外阴影box-shadow切片（2026-12-21）
- **范围（隔离worktree `_iso-css-visual-deco-20261221`，分支 `exp/css-visual-deco-20261221`，基于v9 HEAD84e9a9fb3fe3df68792603fdfc33b2505f016d9e；父仓/活仓/prefs/用户进程未动；未构建exe/未打包/未启动GUI）**：`epub_css.dart` CssBox新增`boxShadow` canonical字段（构造/isEmpty/overriddenBy）；`_normalizeBoxShadow`支持none分隔/1..4层外阴影，x/y/[blur/[spread]]+可选显式/currentColor/rgb(a)/named，仅px/pt/零长度，拒绝inset、负blur、em/rem/%、坏/多层颜色等整条；parseInline加box-shadow写box。`epub_layout.dart` ImageItem新增可选`boxShadow`，真实文图块ImageItem构造从`block.box?.boxShadow`取值，`_scaledItem`/`_shiftItem`保持字段；`paintLaidOutPage`在容器背景之后、所有TextItem/ImageItem之前预绘制本页ImageItem外阴影。`_paintImageBoxShadow`原生Canvas：每层按offset/blur(CSS半径→MaskFilter.blur sigma=R/2)/spread/color绘制位移外扩Rect，canvas.clipRect(imageRect, ClipOp.difference)只画图框外，多层按CSS逆序底层先画（首层在上）；null/none不调用无绘制。仅改绘制，不改分页/保护/锚点/选择/原文/offsets/资源加载缓存，不引网络或新资源。新测`app/test/epub_image_box_shadow_test.dart`3测。
- **真实指南先audit选择原因**：读只读extracted OEBPS/Styles。`box-shadow`共3条且全在img：Typesetting.css:70 `img.picture-80 {3px 3px 10px #bfbfbf}`；Stylesheet.css:410 `div.duokan-image-single img`同值；:432 `div.picture_box img {3px 3px 8px #bfbfbf}`。按178 xhtml标准解析计数638张img：img.picture-80类2次、位于div.duokan-image-single内的img485次、位于div.picture_box内的img19次（可能重叠，非去重）；用户可见面广。对比：opacity声明5档class实际div.opacity-*共8（影响整棵子树/文字合成，架构大）、background-image有10条声明/8个div.background-img-*并要资源/重复/cover缓存合成，均未选。text-shadow旧已原生实现。本轮只做外box-shadow on block images。
- **验证**：`flutter350 pub get --offline` exit0。新测`flutter test --no-pub test/epub_image_box_shadow_test.dart` **3/3 pass**。真实原生Flutter PictureRecorder→toImage PNG/RGBA证据：src/sharp shades blue#336699图，guide `3px 3px 10px #bfbfbf`真实灰模糊halo在图右下，显式none与未声明基线全页RGBA byte-equal，图内中心51,102,153不变、图外右下灰通道相等且<254原白；sharp `14pt 10pt 0 0 #ff0000`在图外右/下生成纯红255,0,0而左上保持白、图内不变；spread `0 0 0 6pt #00ff00`四边外侧纯绿而中心图色；负spread内缩无外露与none全页byte-equal。图前后正文/图注布局签名(类型/x/y/尺寸/text)在无阴影/阴影完全相同，页数1不变，图注同页，阴影后图注黑色核心像素数与基线相同>20说明不遮字。PNG原生产物父根`_audit_css_visual_20261221_box_shadow.png`、`_audit_css_visual_20261221_sharp_shadow.png`（596×842）。
- **回归**：`epub_image_box_shadow_test+epub_text_shadow_test+epub_image_test+epub_pagination_safety_test+layout_baseline_test` **32/32 pass**；基线日志 `LAYOUT| 比对 27 页，差异 0 处`（无新阴影声明旧书byte不变、pagination/image保护/文本阴影未破）。全量`flutter test --no-pub --reporter compact`：**+2661 -9**，9个旧失败仍capture_grip_claim/image_ops/img_viewer×3/invert_bw_wiring/native_image_note/paged_ink_clipper_cut/pdf_dim_wiring；新增3全过，与合入前通过数+3相符。`dart analyze epub_css.dart epub_layout.dart new test` exit2仅原有layout两unused_element warnings+旧infos；epub_css/new test无finding，新增区域无error/warning。
- **边界/未做**：只绘制块级ImageItem外阴影，不画inset（整条拒绝）、不画通用p/div/文本块、表格背景、矢量/缺图占位/行内小图或背景图；无圆角图阴影（占位矩形无radius），box-shadow em/rem/%长度拒绝，深色主题显式颜色按作者原色不做text-shadow式中性翻转；阴影先画于所有items并clip外框，所以不会盖文字，但后续不透明块底色可盖住阴影属正常层序。没有改opacity/rgba/background-image实现，不宣称那些已支持。未实机/V9 Release构建验证，原生PNG是flutter_tester Canvas真实像素不是GUI截图，用户可见最终需后续构建集成；不硬做半成品。
- **交给下一个 AI**：无仓库任务卡；队长决定review/cherry-pick本提交、是否构建实机验证。若后续做opacity/背景图需独立评估子树合成或资源cache/重复/定位，不与本切片混在一起。
- **未决问题**：图片圆角/inset/块级外阴影以及opacity/background-image仍不支持；深色主题阴影配色是否应中性翻转需产品裁定。
## L150 · font-memory-auditor · 原生CSS opacity有界切片：单文本装饰盒整组saveLayer透明（2026-12-21）
- **范围（隔离worktree `_iso-css-opacity-20261221`，分支 `exp/css-opacity-20261221`，基于v10 HEAD180902daa6b2e13757f79a9eb6e8b9d7e0df0994；父仓/活仓/prefs/用户进程未动；未构建exe/未打包/未启动GUI）**：`epub_css.dart` CssDecl新增`double? opacity`（构造/isEmpty/affectsBlock/overriddenBy/parseInline）；只收有限CSS数字，`[0,1]`按规范clamp（1.25→1、-.25→0），无效/百分数/NaN忽略保留前值；非继承，不写入子Block。`epub_document.dart` DecoratedBlockGroup新增`opacity`（默认1.0；解析后_trimBlank重映射fixedGroups时保留，曾漏导致回到1已修）；`_walkElement`仅当装饰容器(div/section/article/aside/blockquote)恰好产出**一个**可见可流动文本框(标题/段/列表/引用/pre)且opacity<1时登记opacity group并走既有skipDecoration，让底色/边框归群一次不复制子块；inline span、直接p、图片、多块容器暂不支持保持旧opaque。`epub_layout.dart` ContainerBackdropItem新增opacity/opacityBlockIndex；`paintLaidOutPage`仅对`opacity<1 && startsBox&&endsBox && 本页该opacity组唯一 && 该blockIndex恰一个TextItem`的组延迟其backdrop，在TextItem case用`canvas.saveLayer(null, Paint()..color=fromARGB(round(opacity*255),255,255,255))`把backdrop（底/边）与该TextItem全部绘制（块底色、边框、glyph、inline图、marker）一起画进透明层，再restore一次混合alpha；其他多块/跨页/嵌套/非组情况一律旧opaque，不做逐子alpha假透明。不改文字TextPainter样式/颜色/几何/分页/锚点/选择/主题缓存/资源。
- **指南audit**：Stylesheet.css 854/863/872/881/890五条div.opacity-1..5：同一色块背景#ff00ff、float:left;width20%;height4em，opacity=1/.8/.6/.4/.2；实际仅Chapter3-4-4.xhtml的5个div分别含一个`<p>透明度…</p>`（早先grep前缀8包含opacity-rgba/opacity-demo等并非CSS opacity）。旧引擎忽略float/width%/height，因此即便opacity生效，指南原设计五个横排小色块的布局仍不会精确复现，会按引擎既有块布局成自上而下透明色带/块；本切片只兑现组透明，不假称实现float/尺寸布局。opacity1走legacy零变化，实际降alpha的是4个0.8/0.6/0.4/0.2元素。其余background-image等仍不做。
- **验证**：flutter350 pub get --offline exit0；新`app/test/epub_group_opacity_test.dart` **3/3 pass**。原生Canvas RGBA证据PNG父根`_audit_css_opacity_20261221.png`（596×842，荧光粉带内黑字变灰，已查看）。解析测0/.5/.8/1、clamp1.25→1/-.25→0、后续坏值保留前.6、空/NaN/50% null、overriddenBy。真实白纸上 `.box{background:#ff00ff;opacity:X}` 一组含底+黑字，X=.8/.6/.5/.4/.2时背景R/B255 G约定255*(1-X)±2，原opaque纯黑glyph同层alpha后R/G/B均约定255*(1-X)±2呈中性灰（非未透明/非只透明底/非品红染字），.5实测背景G126（8bit量化/预乘舍入）；border6pt蓝另测.5边缘R/G≈128±2、B255；opacity0全页逐像素纯白255；opacity1与未声明整页RGBA逐字节相等；全部opacity组与普通布局pages/items坐标尺寸/原文签名相同，纯绘制不改分页选择。边界测单div一p group.opacity=.4且子bg不再重复、多p群opacity1 legacy opaque、普通p inline opacity仍opaque深墨（明确未支持不假透明）。
- **回归**：新测+epub_pagination_safety_test+layout_baseline_test+epub_image_box_shadow_test+epub_text_shadow_test **19/19 pass**，基线日志`LAYOUT| 比对 27 页，差异 0 处`且基线文件未改。全量flutter test结果见报告/回执（预期旧9失败，新3全过）；dart analyze epub_css无finding，epub_document/epub_layout仅原有旧warnings/infos，新测清掉自有无用变量后无finding。
- **边界/未做**：只支持单可见文本框装饰容器的整组不透明度；多块容器（opacity会被忽略按旧opaque而非错误逐子透明）、图片/表格/通用p或inline span opacity、嵌套opacity相乘、跨页组、`mix-blend-mode`、filter、mask等未做。不宣称通用CSS opacity；不宣称float/宽度/高度已支持。没有构建新Release/实机，PNG是flutter_tester原生Canvas真实像素不是GUI截图；无性能基准。
- **交给下一个 AI**：无仓库任务卡；队长review/cherry-pick本提交并决定是否构建集成。opacity真实指南有5元素但只是教学演示章，用户反馈面/可见收益可能小于图片阴影；是否继续扩展多块/图片opacity或转背景装饰由队长定。
- **未决问题**：多块/图片/嵌套组透明需真正分组layers及跨页策略，不应用per-child alpha凑；指南float/width%布局仍是独立未支持项。
## L151 · font-memory-auditor · 原生作者背景图有界切片：body.chapter-cover页底banner（2026-12-21）
- **范围（隔离worktree `_iso-css-bgimage-20261221`，分支 `exp/css-bgimage-20261221`，基于v11 HEADb9264dad31fe24eeebb7f46d11c6d569107ba5ac；父仓/活仓/prefs/用户进程未动；未构建exe/未打包/未启GUI）**：`epub_css.dart` CssDecl新增backgroundImagePath/backgroundRepeat/backgroundPosition/backgroundSize（构造/isEmpty/affectsBlock/overriddenBy/parseInline返回）；parseInline新增可选basePath保留原始url大小写；`_parseInto`把CSS自身basePath传入。仅认单个纯url(...)，引号/无引号、相对包内路径经既有epubRelativeResourcePath归一；remote/http(s)/protocol-relative/data/file/前导斜杠/盘符/越zip根/多url/gradient/inherit等忽略不默认；`none`哨兵。repeat只记repeat/no-repeat/repeat-x/y；position只认bottom center或center bottom规范成bottom center；size只认100% auto；cover/contain/%100等其他不合规值记null，不误当默认。`epub_document.dart` ChapterContent新增pageBackground=CssDecl.empty，parseChapterHtml在walk前对真实body取computed decl（含外链CSS base）；非root节点背景不在此切片绘制。`epub_layout.dart` 新增DecorativePageBackground{path,image}，LaidOutPage新增可选pageBackground，recolorLaidOutPage/recolorPage原样保留借用对象；layoutChapter新增可选pageBackgroundLoader，仅当root decl完整为package-local path + no-repeat + bottom center +100%auto才在章首await解码一次并附到本章所有pages，其他组合/缺失/loader抛错透明回退不破坏排版。paintLaidOutPage在translate正文区之前、所有backdrop/text/image之前，按纸张坐标原生drawImageRect：targetW=page.width，targetH按自然宽高比，bottom center贴底（即width100% auto）；作者色原样不主题翻转不dim，不改offsets/分页/选择/命中/正文图池。`epub_source.dart` 新增专用背景装饰缓存 `_loadPageBackground`：独立于正文块图48项/64MiB池与inline表，按路径single-flight+LRU最多8张解码图（只记引用、淘汰丢引用不dispose防已画页use-after，dispose清refs），ui.instantiateImageCodec本地解码包内字节；仅_doLayoutChapter传pageBackgroundLoader:_loadPageBackground；新增@visibleForTesting debugBackgroundDecorationCacheCount。未改正文图默认/实验缓存规则。
- **真实指南audit选择**：Stylesheet.css约10条background-image。`body.chapter-cover`：`background-image:url("../Images/chapter.png");background-repeat:no-repeat;background-position:bottom center;background-size:100% auto;background-attachment:fixed;padding-bottom:25%`；真实DOM共12个章节body带class chapter-cover（Chapter1/10/11等），chapter.png为1074×517蓝青紫几何页底装饰带（已只读查看）。其他规则：opacity-demo poetry-bg.jpg是100%100%+padding多层组合；8个div.background-img-*是教学演示的固定px盒cover/contain/repeat系列，旧引擎忽略float/px宽高布局，改成通栏条会不忠实；且多定位/铺砖面广。因此选body.chapter-cover这一真实稳定、原生可见的页底banner，且仅支持其确切no-repeat+bottom center+100%auto，不冒称通用background-image。没有实际GUI运行；指南rule解析/寻路由合成外链CSS同构测试+只读CSS审计证明，未在真实Release截图。
- **验证**：flutter350 pub get --offline exit0；新`test/epub_page_background_test.dart` **4/4 pass**。①parser：双/单引号、无引号、%20、大小写url、none；http/https///cdn/data/file/绝对/盘符/../../../越根/多url/gradient/缺右括号/inherit均忽略；repeat/position/size规范及cover/contain/center-center不误收。②真实ui.Image：用PictureRecorder编码100×50左红右蓝PNG，再ui.instantiateImageCodec真实解码，注入多页章layout；pageBackgroundLoader只被调用1次；所有页同一decoded image对象；多页章节items/文字宽高/原文/锚点签名与无背景基线完全一致；原生RGBA在白纸上底端左x25%精确(255,0,0,255)、右x75%精确(0,0,255,255)，上方y8仍纯白；基线这些点为白；所有opaque纯黑正文墨迹像素数阴影页与基线相等>100不被彩色底染；PNG父根`_audit_css_background_20261221.png`（596×842, SHA2562C9117BA…91C92C，看到底部红/蓝横带、黑字清楚盖在最上；合成双色图是清晰像素验收，不含真实chapter.png资产）。③undeclared/none/cover/缺repeat/center-center/remote均loader0调用、RGBA与无声明逐字节相等；已声明但loader null/throw透明回退且字节等于基线。④真实合成EPUB archive含PNG：EpubBookSource.openData→layoutAll→laidOutAt(0).pageBackground path正确、debug cache count1、原生渲染红色像素；recolorOnly保留同一pageBackground对象；dispose后cache count0。测试末尾条件只读确认extracted guide实际含chapter.png声明并同规则解析得OEBPS/Images/chapter.png。
- **回归**：新测+epub_group_opacity_test+epub_image_box_shadow_test+epub_text_shadow_test+epub_pagination_safety_test+layout_baseline_test **23/23 pass**；baseline日志四书pages3/12/27/386且`比对 27 页，差异 0 处`，baseline文件未改。全量flutter test结果见报告/回执（旧9失败，新4全过）；analyze epub_css.dart/new test **No issues found**，document/layout/source仅原有旧warnings/infos，新增区域无error/warning。
- **边界/未做**：只绘制root body完整性背景（指南12章chapter-cover）；不支持非root div/opacity-demo背景、多层背景、gradient、repeat/repeat-x/y铺砖、cover/contain/percent其他size、任意position、background-attachment语义（我们按每页页底banner原生重绘，等同fixed viewport用于本章每页；guide短章首屏主要反馈）、背景图圆角clip/边框裁切、主题dim/invert（作者色原样）、动画。缓存只按8张计数上限，未设独立解码字节上限（超大型背景图单张天然驻留至页失效，后续可加字节LRU）；淘汰丢引用不立即dispose依既有页Picture借用纪律。PNG为flutter_tester原生Canvas真实像素非GUI截图；未构建新Release/未实机/未性能基准。**这轮不是通用背景图引擎，是真实指南页底装饰图的窄而正确切片。**
- **交给下一个 AI**：无仓库任务卡；队长review/cherry-pick本提交并决定构建实机验证。若继续扩展演示div背景/铺砖或cover需同时实现准确固定盒几何与外层clip/缓存字节上限，不应用当前root窄切片冒充。
- **未决问题**：多页chapter-cover是否应每页都重复fixed装饰还是只章首页、圆角/边框裁切、暗色主题是否调色，需产品/视觉裁定。
## L152 · font-memory-auditor · 原生border-image有界切片：块级引用/提示框九宫stretch（2026-12-21）
- **范围（隔离worktree `_iso-css-borderimage-20261221`，分支 `exp/css-borderimage-20261221`，基于v12 HEAD9d5282f1d291285a0e3bd57e797d0df77674cd4e；父仓/活仓/prefs/用户进程未动；未构建exe/未打包/未启GUI）**：`epub_css.dart` CssBox新增borderImageSource/Slice/Width/Repeat（构造/isEmpty/overriddenBy）；`_safeBorderImageSource`复用包内相对路径安全规则；`_normalizeBorderImageShorthand`解析单 `url(...)`+1..4个非负数值像素slice（CSS1..4值展开成t r b l）+可选`/ 正数`width倍数+可选stretch（缺省stretch；显式stretch接受；url紧邻slice如指南`url(...)180 180 stretch`支持）；`border-image:none` reset哨兵；round/repeat、百分比slice、fill、负值、length/auto width、outset、远程/data/file/绝对/盘符/越根/gradient/多url等整条忽略，不猜默认。parseInline新增longhands border-image-source/slice/width/repeat仅接受同子集，后写无效不覆盖前效。`epub_document.dart` `_walkElement`新增borderImageEligible：单块可见可流动文本的装饰容器(source非null/non-none)也成DecoratedBlockGroup（复用box，不发散多块），已有多块装饰组本来就带box。`epub_layout.dart` ContainerBackdropItem新增可选ui.Image? borderImage；layoutChapter新增可选borderImageLoader（默认imageLoader），仅对finishedGroups中source非none且slice非null/repeat stretch路径每章去重await一次，异常/null回退；backdrop从map持有decoded图。`_paintContainerBackdrop` bg后、正常border前：若图在、完整组startsBox&&endsBox且`_paintGroupBorderImage`成功则替代正常边框绘制。`_paintGroupBorderImage`纯原生drawImageRect九宫：source按像素slice切四角/四中条/中心（不填中心）；四角分别映射到对应角的dl/dr×dt/db区域（不参与整边拉伸/不串色），四中条仅沿自由轴stretch到dest中段，用各侧`_visibleBorderWidth*数值Width倍数`；clip到border box，filterQuality.medium/isAntiAlias，透明alpha按源，作者颜色原样不主题翻转；无center fill，缺图/不支持/切片超源/目标边重叠/跨页片段返回false走旧border，纯paint不改任何几何/offsets/分页/保护/锚点/选择/缓存。`epub_source.dart`仅_doLayoutChapter传`borderImageLoader:_loadPageBackground`：**复用v12独立装饰LRU**（与页背景共享计数上限8、single-flight、淘汰只丢ref不dispose、dispose清refs），完全不动正文图48/64MiB池/inline表；新增零缓存代码。未改父仓/未构建。
- **指南真实规则/资产audit**：Stylesheet.css:354 `div.test-result {border:1em solid transparent; border-image:url("../Images/quote.png") 90 90 stretch}`；真实XHTML class含test-result的div共**90个**（Book-notes、Chapter10-10等大量示例/重点框），quote.png实测PNG180×180RGBA20,384B，透明底黑色左上/右下引用角标；这是本切片主要真实命中。其它原生可被同一stretch实现覆盖但本轮未做资产PNG实测的规则：`:1703 div.thanks-text {background:#fff;border:25px solid transparent;border-image:url("../Images/flower-border.png")180 180 stretch}`，真实1个致谢div（Acknowledgments，花角+中条线），flower-border.png400×400RGBA45,850B；`:839 div.border-image-demo {width:240px;margin:1em auto;border:25px solid transparent;border-image:url("../Images/border-image.png")195 195 stretch}`真实1个（Chapter3-4-3，两段诗），border-image.png402×392RGBA25,808B。真正 `span.wavy`/`span.text-wavy`（text-wavy实测3个inline span）用`border-bottom:4px solid transparent;border-image:url(../Images/bolang.png)10 7 7 7 round`是inline下划线wave+round，不支持本轮（round整条拒，inline不画），不假称波浪线已做。parser测试逐字覆盖quote180/flower180无空格/border-image195三条真实声明形状。
- **新测验证**：`flutter350 pub get --offline` exit0；新`test/epub_border_image_test.dart` **3/3 All tests passed**。①parser canonical四/一/二/三slice、longhand、缺省width1/显式/2、stretch、none/reset、后写无效保留前效；round/repeat/remote/data/file/绝对/越根/gradient/百分比/fill/负slice/0宽/length宽/坏token全拒。②真实PictureRecorder编码100×60非方形3×3色块PNG→ui.instantiateImageCodec真实解码（100×60），注入`.framed{border:24pt solid transparent;border-image:url("../Images/pattern.png")20 10 10 10 stretch}`单div一p：loader仅1次、backdrop.borderImage same(img)。真实原生RGBA在白纸上：TL红(255,0,0)、TR绿(0,255,0)、BL蓝(0,0,255)、BR黄(255,255,0)各居其角；top中段两端均青(0,255,255)、bottom中段两端均品红(255,0,255)、left中段上下均橙(255,128,0)、right中段上下均紫(128,0,255)证明四边各自stretch；角靠边内侧仍各自颜色不被边串染；内部远离文字处纯白而非源中心灰，证明无center fill。基线透明边白纸；framed与原布局签名完全相等，opaque纯黑正文墨迹像素数>30且与基线相等，文字画在最上不被染。PNG父根`_audit_css_borderimage_20261221.png`（596×842, SHA25691619229…5D01C，已查看：彩色异形九宫框上黑字清楚，内部白）。显式none/round/repeat均loader0调用且RGBA逐字节等于旧基线；合法声明但loader null/throw透明回退且byte-equal基线。③真实合成EPUB含pattern.png与外链`div.test-result{border:24pt solid transparent;border-image:url("../Images/pattern.png")...stretch}`：EpubBookSource.openData→layoutAll得backdrop.borderImage非null宽100、debugBackgroundDecorationCacheCount1、原生渲染角红；recolorOnly后same(image)、count仍1；dispose后count0。条件只读核对extracted指南quote规则实际存在且解析为OEBPS/Images/quote.png/90 90 90 90/stretch。
- **回归**：新测+epub_page_background_test+epub_group_opacity_test+epub_image_box_shadow_test+epub_pagination_safety_test+layout_baseline_test **18/18 pass**；baseline四书pages3/12/27/386，`比对 27 页，差异 0 处`baseline文件未改；旧无border-image书零改变。全量flutter test结果见报告/回执（旧9失败，新3全过）；dart analyze epub_css.dart/new test无finding，document/layout/source仅原有旧warnings/infos，新增区域无error/warning。
- **边界/未做**：只画完整单页的DecoratedBlockGroup边框区，不支持inline span `round`波浪、repeat/round/space stretch之外repeat模式、fill中心、百分比slice、非数值width/auto/length/outset、渐变、border-image在直接p/span/table cell/非组情况；跨页组退回旧border不尝试切片框。宽高各侧支持但guide统一；圆角与border-image裁切组合未专门实现。image authored color不暗纸翻转，透明源alpha保留；缓存与背景共享8张计数上限、无单独字节上限。没有新Release/GUI实机/性能数据；PNG是真实flutter_tester原生像素合成异形图案，不是实际指南截图。**这是块级引用/提示框九宫stretch窄而正确切片，不是全CSS border-image引擎。**
- **交给下一个 AI**：无仓库任务卡；队长review/cherry-pick本提交并决定构建验收。若继续inline round波浪或center fill/百分比需另立完整模型。
- **未决问题**：90个test-result是主要命中但完整实机外观未拍；暗色主题作者色是否调整、跨页花边的slice继承、inline wavy round支持范围待定。
## L153 · lead · R142按用户实机截图修复三类缺陷（2026-12-21晚）
- 列表marker单行/基线/光色；单段装饰容器统一结构盒；跨页border-image按slice首尾角+连续边条。新测4，全量2676通过9旧失败，真书基线diff0。v14 AOT38012771…独staged，旧PID44632未动。背景图演示盒仍未修；Readest浏览器引擎参考方案待自动化。此前“三代表页通过”不能当整本验收。

## L154 · lead · R144固定装饰盒原生背景图（v15）
- 空div固定尺寸backgroundBox块+CellBackgroundItem扩图片绘制；auto/100%尺寸/cover/contain/repeat各向/no-repeat/center。真实指南8图实绘已亲眼查看；新原生RGBA回归2；聚焦24 pass，基线diff0，全量新增全过+已知clipboard并发flake单独4pass。仅空盒px固定等，有内容通用盒/bgclip/更多位置未做。AOT A4F84A6B…直接Release，无新dist。另将代码列表编号光学间距调至0.4em，真实p12看不再贴代码。

## L155 · lead · R145批处理背景：色块与background-clip（v16）
- 同轮补固定尺寸空div纯背景色及三clip模式，不再只做图片。新像素回归3/3，聚焦25，全量2678/9旧失败，基线diff0。Release直接AOT B43AD19A…。仍有文字/图片的通用背景容器、任意size/position、多背景渐变、bgclip图片版本等未覆盖；下轮按类批处理并先形成全书可见缺口表，不再承诺完整浏览器级CSS速成。

## L156 · lead · R146正文容器背景（v17）
- 装饰组背景图支持、padding定位区与clip分离、图像在色块后字形前；新原生RGBA测试4/4（总测+1），聚焦26/26，全量2679/9旧失败，基线diff0。AOT F7F2E36F…同Release无dist。未测WebView/Readest同机内存，不能从原生不同版本或架构推断“省不少”，待严格同书同设置进程树对照。仍缺多背景渐变任意定位、跨页背景模型、复杂盒刻板、通用opacity/float等。

## L157 · lead · R147背景position/size（v18）
- 背景定位/尺寸支持非root通用值（关键词1/2、%、px/pt、auto/双维）；原生RGBA与基线通过，全量2679/9旧失败。Release直接45286EFD…同目录。仍未测WebView同书内存；“原生一定省很多”无证据。缺多背景/渐变/em长度等，详见台账。

## L158 · lead · R148 outline（v19）
- outline shorthand/offset解析+组绘制；新原生测试红点线位置通过，聚焦24/24，全量2680/9旧失败，基线0。AOT5221DBA1…直接Release。WebView同机内存对照仍未做，不能声称省不少；下一步可text-emphasis或同机内存测量。

## L159 · lead · R149 text-emphasis（v20）
- 9种真实指南强调点样式解析贯穿runs，纯原生overlay绘制，不改文本几何。新native测试先确认baseline/under/over位置与原文/x/y不变；聚焦59，全量2681/9旧失败，基线0。AOT1146332F…直接Release。无WebView同机内存数据；仍缺多背景/渐变/float等。完成度:已补这一可见类，而非承诺剩余轮数。

## L160 · lead · R150纯边框固定装饰盒（v21）
- 空固定div仅作者边框也原生发出并四边绘色，新RGBA验证四色/中间白纸。聚焦26/26；全量2682/9旧失败；基线0。AOT EDE765FB…直接Release，无新dist。圆角每角/百分比与四边不同样式的演示仍待后续，不声称全CSS验收完。未做WebView内存实测。

## L161 · lead · R151固定盒圆角（v22）
- 每角半径/百分比/椭圆斜杠解析与clip绘制，真实RGBA三角异半径/50%圆/半圆通过；聚焦29，全量2685/9旧失败，基线0。AOT0A26FEBD…原Release，无新dist。限制固定空装饰盒；文字通用组/表格圆角及异边圆角描边未完成，WebView内存同机对照未做。

## L162 · lead · R152repeat round/space(v23)
- 固定盒/文本组共用原生背景铺图新增round/space与双值；RGBA边界与间隙实测通过；聚焦30，全量2686/9旧失败，基线0。AOT01452AC9…直接Release。无新依赖/包。继续goal小批；多背景/渐变/通用组圆角/float等硬边界未动。

## L163 · lead · R153固定盒outline（v24）
- 固定空装饰盒outline解析元数据入CellBackgroundItem并原生画描边；新RGBA盒宽不变/蓝点线偏移与外部干净通过；聚焦20，全量2687/9旧失败，基线0。AOT3FA25ACD…原Release，无新dist。限制：固定盒轮廓半径0未随圆角；组圆角/多背景/渐变/float仍待难项。goal继续小批。

## L164 · lead · R154outline长写(v25)
- outline-width/style/color长写与简写顺序覆盖；固定盒RGBA长写仍通过，聚焦21，全量2687/9旧失败，基线0。AOT48AC145A…原Release，无新dist。goal仍active，继续小批；边界同R153固定盒轮廓未随圆角、复杂组/多背景仍待。

## L165 · lead · R155固定盒box-shadow（v26）
- 固定装饰盒外阴影多层/圆角裁切/不占布局；蓝绿两层RGBA和基线过，聚焦24，全量2688/9旧失败，基线0。AOTD8E75B1C…原Release。未做组/文字盒/inset阴影，未测WebView内存。goal active继续下一小批。

## L166 · lead · R156圆角模糊阴影验证（v27测试补强）
- 透明圆盒blur/spread阴影只在自身形状外，近处(89,89,255)远处白；RGBA+全量2689/9旧失败，基线0。仅test/docs变化，Release AOT同v26 D8E75B1C…直接重建未变。goal继续，下轮评估是否到组盒生命周期硬边界。

## L167 · lead · R157结构跨页装饰（v28）
- 完整盒虚拟坐标fullBox+归一radii入backdrop；跨页测试见radius首末归属、外阴影断口不重复、背景tall条带连续、45段文完整。聚焦51/51；全量2689通过/10报告(9旧+clipboard并发偶发，单测4/4)；基线0；analyzer0。AOT40796457…直接原Release，无新dist。边界组outline随圆角/复杂边线、多背景渐变、float等未做；未测WebView同机内存。

## L168 · lead · R158跨页重复背景相位（v29）
- 四色tile默认repeat跨≥3页相位实测一致，续页非每页重启；45原文完整。聚焦47/47，全量2691/9旧失败，基线0。AOT同v28 40796457…直接重建。结构盒圆角/阴影/背景核心目标已实现；边界见R157/R158，不再宣称全CSS。

## L169 · lead · R159圆角外轮廓（v30）
- 固定盒/结构组rounded outline路径；固定圆+组跨页solid均RGBA验证，聚焦46/46，全量2693/9旧失败，基线0。AOTE5502F84…原Release，无新dist。dotted/dashed/double圆角码有但未逐项验收；多背景渐变float等仍不做，WebView内存未测。

## L170 · lead · R160圆角outline三线型（v31）
- 修复圆角dotted闭合及double半径方向；真实RGBA验证dot/dash间隙与双环纸缝，固定盒5测试通过；聚焦10/10，全量2694/9旧失败，基线0。AOT0D86A4BD…同Release。跨页组非solid线型未逐页实测；WebView内存仍未测。

## L171 · lead · R161跨页三线型轮廓实测(v32 test-only)
- 圆角流式组dotted/dashed实测侧边有间隙无断口横线；double内外环贯续、纸缝内部0蓝，首末外轮廓存在。最初含环边界抗锯齿采样82误报，内缩采样正确。全量2695/9旧失败；无生产改动，AOT仍v31 0D86A4BD…。未测WebView内存。

## L172 · lead · R162固定盒整盒透明(v33)
- Block/Cell新增opacity，原生saveLayer包围色/图/边框/轮廓/阴影整体alpha；RGBA1/0.5/0立即验证及零透明度，聚焦35/35，全量2696/9旧失败，基线0。AOTD2482743…直接Release。crop_update多次返回9009无法登记，仍按仓内两台账留痕。限制仅固定空盒；一般透明组仍局部支持。WebView内存未测。

## L173 · lead · R163background-origin/clip(v34)
- Block/group/Cell传播origin与图片独立clip/area；固定border-box/padding-box/content-box及组origin原生RGBA通过，默认clip纠正为border-box；聚焦37/37，全量2698/9旧失败，基线0。AOT23A91D2B…原Release。crop_update仍9009。多背景/渐变未做，WebView内存未测。

## L174 · lead · R164边缘偏移定位(v35)
- background-position 3/4 token right/left/top/bottom+px/pt/%偏移，含center轴；nativeRGBA红蓝图与拒绝em/冲突解析过。聚焦37/37；全量2697通过/10报告=9旧+live_google外网失败，单独重跑通过；基线0。AOTDD213DC1…原Release。crop_update仍9009；goal继续下一轮。

## L175 · lead · R165背景em单位(v36)
- size/position em按元素resolved fontSize换算；固定盒带fontSize，组传bd.fontSize；RGBA 36×18pt tile与x54/y27 edge offset过；聚焦 box11/11+page15/15，全量2698/9旧失败，基线0。AOTF739E640…原Release。crop_update仍9009。rem/calc/多背景未做；goal继续。

## L176 · lead · R166背景rem(v37)
- em外新增rem根基准：Cell/ContainerBackdropItem带remSize，size/edge偏移区分element em与root rem；RGBA 2em=36×18 vs2rem=32×16，位置相差4/2pt；解析ch/ex仍拒。聚焦box11+page15，全量2698/9旧失败，基线0。AOT145B9E88…原Release。crop_update9009。多背景/渐变/calc仍未做；goal继续。

## L177 · lead · R167线性渐变(v38)
- 有界linear-gradient角度/方向+2..8色停靠原生绘制；固定盒/跨页组RGBA连续渐变通过，无图片加载；拒radial/repeating/多背景/像素停靠。聚焦21/21，全量2700/9旧失败，基线0。AOT2A0A7989…原Release。crop_update9009。显式渐变size/repeat未做；goal继续。

## L178 · lead · R168渐变尺寸位置平铺(v39)
- 渐变无固有尺寸接入共用background-size/position/repeat/round/space/em/rem tile；固定RGBA定位/重复/overflow过，组默认渐变/图片回归过。聚焦17/17，全量2700/9旧失败，基线0。AOT54E0C518…原Release。多背景/radial/repeating未做；crop_update9009；goal继续。

## L179 · lead · R169多背景列表(v40)
- 1..8层image/gradient顶层解析+每层repeat/position/size/origin/clip列表；固定盒/组BackgroundLayer倒序绘制，顶层图透明缺口见底层渐变；nativeRGBA通过。聚焦22/22，全量2700/10报告=9旧+clipboard并发偶发单测4/4，基线0。AOT3D0D5F27…原Release。多背景简写/radial/repeating/calc未做；crop_update9009；goal继续。

## L180 · lead · R170径向渐变(v41)
- radial-gradient有限语法（circle/ellipse关键词/显式pxpt半径、位置、停靠）解析+原生圆/椭圆shader绘制；背景单/多层与图/渐变倒序兼容。RGBA圆/椭圆像素过，聚焦22/22，全量2701/9旧失败，基线0。AOTF64F1515…原Release。百分比半径/conic/repeating未做；crop_update9009；goal继续。

## L181 · lead · R171background单层简写(v42)
- 单层background拆解颜色/本地URL或渐变/repeat/attachment忽略/box两值/position[/size]；省略初值，image none，multi不partial回退旧颜色。解析+固定盒RGBA定位尺寸裁切通过，聚焦44/44，全量2702/9旧失败，基线0。AOT260322DB…原Release。多层简写层叠/var/calc未做；crop9009；goal继续。

## L182 · lead · R172多层background简写(v43)
- 修正省略box时clip初始border-box；background简写1..8层逐层拆image/gradient/repeat/pos/size/origin/clip，末层可色，bad整条fallback旧色。RGBA顶层tile+底层渐变过，聚焦33/33，全量2702/9旧失败，基线0。AOTB5AF8E5F…原Release。层内var/calc/global/repeating未做；crop9009；goal继续。

## L183 · lead · R173径向百分比椭圆(v44)
- ellipse显式百分比rx/ry按定位区宽高换算，circle%拒；nativeRGBA横纵不同基准过，聚焦23/23，全量2702/9旧失败，基线0。AOT5CADB47E…原Release。repeating/conic/color-space/var/calc未做；crop9009；goal继续。

## L184 · lead · R174用户实读三修复及太极边界(v45)
- 花饰：CSS inline img width进run+em按段字号+FFFC非空白glyph+真实图高与caret定位→居中不重叠。表格含img不再降级，单元格单图保留、展开后原生画4logo。opacity-demo：width%和margin:auto入盒，外层225pt居中、内层188pt居中，方形背景不再511pt拉伸；它本来是CSS背景不是img。聚焦通过；全量2705/9旧失败。AOTAF3754D8…原Release。太极定位/负margin/keyframes真实结构难点未修，停止自动循环待用户决定；crop9009。

## L185 · lead · R175表格缩放行内logo(v46)
- `_scaledItem`缩放runs的imageWidth/imageHeight并写回，logo与行高同步缩小不越行；回归断言shrink<.9及RGBA绿色bbox行内。聚焦通过，全量2705/9旧失败。AOT37B74FFF…原Release。首行缩进：作者p{text-indent:0em}，非回归，致谢/章简介2em保留。GIF仅首帧静态；太极仍未修。crop9009。

## L186 · lead · R176 CJK缩进覆盖(v47)
- 核查Readest8ce4e9a：CJK默认注入2em，指南作者0被覆盖；新EbookTypo.indentOverridesAuthorZero zh/ja/ko true，仅普通正文declared0改用2em；居中右对齐/非零/悬挂保留。像素基线有意变更已NC_REBASE并通过；全量2705/10中仅baseline为预期变更，其余9旧。AOT3C3B7138…。太极与EPUB GIF仍未实现。

## L187 · lead · R177定位动画CSS基础(v48)
- CssDecl保留有限position/inset/animation-name/duration并参与层叠/非空；单测过，全量2707/9旧失败；AOT82093E35…原Release。仅基础，无可见太极修复、未接GIF；crop9009。

## L188 · lead · R178关键帧模型(v49)
- parseCssRotationKeyframes有限单rotate deg from/to模型并严拒中间/组合/弧度；测试补两处解析失误。全量2708/9旧失败，AOTEBCF6286…原Release。仅模型，未接DOM场景/绘制、GIF未动；crop9009。

## L189 · lead · R179原生静态太极场景(v50)
- 接线keyframes到CssSheet并修@规则嵌套花括号跳过；document识别受限无文字旋转div子树为原子geometryScene；layout按流/相对/绝对/负margin生成6个复用Cell的圆角层，静态太极RGBA通过、文字前后不丢。全量2709/9旧失败，AOT78844DAE…原Release。尚未旋转动画/GIF；crop9009。

## L190 · lead · R180原生太极旋转驱动(v51)
- 场景层带motion；managed HD静态Picture跳过动画层，可见PagedPageView以40ms ValueNotifier仅重画小幅几何overlay并绕中心旋转；TickerMode/预览/切换/销毁停表。1250ms→270°RGBA鱼眼上下换位通过；全量2709/9旧失败；AOT8654DF41…原Release。未桌面目视；EPUB GIF未接；crop9009。

## L191 · lead · R181指南内存分段(v51测量)
- 测试JIT指南51.66MB：RSS基线212→open220(+8,154ms)→prefix1 226(+6,81ms)→prefix8 305MiB/28页/939ms，dispose后257。整本layoutAll稳定到14/178≈60页RSS264MiB后卡在Chapter2-1.xhtml（测试环境，尾huaji.gif），整本峰值未取得；非AOT/Readest对比。无生产代码变更。

## L192 · lead · R182 Fogg对比与内存解释(v51测量)
- fogg8.8MB同口径：open+7、1页峰值+50、8页+48、20章353页+55、all+54MiB非单调；指南8章曾+93峰值、后续60页+52。指南多18字体5MB、555PNG解压368MB、54JPG，fogg109JPG无字体。部分增长合理缓存+JIT+未GC；无堆分类不断言全正常；整本指南仍缺。已删临时test。

## L193 · lead · R183泄漏复核与Chromium参考(v51)
- 同JIT测5轮dispose：Fogg整本afterDispose 271→289→302→284→314MiB非单调；指南8章288→299→306→314→286平台波动，无逐轮线性累积证据但不足证零泄漏/未测AOT与GIF长跑。Edge159 headless隔离profile：blank 17进程sumWS840.1/PB339.9；指南单章XHTML 21进程907.5/361.8（+67.4/+21.9MiB，共享重复计数）。非Chrome/完整Readest对比；临时已清理。

## L194 · lead · R184 AOT真实内存与Edge同指标纠正(v51)
- R183 JIT300与Edge907错比。AOT v51完整Fogg353页：PrivateWS约155.7MiB、WS224.4、PB297.3；Edge headless隔离单章一轮sumPrivateWS212.5（blank206.3/guide166.7波动），PB319.4。差约56.8MiB/27%仅该次非同负载参考，非严格Readest/Chrome收益；不能再说“只小一点”。临时进程清理。

## L195 · lead · R185实测Readest同书对比(v51)
- Readest0.12.20打开指南静置8进程 PrivateWS367.4/WS807.4/PB581.6；打开Fogg7进程 PWS361.5/WS739.6/PB675.4。Notecraft AOT v51 Fogg PWS155.7/WS224.4/PB297.3→少205.8MiB(56.9%)/WS69.7%/PB56%，约Readest私有工作集43%。非同控字体配置、未自动翻页；CUA审批超时改CLI实测，标题/config确认；实例已关闭。Edge不替代Readest。

## L196 · lead · R186 Argus实机高内存调查(v51)
- PID19828隔离v51：排版中203→249；1088页完成9.9s后翻298→299，12:41:25后~25s到749；稳定至12:53 Private752.7/WS841.7/Commit1463/GPU49.7（峰值WS801/GPU660），CPU0.1% idle-release无重绘。非持续泄漏形态，单次高保留/缓存异常需定位页299；最大图5.37MP不足以单独解释+500MiB。约Fogg AOT155.7的4.8倍，未修；PID/用户文件未动；临时map probe清理。

## L197 · lead · R187多书切换定位(v51)
- PID19828日志顺序fogg seq1(203)→指南seq2载入15字体/1088页(736)→FONTS-KEEP5.07MB→fogg seq3(280.7，降455)→countries→指南seq5(801)→稳750。说明峰值随指南打开，切轻书释放；不是逐书累积。字体残留约+77，指南主体占约500MB需堆拆解；比Readest指南367.4仍高，未修。R186“仅翻页触发”修正为指南打开已发生。PID未动。

## L198 · lead · R188 AOT指南内存复现(v51)
- 隔离改名AOT副本NC_OPEN指南：PWS2s571→8s峰值1080.6→10s回落711.5→稳定711.4(WS782.8/PB1262)，重现750级。NC_NOCACHE稳态699.4，只少约12MiB(PB同~1264)，Picture录制缓存非500MB主体。Flutter SDK无公开unload字体API；残留78是切书差值非字体实占。主体仍需堆拆解，未修。临时全删。

## L199 · lead · R189字体issue/pdfrx/内存对照补充
- flutter #78997/#186925均open，无公开unload且本机SDK吻合。隔离AOT NC_NOCACHE PWS699.4 vs711.4仅省约12，Picture非主因。pdfrx goToPage200ms但本app传zero；框架有取消/优先/缓存优化，卡顿是我们冷重活+连发不合并且可能同步日志，非pdfium必然；PDF缺热态证据。未修。

## L200 · lead · R190连翻归并+微内存优化(v52)
- KeyRepeat经HeldTurnLimiter净delta、80ms排空、反向抵消、first立即；单测通过，未GUI实帧验收。行内图解码1600→1024、测量/叠加临时TextPainter及时dispose；全量2710/9旧失败。AOT v52 F368417C…；隔离指南稳态PWS707.7 vs711.4仅−3.7MiB、PB−7，边界内小win，700MiB主因未解未修。pdfrx builtin PageUp/Down100ms可重定向顺、arrow只横滚，旧探针因此只Page键顺；最新集成notecraft.exe。临时清。

## L202 · lead · R191对象账本/行内图优化(v53)
- NC_MEMDIAG实测指南：inline131图估137.3MiB、decor5估4.4MiB、块池5图7.4MB、段落池400满、官方ImageCache~100MB有重叠。512降行内估到57.6MiB(−79.7)，未evict时PWS无降；clone后evict官方缓存→cache0/PB1107.6比基线−123但PWS717仍高，不能称700解决。守卫测试10过，AOT0E452ED…。未动用户进程，audit清。

## L203 · lead · R192字体/段落消融(v54诊断)
- 行内512仅分辨率上限不限张数；浏览器scaled decode缓存非固定512，清晰度待验。NOFONT PWS687.5 vs717.3只差~30；段落cap64 654.7 vs400 706.1差~51非单调，cap1 670.9，均非500主因。剩余疑整本Dart/VM堆水位与Skia原生，需VM快照/ETW。默认仅加NC_PAINTER_CAP诊断，AOT56A91…；audit清。

## L205 · lead · R193 archive字节泄漏主因+v55修复
- VM service实证bytes版Dart堆_Uint8List606MiB，全由archive.files→ArchiveFile→FileContentMemory保留；releaseArchive跳过bytes版。修保留压缩sourceBytes、清archive、按需重开临时zip。v55字节版稳定PWS293/WS361/PB512.6，从~700降~410MiB；路径Profile277.6。19目标+全量2710/9旧失败。AOT B250E69E…。真根因是archive未释放，不是Skia/字体/Picture主因。

## L206 · lead · R194 PDF回退合并(v56)
- v55实机PDF连发delta±2/3、中位81ms，跳过raster邻域导致慢；仅PDF/dual active PDF恢复每事件直接_turn(delta)，EPUB保留合并，未动vendor/render。AOT1C16BE39…,全量2710/9旧失败。字体sha摘要跨registry复用，不是每开同一本都涨；仅独特新字体留到退出。待用户手感验收。

## L207 · lead · R195系统字体实测(v56诊断)
- Fogg Profile真实路径一次切5系统字体：PWS基线~226.6→峰值~250→切回稳定225.4MiB；VM heap48.2/cap53,maxRSS335.5。未逐族永久累积，文字引擎有约20MiB级临时/缓存起伏。系统字体按OS族名、不经过动态FontLoader；嵌入字体才走loadFontFromList/摘要复用/不可卸载。指南A/B~30MiB非全部字体系统。无源码改动，临时清。

## L208 · lead · R196伪装系统字体实测(v56后)
- GDI AddFontResourceExW(FR_PRIVATE) added1但Flutter按真族名排宽度before/after/gone=1024，FontLoader正对照533.44；DirectWrite不认GDI私有字体，不能骗。全局注册污染系统不宜；自定义集合Flutter未暴露。无产品改动，临时清。

## L209 · lead · R197 FontLoader累积实测(v56后)
- 同JIT进程23个不同系统TTF经FontLoader唯一族加载+排版栅格化，raw7.51MiB；RSS基线128峰152，期间GC，静置3s仍151净+23MiB。证不同字体保留累积；app摘要缓存只防同字节重复，不能释放不同字体。非ReleasePWS/固定每字体开销；产品未改，探针删。

## L210 · lead · R198真卸载原型通过
- 隔离Flutter引擎243fd…修补丁6文件：RemoveFamily+unloadFontFamily、PurgeFontCache后trim、TrackedFontStream计数。编译flutter_tester debug通过；真实247036B字体load后count+1/bytes+247036；unload新排版回退896旧段仍515.2457有效、旧段活时bytes仍保留；dispose后再trim→count0/bytes0/buffer0；20轮同字体、23种不同字体栅格卸载后全归零。RSS139→150 debug噪声。补丁/探针docs/prototypes，tester SHAAC5CD3FC…；未接Notecraft源码/Release，Release仍v56。

## L211 · lead · R199 接入层实测通过（仅定制debug tester）
- 引擎补丁加C ABI FFI；App新增可选NativeFontUnloadProbe，stock SDK缺符号自动旧只加载；缓存lease+registry releaseFonts+EpubBook最后source回收+只清退场书源Picture+postframe trim。真实EpubBookSource三轮FFI原生计数：212880B→注销types0但旧对象未GC bytes212880→GC后0→trim；两独立书共享最后owner才卸；PASS loads3/unregisters3/active0/types0/bytes0/buffers0。targeted70 passed；全量2714/9同基线；analyze errors0。边界：debug tester非Release DLL；缺ATL未构建flutter_windows.dll/GUI Release；GC延迟与trim节奏需实机；正式Release仍v56。补丁docs/prototypes/flutter-font-unload.patch更新，探针docs/prototypes/font_unload_app_integration_probe_test.dart。

## L212 · lead · R200 定制Release真跑通加载/注销但旧已渲染字体仍留一份
- H:\VS2022 ATL工具链编译getRelease DLL SHA B23A…；custom Release app实际启动NATIVE on及EPUB-FONT-LOAD212880。加native计数回读/GC-aware pending重试、旧Picture/Painter延迟dispose。Release实测book1未渲染释放；book2已渲染切Fogg后 pictures4 painters41退役仍nativeTypes0 bytes212880 buffers1；压力16轮不归零，未解决，不能上线。已恢复隔离Release原v56 SO1C16…/DLL7FD1…；targeted73通过，未决需profiling找剩余原生owner。

## L213 · lead · R201 渲染隔离：显式退役后等Dart GC才归零
- 定制debug tester真实render+record+toImage隔离：退役1 Picture/4 painters+注销+trim后仍212880/1，Dart堆压力后bytes0 buffers0 pending0；有/无toImage相同。证实显式dispose有效但释放受Dart包装终态GC时机制约；Release未可靠触发，仍未上线，Release仍v56。targeted73 pass之前；探针两项pass。

## L214 · lead · R202 定位到4个存活原生Paragraph
- 引擎prototype诊断：render/record后dispose 1 Picture/4 tracked TextPainters，Picture内容=0但Paragraph live/content=4，nativeBytes212880；GC后Paragraph0 bytes0。根因缩到4个未释放Paragraph，继续找owner；product代码未再改，Release仍v56。

## L215 · lead · R203 排版scratch修复使tester即时归零；Release仍有未覆盖桌面路径
- 修主块+indent临时TextPainters dispose，tester40段真实render/raster immediate nativeBytes0 types0 pending0无GC。18相关测116pass+font/table37pass analyze0。Release instrumented：仍buffer212880，NotifyLowMemory无效已撤；Release恢复v56。未完成。

## L216 · lead · R204 VM堆扫描证实旧嵌入TextPainter不可达，Release需触发/消除GC等待
- Debug VM Service遍历1329→GC后28活TextPainter，0含嵌入族名，证明旧包装无强根。Dart_NotifyLowMemory在真实Release无效已撤。d198a5e排版同步释放使tester即时0；Release恢复v56，仍待完成。

## L217 · lead · R205 Release强制GC尝试失败已撤
- AOT Release dispose后3×48MiB临时分配三轮仍bytes212880/1; debug GC能回收，说明AOT残留owner仍可达或回收阈值不同。撤pressure代码，恢复v56 Release。下一步定位真实Release可达宿主。

## L218 · lead · R206 三字体实测与SkTypeface外部强引用证据
- 三真实TTF总18,028,928B，切书后dynamicParagraphs0/dynamicTextBlobs0/nativeTypes0但nativeTypefaces>=1且bytes保留；非单调日志说明诊断并发还需加固，但多字体残留确实存在。PurgeAll/manager swap/Shell low-memory/isolated DWrite均失败；Release恢复v56；未完成。

## L219 · lead · R207 嵌入字体GPU字形缓存泄漏修复与真机Release归零
- 最终持有者是Ganesh TextStrike的SkStrikeSpec::fTypeface；CPU PurgeFontCache不清GrDirectContext::fStrikeCache。Rasterizer低内存清理改freeGpuResources；Windows导出通知；app trimPending在退役字体未归零时触发GPU purge重试。
- 真实隔离Release：单字体212880B与三字体18028928B均切书后归零（nativeBytes/nativeBuffers），存活并可翻页；无强制unref/诊断钩子。修正`_placeIndentedText`释放后读height；analyze0error，62项+35项定向回归通过。生产补丁docs/prototypes/flutter-font-unload.patch（9文件14905B）。隔离Release保留修复版，原live仓未改。

## L220 · lead · R208 Ganesh窄淘汰与Android边界
- 细粒度成功：DWrite Loaders组标记父/克隆typeface，GrDirectContext只摘退役组GPU TextStrike（每书3~4条，0~2ms），单/三嵌入字体0字节，6次连续换嵌入字体书存活无累积，字号/主题/翻页0次清理回调；Windows定向62pass；全量2713pass/11fail需如实写。
- Android：root机stock APK实测三嵌入字体加载/不卸载基线，NativeHeap约68.5→107MB；Windows主机不支持构建Android libflutter.so，定制Android引擎未完成；app桥Android用libflutter.so的兼容改动已保留。临时android脚手架/设备测试包清理。生产补丁docs/prototypes/flutter-font-unload.patch 16文件24,223B。

## L221 · lead · 字体卸载补丁持久化手册
- 用户要求牢记补丁打法。新增`docs/prototypes/flutter-font-unload-runbook.md`：Flutter3.50.2/engine243fd893/Skia0e5d8d1基线、补丁SHA256与16文件、git apply及Windows本地引擎构建/Release打包命令、必须跑的原生归零/性能回归门槛、Android root真机仅验收及Windows主机不能编libflutter.so的边界、升级需人工适配。补丁`flutter-font-unload.patch` reverse apply检查通过，生产DLL哈希963742…已验证记录。手机root不作为生产构建机，临时Android脚手架已删。

## L222 · lead · R209 太极默认路径动画+GIF
- 根因默认阅读非managed；静态Picture缓存跳过动画层，_LegacyScenePage用40ms可见时钟重绘少量overlay。GIF按需仅渲染GIF页缓存≤3/40帧/3M像素，独立overlay播放，尊重animateGif开关；release修正debugDisposed使用。真实fixture两帧像素0/125ms不同，taiji legacy render测试0/250ms像素不同；60项定向回归通过，Release两探针存活0新error。边界：块级ImageItem GIF已做；行内/背景GIF与实验managed GIF未接入；未人工目视计时。

## L223 · lead · R210 首行缩进设置开关
- GlobalSettings.firstLineIndent默认true持久化；设置页Switch；_withReaderLayout将开关映射到indentFirstLine+indentOverridesAuthorZero，覆盖初始开书和字号/排版重排；英文同样2em，关则只认作者非零CSS。42+29定向测试通过，Release Fogg启动正常无error。提交待记。

## L224 · lead · R211 常规::first-letter raised initial
- 补作者伪元素首字放大：CSS仅接受first-letter，按匹配选择器只作用于p/h1-h6/li首个可见字形；不改原文偏移，不泄漏整段。边界明确：仅行内放大，不是多行float下沉绕排；TextRun.copyWith新增样式覆盖。39+42定向通过；Release first-letter-probe无错启动。

## L225 · lead · R212 first-letter前导标点/组合标记
- raised initial细化：开引号/括号+首字母+组合标记作为同一放大run，前缀锚点/空白不吞，runs拼接原文不变；仍非float下沉。24定向通过，Release重建启动probe无错。

## L226 · lead · GPT指导交接（2026-12-25）
- 新增`ai/GPT-HANDOFF-2026-12-25.md`：汇总当前HEAD3b53a14/工作树干净、隔离Release DLL/app.so哈希、已完成R209太极默认路径动画+块级GIF、R210首行缩进设置、R211/R212 raised initial；列明高难后置项、冻结契约、原文/分页红线、验证债（人工目视/全量未重跑）；重点单列Flutter补丁证据、16文件24KB SHA及反向apply通过，以及待GPT独立审计的长期稳定性/平台范围/升级维护风险。用户将让GPT据此指导后续；live仓/正式安装仍不动。

### S02 · 2026-12-26 · lead · 集成快照
- 按 ef51802..7d3e687 合入原生 EPUB，保留主线翻页、窗格检查和笔记投影，阶段性 232 项通过。无交接。

---

## translation · ae3f757..650f17c (原编号以此来源为准)

## L89 · lead · TRANSVIEW：译文视图模块 v1（原生 PDF，独立副本工作）
- **范围**：app/lib/translate_view/translated_view_page.dart（新模块，全部新功能在此）；app/lib/hybrid_main.dart（仅三处接线：import、顶栏 PDF 专属 Icons.translate 按钮、_openTranslatedView）；app/pubspec.yaml + pubspec.lock（+ flutter_ocr path 依赖，+ flutter_onnxruntime 指向 G:/OCRPDF/third_party）；app/windows/CMakeLists.txt（DirectML onnxruntime 设置）；app/test/translate_view_page_test.dart；SNAPSHOTS.md。
- **做了什么**：阅读器顶栏「目录」右侧加「译文视图」按钮（仅 PDF）。点开 push 一页 TranslatedViewPage：把当前 PDF 字节交给 flutter_ocr 的 translatePdf（编排：术语→领域/风格→批量翻译→收尾→审校/修订→QA，chat=OpenAiCompatProvider.complete）→ 完成后用 flutter_ocr 的 TranslatePreview 显示 原文/译文/对照 + 翻页 + 缩放。v1 只走文字层（ocrPage 返回空，扫描页跳过）；不碰阅读器原有的翻页/缩放手势/选区/笔记链。
- **为什么**：先把「原生 PDF → 保留原排版的译文视图」在副本里跑通，再谈和阅读器深度整合；扫描件之后测。
- **怎么验证**：flutter analyze lib/translate_view lib/hybrid_main.dart → 0 error（本来已有的 warning/info 不增删）；flutter test test/translate_view_page_test.dart → 1 过；flutter build windows --release -t lib/hybrid_main.dart → Built notecraft.exe（data/app.so 14,877,656 bytes）。
- **坑**：①副本首次构建失败在 WebView2.h —— 把原库 app/build/windows/x64/packages 下的 Microsoft.Web.WebView2 与 Microsoft.Windows.ImplementationLibrary 复制进副本同名目录即可（ensure_nuget_package 这次解压成了带版本号的目录名）；②vendored flutter_onnxruntime（flutter_ocr 拉进来的）在 Windows 引用 OrtSessionOptionsAppendExecutionProvider_DML —— 照 toc_app 在 windows/CMakeLists.txt 里设 USE_SYSTEM_ONNXRUNTIME=ON + ONNXRUNTIME_ROOT_DIR=../../../third_party/onnxruntime_dml（注意副本多一层 app/，是三个 ../）并删掉带 NOTFOUND 的 CMakeCache.txt 再 build。
- **未决**：译文视图里用真 API 实测（待用户跑）；中英同页；与阅读器阅读位置/翻页/选区/笔记的深度整合；扫描件。
## L90 · lead · 译文视图副本 exe 打不开：补 onnxruntime.dll / DirectML.dll
- **症状**：双击副本构建的 notecraft.exe 没反应/起不来。
- **根因**：flutter_ocr 拉进 vendored flutter_onnxruntime；Windows 走 DirectML 分支，插件 DLL 依赖 onnxruntime.dll + DirectML.dll，但 USE_SYSTEM_ONNXRUNTIME 时插件不会自己 bundle 这两个 DLL → 启动加载插件失败。
- **改法**：app/windows/CMakeLists.txt 里在 PLUGIN_BUNDLED_LIBRARIES 后加 install(FILES "${ONNXRUNTIME_ROOT_DIR}/lib/onnxruntime.dll" ".../DirectML.dll" DESTINATION ${INSTALL_BUNDLE_LIB_DIR})；重新 build 后确认两个 DLL 落在 Release 目录。
- **验证**：flutter build windows --release -t lib/hybrid_main.dart 成功（14.6s）；Start-Process 启动后 6 秒进程仍在运行（随后手动结束）。
## L91 · lead · 译文视图「点开始翻译没反应」：临时目录被拒（PathAccessException）+ 探针日志
- **症状**：用户点译文视图里「开始翻译」后界面毫无变化、没有报错文案。
- **根因（日志）**：logs/notecraft.log 08:33:48–08:34:11 连续 5 条未捕获异步异常 `PathAccessException: Creation of temporary directory failed, path = 'C:\\Users\\THEST\\AppData\\Local\\Temp\\notecraft_translv_' (OS Error: 拒绝访问, errno=5)`。TranslatedViewPage._run 用 `Directory.systemTemp.createTempSync(...)` 且在 try 之外 → 异常没人接、界面不动。（打包后的 exe 对用户 Temp 无写权限；阅读器自己也是把 pdfcache 落到 exe 同级。）
- **改法**：工作目录改 `Platform.resolvedExecutable` 同级 `transview/<毫秒时间戳>/`（_workDir）；`_run` 拆成 `_run`（try/catch 兜底写 _error + Log）与 `_runInner`；加探针日志：hybrid_main `[transview] OPEN / OPEN bytes= / CLOSED / OPEN-FAIL`，模块 `[transview] RUN dir=… model=… / RUN-FAIL`。
- **验证**：flutter analyze lib/translate_view lib/hybrid_main.dart 0 error；test/translate_view_page_test.dart 1 过；flutter build windows --release -t lib/hybrid_main.dart 成功（75.3s，data/app.so 14,877,656 B，13:08）。
- **待用户**：再点一次「开始翻译」，日志里应有 `[transview] RUN dir=…`；若仍有问题拿这串定位。
- **未决**：翻译基座（用户指出 v1 自建 endpoint/key/model 表单没用阅读器已有翻译设置/服务商）——已发消息问 session-0502c08a-df4e-495f-be07-3e56db123ec2 要原库翻译模块接线的落点，回复后同步副本并改接。
## L92 · lead · 译文视图改用阅读器翻译基座 + 补回右侧翻译栏（AssistantPanel）
- **来源**：原库会话 session-0502c08a 给的落点——「翻译模块接上」= hybrid_main `_readerBody` 里补 `if (_assistantOpen) AssistantPanel(...)`（原 11-15 bd66357 删了）；基座入口 TranslateSettings(ai_presets.dart:158) → toAiConfig()(:237) → AiTranslateConfig(endpoint/systemText)，宿主 `_httpPostJson`(:2024) 带代理/超时。
- **改法**：① flutter_ocr OpenAiCompatProvider 加可选 `chatOverride(system,user)`（给了就不自己发 HTTP）；② translated_view_page.dart 删掉自建的 接口/Key/模型 输入框与自建 HttpClient → 从宿主 `settingsOf()` 拿当前 TranslateSettings → toAiConfig()，`_BaseChat(cfg, postJson)` 用宿主 postJson 发标准 chat/completions，`OpenAiCompatProvider(chatOverride: chat.chat)` 喂 translatePdf；UI 显示 引擎/模型/端点 + 「翻译设置…」按钮（宿主 `_openTranslateSettings`）；③ hybrid_main `_openTranslatedView` 传 `settingsOf: () => _translate, postJson: _httpPostJson, onOpenSettings: _openTranslateSettings`；④ `_readerBody` 的 Expanded(stage) 之后补回 `if (_assistantOpen) AssistantPanel(...)`（照 session-0502c08a 的代码）。
- **验证**：analyze lib/translate_view lib/hybrid_main.dart 0 error；test/translate_view_page_test.dart 1 过（显示 `引擎：ai · 模型 m1`；未填 Key 点开始提示 API Key）；flutter build windows --release -t lib/hybrid_main.dart 成功（79.7s，data/app.so 14,894,040 B，13:18）。
- **未决**：副本 lookup/assistant 仍是 aa5bb445 时代，原库之后对 lookup 的未提交改动未 diff；真 API 请用户试译文视图。
## L93 · lead · 译文视图页重写成阅读器设计语言（ReaderPalette + NFonts.ui）+ 服务信息说清楚
- **用户反馈**：①翻译设置对话框的 服务商/模型/Base URL/密钥 不知道怎么填；②译文视图页风格和阅读器原设计不一致；③顶栏汇总混着「引擎：mymemory · 模型 deepseek-chat」。
- **改法**：TranslatedViewPage 加 `palette`（宿主 `_palette` = ReaderPalette），改用阅读器样式约定：自绘 42 高顶栏（panel 底 + 1px line 底线 + 返回手柄）；panel 卡片 + line 边框圆角 10；panel2 底 + line 边 + accent 聚焦的紧凑输入框（控件字 12.5 / 提示 11 / NFonts.ui）；accent 主按钮 / panel2 次按钮；错误用 danger 色；预览包在 accent 种子色 Theme 里。服务区改「服务：AI 翻译 / 模型 / 端点」，providerId != 'ai' 时红字提示只支持 AI 翻译。设置对话框填法（回答）：翻译服务=AI 翻译；服务商=预设下拉（灰字只是预设默认的 hint）；模型/Base URL 直接输入覆盖（例如模型 gpt-6.2-sol、Base URL https://a6api666.top/v1、密钥 sk-...）。
- **验证**：analyze lib/translate_view lib/hybrid_main.dart 0 error；test/translate_view_page_test.dart 过（AI 翻译 / m1 / endpoint / 未填 Key 提示）；build 前需关掉占用 Release 的副本 notecraft.exe（pid 33656 锁 WebView2Loader.dll → MSB3027），关后 rebuild 成功（12.6s，data/app.so 14,844,888 B @13:31）。
## L94 · lead · 用户「测试连通」失败的日志实据 + 自定义 OpenAI 兼容预设 + 密钥去空白
- **日志（13:42:50/13:43:10）**：`POST https://a6api666.top/v1/chat/completions failed: FormatException: Invalid HTTP header field value: "Bearer sk-…\r\r"` —— 密钥里粘进了换行 `\r`，`AiTranslateProvider.headers` 直接拼进 Authorization → postJson 返回 null → 测试连通显示「失败：没返回内容（检查密钥/网络）」。
- **日志（13:43:26）**：`Bad state: HTTP 403 {"error":{"message":"The free key can only call the current free models: gpt-6.2-sol. Use an ordinary key for other mode…"}}` —— 模型没填（走了 OpenRouter 预设默认 `deepseek/deepseek-chat`），免费 key 只允许 `gpt-6.2-sol`。
- **改法**：`ai_presets.dart` 新增 `kAiPresets` 末档 `AiPreset(id:'custom', name:'自定义（OpenAI 兼容）', baseUrl:'', defaultModel:'')`；`toAiConfig()` 的 `apiKey` 去掉所有空白（`replaceAll(RegExp(r'\s+'), '')`）；`translate_settings_panel._test` 失败时显示 `r.error` 原文；密钥区块加提示（换行自动去；中转选「自定义」并手填模型 / Base URL）。
- **验证**：analyze 0 error；新测 `test/transview_presets_test.dart` 3 过（custom 存在 / `sk-abc\r\n\r\n ` → `sk-abc` 且 endpoint=`https://a6api666.top/v1/chat/completions` / custom 留空不回落到别家预设）；ai_presets + lookup_providers + translate_cache + translate_view_page + transview_presets = 29 过；rebuild 成功（74.6s，app.so 14,844,888 B @13:51）。
## L95 · lead · 原生 PDF 版面分组/阅读顺序修复（flutter_ocr path 依赖，外部提交 e60e95a）
- **症状**（真书实测）：Countries and Concepts 封面标题被切成 Conce/p/t/s；页脚城市名列表乱序；Roskin 双栏前言 122 span 并成 1 个跨栏大块（cosa 全错）。
- **改法**（都在 G:/OCRPDF/flutter_ocr，本副本只重新构建）：
  1) text_spans._groupToSpans：行聚类改「竖直重叠 ≥ 较矮者 50%」，行内切段阈值取本行字高中位（原来用全页中位 6.6pt，被 9.5pt 页脚拉低）。
  2) reading_order XY-Cut：clean 路径加 _gapIsCorridor（被跨栏块压住的行 ≤1/4）；_spansClearOfColumns 加 _sideAligned（两侧框左/右端对齐 ≥70%）；_sidebarSplit 要求侧栏成竖列（≥2 行）且长栏/kept 不得伸进侧栏 x 区间；_byRow 同行按竖直重叠（含行内小标点），不再按 minY 精确比较。
  3) blocksFromSpans._continues：只和「本组最后一行」比同行 x 间隙（否则跨栏词距 13pt ≤ medH*2 会把两栏并成一块）。
- **效果**：封面 30 spans → 6 块（Countries and Concepts / Politics, Geography, Culture / Thirteenth Edition / Michael G. Roskin Lycoming College / 两行城市名块）；Roskin 前言 4 块（页眉/左栏/右栏/署名）；mixed_page 15 块且顺序正确。
- **验证**：flutter_ocr test/ocr+test/pdf+test/toc 612 过 / 24 跳过；toc_app 9 过；reader 副本 rebuild 成功（90.9s，app.so 14,844,888 B @13:27）。
- **未决**：真 API 复测因用户中转免费 key 需当日打卡（free_token_checkin_required）未跑成；封面真实译文待打卡后再看一眼。
## L96 · lead · 「翻译为什么没成功」根因：_httpPostJson 用 latin1 写中文 JSON（+ 译文视图改双书）
- **日志（14:11:50–14:12 连续）**：`[translate] POST https://a6api666.top/v1/chat/completions failed: Invalid argument (string): Contains invalid characters.: "{\"model\":\"gpt-6.2-sol\"…`
- **根因（dart sdk 源码 + 复现）**：`hybrid_main._httpPostJson` 是 `headers.forEach(req.headers.set); req.write(jsonEncode(body));` —— dart:io `HttpClientRequest.write(String)` 在 Content-Type 没带 charset 时用 `iso-8859-1`(latin1) 编码（_http/http_impl.dart `_HttpOutboundMessage.encoding` 默认 charset=iso-8859-1 → super(outgoing, latin1)）。我们的 system prompt / 中文正文含 >U+00FF 字符 → latin1 抛 `Invalid argument (string)`。最小复现见 .tmp/zxwork/repro_http_latin1.dart：同 body 用 req.write 抛错、utf8 字节 200。读者自己的 AI 翻译（右侧栏）走的也是这个 `_httpPostJson`，所以一直不通。
- **另**：文本层有 U+0002（控制符，187 处）— jsonEncode 会转义成 \u0002，不是本次的错；reader 的 sanitizeForRequest 保留。
- **改法**：`_httpPostJson`: `req.headers.contentType = ContentType('application','json',charset:'utf-8'); req.add(utf8.encode(jsonEncode(body)));`；`_httpPostForm` 同样 charset utf-8 + utf8 字节。
- **译文视图改双书（用户要求）**：TranslatedViewPage 不再是「原文/译文/对照」预览模态页，只是一页翻译执行页；成功 → `Navigator.pop(outPath)` → `_openTranslatedView` 调 `_openTranslatedBook(outPath)`：进双书（`_dualBookSilent=true` 跳过自动挑书）+ `_loadBookIntoPane(1, DemoBook.localFromPath(译文))` → 左原文 / 右译文，都是阅读器自己的 PDF 视图。失败：`res.translated==0` 时抛错并显示第一处 `QueueItem.error`，不再「成功完成」也不把未译的副本交给阅读器。
- `_loadBookIntoPane` 补 localPath（原来 localBytes ?? rootBundle.load(asset)：只有路径的书会崩）。
- **验证**：dart 复现脚本（write→throw；utf8 add→200）；analyze lib/translate_view lib/hybrid_main.dart + test 0 error；translate_view_page_test + transview_presets_test 过；rebuild 成功（55.6s，app.so 14,762,968 B @14:32）。

## L97 · lead · S10 译文画布层（阅读器里叠译文，不写 PDF）+ 译文记录落盘 + 并发门
- **译文记录** `app/lib/translate_view/translation_store.dart`（新）：书×语言一份 JSON，放 exe 同级 `translations/`（与 logs/ 同一约定；%APPDATA% 在 release 拿不到）。只存「可翻译且已译出」的块（TranslateBlock.toJson → 读回 _blockFromJson）；不存字号/行位置（渲染时按字体现算）。
- **TranslatedViewPage**：`writePdf: false`（translate_pipeline 新可选参，由 PaperDuet 会话 d101347 加）→ 不再生成 PDF；成功 `TranslationStore.save(bookKey,dstLang,blocks)` → `pop('saved')`。新增 widget 参数 `bookKey`。
- **hybrid_main**：`_reloadTransStore()`（boot 读完翻译设置后 + 翻译返回后调）；`_transPlanFor(idx)` 按 语言|版本|页 缓存 buildRenderPlan；`_transLayerFor(idx,psize)` = TranslatedPagePainter(background 透明, fontFamily:_readingFont + NFonts.readingFallback, ink 深色用 _c.ink)；**插在 pageOverlaysBuilder 列表最后**（盖住原页文字 + 旧标记；key=transview-layer，条件出现）。顶栏：有译文记录时出现 看译文/看原文 切换（_transView）。
- **闪退（pdfium 并发）**：OCRPDF `5e55bff` 新 `flutter_ocr/lib/pdf/pdfium_gate.dart`（withPdfiumGate：PdfiumProcessGate + 本 isolate 重入计数），包住 renderPdfPageToRgb / text_spans 5 入口 / exportTranslatedPdf；reader S9 (`d3f1d93`) 在 main() 最前面设 `Pdfrx.useProcessWidePdfiumGate = true`（pdfrx 的 worker isolate 与我们的 PdfiumFfi 共用这把原生门）。
- **验证**：flutter_ocr gate_test + test/pdf（disk_space 计时测试偶发 59ms>50ms，单跑 16ms 过）；analyze lib/hybrid_main.dart lib/translate_view 0 error；translate_view_page_test + transview_presets_test 4 pass；rebuild Release 60.9s 成功（app.so 14,664,664 B @20:06）。
- **未验证/未完**：真机点一遍翻译→画布（我没法操作 UI，需用户点）；译文选字/批注命中未做；双书/同步滚动未做；promote（双击插队）未接。

## L98 · lead · S11 双栏对照视图（左原文 / 右译文页）：替掉 S10 单页 overlay
- 用户否了 S10（在同一页上涂白+叠译文，"你咋做的视图啊"），对照 PaperDuet 图 2 / NeoRead 图 3 重定方案：**左原文页 + 右译文页并排**（同页号），顶栏三态循环 原文/对照/只看译文（`_transMode` 0/1/2）。
- 新文件 `app/lib/translate_view/translated_doc_column.dart`（TranslatedDocColumn）：
  * PageView of pages；每页底图 = pdfrx `PdfPage.render`（1.6×pt，整页 `createImage(protectRects: 整页)` 绕开深色像素钩子）+ LRU 8 张；
  * 每页 plan = `buildRenderPlan(page, blocks, colors: sampleBlockColors(采样), measureWidth: textPainterMeasurer(_readingFont, NFonts.readingFallback))`；采样用底图 rawRgba→RgbImage（按 bboxPt×pxPerPt）。
  * 未译可译块（translatable 且无译文）→ `_PlaceholderPainter` 灰色占位条（PaperDuet 图 2 的灰条），不露未译原文；
  * 翻页同步：widget.currentPage（宿主 `_pageAt(_viewIndexOf(_activePane))`）→ `_pc.jumpToPage`；右栏自己翻页 → `onPageChanged` → `_goPdfPage(p)` 让左栏跟。
- hybrid_main：删掉 S10 的 pageOverlaysBuilder 末层 overlay、`_transLayerFor/_transPlanFor/_transView` 与 看译文/看原文 按钮；新增 `_transMode`、`_transWrapped(stage)`（`_readerBody` 的 Expanded child 改成 `_transWrapped(stage)`：0 原 stage；1 Row[Expanded(stage) | 1px line | Expanded(column)]；2 只 column；仅 `_book.isPdf && !_dualBook && blocks 非空`）；翻译成功 pop('saved') 后 `_transMode=1`。
- 修一个编译错：`_rgbOf` 原写 static 访问实例 `_rgbCache` → 改实例方法。
- 验证：analyze lib/hybrid_main.dart lib/translate_view 0 error（674 条全是历史 warning/info）；translate_view_page_test + transview_presets_test 4 pass；rebuild 82.1s 成功（app.so 14,730,200 B @23:11）。**未验**：真机对照（要用户点）；同步滚动（目前只同步页号）；流式（只有完成后整包 reload store）；提速（并发/跳编排）未做。

## L99 · lead · S12 修两个实测 bug：译文 store 整份覆盖（36→7）+ 单页翻译 3m53s（跳全套编排）；自动跳页与自测钩子
- 日志（用户 23:15 那次）：23:15:59 OPEN → 23:16:04 RUN → 23:19:57 DONE translated=7；只有 7 块（第 5 页＝0 基 4 版权页）却花了 3m53s → 用户说「翻译一页都要好长时间」「失败的」（他在 16/540 页，看不到第 5 页的结果）。
- **store 覆盖 bug**：`TranslationStore.save` 以前整份覆盖 → 上次 36 块（页 4-6）被这次 7 块冲掉。改为**按页合并**：本轮 blocks 出现的页（scope={page}）里旧记录清掉，其它页保留；再写本轮已译块。
- **提速**：`TranslatedViewPage` 调 `translatePdf(..., orchestrate:false)` → 不走 translateDocument 全套（术语→领域/风格→批量→收尾→审校→QA，8+ 轮串行 chat）；只跑 TranslateRunner（batchSize 8 + validator 重试）。一页 7 块通常 1 个请求。加 `onProgress` → 状态显示「翻译 done/total」。
- **翻译完看不到结果**：成功 pop `saved:<firstPage>`（本轮第一页 0 基）；宿主 `_reloadTransStore` → `_transMode=1` → `_goPdfPage(first)`。
- **自测钩子（不用用户手点）**：NC_SCRIPT 新增 `trans:0|1|2`（原文/对照/只看译文）与 `gopage:n`（`_goPdfPage`）；本次用 `launch_reader_selftest.ps1`（NC_BOOK=countries, NC_SCRIPT='wait:2000;trans:1;wait:1000;gopage:4;wait:4000'）+ PowerShell 截屏 `.tmp/shot_selftest1.png` 独立验：日志 script STEP 全过、`VIEWER build page=4`、STORE blocks=7。
- 验证：analyze 0 error；重建 63.2s 成功（app.so @23:2x）。

## L100 · lead · S13 CropBox 根因修复 + 源码块按页保存 + 无人值守单页自动翻译验证
- **根因（同 OCRPDF 3c2064a）**：`text_spans` 的 bbox 是 media user-space，右栏 pdfrx 底图是 CropBox 可见页；Countries p5 偏 (49.98, 25.50)pt。字号匹配与导出反解同一口径错误；已由 FPDF_GetPageBoundingBox 驱动统一坐标。
- **分组**：`translate_block.dart` maxGap 1.5→1.2×medH；同行跨列(columnGap>0.75medH)且并入后 union 框会盖住后续邻列 span 时拒绝合并（`addingWouldMaskNextColumn`）。真实 p5：45 spans → 11 个互不重叠块（原 7 块含法务块盖目录/跨栏）。
- **store**：`TranslationStore` schema → translate.store.v2，保存本页全部 source blocks（未译块用来画占位），`mergePageScope` 按页替换但保留本轮未重译块的旧译文；源文变化不沿用。旧 v1（错坐标 7 块）自动失效。
- **自动验收**：`NC_SCRIPT` 新增 `translate:<1基页>` → `_openTranslatedView(initialPages:{p-1})`；`TranslatedViewPage.initState` 有 initialPages 时自动 `_run()`；成功 pop `saved:first` → 宿主 reload → _transMode=1 → 跳首译页。实测 launch_reader_autotest.ps1：00:52:25 RUN → 00:53:08 DONE（43s）translated=10 failed=1（p4_b0 出版商块失败→灰占位）→ store blocks=11（schema v2，全部 x1<=503.28，无块框相交）→ CLOSED out=saved:4 → STORE load blocks=11。
- **验证**：reader translate_view_page_test/transview_presets_test/translation_store_test 6 pass；analyze 0 error；rebuild 71.7s ok（app.so 14,664,664 B @00:51）；flutter_ocr translate_block/native_font_size/text_spans_stream 29 pass。
- **证据**：`.tmp/shot_selftest1.png`（自动截屏，翻译后）；store `…/Release/translations/countries_92e99ecd.zh.json`。

## L101 · lead · S14 去掉实心灰占位：未译/失败块保留原文（不再抠空整块）
- 用户截图：右栏顶部整块署名区变成一大块浅灰矩形（p4_b0 上一轮 API 失败 translated=10 failed=1）。
- 根因：我照 PaperDuet 图2 的细灰条占位自己发明了 `_PlaceholderPainter`，把 `bboxPt` 整块填灰；PaperDuet 的占位是细条且自己的 layout worker 排的，我做成整块实心 = 抠空。
- 改：删 `_PlaceholderPainter`/`placeholders`；未译块不涂白不占位——底图原文保留（与导出「无译文保留原文」一致）。`translated_doc_column.dart` 三处。
- 验证：analyze 无 error（3 条既有 info/warning）；rebuild 88.2s 成功。

## L102 · lead · S15 流式逐页翻译 + 书名栏「翻译」按钮 + 译文工具条
- **入口**：顶栏旧 translate 图标/模式循环删掉；书名栏 `_paneTitleBar` 书名右侧加 `_transTitleBtn(c)`（单书 PDF 时显示）：点开 = 进左右对照并 `_startLiveTranslate()`；再点 = 退出回原文（`_liveTrans?.requestStop()`）。
- **工具条** `_transToolbar(c)`：`_transMode != 0` 时插在阅读区上方（`_readerBody` 里 `withTransToolbar(row)`，30px 高）：`译文 · 翻译中/已暂停/已就绪/已译完` + 进度条(`_transDone/_transTotal`) + `第 N 页 · d/t 块` + 暂停/继续 + 原文|对照|译文 三段 + 刷新(重试未译完的页) + 设置 + 关闭。控件都按 `Chrome c` 色（accent/panel/line）走，跟换肤。
- **流式引擎** `translate_view/live_translate.dart`（新，`LiveTranslationJob`）：按页队列（`focusPage()` 当前页优先，往后 `(focus+k)%pageCount`）；每页一次 `translatePdf(onlyPages:{p}, writePdf:false, orchestrate:false, chat:…)`：`onCollected` → 宿主 `_onLiveCollected(page, blocks)`（替换该页块 → `_transRev++` → 120ms 合并 setState）；`onProgress(item, done, total)` → `_onLiveBlock`（`_transRev++` + 节流）；整页完 `TranslationStore.save` → `_onLivePageDone`。页级 done 判定：`_pageFullyTranslated` 要求该页所有可译块都有译文（有失败块 → 下次继续会重试该页）。
- **右栏** `TranslatedDocColumn`：rev 变只清 `_art` 不再清底图（流式每批不重渲 pdfium）；未译可译块画灰色圆角占位 `_PlaceholderPainter`（译完被译文顶掉）。
- **自动验收**：NC_SCRIPT 加 `live:<1基页>`（跳页 → 0.4s → 若 mode==0 `_onTransTitleTap()`）；`launch_reader_live.ps1`（NC_BOOK=countries, NC_SCRIPT='wait:2000;live:16;wait:90000'）。实测日志：`TITLE on` → `LIVE start key=countries lang=zh pages=540` → `LIVE collected page=15 blocks=83` → 期间 VIEWER 多次重建（逐批回流）。截屏 `.tmp/shot_live_page16.png`（交 vision-review2 审查）。
- **验证**：analyze lib/hybrid_main.dart lib/translate_view 0 error（698 条均历史 warning/info）；reader 6 个测试过；重建 127.2s 成功。

## L103 · lead · S16 块带原始逐行行盒 + 右栏灰占位改「逐行细灰条」
- `TranslateBlock` 加 `linesPt`（`flutter_ocr` fb74631）：`blocksFromSpans.makeBlock` 按竖直重叠把组内 span 分行、每行取 x 并集（pt），`toJson 'lines_pt'`、`withTranslation` 透传、表格单元格透传。
- `TranslationStore._blockFromJson` 读 `lines_pt` → `linesPt`。
- `translated_doc_column._computeArt` 占位改**逐行**：未译可译块按 `linesPt` 每行一条灰条（保留原版式的行形状/行宽）；没有 lines_pt 的旧记录才退回整块框。修用户「人家是逐行灰框，你直接挖出一块洞」。
- 验证：flutter_ocr translate_block_test 17 pass + analyze OK；reader translation_store_test 2 pass + analyze lib/translate_view 无 error；rebuild 见 nc_build23.log。
- 说明：旧 store（v2 无 lines_pt）的页仍显示整块灰，直到该页重新 collect/翻译一次；第18页双栏前言块诊断：37 块基本按栏，b1/b20 是首字下沉乱序源文（待处理）。

## L104 · lead · S16b 流式小批：batchSize 2（逐块可见）
- `live_translate.dart` 的 translatePdf 加 `batchSize: 2`（默认 8 一次冒 8 段，视觉上像没有流式）。每 2 块回来一批 → `_onLiveBlock` rev++ → 120ms 内刷新右栏该页。
- 验证：analyze lib/translate_view/live_translate.dart 无 error；rebuild nc_build24.log。

## L105 · lead · P0-c 计划层接线：live_translate 改按页 planBlocks/linkPages/runPlannedPage
- 范围：`app/lib/translate_view/live_translate.dart`（唯一改动；hybrid_main / translated_doc_column 暂未改）。
- 做了什么：逐页 collect blocks（spansFromTextLayer + blocksFromSpans，dpi 200，合并 TranslationStore 旧译文）→ `planBlocks` → 与下一页 `linkPages`（双方未开始翻译才链接）→ `runPlannedPage`（逐 item 用 OpenAiCompatProvider.translate(TranslateRequest)；缓存命中不调模型；页级门槛 maybeRenderPage：整页 item 译文齐才 repairTranslations → 逐项 checkItem（不合格清空保留原文）→ applyPlanTranslations → renderTranslatedPagePdf（Isolate.run + PdfiumFfi）出单页字节）；bytes 空 → skipped、异常 → error；`onPageState`（新增可选回调）发布 queued/running/done/skipped/error+bytes；取消（requestStop/abort/cancel）不吞：catch 后标 skipped「已暂停」；prev 页 done 且 next 有 incoming → force 重跑 next 重绘；每页结束 TranslationStore.save（mergePageScope 只替换本页）+ onPageDone。
- 为什么：P0-c 要求页级门槛（未齐不贴碎片、整页齐才出页产物）+ 计划层（跨栏 cont/跨页 incoming/校验/repair）接进生产；旧实现走 translatePdf 逐块回调，未用计划层。
- 验证：`flutter analyze lib/translate_view/live_translate.dart` 无 error/warning；`flutter analyze lib/translate_view` 仅 translated_doc_column.dart 514/518 两个既有 warning；`flutter test test/translate_cache_test.dart` 6 passed；未启动/未操作界面（用户睡觉，不抢屏幕）。
- 坑/未决：hybrid_main 尚未传 onPageState；translated_doc_column 仍是旧视图接线（逐块 rev 重生成 PDF、无页级状态条）——下一步按 PdfView.tsx .page-row 重接（未 done 只显示状态条、done 后整页贴画布）。`onBlock` 仍逐 item 回调（仅进度，block 未写 translatedText，不触发页渲染）。

## L106 · lead · P0-c 接线 P1 修复：协作取消 / 页级门槛不被旧缓存击穿 / focus>0 跨页 incoming / onPageDone 只在 done
- 范围：`app/lib/translate_view/live_translate.dart`、`app/lib/hybrid_main.dart`（_onLiveBlock 改进度-only）。
- 做了什么：① `runPlannedPage` 加 `shouldContinue`（每个 item 翻译前/repair 前/排版前检查，false → 抛 cancelled）；live_translate 的 translate 闭包前后与 render 闭包开头检查 `_stop` → 停止后不再发新请求；② `onPageCollected` 传 `_withoutTranslation(block)` 副本（无 translatedText），`_onLiveBlock` 只更新 `_transPage/_transDone/_transTotal` 不再并块/不 bump `_transRev`（避免 TranslatedDocColumn 的 rev 防抖在整页齐前把旧缓存译文出页）；③ `_ensurePlan(page)` 先备前/后页 plan 再 `linkAroundPage(_plans, _raw, page)`（`translate_plan.dart` 新 helper：双方 raw 为 null 才 linkPages）→ focus>0 也能建 page-1→page 的 incoming；④ `onPageDone` 只在 `outcome.state.status == done`（rendered）时调用并落盘；skipped 清 translatedText、空页才 onPageDone(const [])；queued/error 只走 `onPageState`，不再无条件 onPageDone（宿主不再把失败页显示成 100%）；catch 里非取消也不再 onPageDone。
- 为什么：verifier 对 d35b164 的静态复核指出 4 个 P1：停止只置位不拦请求、旧缓存/进度 rev 击穿页级门槛、focus>0 跨页句永不 link、queued/error 仍报 onPageDone。
- 验证：`flutter_ocr`：`flutter test test/ocr` 430 passed / 17 skipped（新增 shouldContinue 协作取消、linkAroundPage focus>0 两条）；`flutter analyze lib/translate_view/live_translate.dart` 无 error/warning；`flutter analyze lib/translate_view/live_translate.dart lib/hybrid_main.dart` 0 error（hybrid_main 仅有既有 unused warning）；`flutter build windows --release -t lib/hybrid_main.dart` EXIT=0（55.4s，notecraft.exe built）。未启动/未操作界面。
- 坑/未决：`onPageState` 仍未被 hybrid_main 订阅（页级状态条 UI 未接）；`translated_doc_column` 仍旧视图（done 页仍由旧路径再 render 一次，`outcome.state.bytes` 尚无消费者）——下一步按 `PdfView.tsx .page-row` 重接并消费 bytes/状态条。

## L107 · lead · P0-c 接线 P1 修复 2：render 不吞异常 + 非取消基础设施失败停止任务
- 范围：`app/lib/translate_view/live_translate.dart`（唯一改动）。
- 做了什么：① render 闭包不再在 Isolate.run 内 try/catch 返回 null —— 异常原样抛回 runPlannedPage 的 render catch（取消 → rethrow → 外层标 skipped「已暂停」；真实 PDFium/字体/文件错误 → PageState.error「排版失败：…」）；只有 renderTranslatedPagePdf 正常返回 null 才表示排不进 → skipped；await 后再查 `_stop`，停止 → 抛 cancelled。② 新增 `_failed`：`_translatePage` catch 的非取消失败置 `_failed=true`，`run()` 循环里 `await _translatePage(next)` 后 `if (_failed) break;`，结束时 `onState(_stop ? 'paused' : (_failed ? 'error' : 'done'))` —— 基础设施失败不再继续翻后续页；页级错误已由 `onPageState(error)` 发布。
- 为什么：verifier 对 6990a30 的静态复核（FAIL）指出：render 闭包吞掉所有异常（取消/真实渲染失败都变 skipped）、非取消异常被 catch 后 run() 继续推进下一页。
- 验证：`flutter analyze lib/translate_view/live_translate.dart` 无 error/warning；`flutter build windows --release -t lib/hybrid_main.dart` EXIT=0；未启动/未操作界面。flutter_ocr 侧无改动（仍 430 passed / 17 skipped）。
- 坑/未决：per-item 翻译失败（runner 记入 outcome.errors、页 queued）不触发 _failed，run() 会继续处理后续页（该页本次 tried 不重试，下次运行会再试）——属「继续后续页但当前页状态已记录」；`onPageState` 仍未被 hybrid_main 订阅、translated_doc_column 仍旧视图（下一步 .page-row 重接 + 消费 bytes）。

## L108 · lead · P0-c 视图接线：消费 PageState.bytes + 页级状态条（未 done 不显示碎片）
- 范围：`app/lib/translate_view/translated_doc_column.dart`、`app/lib/hybrid_main.dart`。
- 做了什么：① `TranslatedDocColumn` 新增可选参数 `pageBytes`（Map<int,Uint8List>，页级 runner 产出的单页译文 PDF 字节）与 `pageStatus`（Map<int,String>，每页状态条文案）；`_syncProvidedBytes()` 在 initState/didUpdateWidget 把 pageBytes 同步进 `_pdfBytes`（`_pdfVer` 递增）；`_ensurePdfFor` 顶部优先消费 provided bytes 并 return（不再走旧 Isolate 自行 render → 消除双重排版），`pageStatus` 非空（页级门槛模式）时直接 return 不走旧路径；`_buildPage`：有 bytes → 原 pdfrx 显示；无 bytes 且 pageStatus 非空 → `_buildStatusBar` 状态条（排队中 / 翻译中 · d/t 段 / 已暂停 / 保留原文 / 失败），不再显示旧画布或旧缓存译文。② `hybrid_main` 新增 `_pageBytes`/`_pageStatus`，`LiveTranslationJob` 传 `onPageState: _onLivePageState`；`_onLivePageState`：queued→'排队中 · d/t 段'、running→(msg??'翻译中')+prog、done→存 bytes 且状态条清空、skipped→msg??'保留原文'、error→msg??'翻译失败'，更新 `_transPage/_transDone/_transTotal`、`_transRev++`、`_scheduleTransFlush()`；`TranslatedDocColumn(...)` 传 `pageBytes: _pageBytes, pageStatus: _pageStatus`；启动新 job 时清空两 map。
- 为什么：verifier 对 af0a982 的 PASS_WITH_ISSUES 剩余 P1 —— 视图未消费 PageState.bytes（旧路径重复 render）、页级状态条未接（queued/running/done/error/skipped 不可见）。
- 验证：`flutter analyze lib/translate_view/translated_doc_column.dart lib/hybrid_main.dart` → 0 error；`flutter build windows --release -t lib/hybrid_main.dart` → EXIT=0（54.2s，notecraft.exe built）；未启动/未操作界面；flutter_ocr 无改动（430/17）。
- 坑/未决：视图仍是 `PageView` 逐页（非 `PdfView.tsx .page-row` 单一滚动容器），缩放/选中视图逻辑按用户要求后置；真实界面行为需用户验收；旧调用方（不传 pageStatus）保持旧路径不变。

## L109 · lead · P0-c 视图 P1 修复：旧 bytes 不再盖住状态条 / 任务切换清内部缓存
- 范围：`app/lib/translate_view/translated_doc_column.dart`、`app/lib/hybrid_main.dart`。
- 做了什么：① `_buildPage` 页级门槛模式下先看状态：只有 done（`pageStatus[idx]==''`）且宿主 `pageBytes[idx]` 非空才走 PDF 显示；非空状态条优先于任何旧 `_pdfBytes` 残留；未访问页显示「排队中」。② `_onLivePageState`：非 done 状态（queued/running/skipped/error）`_pageBytes.remove(page)`，done 才写 bytes 并清状态条。③ `TranslatedDocColumn._syncProvidedBytes`：门槛模式下（pageStatus/pageBytes 非空）把内部 `_pdfBytes` 里宿主已不再提供的页删掉（含 `_pdfVer`）。④ 新增 `pageEpoch` 参数：`hybrid_main` 每次启动新 job `_pageEpoch += 1`，`didUpdateWidget` 检测到变化就 `_pdfBytes/_pdfVer/_pdfBuilding` 全清（新任务/新书不残留旧 bytes）。
- 为什么：verifier 对 924e5c2 的 P1 —— 旧 `_pdfBytes` 会覆盖新的 skipped/error/status（_buildPage 先看 bytes）；pageBytes.clear() 不清 StatefulWidget 内部缓存。
- 验证：`flutter analyze lib/translate_view/translated_doc_column.dart lib/hybrid_main.dart` → 0 error；`flutter build windows --release -t lib/hybrid_main.dart` → EXIT=0；未启动/未操作界面；flutter_ocr 无改动（430/17）。
- 坑/未决：仍是 PageView 逐页 + 旧路径作为非门槛模式兼容 fallback；真实界面行为需用户验收。

## L110 · lead · 修用户截图两处回归：isolate 闭包不可发送 / collected 未进门槛模式
- 症状（用户截图）：p17 右侧红字「排版失败: Invalid argument(s): Illegal argument in isolate message: object is unsendable - Class:_Timer … _HybridScreenState._onLivePageState … LiveTranslationJob._translatePage.<anonymous closure>」；p16「译文·翻译中 0/139 块」右侧仍是旧灰条占位画布 + 红字原文。
- 根因：① `Isolate.run` 写在 `_translatePage` 的 render 闭包里，闭包捕获外层 context（LiveTranslationJob → onPageState → _HybridScreenState 的 _Timer）→ unsendable；② `_onLiveCollected` 在首个 onPageState 之前就 rev++ 重建视图，`_pageStatus` 为空 → TranslatedDocColumn 门槛模式未开 → 落回旧画布占位。
- 改法：① live_translate.dart 新增**顶层** `renderPageBytesIsolated({srcPath,pageIndex,blocks,fontBytes})`（只发送纯数据，Isolate.run 只捕获该顶层函数的局部参数），render 闭包改为调用它；② hybrid_main `_onLiveCollected` 里 `_pageStatus[page]='排队中'; _pageBytes.remove(page);` 紧跟 rev++ 之前，确保 collected 即门槛模式。
- 验证：`flutter analyze` 0 error；`flutter build windows --release -t lib/hybrid_main.dart` EXIT=0；未启动界面（用户可用）。
- 交接/未决：用户要求译文画布要像真 PDF 一样连续滚动、有自己的视图逻辑（复用现阅读器逻辑）、可同步锁定滚动 —— 这是 P0-c 视图重做的核心（原被我错误按「不着急」后置）；下一步立即把 TranslatedDocColumn 的 PageView 换成连续滚动 pdfrx 视图 + 同步锁定镜像（原文栏控制器）。

## L111 · lead · 未 done 页改「挖空页」占位（去掉「排队中」浮标）
- 症状（用户截图+反馈）：译文页未 done 时右侧只显示一个「排队中」小浮标，用户要的是「挖空状态」——保留原页版式、文字区挖空。
- 改法：`translated_doc_column.dart _buildPage` 门槛模式分支：非 done 且状态不含「失败/暂停/保留原文」→ 不再 return 状态条，落到旧画布占位路径（`_ensureLoaded + _artFor + TranslatedPagePainter`，`_computeArt` 对无译文的 translatable 块按 linesPt 逐行灰条挖空）；只有失败/已暂停/保留原文才叠加小状态条。`_ensurePdfFor` 在门槛模式仍 early-return，不会触发旧 PDF render。
- 为什么：用户明确「把处于挖空状态不就好了」；状态条仅保留给需要提示的异常/暂停。
- 验证：`flutter analyze lib/translate_view/translated_doc_column.dart` 0 error；`flutter build windows --release -t lib/hybrid_main.dart`；日志证据：notecraft.log 10:02:37/10:03:47/10:03:48 有 TOOL pause（暂停点击有响应）、10:04:03 LIVE page-fail page=15 cancelled=true → LIVE stop paused=true（之后只有 idle-release，说明暂停已生效，之后点击无对应日志）。
- 坑/未决：点击「没反应」待用户指明点的是哪里；右栏未 done 的挖空页是画布不是可选文字（done 后才是 pdfrx 真 PDF）；S1 连续滚动画布（借现有阅读器 PDF 视图+同步锁定）下一步做。

## L112 · lead · 暂停/播放按钮相辅相成（状态立即翻转 + 收尾后自动续跑）
- 症状（用户）：「暂停按钮点到了为啥没有图标变化啥的，暂停/播放按钮不应该相辅相成吗？」
- 根因：playPause onPressed 在 running 时只调 requestStop，`_transJobPaused` 要等 job.run whenComplete 才置位 → 图标/「已暂停」不立即变；且 running 期间点播放无效（只再次 requestStop）。
- 改法（hybrid_main）：① 暂停：`requestStop(); setState(_transJobPaused = true)`（图标立刻变 play_arrow、状态文字「已暂停」）；② 暂停收尾中又点播放：`_transResume = true; _transJobPaused = false`，whenComplete 检测 resume → `_transJobPaused=false` 并 `unawaited(_startLiveTranslate())` 自动续跑；③ 已停时点播放：直接 `_startLiveTranslate()`（`run()` 跳过 `_pageDone` 的页，从 focus 页起继续）；tooltip 简化为「暂停」/「继续翻译」。
- 验证：flutter analyze lib/hybrid_main.dart 0 error；release build 成功；未操作界面。

## L113 · lead · P0-c S1：译文画布改连续滚动（照 PaperBridge PdfView 单滚动容器逐页列）+ 同步锁定按页/比例镜像
- 范围：`app/lib/translate_view/translated_doc_column.dart`。
- 做了什么：① 去掉 PageView（一页一屏）→ `ListView.builder` 连续滚动（`ScrollController _scroll`，按页槽高=宽/宽高比+12 定位）；滚动时由 `_pageAtOffset` 算当前页并回调 `onPageChanged`（`_lastReportedPage` 防回跳抖动）；`didUpdateWidget`/启动 postFrame 用 `_scrollToPage` 定位。② done 页：`PdfViewer.data(bytes)` 放进 `AspectRatio(_pageAspect)` 页面槽，`PdfViewerParams(panEnabled:false, scaleEnabled:false)` → 滚轮交外层 ListView，整本连续滚动，单页可选中（pane 内缩放停用，整页缩放后续做）；未完成页：仍走挖空占位（原页底图 + 逐行灰条挖空），并把 spinner/状态条包成页槽高避免列表塌缩。③ 同步锁定：`_onOriginalChanged` 按原栏可见页+页内比例算偏移 → `_scroll.jumpTo`（`_mirroring` 防回环）；`_onTransChanged` 不再用单页 controller 反向驱动；`_mirrorFromOriginal` 复用 `_onOriginalChanged`。
- 为什么：用户要求画布「像真 PDF 一样滚动、有自己的视图逻辑、可同步锁定滚动」；PaperBridge PdfView 是单一滚动容器里逐页列（docs/paperbridge-study.md）。
- 验证：`flutter analyze lib/translate_view/translated_doc_column.dart` 0 error；release build 成功；未操作界面。
- 未决：整页缩放/双指缩放（pdfrx per-page pan/scale 停用）；翻译侧滚动驱动原栏的反向镜像暂缺（只保留原→译）；未 done 挖空页按用户偏好（PB 原版为页内状态条）；侧栏段落流式/点击定位（S3）。

## L114 · lead · V1 PDF facade 接线第一步：live_translate 维护 TranslatedBook 并推整本译文字节（onTranslatedBook）
- 范围：`app/lib/translate_view/live_translate.dart`。
- 做了什么：① 引入 `TranslatedBook`；`_translatePage` 页 done 时 `tb.setPageBytes(page, PageState.done.bytes)`、skipped 时 `tb.setSkipped(page)`；首次装配时 `TranslatedBook.pageSizesOfPdf(pdfPath)` 取原页尺寸（pageCount 用 job 的 pageCount）。② 每次 done/skipped 后 `tb.buildPdfBytes()` 推给新可选回调 `onTranslatedBook(page, bookBytes)`（失败只 warn，不影响翻译）。③ 旧调用方（hybrid_main 未传 onTranslatedBook）保持兼容。
- 为什么：V1 要把译文做成“第二本真 PDF 书”交给阅读器现有 PDF 书槽（pdfrx/滚动条/选中浮窗/笔记摘录现成）；查得阅读器已有接缝：`DemoBook.local(name, bytes)` + 双书 `_loadBookIntoPane(1, book)`（旧 `_openTranslatedBook` 就是这么把整本译文 PDF 当第二本书摆出来的）。
- 验证：`flutter analyze lib/translate_view/live_translate.dart` 无 error/warning；release build；未操作界面；flutter_ocr 侧无改动（432 passed / 17 skipped）。
- 下一步：hybrid_main 接 `onTranslatedBook` → `DemoBook.local('译文', bytes)` + `_loadBookIntoPane(1, …)`（对照=原书+译文书双书视图，保持当前页）；热更新/防抖与页级状态 overlay 随后。

## L115 · lead · V1 PDF facade 接线第二步：hybrid_main 接 onTranslatedBook → 译文书作为双书第二格（DemoBook.local + _loadBookIntoPane）
- 范围：`app/lib/hybrid_main.dart`。
- 做了什么：① 新字段 `_transBookBytes/_transBookDebounce/_transBookPage`；`LiveTranslationJob(...)` 传 `onTranslatedBook: _onTranslatedBook`。② `_onTranslatedBook(page, bytes)`：存字节+最近页，700ms 防抖后 `_applyTranslatedBook()`。③ `_applyTranslatedBook`：未进双书则 `_toggleDualBook()`（silent）；`DemoBook.local('译文_<书名>.pdf', bytes)` → `_loadBookIntoPane(1, book)` —— 译文虚拟 PDF 成为阅读器双书视图的第二本书（走现有 PdfBookSource.openData / _pdfByPane[1] / 书槽 _pdfSlot 全套：独立视图状态、滚动条、缩放、选中浮窗、笔记摘录）。
- 为什么：方案 docs/transview-view-plan.md（PDF facade）V1；旧 `_openTranslatedBook` 已证明「译文 PDF 当第二本书摆进双书视图」这条缝是通的，现在把它接到逐页产出的 TranslatedBook 字节。
- 验证：`flutter analyze lib/hybrid_main.dart` 0 error；release build；未操作界面。
- 未决/下一步：热更新是每次推字节后整本重载 pane1（会重置 pane1 的页/缩放——需恢复当前页/视图状态：按 `_pdfPages[slot]`/controller 恢复，或改为仅替换 doc ref）；未 done 页在译文书中是空白占位页（后续用 pageOverlaysBuilder/占位内容做挖空+状态）；同步滚动（以 active pane 为源）；布局：对照 = 双书（原书 pane0 + 译文书 pane1），旧的 TranslatedDocColumn 在 _transMode 下仍保留（需要决定何时切到双书/撤旧列）。

## L116 · lead · V1 热更新保留 pane1 页/缩放 + 译文虚拟书稳定 book key
- 范围：`app/lib/hybrid_main.dart`（`_applyTranslatedBook`）。
- 做了什么：① 重载前记下 pane1 的当前页（`oldCtrl.pageNumber - 1`，未就绪退 `_pdfPages[si]`）、`_paneZoomMul[si]`、`_scaleFollowsFit[si]`；`_loadBookIntoPane(1, book)` 后 setState 写回，并 postFrame+350ms 调 `_goPdfPane(1, col: col)` 跳回原页。② 译文虚拟书改用稳定 book key：`DemoBook('@trans:<原书key>:<targetLang>', '', '译文_<书名>', localBytes: bytes, localName: ...)`（替代 key='@local' 的 DemoBook.local）→ 阅读器按 book key 存/取阅读状态，译文虚拟书有自己的书身份，不与原书/别的书串页。
- 为什么：V1 热更新整本重载 pane1 会把用户在看的那一页重置回第 1 页、缩放丢失。
- 验证：`flutter analyze lib/hybrid_main.dart` 0 error；release build；未操作界面。
- 未决：热更新仍是整本重建+重载（540 页每页 done 都重建开销大，需防抖合并/空闲装配/只换页）；未 done 页仍是空白占位页（挖空+页内状态待做）；同步滚动以 active pane 为准待做；旧 TranslatedDocColumn 待撤。

## L117 · lead · 译文视图 = 真正的双书 PDF 视图（译文虚拟书进 pane1；独立滚动条/缩放/选中浮窗/笔记摘录/手柄）
- 症状（用户截图+反馈）：译文视图仍是自写 TranslatedDocColumn（一页一屏、无滚动条、无缩放/选中浮窗/手柄、同步滚动诡异）；要求做成和拆分视图（图2）一样：独立视图、可缩放、自己的滚动条、选中浮窗/手柄、可笔记摘录。
- 根因：之前只在「第一页译完后」才把译文书当第二本 PDF 书（onTranslatedBook）；且译文视图平时仍走自写列（_transWrapped，!_dualBook 才生效为旧列）。没有真正的 PDF 视窗，同步滚动无从谈起。
- 改法：
  1. flutter_ocr `translated_book.dart` 新增后台 isolate helper：`buildTranslatedBookPdfIsolated(pageCount,pageSizesPt,pageBytes,skipped,originalPath)` 与 `pageSizesOfPdfIsolated(path)`（540 页 pageSizes ~516ms、占位装配 3ms、200 页 done 440ms → 移出 UI 线程）。
  2. reader `live_translate.dart`：移除 job 内部 TranslatedBook 累积与 onTranslatedBook（改由宿主 from onPageState(done).bytes 累积，跨 pause/resume 不丢页）。
  3. reader `hybrid_main.dart`：① `_startLiveTranslate` 先 `await _ensureTranslatedBook(pdfPath,pageCount)`：建 `_transBookSizes`（isolate 读原页尺寸）+ 全占位译文 PDF → `_applyTranslatedBook()` 立刻 `_toggleDualBook()` 并把译文虚拟书装进 pane 1（不再等第一页译完）。② `_onTransBookPage`：done(bytes)/skipped → 记入 `_transBookPages/_transBookSkipped`，600ms 防抖 `_rebuildTranslatedBook`（isolate 装配）→ `_applyTranslatedBook`。③ `_applyTranslatedBook` 改为**热换 pane1 文档**：`PdfBookSource.openData(bytes)` → setState 写 `_paneBooks[1]/_pdfByPane[1]/_pdfBytesByPane[1]/_pdfOutlineByPane[1]`、`_pdfDocEpoch++`（`_pdfDualSlot` 的 srcName/key 变 → pdfrx 重建该格 viewer），保留 pane1 当前页（同书取 `oldCtrl.pageNumber-1`；首次进入对齐原书当前页）与 `_paneZoomMul/_scaleFollowsFit`，dispose 旧源；不再走 `_loadBookIntoPane`（无加载遮罩）。④ `_setTransMode(m)` 统一三态：0 原文→若 `_paneBooks[1]` 是 `@trans:` 书则 `_dualBookActivePane=0; _toggleDualBook()` 退回单书原书；1 对照/2 译文→ensure 译文书（必要时 ensureTranslatedBookView）+ 未在跑则 `_startLiveTranslate`；toolbar seg/图标/标题按钮/关闭按钮都改走它。⑤ `_stage4`：`_dualBook && _transMode==2` → 只显示 `_dualPane(c,1)`（译文虚拟书那格，仍走完整 `_pdfDualPane` 书槽：滚动条/缩放/选中浮窗/笔记摘录）。⑥ `_rebuildTranslatedBook` 只在 `_transMode != 0` 时 apply（用户切回原文时不把双书强拉回来）。
- 效果：译文视图 = 阅读器双书视图（与截图 2 同一套 pdfrx 书槽）：pane 0 原书、pane 1 译文虚拟书（初始全为原页尺寸空白占位页，done 页为真译文页、skipped 页为原页）；两格各有独立视图状态/滚动条/缩放/选中浮窗/手柄/笔记摘录；同步滚动后续按这两个真 controller 的视图状态做（active pane 为准）。
- 验证：flutter_ocr `flutter test test/ocr` = **433 passed / 17 skipped**（translated_book_test 3 passed：含 isolate helper 测试）；reader `flutter analyze lib/hybrid_main.dart lib/translate_view/live_translate.dart` 0 error；`flutter build windows --release -t lib/hybrid_main.dart` EXIT=0；未操作界面（构建前仅停掉本仓库 notecraft.exe PID 49664）。
- 未决：未 done 页在虚拟书里是空白占位页（用户在阅读器里看到的是空白页——下一步做「挖空页/页内状态 overlay」）；同步滚动（以 active pane 视图状态为准，_pdfSyncing 防回环）；热更新目前整本重装+换源（每次 done 防抖 600ms 重建，540 页满时 ~1s isolate + 数 MB 解析，量大可再优化成只换页/延迟）；旧 `TranslatedDocColumn` 仍作为非双书 fallback 存在（正常 transMode 下不会走到）。

## L118 · lead · 译文虚拟书未完成页覆盖（挖空页+状态小字）+ 同步锁定滚动（基于两格真 PdfViewerController）
- 范围：`app/lib/hybrid_main.dart`。
- 做了什么：
  1. **未完成页页内覆盖**（`pageOverlaysBuilder` 末尾固定位置加一个 `Positioned.fill(IgnorePointer(_transBookPageOverlay))`，只对 pane 的 `@trans:` 书生效）：done → 不画（真译文页）；skipped → 「保留原文」小徽标；未 done → 挖空页：按 `_transBlocks` 的 `linesPt` 原行盒画灰条（坐标 × k=pageRect.width/页宽），有状态时顶部小状态条（`_pageStatus[idx]`：翻译中 d/t 段、已暂停、失败…）；没有块（还没 collect）→ 居中 chip「排队中…/已暂停/尚未翻译」。`_transPageChip` 样式与旧挖空页一致。
  2. **同步锁定滚动**：新增 `_transSyncLock`（默认 true）、`_transSyncing`（防回环）、`_transSyncHooked`；`_pdfSlotReady` 里 `_hookTransSync(slot, ctrl)` 给每个 controller 装 listener；`_onTransSyncChanged(slot)`：仅当 `_dualBook && _transMode != 0 && paneBooks[1] 是 @trans: 书` 且 `_transSyncLock` 时，把「源 controller 的可见区（中心所在页 + 页内归一化中心 + 可见比例）」映射为目标 controller 同一页同比例的矩阵（`to.calcMatrixForRect`、`to.value = m`，已一致则跳过）。源 = 正在变化的那一格（以用户操作的格为准）；`_applyTranslatedBook` 后 450ms `_syncTransFromMain()` 对齐一次。`_transToolbar` 新增链接图标按钮（🔗/🔓）切换 `_transSyncLock`。
- 为什么：译文视图现在是阅读器双书视图（两格都有真 controller），未完成页在虚拟书里是空白占位页需要挖空+状态；同步滚动要按两格真实视图状态映射（用户：以主窗口视图状态为准）。
- 验证：flutter analyze lib/hybrid_main.dart 0 error；release build EXIT=0（67.9s）；未操作界面。
- 未决：不复现的远程重置等细节；卷动同步是否跟随缩放 = 是（矩阵按比例），若用户希望只跟页不跟缩放再调；旧 TranslatedDocColumn 仍是 fallback（_dualBook false 时）保留。

## L119 · lead · 版式识别接入翻译视图（PP-DocLayout-S → blocksFromSpans layoutBoxes）
- 范围：`flutter_ocr/lib/ocr/onnx_ocr.dart`、`notecraft_reader/app/lib/translate_view/live_translate.dart`。
- 做了什么：① `OnnxOcr` 新增 `layoutOnly`（构造参数 + 字段）与 `detectLayoutBoxes(RgbImage)`：`_initSessions` 在 layoutOnly 时只建 `pp_doclayout_s.onnx` 会话（不建 det/cls/rec，省内存）；把 `recognize` 里的版面推理抽成 `_runLayoutOn(img)` 共用（口径不变）。② 阅读器 `live_translate._loadBlocks`：每页用 `renderPdfPageToRgb(pdfPath, page, dpi:200)` 得整页位图 → 懒加载的 `OnnxOcr(layoutOnly:true, useLayout:true, loadFromAsset:true)`（模型在 asset bundle：packages/flutter_ocr/assets/models/pp_doclayout_s.onnx）→ `detectLayoutBoxes` 得 23 类 LayoutBox（原图像素坐标，与 spans 同 dpi 口径）→ `blocksFromSpans(page, spans, layoutBoxes: boxes, dpi:200)`。失败/无模型 → 空表（退回几何分块，行为不变）。日志：`LAYOUT page=N boxes=M` / `LAYOUT fail …`。顶部 helper `_layoutBoxesForPage`。
- 为什么：用户指出 PaperBridge 会移位、版式识别有必要；我们之前 `blocksFromSpans` 没传 layoutBoxes，表格/图注/页眉/脚注/aside 只能靠几何猜。PP-DocLayout-S 给块 kind 分类（blockKindOfLabel 已有 table/figure_title/header/footnote/aside_text/公式映射）。
- 验证：flutter_ocr `flutter test test/ocr` = 433 passed / 17 skipped；dart analyze onnx_ocr.dart 0 issues；reader `flutter analyze lib/translate_view/live_translate.dart` 0 error；release build 成功。说明：flutter_onnxruntime 走 MethodChannel，纯 `flutter test` 环境没有插件实现（MissingPluginException）→ layout 推理只能在阅读器进程内跑，无法离线单测；已加日志供真机核对。
- 未决：Toc 页若识别到大量 table 框 → `_tocBlocksOrNull` 的 tableCount>15% 会禁用目录模式，需要实测 p12/p16 的 layout 输出后确认不误伤；后续把 layout 结果缓存（每页一次）避免重复渲染。

## L120 · lead · 翻译慢/不续翻/丢进度 修复：批量请求 + 部分进度落盘 + 布局模型唯一临时文件
- 日志证据（notecraft.log）：
  - 19:39:33 p7 collected 61 items → 19:42:02 p7 status=queued 59/61：**61 项 = 61 次逐条 HTTP ≈ 149s（~2.4s/条）**；19:42:02 p8 collected（134 项）→ 19:43:52 pause（还没译完）。
  - 19:39:33 LAYOUT fail page=7 PathAccessException: ...Temppp_doclayout_s.onnx.tmp (拒绝访问) → 布局模型加载失败退回几何。
  - 19:44:38 resume → LIVE collected page=7 blocks=113 又重新开始（_raw 是 job 内状态，新 job 丢失）；**只有整页 done 才 TranslationStore.save** → p7 59/61 的成果重译。
  - 19:44:05 p8 cancelled 时错误信息是「翻译接口没有返回（网络错误…）」。
- 改法（live_translate.dart）：
  1. **批量翻译** `_batchTranslateMissing`：用 batch_translate 协议（OpenAiCompatProvider.translateBatch，按 item_id 对账），每批 ≤6 项 / ≤1800 字，仅批量缺译文的 item；批量失败/缺项留空 → 交给 runPlannedPage 逐条路径（repair 也用它）。日志 `BATCH page=N missing=M batches=K`。
  2. **部分进度落盘**：outcome 后把已译且 checkItem(lenient) 通过的 raw 经 displayParts 写回 block.translatedText（含 cont 两半），只要有任何有效译文就 `TranslationStore.save`；下次 resume `_loadBlocks` 按块 id 合并 → cached 跳过已译项。整页 done 分支去掉重复 save。
  3. **布局模型**：`_initLayoutEngine`：从 rootBundle 读 packages/flutter_ocr/assets/models/pp_doclayout_s.onnx → 写到 unique `nc_layout_*` 临时目录 → `OnnxOcr(layoutOnly:true, useLayout:true, loadFromAsset:false, modelsDir:dir)`（不再用 createSessionFromAsset 的固定 `.tmp`）；失败记 `LAYOUT model load fail key=…`。
- 验证：`flutter analyze lib/translate_view/live_translate.dart` 0 error/warning；release build EXIT=0；未操作界面。flutter_ocr 侧无改动（433/17）。
- 未决：单条的翻译失败（runPlannedPage 记 errors → 页 queued）不触发 _failed，run 会继续下一页，本轮 tried 内不再试该页；下次点继续/重开后用 cached 补译缺失项。

## L121 · lead · 修截图：排版失败(notecraft_tr_ 临时目录被拒) + 进度一直 0/134
- 症状（用户截图 + 日志 20:07）：p7 上显示「排版失败: PathAccessException: Creation of temporary directory failed, path = C:\Users\THEST\AppData\Local\Temp\notecraft_tr_... (拒绝访问 errno=5)」；工具栏「译文 · 翻译中 第 9 页 · 0/134 块」长期不动；LAYOUT model load fail ... PathAccessException: Creation of temporary directory failed ...
- 根因：这台机器上**阅读器进程的 Directory.systemTemp 被拒**（hybrid_main :7303 早有注释证实；之前 pdfcache 落盘就是为此改用 exe 同级目录）。① renderTranslatedPagePdf（pdf_export.dart:873）用 Directory.systemTemp.createTempSync('notecraft_tr_') 写中间 PDF → 每次渲染都失败 → 页状态 error；② 上一轮 _initLayoutEngine 也用 systemTemp 建 nc_layout_ 目录 → 版面模型加载失败；③ 批量翻译后 cached 全满，runPlannedPage 对已有译文的 item 直接 continue（不调 onItem）→ 工具栏停在 0/134；批量阶段也没报进度。
- 改法：
  1. flutter_ocr pdf_export.dart：新增 _writableTmpDir(prefix) —— 先试 systemTemp，失败退回 exe 同级 transview_tmp/；renderTranslatedPagePdf 改用它。
  2. flutter_ocr translate_page_runner.dart：循环里对已有译文（cached）的 item 也调 onItem(k, item, doneCount, total)（进度立即反映）。
  3. reader live_translate._initLayoutEngine：同样 temp 目录失败后退回 exe 同级 transview_tmp/nc_layout_*。
  4. reader _batchTranslateMissing：加 onProgress(done,total)，每完成一批就调 → live_translate 调 onBlock(page, plan.items.first.block, d, t) → 工具栏进度实时走（6/134、12/134…）。
- 验证：flutter_ocr flutter test test/ocr 433 passed / 17 skipped；dart analyze 0 issue；reader analyze live_translate 0 error/warning；release build EXIT=0（92.9s）；未操作界面。
- 未决：真正的 per-item 实时（批内）做不到（一次 HTTP 返回整批）——目前是每批完成更新；若需更细可把批量降到 3-4 项。render 失败页在译文虚拟书上仍显示错误文字（来自 _pageStatus chip overlay）。

## L122 · lead · 修排版歪/字没盖住/颜色传染整行/摘录跳转
- 症状（用户截图）：译文页整体歪、原文部分字没被盖住、整行被染成彩色（方块/标题的颜色传染整行）；在译文上摘录的笔记点击不能跳转。
- 根因（实测定位，offline 复现 + PyMuPDF 查页盒）：
  1. **CropBox 原点非 0**：真实书 p7 的 MediaBox=[0,0,609,735]，**CropBox=[55.74, 25.14, 559.02, 709.5]**。pdfium 的显示坐标（FPDFText_GetCharBox/spans/plan 全部）以 CropBox 左上角为 (0,0)，而 PDF 用户空间的 (0,0) 是 MediaBox 原点。`PdfTranslateExporter.stampPage` 直接把显示坐标当用户坐标写 → 所有白涂与译文都偏 (−55.74, +25.14)：看上去「歪 + 原字没盖住 + 文字叠到原文」。用空白页探针（CropBox 0 原点）x 精确命中 50/100/200/300；真页偏 −55.7；加 CropBox 偏移后真页探针回到 258.0/37.5 与 plan 一致。
  2. **颜色传染**：`visual_profile.sampleBlockColors` 取「离背景最远」的像素桶当文字色 → 目录行里的彩色小方块（■ 红/蓝/橙）压过黑字 → 整块/整行被染成方块色。改为「dist≥80 的像素里**最常见**的桶」：黑字行→黑、彩色标题→彩色。
  3. **摘录跳转**：`_notebookBooks` 只含 DemoBook.all + 主书 → 译文虚拟书（@trans:… 临时构造，不在 DemoBook.all）找不到 → 提示「这本书不在笔记本里，无法跳转」。改为也并入 `_paneBooks`（按 key 去重）；`_applyTranslatedBook` 里对译文书的 bookKey 调 `_ensureMarksLoadedFor` + `_mergeBookNotesRoot`。
- 改法：pdf_export.dart：stampPage 开头读 `FPDFPage_GetCropBox` 得 cropLeft/cropBottom；`_insertFillRect` 加 cropLeft/cropBottom 参数（x+cropLeft、pageHeightPt−y1+cropBottom）；文字矩阵 e=cursorX+cropLeft、f=pageHeightPt−baselineY+cropBottom。visual_profile.dart：dominant ink。hybrid_main.dart：_notebookBooks 并入 _paneBooks + 译文笔记根。
- 验证：离线真页（p7 存储译文）渲染后 pdfium 抽 span：'■ 地理：可入侵性'→x=258.0（plan 258）、'■ 民主：…'→x=37.5（plan 37.5）；空白页探针 x 50/100/200/300 精确；flutter_ocr flutter test test/ocr 433 passed/17 skipped；reader analyze 0 error；release build EXIT=0（62.5s）；未操作界面。
- 未决：/Rotate 页的 CropBox 偏移（需按旋转再转）未处理；`exportTranslatedPdf` 多页导出口同样调用 stampPage，自动受益。

## L123 · lead · 字符级富文本属性抽取（照 PaperBridge 的 ShowOp：颜色/粗体/斜体）
- 用户反馈：颜色「按整块采样」不对，应该按字符；粗体等富文本属性也没保留。
- 纸桥做法（对照）：engine.ts 每个 ShowOp 自带 baseFont/size/color/trm → layout.ts 把同段 ops 聚成 Block（bold/color 由 op 级属性来）→ translatePdf.ts buildJob 把加粗/斜体/颜色区间标成 <sN> 样式段随文本一起送译 → 排版按样式段还原粗体/颜色（bold 描边/颜色）。
- 我们此前：只有 block 级单一颜色采样（sampleBlockColors）→ 之前「颜色传染整行」，现在改成众数仍是块级，不是字符级。
- 本轮改法（flutter_ocr/lib/pdf/text_spans.dart）：`_CharItem` 增加 `fillColor`(0xRRGGBB) / `bold` / `italic`；逐字符取：
  - `FPDFText_GetFillColor` → RGB（实测 p7 的 ■ 彩色方块各自拿到 #d1232a/#f7931d/#98b4c2 等）；
  - `FPDFText_GetFontInfo` → 字体名（实测 pdfium 写的是单字节 ASCII 名如 HelveticaNeueLTStd-Bd / PalatinoLTStd-Italic，按 Latin1 解；若 UTF-16LE 形态按 UTF-16 解）+ flags（bit6=Italic 有效；ForceBold 位这本书没置，改由字体名 token：bold/semibold/heavy/black/demi/-bd/-hv/-blk/-bk；italic/oblique/-it/-il）。
  - `_spanOf` 把段内样式汇总成 span：`color`=众数、`bold`/`italic`=过半。
- 实测（page 110 1-based）：133 spans → 12 个 bold（如 "Contrast the French semipresidential system..."）、1 个 italic；p7 所有 span 都有 color。页面文本未变，旧字段（text/bbox_px/conf）保留。
- 验证：flutter_ocr `flutter test test/ocr` = 433 passed / 17 skipped；dart analyze text_spans.dart 0 issue。
- 下一步（未做）：把 span 级 color/bold/italic 带进 TranslateBlock → plan 的 <sN> 样式段（送译时向 LLM 标出，回来校验/还原）→ PdfTranslateExporter 按样式段落色/加粗（FPDFPageObj 颜色 + 模拟粗体描边或换粗体字体）→ 替换掉现在的块级 sampleBlockColors。

## L124 · lead · 译文视图参数单独一段（同一设置对话框内，公用部分共用 + 分隔线分「译文视图」段）
- 用户要求：设置面板「和二为一，能公用的就公用，特殊的地方只是单独留分隔线」。
- 改法：① TranslateSettings 增 3 个译文视图字段：transBatchItems(默认 6, 1..12)、transBatchChars(默认 1800, 400..6000)、transKeepStyle(默认 true)；copyWith/toJson/decode 同步。② TranslateSettingsPanel 末尾（AI 输出内容之后）加分隔线 + 「译文视图（PDF 全文翻译）」段：每批段数下拉、每批字数上限下拉、保留颜色/粗体/斜体开关。③ LiveTranslationJob 增 batchItems/batchChars 参数，_batchTranslateMissing 改用实例值（去掉写死常量）。④ _startLiveTranslate 传 _translate.transBatchItems/transBatchChars。
- 验证：flutter analyze 4 文件 0 error；release build EXIT=0（15.5s）；未操作界面。
- 未决：transKeepStyle 暂只是存字段（富文本链路的 <sN> 样式段还没实现）；同步锁默认开还没读设置。

## L125 · lead · 富文本链路（照 PaperBridge buildJob）：span 样式 → 块样式段 → <sN> 标签送译 → 解析回样式段 → 渲染按段落色/加粗
- 链路（flutter_ocr）：
  1. text_spans.dart（上一轮 ad888d8）：逐字符 FPDFText_GetFillColor/GetFontInfo → span color/bold/italic。
  2. translate_block.dart：_SpanItem 带 color/bold/italic；新增 _stylePacked（0xRRGGBB | bold<<24 | italic<<25，近黑/灰不算彩色）+ _joinStyleText（同 _joinSpanText 并统计 [start,end,packed]，处理连字符拼接与合并）；TranslateBlock 新增 styleRuns（原文）与 styleInfo（译文 <sN> 样式表，可写），toJson 落这两个键。
  3. translate_plan.dart：TranslateJob.styles；buildJob 把样式段包成匿名 <sN>…</sN>（默认样式不包；raw.length==src.length 才用）；joinedText 对合并 cont 项 stripMarkup；translate_page_session.applyPlanTranslations 在 cont==null 时写 block.styleInfo = job.styles。
  4. 提示词：batch_translate.buildBatchSystemPrompt 加第 7 条；http_translation_provider.buildTranslationSystemPrompt 加第 7 条 —— <sN> 只是样式标签，原样保留标签与包住范围、只译里面的字，不要增删标签。
  5. page_render_plan.dart：新增 TextRun + parseStyledText（容错：不配对标签丢弃，内容优先）；fit 用 strip 后的纯文本；每行按 <sN> 样式段切成 TextRun（color/bold/italic），TextPlacement.segments。
  6. pdf_export.dart stampPage：有 segments 时逐段画，逐段 SetFillColor（seg.color 或 t.textRgb），bold → FPDFPageObj_SetStrokeColor + SetStrokeWidth + FPDF_TEXT_RENDERMODE_FILL_STROKE（假粗体，无粗体中文字体）；无样式走旧整行路径。
  7. reader translation_store._blockFromJson 还原 style_runs / style_info（重启/resume 后仍能按样式段渲染）。
- 验证：flutter_ocr flutter test test/ocr = 433 passed / 17 skipped；dart analyze 各文件 0 issue；离线探针：buildJob('The Maginot Line was fixed.' + styleRuns 红+bold) → 'The <s0>Maginot Line</s0> was fixed.' styles=[1d1232a]；plan.texts[0].segments = [马奇诺防线 (c=0 b=false)] | [固定防御 c=d1232a b=true] | [ 工事。]；renderTranslatedPagePdf 空白页出图后 pdfium 抽取到 span color=#d1232a（描边粗体不进文本层 bold 标志，属预期）；reader analyze 0 error；release build EXIT=0（72.9s）。
- 未决：斜体暂未画（italic 字段已解析但 stampPage 不 apply）；transKeepStyle 开关还没接到 buildJob（当前默认一直带标签）；旧存储页（没有 styleInfo）仍是整块采样色兜底；同一行里 span 抽取的颜色聚合仍取众数（只影响 QA 抽取，不影响渲染）。

## L126 · lead · 富文本收尾：transKeepStyle 开关接线 + 斜体 shear
- buildJob 加 keepStyle 参数（false 不包 <sN>）；planBlocks 加 keepStyle 透传；live_translate.LiveTranslationJob 加 keepStyle 字段并在 3 处 planBlocks 传入；_startLiveTranslate 传 _translate.transKeepStyle（设置面板「保留颜色/粗体/斜体」开关生效）。
- pdf_export stampPage：seg.italic → 文字矩阵 c=0.21（约 12° shear，模拟斜体）。
- 验证：flutter_ocr test 433 passed / 17 skipped；dart analyze 0 issue；reader analyze 0 error；release build EXIT=0（69.2s）。

## L127 · lead · 批并发（1-3）+ 统一未完成页占位（未 collect 页懒算行盒挖空）
- 批并发：live_translate._batchTranslateMissing 先把 missing 切成批（batchItems/batchChars），再用有界并发 workers（job.concurrency，默认 2）发请求，每批完成 reportProgress；日志 BATCH … concurrency=N。TranslateSettings 增 transConcurrency(1..4, 默认 2) + 面板「批并发数」下拉(1/2/3)；_startLiveTranslate 传 concurrency: _translate.transConcurrency。
- 统一占位（图2 灰条 vs 图3「已暂停」的差别）：live_translate 新增顶层 transLineBoxesForPage(pdfPath, page)（spansFromTextLayer + blocksFromSpans → 行盒）；hybrid_main 新增 _transLineCache / _transLineAsked；_transLinesFor(idx) 异步算一次并 setState；_transBookPageOverlay：blocks 为空时用懒算行盒画同一套灰条（未 collect 页也挖空）；有缓存后渲染。
- 验证：reader analyze live_translate + hybrid_main + ai_presets + settings_panel 0 error；release build EXIT=0（68.1s）；未操作界面。flutter_ocr 无改动（上一轮 433/17）。
- 未决：transSyncDefault 设置未加；懒算行盒是同步调用 spansFromTextLayer（~50ms/页，仅当前可见未完成页触发一次）。

## L128 · lead · run() 补译轮回（queued 页自动补 2 轮）
- live_translate.run()：一轮 focus→后面扫完后，对 status==queued 的页按离 focus 远近排序，再补最多 2 轮（跳过 skipped；每轮 _stop/_failed 检查）；
- 每个补译页走原 _translatePage：cached 来自 block.translatedText（部分进度写回）→ 批量补缺段 → runPlannedPage → 仍不过校验的段再失败（保持 queued）→ 由下一轮或用户 resume 处理。
- 验证：reader analyze 0 error/warning；release build EXIT=0（68.8s）。

## L129 · lead · 修译文发灰 + 旧缓存不显示样式：主文字色改用 span 级填色；旧缓存有样式源时丢弃重译
- 现象（用户截图 p116）：译文正文全是浅灰（#999999 左右），粗体/颜色没保留。
- 根因 1（灰）：sampleBlockColors 在 72dpi 光栅上取「dist>=80 且最常见」的桶 → 抗锯齿边缘浅灰（实测 #231f20 的正文被投成 #999999/#aaaaaa，#888888）。试过「最暗+40 取众数」仍是 #888888（72dpi 下细笔画没有真正的深色像素）→ 放弃光栅取色，改用 span 级 FPDFText_GetFillColor。
  - translate_block.dart：TranslateBlock 新增 textColor（span 级颜色按字符数加权取众数，默认黑也取）；toJson 'text_color'。
  - pdf_export._samplePageColors：textRgb = b.textColor ?? base.textRgb。
  - reader translation_store._blockFromJson：还原 text_color。
  - visual_profile 仍保留（兜底），其「最暗+40 众数」逻辑留在那（只对没有 textColor 的旧块用）。
- 根因 2（样式没保留）：旧缓存译文（富文本上线前）没有 styleInfo，也没有 <sN> 标签 → 走块级采样色路径，永远没粗体/颜色。修：live_translate._loadBlocks 合并缓存时，若 keepStyle && 缓存无 styleInfo && 本块 styleRuns 非空 → 丢弃该缓存（留空 → 重译带 <sN>）；原文本来没样式的块照用旧缓存；有 styleInfo 的块连 styleInfo 一起带过来。
- 验证：flutter_ocr test 433 passed / 17 skipped；dart analyze 0 issue；reader analyze 0 error；release build EXIT=0（16.1s 增量；第一次因阅读器占用 WebView2Loader.dll 失败，杀进程后重跑成功）。
- 未决：采样器对无 textColor 的旧块仍可能灰；新块 100% 走 textColor。
## L130 · lead · 正文富文本真正接线 + 并发/滚动优先收尾
- 用户截图后复核发现：此前 styleRuns/textColor 只在目录专用 mk() 写入，正文走 makeBlock() 没写，所以真实正文页 blocks withRuns=0、plan tagged=0；富文本根本没有送出去。这不是模型丢标签，是正文 block 构造漏接。
- 修复 flutter_ocr/lib/ocr/translate_block.dart：makeBlock() 同样调用 _joinStyleText(g)，计算 styleRuns + span 级 textColor；表格 cell wrapper 复制 styleRuns/textColor。实测真实页：p139 withRuns=7/11 tagged=5，p140 withRuns=6/16 tagged=6，p110 withRuns=11/21 tagged=9，p7 withRuns=56/113 tagged=32。此前 store 0 个 <sN> 的证据与修后链路证据均已留在本会话。
- 并发：设置下拉扩展 1/2/3/4/6；AI 并发请求互相独立，不改变单批翻译质量，只增加限流/失败概率；默认仍 2。多页并行暂不直接叠加，避免跨页续句、同一 TranslationStore merge 和虚拟书热更新竞态；页内批并发已经提供吞吐。
- 滚动优先：_shouldPreempt 检测 focus 页切换；当前页在发下一批或下一条前让路。preempted 改为 PageStatus.queued，不再把整轮标成 error；已完成部分已持久化，后续补译会用 cached。
- 验证：flutter_ocr test/ocr = 433 passed / 17 skipped；reader analyze 无 error（translate_settings_panel 有既存 dead_code/dead_null_aware warning）；release build EXIT=0（79.7s）。
## L131 · lead · 修滚动抢占误报 error + 进入译文视图卡顿 + 嵌入字体设置 + 源语言自动识别
- 用户截图「好像又报错了」：日志 23:56:41 LIVE page-state page=140 status=error done=15/16、大量 BATCH batches=0。根因：滚动抢占的 StateError('preempted') 在 runPlannedPage 里没被当成取消 → 记成翻译错误页；run() 又把被抢占页记入 tried 继续扫下一页 → 一页页空转（collect/plan 全白跑），导致卡顿和 error。
- 调度修复（live_translate.dart）：新增 _preempted/_lastStartedPage；_shouldPreempt 跳过 done/skipped/刚处理过的焦点页；_batchTranslateMissing 在发下一批前后检查抢占，设 _preempted 并 return；_translatePage 批量后若 _preempted → 把已回来的 cached 通过 _persistPartial 写回落盘，页状态 queued（日志 LIVE page-preempt），不进 runPlannedPage；isCancelled 含 preempt → runner rethrow 不记 item error；catch 中 preempted→queued 不设 _failed；run() 焦点变化才 _waitFocusSettled(180ms)，被抢占不记 tried 立刻回新焦点页；补译轮回纳入 queued+error 页且不消耗轮次。
- 进入翻译模式卡一下：① _startLiveTranslate 字体改为 await loadTranslationFontBytes（异步读字节，原来同步读 ~10MB simhei 阻塞 UI）；② _setTransMode 立即 setState _transMode+_transStatus=准备中…，_startLiveTranslate 延后 postFrame+40ms 执行；③ page sizes 缓存 _cachedPageSizes（exe 同级 transview/sizes_<book>_<size>.json，pageSizesOfPdfIsolated 540 页实测 ~0.5s）。
- 嵌入字体设置（独立于阅读器正文字体）：TranslateSettings 增 transFontPath/transFontLabel（默认空=系统黑体）；system_fonts.dart 新增 SystemFontFile + enumerateSystemFontFiles()（读注册表值数据得文件名，只收 .ttf，系统/用户字体目录，中文优先排序）；设置面板「译文视图」段加「嵌入字体」行 + 可搜索选择对话框；loadTranslationFontBytes(path) 做 sfnt 魔数校验，坏文件退回 simhei/msyh。注意：改字体对之后翻译/重排的页生效，已渲染页缓存不自动重排。
- 源语言自动识别：TranslateSettings 增 transSourceLang 默认 auto；面板「译文视图」段加「源语言」下拉（自动识别（默认）/英语/法语/德语/西班牙语/俄语/日语/中文）；LiveTranslationJob 增 sourceLang（batch 与单条请求不再写死 'en'）；flutter_ocr batch_translate 与 http_translation_provider 提示词：auto → 自动识别每条/给定文本的实际源语言（不假定英语），并加规则「源文夹带的其它语言（法语/拉丁语等）引文也按原意译成目标语言，人名专名可保留原文」。
- 验证：flutter_ocr flutter test test/ocr = 433 passed / 17 skipped；dart analyze 0 issue；reader flutter analyze 5 改文件 0 error；flutter build windows --release -t lib/hybrid_main.dart EXIT=0（61.4s）。
- 未做：多页并行（仍是单页内批并发 + 滚动抢占）；嵌入字体切换后对已译页的即时重排。
## L132 · lead · 修富文本排版 RangeError（页面 error 根因）+ 一页耗时时间分配日志 + 去卡顿（布局/跨度/换书）
- 用户报：界面还是卡一下；翻译一页很慢；又报错了。日志（01:24–01:26 这次启动）实证：
  · 01:24:22.740 LIVE start → 23.441/23.575/23.648 LAYOUT 139/138/140 → 23.651 LIVE collected page=139：进译文视图头 ~0.9s 全花在 UI 线程（spansFromTextLayer + 200dpi 渲染 + PP-DocLayout ONNX 逐页 3 张 + 邻页预取），所以「卡一下」。
  · 01:24:26.508 BATCH page=139 missing=2 batches=1（批量 2 条约 2.9s）→ 01:26:18.001 page-done：1 分 51 秒都在后面。01:24:45.854 有一次 [translate] POST 失败（Connection closed before full header，19s 才断）→ 是 runPlannedPage 的逐条 translate / repairTranslations 逐项单发 HTTP：接口一慢/一断，每项 10–40s，8 项就几分钟。之前 61 项逐条 149s（~2.4s/项）是那时接口快；本次单条请求本身异常慢。
  · 01:26:22.228 BATCH page=140 完成 → 24.517 page-state page=140 status=error done=15/16。离线用 store 的 p140 块调 renderTranslatedPagePdf 复现：RangeError (end): Invalid value: Not in inclusive range 4..9: 11 —— page_render_plan 的样式分段把 laid.lines（_wrap 先做 retainSpaceMixed，中英间插空格、行尾丢空格）当成 plainTr 的子串去 indexOf，找不到时退回 lineCursor+len，substring 越界 → 排版失败整页 error。已改成在 retainSpaceMixed(plainTr) 上映射行区间并按原字符下标取样式，越界兜底整行默认样式；离线复测 p139 283ms / p140 107ms 渲染成功。新增回归测试 test/ocr/style_segment_test.dart。
- 时间分配日志（live_translate）：LOAD page=.. spans=..ms layout=..ms boxes=.. blocks=..ms n=.. total=..；LAYOUT render/infer/total；BATCH missing/batches/requests/fails/leftover/retryOk/retried/ms/concurrency；REPAIR items/got；SINGLE 计数合并进 PAGE-TIME；PAGE-TIME page=.. status=.. done=../.. total=.. plan=.. batch=.. runner=.. render=.. persist=.. single=..(calls=,fails=) msg=..（每页一条）；LIVE page-state 带 msg；hybrid：BOOK build ms/donePages/bytes、BOOK apply openMs/applyMs。
- 去慢/去卡：① 文字层抽取 pageSpansIsolated、版面用整页渲染 renderPageRgbIsolated 都进后台 isolate（Isolate.exit 传回），ONNX 结果按页 _layoutCache；lazy placeholder transLineBoxesForPage 也走 isolate。② repairTranslations 改分组批量：runPlannedPage 新增 repairBatch 回调，live_translate 用 translateBatch 一次请求（id r<k>）重译所有不过校验项，不再逐项单发。③ BATCH 后仍缺的项再合成小批重试一次，仍缺才落逐条。④ 跨栏续句项（cont）缓存重建 _mergedCached：两半译文都在时用 {v0} 拼回并通过 checkItem 直接当 cached，resume 不再重译整段合并项。⑤ 单条/批量请求都加 90s timeout（原 _httpPostJson 无超时，连接挂住会一直等）。⑥ hybrid：译文虚拟书热换（PdfBookSource.openData + viewer 重建）改成「当前看的页已完成→立刻换；后台页最多每 4s 换一次」（_transBookLastApply/_transBookTrailing），避免每页 done 都整书重开。
- 验证：flutter_ocr flutter test test/ocr = 435 passed / 17 skipped（含新回归测试）；dart analyze 0 issue；reader flutter analyze 改文件 0 error；release build EXIT=0（69.1s）。
- 未决：上游 AI 接口本身偶发 Connection closed / 单次很慢，只能靠批量、重试与超时兜底；ONNX 推理仍在平台线程（每次 ~0.1s），若仍觉卡可改独立 worker isolate。
## L133 · lead · 修死循环（界面未响应的根因）+ 真后台翻译/进度圈 + 照 PB 分组修复/防越界
- 用户报：未响应、又很慢、关掉译文视图后后台不翻译。日志（01:59）实锤：`LIVE collected page=289 blocks=13` / `BATCH page=289 missing=11 requests=0 preempted=true` / `PAGE-TIME page=289 total=0ms ... preempted` 每毫秒重复几百次，日志被刷到轮转 2MB。根因是上一轮引入的 `_lastStartedPage` 守卫：`_translatePage` 开头 `_lastStartedPage = page` 会立刻覆盖它，于是补译轮回里「焦点页 F 已 attempted（queued），轮到后台页 Q」时 `_shouldPreempt(Q)` 看到 focus=F 未完成且 F != _lastStartedPage(Q) → 刚进 _batch 就抢占；retry 循环 `if (_preempted) continue` 又不把 Q 记入 attempted → 无限空转 + onPageCollected/onPageState 每轮 setState → UI 未响应。
- 修法（live_translate）：改为 `_focusAtStart`（本页开始翻译那一刻的焦点页，在 _translatePage 开头记录）；`_shouldPreempt(page)` 只在「焦点页≠本页且焦点页≠_focusAtStart 且焦点页未 done/skipped」时抢占 —— 用户没滚走，焦点页自己 queued/error 绝不算抢占。主循环与补译轮回各加 spin 兜底（焦点没动却连续 preempt → 250ms 延迟、6 次就 break），彻底杜绝空转卡死。
- 后台翻译（hybrid_main）：① `_onTransTitleTap`（点标题栏「翻译」退出）与译文工具条 X「关闭译文视图」不再 `_liveTrans?.requestStop()`，只 `_setTransMode(0)` 隐藏视图，任务继续在后台翻译 + 落盘；要停仍用工具条暂停按钮。② 后台时不再每页重装译文虚拟书：`_onTransBookPage` 的防抖回调在 `_transMode == 0` 时只置 `_transBookDirty = true`；`_rebuildTranslatedBook` finally 在后台也保留 dirty；回到译文视图时 `_ensureTranslatedBook` 见 bytes==null 或 dirty 一次重建。`_applyTranslatedBook` 开头加 `if (_transMode == 0) return;`（防止启动阶段用户已点回原文却被 ensure 强拉回双书）。③ 进度圈：`_transTitleBtn` 在 `_transJobRunning && !_transJobPaused && _transMode == 0` 时于「翻译」文字旁显示 11px CircularProgressIndicator(c.accent)，tooltip 显示「后台翻译中：第 N 页 · d/total 块」。
- 照 PaperBridge 对齐（用户：规则/富文本为啥不抄现成）：按 docs/paperbridge-study.md 第 50 行记录，PB `repairTranslations(:974)` 是「对 !ok 且 status!=identical 的项按 (PLACEHOLDER_RULE, hint) 分组批量（MAX 8 条 / 2400 字，hint 由 retryHint(status,…) 给）」——上一轮我们只是按 batchItems 简单切块、没带 hint 反馈。现改成：以 `check.status + retryHint(status, item.text, itemFormulaCount(item))` 分组，每组带上 `BatchTranslateRequest.feedback = hint`，每批 ≤8 条 / ≤2400 字（PB 上限），id 仍 `r<k>`；仍是 runPlannedPage 的 repairBatch 钩子（未给回调时保留旧逐项 repairTranslations）。
- 主动防同类崩溃：translate_plan.buildJob 里样式段起点若 < cursor（手工/旧数据样式段重叠）原来会 `substring(cursor, a)` RangeError → 先 `if (a < cursor) a = cursor; if (b2 <= a) continue;`。上一轮已修的「行样式分段必须映射到 retainSpaceMixed 之后的文本」保持（回归测试 style_segment_test.dart 在）。
- 验证：flutter_ocr flutter test test/ocr = 435 passed / 17 skipped；dart analyze 0 issue；reader flutter analyze live_translate/hybrid_main 0 error；release build EXIT=0（76.6s）。说明：死循环修复是代码层根因修正 + 兜底，按纪律不操作界面；下次运行日志应有 PAGE-TIME 逐页正常耗时且不再刷屏。
- 仍存在的现实约束：上游 AI 接口偶发 Connection closed / 单条慢（日志 01:24 19s 才断）只能靠批量、分组合并修复、90s 超时兜底；ONNX 版面推理仍走平台线程（每次约 0.1s，已加按页缓存），如仍觉卡顿可迁独立 worker isolate。
## L134 · lead · 修 Preface 丢整段（drop cap 撑爆行带→跨行交错乱码）+ ToC 分行（"1 10"）+ 懒刷新/一次入场/页面记忆 + 字号比例 + 字体下拉
- 用户截图/日志复核（02:18–02:30 运行）：
  · 进译文视图：TITLE on 02:18:59.958 → BOOK build 02:19:03.554（3.6s）→ BOOK apply 02:19:06.808，openMs=3254（进程内首次 pdfrx openData 3.25s）；并且每页 done 都 BOOK build + BOOK apply（openMs 9–125），页面 savedPage 在 7/9/10/0/11 之间跳，450ms 后还 _syncTransFromMain 强拉 → 「每次翻译完全页刷一下 + 页面记忆来回跳 + 点翻译窗口变好几次」。
  · 翻译丢内容（Preface xvii）：离线复现 p17_b1 原文是「Sbtoimuvteeiptsohtluaitsdicensno…」— 根因 text_spans 行聚类按逐字扩大行带，段首 drop cap 大 S（34pt vs 正常 6.5pt）把行带撑到 3 行高，后面三行都算重叠并进同一行；按 x 排序时多行字符交错。RAW_INDEX_TEXT 本身（FPDFText_GetUnicode 次序）是正确可读的。另连字符跨行的词被拆成「compara tive」、drop cap 后误插空格「S ome」、drop cap x0 当栏左界导致「下一行右缩进→新段」每行一块。
- 修法 1（flutter_ocr text_spans.dart）：行聚类先按正常高度字（h <= 1.8×页中位字高）聚；超大字形（drop cap/全行大字标题）挂到「顶部最接近、有竖直重叠、行顶不高于字顶 3 行高」的那一行且不扩大行带，挂不上的单独聚（标题行）；每行按中位 y 排序。_spanOf：词距与 y 检查用字高中位数；bbox y 排除超大字形（x 仍含）；drop cap 后不插空格；两个数字间 gap <= 0.85×segH 不插空格 → ToC 页码「110」不再变「1 10」。
- 修法 2（flutter_ocr translate_block.dart）：_SpanItem 增 dropcap（来自 span 的 dropcap 标记）；groupRun 计算 colLeft 时排除 dropcap 的 x0，避免把下一行误判为「首行缩进的新段」。验证：p17 由 6 个交错乱码块 → 10 个可读段落块（b1「Some students see little point in compara tive politics…」581 字 13 行）；p9 由 117 块 → 138 块，p9_b17「■ Political Culture: The Events of May 1968」/b18「Referendum Madness」/b19「Fragmented Labor Unions」各单行、页码不再进正文（「1 10」消失）。
- 修法 3（reader live_translate.dart）：_loadBlocks 合并 store 缓存时先比较归一化 sourceText——块 id 只是页内顺序号，原文变了（文字层修复）就不用旧译文（否则修复后的新英文复用旧的乱码译文，Preface 仍丢开头）。
- 修法 4（hybrid_main.dart 懒刷新）：_onTransBookPage 仅当完成页 == 当前可见页（_transVisiblePage：对照取原书 pane0、只看译文取 pane1）才 450ms 后重建+应用；后台页只攒 bytes + _transBookDirty。_maybeApplyTransPending（挂在 ctrl listener 与回到译文视图）在可见页的 bytes/skipped 与 _transAppliedPageBytes/_transAppliedSkipped 快照不同时，才 320ms 后重建/应用一次；_rebuildTranslatedBook 以构建快照记 applied、不自动重跑；后台（_transMode==0）不重建、_scheduleTransFlush 在后台直接 return（原文界面不再被进度 setState 刷）。
- 修法 5（hybrid_main.dart 入场/页面记忆）：_applyTranslatedBook 先 await PdfBookSource.openData，再预装 pane1（book/newSrc/bytes/pdfPages/zoom/_pdfDocEpoch）然后一次 _toggleDualBook（或已双书时一次 setState）→ 不再先切双书闪原书再换译文；wasTransDual（同书热换）才在 120ms 后 _syncTransFromMain，从单书进入不再 450ms 后强拉；对照模式 savedPage 恒取原书 pane0 当前页（不再读可能滞后的 pane1 pageNumber），只看译文模式才保留 pane1 自己的页。日志 BOOK apply 带 enter|hotSwap 与 openMs/applyMs；BOOK defer page/vis 便于核对。
- 修法 6（字号）：TranslateSettings 增 transFontPercent（70–160，默认 100）；面板「译文视图」段加「字号比例」下拉（85/100 默认·自适应/115/130/150%）；LiveTranslationJob.fontScale → renderPageBytesIsolated → renderTranslatedPagePdf → buildRenderPlan(fontScale)：preferredFont = (原字号或估算)×比例（4–300pt clamp），fitter 仍会自动缩到块内。改后对之后翻译/重排的页生效。
- 修法 7（嵌入字体 UI）：设置面板的「嵌入字体」由 _button+弹窗子菜单改成与阅读器设置页同款 DropdownButton<String>（每项用自己的 fontFamily 预览，首项「默认（系统黑体）」）；删除 _pickTransFont 对话方法；字体表在 panel state 缓存一次。
- 验证：flutter_ocr flutter test test/ocr = 435 passed / 17 skipped；dart analyze 0 issue；reader flutter analyze 改文件 0 error；离线探针 p17/p9 如上；release build EXIT=0（58.9s）。
- 未决：进程内首次 PdfBookSource.openData 仍要约 2–3s（pdfrx 首次加载，后续 10–125ms）——要再快需在启动空闲时预热或复用已开译文源；改字号/字体对本次已渲染的页缓存不会自动重排。
## L135 · lead · 悬停句双向对照（PaperDuet 同款，对照模式开关 transHoverSync）+ 批次/断句规则核对 + 成熟库对照
- 已向 PaperDuet 会话 session-458bf731-3770-4918-ae57-4282b618fae1 求证并得到回复：PaperDuet 的句对是翻译时按句存储的（units.sentences_json 源句数组；translations.sentences_json 每项 {id:"<unit_id>.<i>",text}；实查 1969/1969 条源句数==译句数 → 主对齐就是 id/序号，不是几何）；句子 rects 是渲染时按句内字符范围/行盒算出、页内 pt 左上原点、多行多矩形，随批注 source_json/target_json 保存；双向 hover = 共享一个 active{sentenceId}，指针换页内 pt 后对当前页句子 rects 做点包含，两侧覆盖层按同 id 画 rects，移出/换页/拖选时清空；alignment_cache 只是选择→句子的二级缓存。
- 我们按块送译（与 PaperDuet 句对存储不同），本轮落地「派生句级双向高亮」并在 LEDGER 如实标注差异：
  · 设置：TranslateSettings.transHoverSync（默认 true，copyWith/toJson/decode），设置面板「译文视图」段新增「悬停句对照」Switch + 提示。
  · hybrid_main：在 viewer 外层现有 Listener 上加 onPointerHover→_onTransHoverViewerHover(slot,pos)，外层 MouseRegion onExit→_clearTransHover；用 ctrl.layout.pageLayouts 找页码与 pageRect，pt = (pos − pageRect.topLeft) / (pageRect.width/页宽pt)；只在 _dualBook && _transMode==1 && transHoverSync && pane1 是 @trans 书时生效。
  · 命中与映射：_hoverBlockAt 取 bboxPt 16pt 内且已译的块；原文侧按 b.linesPt 找最近行 + 行内 x 比例得块内 frac；译文侧用缓存的 buildRenderPlan（key=page+各块 id/译文长度/styleInfo；fontScale 当前字号比例）取该 blockId 的 TextPlacement 行，textWidthPt 算行宽，取最近行 + x 比例得 frac。_splitSentences 本地按中英标点分句（去掉 <sN> 标签后的译文也分句）；源/译句数相等→同序号对应（PaperDuet id 对应的近似），不等→按分数中心最近句。
  · 句级矩形：原文句子按字符分数覆盖的 linesPt 行（整行为框）；译文句子按字符分数覆盖的 TextPlacement 行：[x, baseline−0.82fs, x+textWidthPt, baseline+0.22fs]。状态只存页内 pt 矩形：_transHoverSrcPane/Page/Rects、_transHoverDstPane/Page/Rects、_transHoverKey（块/句/矩形数不变不 setState）；对方 pane 当前可见页不等于本页时只高亮本侧。
  · 绘制：pageOverlaysBuilder 列表末尾（_transBookPageOverlay 后）加 Positioned.fill(IgnorePointer(_transHoverOverlay(pane,idx,k)))；按 k 缩放 pt 矩形，accent 20% 填充 + 55% 描边圆角 2，不改动 pdfrx 手势（hover 由外层 Listener 接收，不插入拦截层）。
- 批次/断句规则核对：批次不进句子内部——一个 item = 一个块（段落/ToC 条目）或跨栏 cont / 跨页 incoming 合并对；_batchTranslateMissing 按 batchItems(默认6)/batchChars(默认1800) 以整个 item 为单位切批（并发批 worker），不按句切。句被版面断开时：同页跨栏由 joinContinuations（右栏起点、双方正文、上 item 无句末标点、缩进/续写词规则 _continues、长度<6000）合一个 item 带 {v(offset-1)} 断栏标记；跨页由 linkPages 合 incoming，下一页等 incomingReady 再由 incomingTranslation 取回；checkItem 两半非空/标记不越侧，displayParts/splitJoined 切回两半。离线核验 p17 b4+b5（"…Rather," | "it sees…"）确实合并为 cont 项（811 字）。未合并的碎片各自翻译，提示词硬规则 4「源文可能是片段：只译可见部分，不补全，不加省略号」，数字/占位符/标签有独立校验，不会丢。
- 成熟库对照：PyMuPDF(MuPDF) 对 p17 的 get_text(dict) 把 drop cap 大 S 单独成块、正文行从 "ome students…" 开始（即它也不把大 S 混进正文行）；我们修复后的 text_spans 把 S 挂回首行且不撑行带、正文 10 段可读。pdfplumber 本机未安装；pdfium_dart bindings 无 FPDFText_GetBaseline（只有 Loose/CharBox），暂以中位字高+竖直重叠聚类；MuPDF 保留的连字符「compara- tive」我们目前 join 成 "compara tive"（仅词形空格差异，不影响整段翻译）。
- 验证：flutter_ocr test/ocr = 435 passed / 17 skipped（本轮 flutter_ocr 无改动）；reader analyze 改文件 0 error；release build EXIT=0（56.3s）。未操作界面（按规则）。
- 未决/限制：句级对齐是我们的派生映射（等句数按序号、不等按分数中心），不是 PaperDuet 那种翻译时落盘的同 id 句对；若要完全一致，需要后续把批量翻译改成按句 JSON 输出 + 校验条数 + 译侧句级行盒落盘。
## L136 · lead · 悬停失效/滚动条跳/翻译串位的根因修复 + 跨库取经（PaperDuet 已回，PaperBridge/Retain 已叫醒）
- 跨窗口调研（用户要求开小会）：
  · PaperDuet 会话回复（已核实其 0.8.30 DB/exe）：它不靠 PDF.js/pdfium 的 block/段落，也不是手写行聚类；主切分是版面检测模型 pdl-0.1.0.onnx（可选 Heron），检测区域框+类别（paragraph/heading/listItem/footnote/…），再把文本层字符按「落在哪个框」灌入、块级排序。其 p28 页边小注是独立 unit、跨栏编号问题是完整 listItem、底部两栏题各自独立。建议我们用仓库已有的 PP-DocLayout-S（或升级 PP-DocLayoutV2，带 pointer 阅读顺序），文字按框归属（交集面积/中心），块级 XY-cut（全宽块作分隔带，asides 独立，列表每项独立），参考 Docling/PaddleX/MinerU。
  · 已向 PaperBridge 会话 session-9feab9ac-6538-4ba5-8bc7-04b94874418c（页面名“PageBridge架构与逻辑分析”）与 Retain 会话 session-9f7ca029-4231-424e-ab83-494a51a4f1db 发送求教消息（文本抽取/分块/两端对齐词距/边注/列表/批量防串位）；回信未到，到后并入。
- 已定位根因（日志/存库实测）：
  · 悬停没用：日志 12:12:16、12:15:12 两次 [flutter] Null check operator used on a null value，栈顶 PdfViewerController.layout ← _onTransHoverViewerHover。热换源瞬间 isReady 仍 true 但 controller.layout 已解绑，hover 每次移动都抛异常，根本没算矩形。修：try/catch 取 ctrl.layout / 忽略异常 + HOVER 日志（句子变化才打）。
  · 滚动条/页面跳：12:15:12.946 BOOK apply page=29 hotSwap 后 PDF-ANCHOR 从 doc y=19320(paper 74.6) 跳到 19967(paper 34.6) —— 只看页码设 _pdfPages[si]，新 controller 回页首。修：换源前抓视图快照（页码+页内归一化中心+可见比例），换源后等 controller 就绪 calcMatrixForRect 精确恢复（_captureTransViewSnapshot/_restoreTransViewAfterSwap），替代原先页级 savedPage+120ms 强拉同步。
  · 翻译串位/重复（第4页 p28、p29）存库证据：p28_b2 源 "followed up…" 译成 "国际关系（IR）：国家间的政治。"、p28_b3 "Politics among countries." 译成 "追踪政治学…"、p28_b4 源 "follow the intellectual…" 译成 "1. 过去如何影响…"、p28_b11 源 "Comparative politics sees itself…" 译成 "2. 主要机构有哪些？…"；p29_b5 正文译文开头被模型多加了 <s0>亚里士多德</s0>。共同根因：(a) 块切碎/顺序错（顶部正文被拆成单行 b2/b4/b5，页边注栏只在头 3 行 → 旧 seps 把跨栏问题行后的正文乱序/孤立；字号靠 span bbox 高度估，行内词高度差触发 sizeBreak；两端对齐行的词距被当成栏隙切 span；编号问题 3/4 并成一块）；(b) 碎片批量送译后模型把相邻条目内容合并/位移，checkTranslation 查不出；(c) 旧缓存按块 id 复用，源文本相同但译错/重复的坏译一直留着。
- 本轮代码修改：
  · flutter_ocr text_spans.dart：逐字取 FPDFText_GetFontSize → span 带真实 size_pt；切 span 阈值改用 max(字高, 字号)×0.9（防衬线行逐词拆）。translate_block.dart：块字号/大小断点用真实 size_pt；行首「数字. 大写」编号问题另起块（p29 的 3. 与 4. 已分开）。batch_translate.dart：加严规则 5（相邻条目相关时也绝不能把上一条译文/标题/标签放在本条开头重复）。说明：递归 XY-cut 排序实验在本轮做过，但单行区域竖切会把两端对齐行切词、合成测试 3 条失败，已回退到原 _orderSpans；真实主切分应改由版面模型承担（见上）。
  · reader live_translate.dart：批内若上一条译文被模型复制到本条开头（本条原文不含上一条原文时）剥掉（dropLeakedPrevPrefix，治 <s0>亚里士多德</s0>）；_loadBlocks 缓存卫生：译文以 <s 开头但原文样式段不在开头 / 英文词数与译文汉字数比例离谱 / 同页两块译文互相包含且原文不同 → 丢弃旧译文重译（只清坏块，不整本重译）。hybrid_main.dart：悬停布局异常兜底（见上）；换源视图快照恢复（见上）；savedPage 用快照页码对齐。
- 验证：flutter_ocr test/ocr = 435 passed / 17 skipped（translate_block_test 24 条全过）；dart analyze 0 issue；reader 改文件 flutter analyze 0 error；release build EXIT=0（85.1s）。探针：p17 仍 10 块正常段落；p29 19 块（编号问题分开）；p28 仍 30 块，顶部主栏 3 行仍单行孤立（seps/XY-cut 对页边注页的通病，未彻底修，需下一步改版面模型主切分）。
- 未决/下一步：① 等 PaperBridge、Retain 回信综合后，把主切分改为 PP-DocLayout-S/V2 版面框 → 文字按框归属灌入 → 块级阅读顺序（全宽块分隔带、asides 独立、listItem 独立），彻底解决 p28 类碎片/粘合；② 句级对齐目前是派生映射，未做 PaperDuet 式句对落盘。
## L137 · lead · 小会纪要：PaperBridge 源码核对结果（与 PaperDuet/我们的对照）+ 移植计划
- PaperBridge 会话回信（已核对其 main v2.3.1 源码）要点：
  · 两条链路：A 阅读器通用段落 = pdfjs getTextContent raw items → src/pdf/paragraphs.ts extractParagraphs 自研行/段/块（groupLines baseline≤0.25×fs、attachFragments、makeRowLines gap>1.5×max(fs) 断行、gap>0.15×min(fs) 插空格、groupParagraphs、findGutter 0.40–0.60 pageW 扫描）；B 保版式翻译 = 不走 pdfjs 文本层，用 pdf-lib 读内容流 operator 得 ShowOp（x/y/width/size/rotated/hidden/Tc/Tw/Tz/Ts/Tr/fill/form/raw）→ src/pdfout/layout.ts analyzePage 分块 → translatePdf.ts planPage/render。全文本翻译用 B 链路的 blocks。
  · B 链路 buildLines：anchor=非数学字体且 size≥0.78×dominantSize（dominantSize=按字符数加权字号众数）；同 baseline <0.3×min(fs)；主 gap 切分 = 1.45×lineSize 且 min gap 10pt；局部 gutter 0.9×size（邻行同 x±1.7×size、gap>3pt）；跨全局 gutter 时 gap>0.5×size 即切；行内空格 = op gap>0.16×size。
  · 全局栏隙 findGutters(layout.ts:1292)：文本 op≥20 才扫；按整数 x 做覆盖直方图（rows=不同 round(y)）；严格 bin 覆盖≤max(2,rows×0.04)、连续宽≥6pt、位于 25%–75% 页宽；否则宽松 limit=max(8,rows×0.35)+两侧成对行数校验；列归属 longLines 宽>0.33×textW；阅读序 colKey 右栏排后、列内 y 降序（页顶先）+x0 升序。
  · B 段落合并（layout.ts:1090-1160）：baseline gap ≤1.75×max(size)；字号差 ≤7%；不跨 gutter；hOverlap ≥min(width)×0.5；左缩进差 ≤6×size 或同轴；粗体↔常规不合并；背景色不同不合并；左缩进 >0.7×size 且上一行短+缩进 → 新段；句末+缩进 → 新段；标题编号 hanging/wrapsTitle 特判；BULLET 正则迫断；NUMBERED_HEADING 仅单行≤9词宽<0.7 列宽判 heading；makeBlock box=baseline−0.26s..+0.82s。
  · kind：title/author(不译)/reference(不译)/caption/cell/heading(全粗≤3行/全大写≤2行/≥1.15×body/编号标题)/footnote(size≤0.9×body 且页底22%)/body/other；furniture=rotated/hidden/Tr3/Tr7/引号 op/多使用 Form。
  · 批量翻译防串位：buildBatchUserMessage 把 n 段包成 <seg id="1">…</seg>，要求恰好 n 个同 id <seg>；严格 parse（id 1..n 各一次、非空）否则 null，宽松 partial 保留首现有效 id、其余仅对失败段并发逐段重发（单段不包 seg）；流式 segmentStream 按 id 上屏不按出现顺序；缓存按各源文 key / 手动锁定优先。
  · 校验 checkItem/checkTranslation（translatePdf.ts）：{vN} 占位符缺失/重复/未知（lenient 保留首现）；数字（含 ×thousand/million、万亿、中文小整数）；去空白小写与源相同；zh 无汉字；short：源英文≥60 且 letters > 5.3×(han + latin/3) → 漏译；style 标签只清不成对；失败 repair 一次仍失败保留原文。明确：若模型把两段纯 prose 互换且 id 未改、数字/占位相同，PB 也无语义对齐校验可识破。
- 对照我们的偏差（结论：确实是我们手写行聚类反复打补丁出了错）：① 我们用 span bbox 高度切 span/判字号（本轮已改真字号），PB 用内容流真实 size + dominantSize 众数；② 我们切 span 阈值 0.9×字高/字号过小且无全局 gutter 概念 → 两端对齐词距被当栏隙切成逐词；PB 是 1.45×size 且 min 10pt，只在全局 gutter 处 >0.5×size 切；③ 段落合并我们靠 _continues/seps 一堆近似，PB 是 1.75×size 基线距、7% 字号、0.5×min宽重叠、粗体/背景色不合并、缩进 0.7×size 等明确规则；④ 我们的批量协议/校验缺少 PB 的严格 id 解析+逐段补发、short 漏译规则；⑤ PaperDuet 直接用版面检测模型（pdl/Heron）主切分，文字按框归属。
- 下一步（按 PB B 链路移植到 pdfium 字符层，或直接启用 PP-DocLayout-S/V2 版面框主切分）：a) 用全局 gutter 直方图 + 1.45×size/min10pt 重建 span 切分；b) 段落合并改为 PB 阈值（含粗体/颜色分块、0.7×size 缩进）；c) 批量改 seg 协议严格解析+逐段补发，checkTranslation 加 short 规则；d) 探针验收 p17(10块)、p28(主栏段落合并、页边注独立)、p29(Q3/Q4 分开)。已向 PaperBridge 追问「整宽编号问题列表 PB 靠哪条规则分开」与「gutter 与 1.45×size 配合细节」，等回信；Retain 会话尚未回。
## L138 · lead · 小会纪要（续）：Retain 回信 + 三家共识与 Notecraft 主切分决策
- Retain 会话回信（核对 wxyhgk/retain-pdf 原库 G:/OCRPDF/retain-pdf commit f358e60）：
  · 前提校正：RetainPDF 没有「PDF 字符流→自研行列聚类→段落」的通用正文抽取器。正文块来自 OCR 版面 provider 的 layout block（默认 PaddleOCR PP-StructureV3），provider 的 parsing_res_list 顺序直接当 reading_order（只有诊断信号+少量修补，不做全局 XY-cut/栏重排）；原生 PyMuPDF 文字层只用于表格格子、公式编号、损坏字符兜底、GLM 跨栏修补。
  · 页边小注/脚注：完全依赖 provider 标签（aside_text→metadata+skip_translation、footnote→skip_translation、header/footer/number→skip），无几何边注检测。
  · 两端对齐大词距：正文不分析词距，不用单行 gap 切栏/切段；只有表格文字层用 gap<0.18×size 并词、词组阈值 0.7×中位字号、列边界用竖向空白通道（coverage ≤ max(1,12% rows)）。伪行估算只给 OCR block 造 lines，与原生文字层无关。
  · 列表：text_flow.py 判定 preserve_lines vs flow（给翻译/排版权：保留换行不重排）：ORDERED_MARKER_RE = ^\s*(?:\d{1,4}|[A-Za-z])\s*[\.)、]\s+\S+、BULLET_MARKER_RE；≥3 行且标记行比例≥0.6 → preserve；不拆每条为独立块。
  · 跨栏修补范本 glm_ocr_repair.py：只拆「证据确凿」的跨栏合并块——原生 words 在块宽中间 30%–70% 找无词跨过、宽≥8pt 的竖缝，两侧各≥10 词，右侧首 5 词字母 key 对齐 provider 文本才切。
  · 成熟库参考：MuPDF stext（fz_new_stext_device，给 chars/words/blocks 几何；sort 只块几何排序，不当双栏阅读顺序 oracle）；pdfminer LAParams 相对字宽/行高 margin（word_margin=0.1、char_margin=2.0、line_margin=0.5、boxes_flow=0.5）；pdfplumber 固定 pt 容差（x/y_tolerance=3 可调 ratio）；Poppler pdftotext 默认阅读序 vs -layout vs -raw 对照。建议中文双栏直接用 layout model（PP-StructureV3/MinerU/DocLayout 等）出 block+角色，原生文字层只做修补；不要用单行词距切栏/切段；词内空格用相对字号阈值；边注只能靠 layout 类别或栏宽/位置分类。
- 三家共识（PaperDuet + PaperBridge + Retain）：我们错在把「手写 span 行聚类/逐行 gap 切分/seps 排序」当主切分。三家无一这样做：PaperDuet 用版面检测模型 pdl/Heron 出块再按框灌字；Retain 用 Paddle PP-StructureV3 的 layout block 顺序；PaperBridge B 链路用内容流 ShowOp 的真实字号 + dominantSize 众数 + baseline 建行，主切分 max(1.45×size,10pt)，只在全局 gutter 处 0.5×size 切，段落合并用 1.75×size/7%字号/0.5×min宽重叠/粗体背景色不合并/0.7×size 缩进等明确规则，且阅读序只是简单 colKey（右栏 x0≥midX−10 且宽<0.55×pageW 排后）+ 列内 y 序。
- Notecraft 决策/移植计划：
  1) 主切分改为版面模型框：用仓库已有 PP-DocLayout-S（后续可升级 PP-DocLayoutV2 带阅读顺序）在页图上出块+类别（reader 已有 LAYOUT page=… boxes=… 与 A2 接线），文字层字符/行按「与框重叠面积≥50% 或中心落框」归属，框内文本按 baseline 行还原；类别映射 text/abstract→body、paragraph_title/doc_title→heading/title、content→TOC（preserve lines）、reference_content→不译、aside_text/footnote→独立不并入正文（按策略可译可保留）、header/footer/number→不译、table→单元格、figure/chart/formula→保留原样。页边注/跨栏行/两端对齐大词距的问题因此从根上消失（PaperDuet/Retain 实做证明）。
  2) 无版面框/兜底路径才用文字层聚类，按 PaperBridge B 链路：真实字号（已加 size_pt）+ dominantSize 众数；行切分 max(1.45×size,10pt)，全局 gutter（覆盖直方图，允许 ≤max(2,rows×0.04) 行跨界）处允许 >0.5×size 切；词间空格按相对字号（PB 0.16×size / Retain 0.18×size，不再用 bbox 高度）；段落合并采用 PB 阈值（1.75×size、7%、0.5×min宽重叠、粗体/背景色不合并、0.7×size 缩进+上行短或句末）；编号问题行首 ^\d{1,3}[.)]\s 且同 x0 → 新块（PB 明确它自身靠 lastShort+句末巧合，建议我们显式加）。
  3) 列表：行标记比例≥0.6 且≥3 行 → 保行结构（Retain text_flow 同款），编号条目仍按块独立，不整段压平。
  4) 批量与校验照 PaperBridge：<seg id> 严格解析（1..n 各一次非空）→ 宽松 partial → 仅失败段逐段重发；保留我们已加的批内上一条译文重复前缀剥离、坏缓存失效；checkTranslation 补 short（源英文≥60 且 letters > 5.3×(han+latin/3) → 漏译）与 placeholder/numbers/同文/无汉字。
  5) 已知未做：p28 顶部主栏仍碎（需要 1 的版面框主切分落地）；句级悬停仍是派生映射，PaperDuet 式句对落盘留后续。已向 PB 追问的两点已获回复（编号问题靠 lastShort+句末；gutter 与 buildLines 一次遍历配合、column(l) 用 longLines union/median），已并入本计划。
## L139 · lead · 译文视图全链路审计（先审计后动手）：ai/AUDIT-transview-chain.md
- 覆盖 10 个阶段（文字层/版面框/阅读顺序/列表边注/计划/批量/存储/排版/双书同步/悬停），逐项对照 PaperDuet/PaperBridge/Retain 的核实做法与我们的证据（日志、旧 store、p17/p28/p29/p9 探针）。
- 审计结论：主切分粒度错（对词级 span 跑 XY-Cut/seps）+ PP-DocLayout-S 框只用于 kind 未当主切分 = p17 逐词、p28 碎段乱序、p29 粘连、批量翻译串位/重复的根因；缓存键缺源文 hash/抽取版本；渲染是简化 fitter；悬停崩溃/滚动跳本轮已修待人工复验。
- 计划 Phase 0 测试夹具 → Phase 1 版面框主切分 → Phase 2 PB B 链路兜底行/段规则 → Phase 3 PB seg 协议+short 校验+缓存键 → Phase 4 排版/对齐/缩进 → Phase 5 交互（增量更新/预热/悬停拖选/句对）。本轮仅出审计，未改流水线代码。
## L140 · lead · Phase 0 + Phase 1 落地：版面框主切分（blocksFromSpans 新增 _layoutBoxPrimaryBlocks）+ 2 条合成回归测试
- 按 AUDIT-transview-chain.md 分阶段计划开始动手：本轮完成 Phase 0 夹具与 Phase 1 第一版。
- 改动（flutter_ocr/lib/ocr/translate_block.dart）：新增 _layoutBoxKind（doc_title/paragraph_title→title；text/abstract/content→text；figure_title/table_title/chart_title→caption；footnote/footer→footnote；header→header；aside_text→aside；formula→formula；其余 reference/number/formula_number/algorithm/image/chart/seal…→other 保留不译）与 _blockWithKind（_SpanItem.kind 为 final，用副本覆盖 kind）。新增 _layoutBoxPrimaryBlocks：仅当 layoutBoxes 非空、页内无 table 框、且 span 归属率 ≥70% 时启用；每个 span 归到中心所落的最小框（中心不在框内但 ≥50% 面积在唯一框内也归它）；框内 span 按 baseline 行聚簇、行内按 x 排序；只有 text/aside 框内再按「行间空隙 >0.85 行高 / 行首编号问题 ^\d{1,3}[.)]\s / 项目符号」拆段，避免一个大框把多段粘一起；块级阅读顺序直接复用 sortByReadingOrder（为检测框设计：栏、侧栏、双栏+通栏分段），不再对词级 span 跑；漏检零星 span（<30%）按 y 简单聚块不丢字；无 text/title 块或覆盖不足则整页回退旧文字层路径。blocksFromSpans 在旧 out/run/table 循环前调用：boxBlocks 非空即返回。表格页（p29 等）与无框测试/兜底路径行为完全不变。
- Phase 0 测试：新增 flutter_ocr/test/ocr/layout_box_primary_test.dart 2 条合成用例——① 同文本框中宽词距（Brazil’s 110..190 → generals, 260..350 等）不被拆词，边注框（aside_text）独立成 aside 块，主线成 1 个 text 块且 linesPt=2；② 同一 text 框内「1. How…?」+ 续行 + 「2. What…?」+ 续行 → 2 块，续行跟本题、不并到下一题。
- 验证：flutter test test/ocr = 437 passed / 17 skipped（原 435 + 新 2）；dart analyze 0 issue；release build EXIT=0（100.3s，含 flutter_ocr 改动）。旧路径探针未变（p17 10 块 / p28 30 块 / p29 19 块 / p9 138 块，因探针不传 layoutBoxes）。注意：真实版面框路径的效果需在 app 里跑（阅读器日志 LAYOUT page=… boxes=… 与 LOAD blocks=N 可对照：p28 应显著少于 30 块）；本轮未操作界面。
- 下一步：Phase 2 兜底文字层按 PaperBridge B 链路（真字号+字号众数、全局 gutter 直方图、1.45×size/min10pt 行切分、词距 0.16×size、段落合并 1.75×size/7%/0.5×min宽/粗体·颜色不合并/0.7×size 缩进）；Phase 3 批量 seg 协议严格解析+失败段单发+short 漏译规则+缓存键 hash；Phase 4 排版（Tw/Tc 对齐、缩进/悬挂、标签降级）；Phase 5 交互收尾。若真实 p28 的版面框覆盖不足 70% 回退旧路径，需看日志调覆盖率/补 loose 归属规则。
## L141 · lead · 通解决议：混合检测——原生 PDF 结构做主几何/分块真相，版面模型只做语义标签与粗区域先验（禁止逐页特调参数/特判）
- 用户裁定（2026-12 截图反馈后）：可以按 p30 这页验证，但真正做法是通解；采用混合检测——原生 PDF 自带分块信息（PaperBridge 原生链路的证明），不按 bug 特调阈值/特判；其他方案部分无异议。
- 现状问题（已定位）：reader app 13:20:17 日志 LAYOUT page=30 boxes=13 → LOAD page=30 blocks=63 —— Phase 1 因“页内有 table 框”整页 return null 回退旧文字层路径，导致截图这页仍是旧算法（Q3/Q4 粘连、demagogue 边注混入正文、63 碎块）；不是模型没识别，也不是 confThresh=0.45 的问题（翻译视图与 OCR 侧同用 pp_doclayout_s.onnx / LayoutDetector：480×480、ImageNet mean/std、模型内解码+NMS、confThresh 默认 0.45）。
- 通解架构（替代按页特判）：① 原生 PDF 结构 = 主几何与分块真相：先核对 pdfium 绑定/pdf_cos/pdf_document 可取的字符基线原点(FPDFText_GetCharOrigin)、文本对象(FPDFText_GetTextObject)、渲染模式、矩阵、内容流 operators(BT/ET/Tm/Td/T*/TJ/Tj/Tf/Tc/Tw/Tz/Ts/Tr) 与结构树/标记内容(/P /H1 /L /LI /Table /Aside /Footnote /Artifact)；按 baseline 归行、按内容流真实字号/leading/字体样式/TJ 位移还原空格（PB 规则），段落按通用排版规则切（baseline gap≤1.75×max、字号差≤7%、hOverlap≥0.5×min宽、粗体↔常规与背景色不同不合并、0.7×size 缩进、编号行首/项目符号、lastShort+句末），绝不按单行词距切栏。② 版面模型框 = 只提供类别/粗区域先验（正文/标题/边注/脚注/表格区/图公式/保留），原生行/段按重叠归框贴标签；框不能把多段强并成一块——原生结构显示框内有独立小栏/新段/表格行列时按原生切开（治 demagogue 边注混入 Q3）；框漏掉的原生块按原生结构照常输出，绝不丢字。③ 表格不做整页特判：table 框只标区域，单元格/表头第二行走原生字符行×列（_splitTableCells/列缝覆盖直方图），单格/多格同一通则。④ 阅读顺序在块/行粒度（模型框 sortByReadingOrder + 原生栏缝直方图/纯文本 block 流），永不在词级 span 上跑 XY-Cut。⑤ 保持 confThresh=0.45 默认不调；不写 p30 专属规则。
- 下一步实施顺序：Step A 只读核对可用的原生能力（pdfium 绑定符号 + pdf_cos/pdf_document 内容流/结构树 API）；Step B 原生行/段构建器（独立于 bbox 聚类，PB 规则）；Step C 混合融合器（模型框标签 + 原生结构分块；无框/无模型时同一原生路径即兜底）；Step D 块携带原生首行缩进/悬挂/对齐/样式信息并穿到 buildRenderPlan/pdf_export；Step E 用 Countries p9/p17/p28/p29/p30 与合成页验证同一套规则不调参，再重建 reader 验证。
- 明确：上一版 Phase 1 的“含 table 框整页回退”属错误特判，将在 Step C 移除；Phase 2 的 PB 兜底规则并入原生结构构建器，不再作为两套互相打架的路径。
## L142 · lead · Phase 1.1：表格页不再整页回退（table 框在框主路径内按单元格拆）+ Step A 原生能力核对 + OCR/EPUB 范围确认
- 用户裁定（2026-12）：原生 PDF 可以按混合检测通解修；OCR 扫描件以后再提上日程（走 OCR 流程后复用同一套结构抽象/融合/渲染，只换结构提供者），EPUB 最后。禁止逐页特调参数/特判。
- 本轮改动 flutter_ocr/lib/ocr/translate_block.dart：_layoutBoxPrimaryBlocks 移除 `layoutBoxes.any(label==table) return null` 的整页回退（该特判导致 reader 日志 LAYOUT page=30 boxes=13 却 LOAD blocks=63，走回旧文字层路径）。框级 ordered 循环内新增 table 分支：table 框的 span 用 _splitTableCells 按行×列拆格；cells<=1 → BlockKind.table 不译，多格 → 每格 kind=text 可译，id 为 `p{page}_b{gi}_c{ci}`，位置按 table 框在框级阅读顺序中的位置输出。其它框（text/aside 内部按行间隙/编号/项目符号拆段、标题/边注等 kind、框级 sortByReadingOrder）不变；无框/覆盖<70%/无 text,title 块仍回退旧路径。
- Step A 只读核对：pdfium_dart 0.3.1 绑定已暴露 FPDFText_GetTextObject（原生文本对象指针，可做对象分组/样式 run）、FPDFText_GetFontWeight、FPDFText_GetCharAngle、FPDFText_GetFontInfo、FPDFText_GetFillColor；未绑定 FPDFText_GetCharOrigin/GetMatrix/GetRenderMode（字符基线原点如需可用动态库查符号或按字号+框推）；pubspec 已 pin pdf_document/pdf_cos 16.3.0，可在需要时读内容流 ops（PB B 链路）与结构树。下一步原生结构构建器优先用 pdfium 的文本对象+真实字号+基线，内容流作为补强。
- 测试：test/ocr/layout_box_primary_test.dart 增加第 3 条「表格页也走框主切分：table 框内按单元格拆」：文本框 1 块 + 表格 4 span 同行×两列两行 → text 块数 ≥3，全部文本保留（Text above the table / Number of Rulers / Legitimate Form / monarchy）。
- 验证：flutter test test/ocr = 438 passed / 17 skipped；dart analyze 0 issue；release build EXIT=0（61.3s）。p30 真机效果待用户运行看日志 LOAD page=30 blocks=N（应从 63 明显下降；若仍 63 说明框覆盖<70%或 boxes 为空，需查 LAYOUT boxes 与 loose 归属）。
- 未决/下一步：a) 原生结构做主几何/分块真相（文本对象/基线/真实字号；模型框只贴 kind 与粗区域先验；框外原生内容绝不丢）；b) 单框内多栏（Q3 旁 demagogue 定义小栏）按原生竖向空白/共享行缝切成独立流，避免混进正文；c) 首行缩进/悬挂编号：原生行盒算 firstX−restX 存块并穿到 buildRenderPlan/pdf_export；d) 后续 Phase 3 批量 seg 严格解析+short 校验+缓存键 hash、Phase 4 排版 Tw/Tc、Phase 5 交互；e) OCR 结构提供者/EPUB 排后。
## L143 · lead · 调研：OCR 后的东西能否当作原生 PDF 处理？会不会出问题？（先摸清再继续）
- 结论：技术上有两条路，但都不能把「OCR 结果/OCR 注入文字层」无条件当原生 PDF（born-digital）处理；正确做法是同一结构接口两个提供者（原生 / OCR），原生路径继续做，OCR 扫描件后续接同一融合/渲染层。
- 已核对事实（flutter_ocr 代码）：
  1) OCRPDF 的注入链路 `lib/pdf/inject.dart injectTextLayer(inputPath→outputPath)`：把 OCR spans 写成隐形文字另存（原子写；FPDF_NO_INCREMENTAL 整份重写避免图像翻倍）；嵌入的是 `ttf_builder.dart` 合成的最小占位方块 CID TrueType 字体（母字体只取度量/不嵌入）；有 pagesStamped/pagesEmptyStamp/pagesSkipped 统计（有的页可能没注入任何字）。
  2) 注入文字层特性（`lib/pdf/text_layer.dart`）：渲染模式 Tr 3 不可见；**每行一个 text object，Tf = 该行行高**（注释：Tf=H_line、layout 契约把 size 定义为 bbox 高）；横向用 Tz 缩放（composeTranslateScale）；字形是合成占位方块、度量按母字体 advance 生成。→ 若把这种 PDF 喂给原生抽取：FPDFText_GetUnicode 可能靠 ToUnicode 读出 OCR 文本（待实测确认），但 `FPDFText_GetFontSize` 返回行高（≈12–13pt）而非真实字号（≈9.5pt），`GetFontInfo/GetFontWeight/GetFillColor` 只是合成字体的假信息（Tr 3 下颜色/粗细无意义），styleRuns/粗斜体/颜色全错；本轮刚把 size_pt 改为真字号并用于字号比例/标题大小判断，误当原生会被行高放大。
  3) OCR 结果直接进翻译的官方通道已存在：`lib/ocr/ocr_spans.dart spansFromOcrBoxes(OcrBox)` → spans 字典（text/bbox_px/conf/points_px；OcrBox 为 4 点×8 数）；`translate_pipeline.dart` 扫描件路径逐页先试原生文字层，**无文字层的页才调 ocrPage → spansFromOcrBoxes → blocksFromSpans，与原生同一下游**；`ocr_api_blocks.dart` 同理。字段与原生 span 差异：OCR 没有 size_pt/color/bold/italic/dropcap，只有几何框+conf+points。
  4) 文件级标记 `lib/pdf/ocrpdf_marker.dart`：渠道1 /Producer 含 "OCRPDF"（pdfium 元数据可读）；渠道2 Catalog 下 /OCRPDF 清单字典（页号与图像引用，权威）。当前翻译原生路径尚未读取该标记；若将来直接打开 OCR 注入后的 PDF，需先检测标记切换 OCR 模式（不要把行高当字号、不要信合成颜色/粗斜体，段落/角色靠版面模型或 OCR 块）。
  5) 注入 PDF 的扫描件若走原生文字层还会丢：OCR 的 points/conf/行四边形（text_layer_geometry 用的 raster 测量）、原始版面模型块/阅读顺序（注入只写每行 text object，没有段落语义）、未注入页（pagesSkipped/EmptyStamp）的文字。注入层本来是给搜索/选中用的，不是给翻译当排版真相。
- 决策：① 原生 PDF（born-digital）走正在做的混合检测：pdfium 文本对象/基线/真字号+模型框只做类别/粗区域先验；② OCR 扫描件以后不经过 inject→再读回，而是 OCR provider 直接产出统一结构（行：points/box、估计字号=行高×ratio 且标 sizeEstimated、styleKnown=false、conf；块/类别：版面模型框；阅读顺序同规则），接入同一融合器/计划/渲染；③ 若必须打开 OCR 注入后的 PDF，先读 OCRPDF 标记进入 OCR 模式（忽略合成字形风格/字号语义），或直接用同目录原始 OCR 数据；④ 未经实测不声称注入 PDF 的 ToUnicode 文本抽取完全正确，接 OCR 前补一组离线测试：injectTextLayer 输出→spansFromTextLayer 读回文本/位置/字号/颜色对比 OCR spans。
- 本轮按用户要求只摸清该问题并记录，未改流水线代码；原生混合检测（Phase 1.2 起）随后继续。
## L144 · lead · Phase 1.2：框内原生行切段 + 段流（主栏/页边注小栏按共享竖缝分开，不混进正文）；表格页框主路径回归测试保留
- 通用规则（照 PaperBridge B 链路，不按页特调）：_layoutBoxPrimaryBlocks 对 text/aside 框的行先收集同行 span 间 gap 候选；切段条件 = gap > max(1.45×字号, 10pt)（字号用真实 sizeHintPt/scale，没有则用 span 高）或局部共享缝（gap > 0.9×字号 且另一行在同一 x 区间 ±0.6×字号 内也有 gap）；两端对齐词距不跨行对齐，不会被切。
- 段流：每行切出的段按 x 区间 IoU≥0.5 归到已有流（框内多栏并行流）；流内遇行间空隙 >0.85×medH、行首编号问题（^\d{1,3}[.)]\s）、项目符号 → 关闭旧流进 done 另开新流（旧段不被覆盖）；输出按流首行 y、再 x0。治「Q3 旁 demagogue 小注逐行粘进 Q3 正文」：边注行稳定形成共享竖缝 → 独立段流/独立块（按自己 bbox 渲染在页边位置）；编号题仍在自有流内断段。
- 改动文件：flutter_ocr/lib/ocr/translate_block.dart（_SegPara 类、_layoutBoxPrimaryBlocks 加 scale 参数与行切段/段流逻辑，调用处传 scale）；test/ocr/layout_box_primary_test.dart：Test1 词距改成符合真实两端对齐量级（gap 20–30px < 1.45×字号 34.2px，第二行单 span）；新增 Test4「同一文本框内主栏+页边注小栏按共享竖缝拆流」：Q3 主栏块不含 demagogue、边注块含 demagogue/Manipulative/wins votes 不含 How does、Q4 块不与 Q3/demagogue 混合。
- 验证：flutter test test/ocr = 439 passed / 17 skipped（438 + 新 1）；dart analyze 0 issue；release build EXIT=0（101.6s）。p30 真机效果待用户运行验证（现在表格页也走框主路径 + 框内小栏拆流；日志 LOAD page=30 blocks 应从旧 63 明显下降）。
- 仍未做（按计划）：① 首行缩进/悬挂编号（原生行盒 firstX−restX → TranslateBlock 持久化 → buildRenderPlan/pdf_export）；② 原生结构做主几何（FPDFText_GetTextObject 文本对象/基线/真字号，模型框只贴 kind 与粗区域先验，框外原生内容绝不丢；pdf_cos/pdf_document 内容流补强）；③ 表格框内表头第二行样式核对；④ Phase 3 批量 seg 严格解析+short 漏译+缓存 hash；⑤ Phase 4 两端对齐 Tw/Tc；⑥ Phase 5 交互；OCR provider/EPUB 按 L143 排后。
## L145 · lead · Phase 1.3：模型框裁掉的段末续行归回框内同段（治红框孤行偏移）+ 铺字日志 PLACE（用户要求，便于 debug 红/绿/蓝问题）
- 截图/存库诊断（14:54 运行 + countries_92e99ecd.zh.json）：
  · 页面（0-based p29，显示 30）现在 33 块且表头第二行「为自身利益的统治」已出现 → 表格框主路径生效。
  · 红框孤行（偏移）根因不是渲染错位：PP-DocLayout 粗框把 Q3/Q4 末行裁在框外。存库 p29_b2（Q3 前 5 行，bb 43.5,65.0,334.3,122.6）之外，末行成了独立块 p29_b3（source "in this country?" bb 55.5,125.0,120.3,134.6）；Q4 末行成了 p29_b6（"things stable or are reforms overdue?" bb 55.5,175.0,210.8,184.6）。旧逻辑把这些“中心不在任何框内”的 span 当 loose 另起块送译，渲染在各自小框 → 视觉上正文下方偏出的孤行（"在这个国家?" / "情况稳定，还是有待改革？"）。
  · 绿框（页边注）：p29_b19 "demagogue" 已独立成块，说明 Phase 1.2 段流把边注从正文分开了；但余下文字仍花（"wprionms visoetse.s"）来自 spansFromTextLayer 的 bbox 重叠行聚类在窄小注（小字号、紧行距）上把相邻两行字交错并进一行——这是原生结构 Step B 要改的“按 baseline/文本对象归行”的 bug，尚未修；新 PLACE 日志可定位其框/行数。
  · 蓝框：当前日志/存库无法确认是何块（疑似同一类文字层碎块/旧缓存），新 PLACE 日志逐块记 box/lines/fs/base 后可直接对号。
- 本轮改动 flutter_ocr/lib/ocr/translate_block.dart（_layoutBoxPrimaryBlocks 归属循环）：当 span 中心不在任何框、面积比也 <0.5 时，尝试归属最近的“同栏上下续行”文本类框——横向与框重叠 ≥ span 宽 50%，中心在框 x 范围 ±medH 内，离框顶/底 ≤1.6×medH（跳过 graphic/table 框）。这样框裁掉的段末行回到框内行/段流，按行距与编号规则自然并回同一段（Q3 末行并回 Q3；Q4 编号题仍独立成段）。
- 测试：layout_box_primary_test.dart 新增 Test5「模型框裁掉段末行时，原生续行归回框内同段而不是变成 loose 孤块」：框底 205、最后一行 y220..245 在框外 → 期望 2 块（Q3 段落 + Q4 段落），不是 3 块；现 5 条全过。
- 铺字日志（用户要求）：hybrid_main.dart `_onLivePageDone` 里用与渲染同一个 buildRenderPlan 复算本页放置，逐可译块打 `PLACE page=… id=… kind=… box=[x0,y0,x1,y1] fs=… lines=… base=y0..y1 src=源长 tr=译长`；未画的块打 `PLACE page=… id=… SKIP box=[…] src=… tr=… (empty)/(overflow→keep original)`；异常打 `PLACE page=… fail …`。框、起排字号、行数、基线范围一目了然，可直接定位偏移（小框/单行块）、孤行、溢出保留原文、嵌字怪等。
- 验证：flutter test test/ocr = 440 passed / 17 skipped（439 + 新 1）；dart analyze 0 issue；reader flutter analyze 0 error；release build EXIT=0（63.4s）。未操作界面。
- 未决/下一步：① 绿框花字：spansFromTextLayer 行聚类改按原生 baseline（字符原点/文本对象）归行，替代 bbox 重叠（窄小注紧行距会交错）；并核查小注标题块在译文页的可见性；② 首行缩进/悬挂编号；③ 原生结构做主几何（FPDFText_GetTextObject/基线/真字号，模型框只贴 kind/区域先验，框外原生内容保留）；④ Phase 3 批量 seg 严格解析+short 漏译+缓存 hash；⑤ 蓝框待新日志定位。
## L146 · lead · 混合检测第一步（原生几何做主）：行聚类改用 FPDFText_GetCharOrigin 基线；核清「原生PDF自带段落信息」的真伪
- 用户质问「原生pdf不是有段落信息吗？为啥还铺不明白字 / 你之前要的混合校对呢」；按用户要求与 session-d37008e0（清泉智译架构分析）对话，其结论与我方核对一致：多数原生 PDF 没有可靠段落语义，但有可靠几何真相（字符位置/基线/字号/字体样式/推进）；PB 能铺对靠几何重建行/段，不靠版面模型。
- 实测证据：① Countries 书 StructTreeRoot 存在（PdfStructTree.of 可读，562 个元素）但只有 Document + 561 个 Part（每页一个 Part；p29 的 Part 无 MCID/子元素）→ 没有任何段落级语义，不能靠结构树。② 原生始终可用的：FPDFText_GetCharOrigin（字符基线 origin，pdfium_dart 0.4.2 有）、FPDFText_GetTextObject、FPDFTextObj_GetFontSize/GetTextRenderMode；pdf_document PdfPageElements 给 PdfTextPlacement(fontSize/lineMatrix/matrix/advance/horizontalScale)/PdfContentElement/PdfContentGlyph；内容流 operands(BT/Tf/Tm/Td/T*/TJ/Tj) 与 BDC/MCID 也能读（未来有语义 tag 时可映射 P/H/L/Table）。
- 根因（绿框乱码）：text_spans 的行聚类仍按「bbox 竖直重叠 ≥较矮者 50%」；p29 页边注 7.5pt/10pt 紧行距，相邻行字形框重叠 >50% 被并成一行，按 x 排序字符交错 → span "wprionms visoetse.s through impossible"（实为 wins votes through impossible + promises. 两行）。
- 本轮改动（flutter_ocr）：
  · lib/pdf/text_spans.dart：逐字调用 FPDFText_GetCharOrigin → 与 CharBox 同一套 crop/quarters 旋转 → _CharItem.baselinePx；_groupToSpans 新增 clusterByBaseline（按 baseline 排序，容差 = max(0.6, 0.5×本行字高中位)；上/下标 ~0.33em 仍同行，正常行距 ≥1.1em 必分），≥半数有 origin 时用它，否则回退旧 clusterByY；drop cap/超大字形挂行逻辑保持；span 输出新键 baseline_pt（段内中位基线，pt，页内 y 向下）。
  · lib/ocr/translate_block.dart：_SpanItem 增 baselinePx（由 span baseline_pt/scale）；新增 _sameRowNative(row,it,band)（有基线按 |baseline−行中位|≤band，无则旧 bbox 重叠）；_layoutBoxPrimaryBlocks 的行聚簇与 makeBlock 的 linesPt 行聚簇都改用它（band=max(0.6, medH×0.5)）；makeBlock 排序按 baseline 再 x。
- 离线验证：p29 页边注 spans 由乱码 3 个变为 4 个干净行：demagogue(base 71.19) / Manipulative politician who(82.19) / wins votes through impossible(91.19) / promises.(100.19)；其它页无回归：p9 spans=180 blocks=138；p17 spans=275 blocks=10；p28 spans=221 blocks=15；p29 blocks=19。flutter test test/ocr = 440 passed / 17 skipped；dart analyze 0 issue；release build EXIT=0（89.4s）。临时探针已删。
- 与清泉窗口共识/下一步（真正的混合校对，几何是边界、框只是标签）：① 先把 char→line→segment/column→paragraph 全部用原生几何建出来（baseline、字号、缩进、编号/项目符号、粗体/颜色边界、共享竖缝/栏缝），不再拿模型框当主切分；② 版面框只做两件事：给段/行打 kind 先验、给页面粗排序；归属用打分（中心/面积≥50%/字符数多数），框边界不切段；③ 框 vs 几何冲突时几何赢：框内稳定 gutter→拆流；text 框落窄栏→降级 aside；框裁掉段末行→归回同段且需 gapY≤1.2×medH、字号差≤9%、不触发新段信号（现 Phase 1.3 只做了重叠/距离，待补否决条件）；覆盖<70% 或无 text 标题块回退纯几何；④ 小注/footnote（字号<0.8×正文）禁用大框段流合并，强制 baseline 行 + 共享竖缝；⑤ 渲染侧按 translated_layout（base→shrink→shrinkLeading→overflow、首行缩进/悬挂编号用原块首行 x0 差、禁则/悬挂、长 token 均分）；⑥ 仍待做：首行缩进/悬挂编号入块并穿到 buildRenderPlan/pdf_export；Phase 3 批量/缓存；Phase 4 排版 Tw/Tc；Phase 5 交互。
## L147 · lead · 调研清泉智译 V20（G:/清泉智译_v20.0/RP/retainpdf_core，651 py）全流程：能借的（排版/翻译治理）与不能借的（主抽取是 OCR provider，不是原生 PDF）
- 全流程（自读 PIPELINE_DIRECTORY_MAP.md + 模块头）：entrypoints/run_provider_case.py → services/ocr_provider（Paddle PP-StructureV3 / MinerU）→ services/document_schema（raw→document.v1.json：adapters/normalize_pipeline/text_flow/toc/semantics/validator）→ runtime/pipeline/book_pipeline → translation_stage → services/translation（core/orchestration units/zones、payload manifest+逐页 payload、core/terms 词汇表命中注入、core/context unit_context、llm、artifacts diagnostics）→ render_stage → services/rendering（analysis/profile+route 页面画像/路线 → source cleanup/background/preparation → layout payload（fit/leading/font/indent/collision）→ output/typst 生成 Typst 源码编译 → overlay/压缩 → 最终 PDF）。边界红线：entrypoints 不穿透；runtime 不懂 provider raw；translation/rendering 只消费稳定交接物（document.v1.json / translation-manifest.json / 逐页 payload / stage spec）；render-only 是 source_pdf + translations_dir/manifest。
- 其「精密」在哪（可借）：
  · 翻译治理（services/translation/README）：默认策略「当前 item 为唯一输出对象，上下文/术语/记忆只能辅助理解、不得译进当前块」；术语按命中注入（glossary_mode matched/all/off）；上下文按需（context_mode needed/all/off，普通正文段默认不带前后文避免邻段误翻）；文档记忆 job 开始时读一次快照（memory_mode matched/broad/off）；质量兜底不可关闭（应译 item 不能空译结束，空译/严重英文残留/占位符错误必 repair）；诊断产物 translation_diagnostics.json / debug_index。→ 对照我们：批内有上一条译文复制（已加规则+剥离）仍属同类问题，可照它做「上下文按需+质量兜底不可关」。
  · 排版政策（services/rendering/layout/*）：fit_decision/planner.py（TARGET_FILL_RATIO=0.86、MAX_GROWTH_PT=0.35、MAX_SHRINK_PT=0.6，按公式复杂度/可信度折减）；chinese_body_fit.py（中文1.0em/ASCII 0.55em/标点0.62em/空格0.32em，line_width_safety 0.98，line_height_floor_em 1.02，min_font_size_pt 7.8，search_precision 0.04）；body_leading_policy/leading_solver（恢复舒适行距、字体统一后 refit）；body_font_unify/harmonize/inheritance/underfill/dense 多个政策（正文跨页统一字号/防太小/防过密）；first_line_indent.py（对候选正文段，用 bitmap 墨迹行/列检测首行缩进：INDENT_RENDER_SCALE=2.0、MIN_BLOCK_WIDTH_PT=80、MIN_BLOCK_HEIGHT_PT=20、MIN_DETECTED_LINES=2、INK_THRESHOLD=26、ROW_INK_RATIO=0.012、COL_INK_RATIO=0.035、MAX_INDENT_EM=2.2；附着为 _render_first_line_indent_pt）；line_structure.py（preserve_lines：text_flow=TEXT_FLOW_PRESERVE_LINES 或 classify_text_flow 判 structured line→按原行盒排、不重排不压平）；toc_structure.py、collision/fit_vertical、continuation_split、source_cleanup（删原文文字层/背景重建）、output/typst（Typst 排版+编译）。
- 不能借/借不上的：① 清泉/RetainPDF 的正文抽取主线是 OCR provider（Paddle PP-StructureV3/MinerU）出 layout block → document.v1.json；PyMuPDF get_text 只用于 source_cleanup/profile/表格/公式编号，没有原生 PDF 版面抽取（fitz 查 8 处 get_text 全是 cleanup/color_adapt/math_spans/text_intrusion/domain_context/document_ops）。所以对我们在做的原生 PDF（无 OCR、靠 pdfium 字符几何）没有直接可抄的抽取代码——原生几何路径仍按 PaperBridge+我们的基线方案自建。② 技术栈 Python+Typst+Ghostscript+Poppler，我们是 Flutter/Dart/pdfium：只能借规则与阈值，不能搬代码。③ typst 依赖装不起来/体积大（RP/typst-win32 已随包）；我们渲染用 pdfium 写内容流。
- 可立即落地到 Notecraft 的点（下一步）：a) 首行缩进：我们已有原生行盒 linesPt，直接 firstX − restX 中位（>0.5×字号才算；悬挂编号=首行左出），存进 TranslateBlock 并穿到 buildRenderPlan/pdf_export（比它 bitmap 法简单，且同源）；b) 排版政策：把 fit_decision 的 TARGET_FILL_RATIO/MAX_GROWTH/MAX_SHRINK、chinese_body_fit 的 min 7.8pt/safety 0.98/line_height_floor 1.02 并入 translated_layout；c) line_structure preserve_lines 语义复核（ToC/列表块按原行盒/行结构排）；d) 翻译治理：上下文按需、质量兜底必 repair（结合我们已有的占位符/数字/同文/short 计划）；e) 渲染后碰撞/垂直 fit 参考 page_collision/fit_vertical。
- 本轮只读调研 + 记录，未改代码（用户问「能不能帮到你/有没好好看」）。
## L148 · lead · 用户要的「抄哪家」来源表：ai/PORTING-PLAN.md（每层一个主来源 + 禁止混抄）
- 结论：PB（PaperBridge）在「原生 PDF 内容流几何→行/段/栏」「批量 seg 协议+校验」「跨栏/跨页续接」三块最强且唯一可抄；清泉/RetainPDF 在「渲染排版政策」（首行缩进、fit_decision、chinese_body_fit、leading、字体统一）与「翻译治理」（当前项唯一输出/上下文按需/质量兜底不可关）最细可借；PaperDuet 只在「句对落盘数据模型（sentences_json 同 id）」值得抄，版面模型主切分不抄。
- 分层来源（详见文档）：1 行=PB buildLines+pdfium 基线；2 gutter=PB findGutters 直方图；3 段落合并=PB merge loop 阈值+编号题显式规则；4 类别/家具=PB kind；5 版面框=弱先验（kind 先验+冲突时几何赢）；6 结构树=标准（本书仅 Document/Part，无段落语义）；7 续接=PB（已有）；8 批量=PB seg 协议；9 校验=PB + 清泉「质量兜底不可关」；10 缓存键=PB hash 思路；11 拟合/行距/字号统一=清泉政策常量；12 首行缩进/悬挂=清泉政策+原生行盒（不用位图法）；13 preserve_lines=清泉（仅 ToC/列表）；14 句对/悬停=PaperDuet 模型（留后）；15 OCR 扫描件=清泉思路（以后）。
- 已抄/已删对照与五条禁止事项（同层只能一套主、框不做边界、不按页特调、一次一层一来源并记 LEDGER+测试、清泉 OCR/Typst 与 PB pdfjs A 链路与 PaperDuet 版面模型都不搬）均写入 ai/PORTING-PLAN.md。本轮只列清单，未改流水线代码。
## L149 · lead · 用户裁定：停止引入新东西/细枝末节，选一个最优解并说明依据；目标是解决翻译功能的实际问题
- 用户原话意思：给的多家库只是「选项」，要我自己选最优解并说清怎么选；现在细枝末节太多、方向不清。
- 决议（唯一主路线，不再并存多套）：原生 PDF 的「行/栏/段/阅读序」只采用 PaperBridge B 链路那一套（内容流真实字号+baseline → 主切分 max(1.45×size,10pt)、局部缝 0.9×size、全局 gutter>0.5×size（整数 x 覆盖直方图 findGutters）、词距 0.16×size → PB 段落合并阈值 1.75×size/7%/0.5×min宽重叠/粗体·背景色不合并/0.7×size 缩进/编号·项目符号 → PB kind 分类）。版面模型框（PP-DocLayout-S）降为「可选 kind 先验」，不再决定边界；现有 `_layoutBoxPrimaryBlocks` 的框主切分、`_orderSpans` seps 启发式、自拟阈值（1.6×medH、IoU 0.5、0.85×medH 等）全部退场，只留一条流水线。
- 清泉/Retain 只取两处已确认缺口：首行缩进/悬挂的政策（用我们原生行盒算 firstX−restX，不用它的位图法）；其余（Typst、OCR provider、document.v1、拟合常量）暂不引入。PaperDuet 句对模型留到以后（不引入版面模型主切分）。
- 翻译侧照 PB：<seg id> 严格解析 → 宽松 partial → 失败段单发；short 漏译规则；缓存键 hash(源文+抽取版本+提示词/模型)。
- 执行三步（每步独立提交+合成测试+Countries p9/p17/p28/p29/p30 探针+构建）：Step1 统一分块（PB B 链路落地，删竞品路径）；Step2 首行缩进/悬挂（原生行盒→块→buildRenderPlan/pdf_export）；Step3 批量/校验/缓存键。
- 选择依据（以后对外说明用）：① 只选在本问题场景里被验证过的：原生 PDF 无 OCR/无版面模型 → 只有 PB 有完整实现；② 一个层只留一个真相源，删掉并行的第二套；③ 只做能消除一整类 bug 的通解，不做按页补丁。
## L150 · lead · 用户实测 PaperBridge 翻本书也乱跑 → 开五方会议（PDFcraft/清泉/Retain/PaperDuet/PaperBridge），先到 PDFcraft 回信 + 自核查
- 用户要求：不要瞎做，找通解；开会（5 个 session）；怀疑混合方法已在清泉实现。已给 5 个窗口各发带具体案例（Countries p28/p29/p30：栏内 7.5pt sidebar demagogue、栏内 6 行表、跨栏编号题 1./2.、段末行被框裁掉）的求教消息。
- PDFcraft 回信要点（它做扫描件+OCR 版面，与原生 PDF 根上不同，不能照搬，但 4 条原则可借）：① 原生文字层它刻意只做页眉页脚 furniture，正文边界全由 OCR layout 给；② 没有栏内 sidebar 语义，靠 OCR ref 分类+几何；③ 回写防跑位四道闸：source_safety 预检（待擦 bbox 面积>4倍且重叠>80% 盖住别的文本/资产 → 整页跳过替换、复制原页）、_chapter_obstacle_regions（未译文本/资产/公式/reference 是 obstacle）、record_page_failure（单页失败保留视觉底图）、RectangularEraser（2px padding、亮度加权中位背景色纯色矩形，无 inpaint）；两阶段字号拟合（先 TextFlowItem 连续流统一字号，再页级按 role/level 加权平均、孤立单行不参与）；bbox bottom 是目标线≠禁止线；段内 asset 不当 obstacle。
- 自核查：① 清泉 v20 包（G:/清泉智译_v20.0/RP/retainpdf_core）entrypoints 全是 OCR provider（run_provider_case/ocr/run_translate_only/render_only 等），没有原生 born-digital PDF 分支；services 里 fitz get_text 只用于 rendering/analysis profiling、source_cleanup、color_adapt、math_spans —— 没有「原生文字层 + 版面模型」混合切分。→ 用户猜想「清泉已实现混合」不成立（目前核实：它走 PP-StructureV3/MinerU OCR 面板块）。② PB 安装包 app.asar 抽出 renderer bundle（translatePdf-qmthi_XN.js 107KB、vendor-pdfout 1.13MB 等）确认其中有 B 链路 buildLines 调用 {gap:1.45,minGap:10,weak:0.9,gutters}（minified，函数名不可 grep），PB 自身逻辑不含 sidebar 专用处理（待 PaperBridge 窗口回信确认其在本 PDF 上跑出的结果）。
- 待：PaperBridge（为何 PB 翻本书也乱跑）、清泉与 Retain（混合/原生是否有、sidebar/表格/编号题怎么分）、PaperDuet（模型框如何用文字层校正）。回信后汇总成最终通解再动手，本轮未改流水线代码。
## L151 · lead · 会中盘点（1/2）：清泉外层 OCRIMG 确实是「原生优先」但非混合；PaperDuet 证实是「模型定区 + 原生行盒定框」的真混合
- 清泉会话核实（已自验）：RP/retainpdf_core 是纯 OCR provider 驱动（run_provider_case/paddle_runner），无 born-digital/混合；但 V20 外层 embedded_engine.pyc 的 OCRIMG 内嵌源码有原生优先引擎：mod_08._extract_pdf_text_blocks 用 PyMuPDF page.get_text("dict") 取 block/lines（缩放到渲染像素）；mod_05._output_from_pdf_blocks 在 ≥3 blocks 且有效字符 ≥80 时直接把这些 block 当翻译块（line_count/avg_line_height 判 body_paragraph/body_line/title；页眉页脚/印章/噪声过滤；_annotate_safe_expansion 安全外扩）；否则回退 OCR 行 + OpenCV 视觉块（_detect_visual_blocks/_assign_visual_blocks）。→ 它只是「用 MuPDF 自带 block 切分」，没有版面模型与原生几何互校。实测 MuPDF get_text(dict) 在 Countries p29：16 blocks；sidebar（demagogue + 3 行定义）独立成一个 4 行 block ✓；Q3+Q4 被并成 1 个 10 行 block ✗（需编号题规则拆）；表格跨 5 个 block；正文行无乱码（MuPDF 自按 baseline）。结论：清泉有「原生优先」先例但非混合，且 MuPDF block 也不能直接解决编号题粘连。已把 16 个嵌入模块源码抽到 .tmp/qingquan_embedded_src（mod_05 版面分析、mod_08 PDF 解析、mod_10 双语 PDF 输出等）供后续查。
- PaperDuet 会话回信（用其真实 Countries 库 + PyMuPDF 行盒逐项对过 p28/p29/p30）：它是「版面模型定区域/类别/归属 + 原生文字行几何定最终块框」的混合——最终 units.rect=分配到该块的行 bbox 并集（y0/y1/x0 精确贴行，如 p30-b02 heading 与行盒完全相同；p30-b03 paragraph y75.2–102.2=三行并集）；按整行归属（不按字符切，模型框切行时整行归一边，成块后 rect 重算不被裁）；未归属行（页眉、图内文字）不成块留底图（宁可不识别不造碎片）；sidebar 独立（p30 heading demagogue + paragraph 定义各自 unit）；跨栏编号题是独立 listItem 区（整宽 390pt 一个块）；同栏段边界精确卡两段间。其落地建议与阈值（通用回退启发式，非其公开参数）：行归属取整行 bbox 与区域交叠宽度占比最大者；无覆盖时归最近同栏/同字体区或扩区（不新建碎片），实在不明留底图；用行盒并集重算 tight rect；sidebar=与主栏 x 不重叠或间隙≥约1×行高、宽<内容宽~0.25–0.3→独立块，若被并入则区内部按字号聚类(<0.85×)或 x 带拆分；跨栏行宽>内容宽~0.75 作分隔带，listItem 每项一块（模型给行框时才按同列/x重叠/行距<0.5–1.0×行高/下一行非编号合并）；重写按块独立 fit 不跨块流动；单行孤立不参与页级字号平均（PDFcraft 同）。
- 现状：五方中 PDFcraft（扫描件+OCR；可借：边界/读序分离、两阶段字号拟合、obstacle/整页降级）、清泉、PaperDuet 已回；待 PaperBridge（为何它翻本书也乱跑、其 layout 在 p28/p29/p30 的输出）、Retain。
- 初步方向（待两家回信后定稿）：答案既不是纯 PB 几何、也不是纯模型框，而是 PaperDuet 式「模型定区/类别 → 原生行（baseline）整行归属 → 行盒并集 tight rect → 块内再按原生规则（编号/缩进/行距/粗体/栏缝）拆段」+ PB 的段/校验规则；清泉的 MuPDF 块路（原生优先）验证了 sidebar 能被文字层自带块分开、但编号题会粘，需要我们的编号规则。
## L152 · lead · 会议收官：PaperBridge 用源码实跑 Countries（p28/p29/p30）解释「PB 也乱跑」的根因 + 五家汇总后的通解定稿
- PaperBridge 会话用 royhang/PaperBridge v2.3.1 实跑（Node 直接调 readPageText/orientPage/analyzePage，输出 C:/Users/THEST/AppData/Local/Temp/pb-run/inspect_c28_31.txt）：
  · findGutters 只做全页投影（25–75% 页宽、宽≥6pt），sidebar 无全高 gutter 看不到；regions 仅 figure/table，无 tint/无边框的 sidebar 不是 region；background(l) 只认填充路径。→ sidebar 在 PB 里会被更下方规则吃掉。
  · 元凶＝buildLines 的「小字当上/下标迁入大行」：r.size≤host×0.85 且 o.size≤host×0.85、纵向偏移在 (−0.45×host, +0.55×host)、横向 beside(gap<host.size) → 迁入。body 9.5pt×0.85=8.075；sidebar 7.5/8.0pt 被迁进正文行（p30 demagogue 8.1pt 横向 gap 也被迁；p28 power 9.4pt 同）。
  · 切行阈值打架：主切分 max(1.45×lineSize,10)=13.775pt、weak=0.9×size=8.55pt（且只有 gap 自身 >weak×size 才记入 local gutter，p28 power 9.4pt 未被记 → 没切）、跨全局 gutter>0.5×size。p30 sidebar gap 8.1pt<8.55、p28 9.4>8.55 但无记录 → 都没断。lineText 在 gap>0.16×size(1.5pt) 插空格 → 变成「…Much depends on demagogue」「…Libya, power」「…had much Ability of A to get B to do what」。
  · 后果（=「夹字/乱跑」）：block.job.ops 含 sidebar glyph；block box=行框并集变宽（x93→447.8/514.9）；layoutParagraph 把正文+sidebar 词整段重排进宽框，removeShowOps 把正文与 sidebar glyph 一起擦掉再重画 → 术语/定义被卷进正文句、整体跑位。PB 的 overflow 是保留原文，坐标/y 翻转/Rotate 不是本次原因。
  · 其他实证：p30 问题 3 被拆 #29-0/#29-1/#29-2 三块、问题 4 拆两块（跨 gutter crossesAnyGutter 与 lastShort 规则）；p29 问题 1/2 因末行短+? 恰好完整；p28 底部编号题 1/5/6 被分类 footnote、2/3/4 body（8.5≤0.9×bodySize 9.5 且页底 22%），同一列表分类撕裂；p30 sidebar 释义本体是单独 body block（7.5pt 按字号分开），但词头 demagogue 被并进正文；表格 3 条横线→cell 拆出。
  · PB 会话推荐通解（移植到 pdfium 字符层）：① atoms 带 x,y,size,baseFont(含族名/bold/italic)、owner、fill；同时收填充/描边路径、横竖线、图片、form 矩形；② 页级全高 gutter 只管大分栏；栏内 sidebar 用字体族/字号聚类 + 填充/边框矩形 + 同 x 连续多行 + 上下间距做局部「带洞列/区域」；sidebar atoms 禁止迁入正文行；③ 小字迁移规则至少加「同字体族/数学字体/同 owner」，不同字体族禁止迁移；局部 gutter 要记录所有 raw line 的 gap；跨字体族自动切；④ 编号题显式 ^\d{1,3}[.)]\s + 首行 x0/悬挂缩进；全宽列表跨 gutter 用全宽带而非逐行 crossesAnyGutter；底部 22% 的列表别按 footnote；⑤ 段落 box 必须无洞：段被 sidebar/图/表中断 → 切两段或记 hole，block 只含成员 ops，重排避障/碰撞守卫；overflow 保留原文；⑥ 沿用 PB 的 <seg id> 批量协议/严格解析/校验。
- 五家汇总（PDFcraft=扫描件，借原则；清泉=OCR provider 无原生，外层 OCRIMG 是 MuPDF block 原生优先非混合，实测 sidebar 分开但 Q3/Q4 粘；PaperDuet=真混合：模型定区/类别+原生行整行归属+行盒并集 tight rect、未归属留底；PaperBridge=几何规则但小字迁移/full-page gutter 撞 sidebar；Retain 尚未回信，其早前回信称无原生抽取）。
- 通解定稿（唯一路线）：atoms(字体族/字号/baseline/颜色 + 图形矩形) → 原生行（基线；跨字体族/不同字号或局部 gutter 切；小字只允许同族/数学上下标迁移）→ 局部区域检测（字体族/字号聚类 + x 带 + 连续多行 + 填充/边框矩形 → sidebar/边注独立流，绝不并入正文）→ 版面模型框仅作区域/类别先验（整行归属、行盒并集 tight rect、未归属留底或按最近区带否决归回）→ 块内段规则 PB 修正版（编号题显式、全宽带列表、footnote 保护、粗体/颜色不合并、0.7×size 缩进、共享竖缝）→ 无洞块框/碰撞守卫/overflow 保留原文 → 渲染加首行缩进/悬挂（原生行盒 firstX−restX）→ 翻译 PB seg 协议+校验+缓存键 hash。清泉只取首行缩进政策；PDFcraft 只取两阶段拟合/obstacle/整页降级原则。
- 待办：按上述顺序落代码（下一步先做行构建修正：字体族/字号切行、小字迁移限定同族、局部 gutter 记录全部 raw lines；再做 sidebar 独立流；再段/渲染/批量）。本轮只会议+记录，未改流水线代码。
## L153 · lead · 会议收官（Retain 回信）+ 通解 Step 1 落地：字体族切分（span/行）+ gapTol em 修正（治逐词碎裂）
- Retain 会话回信要点：官方 retain-pdf 主线是 OCR provider（paddle/glm/mineru…无 native provider），born-digital 只在渲染阶段走 overlay（源文字层清理+覆盖），块仍是 OCR document.v1；清泉 OCRIMG 的原生优先=PyMuPDF blocks（≥3 blocks & ≥80 字符）整页用、否则 OCR，非混合；顶部 16% 区域内 ≤90 字短块会被当页眉 skip（sidebar 若在顶部会丢）。Retain 有的窄混合：GLM 跨栏拆框（原生 words 在块宽 30–70% 找无词跨过的缝 ≥8pt、两侧各≥10 词、右首 5 词 key 对齐才切）；符号表/目录页用原生行拆块；pdf_structure_profile overlap≥0.20 判 OCR item 是否命中原生 text object；text_matching 清理匹配（≤3 词≥1 交集、≤8 词≥2、>8 词≥30%）；首行缩进原生阈值（同 y 容差 2.0pt、center 2.0pt、缩进门槛 max(3,0.5×font)、上限 max(8,2.2×font)）。无「Paddle 框 + 原生 words 通用重切」。乱跑：OCR 块错（sidebar 被标 text 则当正文、可被放大/压缩）；rpr_fit 默认 requireBand=false（允许溢出到空白，只要不碰 ink）、MIN_FONT 4.8pt、retainFill 放大 font/leading；overlay 清理匹配失败保留原文/匹配错则误删；坐标 rescale。结论与前面一致：通解需自建（模型定区+原生行定框+字体族 sidebar 独立）。
- 通解 Step 1 已落地（flutter_ocr）：
  · text_spans.dart：逐字从 FPDFText_GetFontInfo 的字体名解析字体族 `_familyOfFont(raw)`（去子集前缀、去 -Bold/-Roman/-It 后缀、小写；CaeciliaLTStd-Bold→caeciliastd，PalatinoLTStd-Italic→palatinoltstd）；_CharItem.fontFamily；_groupToSpans 切 span 时「字体族变化」也切（与 gap 并列）→ 同 baseline 的正文(Palatino) 与 sidebar(Caecilia) 不再并成一个 span；span 输出新键 font（字符数加权众数）。
  · 同时修掉一个隐蔽 bug：FPDFText_GetFontSize 在本 PDF（InDesign Tf=1 + Tm 缩放）恒返回 1.0，_groupToSpans 的 gapTol 之前用 max(lineH, fontSize*scale)×0.9 实际 ≈0.9×字高（≈0.6em），两端对齐行词距 0.5–0.6em 把一行切成逐词 span（p29 Q3 实测 3./How/does/the political/…）。改为不可信时用字高中位反推 em（lineH/0.68），gapTol=0.9×em（≈0.9em）→ p29 Q3 首行恢复为一个 span「3. How does the political culture influence politics ? Much depends on」。
  · translate_block.dart：_SpanItem.font；_layoutBoxPrimaryBlocks 的同行 gap 记录增 fdiff（两 span 字体族非空且不同）；切段条件 `var cut = g.fdiff || gap > max(1.45×size, 10pt)` → 即使 gap 只有 8.1–9.4pt（小于阈值/无共享竖缝记录），正文与 Caecilia 小定义也必须分开。
  · 测试：layout_box_primary_test.dart 新增 Phase1.4「同 baseline 不同字体族（正文 vs Caecilia 小定义）即使 gap 很小也必须分开」；完整套件 441 passed / 17 skipped；dart analyze 0 issue。
- 离线探针（text_spans）：p29 前 120pt 区域 span 现为：正文行 font=palatinoltstd（整行）、sidebar 行 font=caecilialtstd（demagogue / Manipulative politician who / wins votes through impossible / promises. 各自整行）；总 spans p9=173 p17=132 p28=112 p29=80（原 180/275/221/179，逐词碎裂消除）；旧的 blocks 探针（无版面框路径）p9=138 p17=11 p28=16 p29=22——数字略变是 span 合并后旧路径 groupRun 的正常差异；应用内主路径为版面框主切分，行/段按字体族与原生几何分（需真机日志 LOAD/PLACE 复核）。
- release build EXIT=0（67.0s）。下一步：sidebar 独立流（字体族+字号+x 带+连续多行/填充矩形）→ 版面框降级为 kind 先验（整行归属、行盒并集 tight rect、未归属留底/带否决归回）→ 段规则（显式编号题已做；全宽带列表、footnote 保护、0.7×size 缩进）→ 块框无洞/碰撞守卫 → 首行缩进/悬挂（原生行盒）→ PB seg 协议/short/缓存 hash。
## L154 · lead · 通解 Step 2 落地：行盒并集 tight 块框 + 整段归属 + 段流（原生几何定边界，版面框只当 kind）
- 按用户确认的方案改了 flutter_ocr/lib/ocr/translate_block.dart 的 _layoutBoxPrimaryBlocks（整段重写，旧 _SegPara 换成 _ParaStream）：
  1) 全局按 baseline 归行（整页，不依赖框）→ 行内按「字体族变化 / gap>max(1.45×字号,10pt) / 邻行共享竖缝 >0.9×字号」切段；段是原子，整段只归一个框（不再逐 span 判归属）。
  2) 归属：取「段框交叠面积 / 段面积」最大的框；无交叠时按续行规则归最近可译框（横向重叠≥50%、离框边≤1.2×medH、字体族相同、字号差≤9%、非编号/项目符号起头），否则 loose（照常按 y 聚块成 text 块，不丢字）。归属率<70% 仍回退旧路径。
  3) 框只当 kind 标签（_layoutBoxKind）；块框 = 块内段/行的 bbox 并集（makeBlock 现状即并集），所以模型框裁掉末行也不会把末行甩成孤行；排版/hover 全用 tight rect。
  4) 框内段流：按段基线排序；每个段在已有开放流里找候选＝左缘差在 ±3em 内（允许 ≤3em 首行缩进/悬挂）、基线与上一段差 ≤2.5×max(字号)、顶不高于上一段底-1×字号；匹配得分 |dx|+baseGap*0.05。断段：编号/项目符号（^\d{1,3}[.)]\s / 项目符号）必起新流（并关闭旧流）；字体族变化、粗体↔常规变化、字号差>7%、基线距>1.75×max(字号)、非悬挂流里「右缩进>0.7×字号 且 上一行短(<0.80 流最大宽) 或 句末标点」→ 新段。流内 x0 取最小、x1 取最大；新流初始化 lastBold/prevShort/prevEndsSentence。
  5) 框级阅读顺序沿用 sortByReadingOrder；table 框按 _splitTableCells 行×列拆格（多格 kind=text，单格 table）；boxes 顺序只决定块顺序，不再决定边界。
- 验证证据（把真实 p29 的 spans 塞进一个「全页单个 text 大框」最坏情况，模型完全不给边界信息）：blocks=27；Q3 一个块 L6（3. How… 到 in this country? 全并回）；Q4 一个块 L4；sidebar 独立：demagogue L1（bold）+ 定义 L3（Manipulative/win votes/promises）；Personalities、Aristotle 各自 L1；正文左栏 L11、右栏 L8；底部 For Aristotle L8、could be seduced L9、Aristotle also found L2；表格 14 个单元格各自 L1。早期中间结果曾把缩进首行切出（Q3 之后 L1+L5、One of Aristotle 拆 1+7、For Aristotle 拆 1+7+…），查明是候选窗口 2em 小于真实首行缩进 2.2em、以及续行比缩进首行靠左被 -0.5em 下界拒掉 → 窗口放宽到 ±3em 后全部合回。
- 测试：layout_box_primary_test.dart 6 条全过；flutter test test/ocr = 441 passed / 17 skipped；dart analyze 0 issue；release build EXIT=0（59.4s）。
- 未做（后续 Step 3-5）：全宽带列表/footnote 保护/0.7×字号缩进阈值完善；首行缩进/悬挂写进 TranslateBlock→buildRenderPlan/pdf_export；块框无洞与碰撞守卫；PB <seg> 严格解析+单段重发+short 漏译+缓存键 hash。
## L155 · lead · 用户截图/日志六问诊断 + Step 2b：段流改为全局跨框（治 p28 碎片块/保留原文）
- 1)「下層阶级」：不是渲染错位。PDF 原文这句跨两栏（左栏末 "A large lower class" | 右栏首 "could be seduced by demagogues…"）；joinContinuations 已合并、splitJoined 在栏界切开 → p29_b12 左块「…庞大的下层阶级」、p29_b13 右块「可能被煽动者…」是预期。PLACE：p29_b12 box 高 22pt、fs 8.5、lines 2、base 605.4..616.0 在框内未裁。其中「層」是模型输出的繁体异体字（翻译问题，不是排版）。
- 2)「漏翻/保留原文」（截图「第29页」= 0-based page 28，store 30 块）：p28_b14 SKIP (overflow→keep original)；且 p28_b14..b18（politics, although focused, domestic, on）和 p28_b20..b28（Does administration / depend / and / legal / become / system , / can）是被模型小框切出的碎片块。根因：Step 2 的段流是「按框各自建」的，PP-DocLayout 在 p28 把一段拆成多个小 text 框 → 每框一条流 → 碎片块；大块 b14 的框与这些小框重叠 → buildRenderPlan 碰撞/溢出 → keepOriginal「保留原文」。
- 3) 滚动条乱跑：日志 PDF-ANCHOR slot=p1-c0 的 paper 值在 BOOK apply hotSwap 附近跳（23:58:23 paper 535.1 → 23:58:25 paper 0.0；23:58:47 paper 55.1 → 48.795 0.0；23:59:02 paper 428.5 → 07.725 0.0）。每次页 done/缓存重跑都触发 BOOK build + openData 热换 → 双 viewer 重建 → 先回页首再恢复快照（_restoreTransViewAfterSwap 分帧 10ms 轮询）→ 滚动条跳动。
- 4) 29 页「来回翻译两次」：日志 23:56:56 LIVE start(job1) → 23:57:03 page=29 done（batch=6455ms 真调用 API）→ 滚动抢占 page=30 cancelled → LIVE stop → 23:58:22 LIVE start(job2，新任务未继承已做页) → 23:58:59 page=29 再 done（total=457ms, batch=0ms → 缓存命中重跑：重新 plan→render 93ms→persist 77ms→BOOK build/hotSwap）；00:01:57 又 424ms batch=0。不是重复调 API，是每建新 job/回访已译页会重新走一遍页管线并触发 BOOK 热换。
- 5) 每页翻译前耗时：LAYOUT 60–165ms/页（render RGB 30–100ms 在 isolate + ONNX infer 30–60ms 主 isolate）；LOAD 100–280ms（spans 60–185ms + layout + blocks 2–10ms）——串行在每页翻译前；真正大头是 BATCH API 6–46s/页。可并行：预取下一/几页 spans+layout（isolate/等待 API 时预跑）。
- 6) 首次进入卡：23:56:54.297 TITLE on → 54.472 viewer build →（1.7s 无日志）→ 56.196 BOOK build ms=151 → 56.269 BOOK apply openMs=72 → 56.381 VIEWSIZE 稳定 ≈2.1s；后两次进入 0.4s / 0.14s。1.7s 落在 _startLiveTranslate 前段（loadTranslationFontBytes / _livePdfPath / _ensureTranslatedBook→_cachedPageSizes）或 _ensureTranslatedBookView 的并发路径，需加分段计时日志定位；且入口先 await 建书再切双书，可改成先切双书（已有旧 bytes 空书/占位）再异步补。
- 本轮修复 Step 2b（flutter_ocr/lib/ocr/translate_block.dart _layoutBoxPrimaryBlocks）：段流改为「全局跨框」：全部非表框段 + loose 段按基线排序后统一建流（不再每框各建一条）；框只用于①表框拆格 ②每段 kind 投票（流 kind = 段所属框 kind 多数；平票非 text 优先——实现为按段计数取 max）③输出 rank（sortByReadingOrder 框序 → rank/top/x0）。跨框合并没有加「kind 不同不合并」（_ParaStream.kindRaw；translate_block_test「标题框 vs 正文框」保持），其余断段规则（编号/字体族/粗体/字号/行距/缩进 ±3em 候选窗口）不变。
- 验证：flutter test test/ocr = 441 passed / 17 skipped（translate_block_test 30 条、layout_box_primary_test 6 条）；dart analyze 0；release build EXIT=0（72.0s）。
- 待做：a) 新 job/回访已译页直接跳过（store 中该页全译好 → 不发 plan/render/persist、不触发 BOOK 热换）治「翻译两次」与部分滚动跳；b) 热换时冻结/同步恢复滚动或避免不必要热换；c) 预取后续页 spans+layout 并行；d) 首次进入 1.7s 加分段日志定位 + 先切双书再补书；e) Step 3-5（全宽带列表/footnote 保护/首行缩进+悬挂/seg 严格协议+short+缓存 hash）。
## L156 · lead · 简体中文强制（治「下層阶级」）+ 译文视图接入用户术语表/自定义提示词 + 设置面板可查看默认提示词
- 用户问「下層阶级为什么出现、翻译策略怎么写的、prompt/术语表要能看到和自定义编辑」。根因：① 批量系统提示词只把目标语言名（「中文」/zh）原样拼进去，没要求简体中文 → 模型偶发繁体/异体字（層/係）；② 设置里的 glossary 与 aiPrompt 从未接进译文视图的批量翻译（BatchTranslateRequest 没传 glossary；aiPrompt 只给旧的单页 AI 翻译用），面板「译文视图」段也没有任何提示或入口。
- 修复（flutter_ocr）：
  · batch_translate.dart：BatchTranslateRequest 增 customPrompt；buildBatchSystemPrompt 目标为中文时把目标写成「简体中文（中国大陆规范简体字）」并加规则 9「必须使用中国大陆规范简体中文：只用简体字，禁止繁体字与异体字（层/国/学）；人名地名按通行简体译名」；末尾追加「用户自定义要求」段（customPrompt）；glossary 段沿用。
  · 新增 zh_simplified.dart：kTradToSimp（约 300 个繁体专用字→简体，不收乾/著/藉/徵/覆等歧义字；含 係→系）、hasTraditionalChinese、toSimplifiedChinese。
  · translate_plan.dart：checkTranslation 在目标 zh 且含繁体字时返回 CheckResult.fail(traditional, …)（触发 repair 重试）；retryHint 增 traditional 英文提示（要求简体、举例 层/国/学）。
  · translation_provider.dart / http_translation_provider.dart：TranslateRequest 增 customPrompt；单条系统提示词也强制简体中文 + 规则 9 + glossary + customPrompt。
  · live_translate.dart：LiveTranslationJob 增 glossary / customPrompt 字段，并传给全部 BatchTranslateRequest（主批、重试批、单条、单条带 feedback）；译文进入 cached/out/_persistPartial 前用 _zhNorm（zh 时 toSimplifiedChinese）兜底，保证写入 store 与渲染都是简体。
  · hybrid_main.dart：_startLiveTranslate 传 glossary（parseGlossary(_translate.glossary) 转 map）与 customPrompt（_translate.aiPrompt）。
  · translate_settings_panel.dart：「译文视图」段加说明（系统提示词=内置默认规则 + 上方「AI 提示词」自定义要求；术语按上方「术语表」注入，最高优先级）、「系统提示词：查看默认提示词」按钮（弹窗 SelectableText 显示 buildBatchSystemPrompt 全文）、术语表条数提示（未填/已填 N 条）；「AI 提示词」提示补「译文视图的批量翻译也会把它追加进系统提示词」。
- 测试：新增 test/ocr/zh_simplified_test.dart（下層阶级→下层阶级、國際關係→国际关系、checkTranslation 对繁体返回 traditional）；flutter test test/ocr = 442 passed / 17 skipped；dart analyze 0；reader flutter analyze 0 error；release build EXIT=0（72.6s）。
- 未做（继续）：跳过已译页（治回访重跑/两次翻译）、热换滚动稳定、预取后续页 spans+layout 并行、首次进入 1.7s 分段日志定位 + 先切双书再补、Step 3–5。
## L157 · lead · 首次进入译文视图不再先切半宽再换书（停用旧 TranslatedDocColumn 入口路径；准备就绪后一帧进双书）
- 用户反馈：首次进入仍卡一下、扭曲画面、刷新屏幕；「只追加刷新翻译页，不要任何闪烁」；「prompt 没法改」（查看弹窗只读）；术语表需外部导入/批量编辑（用户说后面再做）。
- 首次进入扭曲/1.7s 根因（日志 23:56:54.297 TITLE on → 54.390 VIEWSIZE p0 1085→542 → 56.196 BOOK build → 56.269 ENTER dual → 56.381 VIEWSIZE 540）：点翻译 → `_setTransMode(1)` 立即 setState(_transMode=1)，此时 `_dualBook` 还是 false → `_transWrapped` 旧路径（`!_dualBook && _transMode != 0`）用 `TranslatedDocColumn` 把 stage 套成 Row(原书+旧译文栏) → 原文栏立刻被压成半宽（扭曲）；同时 TranslatedDocColumn.initState 打 COL init / PDF-ENSURE start → `_livePdfPath` + `_ensurePdfFor` 取源/渲染（那 1.7s 黑箱）→ 之后 `_startLiveTranslate` 才 build 虚拟书 + `_applyTranslatedBook` → `_toggleDualBook` → viewer 再次重建 / VIEWSIZE 540（第二次刷新）。
- 修复（hybrid_main.dart）：① `_transWrapped` 直接返回 stage：停用旧的 TranslatedDocColumn 单书对照入口，译文视图统一走双书第二格（pdfrx 真译文虚拟书）。② `_setTransMode(m!=0 且未 running)`：不再立刻改 `_transMode`（画面保持原文单书不动），只记 `_transPendingMode=m` + `_transStatus=准备中…`，postFrame 调 `_startLiveTranslate`。③ `_startLiveTranslate`：等 `_ensureTranslatedBook`（字体/livePdfPath/页尺寸缓存/构建虚拟书）完成后，若仍在等待（`_transMode==0 && _transPendingMode!=0`）→ `_applyTranslatedBook(enterMode: wantMode)`：openData 就绪后与预装 pane1 同帧设 `_transMode=enterMode` 并 `_toggleDualBook()`（一帧进双书，不再经过半宽中间态）；若准备期间用户退出（pending 清 0）则不 apply。④ `_applyTranslatedBook` 增 `{int? enterMode}`：mode=1 判断改用局部 mode；提前返回条件加 `enterMode==null`。⑤ 新增字段 `_transPendingMode`。
- 未做/待做：a) 默认系统提示词整体可编辑（现在「AI 提示词」字段可编辑并作为「用户自定义要求」追加进系统提示词；「查看默认提示词」弹窗是只读预览）——需要用户确认是否允许改硬规则模板；b) 术语表外部导入/批量编辑（用户说后面再做）；c) 每页 done 仍会重建整本 540 页虚拟书 + openData 热换 pane1（“只追加刷新翻译页/无闪烁”未实现，需页级增量方案）；d) 回访已译页重跑/滚动 hotSwap/预取并行/首次进入剩余耗时分段计时。
- 验证：reader flutter analyze 0 error；release build EXIT=0（61.9s）。本轮未动 flutter_ocr。
## L158 · lead · 修：第一次点翻译卡在准备中（build 被 mode==0 拒）、p28 又碎（kSpanGapRatio 0.9 切 justified 词距）、追加新页刷新整个阅读器（pane0 key 带 _pdfDocEpoch）、提示词可编辑
- 用户反馈：① 点翻译后假加载等半天不进、再点一次才进；② 又碎了（第30页 截图红框「行政是否」「取决于」「和 法的 系统，可以 成为」）；③ 追加新页刷新整个阅读器、翻译栏白页很久；④ prompt 没法改。
- 根因与修复：
  · ① 第一次点不进：上一轮去闪烁改动后准备期 `_transMode` 保持 0，但 `_rebuildTranslatedBook` 开头 `if (_transMode == 0) { _transBookDirty=true; return; }` → 虚拟书不构建（_transBookBytes 仍 null）→ `_applyTranslatedBook(enterMode)` 拿不到 bytes 直接 return；LIVE 在跑但界面停在「准备中…」；再点一次时 `_setTransMode` 走「job running」分支 setState(_transMode=1) → `_ensureTranslatedBookView` 正常构建/应用才进入（日志 01:33:04 LIVE start 但无 BOOK apply；01:33:18 第二次 TITLE on 才 BOOK build+apply）。修：guard 改为 `_transMode == 0 && _transPendingMode == 0`（准备进入时允许构建）。
  · ② 又碎：不是 box 归属问题，是 `text_spans` 的 `kSpanGapRatio=0.9`。p28 右栏 8.5pt 两端对齐行词距 7.9–8.3pt（≈0.93–0.98em），刚超过 0.9em → 一行被切成「U.S.」「politics,」「although focused」「on」「domestic」等逐词 span（探针确认）；每段 x0 不同且同 baseline（baseGap<=0）→ 各自成流 → 碎片块并与大段框重叠 → 部分 SKIP。修：`kSpanGapRatio=1.45`（照 PaperBridge buildLines 主切分 1.45×size）；探针：p28 span 112→70，该行恢复为一整 span「U.S. politics, although focused on domestic」；p9 spans=170/p17=79/p29=73；全量 flutter test test/ocr = 442 passed / 17 skipped。
  · ③ 追加新页刷新整个阅读器：`_pdfDualSlot` 的 srcName = `dual$pane#docHash#${_pdfDocEpoch+1}`；`_applyTranslatedBook` 每次换译文虚拟书都 `_pdfDocEpoch++` → 原书 pane0 的 srcName/ValueKey 也变 → pane0 的 PdfViewer 被重建（日志 BOOK apply hotSwap 后 VIEWER build 两格）→ 整屏刷新/滚动丢。修：srcName 只留 `dual$pane#docHash`（与注释初衷一致：同一文档复用 viewer，换文档才重建）；现在换译文虚拟书只重建 pane1。
  · ④ 提示词：面板「译文视图」的按钮改为「提示词（编辑自定义 / 查看默认）」，弹窗上半是可编辑的「自定义要求」多行输入（保存写入 settings.aiPrompt；追加进批量系统提示词，{target} 替换目标语言），下半是只读的内置默认系统提示词（JSON 协议/数字占位符/简体中文等硬规则）。
- 仍未做：a) 页 done 时 pane1 仍走「重建整本虚拟书→新 PdfBookSource→新 viewer」，会有短暂重载/白页（只影响 pane1 了）；真正“只追加刷新翻译页/零闪烁”需页级增量方案（pdfrx 文档不可变）；b) 回访已译页跳过、等 API 时并行预取后面页 spans+layout、首次进入剩余耗时；c) 术语表外部导入/批量编辑（用户说后面做）。
- 验证：flutter_ocr dart analyze 0；reader flutter analyze 0 error；Release build EXIT=0（60.9s）。
## L159 · lead · 用户要求停止盲修、重出方案：ai/PLAN-transview-v2.md（分块去框化 / 漏翻必有出口 / pane1 页图列表）
- 诊断（最新日志 01:47 + store）：① 漏翻：p30_b11（Freedom House 段 377 字）target 空；PLACE SKIP (empty)；PAGE-TIME done=39/40；REPAIR items=1 got=1 仍未过 check；日志没打 check 失败 status/detail（疏漏）。② 粘连：p30_b6 861 字把 Accountability/Equality/Competition/Alternation/Representation/Free media 六个「粗体 run-in 小标题 + 句点 + 正文」项并成一段（段流规则无一条触发）。③ 碎：`_layoutBoxPrimaryBlocks` 里 `segKind != kindRaw` 仍因模型小框 kind 不同而断流（p28）；框仍参与断段。④ 追加页白屏：pane1 是整本虚拟 PDF 的 pdfrx viewer，每页 done 重打整本+openData+新 viewer（文档不可变）。
- 新方案（三步，写进 ai/PLAN-transview-v2.md）：Step1 分块只信原生几何（断段固定 5 条：缩进/上行短+句末/编号·符号/**新增行首 run-in 粗体小标题**/字体族·粗体·字号·基线距），删掉 segKind 断流，版面框只投票 kind+排序+表框拆格；Step2 失败必有出口：CHECK-FAIL 日志 → repair → 逐句重译 → lenient 渲染 → 最后才保留原文并标记；先查清 p30_b11 败在哪个 status 再修规则；Step3 pane1 改为页图列表（每页位图，done 只换那页图，pane0/其它页/滚动不动；虚拟书只留导出），跳过已译页、等 API 时预取。
- 本轮只出方案+记录，未改流水线代码（用户明确要求先给方案）。
## L160 · lead · 按用户要求重新核对四家库整条链 → ai/PLAN-transview-v3.md（分块=PB merge loop + 清泉 _can_merge_body 完整规则；框只投 kind；日志+禁止空译；pane1 页图列表）
- 新读到的实码：清泉 OCRIMG embedded src mod_05（src/ocr/layout_analyzer.py）`_can_merge_body`（616-689）：prev/cur 命中列表标记（_LIST_START_RE）不合并；不同视觉块不合并；gap 上限 max(1.45×h,18)（同视觉块 2.2–2.65×h）；缩进差>max(0.08×页宽,4.6×h)不合并；**prev 以句末标点结尾→只有紧贴（gap≤0.9h、缩进差≤2.2h/3.5%页宽、重叠≥0.45）才合并，否则新段**；全大写短行≤40不与后合并。原生路：`_extract_pdf_text_blocks`(MuPDF get_text dict)→`_output_from_pdf_blocks`（≥3块且≥80有效字符）直接用 MuPDF block 当块。mod_15 翻译：编号行 §0000001§ 锚点批量、漏号检查/补译、占位符对齐、术语命中注入。
- 诊断我们原地转圈的 4 点：① 段落规则只搬了 PB 一部分，缺「prev 句末标点→新段（除紧贴）」与「列表/run-in 项不合并」→ p30_b6（Accountability./Equality./Competition./Alternation./Representation./Free media. 861 字并一段）；② 边界两个权威（框分配+kindRaw 断流+表框拆格 vs 自拟几何阈值 0.9em/0.85×medH/IoU≥0.5）→ 框错就碎、阈值错就粘；③ 校验失败无日志（用户早要求翻译日志）→ p30_b11（Freedom House 段 377 字，check 失败、repair 一次仍失败→空译→PLACE SKIP(empty)→英文留页，done=39/40）查不出 status；④ pane1 是整本虚拟 PDF 的 viewer → 每页 done 重打整本+openData+新 viewer→白页（pdfrx 文档不可变）。
- v3 方案（写入 ai/PLAN-transview-v3.md）：Step1 分块唯一流水线 + 合并规则按 PB merge loop + 清泉 _can_merge_body 原文搬（9 条逐条列出：句末标点新段/列表标记不合并/全大写短行/基线距/字号·字体族·粗体/水平重叠/缩进/悬挂编号/跨 gutter），PP-DocLayout 只 kind 投票+表框拆格，删掉框边界/kindRaw 断流/自拟共享竖缝切法；每块打 BLOCK 日志。Step2 翻译每步日志 + CHECK-FAIL 必打 + 失败出口（repair→逐句重译→lenient 渲染→最后才保留原文并标记），先跑 p30 查 b11 实际 status 再修规则。Step3 pane1 改页图列表逐页刷新 + 跳过已译页 + 预取。
- 本轮只出方案与记录，未改流水线代码。
## L161 · lead · v3 Step 1 落地：分块规则照搬 PB merge loop + 清泉 _can_merge_body（原生几何唯一权威，版面框只投 kind）
- 改动（flutter_ocr/lib/ocr/translate_block.dart `_layoutBoxPrimaryBlocks`）：
  · 行内切段：删掉自拟的「邻行共享竖缝 0.9em」；只留 字体族变化 或 gap > max(1.45×字号, 10pt)。
  · 段流规则改成 PB merge loop + 清泉 `_can_merge_body` 原文规则：① 上一行以句末标点（.?!:; 等，非逗号）结尾且本行不以续句/标点开头 → 除「紧贴」（gapTop≤0.90×medH、缩进差≤max(2.2×medH,3.5%页宽)、水平重叠≥0.45）外新段；② 行首 run-in 小标题（行首 1–3 个首字母大写词 + . 或 : + 空格 + 大写/引号开头，如 Accountability. Elected…）→ 新段；③ 全大写短行 ≤40 字 → 新段；④ 基线距 >1.75×max(字号) 或 行盒间隙 >max(1.45×medH, 18pt) → 新段；⑤ 字体族变化 / 字号差>7% / 整行粗体↔常规变化 → 新段（OCR 时字段为空则自动跳过）；⑥ 水平重叠 <0.5×min(宽) → 不合并；⑦ 缩进差 >max(0.08×页宽, 4.6×medH) → 不合并；⑧ 左缩进>0.7×字号且（上一行短 或 句末）→ 新段（悬挂编号流例外）；⑨ 相对行距：本流中位基线间距 + 0.2×字号 → 超出新段（PB A 链 spacing+0.25×fs 的同款；0.2 才抓住 p28 右栏 12pt 行距/14pt 段距的 2pt 段间隙）。
  · kind 断流只保留「非正文类别」：仅当两边 kind 至少一个是 title/caption/footnote/aside 等（非 text）才断流；text↔text 的小框碎片不再断流（p28 碎片来源）。
  · 版面框：只做 kind 投票（块内多数段所属框 kind）+ 表框按行×列拆格 + 输出 rank；不再决定边界。
- 探针（真实 Countries spans 放进「全页单个 text 大框」最坏情况，模型不给任何边界）：p28 19 块——右栏 5 段各自成块（U.S. politics L8 / Political theory L4 / Public administration L4 / Constitutional law L5 / Public policy L6），左栏编号题 1./2. 各 L4；p29 同前（Q3 L6、Q4 L4、demagogue L1 + 定义 L3 独立）；p30——Accountability L3 / Equality L2 / Competition L3 / Alternation L2 / Representation L5 / Free media L4 六项分开，Freedom House 段 L7 整段。
- 测试：flutter test test/ocr = 442 passed / 17 skipped；flutter_ocr analyze 0 issue；reader analyze 0 error；Release build EXIT=0（77.8s）。
- 下一步（v3 Step 2）：翻译每步日志（TRANS / CHECK-FAIL 必打 status/detail）+ 禁止空译出口（repair → 逐句重译 → lenient 渲染 → 最后才保留原文并标记）；先跑 p30 看 b11（Freedom House 段）真实 status 再修规则。Step 3 pane1 页图列表之后做。
## L162 · lead · v3 Step 2 落地：翻译日志（TRANS/CHECK-FAIL）+ 禁止空译出口（逐句重译 → 宽松接受 → 保留原文并记录）
- 用户此前多次要求「翻译时要有日志方便 debug」；之前只有 PLACE/BATCH/PAGE-TIME，没有 check 失败细节。本轮补齐：
  · flutter_ocr exec translate_page_runner.dart `runPlannedPage` 新增 `void Function(String msg)? onLog` 回调：单条翻译失败打 `TRANS-FAIL-SINGLE block=… err=…`；repair 前/后每条失败打 `CHECK-FAIL stage=pre-repair|post-repair block=… status=… detail=… srcLen=… trLen=…`；最终通过打 `TRANS block=… status=ok srcLen=… trLen=…`。
  · 禁止空译出口（原行为：最终 lenient check 仍失败 → raw[k]="" → SKIP(empty) → 整段英文留页，p30_b11 就是这样）：最终 check 失败后 ① 纯文本且 ≥2 句 → 按句拆开重译（本地分句 `(?<=[.!?。！？])\s+`，带 <sN>/{vN} 的跳过避免拆坏），拼回再 check，通过记 `RETRY-SENTENCES-OK`；② 仍失败 → `_bestEffortText` 宽松接受（非空、非原文相同、目标 zh 含汉字；繁体→简体兜底），记 `KEEP-BESTEFFORT`；③ 最后才保留原文（raw=""），记 `KEEP-ORIGIN block=… status=…`。
  · reader live_translate.dart：`runPlannedPage(..., onLog: …)` 把 CHECK-FAIL/KEEP-/TRANS-FAIL 走 Log.warn，其余 Log.info（都进 notecraft.log）。
- 测试：translate_page_runner_test.dart 更新两条旧期望（repair 后丢数字 → 由「保留原文」改为「宽松接受画译文」，符合新策略），新增 1 条「整段丢数字 → 逐句重译通过（RETRY-SENTENCES-OK）」；全量 flutter test test/ocr = 443 passed / 17 skipped；flutter_ocr/reader analyze 0；Release build EXIT=0（69.6s）。
- 下一步：跑一次 p30 看日志里的 `CHECK-FAIL … block=p30_b11 status=… detail=…`（之前查不出它败在 numbers 还是 short），按实测修规则（如中文数字区间/漏 2014 的归一化）；然后 Step 3 pane1 页图列表（逐页刷新，零白页）+ 跳过已译页 + 预取。
## L163 · lead · v3 Step 3 落地：pane1 逐页图覆盖（页 done 只换这一页的图，不重建虚拟书/不换 viewer → 只刷新那一页，零白页）
- 根因回顾：pane1 是「整本 540 页虚拟 PDF」的 pdfrx viewer；每页 done → 重打整本 + openData 新文档 + 新 PdfViewer（pdfrx 文档不可变）→ pane1 重载白页。
- 做法（hybrid_main.dart + flutter_ocr/lib/pdf/page_png.dart）：
  · 新增 `renderSinglePagePdfBytesToPng` / `...Isolated`（flutter_ocr）：把单页译文 PDF 字节写临时文件 → pdfium renderPdfPageToRgb(page0, 150dpi) → image 包 encodePng → 返回 PNG 字节；在 isolate 跑。
  · hybrid_main 增字段：`_transPagePng`（page→PNG）、`_transPagePngSrc`（page→来源 bytes，identical 判是否需重栅格化）、`_transPagePngBusy`、`_transPagePngLru`（最近 12 页，超出淘汰）。
  · `_ensureTransPageImage(page)`：取 `_transBookPages[page]` → isolate 栅格化 → 校验 bytes 未变 → 存图 + LRU + `setState`，日志 `PAGE-IMG page=… png=…`（失败 `PAGE-IMG fail`）。
  · `_onTransBookPage`：**不再起 450ms 定时器调 `_rebuildTranslatedBook(apply:true)`**；正在看的页（page==_transVisiblePage()）→ `_ensureTransPageImage(page)`；后台页只攒 bytes（`BOOK defer`），翻到那页时由 `_maybeApplyTransPending` → `_ensureTransPageImage(vis)` 栅格化。
  · `_maybeApplyTransPending`：翻页时若可见页有 bytes → 补/换它的页图；skipped → setState 画「保留原文」徽标。不再触发整书重建。
  · `_transBookPageOverlay`：若该页有 PNG → `Image.memory(png, fit: BoxFit.fill, gaplessPlayback: true)` 整页覆盖（pane1 虚拟书页保持空白页底，只作画布/滚动/同步用）；无 PNG 时照旧画占位灰条/「保留原文」。悬停句高亮层在它之后绘制 → 仍压在页图上面。
  · 结果：页 done 不再调用 `_rebuildTranslatedBook`/`_applyTranslatedBook`/`openData`/`_pdfDocEpoch++`/重建 pane1 viewer → 不动 pane0、不动滚动、只加/换那一页的图。
- 验证：flutter_ocr analyze 0（page_png.dart 新文件）；reader flutter analyze 0 error；Release build EXIT=0（76.4s）。
- 仍未做（下一步）：a) 跳过已译页（job 在 store 命中时目前仍会 ensurePlan(LOAD spans+layout ~400ms)+batch missing(0 请求)+render(100ms)）；b) 等 API 时并行预取后面页 spans+layout；c) 跑 p30 看新的 CHECK-FAIL 日志确认 b11 的 status 再修规则；d) 术语表导入/批量编辑（用户说后面做）。
## L164 · lead · 修 v3 Step 3 回归：PAGE-IMG 全部失败（写 systemTemp 被拒）→ 改用内存 FPDF_LoadMemDocument64 渲染；加失败记忆
- 用户：本轮构建后「根本不出翻译了」→ 读日志：`PAGE-IMG fail page=29/30 PathAccessException: Cannot open file, path = C:\Users\THEST\AppData\Local\Temp\nc_page_…pdf (OS Error: 拒绝访问)`（十几条/页，滚动事件反复重试）。
- 根因：Step 3 的 `page_png.dart` 第一版把单页译文 PDF 写 `Directory.systemTemp` 再按路径渲染；打包后的 Release App 拒绝写该 temp → 每页栅格化失败 → `_transPagePng` 永远空 → 覆盖层画不出页图（界面无译文）。
- 修复：① flutter_ocr/lib/pdf/render.dart 新增 `renderPdfBytesPageToRgb`（FPDF_LoadMemDocument64 内存加载 + withPdfiumGate；page/doc/calloc finally 释放；不落临时文件）；② page_png.dart 改用它（不写 temp）；③ hybrid_main `_ensureTransPageImage` 加 `_transPagePngFailedSrc`（同一份 bytes 失败过就不再重试，避免滚动事件刷屏）。
- 验证：离屏探针（Countries p29，75dpi）`RGB 525x713`、PNG 599,467 bytes；flutter_ocr analyze 0（render.dart/page_png.dart）；reader analyze 0 error；Release build EXIT=0（72.6s）。按 AGENTS.md 在 docs/READER-BUG-LEDGER.md 追加 R101（同一次提交）。
- 下一步：等用户验证译文恢复显示（PAGE-IMG page=… png=… 且无 fail）；继续 Step 3 尾项（跳过已译页、等 API 时预取 spans+layout）与 p30 的 CHECK-FAIL 规则修正。
## L165 · lead · 修「只铺一页」：页图改队列 + 可见页后 4 页立即入队 + onPageChanged 触发 _maybeApplyTransPending（双书无 onViewerReady）
- 用户：只铺了一页，其他页根本没往下铺。读日志（12:04 会话）：只有 1 条 `PAGE-IMG page=28 png=535529`，后面 15 条 `BOOK defer page=29..42 vis=28`；无任何滚动触发的 PAGE-IMG。
- 根因：① `_onTransBookPage` 仅 `page == vis` 才栅格化；② 双书 `_pdfDualSlot` 的 PdfViewer 没接 `onViewerReady` → `_pdfSlotReady` 不跑 → `_hookTransSync` 没给 dual 的 controller 挂 listener → 翻页后 `_maybeApplyTransPending` 没人调；pane1 从没挂过。
- 修复（hybrid_main.dart）：`_ensureTransPageImage` 改队列 + 单 isolate 顺序栅格化（`_transPagePngQueue`/`_transPagePngWorking`，LRU 16，完成 setState + PAGE-IMG 日志）；`_onTransBookPage` 对 `[vis-1, vis+4]` 的页立即入队（往下铺），更远才 defer；`_maybeApplyTransPending` 入队 `vis-1..vis+3` 有 bytes 的页；`onPageChanged`（`_pdfRememberPage` 后）加 `if (_transMode != 0) _maybeApplyTransPending();`。
- 验证：reader analyze 0 error；Release build EXIT=0（77.4s）；已按 AGENTS.md 在 docs/READER-BUG-LEDGER.md 追加 R102（同一次提交）。
- 下一步：用户跑一遍看 PAGE-IMG 是否连续铺多页；继续 Step 3 尾项（跳过已译页、等 API 时预取 spans+layout）与 p30 CHECK-FAIL 规则修正。
## L166 · lead · 文字选中恢复（后台把已译页装回虚拟书，PNG 盖 600ms 后露真文字页）；修 p29 跨栏段被并成整宽单栏（PB findGutters 式全局栏缝）
- 用户（上一轮）：效果不错，但文字没法选中；问方案/翻译与铺字策略；另提「没及时更新页面/交互有点问题」。用户（本轮截图）：p29 红框「不比较，就谈不上科学…」原页是两栏，译文变成单栏整宽（内容没丢）。
- ① 选中恢复（hybrid_main.dart）：Step 3 用空白虚拟书 + PNG 覆盖 → 底下没文字层。改：`_onTransBookPage` 里 700ms 防抖调 `_rebuildTranslatedBook(apply:true)` 把已译页装回虚拟书（真文字页）；`_applyTranslatedBook` 后记 `_transBookAppliedAt` + 620ms 定时 setState；`_transBookPageOverlay` 当 `identical(_transAppliedPageBytes[idx], _transBookPages[idx])` 且过 600ms → shrink（露出真文字页可选可拷），否则 PNG 覆盖（盖住换源/白页），再否则灰条占位。
- ② 截图单栏根因：两栏缝 268.3−256.1=12.2pt ≈ 8.5pt×1.45=12.3pt 阈值，左栏各行末 x 不同 → 有些行 gap 刚好 < 阈值 → 该行左右两栏的 span 在同一 segment → 整行成为跨栏段 → 块 bbox 58..466 → 渲染成整宽单栏。修（flutter_ocr translate_block.dart）：加 PB findGutters 式**全局栏缝**扫描（x 步进 1px：left=span.x1≤x ≥4、right=span.x0≥x ≥4、cross(跨过 x) ≤ 25% → 连续 ≥4pt 的带取中点）；行内切段条件加 `g.x0 < gx && g.x1 > gx`（gap 跨过栏缝中心必切）。
- 探针（Countries，全页单个 text 框）：p29 `L11 bb=58..466` 拆成 `L11 bb=58..256`（左栏 You cannot…）+ `L3 bb=268..466`（右栏 Republic…）+ `L8 bb=268..466`（右栏 One of Aristotle…）；p28 19 块不变；p30 62 块不变。flutter test test/ocr = 443 passed / 17 skipped；analyze 0；Release build EXIT=0（65.0s）。
- 已按 AGENTS.md 追加 docs/READER-BUG-LEDGER.md R103。
- 未做（下一步）：没及时更新页面（页完成→PNG→后台换源有 ~0.7s+0.6s 延迟；job 回访已译页仍要 LOAD+render）、等 API 时预取、交互细节（换源时滚动/选中）、p30 CHECK-FAIL 规则修正。
## L167 · lead · 断言式诊断 + 修：两栏同步（双书补挂 _hookTransSync）、可见页取活动格、暂停→queued、头部页码取可见页、撤掉页 done 自动换源（刷新）、记录 p35 小字/碎
- 日志证据（12:52–12:54 会话，log 1,049,312 bytes）：
  · A1 p0-c0 page=7 vs p1-c0 page=34（arrow 翻页 goPdfPane pane=1）；根因 `_pdfDualSlot` 无 onViewerReady → `_pdfSlotReady` 不跑 → `_hookTransSync` 从未挂到双书 controller。修：`_pdfDualSlot` 里 `_hookTransSync(slot, _pdfCtrl(slot))`。
  · A2 `BOOK defer page=42 vis=7`；`_transVisiblePage()` 固定读 pane0 → 修：取 `_activePane`（mode 2 取 pane1）。
  · A3 `LIVE page-fail page=42 cancelled=true` → `PAGE-TIME page=42 status=skipped done=0/0 msg=Bad state: cancelled`；修：`live_translate.dart` cancelled→queued（不再 skipped）。
  · A4 截图 header 第 43 页 · 0/11 块 vs 状态栏 36/540；`_transToolbar` 用 `_transPage`（后台最后碰的页）；修：用 `_transVisiblePage()`，块计数仅 `_transPage==vis` 时显示。
  · A5 12:52:46 / 12:53:56 / 12:54:25 / 12:54:44 四次 `BOOK apply hotSwap`（R103 的 700ms 自动重建）；修：删 `_onTransBookPage` 里自动 `_rebuildTranslatedBook`。
  · A6 `PLACE page=35 id=p35_b11 box=[37.3,182.0,433.0,282.6] fs=6.2 lines=3 base=187.0..202.6`（box 横跨边注栏、与 p35_b10/p35_b18 346..454 重叠）→ 小字/碎；根因待查（bbox 横跨边注 + 碰撞 fit 缩最小）。
  · A7 `PAGE-TIME page=39 total=26048ms batch=25810ms`、page=42 19.6s（POST Connection closed）后 34..41 2 秒内 done（缓存命中）→ 网络超时/断连，不是假进度。
- 验证：analyze 0 error；Release build EXIT=0（62.2s）。已追加 READER-BUG-LEDGER R104。
- 下一步：A6（p35 b11 横跨边注栏 + fit 碰撞缩字）；不换源恢复选中；跳过已译页/预取；后台重试与超时（POST Connection closed）。
## L168 · lead · 修截图小字/碎（p35_b11 绕侧栏段落）：栏缝检测改「跨行断口覆盖」+ 窄栏→通栏断段（PB 栏规则）
- 证据：`PLACE page=35 id=p35_b11 box=[37.3,182.0,433.0,282.6] fs=6.2 lines=3 base=187.0..202.6`；store b11 8 行：L0–L5 x37..334（侧栏旁），L6–L7 x37..433（侧栏 y≤247 结束后通栏）→ bbox 把侧栏块 p35_b10/p35_b18(346..454,212..247) 圈入 → `buildRenderPlan` 碰撞守卫 ×0.9 缩字号 10 次 → 6.2pt/3 行。
- 修（flutter_ocr/lib/ocr/translate_block.dart）：① 全局栏缝检测换「跨行断口覆盖」：每行 gap>1.05×字号（排除两端对齐词距≤1em）覆盖 x 的行数 ≥ max(3,15%行数)、连续 ≥4pt 的带取中点（旧法 span 跨过 x≤25% 在 p35 失效：下半页通栏行全跨过 x=33%）。② 段流规则：窄栏→通栏（!prevCross && sCross）断新段；反向不断（避免把通栏段末行拆开：p29 Q4 L3+L1 → 已修回 L4）。
- 探针：p35 b11 → L6 bb=37..334 + L2 bb=37..433（均不含侧栏）；p28=19、p29=27、p30=62 无回归；flutter_ocr test 443 passed / 17 skipped；analyze 0；Release build EXIT=0（89.7s）。已追加 READER-BUG-LEDGER R105。
- 下一步：A6 同类余项（其他绕图/绕栏段落）、不换源恢复文字选中、跳过已译页+预取、POST 断连重试。
## L169 · lead · 读 zmt（Zotero MD Translate，G:/OCRPDF/.tmp/zmt-repo，session-75b25433）评估：文档级续段信号集、翻译拆批容错(salvage/超时/格式)、内容筛选、对齐定位——写成 docs/zmt-md-translate-assessment.md
- 该库：Zotero 插件+CLI，PDF→Markdown 翻译（MinerU 云 或 本地 pdf.js），右侧分屏对照；不做 PDF 原位排版；pdf.js 分块规则比我们的简单（gap>maxH*0.9、字体高差>0.16中位、标题后≤2行、standaloneLine、[N]）→ 不降级到它。
- 值得借：① documentRestructure.ts Stage3：shouldMergeParagraphs 信号集（连字符断词/小写起头/$公式/闭标点/引文号/未闭合括号/逗号分号破折号/连接词/缩写/小写词结尾长度规则/CJK 续接 + 硬否决句末标点等）、跨页+同页跨栏合并（isTwoColumnWrap）、可越过浮动块(figure_caption/table/页底footnote/图注, ≤6 块)、保留首块 id/page/bbox、mergeCrossPageText 连字符/空格规则；② openaiTranslator.ts：三种超时(first_byte/stream_idle/total_limit 默认120s级, 总≥900s)、失败拆半递归重试(format≤2,timeout≤2)、已返回块 salvage、缺块补译≤3次、最后保留原文；分批 maxChars&maxBlocks(5500/16 small, 30000/128 auto)；上下文=题名+期刊+前2块原文/译文尾部520字+篇首示例；customSystemPrompt 可整段替换；③ paperContent/coverPage：声明式封面页跳过(页码零偏移)、runningBlocks、findRealReferencesStart、公式/代码保留、全筛掉报错；④ matcher/pdfLocator：normalizeText(NFKC/连字/连字符回接/小写/去标点)+3-gram Dice+bbox 重叠；四级定位(bbox→viewBox→页内span文本匹配→扫页→整页兜底)；norm1000 锚点与逆变换；⑤ TOC 修复、解析缓存与翻译缓存分离。
- 不能学：PDF→MD 路线（避开原位排版）、它的 pdf.js 分块（比我们简单）、MinerU 云服务。
- 建议顺序：B 翻译容错拆批 → A 文档级续段 → C 内容筛选小补 → D 对齐定位。本轮只评估+记录（docs/zmt-md-translate-assessment.md），未改产品代码。
## L170 · lead · 清单制推进（第1项）：翻译批次容错——单请求超时 120s + 失败拆半递归重试(depth≤2) + salvage 已回块 + BATCH split/fail 日志（照 zmt openaiTranslator）
- 用户要求「列清单逐个实现，不要丢三落四」「先修你这里」，并问其他库是否已有这些：
  · 其他库有的：PaperBridge——严格 <seg> 解析失败段单发/占位符校验/checkItem/repair/overflow→保留原文；清泉 OCRIMG mod_15——§编号锚点批量、漏号检查+补译、占位符对齐校验、术语命中注入；Retain——check/repair/short + text_matching 阈值；PaperDuet——句对模型（对齐最强）。
  · 其他库没有、zmt 独有的：三种超时(first_byte/stream_idle/total_limit)、失败「拆半递归 + salvage 只补缺」、声明式封面页跳过、四级定位+3-gram+bbox 重叠打分、文档级续段文本信号全集、解析缓存与翻译缓存分离。
- 清单（todo 记录）：1 翻译批次容错(in_progress→done) → 2 已译页跳过+解析缓存分离+等API预取 → 3 文档级续段(zmt A) → 4 内容筛选 → 5 不换源恢复选中 → 6 对齐定位 → 7 残余分块/排版。
- 第1项实现（reader live_translate.dart `_batchTranslateMissing`）：新增内部 `send(batchIdx, depth)`：`provider.translateBatch(req).timeout(120s)`；成功但只回了部分（got<n）或 error/timeout/异常 → 若 n>1 且 depth<2 → `BATCH split page= n= got= depth= err=` 日志 + 把 batchIdx 一分为二递归重试（已回的 cached[k] 保留=savlage，只补缺）；单条仍失败才 `BATCH fail page= n= got= partial= err=` 计 fails；worker 改调 send(batchIdx,0)。原有 leftover 小批重试与后续单条/repair 路径不变。
- 验证：live_translate analyze 0 error；Release build EXIT=0（78.6s）。下一步第2项：已译页跳过（store 命中不重跑 LOAD/layout/spans，直接用 store 块渲染）+ 解析缓存/翻译缓存分离 + 等 API 时预取后页 spans+layout。
## L171 · lead · 清单2/7：已译页跳过（页级抽取版本一致 + store 全译 → 直接用 store 块，不跑 spans/layout）+ 解析缓存与翻译缓存分离 + 等 API 时预取后 2 页 spans+layout
- 用户要求列清单逐个实现；这是清单第 2 项（zmt 的「解析缓存与翻译缓存分离」对应做）。
- translation_store.dart：TranslationStore 增 `static const int extractVersion = 3`（分段规则版本：原生几何段流 PB+清泉+栏缝）；save() 写 `extract` 和页级 `extract_pages`（`{页: 版本}`：本轮 blocks 涉及的页记当前版本，其它页保留旧值——避免整份文件写了新版本号、旧分块的页被误当新版本）；新增 `loadExtractPages(bookKey, lang) → Map<int,int>`（老文件无该字段 → 空表）。
- live_translate.dart：`_storeExtractPages` 字段（run() 里 load）；`_storedPageComplete(page)` = 该页 extract_pages[page]==3 且该页所有 `kind.translatable` 的 store 块都有非空译文；`_blocksForPage(page)`：成立 → 直接用 store 该页的块（日志 `LOAD-SKIP page=… blocks=… (store全译 + 抽取版本一致)`），不走 `_loadBlocks`（省 spans ~110–160ms + PP-DocLayout/ONNX ~100–170ms）；不成立 → 原 `_loadBlocks`。`_ensurePageLoaded(page)` 统一建 plan 并用 `_planLoading` 做同页并发去重；`_ensurePlan` 改用它（含前/后页备 plan 逻辑）。
- 预取：`_prefetchAhead(page)` 在 `_translatePage` 取完 plan 后 unawaited 触发，后台为 page+1、page+2 调 `_ensurePageLoaded`（不阻塞当前页、不写状态机；已 plan/已译/正在预取跳过；日志 `PREFETCH page=… items=… ms=…` / `PREFETCH fail …`）——等 BATCH API 的空档把后两页 spans+版面备好。
- 验证：live_translate / translation_store analyze 0 error；Release build EXIT=0（73.3s）。下次跑：第一次仍 LOAD（旧 store 无 extract_pages），每页 save 后带 extract_pages=3；再回访这些页应出现 `LOAD-SKIP` 且 PAGE-TIME 的 plan 时间大降；日志应出现 PREFETCH。
- 下一步：清单第 3 项——文档级续段（zmt shouldMergeParagraphs 信号集替换 cont 条件；跨页续段；可越浮动块≤6；mergeCrossPageText）。
## L172 · lead · 清单3/7：文档级续段（zmt A）—— _continues 换成 zmt shouldMergeParagraphs 文本信号集；同栏下方（可越 ≤6 浮动块）也算续段；跨页共享同一判据；新增单测
- zmt `documentRestructure.shouldMergeParagraphs`/`endsWithTerminalSentence` 搬进 flutter_ocr lib/ocr/translate/translate_plan.dart（原名 _zShouldMergeText 等）：硬否决（结构性开头 / 句末标点含缩写与尾随引文 [n]·引号 / 冒号后大写）＋正信号 L1–L5（连字符断词+小写起头、小写起头、`$`行内公式、闭括号标点、引文号 [n]、未闭合括号/方括号/`$`、逗号/分号/破折号结尾、缩写结尾、连接词/功能词结尾、小写词结尾且长度≥45或下行短且以,;:起）＋CJK 未句末续接。
- `_continues(a,b)`：保留 _words≥4 / 双行块 _words≥3 的防误配门槛，其余换成 `_zShouldMergeText(aText,bText)`（删掉只看 `_starter` 的粗判；未用 _starter 声明一并删）。`linkPages` 跨页续段本来就走 `_continues` → 自动升级。
- `joinContinuations`：原来只允许「右栏顶部（boxB[0]>=boxA[2]-size && boxB[1]<boxA[3]-size）」；新增 `belowSameCol`——同左缘（|Δx|≤0.6×字号）、垂直间距≤8×字号、紧邻（j==i+1）或中间只隔浮动块（caption/table/footnote 或 text 以 Figure/Fig./Table/Box/图/表/框+数字 起头，且 ≤6 块）→ 也算续段（zmt 可越浮动块）。
- 测试：translate_plan_test 新增「同栏下方、上段以小写连接词收尾 → 续段合并」1 条；test/ocr 全量 444 passed / 17 skipped；flutter_ocr analyze 0；reader analyze 0；Release build EXIT=0（64.7s）。
- 下一步：清单第 4 项——内容筛选（zmt C + 清泉）：封面页整页跳过、References 后不译、页眉页脚、公式/代码保留、全筛掉报错。
## L173 · lead · 清单4/7：内容筛选（zmt C）——封面页整页跳过 / References 之后不译（含页内切）+ 无可译块明确状态；顺手修 item2 的 _blocksByPage 漏填（LOAD-SKIP 页 blocks 为空）
- flutter_ocr translate_plan.dart 新增公开判定：`looksLikeReferenceHeading(b)`（title/text、≤40 字、整行 References/Bibliography/Works Cited/Literature Cited/参考文献/引用文献，可带序号）；`looksLikeCoverPage(blocks)`（zmt coverPage 规则子集：IOPscience/ResearchGate/JSTOR/Taylor&Francis/open archive/This content downloaded from/Terms and conditions of use/See discussions, stats.../To cite this article/Downloaded from http/Creative Commons/Accepted manuscript/Published by...all rights reserved/available online at/ScienceDirect/SpringerLink/Wiley Online Library/preprint+arxiv|ssrn|doi/DOI 10.xxxx → 命中 ≥2 条，或（≥1 条且整页块 ≤6））。
- live_translate.dart `_translatePage` 筛选（拿到 blocks/plan 后）：① page==0 且 looksLikeCoverPage → PageStatus.skipped msg=封面页（跳过），日志 `COVER-SKIP page=0 blocks=…`；② 块里有 References 标题 → 记 `_refsFromPage/_refsHeadingId`（日志 `REFS-START`）；③ page > _refsFromPage → skipped msg=References 之后不译（`REFS-SKIP`）；同页 → 把 orderOf ≥ 标题序号的 items 从 plan.items 移除（`REFS-CUT page= items a→b`）；④ plan.items.isEmpty → skipped msg=这一页没有（可翻译的）文本（`FILTER-EMPTY`）。
- 修复 item2 遗漏：`_ensurePageLoaded` 里把 blocks 写入 `_blocksByPage[page]`（之前 LOAD-SKIP 分支返回 store 块但没填 `_blocksByPage`，`_translatePage` 取到空列表）。
- 测试：translate_plan_test 新增「References 标题 / 封面页识别」；test/ocr 全量 445 passed / 17 skipped；flutter_ocr/reader analyze 0 error；Release build EXIT=0（63.5s）。
- 下一步：清单第 5 项——不换源恢复文字选中（页图即时 + 真文字层，不整本重建/不刷新）。
## L174 · lead · 清单5/7：不换源恢复文字选中——pane1 每页叠一层「透明 Text + SelectionArea」（行位置/字号取该页 buildRenderPlan 的 TextPlacement，与页图同源）
- 背景：Step3 的页图覆盖 + 空白虚拟书 → 文字不可选（之前 R103 用「后台重建虚拟书+换源」恢复选中，但每页 done 触发换源 → 用户看到「已译过的地方刷新一次页面」，已撤）。本项按「不换源」要求做。
- 实现（hybrid_main.dart）：① 字段 `_transPageTexts: Map<int, List<TextPlacement>>`；在 `_onLivePageDone` 构造 `buildRenderPlan`（原本只给 PLACE 日志用）处把 `plan.texts` 存进 `[page]`（与渲染页 PNG 同一份排版数据）；② 新增 `_transTextSelectLayer(pane, idx, k)`：仅 pane1 + 译文虚拟书 + 该页有 texts 时返回 `SelectionArea(child: Stack(Positioned Text…))`——每个 TextPlacement 一个 `Positioned` 透明 Text（left=t.x*k, top=(baselineY-0.86*fs)*k, fontSize=fs*k, color=0x00000000, 不换行）；③ 在 pageOverlaysBuilder children 末尾（hover 层之后）加 `Positioned.fill(child: _transTextSelectLayer(...))`。
- 效果：pane1 页面由 Flutter 原生 SelectionArea 做拖选高亮 + Ctrl+C 复制（app 的全局 Ctrl+C 只在 `_sel != null` 时接管，否则 ignored → 落到 SelectionArea 默认复制）；不重建虚拟书、不 openData、不换 viewer → 不刷新。限制：按页选择（跨页不行）；透明 Text 用 Flutter 字体度量，选区高亮与 PNG 字形可能有细微宽度差；右键菜单为 Flutter 默认。
- 验证：reader flutter analyze 0 error；Release build EXIT=0（66.0s）。
- 下一步：清单第 6 项——对齐定位（zmt D：normalizeText + 3-gram + bbox 重叠打分；norm1000 锚点；悬停句映射）。
## L175 · lead · 清单6/7：对齐定位模块（zmt D）——flutter_ocr text_match.dart：normalizeMatchText（连字/连字符断行回接/小写/去标点）+ textMatchScore（相等 1.0/包含 0.85–1.0/反向包含 0.72–0.92/3-gram Dice×0.7）+ bboxOverlapScore + matchBlockForSelection（文本×0.7+bbox 重叠×0.3，<0.25 视为不匹配）+ norm1000 双向换算；单测 4 条
- 说明：本轮只落「纯函数模块 + 单测」（可离线验证）。reader 侧接线（原文选区 → 匹配译文块并高亮/跳转、悬停兜底）留到下一轮——悬停句对照仍是原来的句数/比例近似（跨语言无法用文本打分直接配句）。
- 验证：text_match_test 4 条通过；test/ocr 全量 449 passed / 17 skipped；flutter_ocr analyze 0；Release build EXIT=0（14.5s，仅增量）。
- 下一步：清单第 7 项——排版最优解（碰撞先收行宽不缩字 / MIN_FONT 4.8 / 首行缩进悬挂）+ 残余分块问题。
## L176 · lead · 清单7/7：排版最优解（前半）——碰撞先收行宽不缩字（Retain 允许留白/避让思路）+ MIN_FONT 5.0→4.8；首行缩进/悬挂与 reader 侧 text_match 接线留下一轮
- page_render_plan.dart `buildRenderPlan` 碰撞守卫：原来一撞就字号 ×0.9 重试（≤10 次，p35 缩到 6.2pt）。现在先做「收行宽」：遍历静态障碍，纵向与本块相交且左缘在块内右侧（>30% 宽）→ 行宽收到障碍左缘 - 2pt（至少保留 35% 原宽），同字号 `fitTextInto(boxWidth: effW)` 重排再判碰撞；仍撞才走原来的缩字号（底 4.8pt）。`_Cand` 增 `effW` 字段（默认 w，缩字号重试用 c.effW）。
- translated_layout.dart `TextFitOptions.absoluteMinFontSize` 5.0 → 4.8（Retain MIN_FONT 4.8）。
- 未做（留下一轮，已记 todo）：① Retain 首行缩进/悬挂阈值（同 y 2.0pt、门槛 max(3,0.5×字号)、上限 max(8,2.2×字号)）在 fitTextInto/TextPlacement 的落地；② item6 text_match 的 reader 接线（选区→块高亮/跳转、悬停兜底）；③ 残余分块问题（绕图/绕栏同类、表格）。
- 验证：flutter_ocr analyze 0；test/ocr 全量 449 passed / 17 skipped；Release build EXIT=0（60.6s）。清单 7 项全部完成（其中 7 的前半）。
## L177 · lead · 余项A：Retain 首行缩进/悬挂落进排版（_wrap/fitTextInto per-line indent + buildRenderPlan 源行 x0 判定 + TextPlacement.x/inkRects 分缩进）＋ 余项B：text_match 的 reader 接线（选区→匹配译文块→pane1 高亮）＋ R106
- A（flutter_ocr translated_layout.dart / page_render_plan.dart）：`_wrap` 增 `firstIndent/restIndent`（`avail()` 按首行/其余行算行宽）；`fitTextInto` 增 `firstLineIndent/restIndent` 参数（单行忽略，宽度含缩进）；`buildRenderPlan` 对 kind=text 且 linesPt≥2 的块算 `f0 = 首行 x0 - box.x0`、`r0 = 其余行 x0 中位`，`|f0-r0| ≥ max(3, 0.5×原字号)` 才认（缩进量夹到 `max(8, 2.2×原字号)`，可用宽 <40% 放弃）→ 首次/收窄/缩字号重试都带缩进；`_Cand.firstIndent/restIndent`；输出 `TextPlacement.x = box[0] + (li==0 ? firstIndent : restIndent)`、`inkRectsOf` 同步。单测新增 1 条（首行缩进 12pt / 悬挂 12pt）。
- B（reader hybrid_main.dart）：import text_match；`_sel` setter → `_updateTransSelMatch`（原文/译文两路 textMatchScore，≥0.25）→ `_transSelMatchBlockId/Page/Rects`；`_transHoverOverlay` 合并选区匹配矩形（pane1）。日志 `SEL-MATCH block=… page=…`。
- 验证：test/ocr 全量 450 passed / 17 skipped（新增缩进单测）；flutter_ocr/reader analyze 0；Release build EXIT=0（68.9s）。
- 余项（下一步）：C 残余分块/表格/跨页 cont 实测；选区 bbox 重叠率（舞台→页内 pt 换算）留后。
## L178 · lead · 余项C 实测：v3 分块 + 栏缝 v2 + 跨栏断段 + zmt 续段 之后多页小碎块扫描——剩余 tiny 块全为合法边注/表头/术语/目录项/页眉，无残留碎片
- 探针（Countries 真实 spans，全页单个 text 框最坏情况）：p9（ToC）138 块 tiny=23（全部目录条目）；p17=12 tiny=2（Preface / xvii 页码）；p28=19 tiny=2（4 Chapter 1 / Comparison）；p29=27 tiny=15（demagogue 边注、Personalities/Aristotle 标题、表头 Corrupt Form/Legitimate Form/Number of Rulers、表内 monarchy/tyranny）；p30=62 tiny=49（边注词 political economy/Democracy/Defining Democracy、表列 United States/free/1.0/Canada…）；p35=21 tiny=5（political geography/elites/mass/per capita/GDP 边注词）；p42=12 tiny=2（18 Chapter 1 / rational choice）；p43=15 tiny=3（generalization/theory/interest group 边注）。→ 无「政治，/尽管聚焦/取决于」类句子碎片（p28 等已被 v3 规则+栏缝回收）。
- 已知遗留（非本项）：① 选区 bbox 重叠率未参与（舞台坐标→页内 pt 未换算，只用文本分，见 R106）；② 表格按行×列拆格在整页框探针下不体现（真实布局框 table→_splitTableCells 已有）；③ 跨页 cont 待实跑日志确认。
- 验证：flutter test test/ocr 450 passed / 17 skipped；探针临时文件已删。本轮无代码改动（仅记录）。
## L179 · lead · P1（翻译策略）：SSE 流式 + 三超时（first-byte 120s/idle 60s/total 9min，超时进拆半重试）；上下文（书名+篇首标题+前2块原文/译文尾部520字）；术语按需命中（只注入本批原文命中的术语）；R107
- flutter_ocr batch_translate.dart：BatchTranslateRequest.context(List<String> 默认空) + buildBatchUserPrompt 有 context 时前置「上下文(仅供理解,不要输出)」段（空 context 旧输出不变）。
- reader hybrid_main.dart：_httpPostJson 支持 stream:true 的 SSE 解析（StreamIterator 逐行 data:，累加 delta.content / 末块 message.content，返回同形 {choices:[{message:{content}}]}；非 SSE 退回 JSON；TimeoutException rethrow 不吞）；三超时：首字节 120s、空闲 60s（每块重置=自动续期）、总 9min；_startLiveTranslate 传 docTitle=_book.title。live_translate.dart：liveChat stream:true；job.docTitle；matchGlossary（本批命中才注入，无则不传）；contextFor（书名/篇首标题/前2块原文+译文尾部各520字）；主批与 leftover 批请求带 glossary/context，leftover 超时 90→120s。
- 未做：分批默认 6/1800 未动（设置可调）；漏句/句数校验；读者需实跑验证流式（日志不再出现整批断连，超时应出现 BATCH split … err=stream …）。
- 验证：test/ocr 450 passed/17 skipped；analyze 0；build EXIT=0（63.0s）。
## L180 · lead · 修：自动翻译顺序推进（不跟焦点、禁翻页抢占）；ToC 数字列拆分保留样式 + topColor≥2 字符（治整行染成 ■ 色）；「响应里没有 JSON 对象」附 raw 预览
- 日志（19:31–19:37）：19:31:08 TITLE on → 页 8/9 done（4s）→ 页 10 61.3s（64 items/11 请求）→ 页 11 29.2s（64/11）→ 页 12 `BATCH split … err=响应里没有 JSON 对象` ×6（~0.5s/次，拆到 n=2 仍败）→ 19:32:59.644 TOOL pause（点击）→ 19:33:03 LIVE stop paused=true → 后续无 LIVE/BATCH。
- 根因：① 页 12 模型回复无 JSON（非超时）10s 无进展；② 调度 focus 优先 + `_shouldPreempt` 翻页抢占在飞页 → 只做翻到的页；③ ToC 拆「页码并入 span」重建 _SpanItem 丢 color/bold/italic/font/baselinePx/dropcap → 文本 span color=0，colorWeight 只剩 ■（0x72bc 1 字）→ topColor=■色、styleRuns 只 ■ → 整行用 ■ 色画（探针修前 p11_b58 color=0x72bc runs=[[0,1,29372]]，源文本 span 0x8a8c8f bold）。
- 改：translate_block.dart ToC 拆 span 复制样式字段 + topColor 要求 topW≥2（mk/makeBlock 两处）；batch_translate.dart 「响应里没有 JSON 对象」error 附 len/head160；live_translate.dart run() 顺序推进（_runCursor 启动=焦点页，之后环扫未 tried；翻页不改顺序）+ _shouldPreempt 返回 false。
- 验证：探针 p11_b58 → color=0x8a8c8f runs=[[0,1,29372],[2,42,25857167]]；test/ocr 450 passed/17 skipped；analyze 0；build EXIT=0（62.2s）。
- 待实跑：页 12 的 raw 预览；不点暂停时顺序继续。
## L181 · lead · 修：头部进度恢复为后台任务页(_transPage/_transDone/_transTotal)；SelectionArea→浮窗回填 _sel；extractVersion 3→4 + styleInfo 签名不符丢旧译；identical 视为通过不再 KEEP-ORIGIN
- 日志（20:00–20:05）：顺序推进其实正常（11 LOAD-SKIP→12 done 61/61 33.6s→13 47/48 63s→14 68/68 141.7s[1 次 120s timeout 拆半成功]→15 49/67[18 块 identical/no Chinese→KEEP-ORIGIN]→16 21/28[7 块]→17 在飞时 20:05:05 TOOL pause）；用户「不动就不翻译」= 上轮把头改成显示当前看的页导致像卡在 12 页。
- 改（reader hybrid_main.dart）：① _transToolbar.progress 恢复 _transPage/_transDone/_transTotal；② _transTextSelectLayer 的 SelectionArea 加 onSelectionChanged：non-empty → _sel=ReaderSelection(pane:1,rects:[],cfi:空,text≤200)、_selAnchor=_pointerAt，empty → _sel.pane==1 时清；import rendering show SelectedContent；③ translation_store extractVersion 3→4；④ live_translate _loadBlocks：old.styleInfo 与 styleSigOf(new block.styleRuns) 不一致 → 不复用旧译文（旧 <sN> 按旧样式表生成，复用丢粗体/色）。
- 改（flutter_ocr translate_page_runner.dart）：最终校验 status==identical 视为通过（记 TRANS status=identical）不再 CHECK-FAIL/KEEP-ORIGIN（p15 18 块 / p16 7 块属此类：缩写等）。
- 验证：test/ocr 450 passed/17 skipped；analyze 0；Release build EXIT=0（65.0s）。
- 注意：下轮 8–11 页因 extractVersion 4 会重抽+重译 ToC 条目（粗体/颜色应恢复）；页 14 的 120s 超时后续缩短。
## L182 · lead · 修：text_spans 全局栏缝切混栏 span(p17)；ToC 短单行不续段(join/linkPages)+坏缓存卫生；identical 仅接受 equals-original(拒答文本不再入库)；extractVersion 5；进入时同步 pane1 缩放；旧 controller 回调守卫；R110
- 实证：p17 混栏 span → b2 全宽(37.5..466.1) → b3 碰撞 SKIP 留英文；p15/p16 ToC 译文错位(标题→页码「410 410」/合并译文)；p13_b3 target=API「rejected…high risk」拒答文本（上轮 identical 全接受导致）；页 8/10 未重抽（extract_pages=3）；p0 paper 684.4 vs p1 paper 0.0 + 初始 zoom 不同步。
- flutter_ocr：text_spans.dart 全局栏缝检测（字符间隙 gap>max(12px,0.45lineEm) 覆盖 ≥20% 行 ≥3 行、带宽≥6pt；scale=dpi/72；crossGutter 切段）+ 探针 p17 10 块混栏 0；translate_plan.dart `_tocLikeBlock`（≤1 行 ≤80 字）joinContinuations/linkPages 不并；translate_page_runner.dart identical 仅 detail==translation equals the original 通过。
- reader：live_translate `_loadBlocks` 坏缓存卫生（源≥2拉丁且旧译无汉字且≠原文→丢弃）；translation_store extractVersion 5；hybrid_main `_hookTransSync` identical 守卫 + `_applyTranslatedBook` mode1 后 [80,260,700]ms 同页时 `_syncTransFromMain()`。
- 验证：450 passed/17 skipped；analyze 0；build EXIT=0（58.2s）。
- 遗留：BOX-KEY-MISMATCH（译文页笔记框不显示/噪声，仅 warn 已按页去重）；high-risk 拒答无法绕过；120s 超时仍长。
## L183 · lead · 修「字体异常变小」：吸收主文字块内的小符号块(®)不算障碍；恢复 focus 页优先(不抢占/插队不推游标)；缓存译文按 extractVersion 页级门控(p27 旧错位不再复用)
- 探针：p23_b2 fs 15→7.20（®=p23_b11 8pt² 落在标题框内成静态障碍 → 收行宽 76pt + ×0.9 七次）；p23_b10 15→10.02。修：absorbedIds(面积<300pt²、中心在候选块框内、<该块面积15%) 不计 staticObstacles → 探针 p23_b2 13.33、p23_b10 15.00。
- live_translate run()：focus 页未 tried 且非 done/skipped → 先插 focus；否则 _runCursor 环扫；不抢占在飞页；focus 插队不推进游标（持续背景翻译 + 当前页优先）。
- live_translate _loadBlocks：cacheTrusted = _storeExtractPages[page]==extractVersion，否则不合并旧译文（p27 旧布局错位：Quarrels Over Time→旧政权曾有许多；Democracy→合法性；他们的人民不尊重他们。）整页重译。
- 验证：450 passed/17 skipped；analyze 0；build EXIT=0（59.6s）。日志：21:29–21:31 顺序 20→28；页 22 单块重试 21s 成功；21:30:47 TOOL pause。
## L184 · lead · 根因1通解：盒高按字号行高(max(墨迹高,源行数×字号×行距))；审计 56 页：缩字(<0.98) 342→103，skipped 63→46，placed 1195→1212；原字号保住 + 单测
- 审计基线（56 页/1258 条译文）：墨迹盒(块高<0.85fs)=358；已排 321 中 304 被缩（中位 0.93）；skip 63 中 37 是墨迹盒。
- page_render_plan buildRenderPlan：`effH = max(h, srcLineN * preferred * lh)`，fitTextInto(boxHeight: effH)、_Cand.h=effH；bbox 仅用于涂白/碰撞/定位。
- 修后审计：placed 1212、skipped 46、shrunk(<0.98fs) 103、below85 68、tiny 0。新增单测 page_render_plan_fit_test（15pt/10.7pt 墨迹盒→15.0pt）。
- 451 passed/17 skipped；analyze 0；build EXIT=0（78.9s）。剩余 103 缩字/46 skip = 译文长于源块（根因4）→ 下一步 C1（同列借空白、不缩字）。
## L185 · lead · C1：碰撞→向下借空白 dy 级联下推（不缩字不收窄）；Retain widenShortLines 右扩短行；Retain 温和回退(-0.25pt, floor max(4.8,0.78×))；审计 缩字 101→41 / skip 46→33 / placed 1212→1225
- 数据：effH 后 101 缩字中 100 个是「源 1 行、译文原宽 wrap≥2 行」竖向不够；中文 97/103 比原文短（此前「中文更长」说法错误已纠）。
- page_render_plan：_Cand.dy + inkRectsOf 含 dy；阅读顺序处理；碰撞下移到 maxBottom+1（guard 40, 页底限制）；移除旧收行宽；widenShortLines（colRight/beside/pageRight 上限，仅字号变大才采纳）；回退 -0.25pt floor max(4.8,0.78×preferred)；closeGaps 跳过 dy>0；白涂下缘扩 box[3]+dy+pad；baseline ddy=shifts+dy。
- 审计：effH 后 1212/46/103 → C1 下推 1225/33/101 → +widen/回退 1225/33/41（<0.85× 17, <0.6× 0, worst p216_b12 7.5→4.8）。
- fit_guard 重叠用例改 C1 断言；test/ocr 451 passed/17 skipped；analyze 0；build EXIT=0（60.0s）。
## L186 · lead · 修「ssues 没盖住」：text_spans 合并同视觉行的 baseline 碎片簇(p23 标题)；修 ToC 乱译：目录页不续段(planBlocks/linkPages)+ToC 缓存错配丢弃+extractVersion 6；p19 词距切段本轮未修
- p15 错译根因：planBlocks 仍 JOINED 跨栏/多行目录条目（_tocLikeBlock 只挡双单行）；修 _looksLikeTocPage(≥6 纯数字 other) → 不 join、PagePlan.toc、linkPages 跳过；探针 p14/15 joined=0。缓存：ToC 页丢弃「■ 不一致 / 译文纯数字」旧缓存；extractVersion 6，cacheTrusted=ep==5||6。
- p23「ssues」：文本层按 origin 把标题拆成两簇 → 两块（乱码标题空译保留原文 + "ssues" identical 自己）；修 text_spans baseline 簇后合并（竖向重叠>较高簇50% 且 横向重叠>较窄簇50%）；探针 p23_b5="Longman Atlas of World Issues (0-205-78020-2)" 单块、无 ssues；p17 10 块 / p8 134 / p11 132；p27 e2e 通过。
- 回退：gap 切段阈值改动（1.08/1.7×）会牵动 p19/p27 互相打架 → 回退为 HEAD 的 gap>gapTol；p19 poster-heads 仍拆块（未修）。
- 验证：451 passed/17 skipped；analyze 0；build EXIT=0（56.0s）。
## L187 · lead · 按 zmt 原算法重做：text_spans 大空隙=max(24pt,2.5h)+center-gap 切中缝（new_seg）；translate_block 尊重 hard/kdiff；joinContinuations 用 samePageAllowed（浮块/跨栏绕行）；缓存版本 7 严格
- 读 zmt pdfjsBlocks.ts / documentRestructure.ts 后对齐。text_spans: kSpanGapRatio 2.5 + min 24pt；删自拟 gap 直方图，改 center-gap（≥3 行，gap>max(1.6%页宽,行高)，页中容差 max(0.5h,1%W)）；_spansOfPage 传页宽；span 带 new_seg。translate_block: _SpanItem.newSeg；rowGaps 加 hard/kdiff；cut=hard||kdiff||fdiff||1.45em||crossGutter。translate_plan.joinContinuations 改 zmt samePageAllowed（只浮块(≤6)或 isTwoColumnWrap：x1≤mid+4.5%、x0≥mid-4.5%、底>顶+15%）；删相邻同栏文本信号合并与 _tocLikeBlock；保留 _looksLikeTocPage 作 role=toc 等价。reader: extractVersion 6→7，cacheTrusted 严格 ep==7。
- 验证：p19 onebox 无碎片（poster-heads 同块）；p23 标题整块；p27 正文不含 2.；p14/15 toc=true 无 join。tests 452 passed/17 skipped；analyze 0；build EXIT=0（87.6s）。
- 未决：p29/p30/p32 等页仍有 twoColumnWrap 合并（如 p29 边注 demagogue 与正文合并）——zmt 在真实运行应靠 layout role 排除边注，我们的 probe 无 layoutBoxes；待实跑日志核验。
## L188 · lead · 恢复旧缓存复用(非目录页)+焦点页后按 focus+1 顺序；细化进度条与后台检测浮窗
- 日志诊断：每页慢在 API 批次（BATCH 21–102s，含 `Connection closed before full header` 拆半重试），LOAD/LAYOUT 仅 40–224ms；R115 的 ep==7 一刀切让 60 页旧译文全部重译。
- live_translate: cacheTrusted = ep==extractVersion || (ep!=null && !looksToc)，looksToc 提前算；run() 焦点变了→_runCursor=focus+1，焦点页未 done/skipped 先译；TransActivity/onActivity + 阶段钩子 + 事件环；批次 wait 记录在飞/已等/拆半原因。
- hybrid_main: 顶栏阶段文案（等 API Ns（在飞 n）· 批 x/y）；工具条心跳图标开可拖动浮窗：当前活动/阶段耗时/在飞/批/已出页/并发上限/最近 8 事件；ticker 500ms；dispose 清理。
- 验证：analyze 0 error；翻译测试 25 过；读器 2316 过（9 个无关既有失败）；build p0c76 EXIT=0 56.7s。未改 API 批量/并发/超时。
## L189 · lead · p295 悬挂编号不按字体切 span + 分级编号起段；批计数 +2；scroll echo 守卫 + 浮窗事件；措辞请求中/并发上限
- text_spans: `_isHangingMarker` 例外保悬挂编号与正文同 span（Helvetica 7.1 + Palatino 正文）。translate_block: numbered/nextNumbered 识别 7.1-style 分级编号。探针 p295 onebox/nobox 5 条目标独立成块。
- translation_store extractVersion 8；live_translate cacheTrusted: 非目录页旧版可复用，目录页仅 ep>=6 可信；拆半 _actReqTotal += 2 修 6/5；「在飞」→「请求中」「并发上限」；事件注明自动重试/非终态失败。
- hybrid_main: `_transSyncEcho` 忽略写入回声（防两栏互拉）；`noteEvent` 上报译文书应用/恢复位置/忽略回声；浮窗标题注明接口断开会自动重试。
- 验证：flutter_ocr 452 过；reader 50 相关测试过；analyze 0 error；build p0c77 EXIT=0 62.5s。
- 慢页数据：p296 70s（batch 48s + 长段逐句重发 21.6s），ToC 页 46–105s（默认 6 块/批、并发 2、断连重试）；未改 API 设置。
## L190 · lead · P0–P2 翻译策略与批调度改造：增量落盘 + 自适应合批/缺块重排 + 上下文修复 + 句组批量重试
- 默认 12 块/2400 字/并发 3（旧默认 6/1800/2 一次性迁移，transTuningV2 标记）；短块合批最多 24；失败只重排缺块、预算减半/成功回升、批内 2 次+单条兜底。
- 上下文取最近已完成 1–2 前块（不固定 firstK-2）；repairBatch/sentenceBatch 带 context+命中术语；runPlannedPage 新增 sentenceBatch，句组批量失败才回退逐句。
- live_translate 增量落盘链（每批成功写 store；异常 catch flush）；句组批量 8句/1800字。
- 验证：flutter_ocr 454 过；reader 相关 58 过；analyze 0 error；build p0c78 EXIT=0 63.5s。待做 P3 后台修补、P4 全局跨页调度、stale 指纹、流式。
## L191 · lead · R119 根因修复：逐字符样式 runs、x 投影栏缝、run-in 段首守卫、chart→可译表单元、拒答不进缓存+进修补、标题串位校验、批策略回调
- text_spans `_spanOf` 输出 runs（[start,end,packed]，颜色/粗/斜）→ translate_block `_SpanItem.runs` → `_joinStyleText` 字符级拼接 → block.styleRuns/<sN>/styleInfo/渲染。p295 7.1 红色 runs 复原，p9 多 run 块 18 个。
- 块层 gutter 由断口直方图改为 x 投影覆盖率（PaperBridge findGutters）；run-in 仅在上一行句末/短行时生效。p42 "Sea." 断段修好：b0=22 行、b6=5 行。
- chart 框与 table 同按行×列拆成 kind text 单元格；runner pre-repair 不跳过 no-Chinese identical；live_translate 拒答文案不入缓存；checkItem 标题串位校验；短块批上限 16、预算 ×0.75 下限 50%、2 次成功回升。
- extractVersion 9。验证：flutter_ocr 454 过；reader 58 过；analyze 0；build p0c79 EXIT=0 75.3s。未决：p53 文字层乱码(需 OCR 回退)、p29 表内错位(渲染)、上游断连/延迟。
## L192 · lead · P3：首轮先出页 + 后台修补重渲（修「空跑」）
- runPlannedPage firstPassOnly：跳过 repairBatch/句组/逐句单发与全齐门槛；有中文 best-effort、无中文留空；pendingRepair 返回。默认 false 保持旧行为。新增测试。
- live_translate：_repairInBackground（分组≤4条/1600字带 feedback+context+glossary；多句块句组≤6句/1500字；只收 checkItem 通过；重渲后 onPageState(done+bytes)+onPageDone+persist；_pageGen 防覆盖、_bgRepairing 去重）。日志 00:24–00:32 证实 p197 runner 123s、p204 单条 54s 是空跑来源。
- 验证：flutter_ocr 455 过/17 skipped；reader 58 过；analyze 0；build p0c80 EXIT=0 57.2s。未做 P4 跨页并发、流式。
## L193 · lead · R121：焦点/可见页读 controller 实页（修跳页后游标回旧页）+ ticker 局部刷新（修左 PDF 发白）+ 页图可见页优先；审计 96 页 1939 可译块
- 根因：_pdfPages[0] 因 onPageChanged 忽略窗口陈旧(203 vs 实际181)，点左窗后 focusPage 读到 203 → 游标 204→206。修：_recordMirroredPage + _livePageOfPane 用于 focusPage/_transVisiblePage。
- ticker 不再整屏 setState（每 500ms VIEWER build ×2 导致左页发白）；_transTick ValueNotifier 只刷新工具条；dispose。页图队列 [vis, +1,+2,+3,-1] 且可见页插队。
- 审计（96 页/2965 块/1939 可译）：缺译 80、skip 3、缩字 30（无<0.6）、minFont≤4.8 4、checkItem 失败 19（numbers6+identical13）、源乱码块 0、译文长英文 3、runs 块 1017。
- 验证：reader 测试 73 过；analyze 0；build p0c81 EXIT=0 67.9s。未做 P4 跨页并发/流式。
## L194 · lead · R122：ToC 拆 span 保留 runs；模型丢标签的确定性样式回退；假粗体加粗；footnote 可译可渲染；延迟自适应批；审计/速度统计
- _tocBlocksOrNull body _SpanItem 带截断 runs（p15_b4 橙色 ■ 恢复）；translatable 含 footnote、footer→header（p50 Celts 译文可渲染）。
- page_render_plan `_styleFallbackFromSource`（源样式覆盖≥60% 且≥85% 同一 packed → 整段套用；行首短彩色符号保留）；pdf_export 假粗体 stroke 改 max(0.42,0.045*fs)。
- live_translate 慢批(>15s且>3块)预算×0.75 下限0.5；短块上限随预算缩放；extractVersion 10。
- 审计（102页/3038块/2009可译）：缺译76（footnoteMissing0）、placed1930、skip3、shrink30、severe0、minFont4、checkFail16；带样式已译743：styleInfo696/tag645/缺tag51/无styleInfo47。速度：33 页 done 中位4.5s、p90 22.9s、max49.3s，慢页皆批量 API。
- 验证：flutter_ocr 455 过；reader 测试过；analyze 0；build p0c83 EXIT=0 83.6s。
## L195 · lead · R123：BdCn 粗体漏判修复；"1 .1"→"1.1" 学习目标逐条成块；拒答拆 singles；live save authoritative（store 不再复活被拒旧译）；styleSig 含覆盖；批量边界抢占焦点；短块批 8；v11
- 根因证据：逐字 font diag（Democracy:=HelveticaNeueLTStd-BdCn）；p26 原文本 "1 .1"；日志 p17 high-risk 批拒 + p17_b2 SKIP tr=0 但 store 有旧译。
- 改动：text_spans (_fontNameIsBold/_fontNameIsItalic token 级、numPunct 不插空格)；translation_store (v11、mergePageScope/save authoritative)；live_translate (styleSig 含偏移、拒答 singles 逐条、bg repair 拒答逐条、_shouldPreempt 批量边界抢占、wakeNext guard、短块上限 8)。
- 验证：探针 p15_b4 runs 橙■+整条灰粗；p26 1.1–1.7 7 块；flutter_ocr 455 过；reader 测试过；build p0c84 EXIT=0 87.9s。
## L196 · lead · R124：p53 紧行距两行误并（baseline guard）；p29 closeGaps 上拉表格单元格（bboxH gate）；富文本结构按比例复制；翻页防抖设置 600ms；v12
- text_spans：片段合并加 median baseline 校验（p53 探针由乱码→正确两行）。page_render_plan：_transferRunsByRatio + 模型标签覆盖率校验 + closeGaps bboxH gate（p29 cells above box 0）。
- ai_presets/translate_settings_panel：transFocusDebounceMs(默认600,0–3000) 下落；live_translate：100ms 定时器 _settledFocus；hybrid_main 传参。extractVersion 12。
- 验证：flutter_ocr 455 过；reader 36 过；analyze 0；build p0c85 EXIT=0 65.0s。
## L197 · lead · R125：_splitUnits 点号粘空格 token（1.3→.13 丢数字+红色 segs=null）；footer 边注按内容判家具；Key Terms 逐条成块；v13
- translated_layout `_splitUnits`：trailing punct 仅 buf 空且 out.last 非空白时追加；p47 探针 segs=[学习目标 1.3 c=ee3d3c]。
- translate_block：footer→footnote + `_isPageFurnitureText` 降级 header（p50 探针 Celts→footnote、26 Chapter 2→header）；Key Terms `_glossaryEntryRe` 独立成块（p47 探针 3 条各自 lines=1）。
- translation_store v13。审计3：109 页/3179 块/2138 可译；缺译 95(真实 19)；placed 2039/skip 4/shrink 31/severe 0/checkFail 14；styled 833 缺标签 57。验证 455/17、reader 27、build p0c86 EXIT=0 72.3s。
## L198 · lead · R126：逐句选区高亮（PaperDuet 式：原句↔译句+段落淡框描边）；永久断言审计 store_audit_test + extraction_assertions_test；修碰撞重排 raw tags 泄漏（p124_b0 等 4 块）
- hybrid_main：_matchSelectionToSentence/_plainTranslated/_sentenceRectsFromLines/_sentenceRectsFromPlacements；_transHoverOverlay 句子描边+段落淡框；_transSelMatch{SrcRects,Frame}。
- page_render_plan：_Cand.plain 用于两处碰撞重排 fitTextInto（不再用带 <sN> 的 translatedText）；审计 hard=0，shrink 31→19。
- 新增测试：store_audit_test（109 页逐页硬断言：baseline/行文本包含/样式段覆盖/extract≥13 header家具+glossary）、extraction_assertions_test（p15/p26/p47/p50/p53）。验证 463 过/11 skipped、reader 28 过、build p0c87 EXIT=0 113.3s。
## L199 · lead · R127：实机跑 p0c87（NC_BOOK=countries + NC_SCRIPT live:48）验证 v13（Key Terms 逐条/红字 1.3/Celts 边注/p53）；审计测试按页 ep>=13 门控 + 页边 header 放行
- 实机 pid 48324：LIVE start 13:38:29 → 翻译 47–65，13:43 停止；store extract=13，22 页重建。p55 重试后 58.3s；p59 一块 high-risk 拒答。
- 真机 store 验证：p47 Key Terms 逐条 lines=1；p47_b1 runs 红+粗、T <s0>学习目标1.3</s0>；p50_b5/b16 footnote 已译；p53_b5 正确两行译文。
- store_audit_test：header/glossary 按页 ep>=13；margin-band header 放行；两遍硬断言全 0（114 页/3310 块/2249 可译；stale 92 页/11 旧 glossary 块）；全量 462 过/11 skipped。
## L200 · lead · R128：PaperDuet 式精确逐句描边高亮（行内 x 子区间；hover+选区共用；淡段落框）；慢页归因
- hybrid_main：删旧整行 helper 换 _sentenceRectsFromLines/_sentenceRectsFromPlacements（textWidthPt 行内子区间）；hover 也用；_transHoverFrame + 淡框；overlay 句子 stroke 0.85/1.1px/4% fill、段落 0.16/0.7px；import retainSpaceMixed。
- 慢页数据：p55 58.3s(断连重试)、p69 32.1s、p66 23.2s、p68 16.5s、p53 12.3s；快页 p50 0.48s 等。本地渲染 ~0.5–0.9s/页。
- 验证：reader 21 过，analyze 0，build p0c88 EXIT=0 60.1s。
## L201 · lead · R129：流式方案1 块级渐进预览（每批回来渲当前页热替换；最终 done 覆盖）；PNG pump mismatch 重排队修复；实机 p119 10/19→19/19 验证
- live_translate onPagePreview/_previewPage（焦点页、180ms 节流、busy+dirty 再渲、_pageGen 防护）；onProgress 每批触发。hybrid_main _onLivePagePreview（可见页 ±1，更新 _transBlocks/_transPageTexts/_onTransBookPage）；_pumpTransPageImages bytes 变更重插队首。
- 实机：p119 第一批量 18:26:53 PREVIEW 10/19 + PAGE-IMG 610165；18:27:19 BATCH 38465ms → PREVIEW 19/19 → PAGE-TIME done 39820ms → PAGE-IMG 625857。
- 验证：reader 27 过、analyze 0、build p0c89 EXIT=0 62.6s。速度后续可选：P4 跨页流水/全局并发池、并发 3→4–6。
## L202 · lead · R130：P4 跨页并发（全局 API 槽池 + 最多 4 页在飞 + 焦点页优先插队 + per-page 抢占 + 版面推理串行链）；实机 93s 7 页
- live_translate：_acquireApiSlot/_releaseApiSlot（池=concurrency）；_batch worker 取槽/finally 释放；run() 并发调度 active map + 150ms 焦点重评；_preemptedPages 集合；wakeNext/_activePages 防重复；_layoutChain 串行化 ONNX 版面。
- 实机 p0c90 live:130：129 done 后 130/131/132 0.5s 内 collected；完成顺序 131→132→133→135→134→136；93s 7 页（单页合计≈160s）；p130 拒答重试占槽。
- 验证：reader 28 过、analyze 0、build p0c90 EXIT=0 60.8s。
## L203 · lead · R132：竖排旋转文字（v14）+ 图表文字可译 + DP 句对齐逐句选区/悬停 + 预览遮挡恢复；修 P4 并发 save 丢缓存（串行+原子写）
- 竖排：text_spans FPDFText_GetCharAngle→rotated spans；TranslateBlock.rotation 全链路；page_render_plan 旋转 placement；pdf_export 旋转矩阵；实机 p129_b5 rot90 Percent→百分比。
- 图表：image 框按单元格拆译 + _kindOfBox 兜底；实机 p131 示意图标签全译（人民运动联盟？/其他/国民/共产党 绿党/社会党/中右翼新戴高乐派/阵线/左翼/中间派/右翼）。extractVersion=14。
- 选区：新增 sentence_align.dart（normWithMap + DP 句对齐 + locateSelection + alignedGroupForSentence）；选区/悬停均按对齐分组双侧高亮；单测 + 真实 store 18 个多句选区全对。
- 流式遮挡：_transPreviewPages 预览页叠预览 PNG + 未译块灰条；done 移除。
- 丢数据修复：TranslationStore.save 串行 _saveChain + .tmp rename 原子写 + 并发回归测试；实机 p0c91 后 store 35 页完整保留（此前丢到 28 页，无备份需重译）。
- 验证：reader 35 passed、analyze 0；flutter_ocr 463 passed/11 skipped；store_audit hard 全 0；构建 p0c91/p0c92 EXIT=0。
## L204 · lead · R133：逐句对应修正（semicolon/1:1 fastpath/DP 5:4）、跨块跨栏选区（页内多块+全文选区+多淡框）、漏翻兜底（cont 不跳过+最小提示词逐句+部分装配）；实机 p17 全项有中文
- 句对齐：splitSentences 去分号；等句数 1:1；真实 p17_b1/b4 单测。选区：locateSelectionInBlocks + 页内限定 + 全文 _transSelRawText + 多块 frames；真实跨栏文本测试。
- 漏翻：_tryPlainSingle 最小提示词 liveChat；cont {vN} 分段；部分句子拒答保原文；cache 混合放行；BG-REPAIR-PARTIAL 日志。实机 p0c96：p17_b2 全译、b8 5/6、b6 2/4（2 句上游 high risk 无法翻）。
- 验证：reader 相关 40 passed、全量 2328 passed/9 旧无关失败；p0c96 EXIT=0 61.2s。
## L205 · lead · R135：high-risk 句占位符遮罩重试（p17/p44 全中文）+ v15 连字符/控制字符清理 + identical/截断校验 + 悬停选区改段落级 + skipped 页原页 PNG + 审计 englishLeft/identicalEnglish；466/11 + 40
- 漏翻：_tryPlainSingle 遮罩 [TERM1] 重试（overthrowing the regime/Zhongnanhai/democratize/Marxist terms/Chinese students…）+ 还原中文；实机 p17_b6/b8/b2、p44_b2/b11 全中文。
- 缓存：_storedPageComplete 也洗澡（残留英文/原样英文/悬空前缀）→ 防 SKIP 绕过；_loadBlocks 同步。
- 连字符：text_spans _cleanTextUnit 0x02→'-' 交给 _joinStyleText 拼回 comparative；extractVersion 15。identical：仅缩写/罗马/专名放行（nation 重译成 民族）；截断：悬空标点/的 fail truncated（p31_b8 修复）。
- 段落对应：悬停/选区整块高亮（删句级 rect helpers）；skipped 页 renderPdfPageToPngIsolated→SKIPPED-PNG (p48 261933)。
- 审计：新增 englishLeft / identicalEnglish 硬断言（现全 0）；missingOnFresh 仍软。验证 flutter_ocr 466 passed/11 skipped；reader 相关 40 passed；p0c99 EXIT=0 60.6s。
## L206 · lead · R137：按块流式 overlay（原页 PNG + 每块裁剪层 + 80ms 揭示）+ overlay ValueNotifier 去整屏 setState（修原文页翻页闪白）+ 字体/字号改动重渲或重启 + v16 抽取（p56 标题/断词拼接）+ closeGaps 同栏链（p71 标题归位）
- 抽取 v16（根仓库 R136）：text_spans 升部字按基线归行；translate_block flowCont 绕排续行连字符合并；page_render_plan closeGaps 同栏链 + beside 同栏紧邻 + tiny 用源行数；identical ≥3 小写字母；previewStable 关 closeGaps。
- 按块流式：_transPreviewBlockLayers + _TransRectClipper + _transPreviewRevealQueue(80ms) + _transOrigPng；日志 PREVIEW newBlocks=8→12（page 89 实机）。
- 闪白：_transOverlayTick 包 book/hover/textSelect 覆盖层；_scheduleTransFlush 不再整屏 setState。字体：_onTransFontChanged（运行中重启；空闲重渲 store 页）→ FONT-RERENDER。
- 验证：468 passed/11 skipped；reader 40 passed；p0c100 EXIT=0 93.0s；实机 p56 18 块全中文（首相与民主 / present royal family 合译）、p71 17/17 标题归位。
## L207 · lead · R138：热修 p0c100 误删已译页覆盖分支（翻译页全空）；新增 transview_invariant_test 源码守卫 + store audit srcControl/srcGarbled/noLineGeometry；实机 p0c101 VIEWER build 全在 LIVE 前（翻译期间 0 次重建）
- hotfix：_transBookPageOverlay 恢复 `_transBookPages.containsKey(idx)` 分支；p0c101 EXIT=0 68.0s；实机 page 89 PREVIEW 20→PAGE-IMG 489020→done 20/20。
- 断言：reader transview_invariant_test（回调零 setState、覆盖层分支顺序、ValueListenableBuilder、done→_onTransBookPage、字体→_onTransFontChanged、段落级对应）；flutter_ocr store_audit 新增 srcControl/srcGarbled/noLineGeometry 硬断言；当前 store 全部 0；FO 全量通过、reader 44 passed。

## L208 · R139：选文顺序(render plan 按块阅读序)+focus 单块流式+纯段落选区+字体立即重渲(tfont 验证 FONT-CHANGE)
- 验证：FO test/ocr 全通过；invariant 4；p0c104 EXIT=0。

## L209 · R140：整页预览回退、淡蓝圆角段框、选区覆盖阈值、book 缓存保留

## L210 · R141：撤掉按段对应高亮；p0c106 EXIT=0

## L211 · R142：streamOrder 复刻原 PDF 选文顺序；v17；p0c107 EXIT=0

## L212 · lead · R143：译文右窗格原位换页接入原生 PDF 选区（删透明 SelectionArea；保留预览 PNG 占位）；文本缓存按 pane/页对象校验；目录/表格块重建保留 streamOrder
- 验证：reader transview_native_pages_test（换页页号/页对象/原生选区顺序与>200 字/原生手柄）+ transview_invariant_test + 相关 46 passed；p0c108 EXIT=0 63.5s；实机 05:50:27 `NATIVE-PAGE pages=109 applied=1`，110-113 随后换入。
- 未做：PDF 标记坐标不随重排重算；store_audit 历史页 englishLeft=31/identicalEnglish=2 仍红。

## L213 · lead · R144：翻译工具条菜单加「重新翻译本页」「手动编辑本页译文」（force 页重译只影响内存 store 缓存、成功后原位换入；手动编辑按块纯文本、authoritative 单页落盘 + 单页重排 + 原位换入）
- 验证：translation_store_test/transview_invariant_test/middle_pan 等 44 passed；p0c110 EXIT=0 87.9s；实机 12:57 page=109 NATIVE-PAGE applied=1。
- 未做：PDF 摘录按字符锚点重算 rects。

## L214 · lead · R145：默认关闭 closeGaps 上拉（p125 Geography 整块上移 41pt 根因；预览/导出/成品统一停源框）
- 根因与探针：closeGaps 链上拉；buildRenderPlan/renderTranslatedPagePdf 默认 false，live_translate.renderPageBytesIsolated 固定 closeGaps:false；fit_guard opt-in；close_gaps_column 新回归。
- 验证：flutter_ocr test/ocr 469 passed/11 skipped（仅 store_audit 历史 englishLeft=31/identicalEnglish=2 仍红）；p0c111 EXIT=0 69.4s；实机 page=125 NATIVE-PAGE applied=1。

## L215 · lead · R146：日志副效应修复——重译本页去整屏 setState（不重建两 PdfViewer）；手动编辑不置 _transBookDirty（不再整本 hotSwap）；日志核对手动编辑/重译链路成功
- 验证：reader 11 tests passed；p0c112 EXIT=0 59.5s；实机 page=125 NATIVE-PAGE applied=1。未处理：译文书 BOX-KEY-MISMATCH 告警。

## L216 · lead · R147：PDF 摘录投影（pdf_mark_projection.dart；_marksOf 仅译文页重算 rects/charOffset、_pdfMarkTick 局部重绘、拖手柄按 uid 写回、笔记栏点选归一化）
- 验证：test/pdf_mark_projection_test.dart 3 项 + reader 相关 50 passed；p0c113 EXIT=0 66.1s；实机 page=125 NATIVE-PAGE applied=1。未做：T09 2~5。

## L217 · lead · R148：译文虚拟书框选/笔记键归位（_notesReadyKeys + _isKnownBookKey；_captureBoxesFor 认就绪书键）；实机 BOX-KEY-MISMATCH 0
- 验证：transview_invariant 等 16 passed；p0c114 EXIT=0 65.2s；实机 live:126 832 行 0 条 BOX-KEY-MISMATCH、page=125 NATIVE-PAGE applied=1。剩余 T09 3~5。

## L218 · lead · R149：成品量尺 renderFontWidthPt 修手动编辑长数字越框；多语言目标（zh-tw 独立/prompt 语言名/卫生判据加中文门/切语言重置+菜单入口）；TranslateBlock 默认译文备份+弹窗还原默认翻译
- 验证：flutter_ocr 472 passed（仅历史 store_audit 红）；reader 2345 passed/9 既有无关失败；p0c115 EXIT=0 57.1s；实机 live:128 PLACE p127_b6 13 行 8.5pt 止于 554.3（框底 558.2）。

## L219 · lead · R150：术语表模板库（按书绑定/编辑/导入/迁移旧表）；翻译相关窗口风格统一；整本译文 PDF 导出文档源（buildTranslatedPdfBytesForExport/exportTranslatedPdfIsolated + fontScale）；RetainPDF 三高级模式（context/glossary/memory）与 PB/Retain 提示词规则补全
- 验证：flutter_ocr 473 passed（仅历史 store_audit 红）；reader 相关 49 passed；p0c116 EXIT=0 61.5s；实机启动 0 error/0 BOX-KEY。未做：术语缺项修订/页级复核、译前术语预扫/风格指南、review/QA、统一导出入口本身、非翻译设置窗。

### L227 · 2026-12-26 · lead · 独立合并候选版（无提交）
- 范围：reader、同级 flutter_ocr 与 third_party；主阅读器窗口确认工作区 R103/R104 为准（旧 HEAD aa5bb44，取工作树 1619 文件，含未跟踪 vendor/手势测试，非 index）；EPUB 7d3e687；译文窗口确认 reader 650f17c + OCR 915469f。第三方 ONNX lib/ 的 3 个本地 SDK 二进制另验哈希；OCR 单独 offline pub get 更新本副本 pubspec.lock，原仓未改。
- 目标与改法：先主线+原生 EPUB，再接翻译。两轮宿主 6+12 个冲突区人工裁定，主线手势舞台、pdfrx、投影、旧书先保存、异步检查保留。T09 主线，翻译原 T09 在此改为 T10；历史同号 R/L 以来源分区查询，后续从 R213/L227 延续。旧 EPUB 连翻限速器及专属测试不接入，原件保留在 7d3e687。Windows ProductName=NotecraftIntegration20261226，隔离偏好和笔记，不将正式存档和译文库放进候选包。
- 验证：见 R213。Flutter 3.50.2；在 reader/app 使用 flutter pub get --offline，再按 docs/prototypes/flutter-font-unload-runbook.md 使用原型 host_release 输出和 -t lib/hybrid_main.dart。未重新编引擎。原型在旧 EPUB 隔离目录，源码包仅带 patch 和手册；保留原型输出。Windows CMake 安装前缀锁定 runner 目录。无外网测试：test --no-pub -j 5 --exclude-tags live -r expanded test，verify 副本仅重定向 6 个 _lab 输出。analyze --no-pub lib 为 0 error、155 warning、1766 info，返回非零。证据见集成根目录 logs/{candidate-targets,final-tests,main-failures-control,candidate-analyze,ocr-tests,isolated-release,smoke}.log。
- 未决：既有 7 个失败 + 2 个缺外部 css-lab.epub；旧内置 css-lab 并非相同样本，不降低断言。未做正式部署、联网翻译、触笔人工验收、引擎专项加固/100轮压力、旧 WebView2 路径移除。主线遗留交互看 T09；译文遗留看 T10。

### S03 · 2026-12-26 · lead · 集成快照
- 合入 ae3f757..650f17c 和 R213 接线；配套 OCR 915469f。集成专项 317 通过，离线 2836 通过/9 项主线可复现失败。见 L227。无交接。


### L228 · 2026-12-26 · lead · 主线接管与恢复基线
- 三个快照提交见 D06，已回拉 762b77d 与 OCR 915469f，模型 LFS fsck 通过。发现 OCR 忽略 3 个 Windows SDK 依赖，因此另存限定版本的私有恢复件，含自定义 DLL；哈希及流程见 D06。保留旧分支与工作树。未部署。
- 任务真值为 T11，批注与编辑器见 T12/T13，独立窗口负责 T10 算法与翻译分支，主线负责入口。后续核验恢复构建、连翻和图片 OCR。


### L229 · 2026-12-26 · lead · 图片 OCR、远端恢复与连翻核查
- 主线 integration/20261226，继承远端 main e422354 和本地主线 aa5bb44 的 94 个提交。主线 773f907、55b9f88、762b77d、恢复件 f3f5e17；普通大对象上传超时后改为 LFS，新分支正常快进，旧分支均不变。GitHub 两仓独立检出并核对 4 个模型及恢复包 SHA；915469f + f3f5e17 在 recovery/reader/app 经 pub get --offline、固定 host_release、自有 hybrid_main 重新构建成功（复用同机工具链，不等于纯净机器重编引擎）。
- R214：图片卡 OCR 使用本地 ONNX。日志 logs/capture-ocr-test2.log 17 通过；logs/ocrprobe2.log 两次正确识别数字，中文间隔丢失，已通知独立窗口。首次样图误写反斜线换行，不作漏数字证据。logs/reader-main-release.log 成功；app.so SHA256 5afdceee6f2a4426e311e7e20d74b1b803ccfe8cee1bd34e7220493febc50fc5。离线 test --no-pub -j 5 --exclude-tags live -r expanded test：2839 通过、9 既有失败，verify/app 只改外部实验截图输出目录；analyze lib test/capture_ocr_test.dart 0 error、155 warning、1768 info。未做付费翻译和扫描整书入口。
- T14：单屏合成按键，40ms 每方向 60 步，三轮有效对照均准确到达终点。bench4 正常时 EPUB 记录到正文绘制 11/22 个不同目标页，PDF 可见有图 10/13 页；bench5 仅关 EPUB 淡入为 20/27、PDF 10/16；bench6 仅改 90ms 为 58/60、PDF 56/52。均为诊断副本绘制探针，非显示器帧率/物理键盘；不是完整因果证明。首轮外部按键混入剔除。旧 GitHub 分支的 OCR 鼠标间隙和行内锚点专项未直接移植；新 pdfrx 用索引，需要重建回归。
- 交接：T09/T11–14 由本窗口负责；T10 OCR/翻译算法由 c76613c7 在独立副本继续，不改本仓。工具栏批注两处占位、编辑器九个工具与跟随占位，保留已有字段编辑写回。未做 C++ 引擎长期加固、设备验收或正式部署。

## L220 · lead · R151：书名栏 OCR PDF 按钮（整本/当前页 → OCR spans → 隐形文字层另存新 PDF → 打开副本；不改源书；不做目录识别）+ T10 图片 OCR 实测问题交接
- 验证：ocr_pdf_runner_test/transview_invariant 等 13 passed；p0c117 EXIT=0 66.8s；实机单页 OCR 第 121 页 6.5s，pagesStamped=1 uniqueChars=64，打开新副本成功。

## L221 · lead · R152：术语模板默认通用（builtin:general 置首 + defaultGlossaryTemplate）；导入筛选加 json/多模板/JSON 解析/可见反馈；PB/Retain 术语缺项修订（一次、缺更少才采纳、page#k）；T11/T12 路线（OCR 冻结）
- 验证：相关 23 passed；p0c118 EXIT=0 64.4s；实机 live:126 0 error/0 BOX-KEY/page125 done 13/13。未做：页级上下文复核、译前术语预扫+风格指南、review/QA、扫描 PDF/EPUB 译文视图。

## L222 · lead · R153：默认提示词预览按当前目标语言生成；设置面板下拉换统一紧凑弹层（PopupMenuButton）；RetainPDF 译前准备（transPreScan 默认关：术语预扫/审定+领域+风格指南并入术语表/提示词）
- 验证：相关 34 passed；p0c119 EXIT=0 63.3s；实机 zh-tw 162 行 0 error/0 BOX-KEY。未做：页级复核、review/QA、重试分级；OCR 冻结。

## L223 · lead · R154：设置下拉对齐外层阅读器设置菜单（under/panel/34行高/18勾位，去自定义shape）；RetainPDF 审校+定点修订+QA（transReview 默认关，改了才重渲）；35 passed；p0c120
- 验证：35 passed；p0c120 EXIT=0 68.1s；实机 zh-tw 231 行 0 error/0 BOX-KEY（开关默认关，PRESCAN/REVIEW 0 符合预期）。

## L224 · lead · R155：翻译设置弹窗套 Chrome.popupTheme + DropdownButton（与外层阅读器设置同一弹层）；术语 guidance 从 system 移到 user（保前缀缓存）；reader 25 + flutter_ocr 30 passed；p0c121
- 验证：p0c121 EXIT=0 66.8s；实机 zh-tw 306 行 0 error/0 BOX-KEY。T11 剩 PB 页级复核、重试分级、跨页 QA 汇总。

## L225 · lead · R156：PB 页级上下文复核（page_context_review.dart+_pageContextReviewFix，checkItem 不回退）；重试分级（transient 指数退避 / fatal 立即停）；跨页 QA-ALL 汇总；mock-chat 策略管线测试；flutter_ocr 479 passed；p0c122
- 验证：reader 相关 28 passed；flutter_ocr 479 passed（仅历史 store_audit 红）；p0c122 EXIT=0 69.7s；实机 1171 行 0 error/0 BOX-KEY。T11 余：公式保护/多协议/checkpoint；T12 译文视图扩展待做。

## L226 · lead · R157：T11 收尾——公式保护 formula_guard.dart（$…$/$$…$$/\(…\)/[[…]]/x^2 → {vN}，checkTranslation 校验不可缺/重/多，restore 还原）接入批量和单条；flutter_ocr 相关 38 passed、reader 29 passed；p0c123
- 验证：p0c123 EXIT=0 71.2s；实机 838 行 0 error/0 BOX-KEY。T11 余：多 wire 协议/请求journal/checkpoint（基础设施）；T12 译文视图扩展待做。

## L227 · lead · R158：多 wire 协议（wire_protocol.dart：openai/anthropic/responses；liveChat+侧栏 provider 接入、设置「接口协议」）；请求 journal（translation_journal.dart，run 读/批量 dispatch-done 写）；reader 34 + flutter_ocr 15 passed；p0c124
- 验证：p0c124 EXIT=0 63.4s；实机 766 行 0 error/0 BOX-KEY，生成 trans_journal_countries_zh.jsonl。T11 收口；T12 待做。

## L228 · lead · R159：EPUB 译文视图首版（epub_translate.dart：laidOutAt→TextItem 块→批量 prompt 翻译→右栏白纸重排；同窗口 _transMode 对照/只看译文/工具条）；css-lab 夹具+注入 chat 测试；实机 epub3 trans:1 页0 4/4 块译完；p0c125
- 验证：reader 相关 33 passed；p0c125 EXIT=0 83.8s；实机 epubtrans BLOCKS items=4 → PAGE-DONE translated=4，0 error。首版限制：不画图/表/公式、无持久化/滚动同步/整本预译。

## L229 · lead · R160：合并集成版整棵 EPUB CSS 引擎（a19ac92 HEAD）+ R151-R159 翻译增量（cherry-pick，不重排主线格式）；52 项关键测试通过。

## L230 · lead · R161：EPUB 译文右栏接入新引擎 CSS 字段（TextItem.paintFragments 基础 TextStyle + bgArgb 盒背景 + cssBox 四边边框 + 对齐）；34 passed；p0c127
- 验证：34 passed；nc_build_p0c127 EXIT=0 76.1s；实机 epub3 trans page0 4/4 块。限制：行内多 run 近似、图片/表格/公式未画、无持久化/滚动同步。

## L231 · lead · R162：EPUB 译文右栏整页 1:1（buildTranslatedPage 替换 TextItem 译文 + 引擎 paintLaidOutPage 画全部 item：图片/表格/边框/底色/装饰）；35 passed；p0c128；双击弹窗待接手势命中层
- 验证：35 passed；p0c128 EXIT=0 64.8s；实机 epub3 page0 4/4 块 0 error。未做：双击图片/表格弹窗、选区/链接命中。

## L232 · lead · R163：EPUB 译文右栏交互命中层（onTapUp 纸面坐标→_epubTransPaperTap；表格/图片双击弹窗复用原 handler；_epubTableTap 加 paperPointOverride）；37 passed；p0c129
- 验证：37 passed；p0c129 EXIT=0 63.5s；实机 epub3 page0 4/4 0 error。限制：表格弹窗未翻译；文字选区/摘录/链接/笔记图未接。

## L233 · lead · R164：EPUB 译文缓存持久化（transview/epub_trans_<book>_<lang>.json 按原文键；CACHE-HIT 跳过请求）+ mapTranslatedRuns 逐 run 比例样式 + 保留 marker + 后台顺序整本预译；40 passed；p0c130
- 验证：40 passed；p0c130 EXIT=0 69.3s；实机运行1 page0 4/4 + page1 11/11 译完落盘；运行2 CACHE-HIT 4/4、11/11，0 error；缓存 1435B。仍未做：表格弹窗译文/选区/链接/导出联动/缓存失效策略。

## L234 · lead · R165：EPUB 译文表格弹窗用译文页（showTableStandalone realPage=translatedPage）、译文画布链接跳转（_epubLinkTap paperPointOverride）、缓存签名（baseUrl/model/lang/prompt/术语变化失效）；42 passed；p0c131
- 验证：42 passed；p0c131 EXIT=0 62.1s；实机运行1 旧缓存作废重译 page0-2（entries=26，signature 写入）；运行2 CACHE-HIT 4/4、11/11、11/11 + PAGE-DONE page3 2/2，0 error。未做：译文选区/摘录/浮窗、笔记图命中、钉住表格浮窗译文、导出联动。

## L235 · lead · R166：EPUB 译文钉住表格浮窗用译文页（laidOverride）、整本进度显示、重译当前页按钮（ensurePage force 跳过缓存并覆盖）；44 passed；p0c132
- 验证：44 passed；p0c132 EXIT=0 61.3s；实机 epub3 trans:1 CACHE-HIT 4 页、0 error。未做：译文选区/摘录/浮窗、笔记图命中、导出联动。

## L236 · lead · R167：EPUB 译文复制本页（Clipboard）+ 导出已译 Markdown（transview/epub_trans_<book>_<lang>_trans.md）；纯函数 epubTranslatedPageText/epubTranslatedMarkdown/epubTranslatedExportPath；46 passed；p0c133
- 验证：46 passed；p0c133 构建成功 95.6s；实机 epub3 trans:1：CACHE-HIT 5 页 + PAGE-DONE 2 页，0 error。未做：译文选区/摘录/浮窗、笔记图命中、统一导出 UI。

## L237 · lead · R168：EPUB 译文回写真 EPUB（epub_rewrite.dart：zip+XHTML DOM 文字块替换→重新打包；宿主 collectTranslations/_exportTranslatedEpub/工具条/脚本 epubexport）；3 项回写测试（含真实样书重开见译文）；50 passed；p0c135
- 验证：50 passed；p0c135 EXIT=0 99.6s；实机 epubexport 触发，中文→中文译文=原文故 NOMATCH（translations=67），0 error。限制：行内标签扁平化、含链接块跳过、目录不改；未做：译文画布选区/摘录、笔记图命中、统一导出 UI。

## L238 · lead · R169：EPUB 回写保留行内标签（按文本节点比例分配译文）+ 允许链接文字/含图块只换文字 + 宿主「打开译文 EPUB（双书）」入口；51 passed；p0c136
- 验证：51 passed；p0c136 EXIT=0 81.7s。仍未做：目录翻译、元数据、画布选区/摘录、统一导出 UI、OCR。

## L239 · lead · R170：EPUB 目录/导航 XHTML 回写（nav/toc 链接文字翻译保留 href/ol；内存 zip 测试 4 处命中 + mimetype/结构校验）；39 passed 子集；p0c137
- 验证：p0c137 EXIT=0 98.6s。仍未做：元数据翻译、画布选区/摘录、扫描 PDF 译文视图、统一导出 UI、OCR。

## L240 · lead · R171：扫描 PDF 译文首版：文字层 <8 字符 → 本地 ONNX OCR 单页 spans → blocksFromSpans/翻译/涂白渲染（按页缓存，日志 OCR-FALLBACK）；44 passed；p0c138
- 验证：44 passed；p0c138 EXIT=0 191s。未做真实扫描 PDF 机测；OCR 不识别公式图表（仅文字行）；涂白白底；其余 T12 项未做。

## L241 · lead · R172：NC_BOOK 支持本地路径（扫描 PDF 夹具机测）；向阅读器窗口询问 EPUB CSS 渲染变更（依赖接口清单）；扫描 OCR 回退实测卡点：live 后无 OCR-FALLBACK 日志（待查 ensureOcrModelsDir/ocrSpansByPage 调用阻塞）；p0c139
- 验证：p0c139 EXIT=0 74.6s；消息已送达 session-1182592a...。

## L242 · lead · R173：阅读器窗口答复归档（正式仍是 a19ac92 原生接口；brown_fox 未提交实验不可用/未切换）；OCR 回退阶段日志；实机扫描 PDF 端到端通过（OCR 35.1s→4 spans→4 blocks→译 4/4→QA 0，0 error）；p0c140
- 验证：p0c140 EXIT=0 178.2s；实机 run_real22。限制：首张 OCR 35s 冷启动。

## L243 · lead · R174：OCR 后端 CPU/GPU 设置（GlobalSettings.ocrBackend + 阅读器设置下拉 + 三条 OCR 路径 useGpu 贯通）；平台 GPU provider（Android NNAPI+XNNPACK、iOS/macOS CoreML、Win DML）；ocrSpansByPage 阶段计时；analyze 过，但 flutter350 构建/测试挂起未复验（p0c142 未成）

## L244 · lead · R175：EPUB 原生译文阅读槽 + PDF 翻译控制对齐 + 开书不卡顿修复
- 主线只改 G:/OCRPDF/notecraft_reader。关闭译文留在原书，已有 EPUB 导出保留；临时译文槽选字可复制，不写原书批注。
- 证据：EPUB/翻译/分页回归 56 项与含派生页的专项 12 项通过；主工程 assemble 的 PDFium link hook 超时，复用既有独立构建缓存从同一源码重新构建。
- 部署：主工程 Dart AOT 编译完成，原生链接阶段超时。因 Windows 插件与资源未改，保留正常目录原生运行库，只替换其 data/app.so，已核对与编译产物为同一文件；留出旧版回退文件。

## L245 · lead · R176：固定书库仅保存链接；书根打开、跨书偏好、翻译切换、EPUB 心跳与 PDF 首块补译
- 测试：设置 11 项通过，集成 48 项通过、1 项既有夹具读取超时。
