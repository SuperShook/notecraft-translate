# PDF 手柄拖动：已冻结结构（v0.2-handles-ok）

> **⚠️ 警告：本文件描述的结构已经验证可用，非必要不得改动。**
> 改动前先读「为什么不能动」一节。历史上这里被反复改坏十余次。

## 结论：手柄必须用 Listener，不能用 GestureDetector

位置：`app/vendor/pdfrx/lib/src/widgets/pdf_viewer.dart`
搜索 `pdfrxAnchorAPositioned` / `pdfrxAnchorBPositioned`。

```dart
Positioned(
  key: const Key('pdfrxAnchorAPositioned'),
  left: aLeft, right: aRight, bottom: aBottom,
  child: MouseRegion(
    cursor: ...,
    onEnter/onExit/onHover: ...,
    child: Listener(                    // ★ 必须是 Listener
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) => _onSelectionHandlePointerDown(_TextSelectionPart.a, e),
      onPointerMove: (e) => _onSelectionHandlePointerMove(_TextSelectionPart.a, e),
      onPointerUp:   (e) => _onSelectionHandlePointerUp(_TextSelectionPart.a, e),
      onPointerCancel: (e) => _cancelSelectionHandleDrag(),
      child: WidgetSizeSniffer(
        key: Key('anchorA'),
        child: anchorA,
        onSizeChanged: (rect) { _anchorARect = rect.toLocal(context); _invalidate(); },
      ),
    ),
  ),
)
```

共用逻辑（`GestureDetector` 与 `Listener` 两条路都调）：

- `_startSelectionHandleDrag(part, globalPosition)`
- `_endSelectionHandleDrag(part, globalPosition)`
- `_onSelectionHandlePointerDown / Move / Up`

## 为什么不能改回 GestureDetector

`InteractiveViewer`（外层缩放/平移）会先接受手势，`GestureDetector` 必须和它抢**同一个手势竞技场**，抢不过。

失败时的三条日志同时成立（曾是死结）：

| 观测 | 说明 |
|---|---|
| `HANDLE RENDERED` 有、`hover` 有 | 手柄在命中链里，鼠标确实压在它上面 |
| 页面层 `TEXT PAN START` 从未出现 | 页面层没抢到 pan |
| 手柄 `HANDLE PAN START` 从未出现 | 手柄也没抢到 pan |

两个都没拿到 ⟹ 竞技场被 `InteractiveViewer` 拿走了。

`Listener` **不进手势竞技场**：pointer down 之后 move/up 会一直路由给它。这是结构性绕开。

## 其他纪律（都试错过，别重犯）

1. **不要给手柄套 30×30 居中容器。**
   `Positioned` 按「左上角贴锚点」摆放，居中会让圆点整体右下偏移 15px，看起来"手柄远离高亮"。
   手柄尺寸就是 `_PdfNativeHandleDot` 的 11px 圆点，由 `buildSelectionHandle` 决定。

2. **不要加"让路判定"。**
   曾加过 `_isOnSelectionHandleDoc` / `_textPanStartIfNotOnHandle` / `_textPanUpdateIfNotOnHandle` 一整套，
   试图让页面层在指针靠近手柄时退出命中。那不是根因，且判据跨坐标系必然误判。
   现在页面层的 `onPanStart` 仍保留（文字拖选靠它），但**不需要为手柄做任何让路**。

3. **`Listener` 的坐标字段是 `event.position`（全局），不是 `event.globalPosition`。**
   后者不存在，会编译失败。

4. **不要停掉页面层的 pan 回调。**
   `onPanStart: _onTextPanStart` 就是文字拖选本身，停掉它 ⟹ 文字选不中。

## 相关但独立的机制

- `_onPdfSelection` 开头有 `if (_pdfFeedingRange) return;`
  我们自己`setTextSelectionPointRange` 喂范围会触发回调，那次回调不处理，
  否则「喂进去的段」会被当成用户新选中，污染片段表。
