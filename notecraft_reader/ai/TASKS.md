# AI 交接任务板

> **给 GPT 的提示**：`hybrid_main.dart` 的 `_onKey` 在 da88674 多加了一个 `case keyC`（Ctrl+C 复制选区，
> 台账 R44）。你重构时**保留这个行为**，不要覆盖掉；它的判据是 `_sel` 非空才复制、否则让位。


> **T05 相关裁定已写好：见 `ai/DECISIONS.md`（D01 位置属书 / D02 保存时机 / D03 先推方案 / D04 macOS 环境）。**
> 开工前先读那四条，不要重复问用户。


> 规矩见 `ai/PROTOCOL.md`。**认领 = 把状态改 `in_progress` 并填负责人**；做完改 `done` 并附 commit。

---

### T01 · EPUB 页内位置精度收尾（重开必须落在同一行）
- **状态**：open
- **提出**：deepseek-harness @ 686cbab
- **负责人**：unassigned
- **输入**（先读）：
  - `docs/READER-BUG-LEDGER.md` 的 R36 / R40 / R41 / R42
  - `docs/REVIEW-epub-bottom-up.md` 第三节（为什么"页"是派生值）
  - `app/lib/reader/epub/epub_viewport.dart`（唯一换算）
- **要做的事**：
  1. 真机：EPUB 滚到页面中间 → 直接关软件 → 重开，记录是否落在同一行；
  2. 若失准，读 `state-load` / `ANCHOR-FIRST-FRAME` / `JUMP` 三行日志，定位是"存错"还是"落错"；
  3. 修完在 `epubAnchorY` 链路上补一条单测（存 → 读 → 换算）。
- **验收标准**：连续 5 次"滚到中间→关→开"，视口第一行文字完全一致；`flutter test` 全绿。
- **依赖**：无
- **备注**：`epubAnchorY` 已进存档（20d4c6f），但实测可能被落位过渡值污染 —— R40/R43 的闸门已挡，仍需实测确认。

---

### T02 · 双书右格选书菜单（最后再加回来）
- **状态**：done（2026-12-21）
- **完成说明**：按用户 2026-12-21 澄清，点击双书按钮后**在按钮旁边**弹出非模态选书浮层 `_dualBookPickerOverlay`（`_dualPickerOpen`/`_dualBtnKey`），不再用 `showMenu`/PopupMenu 的模态遮罩，左工具栏与左格始终可点；浮层颜色全部取当前 `Chrome`（切主题自动变色），书多时限高 340 并带 `Scrollbar` 可滚动；选行走 `_bookListRow` → `_loadBookIntoPane(1, b)`；退出双书或点外部收起。文件夹（打开文件）按钮复用同一视觉外壳，但保留自己的原列表内容（全部书 + 外部导入、单书/双书都可弹）；两个列表各自独立，只统一风格（2026-12-22 纠正）。回归见 `app/test/dual_book_third_batch_test.dart`。
- **提出**：用户 @ 2026-11-12（"弹出的双书菜单呢？你嫌它麻烦的话你最后再加回来"）
- **负责人**：unassigned
- **输入**：
  - `app/lib/hybrid_main.dart` `_pickSecondBook()`（当前是自动取第一本别的书：`PICK-SECOND auto=…`）
  - `docs/HANDOFF-dual-book-postmortem.md`
- **要做的事**：
  1. 用**非模态**方式实现选书（不要 `showMenu` 的 PopupMenu，它的 barrier 会盖住整个左工具栏 —— 这是一连串"双书按钮点不动"的根因）；
  2. 候选：`OverlayPortal` + 自己控制点击外部关闭，或侧边抽屉；
  3. 选完走 `_loadBookIntoPane(1, book)`。
- **验收标准**：弹出菜单时，左工具栏的双书按钮仍可点击；选书后右格换成对应书；右键菜单不遮挡。
- **依赖**：无
- **备注**：这个必须最后做，不要和位置修复混在一个 PR。

---

### T03 · 阅读状态只留一个 owner（重构第 2 步）
- **状态**：open
- **提出**：deepseek-harness @ 754d84b（见 `docs/REVIEW-epub-bottom-up.md` S1/S4）
- **负责人**：unassigned
- **输入**：`app/lib/reader/reading_state.dart`（R33 已写，**未接线**）、`docs/DESIGN-reading-state-v2.md`
- **要做的事**：
  1. 把 `_pdfPages/_epubPages/_paneZoomMul/_scaleFollowsFit/_pdfDocAnchor/_epubAnchorY` 六个平行数组收成"每书一条 `ReadingState`"；
  2. 只保留一个写入入口、一条保存、一条还原；
  3. 每步保持零行为变化（先用现有测试当护栏）。
- **验收标准**：`flutter test` 全绿；`git grep -c "_epubPages\["` 的写点数量显著下降；真机开书/翻页/双书/缩放四项行为不变。
- **依赖**：blocked_by T01（位置精度不收尾就重构，会分不清是谁的锅）
- **备注**：这是根治"漏筛子"的路，但**不要**和修 bug 混在一起做。

