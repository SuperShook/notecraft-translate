# 交接 · 分页 EPUB 渲染（阅读框架现状 + 遗留问题清单）

> **这份文档的唯一目的**：让下一个会话（或我自己换窗口后）在 5 分钟内知道
> 「这套东西现在是什么状态、哪里还有问题、为什么当初那么设计」。
>
> 写于 2026-10-21，接力点：笔记工具开发之前。
> 上一次基线：`dart analyze lib` 干净、`flutter test` **927 全过**。

---

## 0. 一分钟上手

| 项 | 值 |
|---|---|
| 仓库 | `H:\DSH workspace\notecraft\app`（Flutter Windows 桌面） |
| 阅读器入口 | **`lib/hybrid_main.dart`**（自带 main；**不是** `main.dart`） |
| 构建 | `flutter build windows --release -t lib/hybrid_main.dart` |
| 部署 | `robocopy build\windows\x64\runner\Release → H:\DSH workspace\demo\notecraft-demo /E`（**永不 /MIR**） |
| 用户的快捷方式 | **「Notecraft 阅读器（演示）.lnk」** ← 只认这个 |
| 大文件 | `hybrid_main.dart` 约 6400 行、`paged_text_selection.dart` 约 1900 行 |

### 环境坑（都踩过，别再踩）

1. **`flutter test`/`build` 不能走前台管道捕获** —— 会永久挂死。必须
   `run_in_background: true` + `*> 日志` 再读日志。
2. **不要 `flutter clean`** —— 会删掉已恢复的 NuGet 包，导致构建失败。
3. **DSH 的 `ops_*edit` 保留 mtime** —— Flutter 增量构建会 no-op。改完要
   touch `lib/**/*.dart` 再构建。
4. **不要用 PowerShell `Set-Content` 改 .dart** —— 会把 LF 写坏。
5. 部署后**必须核对 `data\app.so` 的 SHA256 与构建产物一致**，否则用户打开
   的还是旧版（这个坑让用户以为「改了没生效」，浪费过一整轮）。

---

## 1. 架构：一条渲染链

```
BookSource（epub_source.dart / pdf_source.dart）
   │  pageSizeAt / render(RenderRequest) → PageContent
   ↓
VectorPage（EPUB）  /  RasterPage（PDF）
   │  draw(Canvas)  —— point 坐标，缩放靠 canvas.scale
   ↓
PagedPictureCache（把 VectorPage 录成 ui.Picture，按 book+page+paper 缓存）
   ↓
PagedPageView → BookPageCanvas → CustomPaint(_VectorPainter)
   ↑
PagedPaperSelectionLayer（选择/标记，手势层）
PagedInkLayer（手写墨迹，手势层）
```

**布局层**：`PagedScrollStage`（连续档，ListView.builder）/ `PagedPageStage`
（一屏档，SingleChildScrollView）。两者都由 `paged_stage.dart` 提供。

---

## 2. 关键设计决定（改之前先读理由）

### 2.1 换主题 = 只换色，不重排

`epub_source.dart` 的 `recolorOnly(colors)`：复用页表与章槽，只把每页的
`TextPainter` 换颜色。**不要**改回 `relayout()` —— 那是整本重排（786 页约 1 秒）。

**前提**：字号 / 行高 / 纸尺寸都没变。改字号档时**必须**走 `relayout()`。

### 2.2 子 span 不写颜色，继承根 span

`epub_layout.dart` 的 `_buildPainter`：每个 run 的 span **只有链接才自带
color**，其余从根继承。

**为什么**：早先每个 run 都写死 `color: colors.text`，于是换色必须递归改整棵
span 树；漏一层就出现「探针读到新色、屏幕还是旧色」。这条 bug 花了好几轮才
定位，最后是靠 `[paint]` 探针打在 `painter.paint()` 那一行才抓到。

### 2.3 翻页用**槽位 key**，不用页号 key

`hybrid_main.dart` 的 `_paperSlotKey(pane, index)`（不含页号）。

**为什么**：用页号做 key，翻页会销毁 `PagedPageView` 的 State，它的
`_last`（上一帧内容）跟着丢 → 必然先画一帧占位 → 用户看到「翻页闪一下」。

### 2.4 `_last`（上一帧内容）只在同页同纸时复用

