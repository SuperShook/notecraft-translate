# 交接单 · 2026-12-26 · EPUB/PDF 视口与输入手势（合并前冻结）

> 交接方：本窗口（lead / 视口·输入·手势批次 R98–R103）
> 接手方：负责 EPUB 开发的窗口，以及合并后的 EPUB/PDF 窗口
> 状态：**代码已收尾，可合并**；看齐 PDF 的剩余项 **移交合并后的窗口**，不要在合并前继续改。

## 0. 先读什么（按顺序）

1. 本文件
2. `ai/STATE-20261226.md`（当前状态快照，取代 2026-12-10 快照的代码状态部分）
3. `docs/READER-BUG-LEDGER.md` 最后 R98–R104
4. `docs/AUDIT-epub-vs-pdfrx-20261223.md`（D1–D12 差异表与续作记录）
5. `docs/EPUB-PARITY-PENDING-20261221.md`（R90–R97 前序与 R98–R103 收尾）
6. `ai/TASKS.md` 的 **T09**（合并后窗口的续作卡）

## 1. 合并源与 Git 现状（极其重要）

- 仓库：`H:/DSH workspace/notecraft-reader`，分支 `main`，HEAD `aa5bb44`（旧提交，不是本轮快照）。
- **当前工作树有大量前序未提交改动**：约 202 modified、210 untracked、7 deleted；其中既有 R90–R97 的前序改动，也有本次 R98–R103 改动，还有更早窗口留下的 vendor 改动。**不要 `git clean`、不要重置、不要回滚 vendor，也不要只 cherry-pick R98–R103 的零散 hunk** —— 本批依赖前序工作树里的新文件与常量（例如未跟踪的 `app/lib/reader/paged/view_constants.dart`、`pointer_policy.dart`、`paged_stage_pointer_owner.dart` 等）和 R97 的滚轮/边缘滚动实现。
- **暂存区陷阱**：`git status` 里 `app/lib/hybrid_main.dart` 与 `app/lib/reader/paged/paged_stage.dart` 是 `MM`；index 中只有这两个文件的**较早版本**（`git diff --cached --stat` 仅两文件）。**不要直接 `git commit` 当前暂存区**——会提交漏掉本轮改动且与工作树不一致的旧暂存；合并时应从工作树重新取文件/重新 stage。
- 合并窗口如果使用独立 checkout：请按当前工作树整体同步/合并，至少带上下面第 3 节的已改文件、新建文件与依赖的未跟踪 lib/test 文件，并在合并后重跑测试与构建；不要假设“只 `git diff` tracked 文件”就够。
- 本窗口未创建 commit / 未新建分支（用户只要求整理与交接）。合并完成后请补一个带 `AI: ...` 署名的提交并在 `ai/LEDGER.md` 记下 hash。

## 2. 本窗口已完成内容（R98–R103，均已独立验收 PASS）

| 批次 | 内容 | 验收 |
|---|---|---|
| R98 | PDF/EPUB 共用 `_pagedPanAllowedAt`（触摸恒可平移；鼠标/笔/橡皮纸内不平移）；`PagedScrollStage`/`PagedPageStage` 接入；`PagedPaperSelectionLayer._claims` 触摸拖字让给平移、鼠标/笔仅文字带内起选、空白不再直接拖选字；点按旁听路径保留 | PASS（84 项相关测试） |
| R99 | `PagedPageStage` 从 `SingleChildScrollView/ScrollController` 迁到同一只 fork `InteractiveViewer`（`ClampingScrollPhysics`、矩阵平移/夹取、`panAllowedAt`、锚点帧后上报去重、`_onWheel` 先平移再累计翻页、trackpad 留给 IV） | PASS（专项 59 项） |
| R100 | 删除宿主自写 `_PagedZoomFrame` 捏合预览；两档 IV 打开 `scaleEnabled:true`，原生 touch/trackpad pinch、PointerScaleEvent、`constrainPinch`（桌面）、min/max 因子；手势结束 `onNativeZoom` 提交纸倍率，`_ivRev` 重建 IV 清 snap，矩阵写回纯平移；普通滚轮用 `onWheelDelta` 空回调隔离 | 验收 fail（发现 R101 缺陷） |
| R101 | 修复连续档页顶/无可位移处**缩小捏合**后矩阵残留 preview scale（`didUpdateWidget` 无条件下 `_tx` 清回纯平移再 `_applyZoom`），补第 5 条回归 | **PASS**（专项 69；全量 2390/7） |
| R102 | 补触摸/笔/鼠标主键长按正文 500ms 选词（照 pdfrx 默认 longPress）；移动/取消/拖动/手柄取消计时；`wordLongPress: !_captureHoldOn`，门槛开启时让截图层；表格独立弹窗也开启 | PASS（39 项相关测试） |
| R103 | 右键长按不选词（`_primaryButton` 守卫）；右键多击也不进入双击词/三击段；`table_standalone.dart` 挂接 `wordLongPress: true` | PASS（39 项相关测试 + 全量 2391/7） |

