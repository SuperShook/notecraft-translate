# PaperBridge → Notecraft 逐模块对照（从头比对）

> 依据：PaperBridge 源码 `C:/Users/THEST/AppData/Local/Temp/paperbridge-royhang/src`（commit 对应 v2.3.1 克隆）；
> 我们仓库 `G:/OCRPDF/flutter_ocr` 与 `G:/OCRPDF/notecraft_reader/app`。
> 约束：retain_* 模块（13 个文件）暂时封存，不删、不 import、不参与新管线；验收由用户做；不碰用户屏幕。

## 0. 结论一句话

PaperBridge 的核心不是某个 fitter 规则，而是**四件事的组合**：
1. 从内容流抽出带字体/颜色/坐标的 ShowOp（engine.ts）→ 自己分析版面得到**段落级 Block**（layout.ts）；
2. 以 Block 为翻译单位做计划（planPage）：`{vN}` 公式占位、`<sN>` 样式段、跨栏 `cont`、跨页 `incoming`、校验与修复；
3. 整页所有段落译完才排版（typeset.ts layoutParagraph + closeGaps）→ **单页译文 PDF 字节**（renderPlannedPage/renderSinglePage）；
4. 阅读器是同一滚动容器里逐页 `.page-row`：原文页 + 译文页同尺寸同 scale；译文页整页完成才显示，未完成只显示状态条；完成后画布 + textLayer（pdf.js canvas）。

我们之前把力全花在第 3 步的 fitter 细节和自绘栏上，跳过了第 1、2、4 步——所以译文碎、页面半成品、视图对不上。

## 1. 模块对照表

