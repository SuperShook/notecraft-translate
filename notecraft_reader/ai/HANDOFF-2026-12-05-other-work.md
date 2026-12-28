# 交接单 · 2026-12-05 · 非滚动类工作（接手窗口先读这一页）

> 立单人：lead（本窗口继续处理 PDF 手指滚动/惯性 bug，不再分心其他任务）
> 本文件只交接**与滚动无关**的待办。滚动 bug 的现状、证据、无效结论见
> `ai/HANDOFF-PDF-SCROLL.md`，那个文件**不要**在本窗口的队列里动。

## 0. 接手前必读（按顺序）

1. `docs/READER-BUG-LEDGER.md` §A（高频误改模式）+ §E（提交自检清单）
2. `ai/PROTOCOL.md`
3. `ai/LEDGER.md` 最后 5 条
4. 本文件

## 1. 硬约束（违反会直接造成损失）

- 入口**永远**是 `app/lib/hybrid_main.dart`，构建 `flutter build windows --release -t lib/hybrid_main.dart`
- **不许** `flutter clean`；改 `lib/**/*.dart` 后**先 touch mtime** 再构建
- 构建必须后台跑 + 日志重定向，前台管道捕获会挂住
- 构建前只按路径 `*notecraft-reader*` 过滤杀进程；**绝不碰** `H:\nc\lab`
- 不删 `ai/LEDGER.md` / 台账旧条目，只追加
- 任何**不确定的需求点先问用户**，不许猜着改（用户 2026-11-10 立的硬规矩）

## 2. 可接的活（按「能否自动完成」排序）

### T01 · EPUB 页内位置精度收尾 —— 需要真机操作，**不可自动完成**

- 输入：`docs/READER-BUG-LEDGER.md` R36/R40/R41/R42、`docs/REVIEW-epub-bottom-up.md` 第三节、
  `app/lib/reader/epub/epub_viewport.dart`
- 动作：真机「滚到页中间 → 关软件 → 重开」，连续 5 次记录是否落在同一行；失准则查
  `state-load` / `ANCHOR-FIRST-FRAME` / `JUMP` 三行日志，判定是「存错」还是「落错」
- 验收：5 次重开首行一致；`flutter test` 全绿
- 阻塞点：**必须有用户手动开关软件配合**，接手窗口先向用户要这一轮操作，不要自己伪造

### T02 · 双书右格选书菜单 —— 需要设计裁决，**改代码前必须批准**

- 输入：`app/lib/hybrid_main.dart` `_pickSecondBook()`（当前 `PICK-SECOND auto=…`）、
  `docs/HANDOFF-dual-book-postmortem.md`
- 已知根因：`showMenu` / `PopupMenuButton` 的 barrier 会盖住整个左工具栏，
  这是一连串「双书按钮点不动」的来源
- 方向：`OverlayPortal` + 自管点击外部关闭，或侧边抽屉；选完走 `_loadBookIntoPane(1, book)`
- 验收：菜单开着时左工具栏双书按钮仍可点；选书后右格换书；右键菜单不遮挡
- 阻塞点：**实现方案要用户挑**（OverlayPortal vs 抽屉），属于产品/交互裁决

### T03 · 诊断开关清理 —— 可自动完成，但**必须等滚动 bug 收口后再做**

- 现状：`hybrid_main.dart` 现存 `NC_BARE` / `NC_NO_GATE` / `NC_NO_PDF_OVERLAYS` /
  `NC_PDF_OVERLAY_HALF` / `NC_RECORD` / `NC_TRACE_PDF_PAGE` / `NC_NO_A11Y_SEMANTICS` /
  `NC_PLAIN_WINDOWS` / `NC_NO_WM` / `NC_SELFTEST` / `NC_IMPELLER` 等开关
- 这些是滚动 bug 的 A/B 工具，**现在删会毁掉正在用的兵力**
- 收口后动作：一次性移除开关与 `TOUCH-SUM` / `TRACE-RAW` / `TRACE-SCALE` / `INT-*` /
  `FLING-POST` / `REC` 探针，然后完整回归
- 阻塞点：**依赖滚动 bug 结论**，不要提前动手

## 3. 明确不要接的

- PDF/EPUB 手指滚动与惯性（本窗口独占）
- `app/vendor/pdfrx/**`、`app/vendor/pdfrx_engine/**` 的任何改动
- `app/windows/runner/**` 的原生桥与 Impeller 开关

## 4. 交接方式

- 接手窗口开工前，在 `ai/LEDGER.md` 追加一条「接手 Lxx：接 Txx」
- 结论变化只追加、不改历史；改完同一次提交里补台账 `Rxx`
