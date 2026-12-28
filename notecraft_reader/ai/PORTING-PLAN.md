# 译文视图「抄哪家」来源表（Porting Plan）

> 目的：每一层只认一个主要来源，避免「这个抄一点、那个抄一点」最后互相打架。
> 规则：① 同层只许一个真相源；② 抄规则/阈值/流程，不抄技术栈（清泉=Python+Typst，PB=TS+pdf-lib，我们=Flutter/Dart+pdfium）；③ 任何移植先在 LEDGER 记来源文件/函数，再写测试；④ 禁止按页特调参数/特判。

## 一、哪家强在哪（一句话）
- **PaperBridge（PB）**：唯一一家对「原生 PDF（无 OCR、无版面模型）」有完整可抄实现——内容流 ShowOp 几何 + 行/栏/段规则 + 批量翻译协议与校验。原生 PDF 的抽取/分块/批量/续接一律认它。
- **清泉智译 / RetainPDF**：主抽取是 OCR provider（Paddle PP-StructureV3/MinerU），没有原生抽取可抄；但它的**渲染排版政策层**（首行缩进、字号拟合、行距、字号统一、碰撞）和**翻译治理**（当前项唯一输出、上下文按需、质量兜底不可关）最细，且与抽取来源无关，可借规则。
- **PaperDuet**：句级对齐数据模型（翻译时按句落盘同 id 句对、句级 rects、共享 active sentenceId 驱动悬停）最完整；版面检测模型出块那条路我们不抄（我们已实测粗框裁行/误框问题）。

## 二、分层来源表（每层只有一个主来源）