---

### T04 · 全文检索 + 词典 + 翻译（P1，见 Roadmap）
- **状态**：open
- **提出**：deepseek-harness @ 754d84b（`docs/ROADMAP-vs-readest.md` P1）
- **负责人**：unassigned
- **输入**：`docs/ROADMAP-vs-readest.md` P1 表格；`_NoteSearchDialog`（现有笔记搜索，可复用面板）；`SelectionAction.translate`（当前是 `_snack('翻译还没接')`）。
- **要做的事**：
  1. 书内全文检索（EPUB 用自研引擎的文本块；PDF 用 pdfrx `PdfTextSearcher`）；
  2. 选中即查词典（先接本地 mdict/StarDict）；
  3. 翻译面板（先接一个可用服务，国内网络优先有道/百度）。
- **验收标准**：EPUB/PDF 各能搜到并跳转到命中；选中词能出释义；翻译有结果面板。
- **依赖**：blocked_by T03（跳转要用位置真值）
- **备注**：见 Roadmap 的合规边界（Readest 是 AGPL，学设计不抄代码）。

### T05 · 【给 GPT】EPUB 页面组织重构方案 + 未完成 bug 修复
- **状态**：open
- **提出**：用户 @ 2026-11-13（"重构 epub 页面组织，未完成 bug 让 GPT 审核解决"）
- **负责人**：gpt
- **输入**（必读）：`ai/INBOX-GPT.md`（接手说明全在这）、`docs/READER-BUG-LEDGER.md`（43 条）、
  `docs/REVIEW-epub-bottom-up.md`、`app/lib/reader/reading_state.dart`、`app/lib/reader/epub/epub_viewport.dart`
- **要做的事**：
  1. 先读、再复述：把"页的归属 + 上报仲裁 + 位置存储 + 几何投影"写成方案，等用户确认；
  2. 按方案增量落地（每步独立可验证），先修 §3.2 的四条未完成 bug；
  3. 补单测（位置换算、上报闸门、存档往返）；
  4. 给一份整体代码质量改进清单（结构性，不是 lint）。
- **验收标准**：真机 —— 滚到页中→关→开，视口第一行一致；反复切书 5 次不回第一页；
  进退双书（PDF/EPUB/混合）比例与左上角锚点不变；`flutter test` 全绿。
- **依赖**：无（T01/T03 可与本卡合并处理）
- **备注**：**不要**重走 `ai/INBOX-GPT.md` §3.3 里列出的失败方案。

### T06 · 并行模块：查词 / 翻译 / 代码高亮（不碰 GPT 战场）
- **状态**：in_progress
- **提出**：deepseek-harness @ 2026-11-13
- **负责人**：deepseek-harness
- **write scopes**：`app/lib/reader/dict/**`、`app/lib/reader/translate/**`、
  `app/lib/reader/codehl/**`、`app/test/*_dict_*.dart`、`app/test/*_translate_*.dart`、
  `app/test/*_codehl_*.dart`、`docs/**`、`ai/**`
- **exclusive（本轮禁止别人改，我也不碰）**：`app/lib/hybrid_main.dart`、
  `app/lib/reader/paged/**`、`app/lib/reader/epub/**`
  —— 这些归 T05（GPT 的 EPUB 页面组织重构）。
- **输入**：`docs/ROADMAP-vs-readest.md` 的 P1（词典/翻译/代码高亮）、
  `AGENTS.md` §4（组件复用）、`ai/INBOX-GPT.md` §3.3（不要重走失败方案）
- **要做的事**：
  1. 查词/翻译统一抽象 `LookupProvider`（query → 结果模型），不写 mdict 解析器；
  2. 实现免费源：`dictionaryapi.dev`（英文词，无 key）、`MyMemory`（翻译，免费额度）、
     可选离线兜底 `ECDICT`（开源词库，直接读，不自己解析 mdict）；
  3. 代码高亮：纯函数 `highlight(code, lang) → spans`，不依赖渲染链；
  4. 全部带单测（网络层用假实现，不打外网）。
- **验收标准**：`flutter test` 全绿；模块可被宿主一行接入；失败/超时有降级且不抛到 UI。
- **依赖**：无（宿主的按钮接入等 T05 合并后再做）
- **备注**：用户明确要"免费、可爬"的方案，不要引入需要 API key 付费的服务；
  爬取类接口必须写清"可能失效"的降级路径。

### T07 · 【给 GPT】整体代码质量审查报告（只读，不改代码）
- **状态**：open
- **提出**：用户 @ 2026-11-13（"你不用让它顺手审核一下我们整体的代码质量吗？"）
- **负责人**：gpt
- **write scopes**：`docs/**`（只新增审查报告文件）、`ai/**`（只追加 LEDGER）
  **exclusive**：无（本卡只读代码，不改代码）
