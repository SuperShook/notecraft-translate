# 待办 7 项 · 逐条查实（交给新窗口）

日期：2026-11-13 · 仓库：`H:\DSH workspace\notecraft-merge`

> **这份文件只做一件事**：把用户截图里那 7 项「还没做的事」逐条查清**具体指什么**，
> 附上代码位置与现状证据，让新窗口不必重新摸索。
>
> **本文件不改任何现有文件、不改任何代码。** 现有台账（`docs/READER-BUG-LEDGER.md`）、
> 交接（`docs/HANDOFF-*.md`）、任务板（`ai/TASKS.md`）都保持原样。
>
> 接手顺序：先读 `AGENTS.md`（§0 台账、§9 不确定先问、§10 AI 交接留痕）→ 再读本文件。

---

## 0. 一句话

7 项里：**1 项已有**（第 6）、**1 项是物理限制不是 bug**（第 5）、
**5 项待做**（1/2/3/4/7），其中第 4、7 项目前**没有可复现步骤**，动手前必须先要复现。

---

## 1. 判定简化 —— 待做（用户明确要求）

### 指什么
「这一点上压着哪些图 / 命中了哪张图」这件事，代码里**还有多套判据并存**，
用户要求收敛成一套（他原话：「一定要规范化，以后的类不能随便新建东西」「我不要堆屎山」）。

### 现状证据（已核实）
`app/lib/hybrid_main.dart` 里同时存在：

| 判据 | 位置 | 用途 |
|---|---|---|
| `_imgHitsAt(pane, page, paperPoint)` | :9795 | **唯一枚举**（笔记图 + 书内图） |
| `_singleHitAt(pane, page, kToPaper, local)` | :9886 | 取最上面一张（锁定优先） |
| `_imgHitsAtWithPdf(...)` | :10044 | PDF 版（在 `_imgHitsAt` 基础上补 pdfium 页内图） |
| `captureHitAt(regions, page, paper)` | :7529 | **旧路径**，仍在 `_rectHitOf` 里用 |
| `hitImageAt(...)` | :9154 | **旧路径**，仍在插图命中里用 |
| `epubImageHitAt(laid, paperPoint)` | :9846 | 书内图命中（被 `_imgHitsAt` 内部调用，合理） |

**问题**：`captureHitAt` 与 `hitImageAt` 是选择器出现之前的旧判据，
现在与 `_imgHitsAt` 并存 ⟹ 同一语义两个答案（正是台账 §A 与 R31 禁止的形态）。

### 下一步
1. 先读台账 **R31**（「同一语义出现两条以上路径就必须重写」）与 **§A**（高频误改模式）。
2. 把 `_rectHitOf` / `_imageHitAt` 改成只调 `_imgHitsAt`（或明确标注它们是"非图片选择器路径"的专用判据并写清边界）。
3. **动手前先跟用户确认范围**（AGENTS §9）：是"全部收敛"还是"只收敛图片选择这一条"。

---

## 2. 直接拖拽图片到其他页面（含触控）—— 待做

### 指什么
把一张图（插入图 / 截图）从**当前页拖到另一页**，松手后它归属新页。
用户早前明确记为待做，且要求**触控也要能用**。

### 现状证据（已核实）
- `app/lib/reader/paged/paged_capture_layer.dart` 里 **`crossPage` 零命中** ⟹ 没有跨页拖拽逻辑。
- 图片移动的几何计算是**单页内**的：
  ```dart
  // hybrid_main.dart:9189
  Rect? _imageMovedRect(ImageElement e, Offset delta, {required int pane, required int page}) {
    final ui.Size? ps = _imagePageSize(pane: pane, page: page);
    if (ps == null) return null;
    return translateRect(e.rect, delta, ps);   // 只在同一页的尺寸里平移
  }
  ```
- 提交走 `_commitImageMove` → `_MoveImageStep`，`pages` 只含 `element.page`（单页）。

### 下一步
1. 先定**跨页的判定**：拖出本页边界多少算"要换页"？松手落在哪一页？
2. 触控：`PagedCaptureLayer` 里 `PointerDeviceKind.touch` 目前 **0 处引用** ⟹ 触控路径要单独设计（现在触控基本不进截图/图片层）。
3. 需要新增一步撤销（跨页移动 = 改 page + rect，`_MoveImageStep` 的 `pages` 要含两页）。
4. **先跟用户确认交互**（AGENTS §9）：拖到页边缘是否自动翻页？还是必须两页同屏（连续视图）才能拖？

