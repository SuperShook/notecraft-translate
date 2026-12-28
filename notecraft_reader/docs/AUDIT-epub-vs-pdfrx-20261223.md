# EPUB 分页 ↔ pdfrx 全方位比对（2026-12-23 重新审计）

> 这次不照抄旧文档：旧 `DESIGN-viewport-parity.md` / `PDFRX-VS-EPUB-SELECTION.md` 里“一屏档没有 IV / 没有边缘自动滚 / 纸表只有已建页 / 没有手柄”等结论已被后来代码作废。以下逐项以**当前工作树代码 + 全量测试 + 构建**为准。

## 1. 已对齐 / 已被当前代码证实

| 编号 | 项目 | 当前证据 | 结论 |
|---|---|---|---|
| V1 | 连续档位移容器 | EPUB `PagedScrollStage` 使用 pdfrx fork `InteractiveViewer`（矩阵=真值）；PDF 同一 `InteractiveViewer` | PASS |
| V2 | 连续档松手惯性 | EPUB 本批补 `scrollPhysics: ClampingScrollPhysics()`，PDF `_pdfParamsFor` 同 physics | FIXED（本批） |
| V3 | 普通滚轮每格位移 | EPUB `kViewWheelStepRatio=0.2`；PDF `scrollByMouseWheel` 默认 0.2 | PASS |
| V4 | 连续档 Shift+滚轮换轴 | EPUB `PagedScrollStage.handleWheelSignal` 复刻 pdfrx `_onWheelDelta` 的换轴顺序（本批）；PDF 原生 `_onWheelDelta` | FIXED（本批，连续档） |
| V5 | 缩放上下限 | EPUB `kViewMinScale=0.2 / kViewMaxScale=8.0`；PDF host `PdfViewerSizeDelegateProviderLegacy(minScale .2, maxScale 8.0)` | PASS |
| V6 | Ctrl+滚轮缩放步长 | EPUB `viewWheelZoomFactor` = `1.2^(-(dx+dy)/120)`；PDF `_onWheelDelta` 同一公式（`scaleByPointerScale` 默认 1.0） | FIXED（本批） |
| V7 | 捏合按焦点缩放 | EPUB 本批改为每格 `_PagedZoomFrame`：以起始双指焦点为原点、当前焦点为目标做预览；提交时把焦点纸面坐标交舞台重排后钉回；PDF IV 原生 focal | FIXED（本批，待实机） |
| V8 | 触控板捏合/指针缩放 | EPUB 本批接 `PointerPanZoom*` + `PointerScaleEvent`；PDF IV `scaleEnabled:true` + `onPointerScale` | FIXED（本批，待实机） |
| V9 | 双书/拆分捏合预览隔离 | EPUB 本批改为每格/栏各一层，不再共享全局 `_pagedPreview` | FIXED（本批） |
| V10 | 边缘自动滚动参数 | EPUB `pagedEdgeScrollDelta` 本批改为 `min(48, viewport/2)` + dt 夹 0.05s；PDF `_scrollSelectionHandle` 同参数 | FIXED（本批） |
| V11 | 跨页命中几何 | EPUB `_pagedHitOnOtherPaperUncached` 用 `stage.paperRectOnGlobal(page)` 遍历全部页 + inflate(8)；PDF `_findTextAndIndexForPoint` 全页扫描 + 8pt 最近字 | PASS（几何范围一致） |
| V12 | 选中态手柄/幽灵手柄/标记/浮窗/墨层组件 | 两边共用 `PagedMarkPainter` / `PagedMarkHandlesPainter` / `PagedMarkGhostHandlesPainter` / `SelectionToolbar` / `PagedInkLayer`（AGENTS §4） | PASS |
| V13 | 多段惰性手柄 | R96 P1-3：选择层按 `pendingSegments` 段身份命中/拖动，宿主只替换 `next[segmentIndex]`；真实手势测试 26 号过 | FIXED（待实机） |
| V14 | 页面布局常量 | `kPagedPaperGap=3.0`，PDF `kPdfPageGap = kPagedPaperGap`；EPUB `kPagedPad=0` 与 PDF 无 margin | PASS |
| V15 | 键盘/页码/状态落盘/滚动条 | 键盘宿主统一 `_onKey`；页码派生上报；`PageScrollRail` 两边共用；状态防抖保存同一入口 | PASS |