- **输入**：`AGENTS.md`、`docs/READER-BUG-LEDGER.md`（43 条）、`docs/REVIEW-epub-bottom-up.md`
  （已有一版 EPUB 层审查，不要重复它的结论，要补充**它没覆盖的部分**）
- **要做的事**：
  1. 通读 `app/lib`（重点 `hybrid_main.dart` 23208 行、`reader/paged/**`、`reader/**` 其它模块、
     `packages/notecraft_core`），输出 `docs/REVIEW-code-quality-<YYYYMMDD>.md`；
  2. 结构，按此顺序：
     - **概览**：代码规模、你判断的 Top5 风险
     - **结构性问题**：每条必须给 `文件:行`、现象、为什么危险、**可增量的改法**、风险等级
       （必须修 / 建议修 / 可不动）
     - **死代码与遗留开关清单**：今天为压 bug 加的标志（`_programmatic`、`_dualLayoutChanging`、
       `_paneResetSuppressed`、`_keepPage`…）哪些该删、删了会影响什么
     - **测试缺口**：关键路径没测试的（位置换算、上报闸门、存档往返、双书组合）
     - **不建议动的地方**：明确写出"这里看着乱但别碰，因为…"，防止后续过度重构
  3. 每条结论都要能被人**验证**（指到代码位置或测试名），禁止"建议优化代码结构"这类空话。
- **验收标准**：报告里至少 10 条带 `文件:行` 的具体问题；至少 3 条"不要动"的边界；
  用户能照着报告直接排优先级。
- **依赖**：无（可与 T05 并行；T05 是改代码，本卡是审代码）
- **备注**：你在 macOS 上，**只做静态审查**，不要下"行为正确/已修复"的结论；
  涉及运行时行为的，写"待 Windows 验证"。

---

### T08 · Windows 真机验收脚本（等 GPT 的 PR 到就立刻跑）
- **状态**：open
- **提出**：deepseek-harness @ `9ec391b`
- **负责人**：deepseek-harness（本窗口，**用户 2026-11-14 说：到时候不用提醒，自己就该做**）
- **输入**：`ai/TO-GPT-20261114.md` §5 的验收清单；`docs/GIT-STANDARD.md` §7
- **要做的事**：
  1. 写一个可重复执行的脚本（PowerShell + bash 混合即可），覆盖 §5 的 7 项：
     双书开关窗、副格页内 Y、慢速选书反序、X/Alt+F4 关窗、单页档放大滚到下半页、
     混合双书换档、坏存档/断网；
  2. 每项自动做：启动 exe → 用 SendInput 操作 → 抓 `logs/notecraft.log` 的关键行
     （`PANE-SAVE`/`PANE-STATE`/`PDF-DOC-RESTORE`/`jumpPaperY`）→ 与期望值比对 → 输出 PASS/FAIL；
  3. 结果表追加进 `ai/LEDGER.md`（每条写：命令、日志行、判定）。
- **验收标准**：脚本一条命令跑完 7 项；每项有日志证据行；FAIL 时能指出是哪一层的判据。
- **依赖**：GPT 的批次 A–E 里至少一个 PR 合并
- **备注**：脚本放 `tools/acceptance/`，不要进 `app/`（避免被 Flutter 当源码扫描）。

---

### T09 · 合并后窗口：EPUB/PDF 视口与输入手势续作（R98–R103 已交接）
- **状态**：open
- **提出**：lead @ 2026-12-26（合并交接；工作树验证基线 2026-12-23 13:51:18）
- **负责人**：unassigned（合并后的 EPUB/PDF 窗口）
- **write scopes**：`app/lib/hybrid_main.dart`、`app/lib/reader/paged/**`、`app/lib/reader/table_standalone.dart`、`app/test/**`、`docs/**`、`ai/**`
- **输入（先读）**：`ai/HANDOFF-20261226-epub-merge.md`、`ai/STATE-20261226.md`、`docs/READER-BUG-LEDGER.md` R98–R104、`docs/AUDIT-epub-vs-pdfrx-20261223.md`、`docs/EPUB-PARITY-PENDING-20261221.md`
- **要做的事**：
  1. 接收合并本工作树的 R98–R103 交付（注意：工作树大量未提交，index 仅含 hybrid_main/paged_stage 旧暂存；必带未跟踪新测试与依赖文件，不可只 cherry-pick 零散 hunk，不可 clean/reset）；
  2. 合并后重跑 `flutter analyze --no-pub lib`、专项测试、全量测试与 Release 构建，核对基线 2391 通过 / 7 既有失败（外网 `live_google_probe` 可能额外抖动）；
  3. 按审计 D1–D12 续做看齐：D1 拖动中宿主同步、D2/D11 命中容差（选区几何受保护，先问用户）、D3 三击选段（产品裁定）、D4 单屏滚轮到边翻页（产品裁定）、D5/D6 PDF 侧自动滚与跨页手柄、D10 EPUB 搜索；
  4. 做真机触摸/手写笔/触控板验收并记录日志证据；
  5. 每次行为改动补 Rxx + 测试 + 验证，并在 `ai/LEDGER.md` 追加交接条目。
