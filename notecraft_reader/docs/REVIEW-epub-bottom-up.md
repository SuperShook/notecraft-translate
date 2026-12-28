# EPUB 层底层审查（Standards / Spec 两轴）+ 为什么"页"是漏筛子

> 触发：用户 2026-11-13「从底层检查一遍，用 zh-code-review，我怀疑这个 epub 从底层就是烂的；
> 看看 epub 原生组件为什么不用，epub 没有原生分页吗？这个 epub 的页本身就是个漏筛子」。
>
> 审查对象：`app/lib/reader/paged/**`（约 12.6k 行）、`app/lib/reader/hybrid/**`（1.1k 行）、
> `app/lib/hybrid_main.dart` 中 EPUB 相关部分（约 23k 行的宿主）。
> Standards 依据：仓库 `AGENTS.md` §3「不要做增量持久化 / 不要把同一件事散落在各处」、
> §4「组件复用」、§6「调试纪律」+ Fowler 坏味道基线。
> Spec 依据：本仓库没有书面 spec，因此 Spec 轴按用户在本轮对话里下达的需求逐条比对。

---

## 一、Standards 轴

### S1（最严重）Shotgun Surgery：**"阅读位置"这一件事被 5 个写者、3 条保存路径、3 条还原路径分摊**

| 写者 | 位置 |
|---|---|
| 舞台上报 | `paged_stage.dart:672` `widget.onPage(pages.first)` |
| 宿主翻页 | `hybrid_main.dart:11924` `_setEpubPage(... + delta*step)` |
| 换视图档 | `hybrid_main.dart:18093/18140` 归零、`18405` `pagedReplacePanes` |
| 双书进出 | `hybrid_main.dart:2373` `_epubPages[dst] = _epubPages[src]` |
| 读档 | `hybrid_main.dart:3061` |

保存路径：`_flushViewState`（全量）、`_writePaneStateToStore`（按格）、`_scheduleViewStateSave`（防抖）；
还原路径：`_loadViewState`、`_applyStoredStateToPane`、`_epubJumpPaperY`（舞台侧落点）。
→ 今天修掉的 R35/R37/R40/R41 四条 bug，全部是这些路径之间"谁后写谁赢"。

**修法**：位置只允许一个 owner、一个写入入口、一条保存、一条还原（AGENTS §3 明文要求）。

### S2 Duplicated Code：同一语义两套实现（部分已合并）

- 缩放：`_scaleForBox`（PDF）与 `_pagedScaleIn`（EPUB）曾经各写一套，直到 R37 才统一口径；
- 偏移换算：`_jumpToCurrent` / 首帧落位 / `_reportRow` 三处手写同一公式，直到 R42 才收敛到
  `reader/epub/epub_viewport.dart`；
- 舞台：`PagedScrollStage`（连续）与 `PagedPageStage`（一屏）**两套滚动/翻页/上报**，语义重叠。

### S3 Divergent Change：`hybrid_main.dart` 23k 行

一个文件同时承担：启动/书架、EPUB 排版对接、PDF 对接、墨迹、标记、截图、笔记树、快捷键、
窗口主题、双书布局、状态持久化。**任何一处改动都可能波及阅读位置**（今天的双书修复每次都改到它）。

### S4 Primitive Obsession：位置是 4 个裸数组

`_pdfPages[4]`、`_epubPages[4]`、`_paneZoomMul[4]`、`_scaleFollowsFit[4]`、`_pdfDocAnchor[4]`、
`_epubAnchorY[4]` —— 语义是"每本书一个位置"，实现是"每槽 6 个平行数组"。
已经写了 `lib/reader/reading_state.dart`（R33），但**至今没有接线**。

### S5 Middle Man / Refused Bequest：舞台既是"渲染器"又是"位置权威"

舞台自己算页、自己跳页、自己上报页、还被宿主用 `jumpToken`/`jumpPaperY` 反向命令。
两边都能改位置 ⟹ 出现"程序性落位被当成用户滚动"（R40）、"布局变化被当成跳页"（R39）。

### S6 Mysterious Name

`_programmatic`、`_dualLayoutChanging`、`_epubJumpPaperY`、`_paneResetSuppressed`、`_keepPage`
—— 都是"为了压住某个 bug 而加的开关"，名字只描述了实现手法，不描述语义。

---

## 二、Spec 轴（按用户本轮下达的需求）

| # | 需求（用户原话） | 现状 |
|---|---|---|
| 1 | 开书回到上次位置，**不许往上多翻** | ❌ 仍在失准：存档已加 `epubAnchorY`，但实测写入 0.0 |
| 2 | 反复切书重开不回到第一页 | ⚠️ 修了时序（R41）与漂移（R40），仍偶发 |
| 3 | 进退双书 = 窗口压缩，比例/位置不变 | ⚠️ PDF 已稳（R38/R39），EPUB 靠固化倍率+GlobalKey 勉强成立 |
| 4 | 开书/进退双书不许闪 | ✅ 首帧落位（R36） |
| 5 | 翻页正常 | ✅ 但曾因守卫被吃掉（R35） |
| 6 | 页内位置与 PDF 同等精度 | ❌ PDF 存文档锚点所以准；EPUB 只到"页 + 页内 Y"，且 Y 目前不可靠 |

