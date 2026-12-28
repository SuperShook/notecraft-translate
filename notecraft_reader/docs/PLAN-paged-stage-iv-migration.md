# 一屏档迁移到 px_iv：可执行补丁计划

> 目标：`PagedPageStage` 与 PDF / 连续档共用 **同一个** `px_iv.InteractiveViewer` 通道，
> 使惯性、边界、滚轮、中键、手势门控四处**由同一段代码决定**。

## 0. 现状（已核实，行号为准）

| 位置 | 内容 |
|---|---|
| `paged_stage.dart:2118` | `final ScrollController _scroll` |
| `:2121` | `final PagedWheelAccumulator _wheel` |
| `:2140-2150` | `_restoreAnchor()` → `_scroll.jumpTo(...)` |
| `:2160-2182` | 滚轮滚动 → `_scroll.jumpTo(...)` |
| `:2186-2195` | 中键平移 → `_scroll`（注释：「单页档的位移真值是 [_scroll]」） |
| `:2204` | `_scroll.addListener(_reportAnchor)` |
| `:2304` | `SingleChildScrollView(controller: _scroll, physics: …)` |

## 1. 四步改法（每步都能单独编译）

### 步骤 1：加矩阵真值（共存）
- 新增 `final TransformationController _tx = TransformationController();`
- 新增 `double get _offY => -_tx.value.storage[13];`
- 暂时**保留** `_scroll`，两者并存 → 编译通过、行为不变。

### 步骤 2：换容器
- `:2304` 的 `SingleChildScrollView(...)` → `px_iv.InteractiveViewer(`
  ```
  constrained: false,
  scaleEnabled: false,          // 倍率烘在纸里（与连续档一致）
  panEnabled: widget.scrollEnabled && !PagedCaptureLayer.frozenSelected.value,
  boundaryMargin: EdgeInsets.zero,   // 手动夹，与连续档一致
  transformationController: _tx,
  onInteractionEnd: …, onInteractionUpdate: …,   // 只打日志，确认速度到手
  child: <原来的内容树>
  ```
- `_tx.addListener(_readMatrixBack)`；`_readMatrixBack()` 里 `_offY = -m[13]`，越界 `_maybeClamp()`。

### 步骤 3：切三处读数
- `_restoreAnchor()`：`_scroll.jumpTo(px)` → `_tx.value = Matrix4.translationValues(0, -px, 0)`
- 中键平移：`_scroll.jumpTo` → `_tx.value = _tx.value.clone()..translate(0, -d.dy)`（与 PDF 同）
- `_reportAnchor()`：读 `_offY`（不再读 `position.pixels`）

### 步骤 4：删旧
- 删 `_scroll`、`_wheel`、`_scroll.addListener(...)`、physics 参数、`SingleChildScrollView`
- 滚轮交给 IV 的 `onWheelDelta`（步长用 `kViewWheelStepRatio` = 0.2 视口）

## 2. 三项守卫（防回归，必须跑完再交付）

| 守卫 | 做法 | 通过判据 |
|---|---|---|
| **P2 等式探针** | 步骤 2 期间同时打印 `_scroll?.pixels` 与 `_offY` | 差 < 0.01，证明换算等价 |
| **P3 锚点 diff** | 改造前后各跳转同一条笔记，比对笔记文件 `rect:` 行 | 数值完全一致 |
| **P4 气球跟随** | `offsetNotifier` 每帧仍发布 | 批注气球跟着页面走、不停原地 |

## 3. 交付判据

1. `flutter analyze` 0 error；
2. 构建 → 部署 → 用 `docs/ACCEPT-epub-pdf-parity.md` 的动作表：PDF 一遍、EPUB 一遍；
3. 惯性、滚轮、中键、门控四项**由同一段代码决定**（代码审查即可确认，不再依赖手感）；
4. 失败即 `git checkout refactor-checkpoint-20261202 -- app/lib/reader/paged/paged_stage.dart`。

## 4. 与笔记链路的关系（用户最关心）

| 元件 | 依赖 | 是否受影响 |
|---|---|---|
| 高亮 `PagedMarkPainter` | 纸张坐标 `rects` | ❌ 不受影响 |
| 手柄 / 幽灵手柄 | 同上 | ❌ |
| 命中 | 纸张坐标 + `measurePaperGlobal` | ❌ |
| 笔记锚点 `rect:` 行 | `_reportAnchor` 换算 | ⚠️ 必须逐位相同（P3 守卫） |
| 批注气球 | `offsetNotifier` | ⚠️ 必须继续发布（P4 守卫） |
## 5. 交接状态（2026-12-03 04:xx）

已完成并 `analyze` 0 error：
- `_tx` / `_offY` 字段（步骤 1）；
- `import 'package:pdfrx/src/widgets/interactive_viewer.dart' as px_iv;`；
- `_setOffY(double px)` —— **唯一**写位移的入口；
- `_restoreAnchor` 内一处 `_scroll.jumpTo(...)` 已改为 `_setOffY(_offY + amount)`。

