# PaperBridge → Notecraft 整条链路逐项评估表

> 评估日期：本轮（P0-a/b/c 接线后）。PaperBridge 原库：C:/Users/THEST/AppData/Local/Temp/paperbridge-royhang（src/pdfout/engine.ts 1306 行、layout.ts 1405 行、typeset.ts 323 行、translatePdf.ts 1698 行；src/pdf/paragraphs.ts 502 行；src/services/translate.ts 689 行、fulltext.ts 1105 行；src/components/PdfView.tsx 893 行）。
> 我们：G:/OCRPDF/flutter_ocr（lib/ocr/translate_block.dart 1346 行；translate/ 下 27 个文件）、G:/OCRPDF/notecraft_reader/app/lib/translate_view/（live_translate.dart 429 行、translated_doc_column.dart 891 行、translated_view_page.dart 579 行、translation_store.dart 191 行）。
> 验证：flutter_ocr 全量 flutter test test/ocr = 430 passed / 17 skipped；reader flutter analyze（live_translate / translated_doc_column / hybrid_main）= 0 error；flutter build windows --release -t lib/hybrid_main.dart = 成功；pb-verifier（子智能体 api/gpt-6.1-sol）对每步做原库对照验收（它本机 Dart 3.13.5 跑不了 reader 构建，reader 侧为静态复核）。
> 难度口径：低 = 机械移植/少量胶水；中 = 需要适配/多处改动；高 = 需要新抽取层或较大重构。

## 一、总表（模块 / 现状 / 差距 / 难度 / 顺序）