| 层 | PaperBridge（文件:行） | 我们现有 | 差距 / 要做 |
|---|---|---|---|
| 文本+图形抽取 | `src/pdfout/engine.ts`: ShowOp/PageTextModel（:15/:51）、readPageText（:1075）、removeShowOps（:1253）。解析内容流：字体/编码/宽度/颜色/变换/旋转/公式字体/线条(rules)/Form XObject | `flutter_ocr/lib/pdf/text_spans.dart`（878 行）：pdfium 逐词 span（bbox/size_pt）；PP-DocLayout 框另算；颜色靠后期采样页图 | 缺：每 span 的 baseline/字色/粗体/斜体/公式字体/旋转；线条规则；精确删字单位。短期可先用 span+采样色近似，但样式段（bold/color）做不了 perfect；列为 P2 |
| 版面分析 | `src/pdfout/layout.ts`（1405 行）：analyzePage（:651）、findGutters（:1292）。Block 字段：kind(13 种)/region/box/limit/size/pitch/indent/align/bold/color/order/translate/reason；Line 字段 ops/baseline/x0/x1/size/math/bold；region(figure/table/algorithm) | `flutter_ocr/lib/ocr/translate_block.dart` blocksFromSpans（:160，c261f81 已修段落合并）+ PP-DocLayout-S（23 类→BlockKind）；`TranslateBlock{id,page,kind,bboxPx,bboxPt,linesPt,sourceText,spanIds,translatedText,fontSizePt,lineHeightRatio}` | 缺：kind 对齐（PB 可译 title/heading/body/caption/footnote/label/cell/algo；我们只 title/text/caption/aside）；indent/pitch/align/bold/color；limit 区；公式/参考文献/作者/页眉页脚的保护规则；drop cap。P0 只做段落块+kind 对齐+可译集合 |
| 段落/行文本 | `src/pdf/paragraphs.ts`（502 行）：extractParagraphs（:410）、isTranslatable（:496）；`translatePdf.ts` joinLineTexts（:800） | `blocksFromSpans` 的行合并/缩进断段/`_joinSpanText`（c261f81，joinLineTexts 简化版） | 基本粒度已就位（Preface 页 40 块→9 段块，394 测试通过）。缺：段落列表给侧栏/Markdown、悬挂缩进/编号列表等边界。P0 可接受 |
| 计划（planPage） | `translatePdf.ts`: PageItem（:531）、buildJob（:191）、checkTranslation/checkItem（:482/:563）、linkPages（:628）跨栏 `cont`+跨页 `incoming`、splitJoined（:688）、PagePlan（:759）、planPage（:856）、displayParts（:952）、repairTranslations（:974） | 无对应层：`TranslateBlock` 直接进队列；`sourceText` 纯文本；无占位符/样式段；无跨栏跨页合并；无译后校验修复（只有 document_translator 里的 validator/glossary/QA） | **P0 核心**：建 `PagePlan/PageItem` 等价物：块→计划项、公式/数字占位、跨栏/跨页续句（同段送模型再切回）、`checkItem`（占位符/数字/长度校验）、失败重译、`displayParts` |
| 翻译执行 | `src/services/translate.ts`: translateBatch（:496）、segmentStream（:467）、parseBatchReplyPartial（:383）、cache（manual/exact/stale，:168-）、stallGuard/EmptyTranslationError；`fulltext.ts`: makeBatches（短段合批，~:533）、并发 ≤3、当前页优先、`onSegment` 逐段流式 | `flutter_ocr/lib/ocr/translate/translate_pipeline.dart`、`translate_runner.dart`、`batch_translate.dart`、`http_translation_provider.dart`、`glossary.dart`、`term_extraction/protection`、`translation_validator.dart`、`translation_qa.dart`；阅读器 `live_translate.dart`（185 行，batchSize 2，stream:false） | 缺：SSE 逐段流式（`onSegment`）、短段合批（我们现在 live 每批 2 块，碎且慢）、逐段缓存/manual 锁/stale 标记、占位符校验修复、当前页优先排序（现在只从 focusPage 顺序翻） |
| 排版（typeset） | `src/pdfout/typeset.ts`（323 行）：layoutParagraph（:198）、spaceMixed（:194）、breakLines（禁则/悬挂/长词拆）、三区尝试（box→limit→box）、scale 步长 .03（maxScale→minScale .6，minSize 4）、ascent .86/descent .24/slack .3、行距 pref=clamp(orig,1.22,1.6em)/minP=max(1.08em,min(1.15em,orig×scale))、justify、drop cap | `flutter_ocr/lib/ocr/translate/translated_layout.dart`（636 行）fitTextInto：spaceMixed、禁则/悬挂/空格 token/长词拆、room 高度模型、pref/minP 行距、两段字号搜索（软 85%/8pt，硬 minSize 4/minScale .6） | 已有大部分；缺 justify、drop cap、limit 区、首行缩进/悬挂、样式段/公式回填、缩放步进循环（我们是二分，结果等价） |
| 页排版产物+绘制 | `translatePdf.ts`: renderPlannedPage（:1223，按块删 ShowOp、逐行写 Tj + Tc/Tw、bold 描边、颜色、公式 reemit、下划线 rules）、closeGaps（:1421）、pageSpaceDiag、renderSinglePage（:1524，单页 PDF 给阅读器） | `page_render_plan.dart`（606 行）buildRenderPlan（fit + overflow 保留原文 + 面积优先 ink 碰撞守卫 + closeGaps + 页面边界 + 白涂 pad 收边）；`pdf_export.dart`（918 行）exportTranslatedPdf + renderTranslatedPagePdf（pdfium 导入单页→removeOriginalText 按涂白框删字→PdfTranslateExporter 盖白+真字）；无公式/样式/诊断 | P1：把 guard 作为偏差保留但要标注（PB 无跨块碰撞守卫）；补 styles/公式/诊断；删字单位、Tc/Tw justify 对齐 PB。单页 PDF 生成已有（离线实测 120KB、pdfium 抽出 1105 字） |
| 流式/状态 | `fulltext.ts`: Session（raw/meta/rendering/gen/pageStates/paraStates…）、`onSegment`→showParagraphs（面板逐段出现）、`maybeRenderPage`（全部段落有译文才 renderSinglePage）、`displayParts`；`store/reader.ts`: PageState{queued/running/done(bytes)/skipped/error,done,total}、ParaState{status,translation,manual,staleReason} | `live_translate.dart`: 每页 translatePdf(batchSize 2)，`onBlock` 逐块回调；`hybrid_main.dart`: `_onLiveBlock` 把块并入 `_transBlocks` 即重画整页；译文页是每块/每 rev 重生成 PDF（或回退画布）；store = 每书 JSON（blocks） | **P0 核心**：页级门槛+状态：页内段落不齐 → 只显示状态（排队/翻译中 x/y 段），不出半成品；段落级流式改为侧栏；页面只在整页齐后产出一次产物 |
| 阅读器视图 | `PdfView.tsx`: 单一滚动容器 `.page-row` 逐页：`PageView`（pdf.js canvas+textLayer）+ `TransPageView`（同 size/scale）；TransPageView（:709）：无 bytes 且未 skipped → `trans-status`（spinner + '翻译中 · done/total 段'）；有 bytes → `openPdf` → `drawPage`（canvas + textLayer）；scale 变化只重画既有页面 PDF；有 notes/ink/crop/search 叠加层 | `hybrid_main.dart` `_transWrapped`（对照 Row：左 stage pdfrx / 右 TranslatedDocColumn）；`translated_doc_column.dart`（813 行）：当前是「每页 pdfrx PdfViewer.data + 控制器镜像同步 + 每 rev 重生成」+ 旧 CustomPainter/Text 覆盖层回退；`translated_view_page.dart`（579 行） | **P1**：撤掉独立单页 PdfViewer+镜像同步那套；照 `.page-row`：原文/译文同尺寸同 scale 同一滚动容器；译文页整页完成才贴（画布），未完成只显示状态；选中/缩放视图逻辑后置（用户：不着急） |

