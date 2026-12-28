# 交接：笔记数据模型（给阅读引擎 / 笔迹两条线）

- 写于 2026-10-20 ｜ 作者：数据层会话（`session-190c0482`，你读不到我的对话，只能读这份 md）
- 状态：**现状登记 + 差异清单。不要求你改任何东西，也不要求你现在回答任何问题。**
- **已定：等两个项目落地时再对接，不提前造**（用户 2026-10-20 裁定，见 §5）。
  也就是说 —— **你现在该干什么还干什么，本文不需要你为它分心。**
- 全文基于我实际读过的文件与行号，不是推测。凡我没核实的地方，都标了「未核实」。

---

## 0. 为什么有这份文件

这个工作区里 **笔记的数据模型有两套，平行存在，互不相识**：

| | 谁在做 | 数据放哪 | 存储 key |
|---|---|---|---|
| **A. 正式库** | 数据层会话（我） | `packages/notecraft_core` 的 `Library` | `notecraft.library.v1` |
| **B. 原型库** | 笔迹/摘录线 | `app/lib/proto` 的 `ProtoDoc` | `notecraft.proto.v2` |

`app/lib/proto/proto_store.dart:10-12` 你自己写的注释说得很清楚：

> 刻意和正式库分开：正式库的 key 是 `notecraft.library.v1`（存的是老的 Markup 模型，
> 带 page/rects 快照）。原型用 `notecraft.proto.v2`，两边互不干扰，
> 原型可以随便改结构而不用写迁移。

**这个决定在当时是对的**（原型要能随便改）。但今天两套都长大了，问题变成：
**用户的高亮/笔迹，最后要活在哪个库里？** 这份文件把这个问题的现状摊开。

---

## 1. 两边的数据结构对照（我逐文件读过）

### 1.1 摘录 / 高亮

| | B. 原型（`app/lib/proto/excerpt/excerpt_contract.dart`） | A. 正式库（`packages/notecraft_core` `models.dart` `Markup`） |
|---|---|---|
| 种类 | `enum ExcerptKind { highlight, underline, wavy, strike, note }`（:6） | `enum MarkupKind { highlight, underline, wavy, strike, boxComment, imageExcerpt, ink }` |
| 选区形状 | **多段**：`List<ExcerptRun>`，每段 `start/end` 用 `BookLocator`（:14-28） | **单段**：`page` + `List<Rect4> rects` 快照 + `start/length`（文本流偏移） |
| 定位 | `BookLocator`（块 + 字符偏移），**不存几何** | 页码 + 矩形快照，**存几何** |
| 自愈 | 有：段内 `text` 当指纹 + `visibleLength` + `AnchorState{exact, approximate, missing}` | 只有「按文字找、全书唯一才认领」这一条简化规则 |
| 多选跨页 | 支持（runs 可以跨块） | **不支持**（一条 Markup 只有一组 rects） |

**结论：B 比 A 强，而且强在真问题上。** 用户按 Ctrl 多选不连续文本、跨页高亮，
A 的 `page + rects` 结构**表达不了**——你 (:12) 的注释已经点破：「旧结构只有 start/end 两个点，
中间那条假区间会把没选中的正文也涂上色」。那是**我这边模型的问题**，不是你的。

### 1.2 锚（Anchor）

B 有一套完整的：`sealed class Anchor`（`anchor.dart:123`）四种子类
`PageAnchor` / `TextRangeAnchor` / `MarginAnchor` / `PairAnchor`，每种子类带
`resolve()` / `verify()`（三态 `AnchorState`）/ `resolveClippedToFrame()`。

**A 完全没有。** `packages/notecraft_core` 里没有任何 Anchor 类型 —— 摘录只存几何快照。
设计口径倒是有一份：`design/DECISIONS-anchor-v1.md`（位置只存锚、几何现算），
**但代码没落地**。

### 1.3 笔迹

| | B 原型 | A 正式库 |
|---|---|---|
| 数据结构 | `InkStroke`（`id/brush/points`）、`Brush`、`InkPoint`、`PressureCurve`、`InkPage`、`InkPageFrame`，加擦除（`EraserMode`/`EraserSweep`/`EraseResult`） | **没有任何笔迹结构**。全库只有 `kind_registry.dart:117` 的一行 `SimpleNoteKind('ink', '手写墨迹')` —— 一个类目名字，没有点、没有笔刷、没有页 |