- **验收标准**：合并后全量不回退（既有 7 失败以外为零）；专项与手机构建通过；D1–D12 每项关闭或明确用户裁定；真机手势验收记录入台账。
- **依赖**：EPUB 窗口完成合并；产品裁定项 D2/D3/D4 需用户决定。
- **备注**：R98–R103 已由独立验收员 PASS（R100 fail→R101 修复复核 PASS）。合并不是本窗口继续改代码的许可，先合并再续作，避免冲突。

---

## translation · ae3f757..650f17c (原编号以此来源为准)

---

### T10 · 译文视图遗留项（R146 之后）
- **状态**：open
- **提出**：lead @ d2d973e（R146）
- **负责人**：待认领
- **未完成 / 下一步**：
  1. **PDF 摘录坐标不随重排重算**：`PagedMark.segments[].rects` 对 PDF 是落盘时的静态纸张矩形（`_marksOf` 对 PDF 原样返回，只有 EPUB 走 `projectMark`）。同 extractVersion/字体/字号/代码下重开排版一致不会移位；但换嵌字字体/字号（`_rerenderTranslatedWithCurrentFont`）、`extractVersion` 升级重抽取、手动编辑本页导致换行/行高变化后，旧摘录框不会跟随文字。改法：用 `segment.from/to` 的 `charOffset`（PDF 的 `itemIndex=0`）在当前页 `PdfPageText.charRects` 上重算 rects（同 EPUB `projectMark` 思路）；译文文本变化时锚点失效要提示/降级。验收：摘录→关闭→重开→换字体→核对范围与位置（离屏/实机）。
  2. **译文书笔记/框选键不一致**：日志每次进入译文视图出现 `BOX-KEY-MISMATCH asked=local:译文_Countries and Concepts.pdf dataKey=countries`。译文虚拟书 `notesBookKeyOf(book)` = `local:译文_<书名>.pdf`，而当前 `_dataKey=countries`，`_captureBoxesFor` 直接返回空 → 译文页框选截图类笔记不显示/不命中。需按译文虚拟书根键（`local:译文_<书名>.pdf` / 对应笔记树）查询，不要放宽隔离导致原书 notes 串到译文页。
  3. **历史 store 残留（store_audit_test 当前唯一红项）**：`englishLeft=31`、`identicalEnglish=2`（样本：p272/p275/p281/p296/p307/p313/p322 等，之前会话留下半翻/未翻页）。`_loadBlocks`/`_storedPageComplete` 已把这些页判坏并在访问时重译（翻到即自愈）；可实机依次访问这些页让任务重译，或做离线清理工具。
  4. **手动编辑块会清 styleInfo**：`_transBlockWithManualText` 用纯文本重排（保留主色/字体/行框/streamOrder，但丢该块 `<sN>` 的局部粗体/颜色）；若需保留富文本标签，需在编辑弹窗保存时按 `styleRuns` 重建 styleInfo。
  5. **closeGaps 默认关的副作用**：译文比原文短的页会保留原页空白（对齐优先，第126页 Geography 已回原位）；如后续想要紧凑排版，需与用户确认是否开 opt-in，不能恢复全局默认上拉。
- **验证基线**：flutter_ocr `test/ocr` 469 passed / 11 skipped，仅 store_audit 红（hard 全 0，srcControl/srcGarbled/noLineGeometry=0）；reader `flutter test test` 2337 passed / 9 failed（既有无关失败：invert_bw_wiring、img_viewer×3、epub_image_block、epub_table_bg_probe、capture_grip_claim、paged_ink_clipper_cut、pdf_dim_wiring）。

- **进展（R147）**：第 1 项 PDF 摘录坐标投影已完成（lib/reader/paged/pdf_mark_projection.dart + _marksOf/_pdfCommitSegmentRange/_selectPagedMark + test/pdf_mark_projection_test.dart 3 项）。剩余 2~5 项。

- **进展（R148）**：第 2 项译文虚拟书 BOX-KEY 已修（_notesReadyKeys + _isKnownBookKey；实机 BOX-KEY-MISMATCH 归零）。剩余 3~5 项。

- **进展（R149）**：①手动编辑长数字越框修复（renderFontWidthPt 对齐成品 Helvetica 拉丁宽度）；②多语言目标链路修复（zh-tw 独立、prompt 语言名、非中文卫生判据放宽、切语言重置+⋯菜单「翻译目标语言…」）；③编辑弹窗「还原默认翻译」（TranslateBlock 默认译文/样式备份，老手改块按目标语言重译本页）。剩余 3、5 项。

- **进展（R150）**：术语表模板库（按书绑定/增改删/导入/旧表迁移）已完成；翻译相关弹窗风格统一；整本译文 PDF 导出文档源（buildTranslatedPdfBytesForExport）已提供（等统一导出入口）；RetainPDF 三高级模式（context/glossary/memory）+ PB/Retain 提示词规则补全。未做：术语缺项修订/页级复核、译前术语预扫+风格指南、review/QA、统一导出入口本身、非翻译设置窗。


