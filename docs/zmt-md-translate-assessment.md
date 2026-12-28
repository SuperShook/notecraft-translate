# Zotero MD Translate（zmt，G:/OCRPDF/.tmp/zmt-repo）评估 —— 对我们有什么帮助

## 它是什么
- Zotero 7–10 的 PDF 全文翻译插件 + CLI：把论文 PDF 解析成结构块，翻译后写成「.zh.md」Markdown 附件，在 Zotero 阅读器右侧分屏对照阅读（KaTeX 公式、目录大纲、全文搜索、双向定位、本地 HTTP 给外部 Agent）。
- 解析：MinerU 云端 API（vlm / pipeline）或 **Zotero 自带 PDF.js 兜底**（本地提文本+坐标，双栏顺序重组）。翻译：17 家厂商预设 + SSE 流式（首字/空闲/总超时）+ 自动/小批量分批 + 上下文 + 内容筛选。
- 产物是 Markdown，**不做 PDF 原位排版**（它的卖点就是「不做 PDF→PDF，所以没有排版崩坏」）。

## 不能直接拿来用的部分（明确不学）
1. **PDF→Markdown 的路线**：我们是阅读器内原位覆盖译文页（保留原 PDF 版式），它是把论文抽成流式 Markdown。它避开了我们最难的原位排版（fit / L 形段落 / 碰撞），这部分它帮不上。
2. **它的 pdf.js 分块比我们的原生几何简单**：合并同基线（高度 0.5 容差），行内切段 `gap > max(24, 2.5×height)` 或「中线断口出现 ≥3 次后」用中线断口 `gap > max(0.016×页宽, height)`；段断：`gap > maxH×0.9` 或 `字体高差 > 中位×0.16` 或 标题后 ≤2 行 或 `standaloneLine` 或 `[N]` 起头。没有字体族、粗体、句末标点、run-in、悬挂编号、栏缝十字交叉等——**不要降级到它**。
3. **MinerU 是云服务**（要 token），我们已有本地 ONNX（PP-DocLayout/OCR），不引入。
4. OCR 扫描件它靠 MinerU 云端；本地 pdf.js 只支持原生。

## 值得借的（按价值排序）

### A. 文档级「翻译前结构重构」（documentRestructure.ts，Stage 3）——最值钱
- **`shouldMergeParagraphs` 的续接信号集**（比我们现在的 cont 条件全得多）：
  - 硬否决：下一块是结构性开头（章节/参考…）、上一块以句末标点结尾（含缩写判定）、冒号后接大写/项目符号。
  - 正信号：连字符断词 + 小写起头；本块以 `$` 行内公式 / 闭括号标点 / 引文号 `[12]` 开头；上一块有未闭合括号/方括号/`$`；上一块以逗号/分号/破折号/连接词/缩写结尾；上一块以小写英文词结尾（长度≥45 或下一块短且以 `,;:` 起）；CJK 未完句续接。
  - `mergeCrossPageText`：软连字符/复合词连字符回接、CJK 间不加空格、闭标点前不加空格。
- **跨页 + 同页跨栏合并**：跨页（next.page > merged.page）或同页（中间有被剥离的行 / 跳过浮动块 / `isTwoColumnWrap`：前块在左栏、后块在右栏且垂直不重叠）。
- **可越过浮动块**：`isFloatingIntervening` = figure_caption / table / 脚注（bbox y≥700 归一化）/ 图注样式的 text；最多跳过 6 块；合并后保留首块 id/page/bbox（跳转准），浮动块延后插回。
- → 对我们：`joinContinuations` 的配对条件可换成这套文本信号（我们现在只看几何：右栏 + 顶对齐 + 非句末）；跨页续段也应该并（我们目前以页为界），页面合并块后再翻成整页 PDF；L 形/绕侧栏的边界拆分（PB 栏规则）与它「按栏分桶」是同一结论。