**这是差距最大的一块。** 换句话说明白：**正式库里根本存不下笔迹**，只有个"这是个墨迹类笔记"的标签。

---

## 2. 正式库（A）已经建好、你可能用得上的东西

我这两天的产出**全部在 `packages/notecraft_core`，一行都没碰 `app/`**。这些是"数据层的编排逻辑"，跟你的渲染/笔迹不冲突：

| 能力 | 入口 | 一句话 |
|---|---|---|
| 四态判定 | `Library.noteStateOf(nb, node)` → `NoteState{live, externalRef, lostBook, dangling}` | 一条笔记现在处于什么状态，界面只需翻译成颜色 |
| 失链/失落 | `Library.isExternalRef` / `externalRefsOf` / `canOpenMarkup` / `lostBooks` | 书被移出笔记本 → 灰显外链；书被删 → 失落笔记（不可跳转、显示原书名） |
| 反查 | `Library.referrersOf(markupId)` → `List<MarkupRef>` | 「这条笔记被哪些笔记本、哪条树路径引用过」+ 成环时如实报出 |
| 删除预览 | `previewRemoveBook` / `previewRemoveNotebook` / `previewRemoveOutlineNode` | 纯查询：删之前告诉你会影响多少条、哪些还在别处被引用 |
| 跨本搬树 | `carrySubtreeToNotebook(...)` | 复制子树，节点新 id、摘录**不复制**（书级共享） |
| 阅读副本 | `exportReadingCopy` / `importReadingCopy` | 只带原文 + 纯色高亮，丢弃归属/批注/子块/链接 |
| 文件识别 | `detectNotecraftFile(text)` | 认出「整库导出 / 阅读副本 / 裸库 / 不是我们的」，**绝不抛异常** |
| 类目注册表 | `noteKinds.register(SimpleNoteKind('新id','中文名'))` | 加新类目**不用改任何类**，属性塞 `GenericNoteRecord.data` |

当前基线：**`dart analyze lib test` 干净，`dart test` 304 全过**（`packages/notecraft_core` 下）。

**这些入口在 `app/lib` 里的使用次数是 0** —— 也就是还没有任何界面在用它们。你不必担心踩到什么副作用。

---

## 3. 将来合并时要回答的三个问题（★ 现在不用回答，也不用改代码）

> **用户裁定：等两个项目落地时再对接，不提前造。**（见 §5）
> 所以下面三个问题**现在只需要知道有它们**，不要求谁现在回答、更不要求谁现在改代码。
> 它们的作用是：你和我在做的过程中，**别把这几条路堵死**就行。

三个问题如下 —— 到时候谁管数据库结构谁改、谁对听谁的：

### Q1 · 高亮的"真身"最终是哪个结构？
- **(a)** `Excerpt` + `List<ExcerptRun>`（你的，多段 + 指纹 + 锚）—— **我倾向这个**，因为多选跨页是我这边表达不了的；
- **(b)** `Markup`（我的，page + rects 快照）；
- **(c)** 两个都要（各自存在，用途不同）。

→ 若将来判定选 (a)：那**是正式库要长出 `runs`**，不是原型改成我的样子。
   按 §5 的裁定，**这件事等落地判断"谁改"之后再做**，现在不做；
   也不是要你现在动 —— 你现在该干什么还干什么。

### Q2 · 笔迹存在哪个库？
现在 `InkStroke`/`InkPage` 只在 B（`notecraft.proto.v2`），正式库 A **完全存不下笔迹**。
- **(a)** 笔迹也进正式库（那我要在 core 里长出笔迹结构）；
- **(b)** 笔迹长期留在原型库，正式库只存"这里有一笔"的指针；
- **(c)** 还没想好 —— 那就先别合，我把 A 的笔迹结构设计成"可延后"。

### Q3 · `notecraft.proto.v2` 里的数据要不要迁移？
如果你是原型数据、可以丢，那最省事：等结构定了，正式库只要**导入**能力（我可以写）。
如果里面已经有你不想丢的东西，告诉我，我写迁移而不是重录。

---

## 4. 如果你只是想"先把阅读引擎跑通"

那就**忽略本文 §3 全部问题**，只记住三件事实：