## 2. 仍然不同 / 未决（须实机或产品裁定）

| 编号 | 项目 | EPUB 当前 | PDF 当前 | 状态 / 影响 |
|---|---|---|---|---|
| D1 | 拖动中宿主选区状态 | `_update` 只更新本层 `_preview`/跨页 `onCrossPreview`；主机 `_sel`/`_pagedFragments` 到松手才回调 | `onTextSelectionChange` 60ms 防抖持续回调，宿主 `_onPdfSelection` 拖动中就更新 `_sel`/片段（浮窗仍按 `_pointerDown` 隐藏） | 局部差异：本地蓝底都实时；宿主状态/外部联动不同步 |
| D2 | 鼠标在纸内空白拖 | `_claims` 在非 touch 且 holdGate 未上膛时认领空白，`pagedHitAtNearest` 整页永不落空；空白也可起选/命中最近行 | `panAllowedAt` 对鼠标纸内返回 false；`_findTextAndIndexForPoint` 只认字框 8pt 内，超出保留上一落点 | **P2-7 待裁定**：涉既往“空白直接拖选字”用户要求，不能盲改 |
| D3 | 单屏档三击选段 | `_countMultiClick` 双击词、三击整 `item` 段 | `PdfViewerGeneralTapType` 无 triple；`onGeneralTap` 只实现 doubleTap=selectWord，三击无选段 | 功能差异；需产品决定哪边为准 |
| D4 | 单屏档滚轮到边 | `PagedPageStage._onWheel` 到边累计 `>=60` 翻一屏（冷却 120ms） | 宿主未给 `PdfViewerParams.paging`，pdfrx `_onPagedWheel` 直接 return；单屏 PDF 滚轮到边不翻页 | 行为差异；需确认 PDF 单屏是否也要滚轮翻页 |
| D5 | 自由拖选的边缘自动滚 | 普通拖选与手柄拖动都启动 `_updateEdgeAutoScroll` | pdfrx `_selectionHandleTicker` 只在拖手柄 `_startSelectionHandleDrag` 启动；自由拖选无自动滚 | EPUB 多一项；若要求完全一致需决定补 PDF 还是收窄 EPUB |
| D6 | PDF 跨页手柄落成 | EPUB 多段手柄按段写回已测 | `_pdfCommitSegmentRange` 先取当前页第一条匹配 range 更新单段；跨页 ranges 其余未消费 | **未决/潜在 bug**：预览跨页与松手写回可能不一致 |
| D7 | 单屏档 Shift+滚轮 | 本批只修连续档 `PagedScrollStage.handleWheelSignal`；`PagedPageStage._onWheel` 未换轴 | pdfrx `_onWheelDelta` 统一 Shift 换轴 | 单屏缩放溢出时的滚轮方向可能不同 |
| D8 | 捏合边界约束 | 预览是无约束 Transform，松手重排后由舞台夹取；不做 PDF 的 `constrainPinch` | 桌面 + `scrollPhysics` 时 `constrainPinch = true`，捏合过程贴边 | 手感差异（预览中可能先越界再回弹） |
| D9 | 鼠标纸内拖动平移路径 | 连续档 IV `panEnabled = scrollEnabled && !frozenSel`，没有 `panAllowedAt` 设备/纸内门控；靠选择层/截图层竞技场竞争 | `panAllowedAt` 显式：touch 或纸外才允许 | 空白/特殊区域行为需实机对照，不能只靠静态断言 |
| D10 | 搜索 | EPUB 无对应搜索模块 | pdfrx `PdfTextSearcher` 已接 | 产品决定是否补（旧文档已列） |
| D11 | 选字命中空白规则 | 本页 `_hitAt` 纸面 inflate8 后取最近行；横向仅 `pagedTextZone` 用于 claims，`_hitAt` 本身无 8pt 最近字上限 | 8 文档单位内最近字，否则 null | 与 D2 同源；待实机对照后统一 |
| D12 | 触摸/笔选字门控 | `_claims` 对 touch 在文字带内也进场；`pagedPinchPointerKind` 只允许 touch 进捏合表 | PDF 手柄模式 + touch 有 `_hitTestForTextSelection` 让路；其余手势靠 `panAllowedAt` | 触摸行为须实机逐项对照 |

