# EPUB 与 PDF 全模块比对（显示 / 控件 / 操作）

> 2026-12-03。用户要求「从头按所有显示、控件等模块全部比对」，目标：**能一致的必须一致**。
> 结论分三档：`✅ 已一致` / `❗需对齐` / `➖语义不同（不该统一）`。

## 0. 两边模块清单（事实）

**PDF = pdfrx（`vendor/pdfrx/lib/src/widgets/`）**
`pdf_viewer.dart`（核心）、`interactive_viewer.dart`（改造版 IV：`scrollPhysics`/`onWheelDelta`/`boundaryMargin`）、
`scroll_interaction/`、`sizing/`（布局度量）、`zoom_steps/`、`pdf_page_links_overlay.dart`、`pdf_text_searcher.dart`、`pdf_viewer_scroll_thumb.dart`。

**EPUB = 自研（`lib/reader/paged/` + `lib/reader/epub/`）**
`paged_stage.dart`（连续 + 一屏两档）、`paged_page_view.dart`（页渲染）、`paged_text_selection.dart`（选区/手柄/标记）、
`paged_capture_layer.dart`（框选/截图）、`paged_ink_layer.dart`（墨迹）、`paged_mark_projection.dart`、`paged_press_logic.dart`、
`paged_selection.dart`、`text_anchor.dart`、`epub_viewport.dart`、`paged_picture_cache.dart`、`middle_pan.dart`、`pointer_policy.dart`。

## 1. 交互类（必须全部对齐 pdfrx）

| # | 能力 | PDF | EPUB | 结论 |
|---|---|---|---|---|
| 1 | 平移容器 | pdfrx `InteractiveViewer` | 连续档已换 `px_iv`；**一屏档是 `ScrollController+SingleChildScrollView`** | ❗一屏档换 `px_iv` |
| 2 | 惯性（**无吸附**，与 PDF 一致） | IV + `ScrollPhysics`，松手自由停 | 一屏档无 | ❗交给 physics，不手写；**不要加页吸附** |
| 3 | 边界 | `boundaryMargin` + `_adjustedBoundaryMargins` 自夹 | 连续 `zero`（硬停） | ❗抽同一夹取函数 |
| 4 | 滚轮 | IV `onWheelDelta` + `scrollByMouseWheel` | `PagedWheelAccumulator` 自写 | ❗删自写，用 IV |
| 5 | 捏合缩放 | IV scale（`scaleGestureSensitivity`） | 自写双指表 `_pagedPointers` + `_pagedPreview` | ❗改 IV scale；仅「倍率变化→重排」保留 |
| 6 | 中键平移 | `MiddlePan` → `translateByDouble` | `MiddlePan` → `_scroll.jumpTo` | ❗一屏档改矩阵 |
| 7 | 手势门控 | `panAllowedAt(g, kind)`（设备×位置） | `scrollEnabled && !frozenSel` | ❗统一成同一判据函数 |
| 8 | 双击缩放 | `zoom_steps/` | 无统一入口 | ❗接同一套 zoom step |
| 9 | 缩放上下限 | `minScale/maxScale` | `_zoomBy` 自夹 0.25–4.0 | ❗抽同一常量 |

## 2. 显示类

| # | 能力 | PDF | EPUB | 结论 |
|---|---|---|---|---|
| 10 | 页渲染 | pdfium 位图 | 自研排版（`paged_page_view`） | ➖引擎不同，无法统一 |
| 11 | 布局档位 | `sizing/` 单页/连续/双页 | `ReaderViewMode` + 自研布局 | ➖实现不同，但**档位语义必须一致**（已有 ViewState） |
| 12 | 滚动条 | `pdf_viewer_scroll_thumb` | `PageScrollRail`（共用组件） | ✅ 需确认 PDF 也走它 |
| 13 | 主题/反色 | 像素映射（未做，B-17） | `invertBlackWhiteColor` | ➖ 语义不同 |
| 14 | 图片 / 图注 | pdfrx 渲染 | `paged_picture_cache` | ➖ |
| 15 | 墨迹层 | `PagedInkLayer` | `PagedInkLayer` | ✅ 同一组件 |
| 16 | 标记 / 手柄 / 幽灵手柄 | `PagedMarkPainter` 等 | 同 | ✅ 同一组件（AGENTS §4） |
| 17 | 链接跳转 | `pdf_page_links_overlay` | `epub_links.dart` | ➖ 语义不同 |
| 18 | 搜索 | `pdf_text_searcher` | 无对应 | ❗EPUB 缺此模块，是否要补需产品决定 |

## 3. 文本选择（结构性差异，必须说明）

| PDF | EPUB |
|---|---|
| 选区由 pdfrx 内部维护，我们只喂 `setTextSelectionPointRange` | 选区完全自研（`paged_text_selection`） |
| 手柄由 pdfrx 原生绘制 | 手柄由 `PagedMarkHandlesPainter` 自绘 |
| 词/段选择由 pdfrx `selectWord` | 自研 `pagedWordAt` + `_clickRun` |

**这一块不可能统一**：EPUB 没有 pdfium，选区几何必须自算。能统一的是**上层语义**（点/双击/三击、手柄同出同退、浮窗行为），这些今天已一致。

## 4. 执行顺序（就 9 项 ❗，按风险从低到高）

1. 滚轮（4）与中键（6）：删自写，改 IV 通道；
2. 手势门控（7）与缩放上下限（9）：抽成与 `panAllowedAt` / pdfrx 同一常量；
3. 边界夹取（3）：抽 `pagedClampLikePdfrx`，连续档复用；
4. **一屏档换 `px_iv`（1、2）**：最后做，改动最大；
5. 捏合（5）：改为 IV scale，宿主只接「倍率变了→重排」；
6. 双击缩放（8）：接 pdfrx 的 zoom step；
7. 搜索（18）：先不做，等产品决定。

## 5. 验收

每一项改完：`flutter analyze` 0 error → 构建 → 部署 Surface → 你操作一次，与 PDF 逐项对比手感（甩、捏、滚、中键、双击、边界）。
## 6. 重要更正（2026-12-03）

**PDF 没有吸附**：pdfrx 的 IV 松手后自由停在任意位置，只有边界夹取 + 惯性。
因此「与 PDF 一致」= **EPUB 也不加吸附**，一屏档松手就停在原处，不要自动对齐页顶。
我此前把「吸附」写进目标，是错的。