| # | 层/模块 | PaperBridge 原库 | 我们对应 | 现状 | 差距 | 难度 | 顺序 |
|---|---|---|---|---|---|---|---|
| 1 | 字符/词级文本抽取 | engine.ts readPageText（ShowOp：字体/字号/颜色/斜体/矩阵/坐标） | flutter_ocr/pdf/text_spans.dart spansFromTextLayer（pdfium FPDFText_GetCharBox/GetText，dpi 200，词级 span + sizeHintPt） | 部分 | 只取文字+bbox+字号；无字体名/flags(粗/斜)、无填充/描边色、无矩阵/旋转、无上下标偏移、无页对象（规则线/图元） | 中 | S2 |
| 2 | 原文字删除（保留非文字对象） | talk: engine.ts removeShowOps（按块删 ShowOp，保留图形/公式/规则线） | pdf_export.dart removeOriginalText（按白涂框删字，keepBoxes 保护保留块） | 已做（近似） | 我们按 bbox 删字，PB 操作符级精准删 + 公式/规则线 reemit | 中 | S4 |
| 3 | 页面旋转/横向页 | engine.ts orientPage + layout frame | 无（page rotation 由 pdfium 处理显示） | 未做 | /Rotate 页/横向表排版框 | 低 | S6 |
| 4 | 行/段落/块分组 | layout.ts analyzePage（lines→paras，BULLET、indent/lastShort、bold/字号、gap 阈值、悬挂缩进、分栏） | translate_block.dart blocksFromSpans（行合并、首行缩进断段、bullet 另起、悬挂续行、不同行字号差>9% 断块、_joinSpanText 连字符并词、_orderSpans 局部栏） | 已做（几何近似） | 缺字体 bold/斜体、数学字体、规则线、区域 region 概念；字号判据 9% 近似 PB 7%+多条件 | 中 | S5（细化） |
| 5 | 目录页专用分段 | PB 无专用 ToC 特判（正文段落规则） | _tocBlocksOrNull（页码列检测、每条目录项一块、页码 kind=other、家具行 other） | 已做 | 页码尾并进 span 拆分、同栏配对、家具行已验收（p12 126 块=62+64） | 低 | 完成 |
| 6 | 栏/阅读顺序 | layout.ts findGutters + column()/before() | _orderSpans（gap 右缘聚类 + 同列约束 + 局部 y 区间 sep + columnId + 跨栏通栏行按 y 分节） | 已做（几何近似） | 非文字 region（表格/图/公式区）不参与分栏；横向多栏页未特测 | 中 | S5 |
| 7 | Block kind 分类 | 13 种（title/heading/body/caption/footnote/label/cell/algo/equation/reference/author/other…） | BlockKind 9 值 + blockKindOfLabel 映射（reference→other、table 整块、formula 整块） | 部分 | 无 label/cell/algo/author 细分；equation/formula 不识别不保护（等样式层） | 中 | S5 |
| 8 | 行文本拼接 | paragraphs.ts / translatePdf.ts joinLineTexts | _joinSpanText（连字符并词/复合词/Arabic digit GPT-4/CJK 空格规则） | 已做 | 已验 GPT-4、CJK；其余同 PB | 低 | 完成 |
| 9 | 计划：Job 构造 | translatePdf.ts buildJob（公式 {vN}、样式段 <sN>、small caps/上下标/数学字体识别、no words） | translate_plan.dart buildJob（空→no text、Unicode \p{L}<2→no words；formulas 空、无 <sN>） | 部分 | **公式保护/样式段未产出**（无字体/斜体/TeX 信息） | 高 | S2 |
| 10 | 校验 checkTranslation/checkItem | translatePdf.ts :482/:563（空、占位符缺失/重/未知、lenient 丢弃未知/重/可选项、数字保留 scaledForms/inWords/inChineseUnits、same、zh 无汉字、tooShort、标签清理；合并条目两半校验） | translate_plan.dart 同名函数（逐条移植 + 千分位 replaceAllMapped + 句号不吞数字 + 两半非空/占位符越界校验） | 已做 | checkItem 的 B 半带入 A 编号检查需公式启用后补 | 低 | 完成（除公式半） |
| 11 | 跨栏续句 | translatePdf.ts joinContinuations（body→右栏顶，{v(offset-1)} 标记，cont.offset） | joinContinuations（BlockKind.text、x0>=A.x1-size、y 翻转、缩进/START 词/_continues、总长<6000） | 已做 | 无 PB 的 A.region==text 概念；p19 已验证 p19_b4+p19_b5 合成带 {v0} 的 item | 低 | 完成 |
| 12 | 跨页续句/incoming | translatePdf.ts linkPages/incomingOwner/incomingTranslation（running head、label、equation barrier、size 差） | linkPages/incomingOwner/incomingTranslation + linkAroundPage（focus>0 也建 prev→page）+ PagePlan.orderOf + eqBetween formula 屏障 | 已做 | 公式屏障只在 BlockKind.formula；running head 用 top/shape 近似 | 低 | 完成 |
| 13 | 切回两半 | translatePdf.ts splitJoined（marker 可信/按比例窗口切/括号/词内不切/占位符不越界；B 侧编号 -offset 还原；标点移 A；balanceTags） | splitJoined（标记切+份额 0.6~ratio+(1-ratio)*0.4 + 占位符 sidesOk + 比例窗口 + 括号/词/数字不切；displayParts） | 部分 | 缺：B 侧 {vN} 还原为局部编号、断点后标点归 A、balanceTags（公式启用后一起） | 中 | S2 后 |
| 14 | 计划页装配 | translatePdf.ts planPage（blocks→items/kept、endsInReferences、skipped、withUnderscores、rules attach） | planBlocks（TRANSLATED_KINDS=title/text/caption/footnote/aside→items，其余 kept；空→skipped） | 部分 | 无 withUnderscores/rules/pitch/indent 等 Job 元数据；无 inReferences 状态；无 region | 中 | S5 |
| 15 | 重译/修复 | translatePdf.ts repairTranslations（按 (rule,hint) 分组批量 MAX 8/2400 字，PLACEHOLDER_RULE 注入，cache/bypass） | repairTranslations（逐条失败重译一次；retryHint 已实现；identical 不重试；runner 里 repair 后逐项再 checkItem） | 部分 | 无分组批量、无 PLACEHOLDER_RULE 注入、无 cache/bypass、hint 未接 provider.feedback | 中 | S3 |
| 16 | 翻译执行/流式 | services/translate.ts translateBatch(:496)/segmentStream(:467 SSE 逐段)/parseBatchReplyPartial(:383)/缓存 manual-exact-stale(:168-)、stallGuard；fulltext.ts 批次/并发≤3/当前页优先/onSegment | http_translation_provider.dart + batch_translate.dart + translate_runner.dart（batch=2 逐块）、translate_queue.dart、live_translate.dart 按页串行；runPlannedPage 逐 item 翻译 | 部分 | 无 SSE 段落级流式（侧栏逐段）；并发=1（PB ≤3）；无 manual/exact/stale 缓存语义（只有块 translatedText）；hint 未回传 | 中 | S3 |
| 17 | 术语/领域/QA | terms.ts/term_extraction + glossary + validator + QA | term_extraction.dart(310)/glossary.dart(54)/translation_validator.dart(175)/translation_qa.dart(181) | 已有（未接新页级 runner） | 新 runner/计划层校验与旧 validator/QA 未合并；术语未注入 item 翻译 | 中 | S3 |
| 18 | 页级门槛/状态 | fulltext.ts maybeRenderPage(:368-420)（items 空/ skipped/ raw 含空→return/ rendering/done 防重/repair/ incoming/ renderSinglePage/ bytes→done、失败→error）；reader.ts PageState/ParaState | translate_page_session.dart（PageState/ParaState、maybeRenderPage（incoming-only 需 incomingReady、queued 0/1、running 排版中）、showParagraphs、pageProgress、applyPlanTranslations）+ translate_page_runner.dart runPlannedPage（翻译/缓存/门槛/repair/逐项 checkItem/apply/render/skipped/error/cancel/errors/onItemError/onState） | 已做 | 运行中状态回调已有 onState；error 的 ParaState.error 字段已有但 UI 未消费；page 级并发无（PB 多页并发渲染） | 低 | 完成（除 UI 消费） |
| 19 | 排版 typeset | typeset.ts layoutParagraph(:198)/spaceMixed(:194)/breakLines（禁则/悬挂/长词拆）/三区 box→limit→box/scale .03/min .6/4pt/ascent.86/descent.24/slack.3/pitch pref/minP/justify/drop cap | translated_layout.dart（636 行，已移植禁则 NO_START/NO_END、行尾标点悬挂 0.5em、空格 token、长词拆、spaceMixed、高度行距模型、pitch pref/minP、minScale .6/4pt、二分档位） | 大部分 | 缺 justify（两端对齐）、drop cap、limit 第三区、indent/hanging 精调、样式段 <sN>、公式回填、bold 描边 | 中 | S4 |
| 20 | 页排版计划/绘制 | translatePdf.ts renderPlannedPage(:1223)/closeGaps(:1421)/renderSinglePage(:1524)/renderInFrame(:1277-1284 逐项再 checkItem，失败 kept) | page_render_plan.dart buildRenderPlan（fit + overflow 保留原文 + 面积优先 ink 碰撞守卫 + closeGaps 移植 + 页边界 + 白涂 pad）；pdf_export.dart renderTranslatedPagePdf（单页：removeOriginalText 按白涂删字→PdfTranslateExporter 嵌 simhei 子集写真文字） | 已做（近似） | 无公式/规则线 reemit、无粗体描边/颜色保留、无操作符级精确删字；renderInFrame 的逐项 keep 状态我们在 runner 做了（无效清空保留原文） | 中 | S4 |
| 21 | 译文产物 | 单页译文 PDF 字节（renderSinglePage） | renderTranslatedPagePdf（Isolate 里调用；已实测 324ms/120KB、pdfium 能抽出 1105 个真字符） | 已做 | 长文档整本导出/合并多页（旧 exportTranslatedPdf 仍在，新页级路径逐页字节未合并成整本 PDF） | 中 | S1（合页） |
| 22 | 阅读器视图 | PdfView.tsx：单一滚动容器 .page-row；PageView（pdf.js canvas+textLayer）/ TransPageView（同 size/scale）；未 done 只显示状态条；drawPage | translated_doc_column.dart（891 行）：目前 PageView 逐页 + pdfrx PdfViewer.data（done 页显示 bytes）+ 页级状态条 + pageBytes/pageStatus/pageEpoch；hybrid_main 订阅 onPageState 维护 _pageBytes/_pageStatus | 部分 | **非连续滚动单一容器（仍是逐页 PageView）；未借用阅读器现有 PDF 视图；同步锁定仅旧镜像逻辑**；侧栏 ParaState 流式未接；旧路径（非门槛模式 fallback）仍保留 | 中 | S1 |
| 23 | 阅读器旧路径/双轨 | PB 单一 PdfView | translated_view_page.dart（旧整本译文 PDF 打开为第二本书）+ translatePdf 旧链路 + 新页级链路并存 | 双轨 | 需统一到页级路径，撤旧整本链路/旧 fallback | 中 | S6 |
| 24 | 文案/错误/取消 | fulltext.ts abort/finally cleanup、error 文案 | live_translate：_stop 协作取消 shouldContinue、render 顶层 isolate helper 不吞异常、_failed 停止任务、onPageState 状态文案；已修 isolate/Timer 与 collected 门槛 | 已做 | UI 对 error/已暂停的完整文案与恢复按钮（重试页） | 低 | S3 |
| 25 | 测试/验收 | PB 自带 services/__tests__ 等 | flutter_ocr test/ocr 430 passed/17 skipped（translate_block/plan/session/runner/e2e 含真实 p12/p15/p19/p27）；reader analyze+build；pb-verifier 逐轮原库对照 | 已做 | 真实界面验收（用户）；540 页整本性能/内存；扫描页 OCR 路径；长文档多页合并 | 中 | S6 |