### T11 · 阅读器主线总表（2026-12-26 起，接手先读）
- 负责人：lead。新基线：私有 notecraft-reader 的 integration/20261226；仓名下直接是 app/。旧 main 不代表集成版。配套 OCR 见 DECISIONS D06。T09 是操作看齐，T10 是译文，历史 R/L 同号按来源标题查。
- 协作：旧主窗口 0502c08a 只答疑；c76613c7 仅在自己的 OCR 和翻译副本工作，不写本仓、不直接发布。交付两个 commit、改动范围、复现和验收；lead 审查后从上次配对版本合增量，不整份覆盖宿主。每次只认领一项；追加 L/R 记录进度、失败项和下一个动作。
- [x] P00 版本恢复：f3f5e17 + OCR 915469f 已从 GitHub 独立检出并用既有定制引擎构建（未重编引擎）。两私有仓新增分支，独立检出、验模型/运行库和构建；禁止改写旧分支。
- [ ] P01 回归：区分 7 个原有失败、2 个缺外部 css-lab 样本和新增失败。真实硬件行为单列。
- [ ] P02 交互：持续翻页已复现内容绘制跟不上（T14），未改交互；再做 T09 D1、D5、D6。D7 现有单屏 Shift 分支须验收。对照老分支 127fe043 OCR 鼠标间隙、54cf035c 行内锚点，用新 pdfrx 的实际行为裁定，不覆盖新版。D2/D11、三击、滚轮边界待裁定。
- [ ] P03 字体补丁：专用按引擎清理、恢复通用低内存语义、消除永久登记、100 轮 VF/双书压力；不以字体上限或回退代替卸载。
- [ ] P04 笔记完整性：跨页手柄、重排、图片锚点、撤销、重开，验证不跨书串写。先看 T12/T13。
- [ ] P05 性能：Fogg、指南、PDF、译文视图分别记首内容帧、私有工作集峰值与稳态、换书终值；区分字节/路径模式。
- [x] P06 图片 OCR：R214 基础入口已验，中文与数字间空格、整页小字专项交独立 OCR 窗口。框选和图片卡、本机按需识别、文字可选可复制、空结果/失败可恢复；不留框，不写笔记，不自动发网。
- [ ] P07 扫描 PDF：独立窗口做识别、混排与不可见层质量；阅读器做接入。核查原文、几何、阅读序、搜索复制、空页与混合页；写层另存，禁止盲覆盖。
- [ ] P08 翻译收尾（独立窗口）：T10 + PORTING-PLAN；按实际实现核 PaperBridge 分批与失败段修补、RetainPDF/清泉术语预扫/风格/复核 QA、zmt 续段和缓存、PaperDuet 原译对齐。历史数据、人工编辑、closeGaps 默认关、统一导出衔接单列。
- [ ] P09 扫描 PDF 翻译（独立窗口）：OCR 框直接供翻译单元，不从合成字体猜字号。覆盖已 OCR、纯图、仅页眉有文字的混合页，检查实时入口而非仅离线管线。
- [ ] P10 搜索：已有 _openSearchDialog/BookSource，核对 EPUB 全文、激活格、跨页定位与重排，不从零重写。
- [ ] P11 EPUB 整书翻译：独立窗口提供通用翻译管线；主线负责 XHTML 语义块、稳定单元 ID、原译独立 UTF-16 与排版、脚注/链接/样式、双向定位及导出；不得替换原文。
- [ ] P12 统一导出与迁移：原文/译文/笔记独立导出，恢复后逐书验证。
- [ ] P13 CSS 与旧 WebView2：常规首字跨 run/字素边界、GIF 范围、盒片段和分页安全；默认原生不等于已移除插件。
- [ ] P14 后置：Ruby、RTL、日文竖排、浮动/多行下沉与多栏。P15 跨平台另验，不外推 Windows 定制引擎结论。

### T12 · 页外批注和选区菜单闭环（主线，待做）
- 阅读 docs/DESIGN-annotation-box.md、_setAnnotationText 和两个 SelectionAction.annotate。已有页外编辑回写，但菜单仍占位。验证新建/已有文字标记与图片笔记、跨页定位、连接线、焦点、撤销、重排、重开，不损坏图片技术行。

### T13 · 笔记编辑器（主线，待做）
- 以 _openNoteEditor 和用户最新裁定为准：标题、修整摘录、第一条批注已有写回；九个工具与跟随显示仍是占位。逐项验证双击/F2、焦点、提交/取消、撤销、重开；工具没有真实动作不报完成。