## 3. 本轮已修（R97 / L107）与验证

- 改：`view_constants.dart` 新增 `viewWheelZoomFactor`（Ctrl+滚轮与 pdfrx 同公式）；`paged_stage.dart` 连续档 IV 接 `ClampingScrollPhysics`、Shift 换轴复刻、`pagedEdgeScrollDelta` 边带/dt 对齐、两档新增 `setZoomAnchorGlobal` / `_restoreZoomFocus`；`hybrid_main.dart` 用逐格 `_PagedZoomFrame` 替换全局 `_pagedPreview`，支持触摸/触控板焦点预览、`PointerScaleEvent`、焦点锚点提交；拆分视图每格独立包装。
- 新增测试：`app/test/paged_viewport_parity_test.dart`（公式/边缘参数/源码接线守卫）；`paged_lazy_selection_test.dart` 26 号（多段惰性手柄真实手势）；`epub_excerpt_parity_test.dart` P1-3/P1-4/P1-B/P1-C。
- 校验：相关测试全过；全量 **2382 通过 / 8 失败**（既有无关 8 项）；`flutter analyze --no-pub lib` 无 error；Release **2026-12-23 00:48:42 EXIT=0**（尚无该构建实机日志）。

## 4. 建议验收顺序

1. 重启 00:48 构建，与 PDF 同屏对照：Ctrl+滚轮（同一格滚轮缩放步长）、双指捏合（焦点不跑、松手不跳）、触控板捏合、拆分/双书捏合只动一格；
2. 连续档快速上甩/轻拖（惯性曲线应和 PDF 同 ClampingScrollPhysics）、Shift+滚轮、边缘滚动；
3. 再按 D1–D12 逐项决定：D2/D11（空白起选与 8pt）和 D3/D4 需用户裁定，D6 需补 PDF 跨页手柄验证。


## 5. 2026-12-23 12:58 续作：R99/R100

- R99：一屏档 `PagedPageStage` 从 `SingleChildScrollView` 迁到同一只 fork `InteractiveViewer`（ClampingScrollPhysics、panAllowedAt、矩阵平移/夹取、锚点帧后上报去重、Edge scroll）。
- R100：删除 `_PagedZoomFrame` 自写焦点预览；两档 IV `scaleEnabled:true`，原生 touch/trackpad pinch、PointerScaleEvent、constrainPinch（桌面）、min/max 因子、dismiss snap（`_ivRev` 重建）与焦点提交 `onNativeZoom→_zoomBy(focalGlobal)`；普通滚轮用 `onWheelDelta` 空回调从 IV 隔离。
- 余项：触摸/笔长按选词、D2/D11 命中/空白规则、三击/单屏滚轮 PDF 差异、PDF 跨页手柄、EPUB 搜索。

### R101 修复 R100 验收缺陷：连续档页顶缩小捏合残留矩阵 scale（2026-12-23）

- **验收发现（R100 fail）**：`PagedScrollStage.didUpdateWidget` zoom 变化只 `_ivRev++` + `_applyZoom(old.zoom)`；`_applyZoom` 通过 `_setOff(want)` 落矩阵，而当偏移夹取后仍等于旧 `_off`（典型：页顶/无位移可变的缩小捏合）时 `_setOff` early-return 不写矩阵，同一 `_tx` 上残留原生 preview `scale≠1`，新纸倍率会叠上残留 scale（二次缩放），且 `_onMatrixChanged/_maybeReclamp` 在 scale≠1 时按设计跳过，无法自愈。
- **改法**：在 `PagedScrollStage.didUpdateWidget` 的 `old.zoom != widget.zoom` 分支：`_ivRev++` 后先用 `_syncing=true`/`finally` 无条件 `_tx.value = _matrixFor(_off)` 清掉预览 scale，再 `_applyZoom(old.zoom)` 计算新落点（若新偏移不同会再写新纯平移矩阵；相同也已清干净）。
- **回归**：`paged_native_scale_test.dart` 新增第 5 条「连续档页顶缩小捏合：偏移夹回不变也必须清矩阵 scale」：初始 zoom .5 页顶、双指从距 180 内收到 60（缩小），断言仅提交 1 次、zoom<.5、IV 矩阵 `getMaxScaleOnAxis()==1`、无异常。
- **验证**：专项（native/zoom_anchor/wheel/geometry/viewport/pen）69 项全过；全量 `flutter test --no-pub` **2390 通过 / 7 失败**（仅既有 7 项）；`analyze --no-pub` 无 error；Release **2026-12-23 13:17:13 EXIT=0**。

