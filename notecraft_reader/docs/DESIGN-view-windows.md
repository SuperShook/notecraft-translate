# 视窗逻辑设计：从「双书 2+2」到「N 书 / 独立窗口」

> 2026-12-18。用户要求：保持扩展性，将来可能做三本书、或把某个视图拉出来成独立窗口；
> 先审查当前双书/视图逻辑再定设计。本文只写**目标模型与迁移路线**，不改本轮已修的代码。

## 1. 现状（已核对）

- 布局真值：`_splitter`（`ViewSplitter`/`ViewSpec`，`app/lib/reader/hybrid/view_tree.dart`）。根最多 2 子项（两格），每格可再拆一个内层 splitter（2 栏）→ 最多 2×2=4 个视图。
- 槽位 = 布局位置：`slot = readerViewSlotIndexOf(pane, col) = pane*2+col`（`reader/view/view_mode.dart:124`），`kReaderViewSlots = 4`。
- 每视图一份状态：`_slots[4]`（`ReadingState`：page/pageAnchor/zoom/followsFit；`hybrid_main.dart:2016`），投影为 `_pdfPages/_epubPages/_paneZoomMul/_scaleFollowsFit/_pdfDocAnchor/_pdfPageAnchor/_epubAnchorY`（`_SlotList`，`:31316`）；另有 `_paneModes[4]`、`_pagedJumpTokens[4]`、`_epubJumpPaperY`（Map）。
- 每格：书 `_paneBooks[2]`、实例 `_pdfByPane[2]`/`_epubByPane[2]`、目录两份、最后操作栏 `_paneActiveCol[2]`、内拆比例。
- 全局（单窗口）：活动格 `_activePane`/`_dualBookActivePane`、根比例 `_splitRatio`、`_fit`、一份选区（`_sel/_pagedFragments/_pagedSelectedMark` 等）。
- 按书：笔记多根树、`_pagedMarksByBook`、墨迹、阅读位置档 `_readingStates[bookKey]`。

## 2. 为什么现在扩不动（阻碍点）

1. **固定长度数组到处都是**：`_paneBooks/_pdfByPane/_epubByPane/_surfaces` 长度 2；`_paneModes/_pagedJumpTokens/_slots` 长度 4；`_paneCount` 只回 1/2；`_activeColOf` 只懂 2×2；`_dualStage` 固定渲染 pane 0/1；`clamp(0,1)` 遍布。第三本书会被静默折进第二格。
2. **隐式「主书」上下文**：渲染与操作里仍有 `_book/_epubBook/_pdf/_book.isPdf/_epubPaged`（main book）。双书里换左格书时 `_book` 不更新、退出保留格时由 `_retirePaneIntoMain` 手工搬——多一本书时必然更多这种补丁。
3. **布局位置即状态身份**：槽号 = pane*2+col；拆分/退出/移动都要手工搬 4 槽、档、令牌、锚点（`_toggleDualBook`、`_retirePaneIntoMain`、`_enterSplit` ...）。加一层拆分或窗口，搬运矩阵再乘一层。
4. **一扇窗口写死在宿主 State 里**：选区/浮层/指针/键盘路由/比例全是 `_HybridScreenState` 字段；没有「窗口」对象，开第二扇只能复制宿主。
5. **书源生命周期没有统一拥有者**：PDF/EPUB 实例归格数组 + 主字段，换书/退出/关窗靠分支里各自 dispose（审查已确认漏释放路径）。独立窗口共享书源时必须有明确引用计数。

## 3. 目标模型（一视图一份，窗口只是树）

```
ReaderCore（进程级，全局共享）
  ├─ books / 文档源缓存（按 bookKey 引用计数）
  ├─ 笔记 · 标记 · 墨迹（按 bookKey 落盘）
  ├─ 阅读位置档（按 bookKey；是否按格分开由开关定）
  ├─ 全局设置
  └─ windows: List<WindowSession>

WindowSession（一扇顶层窗口；可停在同进程或独立 OS 窗口）
  ├─ root: ViewSplitter          // 任意 N 层；叶子只存 ViewId
  ├─ views: Map<ViewId, ViewSession>
  ├─ focusedViewId: ViewId?
  └─ 选定/浮窗/工具栏/指针状态（每窗口一份）

ViewSession（一个阅读视图；不再有 pane/col 概念）
  ├─ id: ViewId
  ├─ bookKey
  ├─ state: ReadingState          // page/pageAnchor/zoom/followsFit
  ├─ mode: ReaderViewMode
  ├─ jumpToken
  └─ source 引用（由 ReaderCore 持有与释放）
```