### T14 · 持续翻页时正文更新落后（主线，已复现，未改翻页）
- 基线为 762b77d 的单屏模式，诊断副本从 _onKey 喂一次 KeyDown + 59 个 KeyRepeat，右/左各 60 次，分别测 Fogg 和 Countries。核对日志每书恰好 120 个 turn、4 个合成 KeyDown，混入外部输入的轮次作废。不能把 _turn 返回或页码改变当成看到了新内容。
- 记录按键时间、宿主页码、EPUB VectorPainter.draw 与 PDF 可见页有图/无图和 visibleRenderState.ready。40ms 间隔基准，分别只关 EPUB 淡入、只改间隔到 90ms 做对照。原始日志在集成目录 logs/bench4.log–bench6.log、stage/bench4–6，摘要见 L229。
- 下一步：分开测 EPUB 首次可绘制与淡入、PDF 预览/最终图延迟；以同一段连续按键的内容间隔和停键后终页可读时间验收。实机长按复核，保留单次响应、方向反转、双书与原有步长，禁止靠改页码或合并跳页冒充提升。

---

### T10 · 图片 OCR 实测问题（集成主线反馈，lead 跟进）
- **状态**：open
- **提出**：EPUB 集成窗口 @ 2026-12-26
- **背景**：主线框选浮卡 OCR 已接入：内存解码、白底、长边 1000、`DefaultScanOcr(useArena:false, useGpu:false, useLayout:false)`；不会改 G 盘代码。
- **样例**：`H:\DSH workspace\nc-integration-20261226\stage\ocrprobe2\ocr-sample.png`（840×180，两行合成图「本地文字识别 2026」+「Notecraft Reader 12345」）；可复制到 `G:/OCRPDF/.tmp` 自行验证。
- **实测问题**：宿主真 Release 两次输出「本地文字识别2026」+「Notecraft Reader 12345」——**中文-数字间空格丢失**（英文-数字间空格保留）；两次约 **2.30s**（含初始化+UI 轮询），白图约 **2.12s**。
- **优先方向**：字距（OnnxOcr rec 输出 / word_cells / 合并规则对 CJK↔数字的空格）、截屏小字、会话冷启与内存；**不要硬补所有中英数字间空格**。
- **边界**：图片 OCR 钩子/算法侧由 lead 在 G:/OCRPDF 修并回增量；集成版图片 OCR 入口/交互由集成窗口负责；不写 H 盘主线、不推送；源书与扫描件不能自动覆盖。

- **进展（R151）**：阅读器书名栏翻译旁已加 OCR PDF 按钮（整本/当前页→隐形文字层另存并打开副本，不改源书；不做目录识别），实机单页 OCR 通过（p0c117）。图片 OCR 实测问题见 T10。

---

### T11 · 翻译策略收口（对照 RetainPDF / PaperBridge，未抄完）
- **状态**：open（R152 已补「术语缺项修订」；其余待做）
- **已完成（R152）**：PB/Retain 术语双路径的缺术语修订：批量翻译首轮其余块完整且译文缺术语（源命中、译文既无指定译法也未保留原术语）时，仅对缺项条目发一次修订请求（带缺失术语清单），修订后缺得更少才采纳；按 page#k 记录只修一次；日志 `GLOSSARY-REV page=… before=… after=…`；纯函数 `glossaryMissingTerms` 单测覆盖。
- **仍待抄**：
  1. PaperBridge 页级上下文复核（纠错 JSON，不回退则保留首轮）；
  2. RetainPDF 译前准备：全书术语预扫 + 领域/风格指南（`flutter_ocr/lib/ocr/translate/document_guide.dart` / `term_extraction.dart` 有基础件，live 任务未启用；须做设置开关默认关，避免每次多花 token/时间）；
  3. RetainPDF review 定点修订 + QA 阶段（`document_translator.dart` 有编排，live 任务未启用；同上默认关）；
  4. 术语 guidance 作为 user 消息 JSON（保 provider 前缀缓存）、公式/术语缺项校验、重试分类（408/429/5xx 退避 vs 400/401/402/403 立即停）——当前 live 只有 120s 超时+简单重试。
- **约束**：OCR 两个入口（框选浮卡 OCR、书名栏 OCR PDF）按用户 2026-12-26 指示先冻结，暂不修；图片 OCR 的 T10 字距/冷启问题留待用户安排。

---

### T12 · 译文视图扩展路线（用户 2026-12-26 确认）
- **状态**：open（待原生 PDF 翻译收尾后启动）
- **1. 扫描/OCR 后 PDF 的译文视图**：扫描页无文字层 → 需先 OCR（`DefaultScanOcr`/`ocrSpansByPage`）成块→翻译→译文页排版；注意不覆盖源书/扫描件、扫描页涂白用局部背景补丁（`scanPages` 已存在于 exportTranslatedPagePdf/translate_pipeline）；`_startLiveTranslate` 目前只取文字层块（`LiveTranslationJob._loadBlocks` 回退 `spansFromTextLayer`），扫描页会得到空块，需要接 OCR 回退并控制耗时/内存（useArena:false、按页懒建）。
- **2. EPUB 的译文视图**：当前译文视图只对 PDF（`_book.isPdf`）；EPUB 走 `EpubBookSource` 分页排版，需要按 EPUB 页/块模型喂翻译（`BlockKind`/`TranslateBlock` 几何用 EPUB 排版结果），右窗格译文显示需复用 EPUB 分页渲染而不是 PDF 虚拟书；或先做纯文本译文视图。集成窗口在 H:/DSH workspace 的 EPUB 框架可提供接缝，保持边界不写 H 盘主线。
- **3. 统一导出入口**：阅读器仍无导出 UI（`docs/EXPORT.md` 只有契约）；`buildTranslatedPdfBytesForExport()` / `exportTranslatedPdfIsolated` 已提供整本译文 PDF 字节，统一导出落地后直接接。
- **4. 非翻译设置窗口风格统一**：R152 只统一了翻译设置面板与译文相关弹窗；主题/墨迹/截图等其它设置窗未动。