`paged_page_view.dart` 的 `_LastRendered{content, page, paper}`。

**三个值必须同时更新**（合成一个不可变对象就是为此）。早先是三个独立字段，
漏更新 page/paper 会让**上一主题的旧内容顶上来** —— 屏幕「纸变了、字没变」。

### 2.5 主动跳页用 `jumpToken`，不能用 `currentPage`

`paged_stage.dart` 的 `jumpToken` + `hybrid_main.dart` 的 `_pagedJumpToken`。

**为什么**：`currentPage` 同时是「用户滚到哪了」的上报。拿它驱动滚动会形成
滚→改页→拽回→再滚 的死循环（用户报的「切换页面 epub 乱翻」）。

- 导轨 / 目录 / 键盘跳页 → `_setEpubPage(page)` → `jumpToken++`
- 用户自己滚动 → `_setEpubPage(page, fromScroll: true)` → token 不变

### 2.6 越界即断笔（超链接笔豁免）

`paged_ink_layer.dart` 的 `pagedInsidePaper` / `pagedBreaksOnLeavingPaper`。

用户要求：「笔迹超过页面范围时断绝输入，只有超链接笔可以豁免」。
**不把越界点夹回边界继续画** —— 那会在纸边拖出一条没画过的直线。

### 2.7 笔迹用 perfect_freehand，参数全部显式写死

见 `design/CONTRACT-perfect-freehand-v1.md`（**必读**，它记录了三处实测坑）：

| 参数 | 值 | 理由 |
|---|---|---|
| `thinning` | 1.0 | 半径公式 `size*easing(0.5-thinning*(0.5-p))`，填 1.0 后括号内 = p |
| `smoothing` | 0.0 | 它决定轮廓点间距（随点密度走 ⟹ 抽稀改形状） |
| `streamline` | 0.0 | **按点数做平滑，实测 17 倍偏差**；防抖改由我们在送库前做 |
| `simulatePressure` | false | 库注释：true 时「输入点的压力完全不被使用」 |
| `isComplete` | true | 不依赖默认值 |
| `customTaper` | 显式给 | 不给会退化成整笔总长，短笔收成橄榄形 |

**防抖**：`pagedSmoothByTime`（时间域指数滤波，送进 `getStroke` **之前**做）。
`streamline` 绝不能拿来当防抖强度。

### 2.8 压感必须按设备量程归一化

`paged_ink_layer.dart` 的 `pagedNormalizedPressure`：

```dart
(p - pressureMin) / (pressureMax - pressureMin)
```

**实测**：用户的 XP-Pen 报 `pressure=91..1024, min=0, max=1024`。早先直接
`clamp(0,1)` 把每个值都夹成 1.0 ⟹ 看起来「完全没压感」。**数据一直都有**。

### 2.9 Windows 笔会多发一个合成 mouse 指针

`pagedShouldDropDraftOnDown` + `PagedInkDraft.pointer` + `pagedPinchPointerKind`。

同一支笔会同时触发 `stylus` 与 `mouse` 两个 PointerDown：
- 捏合缩放里若两个都数进去 ⟹ 每一笔都在缩放页面
- 草稿若不认 pointer ⟹ 第二下清掉第一下的草稿，表现为「第一笔完整、第二笔一半、第三笔没有」

---

## 3. ⚠ 遗留问题清单（按严重度排序）

### P0 · 影响正常使用

**3.1 预渲染范围只有前 50 页**
`hybrid_main.dart` 的 `kPagedPrefetchPages = 50` + `_prefetchPages()`。
翻到 50 页之后仍在现场录取 Picture，会有一帧空白纸（不是 bug，但体验不连续）。
**要改**：改成「围绕当前页的滑动窗口」，或在空闲时继续向后预热。

**3.2 换主题仍有一帧空白纸**
`paperChanged` 时会丢弃 `_last`（必须，否则旧色压上来）。代价是那一帧没有文字。
**可改**：给纸张加一个同色的渐变遮罩，或延长 `AnimatedOpacity` 的淡入覆盖这一帧。

### P1 · 功能缺失

**3.3 笔迹参数没有 UI**
`docs/TODO-ink-smoothing-setting.md`。三个常数都是编译期常量：
`kPagedSmoothStrength = 0.55`、`kPagedSmoothTauMs = 12`、`kPagedPenBaseScale = 1.6`。
落在「设置菜单」最省事（与字号、页边距菜单同构）。

