# 翻译方案 v2：读完 PaperDuet 会话后重定

日期 2026-12-11。依据：session-458bf731 的 PaperDuet 解析（安装包静态分析 + 文档）、PageBridge 源码（.tmp/pb）、retain-pdf 源码（fit 规则）、OCRPDF 自己的产出字段、Notecraft 只读阅读。

## 1 PaperDuet 的实际做法（从会话核实，不是猜）

| 层 | 事实 | 证据来源 |
|---|---|---|
| 壳 | Tauri 2（Rust）+ 系统 WebView；React 19 前端 | 安装目录 + THIRD_PARTY_NOTICES |
| 渲染 | pdfjs-dist 6.4 把每页画成 canvas；pdf.worker / pdfText / glyphText 取文字与坐标 | 前端资源名 |
| 译文页 | UI 状态：原页图 + 盖住原文 + 原位叠加译文文字 | pdfText / glyphText + translate 资源 |
| 导出 | pdf-lib + @cantoo/pdf-lib + @napi-rs/canvas 生成真 PDF（译文 PDF、双语、带批注原 PDF、Markdown） | 依赖清单 + README |
| 版面 | Docling Heron + ONNX Runtime（RT-DETRv2 系），输出类别 + bbox | 第三方声明 |
| 翻译 | llama-server（llama.cpp b11821 GGUF，Vulkan）或 API；模型按需下载，0.8.15 译后释放内存 | llama/ 目录 + CHANGELOG |
| 编排 | 标题先译让侧栏先变；逐块流式渲染；双击插队 | README / CHANGELOG |
| 联动 | 原文块与译文块共享块 ID + 坐标，指一边另一边亮 | README 行为描述 |
| 质量 | 每块查公式、数字、句序，不过自动重试；每篇术语表 | README / CHANGELOG |
| 放不下 | 文案：按框的可用宽度反推字号与换行；表格单元格单行尽可能大；CHANGELOG 承认「译文更长时缩字号，极端情况溢出」 | CHANGELOG 0.8.13 |

一句话：看的时候是画布，存和导的时候才是真 PDF。这正是我们要走的形态 —— 而且它证明了可行。

## 2 我们拿到的信息：原生 vs OCR（说清楚，不再含糊）

| | 原生 PDF（pdfium/pdfrx）| 扫描 PDF（我们自己的 OCR）| EPUB（Notecraft 引擎）|
|---|---|---|---|
| 文本 | 有 | 有（rec，行级）| 有 |
| 框 | 有（字符框 / 行框）| 有：OcrBox.points 四边形（bbox 为外接矩形）| 有：TextItem 的 x/y/availW/height |
| 字号 | 有：FPDFText_GetFontSize；我们现有 span 还没取 | 无原生字号；只能由行框高估（我们写文字层正是 size = 行框高）| 有：TextItem 样式 |
| 字体族 / 粗体 / 颜色 | 有 API（GetFontInfo / flags / GetFillColor），未接 | 无 | 有 |
| 逐字框 | 有 | 不可靠（CTC 帧两次接进产品都更差，已加闸不用）| 有 |
| 结构 | 行；段落要启发式合并 | 行 + PP-DocLayout-S 的 23 类块（bbox/score/classId），表格公式不解析 | 段落/样式结构在 TextItem 里 |
| 置信度 | 无（1.0）| 有 score | 无 |

结论：扫描件进块模型没有问题（框、文本、估算字号），但给不了原生的样式（真实字号、字族、粗体、颜色）。所以契约的样式字段必须允许「有/无」两档。

## 3 文档契约：ReadingDocument（保存这件事的答案）

一次处理、写盘一份结构化文档；二次打开直接读它，不再 OCR/翻译；导出也从它来。

    ReadingDocument v1
      schema: 1
      source: { kind: pdf|epub|..., sha256, pageCount }
      languages: { from, to }
      pages: [{
        size: [w, h]
        blocks: [{
          id            "p0001-b0003"       稳定、跨原文/译文/导出共用
          kind          text|title|caption|table|formula|reference|...
          rect          [x, y, w, h]       页内坐标（pt 或 page units）
          sourceText
          translatedText
          status        pending|translated|failed(source_fallback)
          style         { fontFamily?, fontSize?, lineHeight?, align?, color?,
                          bold?, indent? }   原生才有的字段可为 null
          fidelity      native|ocr
          fit           { fontSize, lineHeight, lines, measuredH, overflow, tier }
          inlineMath?   [{ token, bbox }]   后续
        }]
      }]