（PB 额外能力不在本次范围：公式 OCR、PDF 导出对话框、搜索、笔记/墨迹层、EPUB；我们额外有：PP-DocLayout-S 模型版面、扫描页 OCR、颜色采样网格、EPUB、glossary/term extraction/QA、页面级碰撞守卫（属于偏离 PB 的增强，保留但记录）。）

## 2. 我们已有的、可保留的
- `translated_layout.dart` 的 fitter：禁则/悬挂/空格/长词拆/spaceMixed/高度行距模型（已按 typeset.ts 大端口径）；继续作为 `layoutParagraph` 的 Dart 版，后面补 justify/indent/styles/limit。
- `page_render_plan.dart`：白涂/行 placement/closeGaps（已按 PB closeGaps 移植，含 box/laid 高度口径 + ink 碰撞复验回退）。
- `pdf_export.dart`：`removeOriginalText`（按涂白框删原文字元素+保留块保护）、`PdfTranslateExporter`（真文字 + 字体子集 + Helvetica 拉丁拆分）、`renderTranslatedPagePdf`（单页译文 PDF）、导出链路。
- `translate_block.dart` 段落合并（c261f81 修复后）：Preface 页从 40 个 1–2 行碎块 → 9 个段块。
- 翻译 provider/队列/术语表/校验器/QA（需按 PB 的检查项补齐：占位符、数字保留、长度阈值）。
- 阅读器 pdfrx 原文页、页尺寸/缩放/滚动基础设施。

## 3. 封存的 retain
- `flutter_ocr/lib/ocr/translate/retain_*.dart`（13 文件）+ 对应测试：不删、不 import、新管线不依赖；作为只读参考封存（不参与构建路径）。
- 我们走的路线照 PaperBridge，不再用 retain 的整本引擎。

## 4. 分阶段实施（每步产物可离屏验证；界面由用户验收）

### P0-a 段落块（已完成：c261f81）
- 修 blocksFromSpans：跨栏守卫误伤同行词、同栏判据用整块横向范围（含首行缩进续行）、首行缩进断新段、joinLineTexts 连字符并词。
- 验收（离线）：真实 Preface 页 40 块 → 9 段块；394 tests 全过 + 2 回归。

### P0-b 计划层：PageItem/校验/跨栏跨页续句
- 新增（Dart）：`translate_plan.dart`
  - `PagePlan{items:[PageItem], skipped?, ...}`，`PageItem{block, text, cont?}`；`buildJob(block)`：数字/公式/单位保护成 `{vN}` 占位，样式区间 `<sN>`（先支持 bold/颜色/上标，做不了就跳过占位只做数字保留）。
  - `checkItem`：占位符数量、数字保留、空译文、长度异常（过长/过短比）；`repairTranslations`：不合格重译一次。
  - `linkContinuations`：同栏下一块若与上一块首行缩进/段落续写且上一块末尾无句末标点 → 合并成 `cont`；跨页同理 `incoming`；翻译后 `splitJoined`（标记优先，失败按源长比例在标点处切）。
- 验收（离线）：Preface 页左末段「…(1) Britain」+ 右顶「and France, (2)…」被合成一个 item（text 含 {v1} 分界），splitJoined 能切回两块。

### P0-b 进展（translate_plan.dart 已落地）
- 新增 `flutter_ocr/lib/ocr/translate/translate_plan.dart`（照 translatePdf.ts 移植）：`TranslateJob/TranslateItem/Continuation/Incoming/PagePlan/CheckResult`、`buildJob`、`checkTranslation/checkItem`（空/占位符/数字保留含 scaledForms·inWords·inChineseUnits/相同/中文缺失/过短/未配对标签清理）、`joinContinuations`（跨栏 cont + `{v<offset-1>}` 断栏标记）、`linkPages/incomingOwner/incomingTranslation`（跨页续句）、`splitJoined/displayParts`（按标记或按比例切回，占位符不切错边）、`repairTranslations`（不合格重译一次；identical 不重试）、`planBlocks`（kept/items + skipped）。
- 坐标：我们的 bboxPt 是 y 向下；PB 用户空间 y 向上，join/link 的 y 判据已翻转（B.y0 < A.y1 - size；页眉 box.y0 < top + 60）。
- 测试：`test/ocr/translate_plan_test.dart` 7 条全过。
- 已知差距：PB buildJob 的公式保护（{vN}）与 `<sN>` 样式段依赖 ShowOp 字体/斜体/TeX 信息，span 模型暂无 → formulas 为空、不产出样式段（P2 随 engine 样式抽取补齐）。

