# PDFRX vs EPUB 分页引擎：四处实现对比

> 只读核查，行号对应当前工作树。PDF 侧 = `app/vendor/pdfrx/lib/src/widgets/pdf_viewer.dart`（简写 `PV`），
> EPUB 侧 = `app/lib/reader/paged/paged_text_selection.dart`（`PTS`）、`paged_stage.dart`（`PS`）、
> `paged_capture_layer.dart`（`PCL`）、`app/lib/hybrid_main.dart`（`HM`）。

## 1. 对比表

### 1.1 视图逻辑

| 项目 | PDF（pdfrx） | EPUB（自研分页） |
|---|---|---|
| 页面容器 | 一个 `InteractiveViewer` 包**一个** `CustomPaint(size: _layout!.documentSize)`，所有页画在同一张画布上：`PV:807-835`、`PV:916-922` | `InteractiveViewer` 包 `_content()` 内容盒（整本高度占死）：`PS:1690-1698`、`PS:1734-1760` |
| 每页是否独立 widget | 否，页面不是 widget，只有 `_layout.pageLayouts` 里的矩形 | 是，每页一个 `SizedBox(pageW*zoom, pageH*zoom)` + `Stack`（正文/标记/选择/截图四层）：`HM:5649-5680` |
| 页面定位 | 文档坐标 `pageLayouts` + 矩阵反算 `_localToDocument`：`PV:3045-3048` | 行号 → `pagedRowOffset` → `_off` → 矩阵：`PS:1660-1669`、`PS:540` |
| 可见页判定 | `_visibleRect = matrix.calcVisibleRect`（`PV:1306`）**只用于图片缓存/绘制目标**（`PV:1738-1762`），命中测试不用 | `_rowWindow()` 可见行 ±1 决定建哪几页：`PS:1707-1720`；页码由 `onPage` 上报：`HM:5546-5549` |
| 命中测试范围 | 遍历**全部页**，与可见性无关：`PV:3250-3276` | 只有本层那张纸（纸矩形守卫 `PTS:2189-2192`）+ 宿主反查「已建出来的纸」：`HM:5990-6006` |

### 1.2 缩放逻辑

| 项目 | PDF | EPUB |
|---|---|---|
| 缩放因子存放 | 矩阵唯一真值：`_currentZoom => _txController.value.zoom`（`PV:2952`） | 倍率**烘进纸的尺寸**，矩阵 scale 恒 1：`PS:1693`、`PS:540`、`HM:5650-5651` |
| 锚点 | `_setZoom`→`_calcMatrixFor`（`PV:2978-2984`）；指针锚点 `_localPositionToZoomCenter`（`PV:2986-2990`）；Ctrl+滚轮 `PV:2569-2580` | 自研 `pagedZoomedOffset`（保住指针下那点纸面）：`PS:204-236`；锚点由 `Listener`/`onPointerSignal` 记 `_pointerDx/_pointerDy`：`PS:1572-1590`、`PS:1612-1615` |
| 缩放后重排/重绘 | 重建 `pageLayouts` 并 `onLayoutUpdate` 重锚（`PV:1078-1088`）；**选区文档坐标不受影响**（charRects 在文档空间，`PV:3194-3232`） | 纸尺寸变 ⟹ 换 `LaidOutPage` 对象 ⟹ `_lines()` 缓存按 `identical` 作废（`PTS:2284-2293`）；`_off` 重算并上报页号（`PS:1635-1650`） |

### 1.3 滚动逻辑