- `_abandonPagedSelection` 开头有 `if (_pdfHandleDrag || _pdfPressOnHandle) return;`
  按下手柄时浮窗的 TapRegion 会回调到这里，不能让它清掉选区。

## 回归验证（改这里之后必做）

1. 拖选文字 → 能选中
2. 点高亮 → 选中笔记，出现手柄
3. **拖手柄 → 能拖，松手后高亮范围变化**
4. 滚轮翻页正常
5. `flutter test` 999 全过


---

# 附：EPUB 与 PDF 的体感对齐（v0.4）

用户要求「两边的体感一致，逻辑以成熟的 PDF 为准」。以下三条是已落地的对齐点，
**改动前先读这一页**。

## 1. Ctrl + 点中的笔记 → 追加成段（分段笔记）

- PDF：`_onPdfSelection` 里设 `_pdfAppendToMark` 并 `_applyAppendToSelectedNow()`
- EPUB：`_onPagedSelection` 里 `_appendSegmentToSelectedEpub(sel)`

两者都必须**排在「清选中态」之前**，否则追加失去目标。

⚠️ `pagedPressAction` 里 `blank` 分支的顺序不能反：

```dart
if (additive) return PagedPressAction.ignore;        // Ctrl 追加优先
if (editingMark) return PagedPressAction.exitMarkEdit; // 否则才退出
```

顺序反了 → 按 Ctrl 拖选时先被判 `exitMarkEdit` → 选中目标被清 → 追加退化成新建。
（日志实证：`SEL(E) additive=true mark=false`）

## 2. 不能重复录入「已属于这条笔记的字」

- PDF：`_isOldFragmentOf`
- EPUB：`pagedTrimSegmentAgainstOwn`

整段都被覆盖时返回 null = 本次追加不做任何事。

⚠️ 同一条笔记内部，拖手柄造成**部分重叠**时两边都只删「被完全包含」的段
（`pagedPruneContainedSegments`），不会合并部分重叠。这是已知缺口，不是 bug。

## 3. 多段笔记：每段一对抓手

- PDF：`PagedMarkGhostHandlesPainter`（画除 activeSeg 之外的段）+ `pagedGhostHandleHit` 命中
- EPUB：同一套组件，接在 `PagedPaperSelectionLayer` 上
  - 参数：`activeSeg`、`onGhostHandleTap`
  - 层内 `_dragSeg` 记住「这次拖的是哪一段」，`_activeHandles()` 按它取几何
  - `_edgeAt` **只把被拖那一段**交给 `pagedMarkEdgeSelection`，否则它取第一段的起点
    当 `_from` ⟹ 拖第二段会把两段连成一条
  - `_anyHandleAt` 只给光标用（`_handleAt` 仍只问第一段，因为拖动要知道是哪一段）
  - `_hoverSeg` + `_hoverMark`：画笔加粗要加粗**命中的那一段**，否则永远闪第一段

光标用 `SystemMouseCursors.move`（与 pdfrx 原生手柄一致，四向箭头）。

## 4. 短选（≤3 字）不要被当成「点空白」

选 1–3 个字时移动距离 < `kTouchSlop`（18px），会被「点击 vs 拖动」判定归到点击。
所以 `_PdfMarkLayer` 抬手的最终判定里必须有：

```dart
if (widget.hasSelection?.call() ?? false) return;   // 在选字，不是点空白
```

## 5. 浮窗锚点与避让区必须同一套换算

`_paperRectsBoxOnStage(page, paperRects)` 是**唯一**的「纸张坐标 → 舞台」换算：

- `_pagedMarkAnchorOnStage`（贴靠点）
- `_selRectOnStage`（避让区）

`_selRectOnStage` 曾只用 `_paperOnStage`，那张纸只有 EPUB 登记过 ⟹ PDF 恒为 null
⟹ 重新选中笔记时浮窗压在笔记上（「那套定位代码像没执行」）。

另：`_selectPagedMark` 里 **先定 `_pagedSelectedSeg`，再算锚点** —— 反了就会用上一次的段号。