- **进展（R152）**：术语模板默认通用已修；导入加 json 筛选/JSON 多模板解析/可见反馈；已补 PB/Retain 术语缺项一次修订；OCR 冻结、剩余策略与扫描PDF/EPUB译文视图写入 T11/T12。

- **进展（R153）**：默认提示词预览改为跟随当前目标语言（非写死中文）；设置面板所有下拉统一为紧凑面板弹层；已补 RetainPDF 译前准备（transPreScan 默认关：术语预扫/审定+领域+风格指南）。T11 仍剩：页级上下文复核、review/QA、重试分级；T12 扫描PDF/EPUB译文视图待做；OCR 冻结。

- **进展（R154）**：设置下拉改回对齐外层阅读器设置菜单（under/panel/34 行高/18 勾位）；已补 RetainPDF 审校+定点修订+QA（transReview 默认关，改了才重渲，QA 逐页日志）。T11 仍剩：PB 页级上下文复核、重试分级、术语 guidance 移 user 消息；T12 待做；OCR 冻结。

- **进展（R155）**：下拉改回 DropdownButton 并给翻译设置弹窗套外层 Chrome.popupTheme（与外层阅读器设置同一弹层）；术语 guidance 移到 user 消息。T11 仍剩：PB 页级上下文复核、重试分级、跨页 QA 汇总。

- **进展（R156）**：已补 PaperBridge 页级上下文复核（开关 transPageReview 默认关）、重试分级（transient 指数退避/fatal 立即停）、跨页 QA-ALL 汇总；mock-chat 测试证明术语预扫/审校修订/页级复核真实链路。T11 余：公式保护/多协议/checkpoint；T12 扫描PDF/EPUB译文视图、统一导出 UI、非翻译设置窗待做；OCR 冻结。

- **进展（R157）**：公式保护已接入（formula_guard：显式公式/LaTeX/token/x^2 → {vN}，checkTranslation 校验，restore 还原；批量+单条；默认始终生效，无公式时零开销）。T11 剩余仅基础设施：多 wire 协议、请求 journal/checkpoint；T12 扫描PDF/EPUB译文视图、统一导出 UI、非翻译设置窗待做；OCR 冻结。

- **进展（R158）**：T11 收口——多 wire 协议（OpenAI 兼容/Anthropic/Responses）接入 liveChat/侧栏 provider/设置；请求 journal（trans_journal_*.jsonl，run 读+批量 dispatch/done 写）已上。T11 主链与基础设施条目完成；T12 扫描PDF/EPUB译文视图、统一导出 UI、非翻译设置窗待做；OCR 冻结。

- **进展（R159）**：EPUB 译文视图首版已接入同一阅读器窗口（左原文 EPUB + 右译文 EPUB 页；_transMode 对照/只看译文、同款工具条/翻译设置/术语/多语言/协议）。实机 epub3 页 0 真实翻译 4/4 块成功。限制：不画图/表/公式、无持久化/滚动同步/整本预译。T12 剩余：扫描/OCR 后 PDF 译文视图、EPUB 完善、统一导出 UI、非翻译设置窗；OCR 冻结。

- **进展（R161）**：EPUB 译文右栏接入新引擎 CSS 样式（paintFragments 基础 TextStyle、bgArgb 盒背景、cssBox 四边边框、对齐）；34 passed；p0c127 实机 epub3 译完页0。剩余：逐run样式、图片/表格/公式绘制、持久化/滚动同步/整本预译。

- **进展（R162）**：EPUB 译文右栏升级为整页 1:1 画布（buildTranslatedPage 用译文替换 TextItem + 引擎 paintLaidOutPage 画图片/表格/边框/底色/装饰/页面背景）；35 passed；p0c128 实机通过。双击图片/表格弹窗、选区/链接命中尚未接回（需手势命中层）。

- **进展（R163）**：EPUB 译文右栏交互命中层已接——双击图片打开原看图窗、双击表格打开完整表格窗（复用 _epubTableTap/_openEpubBookImage，纸面坐标覆盖，_imgSecondTap 节律）；37 passed；p0c129 实机通过。剩余：表格弹窗翻译、文字选区/摘录、链接跳转、笔记图命中。

