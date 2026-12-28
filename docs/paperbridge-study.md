# PaperBridge 读透笔记（照着抄的规格底稿）

> 原库：C:/Users/THEST/AppData/Local/Temp/paperbridge-royhang（TypeScript/Electron，MIT）。
> 目的：先把 PaperBridge 的管线与页面交互读透，再照它做；本文件每条都带原库文件:行号，作为搬运依据。
> 说明：本文件不用代码围栏，直接引用行号；涉及“我们”处指 G:/OCRPDF/flutter_ocr 与 notecraft_reader。

## 0. 一句话架构

原文 PDF 字节 → pdfium/json 打开 → engine.ts 读内容流得 ShowOp（每个字/词的字体/字号/颜色/矩阵/坐标）→ layout.ts analyzePage 得段落级 Block（13 种 kind、region、order、box/limit、size、pitch、indent、align、bold、color）→ translatePdf.ts planPage 生成 PagePlan{items: PageItem[]（每块一条）, kept} → services/translate.ts 批量/流式翻译（占位符校验、缓存、术语、并发≤3）→ services/fulltext.ts 管理 Session/PageState/ParaState，整页 items 齐才 maybeRenderPage → renderSinglePage 产出**单页**译文 PDF 字节 → PdfView.tsx 渲染：单一滚动容器里每页一行 .page-row（左原文 PageView、右译文 TransPageView，viewMode 三态），译文页只在可见且字节就绪时把该页 PDF 画到 canvas+textLayer，未完成只在页框内显示状态，skipped 显示原文。

## 1. 抽取层 engine.ts（1306 行）

- ShowOp（约 :15）：text、x、y、width、size、baseFont、color、trm（矩阵）、state（Tr 等）、rotated、wi（宽度）等；PageTextModel（:51）：ops、view、rotate、rules（矢量规则线）、images 等。
- readPageText（:1075）：取内容流操作符 → ShowOp 列表 + rules + view + rotate。
- removeShowOps（:1253）：生成新的内容流，**只删指定 ShowOp**，其它图形/线/图像保留；这是“译文页保留原页非文字元素”的关键。
- 其它：cmap.ts/glyphlist.ts/fonts.ts（字体度量/子集）、orient.ts（旋转/横向页 frame）、annotations.ts。
- 我们现状：用 pdfium FPDFText_GetCharBox/GetText 得词级 span（文字+bbox+字号），没有字体名/flags/颜色/矩阵/斜体/规则线；pdfium.dll 已导出 FPDFText_GetFontInfo/GetFontSize/GetFillColor/GetStrokeColor/GetMatrix/GetCharAngle、FPDFPage_CountObjects/FPDFPageObj_GetType/FPDFPath_CountSegments/FPDFPageObj_GetStrokeColor（实测，只是没绑）。

## 2. 版面分析 layout.ts（1405 行）

- Block 字段：kind（13 种：title/heading/body/caption/footnote/label/cell/algo/equation/reference/author/other）、region（text/figure/…）、box、limit、size、pitch、indent、align、bold、color、order、lines、ops、translate、reason。
- buildLines（:197 起）：按 baseline 排序（b.y 降序、a.x 升序）聚行；同 baseline 容差 0.3em；gap/minGap/weak/gutters 切分；dominantSize；非数学字体 anchor。
- analyzePage（:651）：lines → 段落判据：BULLET 行另起（不并入上段）、indent/lastShort（上段末行短且下一行缩进→新段）、bold/heading 识别、字号差、gap 阈值、悬挂缩进、跨栏。
- findGutters（:1292）：x 投影 bins；strict（≤rows*4%）/ relaxed（≤rows*35% 且两侧成对行）两档。
- column(l)（约 :979-1000）：按水平重叠长行（hOverlap）取同列池的中位 x0/x1；跨 gutter 的长行走 min/max（通栏）。
- before(a,b)（阅读顺序比较）：x 不重叠的列左先右；否则 y 上先下（对跨栏行有序上的不一致，通栏行需要按 y 分节处理）。
- 段落合并拦截（:1102-1104）：段落 union 与行 ≥50% 水平重叠时拦跨列合段；:1124-1128 段落起始判据。
- detectNomenclature（:535-561）：词条/释义同基线且 key 在 value 左侧 → 命名表；纵向堆叠同 x0 的不触发。
- 家具/页眉页脚/页码：furniture 收集（约 :665 起），running head 判据（同 shape 跨页重复或页顶 60pt 内）。
- 我们现状：blocksFromSpans 已移植几何版（行合并/缩进/bullet/悬挂/字号差 9%/局部栏/ToC/家具行）；缺 bold/斜体/数学字体/规则线/region/13 kind 细分。

