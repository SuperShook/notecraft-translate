# 译文视图方案（把译文做成阅读器里的“第二本真 PDF 书”，复用现有 PDF 书视图）

> 用户要求：译文画布要像真正的 PDF、和拆分视图那种差不多——有自己的视图状态、滚动条、选中弹浮窗、能记笔记摘录；同步滚动要跟随主窗口的视图状态（以主窗口为准），不能诡异。
> 结论先说：我上一步 S1 的「自写 ListView + 每页一个禁用缩放的 PdfViewer + 手算滚动同步」方向不对——它没有统一的文档视图状态，也没有滚动条/选中浮窗/笔记摘录，同步是近似的。正确做法是把译文接入**阅读器现有的 PDF 书视图栈**（拆分视图用的那一套），译文 = 阅读器里的第二本（活）PDF 书。

## 0. 核心思路（用户提法）：假装自己是 PDF —— PDF facade，让 pdfrx 把它当普通 PDF 书渲染

- 对，译文视图本质就是 pdfium/pdfrx 的画布；不需要自己写画布/列表/滚动，而是**把译文装成一份真正的 PDF 文档（虚拟译文 PDF）**，通过阅读器既有的 PDF 书入口交给 pdfrx —— 对 pdfrx 来说它就是一本普通 PDF，于是：画布、文字层、滚动条、缩放、选中浮窗、笔记/摘录、搜索、同步滚动全部是现成逻辑。
- 虚拟译文 PDF 的装配（pdfium 已导出这些符号，实测 pdfium.dll 有）：
  - FPDF_CreateNewDocument → 新建空文档；按原书页数与每页原页尺寸 FPDFPage_New 建 N 页（未 done 页 = 占位页：原页尺寸空白页或“挖空页”灰条页）。
  - 某页 done：把该页的单页译文 PDF 字节（PageState.done.bytes）用 FPDF_LoadMemDocument64 打开 → FPDF_ImportPages / FPDF_ImportPagesByIndex 把其页面导入到虚拟文档第 i 页（替换占位页）；未 done/skip/error 页保持占位页（skip=导入原页）。
  - FPDF_SaveAsCopy 导出整本字节（或保留内存文档用 PdfDocumentRefDirect 直接喂给 pdfrx）。
- 交给阅读器的方式：与普通 PDF 书完全同一条路 —— 一个 book slot 的 PdfViewer.data(bytes) / PdfDocumentRefDirect(doc)（阅读器 _pdfSlot 现在就支持这两种）；即“特殊翻译 PDF 模式”= 一个由 TranslatedBook 动态更新的虚拟 PDF 书槽。
- 更新：页 done → 替换虚拟文档该页 → 新 bytes/新 ref 给 pdfrx 重开（或整本重建，防抖合并）→ 用旧 controller.visibleRect 的中心页 + 缩放恢复视图状态（不跳页）。
- 与 PaperBridge 的对应：PB 是自绘 canvas per page（pdf.js 打开单页 bytes 画到 canvas）；我们的等价物 = 让 pdfium 渲染一份虚拟译文 PDF，pdfrx 当普通书显示。渲染逻辑零自写。
- 难点仍在装配/热更新/状态恢复（见 §3），不在画布。

## 1. 阅读器现有的 PDF 书视图栈（要复用的东西，全部现成）