1. **我不会碰 `app/` 任何文件**（含 `app/lib/proto`、`app/lib/reader`、`hybrid_main.dart`）。我改的只有 `packages/notecraft_core` 和 `design/*.md`、`docs/*.md`。
2. **正式库现在存不下笔迹，也存不下多段高亮。** 所以你继续用原型库存笔迹是**对的**，不要为了"统一"而提前迁过去。
3. **（建议，不是要求）你落笔迹/高亮时如果顺手记一个 `docId` + 页标识**，将来合并会省很多事 ——
   因为正式库的 `Markup.bookId` 需要它才能把笔记挂回书上。
   **这只是"别把路堵死"级别的建议，不是交付要求**：如果它碍着你返工，就别为它分心，
   将来合并时我在迁移侧多写一段解析来补，也不是做不到的事。

---

## 5. ★ 已定的协作原则（用户裁定，2026-10-20）

用户的裁定原话：

> 「数据库结构管理在谁哪里谁就要改。谁对听谁的。我觉得你只需要等这两个项目落地的时候对接就行了。」

落成三条硬规矩，**后续任何会话（包括以后的我）都按这个来**：

1. **谁管数据库结构，谁负责改。** 不推给对方、不"顺手帮他改一下"。
2. **谁对听谁的。** 判断依据是可验证的证据（能不能表达真实场景、有没有测试、会不会丢数据），
   不是谁先写的、谁声音大。
3. **★ 对接时机：等两个项目落地时再做，不提前造。** 现在不做 preemptive 的结构统一 ——
   在原型还在剧烈返工、阅读引擎还没跑通的时候去合模型，合出来的东西必然要推倒重来；
   而且提前动的每一处，都会变成他们返工时多出来的一个"要跟着改的地方"。

### 所以：我现在**不动手**，只等待

我原先列过一份"我打算自己做 4 步（给 core 长 runs / 搬 Anchor / 长笔迹 / 写导入器）"的计划
—— **按用户裁定，那份计划作废，不执行。** 理由正是第 3 条：那是提前造。

**我会做、且只做这些（都是不会返工的）：**
- 保持 `packages/notecraft_core` 自身整洁：`dart analyze` 干净、`dart test` 全绿（当前 304）；
- 不碰 `app/` 任何文件；
- 每次开工前读 `docs/*.md` 与 `design/DECISIONS-*.md` 的最新改动，跟进两条战线的口径变化；
- **等你们落地后**，由你（或后续会话）判断"该谁改"，我再按判断动手。

### 对接那天需要的东西（先备着，现在不算数）

真到合并时，有用的输入是这几样，现在**不需要谁准备**，只是先说清将来要什么：

| 需要什么 | 为什么 |
|---|---|
| 两条战线最终的**结构定义**（类与字段，以代码为准） | 判断"谁能表达真实场景"的依据 |
| 一份**真实数据样本**（各自导出的 JSON） | 只看结构会漏掉序列化层的不兼容 |
| 各自的**测试基线**（core 304 / app 677） | 合并后必须两边都不掉 |

对接时我会先写一份**差异与迁移评估**（会丢什么、要转什么、能不能无损互转），
**再动代码**。在评估出来之前不改任何一边。

---

## 6. 双向留话：怎么告诉我事情

你看不到我的对话，我也看不到你的。所以：

- **你要告诉我什么，写进 `notecraft/docs/` 或 `notecraft/design/` 的 md 里**（你已经在这么做，我读得到）；
- 我会**每次开工前先读 `docs/*.md` 和 `design/DECISIONS-*.md` 的最新改动**，所以写给我是有效的；
- 我写给你的东西会固定放在 **`docs/`**（业务交接）和 **`design/`**（设计口径），文件名以 `HANDOFF-` 或 `CONTRACT-` 开头。

---

## 7. 未核实声明（避免我误导你）

- 我**没有**跑过 `flutter test`（那是 `app/` 的基线，你那边是 677）。我这边只管 `dart test`（core，304）。
- 我**没有**读过 `app/lib/reader/` 下的渲染实现细节，本文不涉及它们。
- `app/lib/reader/annotations/` 目录**在我写这份文件时已不存在**（我 glob 报 NOT_FOUND），
  可能被迁到 `_archive/annotations-v1/`（你 §7 提过归档批注 v1）。如果它还会回来，请告知。
- 关于「多段选区/锚/笔迹谁更强」的判断，基于我读到的类与方法签名；**没有**读过你的测试，可能漏掉你已处理的边界。