## 二、按顺序（S1→S6）建议排期

- **S1（立即，用户要求，最高优先）**：译文画布**借用阅读器现有 PDF 视图**做连续滚动 + 同步锁定。
  - 做法：把各页译文 bytes 合成为一份多页“译文 PDF”（未 done 页放空白/状态占位页），喂给阅读器现有 PDF 视图（原文栏同一套 pdfrx PdfViewer/控制器/双书同步锁定逻辑）；页 done 后替换该页并刷新。未 done 页显示状态条。
  - 对应上表 #22。#21 的合页能力是前提。
  - 难度：中。风险：多页译文 PDF 的增量更新/刷新与同步锁定镜像对接。
- **S2（样式抽取层，消除最大差距）**：绑定 pdfium 已导出的 API（实测 dll 有 FPDFText_GetFontInfo/GetFontSize/GetFillColor/GetStrokeColor/GetMatrix/GetCharAngle、FPDFPage_CountObjects/FPDFPageObj_GetType/FPDFPath_CountSegments/FPDFPageObj_GetStrokeColor）→ text_spans 增加 fontName/bold/italic/color/angle/上下标；FPDFPage 对象枚举 PATH 取规则线。随后：buildJob 产出公式 {vN} 与样式段 <sN>；splitJoined 的 B 侧编号还原/标点归 A/balanceTags；排版保留粗体/颜色/公式 reemit。对应 #1、#9、#13、#19、#20 的“样式/公式”部分。难度：高（抽取层）→ 中（各消费端）。
- **S3（翻译执行与修复补齐）**：repair 分组批量 + PLACEHOLDER_RULE 注入 + cache（manual/exact/stale）+ hint 回传 provider.feedback；SSE 段落级流式（侧栏 ParaState 逐段）；多页并发≤3；术语/领域/QA 接进页级 runner；失败页重试按钮/状态。对应 #14、#15、#16、#17、#24。难度：中。
- **S4（排版/绘制补齐）**：justify、drop cap、limit 第三区、indent/hanging、样式段解析、公式回填、粗体描边/颜色；removeShowOps 操作符级精准删字；整本多页译文 PDF 导出。对应 #2、#19、#20、#21。难度：中。
- **S5（版面分析细化）**：Block kind 细分类（label/cell/algo/author/equation/reference）、region/表格/图注区域处理、非文字对象参与分栏、旋转/横向页、字号判据对齐原库（7%+bold/背景/gutter）、p27 边注 nomenclature 确证（读原始 bold/字体或跑 PB analyzePage 实际输出）。对应 #4、#6、#7、#14。难度：中-高。
- **S6（收尾/统一/验证）**：旧 translatePdf 双轨清理统一到页级路径；540 页整本性能/内存验证；扫描页 OCR 路径回归；界面验收清单。对应 #3、#22 旧 fallback、#23、#25。难度：中。