- 每一格书（pane, col）有一个 slot key：_slotKey(pane, col) → 一个 PdfViewer 实例（_pdfSlot()：PdfViewer.data / PdfViewer.file / PdfDocumentRefDirect + _pdfSourceName），控制器 _pdfCtrls[slot]（PdfViewerController：滚动位置、缩放、可见区、页布局），每 slot 一份 PdfViewerParams（_pdfParamsFor，按 slot 缓存；含 pageOverlaysBuilder / onTextSelectionChange / 交互回调）。
- 滚动条：_pdfRail / PageScrollRail；连续滚动/单页/双页模式由 HostPdfLayoutStrategy（_viewMode/slot 分派）决定——这就是“自己的视图状态”。
- 选中与浮窗：PdfTextSelectionParams（pdfrx 原生文字层）+ onTextSelectionChange → SelectionToolbar 浮窗、PdfSelectionHandles、_pdfSyncMarkFromSelection。
- 笔记/摘录：PagedMark / PagedMarkPainter / 高亮层 / 摘录面板、_pagedMarkAt 等，全部按 (docId, pageIndex) 挂到书槽。
- 双书/拆分布局：阅读器已经支持把“另一本 PDF”放进拆分视图的格子里（旧路径 _openTranslatedView 把整本译文 PDF 当第二本书打开；旧 TranslatedViewPage 翻完整本再 pop 回译文 PDF 路径）。_pdfCtrls/_pdfViewSizes/_pdfParams 都是按 slot 分的，天然支持两本书各自独立视图状态。
- 同步滚动：阅读器已有 _pdfSyncing 守卫与 _mirror 式的“可见区归一化到页内中心+页内比例 → 目标 controller.calcMatrixForRect”机制（现在只在译文旧列里用）。正确同步 = 以主窗口（active pane，用户正在操作的那一格）的视图状态为准，单向（主→从），换格时互换角色；因为译文页与原页同尺寸，页号 + 页内纵向比例映射是恒等映射，可以精确同步。

## 2. 方案：译文成为一本“活的”多页 PDF 书（TranslatedBook）接入现有书视图

### 2.1 数据与文档装配（TranslatedBook）
- 输入：原书 pageCount、每页原页尺寸（pt）、以及 live_translate 逐页产出的 pageBytes（每页 done 的单页译文 PDF 字节）与 PageState 状态。
- 文档：一份**多页译文 PDF**（页数 = 原书页数，页面尺寸与原页一致）：
  - done 页：该页译文内容（把单页 pageBytes 的页面内容放进第 i 页）；
  - 未 done 页：占位页——按用户要求 = “挖空页”（原页尺寸空白页 + 可选逐行灰条/文字提示；用 pdfium 生成占位页，或最简先用空白页）；
  - skipped 页：原页内容（保留原文）或占位页 + 「保留原文」标记；error 页：占位 + 失败提示。
- 增量更新：某页 done → 替换该页（pdfium 文档页级替换/导入：FPDF_ImportPages 或整本重建）；其余页不动。
- 文档热更新给 pdfrx：以新的 PdfDocumentRef / sourceName 交给视图（或重建该 slot 的 PdfViewer），随后恢复视图状态：当前可见页 + 页内比例/缩放（用更新前 controller.visibleRect 中心页与 zoom 恢复；阅读器已有 _restorePdfDoc 类机制可借鉴）。
- 大纲/目录/搜索等可选后续再挂。

### 2.2 视图接入（复用 _pdfSlot 全套）
- 译文书占用一个书槽（拆分视图的第二格 / “译文”模式下的译文格）：走与原文完全相同的 _pdfSlot() 构建路径：同一个 PdfViewer（同尺寸同 scale）、同一个 _pdfParamsFor（pageOverlaysBuilder、onTextSelectionChange、交互回调）、同一个 _pdfCtrls[slot]、_pdfRail 滚动条、SelectionToolbar 浮窗、PagedMarkPainter 笔记/摘录层。
- 页级状态覆盖：在 pageOverlaysBuilder 里对未 done 页叠一层页内状态（挖空占位/排队中/翻译中 d/t 段/已暂停/失败+重试本页），参照 PB TransPageView 的 .trans-status（页框内而不是全局浮标）。
- 删除/停用自写的 TranslatedDocColumn 连续滚动列表（它只是临时轮子，没有统一视图状态/滚动条/浮窗/笔记）。

### 2.3 同步滚动（以主窗口的视图状态为准）
- 同步源 = 主窗口（active pane / 用户最后操作的一格）。主格 controller 可见区变化 → 归一化到「页号 + 页内纵向比例 + 缩放」→ 应用到译文书 controller（同一套 _mirror 计算，目标布局是整本多页文档的 pageLayouts[page]）；_pdfSyncing 防回环。
- 反过来用户拖译文格：把译文格设为主（或仅当译文是 active 时才向原书同步）。避免现在两边互推导致的抖动。
- 同步锁定开关沿用现有按钮/状态；关闭时各滚各的。

