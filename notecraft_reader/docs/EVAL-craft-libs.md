# 评估：WordCraft / PdfCraft 能解决我们哪些问题

> 2026-11-15 · 用户：「这俩库 + readest + epub 分页库，可能就是解决我们大多数问题的最优解。」
> 本文只回答一件事：**我们的每个具体 bug，能不能用它们的逻辑/组件解决，怎么解决。**

## 0. 两个库是什么

| 库 | 语言 | 许可 | 规模 | 定位 |
|---|---|---|---|---|
| [WordCraft](https://github.com/storytold/wordcraft) | Rust | MIT + Apache-2.0 | `layout` 44.5k 行、`engine` 92.6k | 现代字处理器（Word 替代） |
| [PdfCraft](https://github.com/storytold/pdfcraft) | Rust | MIT + Apache-2.0 | 562k 行（`annot` 13.7k、`render` 38.5k、`ui-egui` 176k） | 现代 PDF 阅读/编辑 |

**都不能直接链接**（我们是 Dart/Flutter，它们是 Rust/egui）。价值在**逻辑与判据**，不在二进制。

## 1. 逐 bug 对照（这是本文的核心）

| 我们的问题 | 库里的对应实现 | 能解决吗 | 怎么抄 |
|---|---|---|---|
| **R11 蓝框选中态不立刻退出**（点别处只清 pin，蓝框要再点一下页面才退） | PdfCraft **9 层命中优先级**：`ToolArea < Text < Link < Comment < Field < Placed < Handle < Editor < Drag`（`ui-egui/src/canvas/page_cursor.rs:44`） | ✅ **能** | 把"点框外"变成**一次显式层判定**（`Handle` 层之上没有别的层），而不是散在 `_dismissIfOutside` 各处的 if。判据只一处 |
| **PDF 笔记跳转后手柄随机不出现**（单页模式概率大） | PdfCraft **选区自管**：`Span::Run{anchor,head}` + `line_rects()`，手柄自己画（`canvas/selection.rs`） | ✅ **能**（= `KNOWN-BUGS` 的"出路 B"） | 不再"喂数据给 pdfrx 求它出手柄"，改为**自己画描边+手柄**，拖动走自建命中。风险：要动 PDF 拖动链路 |
| **判定简化**（图片命中多套判据并存：`_imgHitsAt`/`_singleHitAt`/`_imgHitsAtWithPdf`/`captureHitAt`/`hitImageAt`） | 同上：**一个 `hit()` + 层序**，各工具只问它 | ✅ **能** | 收敛成一个 `hitAt(pane,page,point) → Hit{layer, owner}`；旧路径标注"非选择器专用"或删除 |
| **EPUB 书签跳转总跳歪** | PdfCraft 的 **Locator 模型**：位置 = (页, 页内偏移)，不是只有页号 | ✅ **能** | 存/取位置都带 `epubAnchorY`；跳转用 `EpubViewport.offsetFor(anchorPaperY)` 一次投影（我们已有该纯函数） |
| **双书互串页号** | PdfCraft `panes.rs`（641 行）：文档/编辑/撤销 = 会话级；滚动/缩放/选区 = 视图级；`Place{Main,Second}`；`active` = 最后点击的 pane | ✅ **能** | 已在 `exp/arch` 实验里抄（`ExpDoc`/`ExpView`） |
| **跨页拖图（含触控）** | PdfCraft `edit/src/images.rs`（2087 行）：移动/缩放/旋转 = 在 `Do` 外套 `q cm Q`，**不改图像数据** | 🔶 **思路可用** | 我们是笔记图不是 PDF 内嵌图，但"只改变换不改内容"同样适用；跨页 = 改 `page` + `rect`，撤销步要含两页 |
| **弹窗笔迹错位** | PdfCraft 的坐标纪律：纸面 pt 唯一口径 | 🔶 **只能抄纪律** | 台账 §A A6：坐标口径只认一个，弹窗里不许再算一遍 |
| **PDF 换主题「纸先变、界面后变」** | PdfCraft `render/reading.rs`：**渲染期换色**（`ColorReplacement`），图片/图案永不参与 | ⚠️ **部分** | 它能在渲染期换色是因为渲染器归它管；pdfrx 只给我们整页位图 ⟹ 我们只能做像素后处理。**这条已交给 GPT 做"等纸换完再统一过渡"** |
| **扫描 PDF 暗夜** | 同上（它只映射文字/线稿，扫描件整页是图 ⟹ 它也不反色） | ❌ **它也不行** | 我们要自己做 paper-tone 曲线（近白→纸色、近黑→字色、中间调不动） |
| **批注气球（页边 Balloons）** | **PdfCraft 没有**（它用右侧 Comments 列表）；**WordCraft 有**：`layout/src/balloons.rs`（231 行） | ✅ 已抄 | 常量 216/9/6/5/3/12/18 + 两遍避让 + 裁切/丢弃，已落地 13 条测试 |
| **高亮导出到 PDF** | PdfCraft `annot/create.rs`(646) + `appearance.rs`(1605)：生成 **appearance stream** | ✅ **能** | 只需 4 种（Highlight/Underline/StrikeOut/FreeText），估 400–600 行 Dart |
| **MCP 控制** | PdfCraft `automation/mcp.rs`(679)：JSON-RPC over stdio，Headless + Remote 两后端 | ✅ **能** | 把阅读器暴露成 MCP 工具（翻页/取文/高亮/查词） |
| **渲染卡顿/灰屏** | PdfCraft：分块渲染 `TILE=1024`、`TILE_THRESHOLD=4096`、**陈旧位图保留** `STALE_TAG`、预览跳过碎图、每 (page,kind,scale,tile) 看门狗、结果预算 32MB/32 条 | 🔶 **思路可用** | pdfrx 内部管渲染，我们只能抄"旧图先留着、新图到了再换"这条策略 |

## 2. 三条最值钱的纪律（比代码更值钱）

1. **判据只一处**：PdfCraft 的 `hit()` 是唯一入口，各工具只问它。我们的 `_imgHitsAt`/`captureHitAt`/`hitImageAt` 并存正是反面教材。
2. **层序显式**：9 层常量写死在一个数组里，谁在谁上面一目了然。我们的层序散在各处 `if`。
3. **位置带页内偏移**：`Locator{spineHref, cfi, x, y, progress}`。我们只存页号 ⟹ 书签跳歪、副格丢 Y。

## 3. EPUB 分页：该抄的是"伪分页投影层"，不是"把 EPUB 变 PDF"

用户 2026-11-15 的结论（我认同）：**EPUB 的"页"不是存储实体，而是由当前布局参数投影出来的结果。**

| 层 | 内容 | 我们现状 |
|---|---|---|
| 内容层 | spine / DOM / CFI | ✅ 有（`EpubBookSource`） |
| 布局层 | viewport/字号/行距/栏宽/单双页/方向 → 伪页 | ✅ 有（`laidOutAt`，但**纸固定 420×630**） |
| 状态层 | **存 Locator/CFI/章节内偏移，不存死页码** | ❌ **只存页号** ⟹ 书签跳歪的根因 |
| 缓存层 | 缓存键含宽高/字体/行距/spread/direction/theme | ⚠️ 部分 |
| 翻页层 | next/prev 走 location，不操作"第 N 页实体" | ❌ 现在直接改 `_epubPages[i]` |

**参照实现**：
- [epub.js](https://github.com/futurepress/epub.js)：`flow`(paginated/scrolled) / `layout`(reflowable/pre-paginated) / `spread`(none/always/auto) 三层分离；`Locations`/`cfiFromLocation` 用 CFI 做稳定锚点；`continuous` manager 预加载下一 section。
- [Readium CSS](https://readium.org/css/) + Kotlin Toolkit：`colWidth`/`colCount`/`colGap`/`pageGutter`/`flowSpacing`；`PaginationListener.onPageChanged(pageIndex, totalPages, locator)` —— **页状态由 Locator 驱动**。
- [Rito](https://github.com/Ringyuki/Rito)：Rust EPUB 引擎，自己做 fragment engine + pagination，每页降成设备显示列表。

**对我们的最小改造**（不重写引擎）：
1. 位置记忆从 `page:int` 改成 `Locator{page, anchorY, progress}`（`epubAnchorY` 已有，只是副格没用）；
2. 跳转一律走 `EpubViewport.offsetFor(anchorPaperY)` 一次投影（纯函数已有）；
3. 缓存键补上布局参数（字号/行距/纸宽/双页）。

## 4. 结论

- **能直接解决**：R11、PDF 手柄、判定简化、书签跳歪、双书互串、高亮导出、MCP —— 七项；
- **只能抄思路**：跨页拖图、渲染卡顿、弹窗笔迹；
- **它也不行**：扫描件暗夜（要自己做 paper-tone）；
- **已交给 GPT**：PDF 换主题过渡（用户明确要求"等纸换完再统一过渡"，不是大黑遮罩）。