---

## 3. EPUB 列表高亮 bug —— 待做（缺复现）

### 指什么
笔记栏（左侧列表）里，**当前选中的那条笔记的高亮状态不对**。
用户多次提过，但**没有给出确切复现步骤**。

### 现状证据（已核实）
- 选中入口存在且只有一条：`_selectNoteRowFor(noteId)`（`hybrid_main.dart:15061`），
  它做三件事：设 `_notesSelId`、展开所有祖先、`_revealNoteRow` 滚动到可见。
- 台账 **R17** 记的是"图片笔记不联动笔记栏"，改法是 `onNoteSelect` → `_selectNoteRowFor` + `_revealNoteRow`，
  稳定版本 `1754af8` → `10f57de`。**这与本条不是同一个 bug**（R17 是"不联动"，本条是"高亮不对"）。

### 下一步（必须先要复现）
1. 问用户：是"选中了但不高亮"、"高亮了但选中的是另一条"、还是"高亮不消失"？
2. 加探针：`_selectNoteRowFor` 入口打 `noteId` + 调用栈；列表行 build 时打 `_notesSelId == rowId`。
3. 按 AGENTS §6：**先看日志再改代码**。

---

## 4. 弹窗笔迹 bug —— 待做（缺复现）

### 指什么
在看图窗 / 表格弹窗里涂鸦，笔迹有问题（位置错、丢失、或与页面墨迹冲突）。
用户提过但**没有给确切现象**。

### 现状证据（已核实）
弹窗涂鸦有三条独立接线，都走 `_commitImgInk` / `_commitTableInk`：

| 入口 | 位置 | 落点 |
|---|---|---|
| 插入图看图窗 | `hybrid_main.dart:7691` `onInk:` | `_commitImgInk(strokes, paperRect, ...)` |
| 表格弹窗（EPUB） | :8563 | `_commitTableInk(...)` |
| 表格弹窗（另一处） | :9571 | `_commitTableInk(...)` |
| 截图/页内图 | :9762 / :10439 | `_commitImgInk(...)` |

`_commitTableInk`（:8607）用 `table.x + contentOrigin.dx` 换算纸面矩形 ——
**contentOrigin 是历史踩坑点**（台账 R08 一类"坐标少加原点"）。

### 下一步（必须先要复现）
1. 问用户：是**表格弹窗**还是**看图窗**？笔迹是**位置偏**、**消失**、还是**盖住内容**？
2. 加探针：`_commitImgInk` / `_commitTableInk` 入口打 `paperRect` 与 `strokes.length`。
3. 注意台账 **§A A6**：坐标口径只认一个（纸面 pt），别在弹窗里再算一遍。

---

## 5. PDF 换主题「纸先变、界面后变」—— 物理限制，已告知（不是 bug）

### 指什么
切深/浅主题时，PDF 的**纸面**先变色，**界面（工具栏/侧栏）**后变色，两者不同步。

### 现状证据（已核实）
`docs/LESSONS-2026-11-09.md:160` 原文：

> **没修好的**：换主题「纸先变、界面后变」——pdfrx 重渲是异步的，
> **物理上无法与 Flutter 帧同步**。这是限制，不是 bug。

同一份文档还记了三个**已修**的相关问题（别重犯）：
- 换主题「半页半页替换」→ vendor `markAllImagesStale` 丢掉分块缓存（已修）
- 明亮模式下图片被压暗 → `dimImage && _dark`（已修）
- 三处原生崩溃（OverlayEntry 泄漏、dispose 里回传墨、setState 里同步控制器）（已修）

### 下一步
**不要修**。若用户再提，回答"这是 pdfrx 异步重渲的物理限制"，并指向上面那行原文。
唯一可能的缓解：主题切换时先盖一层同色遮罩再淡出 —— 但 `LESSONS` 里记过
"加全屏黑白 ColoredBox"被用户否掉（「还不如最开始的效果」），**不要重试**。

---

## 6. 图片笔记「加入笔记」按钮 —— 已有（不用做）

### 指什么
在看图窗里把"书里那张原图"登记成一条笔记（body 首行 `imgref:`），
之后能在笔记栏看到、能跳转，但**不可拖拽/缩放**（用户 2026-11-07 裁定）。

