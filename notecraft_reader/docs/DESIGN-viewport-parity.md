# PDF 与 EPUB 体感统一：逐项审计清单

> 2026-12-03 建立。用户要求「从头到尾排查一遍，体感统一都需要统一哪里」。
> 每一项都写明两边的实现位置与结论：**必须统一 / 不应统一 / 待定**。

## A. 平移与惯性

| 项 | EPUB | PDF | 结论 |
|---|---|---|---|
| 拖拽跟手 | 连续档：IV pan（`paged_stage.dart:1830-1835`）；一屏档：`SingleChildScrollView`（`:2304`） | pdfrx 的 IV pan（`pdf_viewer.dart:807`） | **必须统一**：一屏档没有 IV，也就没有惯性通道 |
| 松手惯性 | 连续档：IV 的 `FrictionSimulation`（`interactive_viewer.dart:829-851`）；**一屏档：无** | 有（同上） | **必须统一**：一屏档补 `ClampingScrollSimulation` + 吸附（照 SDK `PageScrollPhysics`） |
| 边界回弹 | 连续档 `boundaryMargin: EdgeInsets.zero` | `EdgeInsets.all(double.infinity)`（`pdf_viewer.dart:810`） | **必须统一**：改 infinity + 自己夹（`_clampOff` 已有） |
| 拖动门控 | `panEnabled: scrollEnabled && !frozenSel` | `panEnabled && panAllowedAt(g, kind)`（设备×位置） | **不应统一**：PDF 纸内要留给选字/蓝框；EPUB 无此概念 |

## B. 缩放

| 项 | EPUB | PDF | 结论 |
|---|---|---|---|
| 捏合 | 自己数指针（只认 touch）→ `_pagedPreview` → 宿主把倍率烘进纸（`scaleEnabled:false`） | IV 原生 scale（`scaleEnabled:true`），矩阵缩放 | **不应统一**：EPUB 改倍率要重排，PDF 只是矩阵。两者语义不同，但**手感参数**（灵敏度/上下限）应对齐 |
| 双击缩放 | `onDoubleTap` 见于 `15031`（需确认是否只作用于 PDF/图窗） | 待确认 | **待定** |
| 缩放上下限 | `_zoomBy` 夹取 | pdfrx `maxScale/minScale` | **必须统一数值** |

## C. 滚轮

| 项 | EPUB | PDF | 结论 |
|---|---|---|---|
| 滚动 | `PagedWheelAccumulator`（`paged_stage.dart:1994`） | IV `onWheelDelta` / `scrollByMouseWheel` | **必须统一**：一次滚轮的位移量、方向口径 |
| 缩放手势 | Ctrl+滚轮 → `_zoomBy` | 同（宿主统一入口） | 已统一 ✅ |
| trackpad | 不处理（交给 IV） | 交给 IV | 已统一 ✅ |

## D. 翻页与导航

| 项 | EPUB | PDF | 结论 |
|---|---|---|---|
| 键盘 | `_onKey`（`hybrid_main:29113`）统一入口 | 同（pdfrx onKey 返回 false 交给宿主） | 已统一 ✅ |
| 点击区翻页 | 需确认 | 需确认 | **待定** |
| 滚动条 | `PageScrollRail`（3 处：`27023/27057/27464`） | 同组件 | 已统一 ✅（需确认 PDF 分支是否也走它） |
| 页码显示/跳页 | 底栏 + 跳页框 | 同 | 已统一 ✅ |

## E. 页号与存档（这是「统一」的核心语义）

| 项 | EPUB | PDF | 结论 |
|---|---|---|---|
| 页号来源 | `_reportRow()` 派生上报（`paged_stage:1297`） | `calculateCurrentPageNumber`（`pdf_viewer_params`） | 已统一 ✅（都派生） |
| 落盘时机 | `_scheduleViewStateSave()` 防抖 1200ms（`hybrid_main:4226`） | 同 | 已统一 ✅ |
| 跳页通道 | `jumpToken` | `_pdfJumpedAt` 窗口 | **不应统一**：实现不同，但都保证「程序性跳页不被被动上报覆盖」 |

## F. 选中与墨迹（早已统一，仅登记）

| 项 | 状态 |
|---|---|
| 标记绘制 / 抓手 / 幽灵抓手 / 选区浮窗 | 两格式共用（AGENTS §4 表） ✅ |
| 墨迹层 | 共用 `PagedInkLayer`，两处挂载（EPUB 页 / PDF 页 overlay） ✅ |
| 设备判据 | 已收敛到 `pointer_policy.dart`，迁移进行中（本批 2/12） ⏳ |

## G. 结论：必须统一的三项（按风险排序）

1. **一屏档惯性 + 吸附**（EPUB 缺失，PDF 有）——体感差异最大；
2. **连续档边界**：`zero` → `infinity` + 自夹（与 pdfrx 同级）；
3. **滚轮位移量与缩放上下限**对齐同一常量。

不应急于统一的两项（语义不同）：捏合的实现方式（改倍率 vs 矩阵）、拖动门控（PDF 纸内留给选字）。

## H. 验收判据（部署后逐条看日志）

| 动作 | 期望 |
|---|---|
| EPUB 一屏档快速上甩 | 滑过多行后吸附到行顶，`[epub] PAN-END v=… snap=…` |
| PDF 快速上甩 | 同样滑过若干页，`[pdf] PAN-END v=…` |
| 两者松手后落定 | 页号只跳一次（防抖落盘），`_scheduleViewStateSave` 只触发一次 |
| 笔记跳转 | 惯性动画立刻停止，落点精确到锚点 |