## 三、已修缺陷（供参考，均有提交/单测）
- 目录 p12：页码并进 span 尾部拆分（合成页码 kind=other 障碍块防白涂盖页码）、家具行 other（xii Detailed Contents、Review Questions…）、每项一块（bullet 必开新条、悬挂续行、纵向大间距断开）。
- p19：Acknowledgments 标题吞正文（不同行字号差断块）、The feature boxes still 被拆（同行连续 peer 不看词距）、p19_b4+b5 跨栏 {v0} 合并。
- p27：局部栏分隔（gap 右缘聚类 + 局部 y 区间 + 同列 span 标注 col + group 同列约束 + 题号 marker 语义 atomic + linkAroundPage focus>0）；p27 163 spans→12 块；边注 6 行粒度列 P2 待查。
- 计划层：千分位数字 bug、句号吞数字、checkItem 两半校验、footnote/reference/no-words、eqBetween 公式屏障、Unicode \p{L} 字母计数。
- 页级：incoming-only 页 incomingReady 门槛、repair 后逐项再 checkItem（不合格保留原文）、errors/onItemError/onState、取消 rethrow、render 不吞异常、协作取消 shouldContinue、_failed 停止任务。
- 阅读器：isolate 顶层 renderPageBytesIsolated（不捕获 State/Timer）、collected 即进门槛模式、旧 bytes 不盖状态条、pageEpoch 清内部缓存、_onLiveBlock 进度-only 不 rev。