- 拆分一个视图 = 把叶子换成 `ViewSplitter([旧 ViewId, 新 ViewId])`；新视图按「复制整份 ViewSession」起步。
- 双书 = 两个叶子各指向不同 bookKey；三书 = 三个叶子；格内拆分 = 某个叶子再被拆。**没有特殊的「双书模式」**。
- 独立窗口 = 把一棵子树（含 ViewSession）从一扇窗口移到新 `WindowSession`；ViewId 不变，所以状态天然跟着走。
- 渲染函数只收 `ViewSession`，不读「当前格/主书」。

## 4. 状态归属表

| 状态 | 归属 | 说明 |
|---|---|---|
| 页号 · 页内锚 · 缩放 · 是否跟随适配 · 视图档 · 跳页令牌 | `ViewSession` | 每视图一份，唯一存储 |
| 文档实例（PdfBookSource/EpubBookSource） | `ReaderCore` 缓存 | 按 bookKey，多视图共享；引用计数释放 |
| 布局（谁和谁并排、方向、比例） | `WindowSession.root` | 只描述结构，不含阅读状态 |
| 焦点视图 | `WindowSession.focusedViewId` | 只用于输入路由 |
| 选区 / 编辑态 / 浮窗 | `WindowSession`（可带 viewId 归属） | 同一时刻一份 |
| 笔记 / 标记 / 墨迹 / 设置 / 书档 | `ReaderCore` | 按 bookKey，多窗口共享 |

## 5. 迁移路线（每步独立验收，不许跳步）

0. **当前双书缺陷先收口**（进行中）：按格/按槽取书、存档按书、模式切换只动目标槽、EPUB 跳转锚点按槽、内拆初始化与方向切换等（见审查清单）。
1. **ViewSession 对象化（不改 UI）**：引入 `ViewId` 与 `Map<ViewId, ViewSession>`；现有 `_slots/_paneModes/_paneBooks` 由它派生为兼容投影（照 `_SlotList` 的办法，旧写点先不动）。新增布局索引映射 `(pane,col) → ViewId`。验收：`view_snapshot_test` 等现行快照逐项一致 + 新增「操作 A 视图不改 B 视图」纯状态测试。
2. **树任意 N**：根 splitter 允许 N 子项；渲染改由树递归分发（每个叶子渲染 `ViewSession`），去掉 `_dualStage` 固定 0/1、`clamp(0,1)`、槽 = pane*2+col。验收：单书/单书拆分/双书/双书+内拆 四种布局行为逐项等价；加第 5 个视图不新增状态字段。
3. **书源缓存与引用计数**：`ReaderCore` 按 bookKey 管 `PdfBookSource/EpubBookSource`；换格/退出/关窗只按引用释放。验收：假书源 dispose 次数测试。
4. **WindowSession**：把焦点/选区/浮层/比例从 `_HybridScreenState` 抽出；先做「同进程第二窗口」（in-app 浮窗或第二个 Flutter 引擎），再接系统级独立窗口。验收：同一本书在多窗口打开/关闭，书档与笔记不丢不串。
5. **多窗口共享书档**：每 bookKey 单写者；窗口只读 + 变更通知。（本轮的书档格式：按书、默认按栏 0/1；设置开关打开时按槽 0..3，为将来多视图留好。）

## 6. 纪律（防止重演「双书反复失败」）

- 不许再加固定长度的槽数组（`List<...>[4]`）或 `pane*2+col` 的新算法；新代码经 `ViewSession`/`ViewId`。
- 渲染不得读隐式「当前」（`_book/_activePane/_activeColOf`）。
- 每个改动都要有「操作视图 A 后，视图 B 的 page/zoom/anchor/token 不变」的自动断言；四布局 × 四种格式组合。
- 树是唯一真值；派生字段（`_mode`/`_dualBook`/`_paneInnerMode`）只是兼容读法。

## 7. 本轮不做

- 不真正做三书/独立窗口 UI；不重构视窗树。本轮只落地：双书存档按书 + 「同书两格各记各的位置」开关（默认关）。