| 项目 | PDF | EPUB |
|---|---|---|
| 容器与物理参数 | `InteractiveViewer`：`scrollPhysics/scrollPhysicsScale`（`PV:833-835`）、`boundaryMargin`（`PV:811-813`）、`panAxis`（`PV:816`） | **没有 Scrollable/ListView**（`PS:339-344`），`boundaryMargin: zero`（`PS:1695`），`panEnabled: scrollEnabled && !frozenSel`（`PS:1687-1694`） |
| 滚动偏移参与换算 | 矩阵 tx/ty 直接进换算：`local.translate(-xZoomed,-yZoomed).scale(1/zoom)`（`PV:3045-3048`） | 矩阵平移只决定纸在屏幕的位置；选择层内部一律用**纸自己的相对坐标** `_toPaper`（`PTS:2177`），出纸才加 `measurePaper().topLeft`（`PTS:2606`） |
| 滚轮 | `_onWheelDelta`（`PV:2559-2603`）：Ctrl 缩放 / Shift 横滚 / `scrollByMouseWheel` 倍率 | `Listener.onPointerSignal` 自算 1:1 平移后 `_setOff`（`PS:1572-1608`）；trackpad 让给 IV（`PS:1593`） |
| 翻页 vs 滚动边界 | 宿主给 `panAllowedAt`：纸内不平移（touch 例外）：`PV:819-823` + `HM:26073-26075` | 兄弟层**互补认领**：`_claims`（`PTS:2230-2280`）与截图层空白判据（`HM:5891-5912`）互为补集 |

### 1.4 文字选中逻辑

| 项目 | PDF | EPUB |
|---|---|---|
| 指针坐标口径 | `details.globalPosition` → `_globalToDocument`（矩阵反算）：`PV:3163-3166`、`PV:3035-3048` | `e.localPosition` → `_toPaper(local)=local/_k`：`PTS:2177`、`PTS:3339-3345` |
| 是否每次 move 重算 | 是，每次都重新命中：`PV:3175-3182` → `PV:3248-3277` | 是，每次都重算：`PTS:2536-2589` → `PTS:2183-2195` |
| 手势竞争 | 页面层是**唯一** `GestureDetector`（`PV:885-908`），`dragStartBehavior: down`（`PV:892`）；手柄让路补丁**已停用**（`PV:2184-2206`），改由命中格判据 `_isOnSelectionHandleDoc`（`PV:2219`） | `RawGestureDetector(translucent)` + 自定义 `PanGestureRecognizer`，**每层自己决定进场**：`PTS:3187-3208`、`PTS:3363-3369`；构造里未设 `dragStartBehavior`（默认 `start`），靠 `_downAt` 兜按下点：`PTS:2434` |
| 拖动中滚动时选区跟随 | 每 move 用**当前**矩阵反算，滚动/缩放后来一次 move 即对齐（`PV:3163-3166`）；手柄拖动另有边缘自动滚 `_scrollSelectionHandle`（48px 边带、600px/s）：`PV:4105-4127` | 只在 PointerMove 到达时才算（`PTS:3342-3345`），页面滚动本身不产生拖选 update；**没有边缘自动滚**（全仓仅 `middle_pan.dart:132-139` 的中键自动滚，与选字无关） |
| 终点超出可见页/纸 | 遍历全部页 + 8 文档单位容差（`PV:3248`、`PV:3272-3274`）：拖出视口仍在文档矩形内即命中下一页；完全落空返回 null 并保留上一落点（`PV:3178-3181`） | `_hitAt` 先过纸矩形守卫，出纸直接 null（`PTS:2189-2192`）⟹ 保留上一落点；跨纸另走 `hitOnOtherPaper`（`PTS:2554-2555`、`PTS:2606-2607`）→ `HM:5967-6008`，**只在同一格、且只在已建出来的纸上**命中 |
| 选中态绘制 | 同一个 `CustomPainter` 在文档坐标里画（`PV:1754+`、`PV:3310+`），随矩阵一起变换 | 纸内预览 `_PagedSelPreviewPainter`（`PTS:3379`）；松手后的惰性选区由宿主 `pendingRects` 再喂回（`HM:5874`、`PTS:3382-3384`） |
| 上报 | 60ms 防抖，**拖动中持续回调**：`PV:1723-1736` → `HM:25679-25680` | 只在 `_finish` 调一次 `onSelected`（`PTS:2656-2661` → `HM:7045-7080`）；跨页走 `onCrossSelection`（`PTS:2642`） |

## 2. 文字选中：两侧完整流程并列