## 3. 段落文本 paragraphs.ts（502 行）与 joinLineTexts

- joinLineTexts（translatePdf.ts:800 附近）：行尾连字符断词并回（下一词小写且非复合词去连字符；复合词与 GPT-|4 保留连字符不插空格）；其余用空格。
- extractParagraphs（:410）/isTranslatable（:496）：段落文本给面板/导出用。

## 4. 计划层 translatePdf.ts（1698 行）

- PageItem（:531）：{para, block, job, text, cont?}；Job：source/formulas/styles/size/pitch/indent/align/…；公式是 {vN} 占位，样式段是 <sN>。
- buildJob（:191）：按 ShowOp 字体/斜体/数学字体/TeX 识别公式 op（formulaOps）与上下标/小体大写，把公式抽成 {vN} 并保留原 op 坐标供回填；<sN> 标样式；去重空格；stripMarkup 后字母数 <2 → 返回 'no words'（:380-381）。
- checkTranslation（:482）：空→empty；占位符（缺失/重复/未知；lenient 丢未知与重复、optional 可缺）→placeholder；数字保留（numbersOf 独立数字，scaledForms 千分单位，inWords 中文数词，inChineseUnits 万字/亿字）→numbers；squash 同原文→identical；zh 无汉字→identical；tooShort→short（letters>5.3*(han+latin/3)）；未配对 <sN> 清理。
- checkItem（:563）：checkTranslation(item.text, itemFormulaCount, …)；有 cont 时 splitJoined 后校验两半：任一半空、a 半含 N>=marker、b 含 {v- → placeholder（formulas moved across the column / page break）。
- joinContinuations（:590-626）：body 块在栏底被切断 → 右栏顶部块：x0>=A.x1-size、y 向上判 B.y1>A.y0+size（我们 y 向下取反 B.y0<A.y1-size）、A 无句末标点、B indent<=size*0.5、非以 <sN> 开头、continues(a,b)：words(a)>=4 且（B 行数>=2 ? words(b)>=3 : 句末标点）且不以 STARTER 开头；总长<6000；合并 text=A {v offset-1} shifted B，cont={para,block,job,offset}。
- linkPages（:628）：prev 最后正文 + next 顶部正文（跳过 running head/label；heading 在中间不并；eqBetween 公式屏障（:647-654）；size 差<=10%；总长<=6000）→ prev 加 cont{crossPage:true}，next.items 移除该段并记 incoming{fromPage,owner,para,block,job}。
- incomingOwner/incomingTranslation（约 :700-740）：incomingTranslation = 从 prev 已校验译文 splitJoined 取第二半。
- splitJoined（:688）：按 {v(offset-1)} 标记切；标记可信（份额 fair、占位符 sidesOk）否则按原文长度比例在窗口内找切点（不切占位符/括号/拉丁词/数字内部，优先标点后）；PB 还应把断点后标点移 A、B 侧 {vN} 还原为局部编号、balanceTags（我们列为 P2）。
- PagePlan（:759）：pageIndex/skipped/items/kept/paragraphs/regions/endsInReferences/top/frame/incoming。
- displayParts（:952）：item 有 cont → checkItem(lenient) → splitJoined → 两段（item.para.id 与 cont.para.id 各一条）；否则单条。
- planPage（:856）：blocks 按 order；translate=false/非 TRANSLATED_KINDS（title/heading/body/caption/footnote/label/cell/algo）→ kept；withUnderscores 把 TeX 下划线规则变成 '_'；attachRules 把分数线/根号线挂到公式组；buildJob 失败→kept+reason；joinContinuations；全无可译 → skipped。
- repairTranslations（:974）：对 !ok 且 status!=identical 的项重试一次；按 (PLACEHOLDER_RULE,hint) 分组批量（MAX 8 条/2400 字）；hint 由 retryHint(status,source,count) 生成；重译仍失败也标回；cache 绕过。
- renderPlannedPage（:1223）/closeGaps（:1421）/renderSinglePage（:1524）：按块删原 ShowOp（removeShowOps），逐块排版（typeset layoutParagraph），逐行写 Tj + Tc/Tw（字距/词距），公式 op 回填（reemit），颜色/粗体描边保留，超界→kept+状态回传；closeGaps 把因缩字多出来的行距填回相邻块。
- renderInFrame（约 :1277-1284）：绘制每项前再 checkItem，失败 → status=check.status、kept++（该块保留原文，其它有效块照常画）。
- 我们现状：translate_plan.dart 已移植 9/10/11/12/13(部分)/14(部分)/15(部分)；缺公式/样式段与 splitJoined 的 PB 细节、repair 分组批量。

## 5. 翻译执行 translate.ts（689 行）与 fulltext.ts（1105 行）

### translate.ts
- provider 配置/实例（:22-49）；limiter：并发 ≤ min(3, settings.concurrency)（bulkSlots :109）。
- 术语：loadGlossary/relevantGlossary/glossaryBlock（:65-100）；snapshot / buildSystemPrompt（:128-154）。
- 缓存（约 :168 起）：manual（手改）、exact（原文+模型/术语指纹）、stale（原文同但术语变了 → 标 staleReason 重译）。
- translateBatch（:496）：一次一批（按 item_id 对账）；segmentStream（:467）：SSE 逐段解析，得到一段就 onSegment（段落级流式，只进侧栏）；parseBatchReplyPartial（:383）：解析不完整 JSON；stallGuard：长时间无输出兜底。
- 结果校验：用计划层 checkTranslation（占位符/数字等）。

### fulltext.ts
- Session：raw（每页 items 原文译文数组）、meta（manual/stale）、paraStates/paraStateById、pageStates、rendering、gen、incomingUsed、abort、paused/alive 等。
- getPlan（:196）：basePlan（planPage）→ prev/current/next 用 linkPages 链起来（PB :196-203：**同时** linkPages(prev,current) 与 linkPages(current,next)，因此任意 focus 页开始都有 incoming）。
- pageStates（PageState）：{status: queued|running|done|skipped|error, done, total, msg, bytes}；paraStates（ParaState）：{status, translation, manual?, staleReason?, error?}。
- rawFor/metaFor（:297/:306）：取该页每项 raw；显示/校验用。
- showParagraphs（:347）：把 items（校验/lenient 后）用 displayParts 切成段落级 ParaState(done, translation)（跨栏 item → 两条）。
- maybeRenderPage（:368-420）：items 空且无 incoming → skipped；plan.skipped → skipped(msg)；raw 任一空→return（不发布）；若 !force 且 rendering 或已 done→return；置 running；repairTranslations；若重试了发布新 ParaState；incoming=prev 译文；若 !raw.length && !incoming → queued{0,1}；renderSinglePage → bytes ? done : skipped('译文都无法安全排入版面，保留原文')；异常→error('排版失败：…')。
- hydrateSessionPageFromCache（:430）/hydratePageFromCache（:480）：无 API 先用缓存译文填充 ParaState 并渲染；cachedPageTranslations（:487）。
- makeBatches（:522）：短段合批；runFullText（:553）：调度循环——当前页优先、并发≤3、每批取 items、调 translateBatch/segmentStream、逐段 showParagraphs、整页齐→maybeRenderPage；paused 用 waitWhilePaused（:70）；abort；
- wakeNext（:336）：上一页译文更新（incoming 变了）→ 唤醒下一页重渲染；pauseFullText/resumeFullText/stopFullText（:702/:710/:719）；retryParagraph（:744）、getRawParagraphTranslation、locateDiagIssue（:806）、retryDiagIssue（:817）。

### 我们现状 vs PB
- 已有：计划层校验/两半校验/repair（逐条，无分组批量）/跨栏跨页；translate_page_session（PageState/ParaState/maybeRenderPage/showParagraphs/pageProgress/apply）；translate_page_runner（runPlannedPage 逐 item + 缓存命中 + 门槛 + repair + 逐项再 check + apply + render + skipped/error/cancel/errors/onState）。
- 缺：SSE 段落级流式（onSegment）、并发≤3、manual/exact/stale 缓存语义、hint 回传 provider.feedback、术语注入、按页+侧栏面板交互、wakeNext/incomingUsed 重发。
- 我们 runner 是逐页串行；缓存只有块 translatedText。

## 6. 阅读器 UI（PdfView.tsx 893 行 + ParallelPanel.tsx 498 行 + Reader.tsx 783 行）

### 布局（PdfView.tsx）
- 顶层 .viewer 是**单一滚动容器**；内部 .pages 里按页生成 .page-row（:403-460）。每行里：
  - viewMode !== 'translated' → PageView（原文页）
  - viewMode !== 'original' → TransPageView（译文页）
  - 即「对照」= 同一滚动容器同一行左右并排，**共用滚动**（天生同步，不需要两个滚动条互相镜像）；原文/译文各自同 size、同 scale。
- PageView：canvas + textLayer（pdf.js），可选文字；notes/inks/search/ParagraphLayer；缩放只重画（scale 变才重画）。
- TransPageView（:710-893）交互细节（重点，照抄对象）：
  - 用 observePage 做**可见性观察**：不可见就不 open/不 draw；离开视口就释放 page 与渲染。
  - 无 API 调用的缓存水合：可见且无 state → hydratePageFromCache(index)（:752-757）。
  - Effect A（:760）：只有当 visible && bytes 才 openPdf(bytes.slice())——**每页译文就是一份单页 PDF 字节**，可见时才解析；bytes 或 index 变才重开；scale 变不重开。
  - Effect B（:778）：visible && (bytes || showOriginal) 时 drawPage(page, scale, canvasHolder, textRef)；scale 变只重绘缓存页，不重新解析字节。
  - showOriginal = st?.status === 'skipped'：把**原文页**画上去（drawPage(pdf.getPage(index+1))），并显示 .trans-badge「{msg}，显示原文」。
  - 未完成（!bytes && !showOriginal）在**页框内**显示 .trans-status：
    - 没有 st（尚未开始）：paused&&running → '翻译已暂停'+按钮『继续翻译』(resumeFullText)；running → '排队中…'；否则 '尚未翻译 · 点击上方「全文翻译」'。
    - st.status running/queued：spinner + (st.msg ?? '翻译中 · done/total 段')。
    - st.status error：红字 st.msg ?? '翻译失败' + 非 running 时按钮『重试本页』(runFullText({from:index,to:index}))。
  - 就绪未画完：.page-loading 显示页码。
  - 译文页完成：canvas 绘制该页译文 PDF + textLayer（可选中/复制/搜索）。
  - 页面尺寸 w = floor(size.w*scale)，h = floor(size.h*scale)（与原文页同尺寸同 scale）。
- ParallelPanel.tsx（侧栏段落面板，:33-166）：
  - 顶部按钮：全文翻译 / 暂停-继续（pauseFullText/resumeFullText）/停止 / 译当前页（runFullText from..to）。
  - 按页分节 PageSection（:174 起）：页分隔「第 N 页」；可见页才 hydratePageFromCache；逐段列出 paraStates（段落级流式：每段独立状态/译文），点击段落滚动定位（:61 scrollTo offsetTop）；段落级错误/术语问题可「重试」「编辑」；诊断汇总条（issueCount/chips 过滤/重试全部/逐条定位与重试）。
  - paraStates 更新由 fulltext.ts 的 showParagraphs/publishParaStates 驱动（SSE 逐段到达即更新）。
- Reader.tsx（:90-140）：把 live 的 pageStates/paraStates/pageDiags 合并进阅读器 store，PdfView/ParallelPanel 订阅。

### 交互行为小结（要复刻的用户可见行为）
1. 单一滚动容器连续滚动；每页一行；对照=左右同尺寸同 scale 并排。
2. 译文页未完成：页框内显示状态（排队/翻译中 done/total 段/已暂停+继续/失败+重试本页），不出半成品；完成：整页真 PDF 画面（可选中/缩放）；skipped：显示原文+徽标。
3. 侧栏按页分节逐段流式列出译文；可点击定位、重试、编辑；带诊断。
4. 只有可见页才渲染；scale 变只重绘不重解析。
5. 暂停/继续/停止三个按钮（侧栏），错误页可单独重试。

### 我们现状（对照）
- 阅读器是左右两个独立列（原文 pdfrx PdfViewer / TranslatedDocColumn 自写 PageView 逐页），同步靠 mirror 逻辑；TranslatedDocColumn 目前：每页一个 pdfrx PdfViewer.data(bytes)，未 done 用「挖空页」（用户要求）或状态条，无侧栏段落面板，无逐段流式，无页内状态文案/重试按钮。
- 接下来按 PB 交互照抄：S1 画布：连续滚动（单一滚动容器内的逐页列）+ 每页译文 bytes 可见时才显示 + 未完成页按用户偏好显示挖空页（可叠加页内状态小字）+ skipped 显示原文+badge；借阅读器现有视图/同步滚动。S3：侧栏 ParallelPanel 复刻（按页分节/paraStates 流式/点击定位/重试）。S2/S4：样式抽取与排版补齐（见评估表）。