**3.4 笔迹不持久化**
`_pagedMarks` / `_pagedStrokes` 全在内存。落盘要沿用归档的
`_archive/annotations-v1/`（`NormRect` ÷ 纸张宽高）。

**3.5 tilt（倾斜）完全没接**
`perfect_freehand` 的 `PointVector` 只有 `x, y, pressure`，**不支持 tilt**。
侧锋、摇滚笔形这些要靠我们在几何层之上自己加。`PointerEvent` 有 `tilt`，
但没往 `Stroke` 里存过。

**3.6 橡皮半径无 UI**
`PagedEraserSettings.radius` 已经是 `ValueNotifier`（改它就能全局生效），但没有入口。

### P2 · 待验证 / 已知不完美

**3.7 PDF 四档视图刚改过，未充分实测**
`hybrid_main.dart` 的 `pagedPdfLayout` / `singleColumnPdfLayout` /
`singlePageFocusLayout` / `spreadFocusLayout` 是自定义 `layoutPages`。
- 一屏档：只摆当前屏，其余页给零尺寸 Rect
- 连续档：整本排下来，页间 `kPdfPageGap = kPagedPaperGap = 0`
用户验过「单页 vs 单页连续有区别了」，但**双页对开的页间横向间隙**、
**奇数页结尾**没逐项验。

**3.8 选择/标记跨页只支持同格**
`PagedPaperSelectionLayer.pane` 限定跨页只在同一格内（拆分的两格是两本独立的书）。
拆分档下的跨格拖选**不做**，这是有意的。

**3.9 字形级光标判定**
`pagedHitOnGlyph` 用于「变工字形」的判据。实测过「落字与字之间会闪回箭头」，
当前是行外接框扩 `kTextCursorSlop = 3.0`（对齐 pdfrx 的 `_hitTestMargin`）。
**这个值没在真机逐档验过**。

**3.10 双页并排时同一页可能出现两次**
`_paperKey` 注释提到「双页并排在最后一页会把同一页摆两次」。现已用槽位 key
绕开，但**末页不满时的摆法**没专门验过。

### P3 · 已知的历史包袱

**3.11 两套色板并存**
`Chrome`（UI 外壳，10 字段）与 `LayoutColors`（排版，7 字段）。曾在
`reader_main.dart` 与 `reader_screen.dart` 各有一份完全相同的
`LayoutColors` 构造（已合并）。**Chrome 与 LayoutColors 本身没合并** ——
合并会让排版层依赖 UI 字段、并波及 11 个测试文件，收益只是省一个 7 行的
`_pagedColors()`。**建议不要合**，除非先把两边字段收敛到完全一致。

**3.12 `_archive/annotations-v1/` 是归档代码**
12 个文件，**不要移回 lib**。里面的矩形归一化逻辑将来落盘时抄思路即可。

---

## 4. 关键文件地图

| 文件 | 职责 | 改动风险 |
|---|---|---|
| `lib/hybrid_main.dart` | 阅读器宿主：布局选择、翻页、主题、菜单、笔记栏 | **高**（6400 行，多处交叉） |
| `lib/reader/paged/paged_stage.dart` | 两种滚动容器 + 行数学 + jumpToken | 中 |
| `lib/reader/paged/paged_page_view.dart` | 一页的渲染与缓存失效 | 中（`_last` 的复用条件） |
| `lib/reader/paged/paged_picture_cache.dart` | VectorPage → Picture 缓存 | 中（键必须含 `layoutSeq` 与纸色） |
| `lib/reader/paged/paged_text_selection.dart` | 选择手势、蓝点、标记绘制 | **高**（1900 行，手势竞技场） |
| `lib/reader/paged/paged_ink_layer.dart` | 手写墨迹、压力、橡皮 | **高**（手势 + 绘制） |
| `lib/reader/paged/paged_selection.dart` | 纯命中测试与选区计算（可单测） | 低（**冻结语义**） |
| `lib/legacy/epub_engine/` | EPUB 解析与排版 | 中（`epub_layout.dart` 是排版核心） |
| `lib/engines/page_canvas.dart` | 纸张外观 + 内容绘制入口 | 低 |
| `lib/app/log.dart` | 本地日志（`NC_LOG=1` 才落盘） | 低 |

