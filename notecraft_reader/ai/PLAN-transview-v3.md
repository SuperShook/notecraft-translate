# 译文视图分块方案 v3 —— 依据四家成熟库的真实做法重写（2026-12-22）

> 起因：用户质问「分块只信原生几何、框只投票 kind 是什么意思？其他库怎么做？为什么一直原地转圈」。本文件先把四家库的整条链对照清楚，再给唯一的实现规则。

## 一、四家库的整条链（已核实：源码/DB/实跑）

| 库 | 分块权威（谁决定边界） | 行怎么来 | 段怎么来（关键规则） | 类别/角色 | 翻译 | 排版回写 |
|---|---|---|---|---|---|---|
| **PaperBridge (B 链路)** | **纯原生几何**（无版面模型） | 读内容流 ShowOp（x/y/width/真实 Tf 字号/Tm/Td/TJ…）→ buildLines：baseline 归行、主切分 max(1.45×size,10pt)、全局 gutter（整数 x 覆盖直方图）处 >0.5×size 切 | merge loop：基线距 ≤1.75×max(size)、字号差 ≤7%、不跨 gutter、水平重叠 ≥min(宽)×0.5、左缩进差 ≤6×size 或同轴、粗体↔常规不合并、背景色不同不合并；缩进 >0.7×size 且上行短/句末 → 新段；BULLET 迫断；编号标题 hanging/wrapsTitle 特判 | 几何分类：title/heading（全粗≤3行 / 全大写≤2行 / ≥1.15×body / 编号标题）/footnote（≤0.9×body 且页底 22%）/caption/reference(不译)/body/other | `<seg id>` 严格解析 + 失败段单发 + checkItem（占位/数字/同文/无汉字/short）；overflow 保留原文 | typeset.ts（字距/对齐/悬挂/首行缩进）；只重写译块区域 |
| **清泉 OCRIMG（embedded_engine：src/ocr/layout_analyzer.py、src/pdf/parser.py）** | **原生 PDF：MuPDF `get_text("dict")` 的 block 直接当翻译块**（≥3 块且有效字符≥80 才用，否则回退 OCR 行）；**OCR：行 + 视觉块（OpenCV 膨胀轮廓）+ 规则合并** | 原生：MuPDF 行；OCR：OCR 行 → 去噪声/页眉页脚/印章 → `_merge_inline_fragments`（同行碎片合并）→ 视觉块 | `_can_merge_body`：仅 body、同列；**prev 或 cur 命中 `_LIST_START_RE`（`-•●▪◆◇`、`1.` `1)` `1.2` `A.` 等）→ 不合并**；不同视觉块 → 不合并；gap_y 上限（普通 max(1.45×h,18)，同视觉块 2.2–2.65×h）；缩进差 > max(0.08×页宽, 4.6×h) → 不合并；水平重叠 <0.16 且缩进差大 → 不合并；**prev 以句末标点（. ! ? ; :）结尾 → 只有紧贴（gap≤0.9h、缩进差小、重叠≥0.45）才合并，否则新段**；全大写短行≤40 字 → 不与后合并；`_join_texts` 行尾连字符回接 | `_special_role`（信函 subject/salutation…）+ `_looks_like_title`；`item.kind` = title / body_paragraph（≥2 行或宽>0.34 页）/ body_line | 编号行（§0000001§ 锚点）批量；漏号检查、重复/缺号补译；占位符对齐校验；术语表命中注入；空译/无中文重试 | 栅格底图 + 背景色覆盖原文 + 重绘译文（writer.py、fit）；或可搜索文字层 |
| **RetainPDF** | **OCR provider 的 layout block**（Paddle PP-StructureV3 / MinerU / GLM）；没有原生抽取 | provider 的 block（无行级）→ 伪行只用于渲染参考 | provider 的 reading_order 直接当顺序；只有 GLM 跨栏拆块（原生 words 找 8pt 竖缝+两侧≥10 词+首5词 key 对齐）、Paddle 空槽 body_repair（可选）；无通用段落合并 | provider 标签：text/abstract→body、paragraph_title/doc_title→heading/title、aside_text→metadata 不译、footnote 不译、table 不译（keep）、reference 不译 | 同 PB 风格的 check / repair / short；<seg> 一样 | rpr_fit（默认允许溢出空白）/ Typst；首行缩进（原生文字层 threshold）等 |
| **PaperDuet** | **版面模型（pdl-0.1.0/Heron）定区域/类别/归属**；**原生文字行只定最终 rect** | PDF.js/pdfium 文字行 | 模型输出 paragraph/heading/listItem/footnote/figureText/headerFooter/title 区域；**整行归属**到交叠最大的区域（不按字符切）；`unit.rect` = 分配到该块的**行 bbox 并集（tight）**（实测 p30 heading 与行盒完全相同）；未归属行留底图；模型框切行时不裁——行是原子 | 模型给的 7 类 | 翻译时按句存 `units.sentences_json` / `translations.sentences_json {id:"<unitId>.<i>"}`（1969/1969 句数相等），逐 unit 落盘 | 每块独立 fit，不跨块流动 |
| **PDFcraft** | OCR 版面块 + 读序带（通宽锚点）；原生文字层只做页眉页脚 pattern | OCR 行 | 通宽锚点限定阅读带；同栏位置插脚注；列表/表格不按行拆 | OCR ref 分类 | — | 两阶段字号拟合 + 保护区 + 整页降级 |