```text
────────────── PDF（pdfrx） ──────────────          ────────────── EPUB（分页引擎） ──────────────
[按下]
GestureDetector.onPanStart(DragStartDetails)          RawGestureDetector → _PaperSelectRecognizer
  dragStartBehavior=down（PV:892）                     .addAllowedPointer（PTS:3364-3369）
  → _onTextPanStart(details)（PV:3151）                  claims(local,kind) 为假 ⟹ 不登记、不进场
    _selPartMoving = free                               _claims（PTS:2230-2280）
    _selA = _findTextAndIndexForPoint(                  · 截图层抓手区让路（2236-2243）
             _globalToDocument(details.globalPosition))  · 蓝点命中 ⟹ 进场（2248）
  口径：global → 矩阵反算 → 文档坐标                      · pagedTextZone(纸坐标) 命中文字 ⟹ 进场
    _selB = null（PV:3158）                              · 非 touch 空白：gate 未上膛才进场（2269-2274）
                                                        → onStart(localPosition)（PTS:3338-3341）
                                                          _last = d.localPosition
                                                          _start(local)（PTS:2428）
                                                            origin = _downAt ?? local（2434）
                                                            textish = _onText(origin)||_onText(local)||_blankStart
                                                            hit = _hitAt(origin) ?? _hitAt(local)（2509）
                                                        口径：local 是**纸盒内**像素 → /_k（PTS:2177）
                                                              纸矩形外 → null（2189-2192）
[拖动]
onPanUpdate(DragUpdateDetails) —— 每个 PointerMove   onUpdate(DragUpdateDetails) —— 每个 PointerMove
  _updateTextSelectRectTo(                             _last = d.localPosition（3342-3343）
    _globalToDocument(details.globalPosition))（3163）   _update(local)（PTS:2536）
  → _findTextAndIndexForPoint(panTo)（3248-3277）        · _hitAt(local) 本纸命中 → pagedSelect → _preview
      遍历全部页，页矩形 contains(文档点)                     （2567-2576，每次 setState）
  → _selB = to；_updateTextSelection()（3184）            · 否则问 hitOnOtherPaper(local+paper.topLeft)
  → 多页时按页拆 A/B 锚（3208-3233）                         （2554-2555 → HM:5967）
  → _notifyTextSelectionChange → 60ms 防抖上报（1723）      · 跨纸段 _cross 发出（2596-2620）
  口径：**每次都用最新矩阵**，滚动/缩放后一次 move 即对齐    兜底：出纸 → null → 保留上一落点（2577-2588）
                                                        口径：local（纸盒相对）；出纸要另加 paper.topLeft
[松开]
onPanEnd(DragEndDetails)（PV:3168-3173）              onEnd(_) → onEndLocal(_last)（3346）
  再用 globalPosition 算最后一次（3169）                 _finish(local)（2622）
  _selPartMoving = none；_invalidate()                   _update(local) 补最后一次（2629）
  选区留在 _textSelA/_textSelB，由 painter 画（3310+）      _cross 非空 → onCrossSelection（2642）
  宿主 _onPdfSelection 攒成片段（HM:25679）                否则 onSelected(sel, stage, ...)（2656-2661）
                                                        口径：纸张矩形 → 舞台矩形（2655）
```

## 3. 差异导致的后果

1. **坐标口径 local vs global（`PTS:2177/3339` vs `PV:3164`）**：EPUB 的落点只在「指针事件到达」那一刻换算，
   而 local 相对纸盒；拖动中若页面被滚轮/自动滚移动，只有**下一次 move** 才重新对齐，指针不动就停在旧位置
   ⟹ 用户可见：*拖动时页面一动，选中条就粘住不跟手*。pdfrx 每次 move 用全局点穿当前矩阵，滚动后立刻对齐。
2. **命中被纸矩形截断（`PTS:2189-2192`）且纸表只含已建纸（`HM:5641`、`PS:1707-1720`）**：拖出本纸即落空，
   跨页还要求「同格 + 已建」⟹ *拖很远才选中、拖过一页就断、跨页只能跨到相邻已建页*。pdfrx 遍历全部页 +
   8 单位容差（`PV:3250-3274`），文档连续所以「拖多远都能继续」。
3. **上报时机不同（`PTS:2656` 只在松手 vs `PV:1731` 每 60ms）**：EPUB 拖动中只有本层预览色块在变，宿主的
   `_sel`/浮窗/文本要等松手 ⟹ *拖动中浮窗不出、文字不更新，感觉「不实时」*。