---

## 5. 调试手册（这次踩坑总结的方法）

### 5.1 症状 → 先查什么

| 症状 | 先看 |
|---|---|
| 屏幕没变但日志说变了 | **探针打的位置不对**。打到真正执行的最后一行（如 `painter.paint()`） |
| 颜色/内容不对 | 先确认「是不是有第二个对象在画」——同一帧画两次是常见形态 |
| 字没反色 | 查 span 树：颜色可能写在**子 span** 上，根 span 是障眼法 |
| 翻页闪 | 查 State 是否被销毁（key 变化）→ `_last` 丢失 |
| 自己滚被拽回 | 查是否有东西拿 `currentPage` 驱动了滚动 |
| 「改了没生效」 | **先核对部署产物的 SHA256**，再怀疑代码 |

### 5.2 开日志

```
$env:NC_LOG='1'
.\notecraft.exe
```

日志落在 **exe 同目录** `logs\notecraft.log`（不是 %APPDATA% ——
实测 Flutter release 进程里 `Platform.environment['APPDATA']` 取不到）。

**为什么写文件**：release 版 Windows GUI 进程没有控制台，`debugPrint` 的输出
没有任何接收者。这一条坑过好几轮。

### 5.3 像素级验证（不靠眼睛）

```powershell
Add-Type -AssemblyName System.Drawing
$img=[System.Drawing.Bitmap]::FromFile('<screenshot.png>')
$hist=@{}
for($y=90;$y -lt 560;$y+=2){ for($x=470;$x -lt 950;$x+=2){
  $c=$img.GetPixel($x,$y); $k=('{0:X2}{1:X2}{2:X2}' -f $c.R,$c.G,$c.B)
  if($hist.ContainsKey($k)){$hist[$k]++} else {$hist[$k]=1} } }
$hist.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 8
```

用颜色直方图判定「屏幕到底变了没有」。这次就是靠它确认「纸是 #241F17、
字还是 #1C1917」，从而否定了前四层日志的结论。

---

## 6. 环境变量

| 变量 | 作用 |
|---|---|
| `NC_LOG=1` | 开启日志落盘 |
| `NC_EPUB_WEBVIEW=1` | 逃生门：回到 WebView2 连续流 |
| `NC_EPUB_PAGED=0` | 显式关闭分页 |
| `NC_MODE` | single / singleScroll / spread / spreadScroll / split / splitHorizontal |
| `NC_FIT` | page / width / actual |
| `NC_ZOOM` | 初始倍率 |
| `NC_BOOK` | 书 key |
| `NC_THEME` | dark / light |
| `NC_PEN=1` | 开书即进笔模式 |
| `NC_NOCACHE=1` | 绕过 Picture 缓存（诊断用，会很慢） |

---

## 7. 交接时的工作纪律（上一轮用户的原话）

- 「按你说的做，我只负责验收」—— 方案由我定，但**不要擅自改需求**
- 「别自己造轮子」—— 先查现有依赖（`perfect_freehand` 早就在 pubspec 里）
- 「能代码实现的就代码实现，别动不动就加判定」—— 反对用零散守卫堆补丁
- 「给个反馈要精准、解释清楚」—— 用户不接受「改了但没生效」

**最重要的一条**：用户报「没变」时，先做**客观验证**（截图 + 像素采样），
不要用「我改了」代替「我看到它变了」。

---

## 8. 下一步（用户即将做笔记工具）

阅读框架这边**功能可用**，可以停在这里。做笔记工具时需要对接的点：

1. **标记模型**：`PagedMark{segments: [PagedMarkSegment{page, rects, text?, from?, to?}]}`
   —— 一条笔记 = 多段（Ctrl 多片段 / 跨页），不是一页一条
2. **坐标**：纸张坐标（point，原点纸左上角，420×630）
3. **落盘**：矩形转归一化（÷ 纸张宽高），见 `_archive/annotations-v1/`
4. **与笔记链的接缝**：见 `design/HANDOFF-notes-ink-v1.md`（S1 桥消息 /
   S2 `LocatableBook` / S3 纸尺寸 —— 后两条已裁定，第一条待做）