| # | 层 | 主来源 | 抄什么（具体文件/函数/阈值） | 我们落点 | 不抄什么 | 状态 |
|---|---|---|---|---|---|---|
| 1 | 原生 PDF 字符 → 行 | **PB** `layout.ts buildLines` + 我们已做的 pdfium 原生基线 | baseline 归行（容差 0.3–0.35×min fs；PB 同 baseline <0.3×min fs）；主切分 `max(1.45×size, 10pt)`；局部缝 `0.9×size`（邻行同 x±1.7×size、gap>3pt）；跨全局 gutter `>0.5×size`；词间空格 `gap>0.16×size`；dominantSize=按字符数加权字号众数 | `flutter_ocr/lib/pdf/text_spans.dart`（已有 baseline_pt、size_pt、dropcap、color/bold/italic）、`translate_block.dart` 行/段 | 不再用 bbox 重叠归行（已改基线）；不抄 PB 的 A 链路（pdfjs paragraphs.ts，给对照面板用） | 基线归行 DONE；gap 阈值/dominantSize 待接 |
| 2 | 全页栏缝（gutter） | **PB** `layout.ts findGutters` | 文本 op≥20 才扫；整数 x 覆盖直方图（rows=不同 round(y)）；严格：bin 覆盖 ≤ max(2, rows×0.04)、连续宽≥6pt、25–75% 页宽；宽松：limit=max(8, rows×0.35) + 两侧同 y(±2.5) 成对行 ≥max(5, rows×0.15) 或 ends/starts 按 y/3 桶≥8 且 y 重叠≥40pt、crossingRows<min(endRows,startRows)×0.6 | 新增到 `text_spans`/`translate_block`（替换现 `_orderSpans` 的 seps 启发式） | 不抄清泉 `column_signals`（那是 OCR provider 诊断） | 待做 |
| 3 | 段落合并/断段 | **PB** `layout.ts` merge loop（:1090–1160、:1125） | baseline gap ≤1.75×max(size)；字号差 ≤7%；不跨 gutter；hOverlap ≥min(width)×0.5；左缩进差 ≤6×size 或同轴；粗体↔常规不合并；背景色不同不合并；左缩进>0.7×size 且上行短或句末 → 新段；BULLET 迫断；编号题 `^\d{1,3}[.)]\s` 同 x0（PB 靠 lastShort+句末巧合，它建议我们显式加）；NUMBERED_HEADING 仅单行≤9词宽<0.7列宽→heading | `translate_block.dart` 段流/段合并 | 不抄清泉 `text_flow` 的 preserve_lines 用于正文（只用于 ToC/列表）；不混两套断段阈值 | 部分（编号/段流已有）；PB 阈值待接 |
| 4 | 块类别 / 家具 | **PB** `layout.ts` kind 分类 + `translations` 标签映射 | title/author(不译)/reference(不译)/caption/cell/heading（全粗≤3行、全大写≤2行、≥1.15×body、编号标题）/footnote（≤0.9×body 且页底 22%）/body/other；家具=rotated/hidden/Tr3/Tr7/引号 op/多使用 Form；table 区域按行×列 | `translate_block.dart _layoutBoxKind`/`_kindOfBox`、`_splitTableCells` | 不做「有 table 框整页回退」；不按页特调 | 大体已有 |
| 5 | 版面模型框（PP-DocLayout-S） | **弱先验**（来自 PaperDuet/Retain 的共识，不是主切分） | 只给 **kind 先验** + 粗区域 + 粗排序；归属用打分（中心/面积≥50%/字符多数）；框与原生几何冲突时**几何赢**（框裁掉的续行归回同段：需 gapY≤1.2×medH、字号差≤9%、不触发编号/项目符号）；框内稳定 gutter→拆流；text 框落窄栏→降级 aside；小注/脚注（字号<0.8×正文）禁用大框合并；覆盖<70% 回退纯几何 | `_layoutBoxPrimaryBlocks`（改为 geometry-primary + box-as-annotation） | 不把模型框当段落边界；不因 table 框整页回退；不调 confThresh=0.45（与 OCR 侧同一个 pp_doclayout_s.onnx/LayoutDetector，参数已相同） | 进行中 |
| 6 | 原生结构树（tagged PDF） | 标准本身（pdf_document `PdfStructTree`） | 有语义类型（P/H1/L/Table/Aside/Footnote/Artifact + MCID）时当 kind/段落先验；无（多数书，本 Countries 只有 Document+Part）→ 几何兜底 | 新模块；先只读探测 | 不假设标签存在 | 已探测：本书无段落语义 |
| 7 | 续接（跨栏/跨页） | **PB** `translatePdf.ts` + `translate_plan.dart` | 左栏末项+右栏顶项合并（上项无句末标点、右栏起点、`_continues`、长度<6000）；合并文本插 `{vN}` 断栏标记；跨页 incoming/outgoing；`splitJoined`/`displayParts` 切回；`checkItem` 校验两半非空且占位符不越侧 | `translate_plan.dart joinContinuations/linkPages/checkItem`（已有） | 不抄清泉 `continuation_split.py`（那是 Typst 渲染侧切分） | 已有（沿用） |
| 8 | 批量翻译协议 | **PB** `services/translate.ts` | `<seg id="1">…</seg>` 要求「恰好 n 个同 id <seg>」；严格 parse（1..n 各一次、非空、不越界）→ 宽松 partial（保留首现有效 id）→ 仅失败段并发逐段重发（单段不包 seg）；流式按 id 上屏不按出现顺序；缓存 key 按各自 source（含 service/model/lang/glossary/prompt 指纹） | `live_translate.dart`/`batch_translate.dart`（现为 JSON id + 分组 repair） | 不混清泉 payload 协议 | 待升级 |
| 9 | 翻译校验/修复 | **PB** `checkItem`/`checkTranslation` + 清泉治理一条 | {vN} 占位符（缺失/重复/未知；lenient 保留首现）；数字（去千分位、×thousand/million/billion/k/m/b、万亿、中文小整数 一/两/三…）；去空白小写同源→identical；zh 无汉字→identical；**short**：源英文≥60 且 letters > 5.3×(han+latin/3) →漏译；style 标签只清不成对；失败 repair 一次仍失败保留原文；**清泉治理**：应译项不能以空译结束（兜底不可关）；上下文按需（普通正文默认不带邻段） | `translate_plan.dart checkTranslation`、`live_translate.dart` repair/剥离 | 不做语义/embedding 对齐（PB 也没有；纯 prose 互换同数字无法识破，靠上游分块正确+id） | 部分：占了/数字/同文/中文已有；short 待加 |
| 10 | 缓存键 | **PB** `manualCacheKey/cacheKey` 思路 | key = hash(归一化源文 + 抽取版本 + 提示词/模型/lang/glossary)；手动锁定优先 | `translation_store.dart`（现按 p_b 序号+原文相等+3 条启发式） | 不继续堆 bad-cache 启发式 | 待做 |
| 11 | 拟合/行距/字号统一 | **清泉/Retain** `rendering/layout` | fit_decision：TARGET_FILL_RATIO 0.86、MAX_GROWTH_PT 0.35、MAX_SHRINK_PT 0.6；chinese_body_fit：中文1.0em/ASCII 0.55em/标点0.62/空格0.32em、safety 0.98、line_height_floor 1.02em、min_font 7.8pt、search 0.04pt；body_leading_policy/solver（恢复舒适行距、字号统一后 refit）；body_font_unify/harmonize/dense/underfill | `translated_layout.dart`/`page_render_plan.dart` fitter（已有 base→shrink→shrinkLeading→overflow 与禁则/悬挂，补政策常量） | 不搬 Typst 工具链；不重写已有 fitter；不抄 PB 的 typeset.ts 整套（已按它移植过） | 待接 |
| 12 | 首行缩进/悬挂编号 | **清泉** `first_line_indent.py` 的政策 + 我们原生行盒 | 只对正文候选；首行 x0 − 其余行 x0 中位（>0.5×字号才算）；悬挂=首行左出；上限 MAX_INDENT_EM 2.2；清泉位图法参数仅参考（INDENT_RENDER_SCALE 2.0、MIN_BLOCK_WIDTH_PT 80、MIN_BLOCK_HEIGHT_PT 20、MIN_DETECTED_LINES 2） | `TranslateBlock` 加字段 → `buildRenderPlan`/`pdf_export`/`translated_layout` | 不用位图墨迹法（我们有原生行盒更准） | 待做（用户点名） |
| 13 | preserve_lines（ToC/列表） | **清泉** `text_flow.py` + `line_structure.py` | 标记行比例≥0.6 且≥3 行（或 ToC 角色）→ 按原行盒逐行排、不重排不压平 | `translate_block.dart` ToC 块、`page_render_plan.dart` | 不用于正文（正文走 1–3 的几何合并） | ToC 已有近似；列表待接 |
| 14 | 句级对齐 & 悬停 | **PaperDuet** 数据模型 | 翻译时按句存同 id 句对（`units.sentences_json` 源句数组；`translations.sentences_json` 每项 `{id:"<unitId>.<i>",text}`；实查 1969/1969 句数相等）；渲染时算句级 rects（多行多矩形，页内 pt）；共享 active sentenceId，移出/换页/拖选清空 | 目前是派生近似（等句数按序号、不等按分数中心）；后续把批量输出改为逐句 JSON + 校验条数 + 落盘 | 不抄它的版面模型主切分 | 现状可用；升级留后 |
| 15 | OCR 扫描件（以后） | **清泉/Retain** 思路 + 我们 OCR 流程 | OCR 结果不注入再读回原生文字层（合成字体/行高当字号/Tr3 假样式），而是 OCR provider 直供同一结构接口：几何 + 估计字号（标 estimated）+ styleKnown=false + conf；同一套规则/渲染 | 以后接 `translate_pipeline.dart`（已有 ocr_spans 通道） | 不把 OCR 注入 PDF 当 born-digital 喂原生路径（需先读 OCRPDF 标记切模式） | 以后 |