### 现状证据（已核实，功能完整）
- `app/lib/reader/img_viewer.dart`：`onAddNote` 参数（:306/:398）、传给 `ImgViewer`（:353/:433）、
  字段（:458）、`noteAdded` 控制按钮置灰（:306/:398/:459）。
- 宿主接线三处：
  - `hybrid_main.dart:7573` 截图类
  - :9769 `addNote: epubImgRefable ? ... : null`（EPUB 书内图，内联 data: 图不给按钮）
  - :10847 `addNote: () => _addNativeImageNote(...)`
- 台账 **R04**（插入图没有笔记时不出现在候选里）与 **R17**（图片笔记联动笔记栏）都已修。

### 下一步
**不用做**。若用户说"按钮没了"，先查 `nativeImagePathRefable(path)` 是否为 false
（内联 `data:` 图按设计不给按钮），以及 `findNativeImageNote` 是否已存在（已存在则置灰）。

---

## 7. 红梦 EPUB 图片位置错乱 —— 引擎已验证 OK，待复现

### 指什么
《红梦》（The Red Dream，EPUB）这本书里，**图片显示位置不对**（错位/跑到别处）。

### 现状证据（已核实）
- 这本书的存档目录存在：
  `demo/notecraft-demo/ink/local_The_Red_Dream__The_Chinese_Communist_Party_and_the_Financial_Deterioration_of_China__Carl_E._Walter___Z-Library_.epub/`
- 图片位置换算只有一处（正确形态）：
  ```dart
  // app/lib/reader/img_viewer.dart:45
  Rect epubImageRect(ImageItem item, {Offset contentOrigin = Offset.zero}) =>
      Rect.fromLTWH(item.x, item.y, item.width, item.height).shift(contentOrigin);
  ```
  **`ImageItem.x/y` 是正文区坐标，必须 `shift(contentOrigin)` 才是纸面坐标** ——
  这是历史踩坑点（台账 R08 一类）。所有调用点（:9619/:9756/:9848/:10356）都带了 `contentOrigin`。
- 台账里**没有**这条的条目 ⟹ 说明当时判断"引擎已验证 OK"，问题可能在**这本书的排版数据**或**特定图片**上。

### 下一步（必须先要复现）
1. 问用户：哪一页、哪张图、错成什么样（偏多少？跑到页外？叠在文字上？）。
2. 打开那本书，日志里找 `OPEN page=... natural=... box=... zoom=...`（`img_viewer.dart` 的 `imageOf` 会打）。
3. 若 `box` 与屏幕位置不符 ⟹ 排版数据问题（`ImageItem.width/height` 与 `naturalWidth/Height` 比例）；
   若 `box` 对但显示错 ⟹ 绘制层问题。

---

## 8. 附：这 7 项与现有文档的对应关系（别重复造）

| 本文件 | 现有文档里有没有 | 说明 |
|---|---|---|
| 1 判定简化 | 台账 R31 + §A（规矩），**无专门条目** | R31 是"不许打补丁"的总规矩 |
| 2 跨页拖图 | **无** | 全新 |
| 3 列表高亮 | 台账 R17 是**另一个** bug（不联动） | 本条缺复现 |
| 4 弹窗笔迹 | **无** | 本条缺复现 |
| 5 PDF 主题 | `docs/LESSONS-2026-11-09.md:160` | 已定性为物理限制 |
| 6 加入笔记 | 台账 R04 / R17 | 已实现 |
| 7 红梦图片位置 | **无** | 缺复现 |

现有待办类文件（**都没动**，供参考）：
`docs/TODO-20261110-open-bugs.md`（4 条：树根/倒数/联动/指示条）、
`docs/TODO-context-menu.md`（右键「只删笔记」）、
`docs/KNOWN-BUGS.md`（笔记树撤销、PDF 手柄）、
`docs/BACKLOG-ideas.md`（擦除/存档设想）、
`ai/TASKS.md`（T01–T04）。

---

## 9. 给新窗口的三条提醒

1. **先读 `AGENTS.md`**：§0（台账必读）、§9（不确定先问，别猜）、§10（提交要留 `ai/LEDGER.md`）。
2. **第 3、4、7 项没有复现步骤**，按 AGENTS §6「现象在屏幕上，判断依据必须在日志里」——
   先加探针、让用户复现、读日志，再改代码。**不要凭猜测动手。**
3. **第 5 项不要修**（物理限制）；**第 6 项不用做**（已有）。