## 二、所以「分块只信原生几何、版面框只投票 kind」到底什么意思
- **边界（哪几行属于同一段/列）由原生文字层的几何规则决定**（PaperBridge 的 buildLines/merge loop + 清泉 `_can_merge_body` 的完整规则），**不用 PP-DocLayout 的框去切段**。
- **PP-DocLayout 只回答「这块是什么」**：标题/正文/边注/脚注/表格/图公式/页眉页脚（我们选它是因为它是**区域**模型：没有 paragraph/listItem 类，也不是 PaperDuet 的 pdl 模型——用它决定归属正是 p28 碎片、p29 裁行的来源）。
- 这不是唯一路线：PaperDuet 用强版面模型（pdl）定归属 + 原生行定 rect；清泉原生路直接吃 MuPDF block；Retain 直接吃 OCR provider block。**共同点是：分块只有一个权威，别的信息只用来打标签/收紧框。** 我们错在「框 + 自拟阈值 + 框 kind 断流」三套混着用。

## 三、我们为什么一直原地转圈（要改掉的毛病）
1. **段落规则只搬了一部分**：PB 的 merge loop 与清泉 `_can_merge_body` 里最关键的两条——「**prev 行以句末标点结尾 → 下一行新段**（除非紧贴）」「**列表项（含 run-in 的 `Xxx.` 项）不与前后合并**」——我们都没有。p30_b6（Accountability./Equality./Competition./Alternation./Representation./Free media. 861 字并一段）就是它们缺失的直接结果。
2. **边界有两个权威**：`_layoutBoxPrimaryBlocks` 里用模型框分配/`segKind != kindRaw` 断流/表框拆格，同时又有一堆自拟几何阈值（0.9em、0.85×medH、IoU≥0.5…）→ 框错一点就碎、阈值错一点就粘。
3. **校验失败没有日志**（用户早要求翻译要有日志）：p30_b11 是 `check` 失败（repair 后仍失败）→ 空译 → SKIP（empty）→ 英文留在页上；没有任何 status/detail 记录，查不出败在 numbers 还是 short。
4. **渲染架构选错**：pane1 是整本虚拟 PDF 的 viewer；页 done 要重打整本 + openData + 新 viewer → 白页。pdfrx 文档不可变，这条路不可能「只刷一页」。

## 四、v3 方案（照成熟库的完整规则重写，不再自拟）