4. **没有边缘自动滚动（对照 `PV:4105-4127`）**：拖到视口边缘不再继续滚 ⟹ *选到屏幕边就选不动*。
5. **缩放模型不同（矩阵缩放 vs 倍率烘进纸）**：EPUB 改 zoom 就换 `LaidOutPage`、`_lines()` 缓存作废
   （`PTS:2284-2293`）、行窗口重算 ⟹ 缩放中拖动易出现「用的还是旧几何」的错位；pdfrx 缩放只动矩阵，
   选区文档坐标不受影响（`PV:3194-3232`）。
6. **手势竞争结构不同**：pdfrx 页面上只有一个识别器 + 位置判据让路（`PV:885-908`、`2219`）；EPUB 每层自问
   `_claims`，同时 `PagedCaptureLayer._live` 里所有活层都吃同一个指针（`PCL:387-408`、`PCL:464`）
   ⟹ *同一点多层同时「认领」，归属取决于竞技场顺序而非几何*，表现为「时好时坏」。
7. **按下点口径**：pdfrx 显式 `DragStartBehavior.down`（`PV:892`）；EPUB 识别器未设（`PTS:3334-3348`），
   靠 `_downAt` 兜（`PTS:2434`），但 `_start` 里 `_hitAt(local)` 仍用偏移后的点（`PTS:2509`）
   ⟹ *起点偶发偏一个字*。

## 4. 结论：EPUB 应该照 pdfrx 改哪几处（按优先级）

**P0-1 坐标口径改成「全局点 + 当帧纸矩形」**
文件 `app/lib/reader/paged/paged_text_selection.dart`：`_PaperSelectRecognizer`（3334-3348）与
`_start/_update/_finish`（2428/2536/2622）。改法：识别器同时带 `globalPosition`，落点统一换算
`(global - paperScreenTopLeft)/_k`，`paperScreenTopLeft` 取已有的 `measurePaper()`（1986）——
这一步去掉「滚动后不跟手」的根因（对应 `PV:3035-3048` 的 `_globalToDocument`）。

**P0-2 去掉纸矩形硬截断，命中范围改成「舞台内的全页几何」**
文件：同上 `_hitAt`（2183-2195）、`_update`（2536-2589）；`hybrid_main.dart:_pagedHitOnOtherPaperUncached`
（5985-6008）。改法：在 `_pagedPaperSlots`（`HM:5641`）之外补一份「全页几何表」（页号 → 纸张矩形可算，
不必建 widget），纸上命中失败时按舞台点遍历全页几何；保留 pdfrx 的 8 单位容差语义（`PV:3248`、`3272-3274`），
而不是直接 null。

**P1 拖动中实时上报**
文件：`paged_text_selection.dart:_update`（2536-2589）+ `hybrid_main.dart:_onPagedSelection`（7030-7080）。
改法：`_preview` 变化时按 pdfrx 形状做 60ms 防抖回调（`PV:1723-1736`），宿主把 `_sel`/`_pagedFragments`
当「基座 + 快照」增量更新（这套语义宿主已有，见 `HM:9174-9178`）。

**P1 边缘自动滚动**
文件：`app/lib/reader/paged/paged_stage.dart`（新增 ticker 与 `_setOff` 调用）+ 选择层把当前指针全局位置报给
舞台。形状抄 `_scrollSelectionHandle`（`PV:4105-4127`）：边带 48px、最大 600px/s。

**P2 按下点与识别器参数对齐 pdfrx**
文件：`paged_text_selection.dart` 的 `RawGestureDetector`（3187-3201）。改法：识别器构造里设
`dragStartBehavior: DragStartBehavior.down`（对照 `PV:892`），之后 `_downAt` 兜底可删。

**P2 手势裁决收敛到一处**
文件：`paged_capture_layer.dart` 的 `_live`/静态转发（387-464、966-988）与 `paged_text_selection.dart:_claims`
（2230-2280）。改法：不再「每个活层都接」，改成按几何选出**唯一** owner 再转发（pdfrx 只有一层
GestureDetector + `panAllowedAt` 一个判据，`PV:819-823`、`PV:885-908`）。
