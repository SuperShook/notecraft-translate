# PLAN · PDF 多段笔记的独立抓手（编辑态自绘）

> 给下一个接手 PDF 抓手的人。硬约束先读 `AGENTS.md`。本文件只讲这一件事：
> **一条笔记的多段（segments）要各自有一对抓手、各自能拖**；
> 新建选区仍然完全归 pdfrx，不许碰。

## 0. 为什么不能继续用 pdfrx 原生手柄（源码级结论，别再验证一遍）

- pdfrx 的选区模型是**单一 (A,B) 点对**：`pdf_viewer.dart:288 PdfTextSelectionPoint? _selA, _selB`。
  `setTextSelectionPointRange` 每次赋值都覆盖上一个范围 ⟹ 同时只有一条选区、一对原生手柄。
- 跨页选区可以两页各见一个手柄，但那是**同一条**选区的首尾，不是两条。
- 所以「多段各自有抓手」在原生手柄模型下无解，必须自绘编辑态。
  （这不是 pdfrx 的缺陷，是「手柄属于活动选区」的模型本身。）

## 1. 职责切分（关键决策，先认这个再写码）

| 事情 | 归谁 | 为什么 |
|---|---|---|
| 新建选区（拖蓝底、双击选词、跨页） | **pdfrx，保持现状** | 它的空白判定/吸行/跨页都对，用户明确交还过 |
| 编辑已有笔记（点笔记后的抓手拖动） | **我们自绘** | 原生只有一对且与选区色/清选区逻辑纠缠；自绘后一段一对、天然多段 |
| 落账 | `pagedMarkWithSegment`（已有） | 拖完只换这一页的段，别的页一字不动（paged_text_selection.dart:614） |

随之退役：`_pdfSetNativeRange` / `_pdfApplyRange` / `_selectPagedMark` 里的灌回分支
（「惰性态」）。退役放在**最后一步**，先让新路跑通。

## 2. 四条教训（上次自绘失败的全部原因，每一条都有已验证解法）

1. **拖动生命周期挂宿主**：`_pdfOnGlobalPointer`/`_pdfDragPointer` 已在
   `_HybridScreenState`（:3335 一带）——这就是「DOWN 后只有 1 条 move」的解法，别挪回控件。
2. **坐标只走 controller**：`globalToDocument` − 页面在 document 里的左上角
   （`calcRectForRectInsidePage(页首页尾点)`）。**永不捕获** `pageOverlaysBuilder` 的
   context——pdfrx 每帧换新 context，捕获即失效（症状：下标冻在同一个字）。
3. **指针走全局路由**：按下时 `GestureBinding.instance.pointerRouter.addGlobalRoute`，
   抬起/取消时摘。Listener 收不到出框的 move；GestureDetector 会被 pdfrx 挤掉。
4. **几何只用 pdfrx 那份**：`_pdfPageTexts`（loadStructuredText）的 charRects +
   `_pdfIndexAt`（先锁行再比横向）。不许混 `loadText()` 的原始下标——两套下标错位一格。

## 3. 改动清单（全在 hybrid_main.dart，预计 100–150 行）

现有 overlay 三层（pageOverlaysBuilder，:8239 一带）保持：
① PagedMarkPainter（落账标记）② PagedMarkHandlesPainter（抓手绘制）③ _PdfMarkLayer。

改法：

1. **③层升级为「命中+拖动」层**（现在的 _PdfMarkLayer 只做点选）：
   - `onPointerDown` 顺序：先 `pagedMarkHandleAt`（当前编辑标记**本页段**的抓手，
     用 `pagedMarkEdgeHandles(mark, page, k)`），命中 → 记 pointer、挂全局路由、
     `_pdfDragWhich` = start/end；未命中 → 走原来的标记点选（translucent 语义不变，
     空白照常落给 pdfrx）。
   - `move`（全局路由回调）→ `paperAt(global)` → `_pdfIndexAt` →
     **`pagedMarkWithSegment(mark, page, rects, text, from:, to:)` + setState**，
     实时改标记（①层跟着重画，拖动可见）。落账只在松手时按 NotesStore 现有防抖写盘。
   - 多段天然成立：`pagedMarkEdgeHandles` 本来就只取本页段（:428），一段一对。
2. **选中即预热**：点中标记时 `unawaited(_ensurePdfPageText(page))`（已有），拖动不等几何。
3. **退役**（最后）：删 `kUseNativePdfHandles` 分支、`_pdfSetNativeRange`/`_pdfApplyRange`、
   `_selectPagedMark` 的灌回、以及自绘 `_PdfHandleDot` 遗留（若已无引用）。
   `enableSelectionHandles` 保持 false——它只影响 pdfrx 自带手柄，与自绘无关。

## 4. 不许做的事

- 不改 `reader/paged/paged_text_selection.dart` 本体（EPUB 共用；PDF 侧适配它）。
- 不做「多条笔记同时可拖」（用户已明确不要；`_pagedSelectedMark` 保持单数）。
- 不动新建选区那条 pdfrx 链路（`onTextSelectionChange` → fragments → 落笔记）。
- vendor 不再打新补丁（现有两处：无条件 onPan*、触摸限定 hit-test，保持）。

## 5. 验收（真机）

1. 新建选区拖选/双击选词照旧（回归红线）。
2. 跨两页建一条笔记 → 两页各见一对抓手 → 各自拖互不影响 → 落账后重启仍在。
3. 同页多条笔记：点谁谁出抓手，另一条只剩静态标记。
4. 拖动中高亮实时跟随、松手落账；抓手处光标 grab/grabbing。
5. `flutter analyze` 无新错；`flutter test` 全量。
