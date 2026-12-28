# 译文视图「分块 / 漏翻 / 追加页白屏」新方案（2026-12-22）

> 触发：p30（第 32 页）截图——红框里整段英文 `Freedom House (FH) …` 未译；列表六项（Accountability/Equality/…）被并成一大段；用户要求停止盲修，重出方案。

## 一、这次查到的三个真实现象（日志/存库证据）

1. **漏翻（红框英文）**：`p30_b11`（“Freedom House (FH) in Washington uses a seven-point scale…”，377 字）存库 `target_len = 0`；日志 `PLACE page=30 id=p30_b11 SKIP box=[268.1,306.9,466.1,386.9] src=377 tr=0 (empty)`；`PAGE-TIME page=30 status=done done=39/40`（40 条里 1 条没成）；`REPAIR page=30 items=1 got=1`——重试给了结果但**仍没通过 check**，于是空译 → 渲染时 SKIP → 原英文留在页上。**日志没有任何 check 失败原因（status/detail 没打）**，这就是为什么查不出它败在哪。
2. **粘连（列表并成一大段）**：`p30_b6` 861 字把 `Accountability. … / Equality. … / Competition. … / Alternation. … / Representation. … / Free media. …` 六项并成一个块（每项是「粗体 run-in 小标题 + 句点 + 正文」，同行同 x0、同字号、正常行距 → 我们的段流规则一项都不触发）。
3. **仍依赖版面框**：`_layoutBoxPrimaryBlocks` 里虽然段流已跨框，但 `segKind != kindRaw` 会因「模型给某个小框标了不同 kind」而断流（p28 碎块的来源），块 kind 也全靠框。另外 p30 的表格框被 `_splitTableCells` 拆成 45 个单元格块（这部分合理）。

## 二、新方案（三步；先做 1、2，再做 3）

### Step 1 · 分块只信原生几何；版面框只投票 kind（把「框」从断段逻辑里彻底移除）
- 唯一流水线：字符 → 基线行 → 行内切段（字体族 / 大空隙 1.45em / 表列）→ 全局段流（跨框）→ 块。
- 断段规则固定 5 条，全部来自原生 PDF（不再看框）：
  1. 行首缩进：x0 比流左界大 ≥ 0.7×字号，且不是悬挂流（编号续行）→ 新段；
  2. 上一行短（<0.80 流最大宽）且以句末标点（. ? ! : ;）结尾 → 下一行新段；
  3. 行首是编号/项目符号（^\d{1,3}[.)]\s、^[•◦▪▫■●○‣⁃∙➢►▶◆◇]）→ 新段；
  4. **【新增】行首 run-in 粗体小标题**：行首 span 为粗体且该 span 文本以 `.`/`:`/`—` 收尾（如 `Accountability.`），或整行是粗体短标题（≤6 词）→ 新段；
  5. 字体族变化 / 整行粗体↔常规变化 / 字号差 >7% / 基线距 >1.75×max(字号) → 新段。
- 删除：`segKind != kindRaw` 的断流（跨框合并不得因框 kind 不同而断）；行/段不再按框分组。
- 版面框只做两件事：① kind 投票（块内多数段所属框的 kind；表框仍按行×列拆格）；② 输出排序 rank。框印错/漏印只影响 kind 与顺序，不再切碎段落；框外的行照原生几何成段（kind=text）。
- 另：表格单元格块（p30_b0_c0..c44）不参与普通文本流，单独渲染（现状保留）。
- 验收：p30_b6 拆成 6 段（Accountability / Equality / Competition / Alternation / Representation / Free media）；p28（index 28）不再出现「政治，/尽管聚焦于/国内/行政是否/取决于」碎片；p9=138、p17=10、p29 无回归。

### Step 2 · 让「漏翻」不可能悄悄发生（失败可查 + 必有出口）
- 先加诊断日志：`checkTranslation`/`checkItem` 失败一律 `Log.warn("transview", "CHECK-FAIL page=… id=… status=… detail=… srcLen=… trLen=…")`。跑一次 p30 就知道 b11 败在哪（大概率 numbers：源文 “1 to 2.5 “free,” 3 to 5 “partly free,” and 5.5 to 7 “not free.””——中文可能写成 “1 至 2.5”“5.5 至 7” 或丢了 2014，被数字校验拒；也不排除 short）。按实测原因修规则（如数字区间/中文数字归一化），不猜。
- 失败出口顺序（逐级记日志）：① 现有 repair（带 status hint 重译一次）；② 仍失败 → **按本地分句只重译失败的那几句**，拼回再 check；③ 仍失败 → 用 lenient 校验通过的译文渲染（宁可数字/标点有出入，也不把整段英文晾着）；④ 最后才保留原文，并在 PLACE 日志与块上打「保留原文」标记（可见）。
- 验收：p30 无空译块；任何页面 done = 全部条目的最终状态是 已译 或 显式保留原文（不再是空）。

### Step 3 · 追加页不再白屏 / 不再刷新整本（pane1 页级刷新）
- 根因：pane1 是「整本虚拟 PDF 书」的 pdfrx viewer；每页 done → 重打整本 540 页 + `openData` 新文档 + 新 PdfViewer → 重载白页。pdfrx 的 `PdfDocument` 不可变，这条路上不可能只刷一页。
- 方案 C1（推荐）：**pane1 改为「页图列表」**——每页一张位图（译文页字节在 isolate 里用 pdfium 渲染成图，带缓存），某页 done 只替换那一页的图（键 = page）→ 只刷新这一页，pane0/其它页/滚动位置都不动 → 零白页。滚动/缩放仍由 pane0 controller 驱动（沿用现有比例映射）；虚拟书 PDF 只给「导出 PDF」用。
- 方案 C2（不推荐）：预建 A/B 两份虚拟书双缓冲，一帧切 `PdfDocumentRef`——pdfrx 仍会重新 layout/首帧渲染，仍可能白一帧。
- 同步做：新 job/回访已译页直接跳过（store 全译好 → 标 done，不发请求、不重建）；等 API 时并行预取后面页 spans+layout。
- 验收：追加一页后 pane0 的 `VIEWER build` 不出现、pane1 只出现该页的位图替换日志、无白页、滚动位置不变。

## 三、次序与验收
1. Step 1（分块去框化 + run-in 粗体断段）→ 探针 + 测试 + 构建；
2. Step 2（CHECK-FAIL 日志 → 查清 p30_b11 → 修规则 → 失败出口）→ 探针 + 构建；
3. Step 3（pane1 页图列表 + 跳过已译页 + 预取）→ 构建后看日志：无整本重建、无白页。