独立验收：`verifier-r98` 在 `api` 路由遇 `NO_ADAPTER`（基础设施问题）后，后续由 `verifier-r99`（路由 `dsh-opencode-go/deepseek-v4.1-flash`）完成 R99/R100(fail→R101 pass)/R102/R103 只读验收；所有验收员均确认 **0 改写文件、未启动 exe**。

## 3. 本批直接改动的文件（合并时重点检查冲突）

生产代码：
- `app/lib/hybrid_main.dart`：共用 `_pagedPanAllowedAt`；PDF/两档舞台传参；删除 `_PagedZoomFrame` 与自写捏合；`_pagedZoomLayer` 仅剩 Ctrl+滚轮 Listener；两档 `onNativeZoom` → `_zoomBy(focalGlobal:)`；`wordLongPress: !_captureHoldOn`。
- `app/lib/reader/paged/paged_stage.dart`：`panAllowedAt`/`onNativeZoom` 字段；两档 fork IV 参数（`scaleEnabled:true`、min/max、`constrainPinch: _isDesktopPlatform`、`onInteractionStart/Update/End`、`onWheelDelta` 空回调、`_ivRev`）；`PagedPageStageState` 全量迁 IV（`_tx/_off/_contentKey/_clampOff/_setOff/_maybeReclamp/_scheduleReportAnchor` 等）；R101 无损清矩阵；`_isDesktopPlatform` helper；imports `foundation`/`view_constants` 的 min/max。
- `app/lib/reader/paged/paged_text_selection.dart`：`_claims` 设备/空白门控；`wordLongPress` 字段与 `_armWordLongPress`/`_cancelWordLongPress`、`_onPointerMove`、`onPointerCancel`、dispose/`_start`/`_cancel`/`_onUp` 取消、长按 timer 清 `_downAt/_pressTarget`；`_primaryButton` 守卫；`_onUp` 多击条件加 `_primaryButton`。
- `app/lib/reader/table_standalone.dart`：`wordLongPress: true`。

测试：
- 修改（tracked）：`app/test/paged_lazy_selection_test.dart`、`paged_multi_fragment_test.dart`、`paged_stage_selection_test.dart`、`paged_margin_claim_test.dart`、`paged_view_wheel_test.dart`、`paged_stage_geometry_test.dart`、`paged_preview_and_line_test.dart`、`capture_grip_claim_test.dart`
- 新增/未跟踪（**必须带走**）：`app/test/paged_native_scale_test.dart`、`app/test/paged_viewport_parity_test.dart`、`app/test/epub_excerpt_parity_test.dart`（若目标分支没有）

依赖的前序未跟踪/新文件（R97 及更早；合并不得漏）：`app/lib/reader/paged/view_constants.dart`、`pointer_policy.dart`、`paged_stage_pointer_owner.dart`、`paged_mark_projection.dart`、`app/lib/reader/state/pane_state_transition.dart` 等（以当前工作树整体为准）。

文档/台账：
- `docs/READER-BUG-LEDGER.md`（追加 R98–R104）
- `ai/LEDGER.md`（追加 R98–R103 + 本文件对应的 L28 交接）
- `ai/TASKS.md`（新增 T09）
- `docs/AUDIT-epub-vs-pdfrx-20261223.md`、`docs/EPUB-PARITY-PENDING-20261221.md`（已追加收尾与余项）

## 4. 已验证证据（2026-12-23 快照；本窗口最后一次代码改动后未再改代码）

- 最终 Release：**2026-12-23 13:51:18，EXIT=0**；产物 `app/build/windows/x64/runner/Release/data/app.so` = `14,140,376` bytes；入口 `app/lib/hybrid_main.dart`。
- 最终全量：`cd app && H:/dev/flutter350/bin/flutter.bat test --no-pub` → **2391 通过 / 7 失败**（总 2398）。7 项均为既有无关失败：
  1. `image_ops_test.dart`「薄封装给协调者：pane 一律 0 基…」
  2. `img_viewer_test.dart` 点图外阅读器区域不关闭，X关闭
  3. `img_viewer_test.dart` 点阅读器边框不关闭图片弹窗
  4. `img_viewer_test.dart` 点阅读器底层区域不关闭，X关闭
  5. `invert_bw_wiring_test.dart` 宿主两处挂载 `invertBW: _dark`
  6. `native_image_note_test.dart` 源码守卫三条写 rect 入口闸门
  7. `paged_ink_clipper_cut_test.dart` 旧格式 v1 带 erased 存档迁移日志