- **进展（R164）**：EPUB 译文缓存持久化（exe 同级 transview/epub_trans_<book>_<lang>.json，原文文本键，重启/重排命中 CACHE-HIT 跳过 API）、逐 run 比例样式映射 + 保留列表 marker、进入对照后后台顺序预译整本；40 passed；p0c130 实机两轮验证缓存命中。剩余：表格弹窗译文、选区/摘录/链接/笔记图命中、缓存失效策略。

- **进展（R165）**：EPUB 译文表格弹窗显示译文（realPage=译文页）、译文画布链接跳转（_epubLinkTap 纸面坐标覆盖）、缓存签名（模型/语言/提示词/术语变化失效）；42 passed；p0c131 实机两轮（旧缓存作废重译→CACHE-HIT）通过。剩余：译文选区/摘录/浮窗、笔记图命中、钉住表格浮窗译文、导出联动。

- **进展（R166）**：EPUB 译文钉住表格浮窗显示译文（_pinTableDialog laidOverride）、右栏/工具条显示已译 N/总页数、工具条刷新「重译当前页（忽略缓存）」；44 passed；p0c132 实机缓存命中 4 页 0 error。剩余：译文画布文字选区/摘录/复制浮窗、笔记图命中、导出联动。

- **进展（R167）**：EPUB 译文工具条加「复制本页译文」（Clipboard）与「导出已译 Markdown」（exe 同级 transview/epub_trans_<book>_<lang>_trans.md）；纯函数 epubTranslatedPageText/epubTranslatedMarkdown/epubTranslatedExportPath 有测试；46 passed；p0c133 实机通过。剩余：译文选区/摘录/浮窗、笔记图命中、统一导出 UI。

- **进展（R168）**：EPUB 译文回写真 EPUB 首版（epub_rewrite.dart：zip 解包→XHTML DOM 纯文字块替换→重打包 `transview/epub_trans_<book>_<lang>_trans.epub`，普通字/块级 CSS/表格/图片保留；含链接/图片/公式/嵌套块的块跳过；目录不改）。工具条加导出按钮、脚本 `epubexport`；真实样书回写后引擎可重开见译文（单测）；中文→中文实机因译文=原文 NOMATCH。剩余：行内标签细化、目录翻译、打开生成文件入口、译文画布选区/摘录。

- **进展（R169）**：EPUB 回写改为保留行内标签（b/i/span/a[href] 按字符比例分配译文）、块内含图/公式不再整段跳过（受保护子树原位保留）；工具条加「打开译文 EPUB（双书对照）」（复用 _openTranslatedBook）；51 passed；p0c136。剩余：目录/元数据翻译、画布选区/摘录/笔记图命中、统一导出 UI、OCR（冻结）。

- **进展（R170）**：EPUB 回写支持 nav/toc 目录链接文字翻译（保留 href/ol 结构；内存 zip 测试 4 处命中）；p0c137 构建通过。剩余：元数据翻译、画布选区/摘录、扫描PDF译文视图、统一导出 UI、OCR（冻结）。

- **进展（R171）**：T12 扫描 PDF 译文首版——文字层去空白 <8 字符按页 OCR 回退（ensureOcrModelsDir + ocrSpansByPage onlyPages:{page} → blocksFromSpans/翻译/涂白渲染，按页缓存，日志 OCR-FALLBACK）；44 passed；p0c138 构建通过。未真实扫描书机测；剩余：EPUB 画布选区/摘录、元数据翻译、统一导出 UI、OCR 冻结项。

- **进展（R172）**：NC_BOOK 支持本地路径（扫描 PDF 夹具机测）；已向阅读器窗口询问 EPUB CSS 渲染变更及接口影响（等回复）；扫描 OCR 回退实测卡点：纯图片 PDF live:1 后 40s 无 OCR-FALLBACK 日志，待查。

- **进展（R173）**：阅读器窗口答复——正式仍原生 a19ac92 接口不变；brown_fox 仅未提交实验（无 copyWith/runs、不可用于译文画布），未定切换、不要提前切/不覆盖 H 盘；我们回写按原文键不用页码/节点号。扫描 PDF OCR 回退实机端到端通过（纯图片 scan_countries_p1.pdf：OCR 35.1s→4 spans→4 blocks→批量译 4/4→PREVIEW 3.05MB→QA 0 问题，0 error）；加 OCR-FALLBACK 阶段日志；首张冷启动慢待优化。p0c140。

- **进展（R174）**：阅读器设置加 OCR 后端 CPU/GPU（GlobalSettings.ocrBackend）；useGpu 贯通 OCR PDF/扫描译文回退/图片 OCR；flutter_ocr 平台 GPU provider（Android NNAPI+XNNACK、iOS CoreML、Win DML）；ocrSpansByPage 加 init/render/recog 阶段日志。analyze 过；因 flutter350 工具链挂起未完成单测/p0c142 构建。未做：CPU模型/DML补丁插件包、AI识别目录、OCR回退慢根因复验。