## 三、已经抄/已删的对照（避免重复劳动）
- 已抄 PB：planBlocks/joinContinuations/linkPages/displayParts/checkTranslation(占位/数字/同文/中文)/repairTranslations 分组反馈；buildJob/kind 映射；批量 JSON id；提示词规则 5（禁止复制上条译文）。
- 已抄 PB 的行/段规则一部分：真实字号（pdf_document Tf）、drop cap 处理、编号题另起块、段流共享竖缝（gap>max(1.45×字号,10pt) 或 >0.9×字号 且邻行同 x 有 gap）、行内空格、基线归行。
- 已抄清泉：无（只读了政策）。
- 已抄 PaperDuet：悬停派生映射（占位，非句对）。
- 已删除/否定：版面框当主切分（改为弱先验）；「有 table 框整页回退」（Phase 1.1 删）；按单行词距切栏/切段。

## 四、禁止事项（走火入魔防线）
1. 同一层不能同时保留两套做主：行边界只归 PB 规则（+ 原生基线），段边界只归 PB 合并规则，排版拟合只归我们已移植的 translated_layout + 清泉政策常量。
2. 版面模型框只出 kind/粗区域，不做边界；与几何冲突时几何赢。
3. 不写按页/按书的特判与阈值；要调阈值先有离线页样本对比数据再改。
4. 每次移植一个来源、一个层，写测试（合成页 + Countries p9/p17/p28/p29/p30 探针）并记 LEDGER 来源（文件:函数:阈值）。
5. 清泉的 OCR/Typst/document.v1 协议不搬；PB 的 pdfjs A 链路不搬；PaperDuet 的版面模型不搬。