- `live_google_probe_test.dart` 依赖真实 Google 网络，验收期间偶发 `HandshakeException: Connection terminated during handshake`（有时通过）；属外网抖动，不是代码回归。
- `flutter analyze --no-pub lib`：**0 error**；仍有约 1349 条既有 info/warning（不是零警告）。
- `paged_native_scale_test.dart`：5/5 通过（两档原生捏合回调、单指不报、宿主提交矩阵 scale=1 且只提交一次、连续档页顶缩小捏合残留 bug 回归）。
- 专项合并验收：R103 独立验收时 `paged_lazy_selection_test + epub_excerpt_parity_test` 39/39；视口/几何/滚轮/长按相关测试均通过。
- 注意：以上为测试/源码/构建验证，**未做真机触摸屏/手写笔/触控板实机日志验收**；合并后仍需真机复验。

## 5. 合并后窗口的续作（看齐 PDF）

已对齐（本批完成）：视口壳、滚轮平移/换轴公式、一屏档 IV、原生捏合/焦点/约束、`panAllowedAt` 设备门控、触摸/笔/鼠标主键长按选词、右键过滤、边缘滚动参数、惯性/边界/锚点恢复。

仍待合并后窗口处理（详见 `docs/AUDIT-epub-vs-pdfrx-20261223.md` D1–D12）：
- **D1** 拖动中宿主选区/浮窗同步（EPUB 只有本层预览，松手才更新宿主 `_sel`）。
- **D2/D11** 选区命中容差/空白残余：`pagedTextZone`（行带 -12/+4）vs PDF 字符 rect + 8pt 最近字；**`PagedPaperSelectionLayer` 选区几何受用户保护，改动前先请用户裁定**。
- **D3** EPUB 三击选整段（PDF 无）：保留还是删/补，产品裁定。
- **D4** EPUB 一屏档到边滚轮翻页（PDF 侧未接 paging）：保留还是统一，产品裁定。
- **D5** PDF 侧自由拖选边缘自动滚未补（EPUB 已有）。
- **D6** PDF 跨页手柄写回逻辑待核对/可能只消费当前页首段 range。
- **D7** 单屏 Shift+滚轮已在 R99 `_onWheel` 同式处理，合并后需回归确认。
- **D10** EPUB 无全文搜索模块（PDF 有 `PdfTextSearcher`）；功能差距，非手势层。
- **实机** 真机触摸/手写笔/触控板手势与日志验收，并补真机证据到台账。

建议续作顺序：先合并并重跑全量/构建 → D1 与 D7 回归 → D2/D3/D4 请用户裁定后动 → D5/D6 → D10 → 真机验收。**不要在本窗口再动同一批文件**，避免与合并冲突。

## 6. 合并后验证命令

```bash
cd 'H:/DSH workspace/notecraft-reader/app'
H:/dev/flutter350/bin/flutter.bat analyze --no-pub lib
H:/dev/flutter350/bin/flutter.bat test --no-pub test/paged_native_scale_test.dart test/paged_lazy_selection_test.dart test/epub_excerpt_parity_test.dart test/paged_view_wheel_test.dart test/paged_stage_geometry_test.dart test/paged_viewport_parity_test.dart
H:/dev/flutter350/bin/flutter.bat test --no-pub
# 先杀 notecraft.exe，touch 改动 lib 文件，再构建：
cd 'H:/DSH workspace/notecraft-reader/app'
H:/dev/flutter350/bin/flutter.bat build windows --release -t lib/hybrid_main.dart
```

## 7. 硬边界（合并/续作都不要破）

- 不动 `EpubBookSource` 排版/重排/字体/CSS；不动 `PagedPaperSelectionLayer` 选区几何（除非先获用户裁定）；不动 `PagedMark/PagedMarkSegment` 数据契约、`blockIndex`/`blockFragments` 锚点；不动笔记树/存储/图片/表格/OCR/链接/主题换色/翻译主体。
- 不覆盖用户/其他窗口未提交的改动；本仓库 `app/vendor/**` 有前序改动，合并时别回滚。
- 入口始终 `lib/hybrid_main.dart`；不要 `flutter clean`；改 lib 后先 touch 再构建；构建前杀占用 Release 的 `notecraft.exe`。
- 台账只追加，不删旧条目；改行为后补 Rxx + 测试 + 验证 + 交接。