- 放磁盘：与输出同目录一个文件（如 name.translated.json），原子写（已有 _writeAtomically 的思路）。
- 视图不再 OCR；导出不再翻译。

## 4 拟合器（这次把它定下来）

单位：pt。每个块独立算；输入 = 框 (W,H)、译文、style、fidelity；输出 = fit 并写进块。

### 4.1 初值 S0

- 原生：块内字符按字号加权中位数（PageBridge 的 _start_size），下限 5pt。
- OCR：行框高（四边竖边 |bl-tl|）换算 pt——和我们写文字层同一口径；多行块取中位。

### 4.2 阶梯（全部用 TextPainter 真实测量，不用估算公式）

用语：S 字号，L 行高倍数（TextPainter.height 的 multiplier），W 框宽。
Pref 档用 S0 与 L0（正文 1.25、标题按原）。

1. S=s0, L=L0 装得下 → tier=base。
2. 否则二分 S ∈ [S_soft, S0]，L=L0，取最大装得下的 S；S_soft = max(5, min(8, 0.85*S0))（PageBridge）。
   装下 → tier=shrink。
3. 否则再允许压行距到 L_floor：二分 S ∈ [S_hard, S_soft]，L=L_floor；
   L_floor = max(1.05, L0*0.85)（Flutter 行高倍数的地板，1.05 是我定的初值，待夹具校准）。
   S_hard = max(6.6, 0.55*S0)（借 retain-pdf 的 6.6~7.1 地板与约 45% 缩幅）。
   装下 → tier=shrink_leading。
4. 仍装不下 → tier=overflow，记录 overflow = measuredH − H（pt）。绘制时 clip 到框（PageBridge 语义：overflow never grows it），不越框、不压邻块。

二分 8 次或直到 ε<0.05pt。

### 4.3 特例

- **单行约束块**（表格单元格、标题）：只按宽定字号：S = min(S0, W/naturalW(S0)*S0)，再按上面地板夹；仍超宽 → overflow。
- 行首缩进：indent 按 S/S0 缩放传入（v2 再说）。
- 行内公式/图：v1 不支持，块标 unsupported，不缩字号。
- 栏对齐/多单元格对齐：v1 用左对齐 + 块对齐字段。不自动拉宽框（retain-pdf 有 cellLayouts/line_right_edges 的做法，属于「自适应框」，列进待办，不做 v1）。

### 4.4 为什么梯级而不是纯二分缩字号

- 先缩字号符合用户预期（字变小 vs 行变挤）。
- 行距不能无限压：压到 1.0 以下字会互相压住。
- 到底还是装不下，必须有一个确定的终态：不裁掉也不越界是做不到的，选「裁 + 标记」；与 PageBridge 一致，且 UI 能知道哪些块是 overflow。

### 4.5 测量一致性

TextPainter 的结果依赖字体族与回退字体。块里存 fontFamily；视图必须用同一个字体解析。
fit 在文档生成时算一次并写死；视图/导出只读不重算。若字体缺失要走重 fit（标 needsRefit）而不是默默换字体。

## 5 适配器（按功能拆，你说的）

| 适配器 | 功能 | 现状 |
|---|---|---|
| PDF 原生 | 取文字、框、字号/字族/粗体/颜色（pdfium API）；段落合并 | 现有 span 只有 text/bbox_px/conf；字号等待接 |
| PDF 扫描 | OCR det/cls/rec → 行框（quad）+ 文本；PP-DocLayout-S → 块类；字号=行框高；fit | 有（OCR 与版面已在跑）|
| EPUB | TextItem → 块（rect、样式）| 有（Notecraft 引擎只读）|
| 之后 | DOCX/HTML/MD → 转 HTML → 复用 EPUB 引擎排 → 块 | 未开始 |

## 6 视图

按你说的，之后和阅读器窗口聊。这里只留约束：
- 只读 ReadingDocument，不依赖 OCR/翻译模块。
- 块 ID 可点、可并排联动（PaperDuet 的做法：同一个 id 两边亮）。
- 覆盖（盖住原字）与并排（两个窗格）不冲突。
- 不碰 Notecraft 代码，直到和他们定好接缝。

## 7 下一步

1. 把 ReadingDocument 写成一个 Dart 数据类 + JSON 编解码（纯 Dart，无 Flutter 依赖）。
2. 拟合器：纯函数 + 注入 measure 回调，配 20 个真实块的 golden（PDF 与 EPUB 各半），校准 L_floor 等常数。
3. 适配器：先 PDF 扫描（我们有完整 OCR 链），再 EPUB，再 PDF 原生。
4. 视图与翻译编排后接。