**结论（Spec）**：6 条里 2 条不达标，2 条勉强，原因全在 S1/S4/S5 —— 不是"某个 bug 没修"，是
**"页"这个概念的归属没定**。

---

## 三、为什么说"EPUB 的页本身就是漏筛子"

1. **EPUB 规范没有"页"**。reflowable EPUB 的内容是连续文本流；"页"是渲染器按当前视口宽度、
   字号、行距切出来的**派生结果**。规范里唯一接近"位置"的东西是 `CFI`（EPUB CFI 链接）。
2. 我们的实现里：`page = pageAt(offset)`，而 `offset` 又由 `zoom / fit / 几何` 决定 ⟹
   **几何一变，页就可能变**；任何"保存了页号再还原"的路径都必然踩边界。
3. 更糟的是"页"有 5 个写者（S1），每个都以为自己是权威。
4. 于是出现今天这一串：开书退一页（落位夹取差一像素→页-1）、双书跑页（几何变→页变）、
   重开回页顶（只存了页号）——**它们是同一个筛子的不同漏法**。

---

## 四、EPUB 有没有"原生分页"？—— 没有，但业界有事实标准

**规范层面**：EPUB 3 不定义分页（只有 `page-spread-*` 这类固定版式提示）。分页永远是渲染器的事。

**业界做法（全部同一条路）**：把 reflowable 内容放进浏览器，用 **CSS 多列**分页：

- **epub.js**（Readium 之外最常用的 JS 阅读引擎）：`column-count` + 固定容器宽度，翻页 = 整列平移；
  进度用 `locations`（按字符数生成的粗粒度映射）。
- **Readium**（Thorium / Kotlin / Swift 工具链）：同一思路，位置用 **Locator（href + locations）**，
  分页由 WebView 的 CSS 多列完成。
- **foliate-js**：同样基于 CSS 多列 + `cfi`。

**所以"原生"= 浏览器排版 + CSS 列**，语言/框架无关。我们**已经有 WebView2**（连续流那条路就是它，
`reader/hybrid/reader_bridge.dart` + `reader/hybrid/web_assets*.dart`）。

而我们现在走的是**自研 Flutter 排版器**（自己断行、自己算页、自己画纸）—— 等于自己当浏览器：
12.6k 行 + 上面所有漏点。

---

## 五、结论与建议

**A 路线（继续在自研排版器上修）**：每条漏点都能修，但成本是"每加一个功能就要在 5 个写者里同步"，
今天已经验证过：修好一个，另一条路径又漏。

**B 路线（分页交给 WebView2 + CSS 列，位置用 EPUB CFI/Locator）**：

- 好处："页"回到它该有的地位 —— **显示用的派生值**，真值是 `CFI/Locator`；
  几何变化、窗口缩放、双书都不会改变真值（Readium 的做法，也是你要的"和 PDF 一样"）；
- 代价：写 WebView 内的分页与选区桥（约 3–5k 行），并改写 ink/mark 层的位置换算；
- 可删：`paged_stage` 的排版部分、`paged_page_view`、自研断行调用。

**渐进路径（每步可独立验证）**：
1. 定义 `EpubLocator`（href + charOffset + 页内比例），把"页号"降级为显示值；
2. WebView2 内做只读分页原型（单栏/双栏、翻页、缩放），对比现在的观感；
3. 把墨迹/标记/截图层改为"按 Locator 定位"，跑通高亮与笔记；
4. 删除自研排版器，宿主只剩一个 `ReaderViewport` 给 PDF/EPUB 共用。

**如果暂时不走 B**：至少先做 S1/S4 —— 位置只留一个 owner、一个写入入口、一条保存、一条还原
（`reading_state.dart` 已在仓库里，接线即可）。这能把"漏点"从 5 个减到 1 个，
但不能消除"页是派生值"这个本质。

---

## 附：今天已验证的修复（供对照）

| 编号 | 内容 | 状态 |
|---|---|---|
| R36 | 舞台首帧落位（开书/进退双书不闪） | ✅ 日志 `ANCHOR-FIRST-FRAME` |
| R37 | 双书切换不写缩放；`_pagedScaleIn` 支持绝对档 | ✅ |
| R38 | 窗口变化不动矩阵（对齐 pdfrx 原生） | ✅ `VIEWSIZE ... (不动矩阵)` |
| R39 | pane 用 GlobalKey 搬家（ValueKey 只在同层匹配） | ✅ 进退双书零 JUMP |
| R40 | 程序性落位不上报页号 | ✅ 存档页号不再自减 |
| R41 | 读档在 build 之前 await（消灭竞速） | ✅ state-load 先于首帧 |
| R42 | 页内换算收敛到 `EpubViewport`（+6 单测） | ✅ |
| — | `epubAnchorY` 落盘 | ⚠️ 结构就位，实测值仍为 0.0 |