### 2.4 笔记/摘录/选中/浮窗
- 译文书有独立 docId（如 bookKey + '#trans#' + lang），笔记/摘录按 (docId, pageIndex) 存，与原书分开；选中即出现 SelectionToolbar 浮窗（pdfrx 原生文字层 + 阅读器选中链自动具备）；摘录/笔记绘制走 PagedMarkPainter（与原文同一套）。
- 这样“记笔记摘录”不是新做功能，而是免费得到。

### 2.5 数据流
- live_translate 页 done（PageState.done.bytes）→ TranslatedBook.setPage(page, bytes) → 更新多页文档 → 通知 view 刷新（保持视图状态）。
- 未完成/失败/暂停状态 → TranslatedBook.setStatus(page, state) → pageOverlaysBuilder 叠加页内状态/挖空。
- 页面完成时如果用户正在看该页：尽量原位刷新（替换文档后按旧可见页/比例恢复），不跳页、不丢缩放。

## 3. 难点与风险（先评估）
1. **pdfium 多页文档的增量替换 + pdfrx 热更新**：pdfrx 按 PdfDocumentRef/sourceName 缓存文档；更新页面需要新 ref/新 sourceName 或重建 PdfViewer。重建后恢复视图状态（页/缩放/选区）要实测。备选：每页 done 时整本重建 PDF 字节（540 页可能慢，需测/可合并多次更新防抖）；或维护内存 pdfium 文档并用 PdfDocumentRefDirect（但页面内容替换后 pdfrx 缓存会过期，仍需重建 ref）。
2. **占位页尺寸/内容**：占位页需与原页同尺寸（从原 PDF 页尺寸取）；挖空灰条/状态文字可用现有 pdfium 导出能力画（或先用空白页+overlay 文字）。
3. **笔记/摘录/选区**只对走 _pdfSlot 路径的书槽生效——译文书必须走同一路径（这正是方案的核心），不能再用自写 widget。
4. **同步方向性**：以主窗口/active pane 为准，_pdfSyncing 防回环；换 active pane 时源角色互换；缩放不同步时的策略（建议只同步页位置，缩放各管各或整体缩放同源）。
5. **性能/内存**：540 页整本多页 PDF 文档常驻（空白占位页很小）；每页 done 的替换/重建开销要压住（防抖合并；只重建变化页或延迟到可见/切页）。
6. **旧双轨**：旧 TranslatedViewPage（翻完整本→打开译文 PDF 第二本书）与新 TranslatedBook 活书要统一；旧路径最终撤掉。

## 4. 分步（建议顺序）
- **V1（接入验证，第一步）**：TranslatedBook 先做「整本多页译文 PDF（done 页=译文页，未 done=空白占位页）」→ 接到阅读器现有书槽（拆分第二格/译文格）走 _pdfSlot 全套 → 验证：连续滚动、滚动条、缩放、选中浮窗、笔记摘录都正常；页 done 后热更新文档并恢复视图状态不跳。
- **V2**：页内状态覆盖（挖空页/排队/翻译中 d/t 段/已暂停/失败+重试本页，照 PB trans-status）+ 同步滚动改为以主窗口视图状态为准（单向、_pdfSyncing 防回环）。
- **V3**：侧栏 ParallelPanel 复刻（按页分节、ParaStates 逐段流式/点击定位/重试/编辑；SSE onSegment）。
- **之后**：按评估表 S2（字体/颜色/线条抽取→公式 {vN}/<sN>）、S4（排版补齐）、S5/S6。

## 5. 需要先确认的点（动手前）
- 译文书放哪一格：拆分视图第二格（左右对照，与原文同窗口）还是现有“译文模式”单格？（建议：对照=原文格+译文格；译文模式=只显示译文格）
- 未 done 页的占位：空白页 + 页内状态文字，还是「挖空页」灰条？（你之前说要挖空状态；方案默认挖空页 + 页内小状态字）
- 同步滚动时缩放是否跟随：建议只同步页位置/页内比例，缩放各自独立（或同步整体缩放）；请定。
- 笔记/摘录是否译文与原书共享笔记（同一条高亮两本书都显示）还是各自独立（建议独立 docId）。