### B. 翻译容错与分批（openaiTranslator.ts）——直接治「卡很久 / 突然一堆 / 断连」
- **三种超时**：first_byte / stream_idle / total_limit（默认 120s 级；总超时 = max(6×, 900s)）；SSE 流式持续吐字自动续期（防「长时间无响应最后断连」）。
- **失败拆批（核心）**：一批里只返回部分 / 输出被 token 上限截断（length）/ JSON 不完整（format）/ 超时 → **把剩余块一分为二递归重试**（`formatSplits ≤2`、`timeoutSplits ≤2`）；**已返回的块先落袋（salvage），只重试缺的**；每批最多 3 次缺块补译；最后仍缺 → 保留原文并报「补译后仍缺少 N 块」。
- **分批**：按 maxBatchChars 且 maxBatchBlocks（小批量 5500/16，自动 30000/128）。
- **上下文**：论文题名 + 期刊（主题词线索）+ 前 2 块的原文/译文尾部各 520 字 + 篇首标题/首段的术语参考。
- **自定义提示词**：`customSystemPrompt` 整段替换 或 `translationPrompt` 追加到默认规则后（我们是只追加）。
- **进度事件带 partialBlocks**（分批实时预览），并且封面页/页眉等被筛掉的块数会报出来。
- → 对我们：`_batchTranslateMissing` 要按状态分流（超时/截断/缺块）→ 拆半重试 + salvage；超时用三种；上下文按需（前 2 块译文尾部）；「卡 20 秒然后一大批」就不会再出现——每批都有首字/空闲超时，超时即拆半，不让整批干等。

### C. 内容筛选（ coverPage.ts / paperContent.ts）
- 声明式出版商封面页规则（IOPscience/ResearchGate/JSTOR/Taylor&Francis/HAL…）→ 第 0 页封面整页跳过（保持后续块页码零偏移）；
- `runningBlocks` 页眉页脚识别；`findRealReferencesStart`（避免 TOC 里的 “References” 字样误判；正文 References 之后不译）；
- `identifyPreserved`：公式/代码块原样保留不译；
- 未找到正文（全被筛掉）→ 明确报错而不是静默。
- → 对我们：我们已按 kind 跳过 header/footer/reference 等；还缺「封面页整页跳过」和「References 之后不译」；以及「全被筛掉要报错」。

### D. 对齐/定位（matcher.ts / pdfLocator.ts）——给悬停/跳转用
- `normalizeText`：NFKC、连字（ﬁ→fi）、连字符断行回接、小写、去标点；
- 打分：完全相同 1.0；包含关系 0.85–1.0；3-gram Dice；加上 **bbox 重叠率**（选区矩形 ∩ 块 bbox）；
- **四级定位**：① norm1000 bbox → viewBox（CropBox）换算 → 滚动+临时高亮；② 缺 bbox → 在目标页的 span 里按文本匹配；③ 默认第 0 页 → 前 N 页扫描高分匹配；④ 整页跳转兜底。
- **norm1000 坐标**（0..1000 整数比）存锚点，抗 DPI/缩放/旋转；有 `norm1000ToPdfRect(bbox, viewBox)` 逆变换（处理 CropBox 原点）。
- → 对我们：悬停对照现在是「派生句级映射」，可用文本归一化 + 3-gram + bbox 重叠把「原文选区 → 译文块/句」对得更准；也可以给译文块加「P.x」跳转。

### E. 其它小项
- **TOC 修复**（parseTocEntries / tocMatcher）：点线引导符、页码粘连（`Introduction2`）、多行断标题拼接、罗马/十进制/字母层级、按 3500 字分块翻译目录；我们 `_tocBlocksOrNull` 可对照。
- **解析缓存与翻译缓存分离**（MinerU 解析缓存：换模型/目标语言/提示词不重解析）→ 我们「回访已译页」应直接复用 store 的块/坐标，不重跑 layout+spans。
- **复制格式**（selectionCopy.ts：纯文字 vs Markdown，LaTeX→Unicode 上下标）——我们是 PDF 页图，暂用不上。

## 结论 / 建议顺序
1. **B（翻译容错拆批）优先**：直接对应当前「卡很久 / 断连丢整批 / 进度乱」；把我们 `_batchTranslateMissing` 加上首字/空闲/总超时 + 拆半重试 + salvage + 缺块补译（≤3 次）+ 上下文（题名/前 2 块尾部）。
2. **A（文档级续段）第二**：`shouldMergeParagraphs` 信号集替换 `joinContinuations` 的配对条件；跨页续段；浮块可跳过；保留首块 bbox。
3. **C 小补**：封面页跳过、References 后不译、全被筛掉要报错。
4. **D**：把悬停/定位换成「归一化文本 + 3-gram + bbox 重叠」打分 + norm1000 锚点（Tab 章节以后）。
5. 不学：PDF→MD 路线、它的 pdf.js 分块规则、MinerU 云服务。