未完成（必须同一次改完才能编译）：
1. `_restoreAnchor` 里**格式化后变成三行**的那处 `_scroll.jumpTo(` + `(p.pixels + amount).clamp(...)` + `)` 仍在（约 :2302）；
2. `autoScrollAtGlobal` 里 `_scroll.hasClients` 守卫；
3. 滚轮 `_wheel.feed(...)` → `_setOffY`；
4. 中键 `_scroll.jumpTo` → `_setOffY(_offY + d.dy)`；
5. `_reportAnchor()` 读 `_offY`；
6. 容器 `SingleChildScrollView(...physics...)` → `px_iv.InteractiveViewer(...)`（约 :2350）；
7. 删 `_scroll` / `_wheel`。

回退：`git checkout refactor-checkpoint-20261202 -- app/lib/reader/paged/paged_stage.dart`。

## 6. 最后一处（惯性缺口的根因与改法）

诊断（2026-12-03 定位，`paged_stage.dart:2438/2469`）：
```
final double viewportH = cons.maxHeight.isFinite ? ... ;
child: ConstrainedBox(constraints: BoxConstraints(minHeight: viewportH), child: Center(child: widget.child))
```
`px_iv.InteractiveViewer(constrained: false)` 按**子级真实尺寸**算可平移范围；
子级高 = 视口高 ⟹ 行程 0 ⟹ 松手后惯性第一步即被 `boundaryMargin: zero` 夹回 ⟹ 「跟手有、松手不甩」。

改法：把子级高度改成「视口高与纸面显示高的较大者」：
```dart
child: SizedBox(
  width: viewport.width,
  height: math.max(viewportH, _paperDisplayH()),   // 纸面显示高（已含 zoom）
  child: Center(child: widget.child),
)
```
`_paperDisplayH()` 取 `widget.measurePaperGlobal?.call()?.height ?? 0`（已含 zoom），
或由宿主把纸面显示尺寸传进来（更稳，避免 build 期读 RenderObject）。
判据：放大后 `height > viewportH` ⟹ 行程 > 0 ⟹ 甩动有惯性；未放大时相等 ⟹ 不会乱挪画布。

同样要做的一处已完成：`_tx.addListener(_reportAnchor)`（原先 `_scroll.addListener` 已无 clients，笔记锚点不更新）。

## 7. 范围确认：**所有连续视图都必须有惯性**（用户 2026-12-03）

| 档位 | 组件 | 内容尺寸（决定行程） | 惯性 |
|---|---|---|---|
| 纵向连续 | `PagedScrollStage`（`horizontal:false`） | `_totalH`（整本总高） | ✅ 已由 px_iv 提供 |
| 横向连续 | `PagedScrollStage`（`horizontal:true`，`:420-431`） | `_contentW`（横排总宽） | ✅ 同上 |
| 双页连续 | `PagedScrollStage` + `twoUp` | `_rowW` × 行数 | ✅ 同上 |
| 一屏档 | `PagedPageStage` | **仅视口高（行程 0）** | ❌ 待改（§6） |

要点：三种连续档**共用同一个 `PagedScrollStage`**，所以它们的惯性来自同一段代码——
只要 §6 的修复不碰 `PagedScrollStage`，连续三档的惯性不受影响。
验收时三种连续档各甩一次（纵向 / 横向 / 双页），都要有滑行。

## 8. 结构对齐：把一屏档并进 PagedScrollStage（最终方案）

### 8.1 为什么（与 pdfrx 结构对照）

| | pdfrx（PDF） | 我们（EPUB） |
|---|---|---|
| 容器 | 一个 PdfViewer + InteractiveViewer | 三个：PagedScrollStage / PagedPageStage / PagedPageView |
| 档位差异 | 只换 layoutPages 回调 | 换组件 + 换滚动机制（_tx vs _scroll） |
| 惯性 | 永远同一个 IV | 两套，一屏档长期没有 |

### 8.2 步骤（一次做完，analyze 验证）

1. host 约 :6047 的 PagedPageStage( 调用点改成 PagedScrollStage(：
   pageAt:(i)=>该页 widget；twoUp；currentPage；onPage；jumpToken/jumpPaperY/restorePageAnchor 原样；horizontal
2. PagedScrollStage 补上 PagedPageStage 独有能力（不新写）：jumpToTop、onWheelTurn
3. 编译通过后按 docs/ACCEPT-epub-pdf-parity.md 验四档
4. 全部通过后删 PagedPageStage / PagedPageStageState（约 400 行纯清理）

### 8.3 回退
git checkout refactor-checkpoint-20261202 -- app/lib/reader/paged/paged_stage.dart app/lib/hybrid_main.dart
（会同时撤掉今天已完成的 px_iv 与常量对齐，慎用）
