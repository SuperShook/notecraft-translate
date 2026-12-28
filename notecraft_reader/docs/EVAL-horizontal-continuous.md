# 评估：水平连续视图（Horizontal Continuous）能不能加

> 用户 2026-11-15：「顺便看看水平连续视图这时候能不能加进来。GPT 说 pdfrx 本身就有。」

## 1. 结论先说

| 格式 | 可行性 | 依据 |
|---|---|---|
| **PDF** | ✅ **能，而且不难** | pdfrx 有 `layoutPages` 回调，官方文档就带水平布局示例（`vendor/pdfrx/lib/src/widgets/pdf_viewer_params.dart:139`） |
| **EPUB** | ⚠️ **要自己写** | 我们自己的 `PagedScrollStage` 只做**纵向**堆叠，横向连续要新增一条横轴 |

## 2. PDF 侧：pdfrx 确实已经支持（GPT 说的是对的）

```dart
// vendor/pdfrx/lib/src/widgets/pdf_viewer_params.dart:139（官方注释里的示例）
PdfViewerParams(
  layoutPages: (pages, params) {
    final height = pages.fold(0.0, (prev, p) => max(prev, p.height)) + params.margin * 2;
    final pageLayouts = <Rect>[];
    double x = params.margin;
    for (final page in pages) {
      pageLayouts.add(Rect.fromLTWH(x, (height - page.height) / 2, page.width, page.height));
      x += page.width + params.margin;
    }
    return PageLayout(pageLayouts: pageLayouts, documentSize: Size(x, height));
  },
)
```

**确认存在**：
- `PdfPageLayoutFunction = PdfPageLayout Function(List<PdfPage> pages, PdfViewerParams params)`；
- `layoutPages` 字段在 `PdfViewerParams` 里（第 159 行）；
- 注释明确写了 *"The following fragment is an example to layout pages **horizontally**"*。

**我们接进去要多大的改动**（估）：
1. `_pdfParamsFor()`（`hybrid_main.dart:21712`）加一个 `layoutPages` 分支 —— **约 25 行**；
2. 滚轮：pdfrx 的 `InteractiveViewer` 是 2D 平移（`Matrix4`），横向能拖；但**滚轮默认是纵向**，
   要接 `onWheelDelta` 把纵向滚轮转成横向 —— **约 15 行**；
3. 新增视图档位 `ReaderViewMode.scrollHorizontal`（枚举 + 工具条按钮 + 落盘）—— **约 20 行**。

**风险**：低。`layoutPages` 是官方支持的扩展点，不改 pdfrx 内部。

## 3. EPUB 侧：没有现成的，要自己做

我们的纵向连续是 `PagedScrollStage`（`paged_stage.dart`，1431 行）：
纸按 `pageStep` **纵向**堆叠，滚动轴是 `Axis.vertical`。

横向连续要新增：
1. 一个**横轴**的舞台（或给现有舞台加 `axis` 参数）；
2. `PageScrollRail` 要能横着画（现在只画右缘）；
3. 页号 ↔ 滚动偏移的换算改成横向；
4. 双书/拆分下每格各自的横轴状态。

**估**：**150–250 行**，且要动滚动/上报/落位那条链（那是阅读器最容易出 bug 的地方）。
**风险**：中。建议**先做 PDF 侧**（低风险），EPUB 侧等状态层彻底稳了再说。

## 4. 与「换组件」的关系

如果将来回 WebView（方案 B），EPUB 的横向连续**白送**（foliate-js 的 `paginator.js` 支持
`flow: paginated` + 横向翻页）。所以：

> **EPUB 横向连续先不做** —— 它正好是"换组件后免费得到"的东西；
> **PDF 横向连续现在可以做** —— 它不依赖任何引擎更换。

## 5. 建议的排期

| 顺序 | 事项 | 估时 | 风险 |
|---|---|---|---|
| 1 | PDF 横向连续（`layoutPages` + 滚轮转轴 + 新档位） | 半天 | 低 |
| 2 | EPUB 横向连续 | 1–2 天 | 中 |
| 3 | 或：等回 WebView 后白送 | — | — |