### P0-c 页级门槛与状态（替换逐块上屏）
- 数据：`PageState{status(queued|running|done|skipped|error), done, total, msg}`、`ParaState{status, translation}`（照 reader.ts:51-67）。
- 规则（照 fulltext.ts: maybeRenderPage）：`raw` 里该页任一可译 item 为空 → 不产出页排版、不上屏；整页齐 → 生成页产物一次（阅读器画布用的 placement 列表，或单页 PDF 字节）。
- 阅读器：译文栏整页未完成 → 状态条「翻译中 · x/y 段 / 排队中 / 跳过·显示原文」；完成 → 整页一次性画（不再逐块刷）。
- 流式：只在侧栏逐段显示（下一步 P1），页面不显示半成品。

- **P0-c 进展（已接线，待用户界面验收）**：
  - `flutter_ocr/lib/ocr/translate/translate_page_session.dart`：PageState/ParaState、maybeRenderPage（整页 item 齐才排版；incoming-only 需 incomingReady 否则 queued 0/1；空页/skipped）、showParagraphs、pageProgress、applyPlanTranslations。
  - `translate_page_runner.dart`：runPlannedPage（逐 item 翻译/缓存 → 门槛 → repair → 逐项再 checkItem（不合格清空保留原文，PB renderInFrame）→ apply → render；bytes 空 skipped / 异常 error；协作取消 shouldContinue；errors/onItemError/onState）。
  - `translate_plan.dart`：linkAroundPage（focus>0 也建 prev→page incoming）。
  - 阅读器 `live_translate.dart`：按页 spans→blocksFromSpans→planBlocks(+linkPages)→runPlannedPage（provider.translate；Isolate renderTranslatedPagePdf 不吞异常；_stop 协作取消；非取消基础设施失败 _failed 停止任务；onPageDone 只在 done）；`hybrid_main.dart` 订阅 onPageState（_pageBytes/_pageStatus/_pageEpoch）；`translated_doc_column.dart` 消费 pageBytes（done 且状态条为空才显示 PDF）+ 页级状态条（未 done 不显示碎片/旧缓存）+ pageEpoch 清内部缓存。
  - 测试：flutter_ocr `test/ocr` 430 passed / 17 skipped（含 plan/session/runner 单测）；reader `flutter analyze` 0 error、`flutter build windows --release -t lib/hybrid_main.dart` 成功。
  - 未做/后置：视图仍是 PageView 逐页（非 .page-row 单一滚动容器）；缩放/选中视图逻辑（用户：不着急）；P2 公式/样式、splitJoined 编号还原/标点/标签、repair 批量/cache、边注 nomenclature 待查；真实界面行为由用户验收。

### P1 视图按 PdfView.tsx 结构重做
- 撤掉 TranslatedDocColumn 里「每页 PdfViewer.data + 控制器镜像同步 + 每 rev 重生成 PDF」。
- 译文栏改为「一页一个页框」：原文页与译文页同尺寸、同 scale、同滚动容器（纵向连滚）；译文页整页完成时把排好的段落/白涂一次性贴到页画布（用现有页渲染 + Text 层或页 PDF 渲染），未完成只画状态。
- 选中/缩放：用自己的文字层（复用现有 SelectionArea/Text 层或 pdfium 页图+文字层）；用户说此项目不急，P2/P3 再打磨。

### P2/P3 排版细节补齐（按 PB 优先级）
- P2：`layoutParagraph` 补 limit 区、first-line indent/hanging、justify（Tc/Tw）、样式段/公式回填、drop cap；删字对齐 `removeShowOps` 的块级 id 口径（我们目前按涂白框删整元素，跨块行会靠 keepBoxes 保护）。
- P3：页内文字层选中/缩放与真 PDF 手感一致（页画布自己的 text layer / 命中测试）。

## 5. 验收口径（用户定）
- 界面：由用户在 Notecraft 阅读器里验收（不抢屏、不模拟键鼠）。
- 离屏（我可做）：真实 PDF 页面上的 span/block 粒度对比、translate_plan 单测（占位/校验/续句/切开）、页产物文本抽取（pdfium 抽真字符）、整套 flutter test、git diff。