### R102 补触摸/笔/鼠标长按正文选词（照 pdfrx 默认 longPress，2026-12-23）

- **差异**：补丁后 pdfrx host `_handleGeneralTap(longPress)` 在 `_captureHoldOn=false` 时返回 false，走 pdfrx 默认长按分支：正文（nonSelectedText）上 `selectWord`；EPUB 选择层只有双击词/三击段，没有长按入口（触摸/笔移动端缺词选）。
- **改法（最少）**：`PagedPaperSelectionLayer` 新增 `wordLongPress=false`；`_onDown` 末在 `_pressTarget == blank` 且 `pagedTextZone` 命中正文时起 500ms `Timer`，不移动则 `_selectWordOrParagraph(at, whole:false)` 并清 `_downAt/_pressTarget`（长按消费这一轮，不进多击/点空白退出）；`onPointerMove` 超 `kTouchSlop`、`_start()`、`_cancel()`、`onPointerUp`、`onPointerCancel`、`dispose` 均取消计时。宿主在 `PagedPaperSelectionLayer` 挂载处传 `wordLongPress: !_captureHoldOn`：门槛开时仍由截图层画计时圈，选择层不抢；门槛关门时长按正文选词（触摸/笔/鼠标同一入口）。
- **测试**：`app/test/paged_lazy_selection_test.dart` 新增第 28 条：触摸长按 500ms 选词出 `PagedSelection`、开关关闭不选（让截图层）、移动超 slop 取消三态；`epub_excerpt_parity_test.dart` 源码守卫接线与三处取消；`_pumpLayer` 增 `wordLongPress` 参数。
- **验证**：`paged_lazy_selection_test.dart` + `epub_excerpt_parity_test.dart` **39 项全过**；全量 `flutter test --no-pub` **2391 通过 / 7 失败**（仅既有 7 项：image_ops、img_viewer×3、invert_bw_wiring、native_image_note、paged_ink_clipper_cut）；`analyze --no-pub lib` 无 error；Release **2026-12-23 13:32:05 EXIT=0**。
- **仍未做/待裁定**：命中/空白容差 D2/D11 完全字符 rect 口径；三击段/单屏滚轮翻页的 PDF 侧差异；PDF 跨页手柄写回；EPUB 搜索；需实机触屏/笔复验新原生捏合与长按。

### R103 右键不选词/表格弹窗同开长按（R102 验收非阻塞项，2026-12-23）

- **验收观察**：`_armWordLongPress` 未看 `_primaryButton`（右键按住可能选词）；`table_standalone.dart` 第二挂载点未传 `wordLongPress`。
- **改法**：
  1. `_armWordLongPress` 首句 `if (!_primaryButton) return;`（pdfrx GestureDetector 长按只认主键）。
  2. `_onUp` 多击节律块加 `_primaryButton &&` 条件：右键双击/多击不进入双击词/三击段（否则右键 500ms 内两下会走 `_countMultiClick → _selectWordOrParagraph`，绕过长按守卫）。
  3. `table_standalone.dart` 的 `PagedPaperSelectionLayer` 显式 `wordLongPress: true`（该弹窗无截图层按住门槛竞争，复用同一选字层组件）。
- **测试**：`paged_lazy_selection_test` 第 28 条加「鼠标右键长按不选词」（`kSecondaryMouseButton`）；`epub_excerpt_parity_test` 守卫 `if (!_primaryButton) return;` 与 table `wordLongPress: true`。相关 77 项全过；全量 **2391 通过 / 7 既有失败**；analyze 无 error；Release **2026-12-23 13:51:18 EXIT=0**。


> 2026-12-26 合并交接：见 `ai/HANDOFF-20261226-epub-merge.md` 与 `ai/STATE-20261226.md`；后续看齐 PDF 剩余项交合并后窗口（T09）。