### Step 1 · 分块：统一走原生几何，规则按 PB merge loop + 清泉 `_can_merge_body` 原文搬
流水线（唯一）：字符 → 基线行 → 行内切段（字体族变化 / gap>1.45×em 或 ≥10pt / 表列；**删掉「共享竖缝 0.9em」这类自拟切法**）→ 列（全页整数 x 覆盖直方图找 gutter，PB findGutters 规则）→ 段落合并（下面规则）→ 块。
合并前先判「能不能和上一行同段」（任一条成立 → 断开新段）：
1. **上一行以句末标点（. ? ! : ;）结尾**，且本行不是紧贴续行（gap>0.9×h 或缩进差大或水平重叠<0.45）→ 新段（清泉规则；**治 p30_b6 六项并一段**与绝大多数粘连）；
2. **本行或上一行命中列表标记**（`^\d{1,3}[.)]\s`、`^[A-Za-z][.)]\s`、`^\d+\.\d+`、项目符号 `^[•◦▪▫■●○‣⁃∙➢►▶◆◇]`）→ 不合并（PB BULLET；清泉 `_LIST_START_RE`）；以列表项起头的那一行新段、其后连续行按其他规则接续；
3. 全大写短行（`^[A-Z][A-Z\s\-]{4,}$` 且 ≤40 字）→ 不与后合并（清泉）；
4. 基线间距 >1.75×max(字号)（PB）或 >max(1.45×h, 18pt)（清泉）→ 新段；
5. 字号差 >7%（PB）→ 新段；字体族变化 → 新段；整行粗体↔常规变化 → 新段（PB）；
6. 水平重叠 <0.5×min(宽)（PB）或 <0.16 且缩进差大（清泉）→ 新段；
7. 缩进 >0.7×字号且上一行短（<0.80 流宽）或句末 → 新段（PB）；缩进差 >max(0.08×页宽,4.6×h) → 不合并（清泉）；
8. 悬挂编号：流首行是编号/项目符号 → 后续缩进行视为续行（不因缩进断段）（PB wrapsTitle/hanging 特判）；
9. 跨全局 gutter 的行按栏分开（PB：跨 gutter 行与单栏行不合并；全宽列表/标题用全宽带单独成段，不逐行判 crossesGutter）。
**版面框（PP-DocLayout）**：只做两件事——① kind 投票（块内多数 span 的框类别：text→text、paragraph_title/doc_title→title、aside_text→aside、footnote→footnote、figure_title/table_title→caption、table→table、figure/formula/reference/header/footer/number→不译/保留）；② 若表框覆盖一段（按行×列拆格，沿用）。**删掉**所有用框边界/框 kind 断流/框分配段落的代码（`segKind != kindRaw`、框内行切段等）。
**日志**：每个块打 `BLOCK page= id= kind= lines= bbox= first="…"`；行组合决策打 debug（可选开关）以便对照。
验收：p30_b6 → 6 段；p28（index 28）无「政治，/尽管聚焦/行政是否/取决于」碎片；p9=138、p17=10、p29 正常；单测全绿。

### Step 2 · 翻译：日志 + 禁止空译（用户早就要求要有日志）
- 每个块在送译/返回/校验各打一条日志：`TRANS page= id= src=… tr=… status=… detail=…`；**CHECK-FAIL 必打**（status/detail/srcLen/trLen）。
- 失败出口：repair（带 status hint）→ 仍失败 → **按本地分句只重译失败那几句** → 仍失败 → 用 lenient 通过的译文渲染 → 最后才保留原文并标 `KEEP-ORIGIN`（界面/日志）。**任何页面 done 后不允许有空译块**。
- 先跑一次 p30，看 `p30_b11`（Freedom House 段：1 to 2.5 / 3 to 5 / 5.5 to 7 / 2014）的 CHECK-FAIL 原因，按实测修规则（例如中文数字区间/漏 2014），不猜。

### Step 3 · 渲染：pane1 页级刷新（零白屏）
- pane1 改为**页图列表**（每页一张位图，isolate 里 pdfium 渲染译文页字节成图 + 缓存）；某页 done 只替换该页位图（键=页号）→ 不重建整本、不换 viewer、不白页、不动 pane0/滚动。虚拟书 PDF 只留给导出。
- 顺带：新 job/回访已译页直接跳过；等 API 时并行预取后面页 spans+layout。

## 五、执行次序
Step 1（先）→ 探针/单测/构建 → Step 2（先加 CHECK-FAIL 日志，跑 p30 看原因再修）→ Step 3（页图列表）。每步做完汇报。
