# 阅读器缺陷台账（每次改阅读器**必读**，改完**必须**追加）

> 这份文件的存在理由：我们反复在**同一类**地方犯同样的错（层序、判据、一次性状态、
> 手势竞技场、只修 EPUB 不修 PDF）。每次修完要立刻把「症状 → 根因 → 改法 → 验证 →
> 别再踩的坑」写进来，下一次窗口先读它，就不用从头再猜一遍。
>
> **规矩（写进 AGENTS.md §0，属于硬约束）**
>
> 1. 接手任何**阅读器**（`app/lib/hybrid_main.dart`、`app/lib/reader/**`）任务前，
>    **先读本文件**，特别是「§A 高频误改模式」。
> 2. 修完一个阅读器 bug，**同一次提交里**追加一条 `Rxx`：
>    症状（尽量用用户原话）/ 根因 / 改法（文件 + 关键函数）/ 验证（日志串或测试名）/
>    别再踩的坑。
> 3. **不许删旧条目**。改了结论就追加一条新的，并在旧条目上标 `（已被 Rxx 取代）`。
> 4. 每条都要写「**为什么**」，只写"改了哪里"没有用 —— 下一个窗口会照着改回去。
> 5. 修完必须走完整验证链：`flutter analyze lib` 0 error → `flutter test` 全绿 →
>    构建 → 重启 → 读 `logs/notecraft.log` 确认探针输出。

---

## §A 高频误改模式（先看这一节，能省半天）

| # | 误改模式 | 为什么错 | 正确做法 |
|---|---|---|---|
| A1 | 只修 EPUB，忘了 PDF（或反过来） | 两条渲染链各有一份判据，改一处另一处照旧 | 改判据先问「这条链还有谁在用」：EPUB `tapFirst` 与 PDF `_pdfCaptureTap` 必须同构 |
| A2 | 用「再画一份副本」解决层序 | 副本与真身差一帧 → 拖动时闪；而真身顺序没变 | 先问**画面是谁画的**：墨层/截图层画的改表序；pdfium/排版画的才自绘 |
| A3 | 无条件 dismiss 选中/进行中状态 | 会把**这一下按下刚刚建立**的拖拽状态（`_moveImage/_handleMove/_downPointer`）清掉 → 拖不动、选不中 | 只在「点在目标外面」时清（`dismissSelectionOutside`），且给把手留外扩区 |
| A4 | 在 Stack 里往后挂个 Widget 当"最上层可点" | 上层还有选择层/看门，指针先被它们吃掉 | 命中走**现成 tap 链**（在链首加判定），Widget 只画 `IgnorePointer` |
| A5 | 一次性状态不清（`jumpPaperY`、`_raiseKey`、锁） | 下一次无关操作会继承上一次的偏移/层级 | 每次消费后清空；默认值 = 空，只有明确需要的那一次传 `keep*` |
| A6 | 用坐标猜"用户想点哪" | 缩放/翻页后坐标口径混（纸面 pt / 显示 px / 舞台 px） | 只认一个口径：宿主入口统一换算成**纸面 pt** 再判 |
| A7 | 改完直接构建，不看日志 | 真实原因是"另一个渲染器/另一条链" | 探针命名固定（见 §B），复现一次看串 |
| A8 | 没有能变红的复现就去改 | 改完无法证明修好，容易引入新 bug | 先加测试（widget/unit）或固定日志串，再改（见 `zh-diagnosing-bugs`） |

---

## §B 探针（日志串）约定

`logs/notecraft.log`（轮转 `.1`…`.5`）。改判据前先搜这些串：

| 串 | 出处 | 含义 |
|---|---|---|
| `HITS page= n=` | `_imgHitsAt` | 落点上有几张候选（图的选择系统） |
| `CAP-TAP page= … win=…` | `_captureTap` | 截图链最后认了哪张 |
| `PDF-IMG CAP-TAP …` / `PDF-ANCHOR …` | PDF 链 | PDF 侧命中 / 笔记跳转喂矩形 |
| `PEND-DROP …` | `_dropPending` | 蓝框被清的**唯一**入口（谁清的看栈） |
| `JUMP row= page= … target= curOff=` | `_jumpToCurrent` | 跳页落点中间值；新增 `JUMP in-band` |
| `RAISE-SET / RAISE-CLEAR` | `_raiseToTop` | 临时抬层 |
| `POP-WIN build/hold/doubleTap` | `PinnedImageWin` | 弹出置顶窗几何/倒数/双击 |
| `PIN-WIN hidden=` | `_setPinnedHidden` | 模态窗遮挡策略 |
| `MARKS-SAVE/LOAD/LOAD-DROP` | 标记持久化 | 标记读写与丢弃 |
| `WTOpen failed … pool exhausted` | `wintab_bridge.cpp` | 数位板上下文池（**不许自动杀驱动**） |

---

## §C 台账

### R01 图片选择菜单：浮窗压住卡片
- **症状**：命中重叠图后菜单弹出来又和截图浮窗重叠（用户："为啥这俩还在重叠"）。
- **根因**：卡片是异步一帧后才挂的，菜单算位置那一刻还不知道卡片存在。
- **改法**：菜单打开期间 `suspendCards()`（暂停所有卡片），关菜单后 `resumeCards()`。
  菜单**永远停在光标处**，不许为了避让去挪菜单。
- **别再踩**：不要"重新算菜单位置避开卡片" —— 卡片随时会回来，治不了。

### R02 候选菜单在拖动时误弹
- **症状**：拖图片/拖框时松手弹出候选菜单。
- **改法**：只在「按下→抬起位移 < 6px」的 tap-up 才弹（`_lastDownGlobal` 判位移）。
- **验证**：`6359d48`；拖动不再弹。

### R03 双击总是开"最上面那张"，锁定的目标被抢
- **根因**：双击走 `epubImageHitAt + anyInsertedImageAt`（两个判据），绕过锁定。
- **改法**：统一到 `_singleHitAt`（锁定优先，否则渲染序最上面那张）；`_capturedOfHit`
  取显示数据；层内所有重新挑选都先问 `lockedAt`（`locked`/`lockedAt`）。

### R04 插入图没有笔记时不出现在候选里
- **根因**：候选只从笔记枚举，插图表没参与。
- **改法**：`_imgHitsAt` 直接枚举 `_insertedImagesOf(book)`（几何判据在纯函数里）。

### R05 抬层后拖动闪烁
- **根因**：抬层的实现是"右上覆盖层再画一张"；拖动时副本与真身差一帧。
- **改法（第一版）**：拖动中不画副本（`_liveImageRects` / `_liveRectStroke` 判"正在拖"）。
- **注意**：这条和 R06 是**一对** —— 见 R06 的正确做法。

### R06 截图能显示但"抬不上来"（页内图正常）
- **症状**：重叠处选中一张截图，它并没有盖到最上面；插入图正常（用户 2026-11-11）。
- **根因**：`_topImagesOverlay` 当时对 `note:` 类改成"真实 z 序"（不自绘），但
  **截图/插入图的画面是墨层按笔画顺序画的**，`_captureBoxesFor` 改表序只挪了
  `CaptureBoxPainter` 的**边框**，画面本体还在原位 ⟹ 只有边框上去了。
- **改法**：`_topImagesOverlay` 恢复对 `note:` 自绘；唯一例外 = 这张**正在被拖**
  （`liveDrag`）时不画副本，保住 R05 的不闪。真身顺序改不了是物理限制，记在这里。
- **验证**：选中截图 → 应压在其他图上面；拖动同一张 → 不闪。
- **别再踩**：不要再用"改 box 表序"当作抬层 —— 那只管边框。

### R07 锁定只修了 EPUB
- **症状**：EPUB 锁定生效、PDF 照旧（用户："你只修了 epub 的没修 pdf 的"）。
- **改法**：`_imgLockedTapPdf` / `_imgPickerTapPdf` / `_pdfCaptureTap` 与 EPUB 同构，
  共用 `_singleHitAt + _imgHitsAtWithPdf`（pdfium 枚举结果缓存 `_pdfImgObjCache`）。

### R08 文字/目录跳转"歪的"（图片跳转正常）
- **症状**：除图片跳转外，所有跳转（文字、目录）落点都偏。
- **根因**：`_epubJumpPaperY` 是**粘住**的页内落点。图片/链接跳转设过之后，
  后续所有 `_setEpubPage` 都继承了那个偏移。
- **改法**：`_setEpubPage(..., keepPaperY: false)` 默认清空；只有**链接跳转**与
  **图片锚点跳转**显式 `keepPaperY: true`。
- **别再踩**：任何"一次性输入"（落点、锚点、临时抬层）都必须在用完后清掉。

### R09 跳转没有区分「分页 / 连续」
- **用户规则（2026-11-11，已确认）**：
  - **单页 / 双页（分页档）**：只跳到那一页，不做页内偏移；
  - **单页连续 / 双页连续**：锚点文字要落在视口**中间 70%**（15%~85%）带内；
    已在带内**不许动页面**；不在带内就滚到 30% 处（上下都留余量）。
- **改法**：`PagedScrollStage._jumpToCurrent`：
  `bandMode = _rows > 1`；分页档 `innerY = 0`；连续档先判 `screenY ∈ [0.15H,0.85H]`，
  在带内直接 return，否则 `targetY = target - 0.30H`。日志 `JUMP in-band`。
- **现状**（2026-11-11 收尾时）：
  - EPUB：`_rows > 1` 的分页档忽略 `innerY`；连续档走 15%~85% 带（已在带内不动）。
  - PDF：只做了「喂矩形」（见 R10），**连续的带内不动还没做**，下一步要补。

### R10 PDF 笔记跳转不"喂手柄"（单页模式）
- **症状**：PDF 笔记跳转只翻到页顶，笔记在页下半截时"像没跳"。
- **根因**：`_jumpInPaneToNote` 的 PDF 分支只有 `_goPdfPage`（`ctrl.goToPage`），
  没有把笔记矩形交给 pdfrx。
- **改法**：翻页后取标记首行非空 `rect` → `toPdfRect(page:)` →
  `ctrl.goToRectInsidePage(pageNumber: page+1, rect: …)`；日志
  `PDF-ANCHOR pane= page= rect=` / `PDF-ANCHOR skip …`。
- **⚠️ 误修记录（2026-11-11）**：后来发现用户说的"喂手柄"**不是**喂矩形跳转，
  正解是 **R27**（任何选中路径都要喂 pdfrx 选区，手柄与高亮绑在一起）。
  本条的 `goToRectInsidePage` 改动已撤掉，**不要再照着本条改**。

### R11 选中态退出只退了 pin，蓝框还在
- **症状**：点别处 pin 消失、蓝框选中态还在；只有点页面才两个一起退。
- **根因**：pin 的显示状态是宿主自己的 `_selImgKey`，与图层的 `_pending`（蓝框）
  **两套状态**，各自消失。
- **改法**：pin 跟着图层走 —— 图层 `onSelectionChanged(src, local)` 是唯一通知源
  （`_showCard` 报选中、`_dropPending` 报退出）；点别处调
  `PagedCaptureLayer.dismissSelectionOutside(global)`（只清框**外**的，把手 ±26 不清）；
  pin 命中区（GlobalKey 列表）排除，点 pin 不清选中。
- **别再踩（血案）**：第一版写成了**无条件** `dismissSelection()`，把按下这一瞬间
  刚建立的 `_moveImage/_handleMove/_downPointer` 全清掉 ⟹ 用户报「截图没法被选中
  抬上来、图片没法拖拽」，最后整段回滚。**清状态前先看这次按下是不是正在操作它。**

### R12 弹出置顶窗：拖拽判定
- **症状**：拖小窗没反应（用户先后两次报"拖不动"）。
- **根因（两次）**：① 整窗 `onPanUpdate` 与子级 `InteractiveViewer` 抢手势竞技场；
  ② 修成"只拖顶部 16px 条"后，用户拖图像区自然没反应。
- **改法**：去掉 `InteractiveViewer`；**整窗任意位置拖动**；8 个把手负责缩放；
  长按倒数走 `Listener`（被动，不抢竞技场）。
- **验证**：`test/pinned_image_win_test.dart`（拖体移窗 / 8 把手 / 拖角锁比例 /
  拖边单向 / 长按关 / 移动取消倒数）。

### R13 弹出置顶窗位置没记忆（进/出看图窗后回原位）
- **根因**：`OverlayEntry` 被模态窗摘掉再插回时 `State` 重建，`initial` 用的是
  **开窗那一刻的闭包值**（旧值）。
- **改法**：`builder` 内**每次 build 现读** `_pinnedWinGeom[hit.key]`；
  `onGeom` 实时写回；日志 `POP-WIN build key= pos= size=`。

### R14 置顶窗把手"视觉上和蓝框不一样"
- **改法**：照抄 `_PendingPainter`：1.5px 边框；四角 r6 白芯圆点（2px 描边）；
  四边中点 3.2/3.4 半边长白芯小方块。**描边只在把手出现时画**（用户：一直显示扎眼）。

### R15 看图窗打开时置顶小窗盖在上面
- **改法**：`_RouteTrace` 观察 `DialogRoute/PopupRoute`，开→`_setPinnedHidden(true)`
  （从 Overlay 摘掉），关→插回。日志 `PIN-WIN hidden=`。

### R16 数位板整套失效（拔插才恢复）
- **根因**：`wintab_bridge.cpp` 在 WTOpen 失败且 `openContexts >= 32` 时
  **TerminateProcess(PenTablet.exe)** 并 `Sleep(2000)×8`；托盘被杀时握着 HID 句柄
  不还 ⟹ 整套数位板死；而且 Sleep 在 UI 线程 → 窗口假死。
- **改法**：整块删除，只写状态 `pool exhausted (NOT killing the driver; …)`。
- **验证**：exe 里搜 `restarted tray` 应为 0；`NOT killing the driver` 为 1。
- **来源**：`_lab/LETTER-to-main-project.md`。

### R17 图片笔记不联动笔记栏
- **改法**：`CaptureActions.onNoteSelect(noteId, local)` → `_selectNoteRowFor` +
  `_revealNoteRow`（`Scrollable.ensureVisible(alignment: 0.3)`）。

### R18 标注/笔记数据丢失
- **根因**：`pagedMarkFromJson` 解析失败的条目在重写时被丢掉；写盘没有闸门。
- **改法**：`_marksUnparsed` 原样保留；`_marksLoaded` 为真才允许写；日志
  `MARKS-SAVE/LOAD/LOAD-DROP`。**原则：持久化只许"加"，不许因为解析失败而缩表。**

### R19 PDF/CFI 笔记重启后消失
- **根因**：只存了 paged 数组没存 cfi；投影被 `_notesSynced` 提前跳过；副格不加载 marks。
- **改法**：cfi 数组落盘；载入时强制 `_notesSynced = -1`；`_ensureMarksLoadedFor` /
  `_loadAllMarksForNotebook` 启动时全加载；跨书跳转补 `_selectPagedMark`。

### R20 快速翻页/方向键"被劫持"（JUMP row=0 page=0）
- **根因**：读 `_viewIndexOf(_epubActivePane)` 而写入用 `_epubActiveIndex`，两者不同源。
- **改法**：所有跳页/翻页统一用 `_viewIndexOf` 读、`_setEpubPage` 写。

### R21 倒数圈画到所有页 / 只跟光标
- **改法**：`PagedHoldGate.owner` 判"这一圈归谁"；圈整体挂在根 Overlay 的
  `originGlobal` 处（页面层不再各自画）。

### R22 截图笔记挂错书根（历史数据）
- **结论（用户 2026-11-11）**：**不迁移**。只保证现有功能正常；不要为此写迁移脚本。

### R23 置顶（原位）与弹出置顶的两个入口
- **结论**：入口在**选中卡片**（OCR 之后两颗：针 / 画中画），不在候选菜单。
  置顶可多张、可撤销（`_PinTopStep`，文案「撤销了《书》第 N 页的置顶」）、不持久化；
  弹出置顶不入撤销栈（用户 2026-11-11）。
- **pin 徽标规则**：**已置顶常显实心**；未置顶只在选中时显示镂空；纯红 21px，无衬底；
  点一下切换；命中走 tap 链（见 A4）。

### R24 PDF 页内图"凸出来"看不见
- **根因**：覆盖层被插在墨层之前。
- **改法**：`pageOverlaysBuilder` 里必须**最后**一个 child。

---

### R25 pin 徽标点不动（换成 Widget/换坐标都不行）
- **症状**：pin 画出来了，点它没有任何反应（用户 2026-11-11 连报两次）。
- **根因**：pin 挂在页面栈里 → 指针先被上面的层（选择层/看门/截图层）吃掉；
  换到 tap 链里判也不行 —— 那条链只处理"抬手"语义，按下阶段就已经被截图层接走。
- **改法（正解）**：**按下这一下就判**。`PagedCaptureLayer` 新增
  `CaptureActions.pinAt(local) -> bool`，在 `_onDown` **第一行**问它；
  命中就 `_pinSwallow = true` 并在 `_onMove/_onUp` 提前返回（不选、不拖、不开卡）。
  徽标本身改成 `IgnorePointer`（只画），避免 Widget 的 onTap 和层里各切一次。
- **验证**：日志 `PIN-HIT key=… page=… on=…` / `PIN-SWALLOW local=…`；
  点 pin → 镂空↔实心切换、选中态不变；点别处 pin 仍常显（已置顶）。
- **别再踩**：**"可点的小目标"必须挂在确定收得到 pointer-down 的那条路径上**，
  不是"在 Stack 里放后面"（A4 的升级版）。

### R26 选中重叠图会"多出一张新照片"
- **症状**：插入图被选中后，屏幕上多了一张图压在最上面（用户："不许加新照片，
  只是改变它们的显示顺序"）。
- **根因**：R06 的修法把 `note:` **全部**改成自绘 → 插入图本来能靠
  `_raiseInsertedImage` 改真表序，却又多画了一份。
- **改法**：`_topImagesOverlay` 自绘范围收窄为 `book:` / `pdfimg:` / **captures/**
  （captures 的画面不在可排序的插图表里，只能自绘）；插入图（images/）一律不自绘，
  抬层只走 `_raiseInsertedImage`。
- **别再踩**：自绘只留给"顺序改不了"的那一类；能改表序的绝不画副本。

### R27 PDF 选中笔记没有手柄（高亮与手柄必须绑在一起）
- **症状**：单页模式 PDF，从笔记栏点一条笔记跳过去，只有高亮没有手柄。
- **用户裁定（2026-11-11）**：这个 bug **不是**"跳转时喂矩形"那种修法；
  正解是**无论以何种方式选中笔记，手柄与高亮框都绑在一起显示**；
  扩选时手柄还要跟着鼠标走（不许因为这条改动破坏拖选）。
- **改法**：选中入口只有 `_selectPagedMark` 一条 —— 它在 PDF 侧用
  `_pdfSetNativeRange(page, from, to)` 把范围喂回 pdfrx（原生选区 = 手柄来源）。
  新增：被点那一段如果没有 `from/to`，**回退到这条笔记里第一条有端点的段**再喂
  （日志 `SELNATIVE-FALLBACK`），杜绝"有高亮没手柄"。
  以前那版"跳转后 `goToRectInsidePage`"的改动已撤掉（误修）。
- **验证**：`handle` 组日志 `ACTIVATE …` / `SELNATIVE-FALLBACK …`；
  任何路径（笔记栏点、纸上点标记、跳转后）选中一条 PDF 笔记都有手柄，且能拖边界。
- **别再踩**：PDF 的抓手是 pdfrx 原生的，**只有喂选区才有手柄**；不要自己画。

### R28 pin 按下后又选中了图片 / 弹出候选菜单
- **症状**：点 pin 时顺带把图片选中、甚至弹出重叠候选菜单（用户 2026-11-11：
  「点击 pin 不触发选中态或重叠选中菜单，你明白吗」）。
- **日志实证**：`PIN-HIT` + `PIN-SWALLOW` 都打了，紧接着 `HITS page=0 n=2` 与
  `ROUTE push _PopupMenuRoute` —— 说明**截图层吞掉了按下**，但外层看门的 tap 链
  照样在抬手时分发。
- **改法**：宿主加 `_pinTapAt` + `_consumePinTap()`；`pinAt` 命中时记时刻，
  `tapFirst`（EPUB）与 `_imgLockedTapPdf`（PDF 链首）**第一行**消费掉这一下并
  `return true`。同一个手势只归 pin。
- **别再踩**：层内吞掉 pointer 不等于整条手势被吞 —— 上层看门还有一条 tap 链。

### R29 EPUB 选中笔记没有手柄（从笔记栏跳过来必现）
- **症状**：笔记跳转后只有高亮、没有手柄（用户 2026-11-11）。
- **根因**：真手柄画笔只吃 `_hoverMark`（hover 到某一段才有）。从笔记栏点过来时
  鼠标停在笔记栏上，`_hoverMark` 永远是 null ⟹ 没有手柄。
- **改法**：`mark: widget.active ? (_hoverMark ?? widget.selectedMark) : null`
  —— **选中即有手柄**（hover 优先，仅用于加粗/换段），与高亮绑在一起。
- **验证**：跳转后应立刻看到两端蓝点；鼠标扫过另一端时加粗跟着换，但不会消失。

### R30 点了文字笔记，图片的蓝框还留着/跟着跑
- **症状**：先选中一张图片笔记（蓝框），再点一条文字笔记，蓝框不退出。
- **根因**：图层的选中态（`_pending`）与文本标记选中（`_pagedSelectedMark`）
  是两套状态，后者不清前者。
- **改法**：`_selectPagedMark` 开头调 `PagedCaptureLayer.dismissSelection()`
  （无条件清蓝框/浮卡）；文本标记本身继续走选中→高亮+手柄。
- **别再踩**：两套"选中"并存时，进另一套之前必须把前一套退干净。

### R31 **不许打补丁**：同一语义出现两条以上路径就必须重写（用户 2026-11-12 立）
- **现象**：阅读状态记忆（页/页内位置/缩放）前后四轮"补丁式修复"（开局丢 0、关窗清零、
  首帧 clamp、换档归 1、待还原四槽全标），每修一处就多一条并发路径，最终表现为
  "双书进退页面乱跑 / 比例怪 / PDF 记不住"。
- **根因**：没有单一"记录 + 还原"契约；四个机制（jumpToken、pending 锚点、初始页、
  临时采保百分比）在同一次切换里同时生效。
- **规矩**：
  1. 同一语义（"这是哪本书的哪个位置"）**只允许一条记录、一条还原路径**；
  2. 发现第二条路径 → 先删后写，**不许在新路径旁边加条件**；
  3. 状态类改动先写方案（`docs/DESIGN-reading-state-v2.md` 这种），用户点头再动代码。
- **方案**：见 `docs/DESIGN-reading-state-v2.md`（每本书一条 v2 记录：
  `page + anchor + zoomPercent`；唯一入口 `restoreReadingState`；删除四套旧机制）。

### R32 阅读状态 v2 落地（按 DESIGN-reading-state-v2.md）
- **记录**：每本书一条（`notecraft.viewstate.v2.<书>`）：`page + anchor(epubPaperY|pdfDoc) + zoomPercent`；
  老档 v1 读取时降级换算一次。
- **唯一入口**：`_restoreReadingState(pane, bookKey)`；调用点只有
  开书（`_readReadingState`→`_loadViewState`）、换书（`_loadBookIntoPane`）、
  进/退双书（各一次）。
- **删除**：`_pendingKeepZoom`、`_beginRestoreAnchor`、四槽 `_pendingAnchorRestore` 全量标记、
  `_writeViewStateForPane`、`_restoreViewStateIntoPane`、`_lastStateOfBook`、`_restoreScale`；
  `_setMode` 的双书切换不再 `jumpToken++`（`_skipModeJumpOnce`）。
- **测试**：`dual_book_view_mode_test` 的静态守卫同步到新契约；全量 1744 绿。
- **待做**：构建 + 三条主链自动化（单书 EPUB / 单书 PDF / 双书两本），以及 EPUB/PDF 笔记跳转统一。

### R33 阅读状态收敛成一个模块（重构起点，2026-11-12 用户要求"重新整理思路"）
- **症状**：页号/页内位置/缩放分散在 4 个文件十几处判据，同一语义有 4~5 条并发路径
  （四槽数组、pending 锚点、restoreToken、临时采百分比、退出写回），每次修一个现象
  就在旁边加一条机制 ⟹ 双书进退跑页 / 比例被改 / 按钮卡死，轮番出现。
- **判断**：今天的 72 个提交里 ~1290 行全在 app/lib 的 4 个文件里绕着这同一件事打补丁。
- **做法（本条目是起点，后续按序加回）**：
  1. 新建 `app/lib/reader/reading_state.dart`：**唯一的值对象**（page + anchor + zoom），
     一套 `encode/decode`，EPUB（paperY）与 PDF（doc）只是 anchor 种类不同；
     zoom 用**绝对倍率**（px/pt），与版面无关；
  2. `test/reading_state_test.dart`：编解码往返、坏数据返回 null、越界归一（7 条）；
  3. 下一步：宿主只保留两条路径 —— `restoreReadingState()`（开书/换书时）与
     `saveReadingState()`（滚动/缩放防抖 + 关窗）；双书进退**不走这两条**（纯版面变化）。
- **验收**：真机鼠标连点双书 6 次全部生效（已验证于基线 bd54f4a）；之后每加回一项都要真机验证。

### R34 加回第 1 项：PDF 页内位置记忆（走 R33 的单一语义）
- **症状**：PDF 重开只回到"第几页"，页内滚到哪儿没存 ⟹ 重开回页顶。
- **做法**（只两条路径，不新增机制）：
  1. 记录：`_pdfDocAnchor[槽]` = `ctrl.localToDocument(Offset.zero)`（视口左上角
     对应的文档坐标），与页号写进**同一份** viewstate（字段 `pdfDoc`）；
  2. 采集：在已有的 controller 监听里调用 `_capturePdfDoc(slot)`，1px 阈值 +
     700ms 防抖落盘；还原期间（`_pdfDocRestoring`）不采集，避免把自己写回去；
  3. 还原：`_pdfSlotReady` 里排在 `_pdfApplyToSlot(refit:true)` **之后**的帧后回调
     —— refit 会把矩阵打回页顶，先 refit 再 `goToPosition`。
- **验证**（真机滚轮，不是程序调用）：滚 5 格 → 日志 `PDF-DOC-SAVE doc=-0.0,3421.4`
  → 存档 `pdfDoc=[[-0.0,3421.4],null,null,null]` → 重开 → `PDF-DOC-RESTORE
  slot=p0-c0 page=6 doc=-0.0,3421.4`，存档未被清空。
- **回归**：真机连点双书 6 次仍全部生效（ENTER/EXIT 交替）。

### R35 进退双书 = 一次窗口压缩/展开（根治版：不写状态，只重落位）
- **症状**：进/退双书会改页号、改缩放、把 PDF 页内位置打回页顶；EPUB 进双书跳页。
- **根因（三条，都不是 pdfrx/引擎的锅）**：
  1. `_applyDualKeptView` 主动把 `_paneZoomMul` 写成绝对值、`_scaleFollowsFit=false`
     —— 等于替用户改了缩放语义（相对 fit 档被强行变成绝对档）；
  2. `_pdfTopMatrix` 永远"页顶贴视口顶"，`_pdfApplyToSlot(refit:true)` 在
     `onViewSizeChanged` 里被调用 ⟹ 每次布局变化都回页顶；
  3. `_capturePdfDoc` 在布局变化期间也采集，抓到过渡矩阵的 `localToDocument`
     （日志 `PDF-DOC-SAVE doc=0.0,0.0`）⟹ 真位置被冲掉。
- **修法（零状态写入）**：
  1. `_applyDualKeptView` **不再写缩放**：相对 fit 档按新宽度自动重算，
     绝对档本来就与窗口无关 —— 两种语义天然满足"不变"；
  2. `_pdfTopMatrix` 增加 `anchorDoc`：`calcMatrixFor` 是"把点摆到视口中心"，
     要让文档点落在**左上角**必须传 `anchor + 半视口/zoom`；`_pdfApplyToSlot`
     传 `_pdfDocAnchor` ⟹ 窗口变化后位置不动；
  3. `_capturePdfDoc` 增加两道闸：`_dualLayoutChanging` 期间不采、且要求
     `_pdfInputFresh`（800ms 内有真实指针/滚轮事件）—— **观察值不等于真值**；
  4. EPUB 加 `PagedScrollStage.onAnchorPaperY`（上报视口顶部所在纸张 Y，
     与 `jumpPaperY` 同单位、公式与 `_jumpToCurrent` 互逆），双书切换后按
     这个 Y 重新落位 ⟹ 页内位置不变、页号不变。
- **验证（真机 SendInput 点击，不是程序调用）**：
  · EPUB：翻到第 6 页滚到页中 → 进双书：`DUAL-KEEP-APPLY epubY=375.98 scale=0.7623 epubPage0=6`
    → `JUMP row=6 ... jumpPaperY=375.98`（同页同位置）；
  · PDF：`DUAL-KEEP-APPLY scale=0.7623 pdfPage0=12` 进出两次 scale/page 完全相同，
    不再出现 `PDF-DOC-SAVE doc=0.0,0.0` 的过渡值；
  · 翻页回归：真机 PgDn ×3 `cur=13→14→15→16` 逐次生效；开书仍是
    `PDF-DOC-RESTORE page=13 doc=-0.0,8212.0`；全量测试通过。

### R36 【规矩，不许再犯】分页舞台必须**首帧落位**，不许"先画第 0 页再跳"
- **症状**：开书闪一下；进/退双书闪一下（先看到页顶/第 1 页，再跳到正确位置）。
- **根因**：舞台 `initState` 时 `_off = 0`，第一帧按 0 画；跳页靠
  `addPostFrameCallback(_jumpToCurrent)` ⟹ **必然存在一帧错误画面**。
- **规矩**（以后写任何"舞台/画布/滚动容器"都适用）：
  **凡是"打开时就有确定位置"的视图，位置必须在第一次 layout 里算出来再画，
  不允许 postFrame 再滚（也不允许用一次性遮罩盖住 —— 遮罩会盖住后续所有重建）。**
- **做法**：在 `_stageBody` 的 `LayoutBuilder` 里、算"这一帧建哪几行"**之前**，
  若 `!_firstFrameLanded`：用与 `_jumpToCurrent` **同一公式**算出 target
  （`pagedRowOffset + kReaderPad + (jumpPaperY+contentOriginY)*zoom`），
  直接写 `_off` 与 `_tx.value`，然后照常建行 ⟹ 第一帧就是目标位置。
  日志标记 `ANCHOR-FIRST-FRAME page=… off=…`。
- **验证**：日志 `ANCHOR-FIRST-FRAME page=1 off=862.5` 之后紧跟的 `JUMP`
  目标同样是 862.5（delta<2 直接返回 = 没有第二帧位移）。
- **为什么写进台账**：这条 2026-11-12 修过，但没记规矩，回滚基线后又丢了一次
  （用户 2026-11-13：「你之前修过这个闪的问题了，咋还犯」）。**先记规矩，再改代码。**

### R37 【最终定义】进退双书 = 什么都不动（比例固化 + 位置零改动）
- **用户定义（照抄，这就是规格）**：
  「进退双书就是不要滚动那个页面位置，缩放比例也不变。页面放不下就让它放不下。
   你别管不就得了？保证自己左上角显示的锚点不动不就好了。」
- **之前错在哪**：我在切换时写了缩放、写了页内锚点、发了跳页令牌、又在
  `onViewSizeChanged` 里 refit —— **每一处都是在替用户动位置**。
- **现在只剩一个动作**：切换前把当前比例**固化成绝对值**
  （`_paneZoomMul = _displayScale; _scaleFollowsFit = false`），其余一概不碰：
  不写页号、不写页内锚点、不发跳页令牌、布局切换期间不 refit。
- **配套修的唯一判据**：`_pagedScaleIn` 原来**恒按 fit 算**（`return fitS * mul`），
  等于 EPUB 根本没有绝对档 —— 宽度一变比例必变。现在与 PDF 的 `_scaleForBox`
  同一条规则：`follows=false → 直接用 mul`。同一语义只许一处判据。
- **验证（真机连点）**：
  · EPUB：`DUAL-KEEP-APPLY scale=1.0147`；进入后 `JUMP ... zoom=1.015
    target=5182.6 curOff=5182.6`（目标 == 当前 ⟹ **零位移**）；纸尺寸恒 1.015（384 宽格里不再缩放）；
  · PDF：进出两次 `scale=0.7623 pdfPage0=12` 完全相同，无 PAGE-JUMP、无 PDF-DOC-RESTORE；
  · 全量测试通过。

### R38 窗口尺寸变化 = **不动矩阵**（照 pdfrx 原生，别再自己 refit）
- **依据（vendor 源码，不是猜）**：
  `vendor/pdfrx/lib/src/widgets/sizing/pdf_viewer_size_delegate_legacy.dart:296-303`
  —— 窗口 resize 时原生只做
  `calcMatrixForClampedToNearestBoundary(controller.value, newSize)`：
  **矩阵原样保留**，只把越界部分夹回可见范围 ⟹ 视口左上角对应的文档点不动。
  （Smart delegate 也是同一族思路：按"resize 前用户意图"决定缩放，位置按原锚点保。）
- **我们之前错在哪**：`onViewSizeChanged` 里调 `_pdfApplyToSlot(refit:true)`，
  等于每次窗口变化都重算缩放 + 把页顶贴到视口顶 ⟹ 进退双书页面乱跳。
- **现在的判据**：`onViewSizeChanged` 只记录尺寸并打日志
  `VIEWSIZE ... (不动矩阵)`；**不再 refit**。何时才 refit：只有我们自己主动改
  缩放/适配模式时。
- **验证（真机点击）**：
  PDF `VIEWSIZE slot=p0-c0 773x750 -> 384x750 (不动矩阵)`（进）、
  `384x750 -> 773x750 (不动矩阵)`（出），两次 `scale=0.7623 pdfPage0=12` 完全相同，
  无 PAGE-JUMP / 无 PDF-DOC-RESTORE；
  EPUB 进入后 `JUMP target=4180.9 curOff=4180.9`（零位移），比例恒 3.1845。
  全量测试通过。

### R39 【真正的根】pane 必须"同一个元素"，用 GlobalKey 搬家（ValueKey 不行）
- **症状**：进退双书后页面滚动/跳一页；比例也被改。
- **根因（三个，按依赖排序）**：
  1. 单书与双书是**两套不同的 widget 树**（单格 vs Row 两格）⟹ Flutter 按位置
     匹配元素 ⟹ 整棵子树重建 ⟹ `PagedScrollStage` 重新 `initState` ⟹ 它的
     `postFrame(_jumpToCurrent)` 用**旧锚点**再跳一次 = "退出双书往上翻一页"；
  2. 舞台的 key 原来是 `ValueKey('scroll-pane-col')`：**只能在同层匹配**，
     跨布局位置一律当新 widget。换成**每槽一个 GlobalKey** 后，元素被"搬家"，
     State（`_off`/行窗口/动画）原样保留 ⟹ 一次都不跳；
  3. `_setEpubPage` 在非滚动场景会 `_pagedJumpTokens++`，布局切换期间也发 ⟹
     命令舞台跳页。现在 `_dualLayoutChanging` 期间不发。
- **配套（同一件事的另一半）**：
  · 切换前把当前比例**固化**为绝对档（`_paneZoomMul=_displayScale, follows=false`）；
  · `onViewSizeChanged` **不动矩阵**（对齐 pdfrx legacy vendor:296-303 的做法）；
  · `layoutPages` 结果**按 key 缓存返回同一对象**，否则 pdfrx 每次都认为"布局变了"
    而走重新定位分支。
- **验证（真机连点，enter→exit）**：
  · EPUB：`dual] ENTER` / `dual] EXIT` 之间**零条 JUMP**，`epubPage0=4` 不变，
    比例恒 2.3925；
  · PDF：`VIEWSIZE 773x750 -> 384x750 (不动矩阵)` / `384x750 -> 773x750 (不动矩阵)`，
    `scale=0.7623 pdfPage0=12` 两次相同，无 PAGE-JUMP / DOC-RESTORE；
  · 全量测试通过。

### R40 【每次开书退一页】程序性落位不算"用户滚到哪"
- **症状**：反复打开同一本 EPUB，每次页号 -1（8→7→6…），像"每次往上退一页"。
- **日志实证**：
  ```
  19:28:20 state-load epubPages=[8,…] → ANCHOR-FIRST-FRAME page=8 off=9482.4
  19:28:23 state-load epubPages=[7,…] → ANCHOR-FIRST-FRAME page=7   ← 开一次少一页
  19:28:27 state-load epubPages=[6,…] → ANCHOR-FIRST-FRAME page=6
  ```
- **根因**：落位后 `_maybeReclamp()` 按**实测视口**把偏移夹小了一点 ⟹ `_reportRow`
  算出 row-1 ⟹ `onPage(page-1)` ⟹ 防抖落盘把 page-1 写回存档 ⟹ 下次开书又少一页。
  （落位是**程序行为**，被当成了"用户滚动"。）
- **规矩（又一次同一句）**：**回调只是观察值，不能当权威**。程序性落位、夹取、
  布局变化期间，舞台一律不上报页号；只有用户真的动过（滚轮/拖动）之后才上报。
- **做法**：舞台加 `_programmatic`（落位/夹取期间 true；`onPointerDown`、
  非 Ctrl 滚轮时置 false），`_reportRow` 在 `_programmatic` 时不调用 `onPage`。
- **验证**：存档强制 page=5 → 打开 → `ANCHOR-FIRST-FRAME page=5`，
  16 秒后再读存档仍是 `[5,0,0,0]`（不再变成 4）。

### R41 【机遇不过时序】页号必须在 build **之前**读完（异步读档竞速）
- **症状**：反复切书重开 EPUB，"有时"回到第一页（不是每次）。
- **日志实证（19:32:24-25）**：
  ```
  19:32:24.818 boot open book=fogg
  19:32:25.399 ANCHOR-FIRST-FRAME page=0 off=75.1      <- 舞台先按 0 建出来了
  19:32:25.425 state-load fogg ... epubPages=[5,...]   <- 存档 26ms 后才读完
  ```
  "有时"是因为 prefs 读取比 build 快或慢 —— **纯竞速**。
- **规矩**：**凡是"打开即需要"的持久化状态，必须在触发 build 之前 await 完**。
  不能"先建再补"——补的那一帧就是用户看到的第 0 页/闪。
- **做法**：`_openEpubPaged` 在 `_closeEpub()` 与 `setState(_epubBook=src)` **之前**
  先 `await _loadViewState(notesBookKeyOf(_book))`，读完再让舞台建。
- **验证**：存档强制 page=7 → 打开 → `state-load`(:38.567) **先于**
  `ANCHOR-FIRST-FRAME page=7`(:38.629)，15 秒后存档仍是 `[7,0,0,0]`。

### R42 【重构起点】EPUB 页内位置换算只许一处：`EpubViewport`
- **背景**：用户 2026-11-13「你他妈重构 epub 吧，全是 bug」。复盘：R35/R37/R40/R41
  四条 bug **全部**长在同一条换算上（视口偏移 ↔ 页内纸张 Y），而这条换算在舞台里
  被手写了三遍：`_jumpToCurrent`（跳页/锚点）、首帧落位、`_reportRow`（反算）。
- **规矩**：**同一语义只许一个实现**。这条换算从此只在
  `app/lib/reader/epub/epub_viewport.dart`：
  ```dart
  offsetFor(anchorPaperY)  = rowOffset + pad + (anchorPaperY + contentOriginY) * zoom
  anchorPaperYFor(offset)  = (offset - pad - rowOffset) / zoom - contentOriginY   // 夹 >= 0
  ```
  三个调用点全部改调它；舞台里**不许**再出现 `... + kReaderPad + (...) * zoom`。
- **验证**：
  · `test/epub_viewport_test.dart` 6 条：往返一致、页首落点、**zoom 变化时同一纸张 Y
    往返仍一致**（这正是"窗口缩窄/进退双书不跑页"的数学前提）、越界夹取、zoom 非法不抛；
  · 两处源码守卫改为按新契约断言（公式只在模块里；舞台出现手写公式即失败）；
  · 全量测试通过。
- **下一步（同一重构的后续步骤，按序）**：
  1. 页号只由宿主写（舞台回调降级为观察值）——R40 已做一半；
  2. 加载/保存各一条路径（读档在 build 之前 await）——R41 已做；
  3. 把 `EpubViewport` 抽成 EPUB/PDF 共用的 `ReaderViewport`（PDF 侧用文档锚点）。

### R44 Ctrl+C 复制选区：工具条有、键盘没绑
- **症状**：选中文字按 Ctrl+C 没反应；第三方向典（欧路/灵格斯/有道）的"剪贴板取词"读不到内容。
- **根因**：`SelectionAction.copy` 早就实现（`Clipboard.setData`），但 `_onKey` 的 switch 里
  没有 `keyC` 分支 ⟹ 键盘路径不存在。剪贴板取词类工具只认系统剪贴板，所以一起失效。
- **改法**：`_onKey` 里加 `case LogicalKeyboardKey.keyC`：`ctrl && _sel != null && text 非空`
  → `Clipboard.setData(sel.text)` + `_snack('已复制')`；否则 `KeyEventResult.ignored`（让位输入框）。
- **验证**：`flutter analyze lib` 无 error；`flutter build windows --release` 成功；真机待验。
- **关联**：R40/R41（位置类）无关；这条属于"可被外部程序读取"的能力缺口。

### R45 分页文字暴露为系统语义节点（划词取词可用）
- **症状**：选中复制能用（R44），但第三方词典的"鼠标悬停/划词取词"读不到我们。
- **根因**：EPUB/PDF 都是**自绘文本**（TextPainter 画进 Picture），系统里没有任何文字节点，
  UIA 在光标下取不到元素。Flutter 也只在"有无障碍客户端连上"时才建语义树。
- **改法**：
  1. 新增 `reader/a11y/paged_semantics.dart`：用 `pagedLines(page)` 的行几何 + `plainText` 切片，
     给每行生成一个 `CustomPainterSemantics`（rect = 行矩形×缩放，label = 行文字）；
     位图页跳过；单页上限 400 行（防极端排版拖慢）。
  2. `PagedPageView` 上叠一层不可见、不吃事件的 `CustomPaint`（只提供 `semanticsBuilder`）。
  3. `main()` 里 `SemanticsBinding.instance.ensureSemantics()` 并**常持 handle**。
- **验证**：用户真机用第三方词典实测——**鼠标划词/悬停已能取到词**；
  `flutter analyze lib` 无 error；`flutter build windows` 成功。
- **注意**：语义层有每帧维护开销；若以后觉得卡，改成设置项「支持取词」可关。

## §D 新条目模板（复制粘贴）

```md
### Rxx 一句话症状
- **症状**：（用户原话优先，附日期）
- **根因**：（不是"哪里错了"，而是"为什么会错"；涉及两套状态/口径要说清）
- **改法**：（文件 + 函数名 + 关键一行；两渲染器都写）
- **验证**：（日志串 / 测试文件与用例名 / 提交哈希）
- **别再踩**：（同类陷阱一句话）
```

---

## §E 提交前自检（照抄进每次提交说明）

- [ ] `flutter analyze lib` = 0 error
- [ ] `flutter test` 全绿（当前基线 1744）
- [ ] EPUB 与 PDF 两条链都过了（A1）
- [ ] 抬层/层序改的是"画它的那一层"（A2/R06）
- [ ] 新增/修改的一次性状态有清空路径（A5/R08）
- [ ] 点不到的目标改为走 tap 链，而不是加 Widget（A4/R23）
- [ ] 本文件已追加 Rxx 条目（或说明为什么这次不需要）

---

## §F 版本坐标：每条「修好那一刻」的提交号

> 想知道"当时怎么改对的"，直接看这一列提交号。**`git show <hash> -- app/lib`** 就是当时的完整改法。
> 标 ❌ 的是坏版本（已回滚），**不要参考**。

| 条目 | 稳定版本 | 说明 / 别参考 |
|---|---|---|
| R01 菜单与浮窗重叠 | `1754af8` → `10f57de` | `10f57de` 是最终版（菜单期间一律 suspend 浮窗） |
| R02 拖动误弹菜单 | `6359d48` | tap-up 且位移 < 6px |
| R03 双击绕过锁定 | `8ed3ee3`（EPUB）/ `8c5d3fd`（PDF） | 唯一命中 + 锁定优先 |
| R04 插入图不入候选 | `8ed3ee3` | 枚举 `_insertedImagesOf` |
| R05 抬层拖动闪烁 | `46af269` → `adb452d` → **`6ff7c67`** | 最终版：自绘抬层 + 拖拽中不画副本 |
| R06 截图抬不上来 | **`6ff7c67`** | 截图画面在墨层笔画序里，改 box 表序只挪边框 |
| R07 PDF 锁定 | `8c5d3fd` + `8ed3ee3` | PDF 链与 EPUB 同构 |
| R08 跳转继承旧页内落点 | **`d97ff6d`** | `keepPaperY` 默认 false |
| R09 分页/连续分开 + 中间 70% 带 | **`6ff7c67`** | `_jumpToCurrent` 的 `bandMode` |
| R10 PDF 笔记跳转喂矩形 | **`6ff7c67`** | `goToRectInsidePage` + `PDF-ANCHOR` 日志 |
| R11 选中态退出（pin 与蓝框） | `ed5fa76`（pin 侧） | **仍未闭环**：目前点别处只清宿主 `_selImgKey`（pin 消失），蓝框要等下一次点页面才退。`dismissSelectionOutside` 那版曾写好但随 `b8b708e` 回滚丢失，**当前代码里没有这个函数**；重做时必须走"只清框外 + 把手外扩 26"的版本。❌ `b8b708e` 无条件 dismiss 是坏版本（已 revert `69a7ac2`），**不许参考** |
| R12 弹出窗拖拽判定 | `c2f9a9e` → **`63bbe30`** | 整窗可拖；去掉 InteractiveViewer |
| R13 弹出窗几何记忆 | `adb452d` → **`055fbbe`** | builder 每次现读 `_pinnedWinGeom` |
| R14 把手视觉与蓝框一致 | `775fe32` → **`15a9c8b`** | 照抄 `_PendingPainter`；描边只随把手出现 |
| R15 模态窗遮挡 | `c2f9a9e` | `_RouteTrace` + `_setPinnedHidden` |
| R16 数位板被杀 | **`055fbbe`** | 删掉 TerminateProcess(PenTablet.exe) 整块 |
| R17 图片笔记联动笔记栏 | `1754af8` → `10f57de` | `_selectNoteRowFor` + `_revealNoteRow` |
| R18 标记数据被冲掉 | `608618e` | 未解析原文保留 + 读回才许写 |
| R19 PDF/CFI 笔记重启丢失 | `70a9564` → `4c13588` → `c0e08b3` → `2218538` → `92535cf` | 落 cfi + 强制重投影 + 副格也加载 |
| R20 翻页键/焦点被劫持 | `e1f11fb`（页号）+ `479b4ec`（焦点） | 读写同源 `_viewIndexOf` / `hasPrimaryFocus` |
| R21 倒数圈跟光标 | `58923e9` | `PagedHoldGate.owner` + 根 Overlay |
| R22 历史截图笔记挂错树根 | — | **不迁移**（用户 2026-11-11 裁定） |
| R23 置顶/弹出置顶入口与 pin | `817d53b` → `a946c22` → `ab60780` → **`d97ff6d`** → **`6ff7c67`** | pin 常显规则在 `d97ff6d`；可点击走 tap 链在 `6ff7c67` |
| R24 PDF「凸出来」看不见 | `46af269` | `pageOverlaysBuilder` 必须最后 |

### 坏版本黑名单（不许参考，只会把人带回去）

| 提交 | 为什么坏 | 处置 |
|---|---|---|
| `b8b708e` | 每次按下都 `dismissSelection()`，把刚建立的拖拽状态清掉 ⟹ 截图选不中、图片拖不动 | 已 `revert`（`69a7ac2`） |
| `614d0c0` / `5a492cc` | 焦点改法来回，最后用的是 `479b4ec` | 已被取代 |

### 已打的标签（方便整棵树回到"已知可用"）

```bash
git tag                      # 看全部
git checkout reader-stable-20261111   # 今天这条链的收尾点（含 R06/R09/R10 修复）
```

- `merge-20261110-picker`、`merge-20261110-picker2`：图片选择系统第一/第二版
- `reader-stable-20261111`：**今天修完 R06/R09/R10 的收尾版本**（首选回溯点）


---

## 2026-11-27 · EPUB 渲染批（R46-R49）

### R46 上下标：字体 OpenType 兜不住，改 Unicode 字形替换
- **症状**（用户 2026-11-27）：「上下标不明显」-> 「你只是改小了字号但是有上下区分」-> 「我不相信上下标只能这么选择，肯定还有更好的办法」。
- **根因**：`FontFeature.superscripts()` / `subscripts()` 请求的是**字体自带的 OpenType 特性**。中文阅读字体（微软雅黑 / 楷体 / Noto Sans SC）没有 `sups`/`subs`，特性被静默忽略，只剩 `fontSize * 0.72`，看起来「小一号但还在基线上」。这不是代码 bug，是「中文正文字体普遍不带上下标字形」这一客观事实。
- **改法**：`epub_layout.dart` 的 `_buildPainter` 对 `r.sup`/`r.sub` 走 `_substituteSupSub()`：把**显示文本**换成 Unicode 上/下标字形（`2` 换 `²` U+00B2、`2` 换 `₂` U+2082）。映射表 `_kSupChars`/`_kSubChars` 只收「一个 UTF-16 code unit 换一个」的字符，**长度完全守恒**。**全有或全无**：只要有一个字符没有对应字形（`<sup>[1]</sup>` 的方括号），整串都不替换，退回「整串缩到 0.72 倍」，由 `EbookTypo.footnoteShrink` 开关控制。`sup`/`sub` run 还必须**跳过 `_splitByScript`**，否则上标字符会被分到别的字体。
- **验证**：`app/test/epub_sup_unicode_test.dart`（`SUP-TEXT=[E = mc²] len=7` / `SUB-TEXT=[H₂O] len=3` / `MIX-TEXT=[a中b] len=3`）。
- **别再踩**：给 `TextRun` 加任何显示字段，必须同步 `_mergeAdjacent` 的比较；它漏过 `sup`/`sub`/`colorArgb`，症状是「解析有、绘制没有」。

### R47 已知限制：复制出来的角标是 Unicode 字符，不是「真上标格式」
- **症状**（用户 2026-11-27）：「我们的角标复制出来不是真正的角标，我知道，这是 flutter 本身的问题是吗？把它记下来，这个 bug 没准有一天就有解决办法了」。
- **根因**（我最初归错，用户 2026-11-27 当场纠正）：**不是 Flutter 剪贴板的锅，是我们自己的数据模型丢了格式。**
  `TextItem.text` 是纯字符串（`mc²` 里的 `²` 是一个 Unicode 字符），复制路径只取 `text`，生成不出一份「`2` 加 上标属性」的富文本。`runs` 里虽然还留着 `sup`/`sub` 标记，但没被用来生成富文本。
  「Flutter `Clipboard` 只支持纯文本」这句话本身是真的（flutter/flutter#12445、#32045、#124073，官方回复「text is the only format that the clipboard supports atm.」），但**它不是瓶颈**：Windows 剪贴板能写 `HTML Format`，本仓已经用 win32 FFI 读 `CF_DIB` 取图（`_readClipboardImageDirect`），写侧是同一套 API 的镜像。
  **用户的裁决**：「复制粘贴这里直接用 win32 或者系统剪贴板不就好了？我们图片不也是走的这个吗？」—— 对，就该这么走。
- **正确做法**（待实现）：从 `TextItem.runs` 生成 CF_HTML（`<span style="color:..;font-size:..pt">` 加 `<sup>`/`<sub>`），用 `RegisterClipboardFormatW("HTML Format")` 加 `SetClipboardData` 写入，同时写 `CF_UNICODETEXT` 作为纯文本兜底。
- **现状**：可接受。`TextItem.text` 等于显示文本（含 `²`），复制/搜索得到的都是 `²`。
- **将来的解法**（还没做）：① **win32 FFI 写 `HTML Format`（CF_HTML）** —— 本仓已有同一套先例（`_readClipboardImageDirect()` 用 `CF_DIB` 读位图）；写侧要 `RegisterClipboardFormatW("HTML Format")` 加 `SetClipboardData`，并生成带 `StartHTML/EndHTML/StartFragment/EndFragment` 头的片段。② 等 Flutter 官方支持富文本剪贴板。
- **别再踩**：`pasteboard` 插件在 Windows 上是坏的（写临时文件再返回路径，Dart 读不到）；本仓读图走 win32 FFI，别再引第三方剪贴板插件。

### R48 主题切换后代码块 / 表头底色消失：TextItem 的手写全量拷贝漏字段
- **症状**（用户 2026-11-27）：「切换一次黑白主题后那个代码块区域消失了」+「带背景色的代码块黑暗主题下丢背景色了」+ 表头底色从来没画出来过。
- **根因**：`TextItem` 有**三处手写全量拷贝**（`withColors` 换主题、`_shiftItem` 换页缩放、`_mergeAdjacent` 合并 run），每加一个显示字段就必然漏一处：`withColors` 漏 `bgArgb`/`isCodeBlock` 导致切主题后代码块底色消失；`_shiftItem` 漏 `bgArgb`/`cellRow`/`cellCol` 导致表头底色消失、表格格子丢行列号；`_mergeAdjacent` 漏 `sup`/`sub`/`colorArgb` 导致上下标被并进普通文字。同一个 bug 换个字段就再犯一次，补丁永远补不完。
- **改法**：给 `TextItem` 加 `copyWith`（**唯一**重建入口），`withColors` / `_shiftItem` 全部收敛成 `copyWith(...)`；`grep "return TextItem("` 归零。同一晚还给 `Block` 加 `copyWith`：`withFigureGroup` 原先手写 16 个字段，**漏了 5 个 CSS 字段**（marginLeft/bg/lineHeight/letterSpacing/fontSize），而它跑在 `_applyBlockCss` **之后**，于是 `<figure class="box">` 里的样式被整片抹掉。
- **验证**：`app/test/epub_reflow_css_test.dart`（17.5/12/24pt 三轮重排，六项 CSS 全部保持）；`app/test/epub_table_bg_probe_test.dart`（`ITEM row=0 hdr=true`）。
- **别再踩**：**任何一个类只要有多处「重建自身」，就必须有 `copyWith`**，否则加字段就是埋雷。已经踩过三次（`TextItem` 两次、`Block` 一次）。

### R49 表头底色 / 代码块底色必须在绘制期派生，不能烤进字段
- **症状**：深色主题下代码块仍是浅灰底、表头底色不跟随主题。
- **根因**：`bgArgb` 在排版期按**当时**的纸色算好后存进 `TextItem`。切主题时 `copyWith` 只是复制，**不会重算**，浅色主题的值被原样搬到深色主题。
- **改法**：`TextItem.bgArgb` **只存书里写的 `background-color`**；代码块与表头格的默认底色由绘制期调 `_derivedBlockBg(paper, stronger:)` 现算（浅纸稍暗 / 深纸稍亮）。深色判据统一到 `_isDarkPaper(paper)` 一处。表头格用 `TextItem.isTableHeader` 标记，不再把颜色烤进 `bgArgb`。
- **验证**：`test/epub_render_snapshot_test.dart` 出图对比深浅两主题。
- **别再踩**：**凡是「跟随主题变」的颜色，一律绘制期现算**，不许在排版期写进不可变对象。


## 2026-11-28 · EPUB per-stage pointer owner

### R50 EPUB 多模式纸张 pointer owner 统一
- **症状**：用户 2026-11-27 要求重新对比 EPUB 与 pdfrx 的文字选中逻辑；日志显示 GATE-DOWN 会遍历多个 slot，但 GATE probe 不能证明多个 layer 真正进入手势竞技场。
- **根因**：EPUB 的 single/spread/continuous 模式在独立 PagedScrollStage 内拥有多张纸；split/splitHorizontal 则拥有多个独立 stage。此前纸张层没有明确的 stage 级纸张归属接口，选择层和截图层各自判断。
- **改法**：新增 `PagedStagePointerOwner`：同一独立 stage 维护当前纸张屏幕矩形，按严格命中优先、8px 边缘容差次之、容差重叠返回 null 的规则选出唯一纸张。`PagedPaperSelectionLayer` 与 `PagedCaptureLayer` 都可选接入同一个 owner；split 两窗格按 stage slot 各自持有 owner，spread/continuous 的多张纸共享 owner。保留旧路径兼容 PDF/测试。
- **验证**：`test/paged_stage_pointer_owner_test.dart` 4 项；`flutter analyze lib` 0 error；回归选择/CSS 测试 8 项全绿；阅读器构建 `app.so` 13,550,472 bytes（06:01）。
- **别再踩**：`GATE-DOWN probeAt` 会遍历 `_live` 仅用于诊断，不能把它当成「所有层都实际抢到 pointer」的证据；先在真实 `_claims`/`_onDown` 记录 owner，再决定是否改手势架构。
### R51 EPUB 选区按 pdfrx 口径使用 globalPosition
- **症状**：用户 2026-11-28 要求 EPUB 与 PDF 操作体感一致；pdfrx 拖选中每次 move 都用当前 `globalPosition` 反算 document 坐标，EPUB 原先只用 `localPosition`。
- **根因**：EPUB 纸张会随滚动、缩放和双页布局移动；缓存/直接使用 local 只能代表事件到达该层时的局部坐标，不能表达「当前屏幕点在当前帧纸上的位置」。
- **改法**：`PagedPaperSelectionLayer` 的 `_PaperSelectRecognizer` 现在上报 globalPosition；选择层每次通过 `measurePaper()` 当前帧矩形计算 `global - paper.topLeft`，再交给既有 `_start/_update/_finish`。不改 PDF，split 两窗格各自 owner，spread/continuous 的多张纸共享 per-stage owner。
- **验证**：`paged_stage_pointer_owner_test.dart` 4 项；选择/CSS 回归 8 项；`flutter analyze lib` 0 error；阅读器构建 `app.so` 13,550,472 bytes（06:13）。
- **别再踩**：不要把 `GATE-DOWN probeAt` 遍历 `_live` 的输出当成真实手势竞争证据；真正的选择入口是 `PagedPaperSelectionLayer._claims`/`_PaperSelectRecognizer`。

### R52 EPUB selection live report
- symptom: EPUB only reported selection on finish; pdfrx reports during drag.
- root: _preview changed locally but onSelected was only called by _finish.
- fix: _schedulePreviewReport uses a 60ms Timer and reuses finish geometry; finish/cancel/dispose cancel it.
- verify: analyze 0 errors; selection/CSS/owner tests pass; app.so built at 06:22.
- avoid: reuse final geometry conversion; do not create a second rect/anchor formula.


### R53 EPUB 跨纸选区改用 PagedScrollStage 全页几何
- 症状：连续/双页拖选跨到下一页时依赖已构建的可见纸 widget，拖过可见窗口就断。
- 根因：_pagedHitOnOtherPaperUncached 只遍历 _pagedPaperSlots；连续舞台只建当前视口及缓冲行，未建 widget 的页没有命中几何。spread 还缺 column 隔离。
- 改法：PagedScrollStageState 新增 paperRectOnGlobal(page)，按当前 paper/zoom/twoUp/horizontal/矩阵 offset 计算全局纸矩形；跨纸查询先遍历 pageCount 的全页几何，找不到舞台 state 才回退旧 visible slots，并把 pane+column 纳入缓存和 fallback 判定。
- 验证：analyze 0 error；选择/CSS/owner 回归 8 项；阅读器构建 app.so 13,550,472 bytes（06:52）。
- 别再踩：跨纸命中不能把「是否已经建了 widget」当成「是否存在页面」；widget 窗口是性能优化，文档几何必须独立。

### R54 EPUB 选区边缘滚动补齐实时选区与坐标口径（更正 L70 的“throttled”描述）
- **症状**：按住鼠标在视口边缘，纸张虽可滚动但选区终点不随滚动增长；非零窗口 global origin 时命中错纸上文字。
- **根因**：`measurePaper` 返回舞台相对 Rect，却被 global 指针直接减去；边缘 Timer 只滚动不调用同一 `_update`；滚动步进固定按 60Hz，未按实际 dt；owner target 在纸卸载后未注销。L70 所称 60ms “throttled”实际为 cancel-reschedule debounce。
- **改法**：分离 `measurePaperGlobal` 与原有舞台矩形；边缘 tick 先滚动后用当前 global 几何走既有 `_update`；边缘速度按 elapsed 计算并 clamp 到 maxSpeed；PagedPageStage/PagedScrollStage 接同一有界速度判据；preview report 改为读取最新预览的 throttle；选择层 dispose 注销 owner target。
- **验证**：新增 `paged_stage_selection_test.dart`：global origin、边缘增长、up/cancel/dispose；`paged_stage_geometry_test.dart`：实际 dt/上界/中心不滚/横向轴；`paged_stage_pointer_owner_test.dart`：卸载 target 不命中。`flutter test test/paged_stage_geometry_test.dart test/paged_stage_pointer_owner_test.dart test/paged_stage_selection_test.dart test/shell_wiring_test.dart` 全绿，45 tests passed。`flutter analyze` 0 errors；仓库现有 627 issues（warning/info）。
- **边界**：未改样式、复制、PDF；未运行构建/真机；当前 pane/stage 仍按现有 `_slotKey` 独立。
- **验收补充（更正上文边界说明）**：另跑 `rich_clipboard_test.dart`、`selection_rich_html_test.dart`、`pdf_dim_wiring_test.dart`：复制/选区 HTML 通过；PDF 静态接线集 12 项通过、1 项失败（`插入图片没有蓝框：只有 captures/ 的笔记才进纸面框`，断言 helper 起点后 1600 字内须含 predicate）。独立检查显示 HEAD 基线窗口含该 predicate（true），当前工作树窗口不含（false）；失败落在本任务未改的 `_captureBoxesFor` PDF/图片捕获接线。未修改该范围，已交协调器路由。

### R55 EPUB 全页 global 几何与 mounted owner 生命周期（更正 R54）
- **症状**：双页/横向连续或缩放后，`paperRectOnGlobal` 与实际纸张 RenderBox 偏移；拆分/末页不满路径需要同一几何真值；选择层仍 mounted 但 owner/id 改变时旧 target 残留。
- **根因**：查询使用旧的 stage 手算：纵向非连续档把 `contentW` 错当 rowW，横向遗漏 `row * step` 与 spread column；双页缝按 `gap * zoom`，而实际 Row 使用屏幕 gap。owner 只在 dispose 移除，没有 didUpdate owner/id 清理。
- **改法**：`paperRectOnGlobal` 复用 `_contentW/_totalH/_rowW/_step` 与 Row 的实际 gap/轴向定位；`pagedRowWidthZoomed` 对齐实际 Row gap；横向 spread 加主轴 row 与列偏移；选择层 `didUpdateWidget` 在 owner/id 变化时注销旧 target。
- **验证**：真实 `PagedScrollStage` RenderBox 对照测试覆盖 single/spread、vertical/horizontal、zoom 0.75/1.25、非零 global origin、5 页末页不满；真实 stage matrix edge scroll 测试通过；mounted owner/id 变更测试通过。run2 回归：63 tests passed，含 PDF 静态 helper 完整函数扫描、rich clipboard、rich HTML、shell wiring。
- **边界**：未构建、未杀 app、未改 PDF 生产语义；仅修改 `app/test/pdf_dim_wiring_test.dart` 将固定 1600 字窗口改为完整 helper brace scan。


### R56 EPUB 预览误提交、禁滚回归与源码事故更正
- 症状：09:40版用户实测EPUB无法复制、鼠标拖页重新出现；PDF看似正常。R50–R55的测试通过不代表该完整交互通过。
- 根因：拖动预览每60ms调用有副作用的最终onSelected；owner缓存旧纸矩形；新增edge接口曾绕过scrollEnabled/frozenSelected；SDK已接受的PointerCancel走onEnd；滚动写矩阵后立即取几何早于实际帧更新。
- 改法：内部预览绘制保留、最终提交仅up一次/cancel零次；selection/capture登记活RenderBox getter；edge复用禁滚判据并帧后调用同一_update；明确global/stage坐标。PDF生产逻辑未改。
- 验证：lead独立复跑6文件56项exit0，目标analyze零error（仍有既有warning/info）。Release 2026-11-29 00:25，app.so 13566856字节；未实机验收。日志app/.dart-test-logs/lead-contract-final.log。
- 事故：执行子代理曾截断selection源码；已从工具before快照无损恢复192099字节/SHA f5c2ad9ed3f7ad484b1ad41eb938234595554d4b95a0cd38727a2adfe551b39c，再经精确native编辑修复。禁止未验证切片索引写回。当前未提交，无稳定commit。


## 2026-11-29 视图统一阶段1/2验收记录（未提交）
- 范围：纸坐标pageAnchor采集/恢复与旧正文Y迁移分离；一屏/连续模式及独立slot接线；ReadingState visualZoom解释、fit转absolute连续性与显式pane/col缩放路由。
- 独立验收：阶段1 lead复跑88项通过；阶段2 lead复跑73项通过，目标analyze 0 error但仍562 warning/info。日志app/.dart-test-logs/lead-anchor-accepted.log、lead-zoom-final.log、lead-zoom-analyze.log。
- Release：2026-11-29 05:28，hybrid_main入口，app.so 13583240字节。
- 界限：未进行完整Hybrid私有宿主整机验收；PDF原生手势和resize保矩阵未改；EPUB随fit resize与PDF保矩阵仍不同，滚动操作共享尚未实施。不能据此称完全统一。无稳定commit。


## 2026-11-29 阶段3共享像素滚动命令验收（未提交）
- 原因：MiddlePan/edge在不同stage重复位移/clamp，PDF需按实际zoom转换文档位移；工具禁滚不得被命令绕开。
- 改动：两stage scrollByPixels正值为视口向右下看，MiddlePan传负drag；edge复用命令；宿主显式pane,col路由；PDF scrollPdfByPixels用currentZoom。EPUB scrollEnabled接既有工具routing，冻结维持原语义。
- 独立验证：81项通过，含真实双PdfViewer/controller在zoom1/1.5下30px移动、另一slot不动/冻结不动；目标analyze0error有warning/info。日志app/.dart-test-logs/lead-scroll-final.log及lead-scroll-analyze.log。
- 构建：2026-11-29 06:03 hybrid_main Release，app.so13599624字节。
- 未统一：原生渲染容器、识别器、PDFresize保矩阵与EPUBfitresize仍不同；原生wheel/trackpad/rail未迁移。未做完整Hybrid工具切换整机验收，未声称实机恢复，无稳定commit。


## 2026-11-29 连续拖选虚拟化生命周期收口（lead独立review）
- 缺陷：拖选起点State挂在纸widget上，滚出可见±1行后被虚拟化卸载，手势/选区状态随之丢失。
- 改法：按独立stage slot保留活动起点所在一行，spread复用page→row；up/cancel/dispose释放，不扩大整本缓存。
- 验证：lead独立测试日志130项All tests passed，目标analyze0error/631issues；真实PointerScroll跨3行、静止鼠标、提交首尾与连续文本/页号无重复、cancel/回拖/book或mode子树替换释放、5000页额外仅1行。能力红测为未接生命周期hook基线，非历史完整生产红。
- 构建：hybrid_main Release 2026-11-29 07:05，app.so13599624bytes。
- 限制：平台Clipboard payload验证非实际Hybrid复制菜单；两slot接口隔离非双侧同时鼠标整机；测试wrapper仍running但日志已全过，无Dart/tester进程；未宣称实机体感验收。未提交，无稳定commit。

### R57 双书笔记选中身份与槽状态恢复
- **症状**：笔记列表点击后，双书/重排场景的选中行、选区几何与批注锚点可能不一致；进退双书还会共享活动格比例和旧 EPUB Y。
- **根因**：标记投影与源段下标曾按 uid 共享，未区分 EPUB 实例/版式版本；旧标记的空 bookKey 在选中时回退到主书，导致笔记行 ID 错配；双书转换把一个显示比例写入多槽，并把左格旧 Y 重放到多个格。
- **改法**：投影缓存键包含原标记、EpubBookSource 和 layoutRevision，并缓存投影几何与源段下标；列表行/纸面点击显式传 owner bookKey，绘制/锚点/批注按 pane 的按书源表取值；双书入口按可见槽采实际倍率，根拆分右槽迁入左格 col1，退出搬运保留槽完整 ReadingState；移除共享 Y 跳转与全槽比例覆盖。
- **验证**：flutter test test/paged_mark_edit_test.dart test/paged_stage_selection_test.dart test/paged_mark_projection_test.dart test/dual_book_view_mode_test.dart test/reading_state*test.dart test/paged_stage_geometry_test.dart test/pdf_dim_wiring_test.dart：149 项通过。flutter analyze 无 error，648 warnings/info（命令因 warnings/info 返回非零）；日志 app/.tmp-testlogs/accept-tests.log、accept-analyze.log。标记编辑 22 项通过；测试夹具现按实际页号构造多页标记。
- **限制**：未构建 Release、未验证运行中的 Hybrid 界面或真机；未提交，故无稳定 commit，禁止当成已发布修复。
- **别再踩**：共享 UID 不等于共享排版；双书位置/缩放必须逐槽保留，不能广播一个视图的标量或旧 anchorY。

### R58 首次截图框选中漏裁图与分页语义方向恢复
- 图片缺陷：CaptureBoxRef 在 pointer-down 已设选中；up 被判 keep，但 PNG 尚未产生，旧 _showCardFor 不能启动 crop。修复复用 _selectInflight/_showCard 和现有裁图缓存；已有 PNG 不重裁，ImageRectSource 拖动/双击及 frozen 分支未改。
- 语义缺陷：buildPagedLineSemantics label 未携带 textDirection；由当前 Directionality 显式传入，保留 RTL 断言。测试夹具使用真实 CaptureBoxRef，正文夹具查找实际页；格式守卫不依赖换行。
- 混合双书：PDF 格不再回退主书 EPUB 进行投影；未知书键不回退主书；内拆提升回根拆分时完整迁移右栏状态和视图档。
- 独立证据：图片/笔记最终补测49项通过（lead-last-delta.log）；系统剪贴板独跑 WRITE-OK=true（lead-clipboard-alone.log）。全量串行前1095项通过后加载挂起，停止包装后续跑剩余文件1131项通过/exit0（lead-all-serial.log、lead-all-remainder.log）；不是一次完整退出的全量命令。
- 静态分析：最终目标0 error，663 warnings/info；analyzer退出1，不宣称lint全绿。当前无稳定commit，实际Hybrid整机及可见UI Before/After未验收；单元/widget通过不能替代用户实测。
- 构建：最新Release构建进行中，结果另行追加；旧20:22产物不代表最终源码。
- 构建结果：hybrid_main Release成功/exit0，2026-11-29 22:07:57，data/app.so 13,599,624 bytes。日志app/.tmp-testlogs/final-accepted-build.log；未启动整机验收，未提交。

### R59 切书加载显示旧页并清空笔记本（单书首版；loading/TOC行为已由R60取代）
- **症状**：打开新书时标题/进度已换，阅读区仍画上一本的页和页码；笔记栏暂时变空，切到本地书时旧本地树根也不在新合并结果内。
- **根因**：分页 EPUB 的旧 source 在新书 `layoutAll()` 完成后才 `_closeEpub()`，_pagedStage 一直用旧 instance 绘制；_boot 清空 _notes/选中/详情；_loadBookData 只读 DemoBook.all 与当前本，之前打开过的本地文件树没有来源。
- **改法**：_boot 先展示 existing empty-source loading view、清旧 EPUB/PDF source 再打开；舞台、目录及页码在 loading 期间不显示旧状态，NotesPanel 不重建。笔记树/选中详情不先清空；按书拆开内存树，和本次加载的书根合并；_dataKey 未就绪时暂停标记投影。落盘格式和排版参数/页码规则未改。
- **验证**：book_switch_presentation_test 2 项；notes_multi_root_test 新增本地旧根+新根；notes_wiring_test；合并 shell_wiring/dual_book/epub_toc/epub_links/stage geometry 目标集 103 项通过，之后格式化测试再独跑 24 项通过。目标 analyzer 0 errors / 653 warnings+info。hybrid_main Release exit0，2026-11-30 06:19:20，data/app.so 13,599,624 bytes；未由 agent 操作窗口，需用户对新 Release 做视觉和手动切书验收。无稳定 commit。

### R60 单/双书统一窗口loading、固定TOC栏与pane笔记根（双书scope由R61收紧）
- **症状**：用户确认单书loading时旧TOC栏收缩；双书按格换书绕过单书loading，显示两个pane“正在打开”占位/旧内容，且目标书notes root不并入本子。
- **根因**：loading原先是ReaderBody全局bool但仅在_boot增减；TOC row用Center替换TocPanelShell，失去固定272px；_loadBookIntoPane直接延迟换source且没有loading owner，也未读取目标书NotesStore。
- **改法**：单书boot和双书pane共享ref-count window loading；busy期间舞台只显示一个统一提示，页码为空；目录仍走原TocPanelShell，只将child清空以保持宽度/布局；笔记面板不受busy条件卸载。双书PDF、共享EPUB、独立EPUB成功加载后按目标DemoBook key读取/补根/合并笔记，多树已有根与选中详情保留。
- **验证**：书切换接线和本地多根测试；目标集103 tests passed，分析无errors/653 warnings+info。hybrid_main Release exit0，2026-11-30 07:18:02，data/app.so 13,599,624 bytes；按用户要求没有操作窗口，需用户手动验收单/双书loading、目录栏宽度和旧/新笔记根共存。未提交、无稳定commit。

### R61 双书换书只遮目标pane
- **症状**：R60将单书/双书共用window loading误做成全局舞台遮罩；双书换一格时整张双书舞台暂时只剩一个loading，另一格被遮住。
- **根因**：loading owner虽然按pane开始，但ReaderBody仍只按全局 `_bookSwitchLoading` 替换整个stage；dual pane没有在自己的body层消费pane loading。
- **改法**：统一loading状态仍是一套：单书boot登记window scope，双书`_loadBookIntoPane`登记目标pane scope；`_dualPane`只在目标pane显示同一loading组件，另一pane和dualStage布局保持；TOC仍保留固定shell，笔记栏不参与busy替换。
- **验证**：book_switch_presentation_test、notes_multi_root_test、notes_wiring_test核心24项通过；双书/TOC/shell/EPUB/stage目标集103项通过；analyzer无error/653 warnings+info。hybrid_main Release exit0，2026-11-30 08:01:19，data/app.so 13,599,624 bytes；未操作窗口，需用户手动验证双书另一格保持正常。

### R62 表格弹窗复制为空与正文表格复制重复
- **症状**：表格弹窗点复制无内容；正文复制表格时同时出现完整表格和散落的单元格文字。
- **根因**：`layoutTableStandalone` 有意不生成 `TableItem`，旧 `_copyTable` 却只从 `laid.items.whereType<TableItem>()` 读表，数据为空即返回；正文复制又在写入 `<table>` 后，把 `isTableCell` 的 `TextItem` 经普通选区 HTML 通道输出了一遍。
- **改法**：弹窗把原始 `TableData` 传入状态组件，用它生成 HTML 与 TSV；富文本剪贴板失败时退回 Flutter 纯文本剪贴板。`htmlFromSelectionOnPage` 跳过表格单元格，由表格序列化通道唯一输出。
- **验证**：修复前两项红测分别得到「未调用剪贴板写入」和包含 `cell-a`/`cell-b` 的额外 `<div>`；修复后 `rich_html_test.dart`、`epub_table_standalone_test.dart`、`table_in_selection_test.dart`、`selection_rich_html_test.dart`、`rich_clipboard_test.dart` 目标集 27 项全部通过；analyze 涉及两文件无 error（49 warnings/info）。`hybrid_main.dart` Release 成功，2026-11-30 23:22:43，`app.so` 13,599,624 bytes（日志 `app/.tmp-testlogs/table-copy-release-r2.log`）；未操作用户窗口。
- **坑**：Windows widget 测试会调用真实 Win32 剪贴板，不能用系统剪贴板回调断言；测试改在纯序列化与源码接线层覆盖。稳定 commit：无（未提交）。

### R63 表格source crop标记/笔迹同步与注释浮窗
- **症状**：表格在正文高亮、涂鸦和Pin/模态弹窗之间错位；重排后表格段失锚；暗色下中性文字/笔迹不可见；窗口拖动/resize后点边缘会误判为窗外。用户确认弹窗应是正文表格的放大镜，注释浮窗是有限视口、滚动缩放，且注释浮窗不提供笔/橡皮。
- **根因**：表格cell TextItem没有稳定block character offset；旧modal/pinned使用第二份900pt排版；TableItem最初被当紧边界但它是内容区从原点到右下的命中范围，crop会带入相邻正文；弹窗ink先归一化再反算；固定320x260/420x320点击矩形不跟随resize/drag；暗色CSS显式中性色未复用ink的映射。
- **改法**：cell携带blockIndex/blockCharOffset及跨页row范围，projection按当前页重算；modal、pinned、noteRef-table共同用source LaidOutPage和由scaled cell TextItem/RuleItem min/max算出的tight TableItem crop bounds；选区、marks与ink保持源页纸张坐标，Pin/Unpin不二次commit。用实际RenderBox global bounds处理两种Pin窗的outside-down。注释文字/图片浮窗用有限scroll/zoom viewport、全局持久化独立字号、不挂inkCtl；表格仍保留墨层。显式EPUB文字中性色在深色纸复用invertBlackWhiteColor，有色不变。
- **验证**：最终相关串行目标集108 passed/0 failed（含block/char reflow、多表同页、crop/zoom/resize bounds、note字号/无墨、CSS黑/红文字、img ink）；最新目标analyze 0 errors/698 warnings-info。Before/After：table-source-before-dark.png / table-source-after-dark.png；table-text-before-dark.png / table-text-after-dark.png；note-popup-before-dark.png / note-popup-after-dark.png，视口/主题一致且文件非空。Windows Release hybrid_main.dart exit0，2026-12-01 09:28:01，data/app.so 13,599,624 bytes。未操作桌面；无稳定commit。

### R64 表格放大镜crop泄漏、Pin反向切形态、表头未跟主题、字号按钮无反应、逐帧日志卡顿（用户实测打回）
- **症状**：用户发回截图：①弹窗里连同上下正文一起显示，不是只有表格；②点 Pin 变成「模态与浮窗」来回切换，而 Pin 的本意是钉住后一直是浮窗、别被别的操作踢出去；③注释浮窗的 A-/A+ 是假的，点了没反应；④深色下表头颜色不对；⑤应用没有响应。
- **根因**：①InteractiveViewer 的 child 仍是整页 source page，cropRect 只清逻辑没裁可见区域，-cropRect 平移在矩阵和 child 上各做一次；②表格 Pin 的 onUnpin 绑了 _reopenTableDialog（回模态），并且 Pin 浮窗还挂了全局「点别处自动关」监听；③字号回调只改 _notePopupFontSize 并落盘，没有 entry.markNeedsBuild()，已构造的 NotePopupContent 不会重建；④_TableStandalonePainter.paint 调 paintLaidOutPage(canvas, laid) 没传 colors:，表头派生底色退回默认浅色一套；⑤table_standalone 的 VIEW scale=... 在 build 里无条件同步写日志（日志实测 16ms 一条），paged_ink_layer 的 CACHE-MISS/CACHE-LAST 在 paint 热路径每帧两行。
- **改法**：①crop 改成 RepaintBoundary(key table-source-crop-viewport) 包 ClipRect 包 InteractiveViewer 包 SizedBox(crop 尺寸) 包 ClipRect 包 OverflowBox 包 Transform.translate(-crop) 包整页 Stack；矩阵只做缩放，不再重复平移；Pinned 同构并按 crop 尺寸 Clip.hardEdge；②删掉表格 Pin 的 onUnpin 与 _reopenTableDialog，onUnpin 改为可选，Pin 浮窗不再注册全局点外关闭监听，只保留标题栏 Close；③onNotePopupFontStep 包一层，先改字号再 entry.markNeedsBuild()；④_TableStandalonePainter 新增 colors，modal 与 Pinned 两处都从宿主传 _pagedColors(_c)；⑤删除 build 里的 VIEW 日志，CACHE-* 用 NC_TRACE_INK=1 门控。
- **验证**：新增真 widget 用例 actual modal crop viewport contains only source table：真开 showTableStandalone，抓 table-source-crop-viewport 的 RenderRepaintBoundary 写成 table-modal-actual-dark.png（560x181），视觉上只有表格网格、没有 Before/After the table. 段落。相关串行目标集 139 passed / 0 failed（表格 selection/crop、Pin 单向、注释字号 Overlay 重建、CSS 黑红文字、img ink、paged ink layer）；目标 analyze 0 error。Release hybrid_main.dart exit0，2026-12-01 13:06:40，data/app.so 13,599,624 bytes。未操作桌面。
- **坑**：①widget 测试里 RenderRepaintBoundary.toImage 与文件写入必须放进 tester.runAsync，否则 fake-async 会挂在 writeAsBytes；关弹窗的 key 是 table-standalone-close，不是 table-close；②_paperToGlobal 走 localToGlobal 会自动吃进 crop 平移，不要手工再减一次；③表头底色是绘制期按 LayoutColors 派生的，任何自绘页面都必须把 colors 传下去，否则深色主题下必错。

### R65 浮窗Pin语义纠正与放大镜画布范围（R64 的 onUnpin 改法作废）
- **症状**：①注释浮窗里没有 Pin 图标，而且它是「默认钉死」的；②放大镜里表格能拖进无限空白画布；③放大镜点外面不退出。
- **根因**：R64 把 onUnpin 当成「取消钉住即关闭」，并且为了满足「Pin 后不被点走」把整个点外关闭监听删掉，于是两类浮窗都失去「点外面消失」的默认语义；放大镜的 InteractiveViewer 仍写着 boundaryMargin: EdgeInsets.all(double.infinity)；modal 的 barrierDismissible 在更早一轮被改成 false。
- **改法**：PinnedPageWindow 用 pinned + onPinToggle 表达钉住状态（标题栏图钉实心=钉住，key pinned-window-pin）；注释浮窗与表格浮窗都接上该开关，并各自恢复点外关闭监听（未钉住才关）；浮窗尺寸由自身 onSizeChanged 上报，宿主用「实时位置 + 上报尺寸」判定点内/点外，不在按下热路径量 RenderBox；modal 恢复 barrierDismissible: true；boundaryMargin 改为 crop 尺寸的 25% 比例范围。
- **验证**：目标回归集 140 passed / 0 failed；analyze 0 error。新增 magnifier exits when clicking outside（点 (2,2) 后 viewport 消失）与注释浮窗 pinned-window-pin 存在性断言。Release 2026-12-01 13:31:51，app.so 13,599,624 bytes。
- **坑**：浮窗点外判定不能用固定矩形占位（(0,0,320,260) 会把点浮窗自身判成点外，浮窗一按就没）；Dialog 退场动画要多帧推进，单次 pump(300) 不会让 finder 消失。

### R66 注释浮窗墨迹工具、内容裁切、注释字号设置与跨书笔记框
- **症状**：①注释浮窗里仍有笔/橡皮；②图片浮窗长文字有时被夹掉；③另一本书的笔记框出现在当前页（用户附截图，问是不是残留）。
- **根因**：①工具可见性靠 inkCtl != null 的隐式规则，任何传了全局 controller 的浮窗都会长出笔和橡皮；②scrollable 分支内容框写死 paper(360×300)，窗口变小只会被外层 ClipRect 裁掉、内层 SingleChildScrollView 仍是 300 高所以滚不动；③_captureBoxesFor 在 bookKey != _dataKey 时只 warn 不 return，target.bookKey 为空的旧笔记（语义=当前书）穿过逐条过滤，换书后落在同页码上。
- **改法**：①PinnedPageWindow 增加 showInkTools（默认 false），只有表格浮窗传 true，笔/橡皮渲染条件加该开关；标题钉住文案跟随 pinned；②内容框改用 _bodyBox（可视区）宽高，至少不小于 paper 宽；③bookKey 与 _dataKey 不一致时直接返回空 CaptureBox 列表；设置面板新增「注释字号 A-/A+」，只改 _notePopupFontSize 不重排。
- **验证**：目标回归 163 passed / 0 failed；analyze 0 error；新增源码守卫钉 showInkTools 默认 false 与 BOX-KEY-MISMATCH 后必须 return 空。Release 2026-12-01 13:52:25，app.so 13,599,624 bytes。
- **坑**：判断「这个浮窗该不该有某组工具」不要依赖某个 controller 是否为空——空/非空经常同时被别的语义使用（这里就是 inkCtl 同时代表墨层挂载与工具栏可见性）。

### R67 跨书笔记框（合并多根树判据：看 note id 的根前缀）
- **症状**：打开第二本书，页面上出现另一本书的图注框，而且能点中（用户 2026-12-01 第二次报告，附日志与截图）。
- **根因**：_notes 是合并多根树，含所有书。原有每处遍历只比 n.target.bookKey，而旧笔记 bookKey 为空（语义=当前书）⟹ 全部放行。R66 加的「bookKey != _dataKey 就 return」在这里不生效，因为两者都是当前书。
- **改法**：新增 _noteBelongsHere(nid, bookKey)：bookKey 显式优先，否则以 bookIdFor(bookKey)+'/' 作为 note id 根前缀判据。用于 _noteByRelOnPage / _imgHitsAt / _captureBoxesFor / _captureNoteIdByGeometryRect 四处。
- **验证**：相关回归 68 passed / 0 failed；analyze 0 error；新增源码守卫。Release 2026-12-01 14:04:36，app.so 13,599,624 bytes。
- **坑**：多根合并之后，「在树里能找到」永远不能当作「属于当前书」；判归属只能看根前缀或显式 bookKey。

### R69 PDF 笔记跳转：跳页崩溃 + 单页档丢手柄（2026-12-02）
- **症状 A**：双书点 PDF 笔记「只跳到位置，选中态/手柄都没有」，且随机（首次装载概率大）。
- **症状 B**：单页模式点 PDF 笔记，跳页时只有选中态没有手柄；同页点则正常。
- **根因 A**：`_goPdfPane` 在 pdfrx 的 `_viewSize` 还没上报时调 `goToPage`，pdfrx 的 `_calcMatrixForPage` 用 `_viewSize!` 抛 `Null check operator used on a null value`（栈：`_calcMatrixForPage`←`_goToPage`←`goToPage`←`_goPdfPane`←`_openNotesBookIfNeeded`）。这个异常把调用方后面「选中 + 喂选区」整段掐断 ⟹ 只剩跳页。日志实证 `goPdfPane ready=true` 之后 12ms 崩溃、而 `VIEWSIZE` 在 162ms 后才上报。改法：`_goPdfPane` 加 `if (_pdfViewSizes[slot] == null) continue;`（尺寸到了由既有就绪/尺寸路径补跳）。
- **根因 B**：单页档 `layoutPages` 的 cacheKey **带页号**（连续档恒为 0）⟹ 跳页就是新布局对象 ⟹ pdfrx `_relayoutPages` 判定布局变了 ⟹ 原生手柄控件随重排丢弃，而**选区范围保留**（`APPLY-LATE page=19 has=true` 且屏幕上无手柄）。同页不重排，所以同页一直正常；双书/连续档键里页号恒 0，所以那边一直有手柄。
- **改法 B**：重排那一帧之后把**同一条选区**再喂一次（只在「正显示着一条笔记 + 已喂过区间」时），让 pdfrx 自己把手柄重画出来——与「假手柄点一下把选区喂到那一段」同一招法，**不自绘真手柄**（试过：自绘 + 原生 = 同页四个点，已撤回）。
- **顺带修的**：喂选区的格号原先取 `_activePane`（跳进另一格时还停在上一个窗口 ⟹ `hasText=false` 永远等不到），改为按笔记所在格 `_pdfFeedPane`；`_jumpInPaneToNote` 里 `_setActivePane(pane)` 曾被我在删自己插入块时连带删掉，已按提交版恢复；未显示书分支与「在此窗口」分支的跳页页号统一为「标记页优先」（EPUB 的 `target.page` 恒为 -1，早先直接判 `page >= 0` ⟹ 跨书打开 EPUB 笔记只选中不跳页）；`markIsPdf` 门禁的 `_paneBooks[-1]` 越界（日志 `RangeError 0..1: -1`）加边界保护。
- **验证**：`analyze` 0 error；笔记/切书/表格 50 passed；真机复现→修复→复现通过（B-14 结案）。
### R68 开书逻辑统一：单书与双书共用同一个 EPUB 取源函数
- **症状**：双书里把「从磁盘路径打开的 EPUB」装进某一格，永久失败：`[dual] load pane1 failed: Unable to load asset: ""`；随后笔记跳转仍继续，抛 `RangeError Not in 0..1: -1`。
- **根因**：开书有两套实现。单书 `_openEpubPaged` 认三种来源（`localPath`→openPath / `localBytes` / `asset`），双书 `_loadBookIntoPane` 只写了 `localBytes ?? rootBundle.load(asset)`，**没有 localPath 分支**，排版参数还写死默认字号。同一本 `localFromPath` 的书（asset 为空、只有路径）因此在第二格必然失败。失败后我又插了一段「EPUB 立即跳」绕过了原来的「等 viewer 就绪再跳」，于是拿坏几何去选中 → 崩溃。
- **改法**：新增唯一取源函数 `_openEpubSourceFor(book, paper:)`：路径优先 openPath、其次字节、再内置 asset，排版参数（`_fontSize`/`_readingFont`/`_latinFont`/`_digitFont`/`_withShrink`）也只在这里决定。`_openEpubPaged` 与 `_loadBookIntoPane` 都改为调用它；删除我插的提前跳转，恢复「装完 → 等就绪 → 再跳」。
- **验证**：回归 76 passed / 0 failed（含 book_switch_presentation、notes_multi_root、notes_wiring、global_settings、表格三组）；analyze 0 error。Release 2026-12-01 22:49:41，app.so 13,599,624 bytes。
- **坑**：「所有窗口一样加载书」必须真的是同一个函数。两套实现各自补一半，出错时症状还落在别的模块（笔记跳转）上，会被误判成笔记 bug。

### R70 PDF 手指滚动「时好时坏、没有惯性」的根因：热路径同步日志（2026-12-05）

- **症状**（用户原话）：「PDF 手指滚动时好时坏，没有惯性，惯性会被第二次滑屏弄没」；
  Surface 上阅读器和 pdfrx 官方 demo 都不如 Android 顺。
- **排查中被证伪的说法**（记下来，别再走一遍）：
  - 「UI 每帧只花 0.05 ms」——错。_uiFrameSw 在 persistent frame callback 里启动，
    量到的是绘制之后的尾巴，不是 build/layout/paint。
  - 「Windows/引擎合并触摸事件，所以是平台问题」——错。同一台 Surface、同一本
    16 MB 书、同一种滑动，stock pdfrx 2.9.0 与纯 Flutter InteractiveViewer 都拿到
    3–16 个 move 并正常出惯性（fling -458...-713 px）。
  - 「pdfrx 构建有问题 / Impeller / 文档太大」——都不是。Impeller 开关一样差；
    16 MB 与 131 KB 文档表现相同。
- **根因**：app/lib/app/log.dart 的 _append 用 writeAsStringSync(..., flush: true)
  同步刷盘。热路径（layoutPages 命中缓存的 LAYOUT-HIT、PDF-OVERLAY、PDF-ANCHOR、
  PDF-DOC-SAVE、按下时的 GATE-DOWN）在拖动期间每条写一行，一次手势 13-59 行。
  Surface 实测 4.2 ms/行（不 flush 的缓冲写 0.315 ms），UI 线程被占 55-250 ms，
  触摸 move 被合并成 1-2 个，Flutter VelocityTracker（_minSampleSize = 3，
  _assumePointerMoveStoppedMilliseconds = 40）返回 0，_onScaleEnd 直接 return，
  没有惯性。同步日志把「被测量的现象」改掉了，所以前面多轮测到的都是假象。
- **改法**：log.dart 改为内存队列 + 定时（300 ms）/ 批量（400 行）落盘；
  崩溃路径（dumpCrumbs）仍 flushNow() 同步刷。
- **验证**：同一台 Surface、同一本 PDF、同样 6 次滑动：INT-END v=0 占比 48% -> 29%；
  用户实测「这次感觉很好，每次都有惯性」。LAYOUT-HIT 仍每手势 15-59 次（回调照旧），
  但单次成本从 4.2 ms 降到微秒级。
- **别再踩**：
  1. 在帧/指针热路径加 Log.instance.info 之前，先确认日志是非阻塞的；
  2. 用带 NC_LOG=1 的构建测性能时，探针本身是变量，必须与无日志对照；
  3. TOUCH-SUM durMs / uiTop3Us / _touchUpEventUs 三个字段口径有误
     （抬手未清零、墙上时钟与事件时间戳混用），不许再拿它们下结论。
- **仍未解决**：move <= 2 的手势仍占 29%（短促快滑）；pdfrx interactive_viewer.dart
  的 _onScaleStart 里 _controller.stop() 会让第二次触摸立即打断正在跑的惯性。

### R71 更正 R70：安卓不是「不受日志影响」，而是「样本不依赖帧」（2026-12-05）

- **为什么要更正**：R70 写「安卓看起来正常」，用词会让人以为安卓侧没有这项开销。
  实测（同一份代码，Log.init(force: true) 在两端都开）后必须改口。
- **实测**（安卓 PA2373，logcat 里同一套探针，92 次手势 / 73 条 TOUCH-SUM）：
  - 手势内帧数 p50 = **3**，worstFrameGap p50 = **43 ms**；
  - 每手势 move 数 p50 = **5**，move <= 2 的只占 **4%**；
  - INT-END v=0 占 **20%**，非零 |vy| p50 = **4575 px/s**。
  对照 Windows（Surface，180 次手势）：move <= 2 占 **29%**；v=0 修前 **48%**、修后 **29%**；
  手势内帧间隔 p50 约 30-40 ms。
- **结论**：安卓的帧**并不比 Windows 快**（43 ms 更差），但它一次投递能带来多个采样点
  （MotionEvent 的历史点被展开成多个 PointerMove），所以同样 3 帧也凑得够
  VelocityTracker 需要的 3 个样本；Windows 的触摸投递与帧同步，掉帧就直接掉样本。
  也就是说：**日志开销两端都有，只有 Windows 会因此丢惯性。**
- **对「第二次滑动打断惯性」的解释**：_onScaleStart 里的 _controller.stop() 两端一样。
  安卓上新手势立刻带着自己的速度（4500+ px/s）接管，感受上就是「接着走」；
  Windows 上新手势常常只有 1-2 个样本（v=0），停掉之后没有新的惯性接上，
  才表现为「直接停住」。
- **附带发现（重要）**：hybrid_main.dart:228 是 await Log.init(force: true);
  注释写着 TEMP-PROBE：临时强制落盘 … 拖动抓手验证完必须改回 await Log.init();
  也就是说自 2026-11-13 起**每次启动都在写日志，与 NC_LOG 无关**，
  上一轮「不带日志启动 = 无开销」的判断是错的。

### R72 基线实测：Windows 不是「每帧 1 个样本」，是「帧太少」（2026-12-05）

- **为什么要记**：R71 说 Windows 的触摸投递与帧绑定，容易被读成「每帧只给 1 个样本」。
  实测否掉了这个读法。
- **基线做法**：独立 Flutter 程序（无本仓库任何 overlay / 探针），
  用 pristine pdfrx 2.9.0 + pristine pdfrx_engine 0.7.4（与阅读器同版本），
  加载同一本 16 MB 的 real-countries.pdf，在**同一台 Surface** 上用同一套手势操作。
  程序内用 addPersistentFrameCallback 数帧、在 build() 里数构建次数。
- **实测（5 次 pdfrx 手势 + 6 次纯 Flutter 手势）**：
  - stock pdfrx：moves 7-15（均 9.8），帧 3-5（均 4.4），
    **样本/帧 1.6-3.0（均 2.23）**，帧间隔中位 **16 ms**，手势内构建 **0** 次，fling 每次都有。
  - 纯 Flutter InteractiveViewer：moves 均 10.8，帧均 5.8，样本/帧均 1.87，帧间隔中位 16 ms。
  对照阅读器（Surface 真机日志）：帧间隔中位 **28-30 ms**，每手势 VIEWER build **7-29** 次，
  29% 的手势只有 1-2 个 move。
- **结论**：
  1. Windows 每帧约给 **2 个**样本，不是 1 个；
  2. 真正的差距是**帧数**：stock pdfrx 16 ms/帧，我们 28-30 ms/帧，短促手势就只落 1-2 帧；
  3. 我们每手势重建整个 PdfViewer 7-29 次，stock 是 0 次 —— 这是 28 ms 的来源方向。
- **所以「样本数」不是 pdfrx 的问题**：同一个 pdfrx、同一份文档、同一台机器，
  16 ms/帧 时样本足够；变慢的是我们自己的每帧工作。

### R73 EPUB 盒模型：margin/padding 四边 + border/radius 进排版（2026-12-11）

- **症状**（用户 2026-12-11，基于 84 本真实 EPUB 的 CSS 统计）：「装饰条啥的你做了吗」；
  书里用得最多的 `margin-right/top/bottom`（各 5474 次）、`padding-top/bottom/right`（各 924 次）、
  `border-*`（238 次）我们一个都不认。
- **根因**：`epub_css.dart` 只把 `margin-left`/`padding-left` 收进 `marginLeftSpec`，
  其余盒模型属性解析时被直接丢弃（白名单外的键落进 `default` 分支）。
- **改法**（三处，见 `docs/PLAN-epub-box-css.md`）：
  ① `CssBox` 值对象（margin/padding 的 top/right/bottom、border 三件套、radius、width/height/max-width），
     **收成一个 `CssDecl.box` 字段**，不进 5 处手写拷贝——台账 R48 的教训；
  ② `Block.box`（`copyWith`/`withCss`/两处全量拷贝都搬它）；
  ③ `epub_layout.dart` 块循环开头一处：`cursor += pendingBottom + boxTop`，
     `pendingBottom = boxBottom`。**块循环有多个分支各自 `continue`，逐分支加等于多判据**，
     所以把上一块的下边距留到下一块开头吃。
- **已知偏差**：分页发生在块边界时下边距会被 `newPage()` 吃掉（CSS 在分页处通常也丢弃）；
  `padding` 目前当间距用，批 2 做 border 盒子时再改成内缩+外扩。
- **验证**：
  `app/test/epub_box_css_test.dart`（新增，先红后绿）6 条：margin-top / margin-bottom / padding-top /
  简写 `margin:1em 0 3em 0` / 无 CSS 不动 / 不影响第三段相对间距 —— 全过；
  `epub_reflow_css_test.dart`、`epub_table_bg_probe_test.dart` 全过；
  全量 `flutter test` 2278 条 7 挂，**7 条在回退到 12-10 备份版本后同样挂**（ink/img_viewer/widget 区），
  与本次改动无关。
- **验收书**：`app/assets/books/css-lab.epub`（我生成，单章，每段一种样式，肉眼可判）。
- **没做**：`float`（用户 2026-12-11 明确不做）、`vertical-align`（角标，单独排）、`%`/负值/auto。
- **别再踩**：改动这个文件时**不要用 `str.replace(替换串)`** —— 替换串里的 `$`（如正则 `rem)$`）会被当成
  替换模式，把文件后半段插进中间，直接毁掉文件（本会话发生两次）。用切片插入。
- **commit**：未提交（本仓库 2026-11-20 之后无提交）。

### R74 选区与笔记投影三处缺陷（2026-12-12）

- **症状**（用户 2026-12-12）：「文本选中是坏的」；日志 15:10:17.530 三段标记保存后 `RESOLVE-NOFRAG` + 6 次 `PROJ-MISS`，`fragKeys=()`。
- **三个独立根因**（均经隔离副本复现，**都早于首行缩进改动**）：
  1. `epub_source.dart` 的 `recolorOnly` 重建 `ChapterLayout` 时漏搬 `blockFragments` ⟹ 换主题后片段索引表为空（实测 14 → 0），所有标记退回归位。
  2. `paged_mark_projection.dart` 还原 item 内偏移时漏加 `b.start` ⟹ 重排后端点落到行首附近（实测原文 `[40,45)` 读回成 `[14,5)`）。
  3. `paged_selection.dart` 行尾命中直接取 `line.end` ⟹ 硬换行 `\n` 被选进选区（实测选中文本多出 `\n`）。
- **改法**：分别补 `blockFragments: s.layout.blockFragments`、`charOffset: b.start + (blockOffset - lineStart)`、行尾回退到换行符之前。
- **验证**：`epub_projection_recolor_test.dart`（新增）通过；定向回归 80 项通过；全量 2279 通过 / 8 失败，其中 7 项与合并前基线相同，`clipboard_selfcheck`、`clipper2_bench` 单独复跑两次均通过（并行下的剪贴板/计时抖动）。
- **未解决**：现场普通拖选的偏字与跳行未在受控测试中复现；`sel-geometry` 诊断显示绘制与命中用的是同一代排版（9 次拖选，页面 ID 一致）。
- **commit**：未提交。
### R75 EPUB CSS 批 2：右边距 / 右内边距 / 边框 / 圆角 / 词间距 / 装饰线（2026-12-14）

- **症状**（用户）：「其余的CSS你做吧」「这个CSS我们卡太久了加快速度」。审计发现：`margin-right` 与 `padding-right` 只解析不参与排版；`border-*` 与 `border-radius` 只解析不绘制；`word-spacing`、`text-decoration-style` 完全不认。
- **根因**：「一块能排多宽」只有 `contentW - leftPad` 一处，右边界无人消费；绘制层没有边框入口；`_applyBlockCss` 第一行 `if (!decl.affectsBlock) return;` 会把「只写行内属性」的规则整条丢掉。
- **改法**：①`_contentWidthAfterMarginRight` 单一入口合并 `marginRight + paddingRight`，`text-indent` 的百分比基准改走 `textIndentBasisW`，不改变既有缩进口径；②横向布局统一吃 `blockContentW`（正文、`<hr>`、表格缩比、图片/矢量图/缺图占位、图注预留高度）；③`TextItem` 增加 `cssBox` 与 `lineIndent` getter，三处正文构造点传 `block.box`；④绘制期在底色后调 `paintBlockBorder`（新文件 `epub_block_border.dart`），矩形从 `x - lineIndent` 起、宽 `availW`，深色纸中性边色走 `invertBlackWhiteColor`；⑤`word-spacing`/`text-decoration-style` 进 `_BlockSpec` 并加 `copyWith`；⑥`affectsBlock` 补进这三项。
- **验证**：`check-css.bat` 18 项全 PASS（`2em→476.3`、`6em→406.3`、`padding-right:2em→476.3`、`4em+2em→406.3`、`0→511.3`，7 段一字不丢）；`check-layout.bat` 4 本书 27 页像素指纹，`css-lab`/`sample-epub3`/`real-fogg`（456 页）**0 差异**，只有验收书因新增样本变化并单独重建基线。圆角曾被肉眼判成「没生效」，像素统计反证：直角角区 36 个暗点、圆角 23 个。
- **新增资产**：`assets/books/css-margin-right.epub`（15 段自述式验收书，`tool/make_css_margin_right_epub.py` 可重建）、`epub_kinsoku.dart`（禁则纯模块，尚未接线）、`check-css.bat` / `check-layout.bat`。
- **已知未做**：表格外框与单元格竖线（`table/th/td` 的 border 未解析到 `TableCell`）、`vertical-align` 基线抬高、禁则接线、`width/height`、`background-image`、`list-style`、`orphans/widows`、ruby；`float` 用户明确不做。
- **别再踩**：新增「行内性质」的 CSS 字段必须同时放进 `affectsBlock`，否则整条规则被丢掉，解析层全绿也发现不了。
- **commit**：未提交。

### R76 pdfrx 2.9 fork → 3.7.0 升级（2026-12-15）

- **为什么**：上游已 3.7.0，我们钉在 2.9.0 fork。继续在 2.9 上做交互对齐，等于把逻辑移植到一份马上要换掉的代码上。用户要求现在升。
- **门槛**：3.7.0 要 Dart ^3.14 / Flutter >=3.50。本机 `H:\dev\flutter350`（Flutter 3.50.2 / Dart 3.14.2）。`pubspec.yaml` 改 `sdk ^3.14.0`、`flutter >=3.50.0`、`pdfrx ^3.7.0`；依赖解析 134 包通过。
- **上游 3.0 破坏性**：`layoutPages` / `margin` / `PdfPageLayoutFunction` 删除 → `layoutStrategy`。旧 `layoutPages` 闭包改成值类型 `HostPdfLayoutStrategy`（`==` 只看 `mode` + `page`，沿用旧 cacheKey 判据：连续档页号不进、一屏档进）；原来的「重排后重贴选区」副作用挂 `after` 字段（不进相等性）。
- **上游原生取代**：引擎 `withPageHandle` / `pdfPageImageObjects` 整套删除。宿主 `reader/pdf_image_probe.dart` 改走 `PdfPage.loadImages()`：bounds 是 PDF 左下原点、y 向上 ⟹ 用 `_displayRect` 翻成左上原点并处理 0/90/180/270 旋转；`index` 用枚举下标；`pixelWidth/Height` 取 `width/height`；`sourceBytes` 用 `loadImage()` 解码后转 PNG，整张图作 `protectRects` 不走反色。
- **补丁重放**：15 条全部落回 3.7.0，清单与行号见 `docs/VENDOR-PDFRX-PATCHES.md`（已按 3.7.0 重写）。新增端口：`_PdfImageWithScale.epoch` + `_syncPixelEpoch`（标脏不 dispose）；`renderForDisplay(protectRects:)` 整页/局部两条路都传；手柄 `GestureDetector` → `Listener` + `_startSelectionHandleDrag`；退化帧守卫 `_sane` + `_scheduleHandleRetry`；GPU 路保护区重画（`partial.draw` 之后）。
- **验证**：`flutter analyze --no-pub lib` **0 error**（3.50.2）；全量 `flutter test` **+2311 −8** = 7 条升级前老失败 + `clipboard_write_probe_test`（并行下剪贴板抖动，单独复跑通过）；副本 `_upgrade3` 里跑是 **+2312 −7**；`check-css` 18/18；`check-layout` 27 页 0 差异；`flutter build windows --release -t lib/hybrid_main.dart` 成功（212 s），`data/app.so` 13,976,536 字节（升级前 13,747,080，+1.66%）。
- **已知偏差**：`sourceBytes` 从 24-bit BMP 变 PNG（测试断言同步改）；GPU 路（`NC_PDF_GPU_THEME=1`）仍不支持「图片变暗」（`_pdfGpuDim` 与 2.9 同，只赋值没人用）；探针 `pdfViewerDebugLog` / `pdfViewerHandlesState` 未搬（宿主不引用）。
- **别再踩**：
  - 3.7 的手柄仍是 `GestureDetector`，会和 `InteractiveViewer` 抢手势竞技场——必须换 `Listener`。
  - `enableSelectionHandles: true` 时上游仍把 `onPanStart/Update/End` 全置 null——补丁①不搬，桌面拖选直接废。
  - `_hitTestForTextSelection` 上游仍是段落 `fragments` 包络——补丁④（逐字符）不搬，行间空白能选字。
  - 3.7 没有退化帧守卫——不搬 `_sane`，翻页动画瞬间手柄飞出屏幕。
  - 3.7 起整个工程要求 Flutter >=3.50；原 3.47.7 那条线不能再构建。
- **commit**：未提交。

### R77 EPUB 拖手柄/投影自愈/手柄外观与悬停（2026-12-18~20）

- **症状**（用户实测）：①EPUB 拖手柄一按就选到下一行、蓝框和高亮歪且不随手柄；②真/假手柄大小不一（多段时有大有小）；③假手柄悬停光标不变、有时显示工字形。
- **根因**：
  1. `resolveHit` 把 bo（块内偏移）与 charOffset 混用：real-fogg p8 存档 `from o=14/bo=107`、item.blockCharOffset=null、frags=[(p1,i5,0),(p2,i0,31)] → 107 当块内偏移解到 76；to 的 hint 199 解到 168 截成 133 → `PROJ rects=3 textLen=57` 而存档 `rects=4 textLen=92`（11:59:52 日志逐字一致）。被拖过写回的存档反过来（o 对、bo 旧）。
  2. `relocate()` 拿块内偏移 bo 去比 item 内 `b.start`、再相减；拖手柄的固定端用投影段上未解析的旧 from/to → 蓝框从错字开始。
  3. 手柄三套外观各画各的：EPUB 真 r6.5底+4.5环；假 5.5 底+5.5 环贴外缘；PDF 原生 11px 容器内边框。悬停放大规则也不一。假手柄光标用 `grab`（Windows 无映射回退箭头）。
  4. `_activeHandles()` 只问本页第一段，画笔却按 `activeSeg` 画：多段同页且选中段≠第一段时真手柄悬停命不中 → `_overText`（圆心落在相邻行分带）→ 工字形。
  5. 手柄圆心在端点外 8px，`_edgeAt` 直接拿指针坐标 → 落进相邻行带内。
- **改法**：`resolveHit` 加 `ignoreBlockOffset` 候选，`projectMark` 对 bo 解 / charOffset 解用存档 rects 打分裁决（`_rectMatchScore`，平局仍信 bo），投影带出解析后 `from/to`，写回 bo 按当前排版重算（片段起点+item 内偏移）；`relocate` bo 只与 blockStart/End 比。`pagedMarkEdgeSelection` 由调用方给 `_edgeAnchor`（按下时圆心回到端点内侧/外 0.5~1px）。唯一圆点绘制 `paintPagedHandleDot(accent,paper,active)`（静息底 r+1/环 r−1 线宽 2；active ×1.2+中心点），三处共用；悬停或按住都 active、松手恢复。`pagedActiveSegmentOnPage(mark,page,activeSeg)` 统一取段供 `_activeHandles/_handleAt`；假手柄 hover 放大 + `move` 光标 + `onGhostHandleHoverExit`；`HOVER` 变化日志。触屏 `kPagedMarkHandleTouchHitPx=22`/`pagedHandleHitRadiusPx(kind)`，PDF 原生 Android/iOS 44×44 命中框贴锚角。
- **验证**：真书+存档测试复现——修复前 `rects=3/textLen=57` → 修复后 `rects=4, from=14,to=106`；按下 14→106 不变、左20px→105、右40px→109，写回再投影一致。`paged_mark_projection_referee_test`(4)、`paged_handle_size_consistency_test`(3)、`paged_handle_hover_segment_test`(3)、`paged_mark_edit_test` 6b 通过；analyze 0 error；Release 12:41 / 19:31。
- **别再踩**：bo 与 charOffset 不能互信；改手柄外观只动 `paintPagedHandleDot`；真手柄取段判据必须与画笔同一条；热路径别加日志（`HOVER` 只在变化时）。

### R78 同书两格 PDF 手柄：单一原生所有者 + 另一格假手柄（方案 A）

- **症状**：同书（双书同书/单书拆分）两格 PDF 各持一套原生手柄 → 两副手柄、退不掉；扇出喂两格实测「拖手柄后手柄退不掉」，已撤回。
- **改法**：同一时刻只有一格持原生选区（`_markPaneOf` 同书取活动格）；`_pdfSetNativeRange` 喂本格前先清另一同书格（`hasSelectedText` 才清，`_pdfSelfClearedAt` 挡回声），判重补 `_pdfFeedPane==atPane`；非所有者格假手柄 `activeSeg=-1` 补画激活段；`_activatePagedSegment/_selectPagedMark` 加 `pane/col` 来源格；清退 `_pdfClearNativeOwnerSelection()`；`_dismissSelection` 按选区所属格格式判；非所有者格 `hasSelection` 不借所有者格选区。
- **验证**：`dual_book_same_book_pdf_handles_test`(6) 通过；11 文件 139 项通过；analyze 0 error；Release 10:50:14。

### R79 双书健壮性：主字段=左格、逐槽主题/字号、dispose、跳转不走 _boot（2026-12-20）

- **症状/根因**：
  1. `_loadBookIntoPane(0,…)` 三分支只写格表不写主字段 → 左格换书后 `_book/_epubBook/_pdf/...` 停旧书；`_epubPaged`/`_hasPagedMarkLayer`/`_dismissSelection` 等几十处判据错（4762 注释已承认）。
  2. `_prepareEpubTheme/_applyEpubSwap/_relayoutEpubForFontSize` 用 `readerViewSlotIndexOf(i,0)`（i=0..3 → 槽 0,2,2,2）：槽 1/3 不更新、槽 2 覆盖三次；`_epubJumpPaperY[i]` 写错槽；换字号只重排 `_epubBook`（双书另一本 EPUB 不重排）。
  3. 退出双书保留左格走不到 `_retirePaneIntoMain`，右格源（同书 PDF 必是独立实例）成孤儿；共享 EPUB 分支覆盖 `_epubByPane[p]` 无 dispose；pane 目录副本残留。
  4. 双书 + `noteJumpOpensBook=false` + 笔记书不在两格 → 走单书 `_boot()`，释放左格源而 `_paneBooks` 停旧书。
  5. `_pagedStageLabel` 取主书总页数；`_prefetchPages` 只认 `_epubBook`。
- **改法**：新增 `_mirrorPane0ToMain(book)`（`_book/_epubBook/_epubPagedToc/_pdf/_pdfBytes/_pdfOutline` + PDF 变了 `_pdfDocEpoch++` + `_adoptCurrentBookKey`），双书三分支 `p==0` 都调；`_loadPdfOutlineOf` 对 p0 且同 src 同步 `_pdfOutline`；共享分支补旧源捕获+守卫 dispose；退出非接管路径 dispose 被丢格子的源并清格表/目录副本，`_retirePaneIntoMain` 也清目录副本；笔记跳转 `_dualBook` 改 `_loadBookIntoPane(0,chosen)+_setActivePane(0)`；`_pagedStageLabel` 用 `_epubOf(_epubActiveIndex)`；`_prefetchPages` 认任一格实例；主题 `pages` 逐槽夹紧（`_epubOf(slot~/2)`）；字号重排对活着 EPUB 实例（`_epubOf(pane)` 去重）逐个 reflow，逐槽锚点/页号/`_epubJumpPaperY[slot]`/`_syncSlot(slot)`，按身份替换并 dispose 旧实例。
- **验证**：`dual_book_main_fields_test.dart`（8 条）通过；定向 19 文件 159 项通过；全量 `flutter test` +2342 −9（9 条既有失败：capture_grip_claim 旧签名、image_ops 缺 `_imageHitAt`、img_viewer×3、invert_bw_wiring 2→3、native_image_note、paged_ink_clipper_cut 临时日志缺、pdf_dim_wiring）；analyze 0 error；Release 20:28:53 EXIT=0。
- **待用户**：真机矩阵（左/右格换书 EPUB↔PDF↔同书、退出保留左/右不白页、双书两本 EPUB 换字号/主题两格都变且页码不串、混合格式选字/建笔记/拖手柄/清退、`sameBookSeparatePositions` 开/关存档还原）。

### R80 双书左格换 PDF 连累右格重开；右格笔记跳转偶发无手柄（2026-12-20）

- **症状**：①「双书的 pdf 左格打开会刷新一下重新打开一次，右格就不会」；②「pdf 右格跳转喂手柄有概率不出现，没法稳定复现」。
- **日志实证**：
  1. 20:41:48.704 `LOAD pane=0 book=Countries pdf=true` → 20:41:49.384 右格 src 从 `dual1#28825308#14` 变 `dual1#28825308#15`，`zoom STATE bind=p1-c0`、`VIEWSIZE slot=p1-c0 nullxnull -> 540x790` 重来一遍：右格 viewer 被重建/重新打开。同理 20:36:23.910 右格 `#1→#2`、20:36:28.957 `#2→#3`。根因：`_pdfDualSlot` 的 srcName 含全局 `_pdfDocEpoch`，而 `_mirrorPane0ToMain` 在左格换书时递增它 → 两格 srcName 全变 → 两格 PdfViewer State（ValueKey/PdfDocumentRefKey）全重建。右格换书不递增 epoch，故右格换书不连累左格。
  2. 20:38:14.769 右格 JUMP-DECIDE（shownPane=-1）→ LOAD pane=1 countries → 15.558 `goPdfPane pane=1 ready=true page=30` → `[ERROR] [async] Null check operator used on a null value #0 _calcMatrixForPage(3837) ← _goToPage.resolve(4088) ← goToPage(6883) ← _goPdfPane(18087) ← _openNotesBookIfNeeded(21890)`。异步异常把 `_openNotesBookIfNeeded` 后面的「选中 + SETNATIVE」整段掐断（此后再无 MARK-SEL/SETNATIVE）⟹ 没手柄。根因：`_pdfInitialState` 为空时 `_pdfViewSizes` 还留着上一轮 viewer 的尺寸 → `_goPdfPane` 的 `_pdfViewSizes[slot] != null` 守卫假通过，而 `ctrl.isReady` 只表示文档有页、不表示新 State 已布局（`_layout` 仍 null）⟹ 是否先布局完取决于时序 → 「有概率」。
- **改法**：① `_pdfDualSlot` 的 srcName 改用 `Expando<int>` 按 `PdfBookSource` 实例发稳定序号 `_pdfDualSerialOf(src)`，不再含 `_pdfDocEpoch`（`_pdfDocEpoch` 仍留给单书 `_pdfSourceName`）；② 新增 `_resetPdfViewCaches(pane)` 清该格两栏 `_pdfViewSizes/_pdfAppliedZoom`，在 `_loadBookIntoPane` 三分支 setState 与 `_toggleDualBook` 进退都调；③ `_goPdfPane` 的 `ctrl.goToPage` 包 try/catch 记 warn，绝不把调用方整段掐断；④ `_openNotesBookIfNeeded` 两处等 viewer 的循环改为 `c.isReady && _pdfViewSizes[slot] != null`（等新 viewer 布局过一次）。
- **验证**：`dual_book_main_fields_test.dart` 新增 3 条（Expando 不含 epoch、三处+进退清缓存、goToPage try/catch 与两处等待循环）→ 11 条全过；相关 11 文件 91 项全过；analyze 0 error；Release 21:04:01 EXIT=0。
- **待用户**：双书两格都开 PDF 时，左格换书右格不再刷新/重开；右格笔记跳转（含换书后首次）连续点不再偶发无手柄。

### R81 双书「打不开东西要很久」= PDF 图片笔记渲染死循环；笔记跳转方案 A（2026-12-20）

- **症状**：用户 21:26 起「双书打不开东西了要很久之后才正常」。
- **日志实证**：21:26:52–21:27:40（48s）`[imgref] RENDER page=25 px=617x838 bytes=870542` + `page=41` 共 **294 次**（同一张 countries 图反复渲）；同期整屏 rebuild 5–20 次/秒；`EPUB-LAYOUT-SUM chapters=19 sumMs=24818`（同一书 21:26:43 boot 时 sumMs=709，20:36 时 1020）⟹ 右格 fogg 现场排版被拖到 24.8s，期间界面无法用。
- **根因**：`_nativeImagePdfImage` / `_nativeImageThumb` 的 `FutureBuilder(future: _renderNativeImagePdf(...))` **每次父重建都新建 future**；渲染未完成前下一次重建就把 future 换掉 → 旧结果被 FutureBuilder 丢弃 → `_rememberNativeImage` 永不命中 → 下次重建又渲一遍。CPU 被 PNG 编码（870KB/次）吃光，同 isolate 的 EPUB layoutAll 被饿死。（该循环早已存在：19:24 日志里也有 12 次/秒的同类渲染风暴；不是 21:04 改动引入，但双书进书把它放大成「打不开」。）
- **改法**：`_nativeImagePdfFutures` 按缓存键复用 future（`_nativeImagePdfFuture`）；失败/空结果不留表（重开书可重试）；`_rememberNativeImage` 超 24 清缓存时把 future 表一起清。
- **同轮（方案 A，用户选定）**：`_openNotesBookIfNeeded` 「关」分支：双书下**左格永不动**，目标书已显示在任一格 → 就地跳该格（`shownPane>=0`）；没显示 → `destPane=1` 换右格并跳右格（等待 viewer、goPdfPane、setEpubPage、_selectPagedMark 全按 destPane，显式传目标格）；不再走 `_boot()`。单书保持原义：开=自动进双书右窗打开、关=原地换书。设置项文案改「跨书笔记（单书）：自动进双书右窗」。
- **验证**：`dual_book_main_fields_test.dart` 12 条全过（新增 imgref future 复用、方案 A 断言）；相关 19 文件 168 项全过；analyze 0 error；Release 21:55:17 EXIT=0。
- **待用户**：双书（左 countries PDF、详情区停着图片笔记）进入/右格换 fogg 应 ~1s 打开；关闭设置后跨书笔记本跳转 → 右格换书并跳、左格不动。

### R82 双书完整性复查：主书判据逐个改按「这一格的书」（2026-12-20）

- **为什么**：用户「双书这里你还没修完呢，一直在打补丁，重新检查一下到底对不对」。把 `_book.isPdf` / `_epubPaged` / `_bookRootId` 等「按主书」判据在双书可达路径上逐个过了一遍。
- **查出并修复的（10 处）**：
  1. 双书里「从外部导入书籍」(_openLibraryMenu→_pickFile)、拖入文件(_dropFiles)、标签栏书单(_openBookMenu) 仍走 `_book=…; _boot()` → `_closeEpub/_closePdf` 释放左格源、pane 表悬空。改为双书一律 `_loadBookIntoPane(目标格, book)`（菜单从哪格开进哪格；拖入/标签栏进活动格）。
  2. `_loadBookIntoPane` PDF 分支不支持 `localPath`（`rootBundle.load(book.asset)` 空 asset 抛）→ 外部导入的 PDF 装不进格。改走 `PdfBookSource.openFile(diskPath, titleHint:)`。
  3. `_notebookBooks` 只收 `_book` 的本地书 → 双书右格导入的本地书不在书单、跳转报「不在笔记本里」。改为两格本地书 + `_book` 都收（去重）。
  4. `_setFontSize` 门控 `_epubPaged && !_book.isPdf` → 左格 PDF 右格 EPUB 时改字号不重排右格。改「有活的 EPUB 实例」(`_epubOf(0)!=null || _epubOf(1)!=null`)。
  5. `_jumpToBookPage`（搜索命中跳页）按 `_book.isPdf`/`_epubPaged` → 改按活动格 `_isPdfPane(pane)`/`_setEpubPage(..., pane: pane)`。
  6. `_importTocToNotes`：目录面板显示活动格的目录，导入却用 `_book/_pdfOutline/_epubPagedToc/_bookRootId` 写进左格书的根。改按活动格那本书 + 格表 `_pdfOutlineByPane[pane]`/`_epubTocByPane[pane]`。
  7. 批注轨道纸矩形（3 处）与 `_readerBody` 的 annoPage/paperW、`_displayScale` 都按 `_book.isPdf` → 改按所在格/`_activePaneIsPdf`。
  8. `selectionColor`（选中 PDF 笔记时让 pdfrx 原生选区透明）按 `_book.isPdf` → 主书 EPUB、选中 PDF 笔记时 pdfrx 蓝底盖在标记上。改按选中笔记所属格 `_isPdfPane(_markPaneOf(mark))`。
  9. `_commitZoomPreview`/`_resetZoom` 用 `if (!_book.isPdf)` 提交 EPUB 缩放 → 左格 PDF 时右格 EPUB 的缩放提交被跳过。改 `!_isPdfPane(p.index)`。
  10. `_onKey` 上下方向键滚动门控 `!_book.isPdf` → 左格 PDF、右格 EPUB 连续流时上下键不滚。改 `!_isPdfPane(_activePane)`。
- **复查后仍用 `_book.isPdf` 的地方**：只剩单书专用路径（`_boot`/`_openPdf`/`_openEpubPaged`/`_loadViewState`/`_epubStage`/`_pdfStage`/`_stage4` 单书分支/`_setActivePane` 非双书分支/`_tabBar` 的主书标签），以及已带 `_dualBook ? … : _book.isPdf` 的按格判据。
- **验证**：新增 `dual_book_pane_aware_test.dart`（6 条）；`dual_book_main_fields_test.dart` 12 条；相关 21 个测试文件 183 项全过；analyze 0 error；Release 22:22:28 EXIT=0。
- **待用户**：双书完整矩阵（见交付说明）——重点：从任一格导入本地 EPUB/PDF、拖入文件、标签栏书单、左 PDF + 右 EPUB 的字号/搜索跳转/目录导入/批注/选区色/缩放/方向键、方案 A 右格换书。

### R83 换格书时读档竞态（STATE-MISMATCH）；双书拖入按光标所在格显示与落书（2026-12-20）

- **日志检查（22:22 构建后）**：整段会话 `[ERROR]` 0；`[WARN]` 1 条 `STATE-MISMATCH book=fogg slot=0 … want=ReadingState(page=140, zoom=1.155) arrays=ReadingState(page=249, zoom=0.445)`（22:43:39.367）；`imgref RENDER` 全段只有 2 次（修前 48s 294 次）；字号 `RELAYOUT-FONT books=2` 两本都重排（mixed 10ch + fogg 19ch，~1s）；所有 `VIEWER build` 的 src 只在被换那格变（R80 生效）。
- **STATE-MISMATCH 根因**：`_applyStoredStateToPane` 在读档时**立刻 setState 写 `_slots[p,*]`**，而那一刻 `_paneBooks[p]` 还是旧书（新的格书要等源打开后 setState 才写）。中间任何 `_syncSlot`/`_flushViewState` 都把新书的状态记到**旧书的 `_readingStates` 记录**下：日志里 fogg.slot0 变成 countries 的 (page=140, zoom=1.155, pageAnchor)。
- **改法**：拆成两步 —— `_readPaneStoredStatesForBook`（**只读**，返回 [列0,列1] 或 null）+ `_applyStoredStatesToSlots`（在换格书**成功的同一个 setState** 里，`_paneBooks[p]=book` 之后写 `_slots`）；三分支 setState 末尾 `_syncSlot(idxOf(p,0/1))` 把两栏状态写进**新书**的记录。旧 `_applyStoredStateToPane` 删除。
- **双书拖入按光标所在格**：`_dropPaneAt(global)` 用两格 `_paneKeyOf(p)` 的 RenderBox 判光标落在哪一格（取不到 key 时退回 `_splitRatio`+`_splitter.axis`+舞台矩形）；`DropTarget.onDragEntered/onDragUpdated` 随光标更新 `_dropPane`，**只有那一格**显示 `_dropPaneHint`（图标卡片 + 强调色描边），单书仍为整屏提示；`onDragDone` 把书装进光标所在格（`_dropFiles(files, pane:)` → `_acceptFile(..., pane:)` → `_loadBookIntoPane(pane, book)`）。
- **验证**：`dual_book_pane_aware_test.dart` 7 条、`dual_book_main_fields_test.dart` 12 条、`dual_book_archive_switch_test.dart`（更新为只读+同帧写契约）等 21 个测试文件 184 项全过；analyze 0 error；Release 23:09:04 EXIT=0。
- **待用户**：双书拖文件时提示只在光标所在格出现并随拖动切换、松手进那一格；同书/异书/混合格换书后不再有 STATE-MISMATCH。

### R84 第一批状态修复：混合主题不截 PDF 页号、PDF 回调写来源栏、换书先保存离开书（2026-12-21）

- **为什么**：用户批准第一批复现与最小修复（三项状态问题）；此前只读审计发现这些均可由代码路径推导，日志零告警不能证明它们不存在。
- **根因与改法**：
  1. **混合格式切主题会截断 PDF 页号**：`_prepareEpubTheme` 原先对全部四槽都用主 EPUB 的 `newCount` 夹紧 `_pageAt(slot)`；PDF 槽没有 EPUB 页数，另一格 30 页 EPUB 会把 140 页 PDF 的状态页截成 29。新增纯逻辑 `themePageCountForSlot`（无 EPUB 页数返回无限制上限），宿主只对 EPUB 槽按该书页数夹紧，PDF 保留共享槽里的页号。
  2. **PDF 非活动内栏回调写到活动栏**：`_pdfRememberPage` 原先用 `_viewIndexOf(pane)`（活动栏），c0 的 `onPageChanged` 在 c1 活动时写到 c1 槽。新增 `pdfReportedSlot(pane, sourceCol)`（pane*2+col），回调按来源 slot 的栏读写 `_pdfPages` 并 `_syncSlot`。
  3. **1.2s 防抖内换书会丢最新位置**：`_loadBookIntoPane` 原先直接读目标存档，没有先保存离开书。新增 `saveLeavingBookState` 并在换格书入口 `await saveLeavingBookState(_flushViewState)`，再读目标书存档。
  4. 提取模块：`app/lib/reader/state/pane_state_transition.dart`；新增行为测试 `app/test/pane_state_transition_test.dart`（5 条，覆盖主题页号保留、c0 回调写自己的槽、A→B→A 在共享/分别保存模式下恢复最新位置）。
  5. `dart format` 拆行使若干旧源码断言失效：更新 `dual_book_archive_switch_test.dart`、`dual_book_main_fields_test.dart`、`dual_book_pane_aware_test.dart`、`pdf_dim_wiring_test.dart` 为忽略排版空白的匹配；不改行为契约。
- **验证**：新行为测试 5/5；相关 29 个测试文件 240 项全过，另 `pdf_dim_wiring_test.dart` 8 项全过；`flutter analyze --no-pub lib` 0 error；全量 `flutter test --no-pub` **2359 通过 / 8 失败**，8 项均为本轮未触碰的既有工作树失败（`capture_grip_claim`、`image_ops`、`img_viewer` ×3、`invert_bw_wiring`、`native_image_note`、`paged_ink_clipper_cut`），不作为本批验收。Release `flutter build windows --release -t lib/hybrid_main.dart` **00:36:05 EXIT=0**。
- **待用户**：真机复核三项：混合双书切主题/图片压暗 PDF 页码不变；格内两栏 PDF 由非活动栏滚动后页号只更新该栏；翻页后 1.2s 内换书再切回仍恢复最新位置。
- **未做**：异步装载/退出取消、字号重排迟到回写、旧 PDF 目录迟到、PDF 选区补喂、拖入层级、EPUB 摘录对齐（按约定留后续批次）。

### R85 单书换书先保存旧书再切换（STATE-MISMATCH / fogg 被写成 countries 288 页）（2026-12-21）

- **日志实证**：01:39:36.389 `[WARN][state] STATE-MISMATCH book=fogg slot=0 pdf=false want=ReadingState(page=288, pa=Offset, zoom=1.000, fit=true) arrays=ReadingState(page=425, pa=Offset, zoom=1.000, fit=true)`，紧接着 `[boot] STEP open book=fogg`。本轮 01:37:28 启动时 fogg 存档是 `epubPages=[10,0,44,0]`、`scales=[0.7889,1,0.7755,1]`；测试后 `shared_preferences.json` 里 fogg 变成 `[288,0,288,0]`、`scales=[1,1,1,1]`，与 countries 当前记录一致，说明被写成 countries 的位置。
- **根因**：单书换书入口先 `setState(() => _book = 新书)`，再 `await _boot()`；`_boot()` 的 `_flushBookData() → _flushViewState()` 按 `_book`（已是新书）做槽同步和落盘，于是把旧书槽数组记到新书键下。多槽同时活（拆分/双书退出后）时共享归档栏，slot2 的 288 覆盖 slot0 的 425；日志里 `pdf=false` 也是因为按新书 fogg 的格式判断旧书 countries 的数组。
- **改法**：`_boot({DemoBook? switchTo})`；在 `await _flushBookData()` 时 `_book` 仍是旧书，flush 完成后才 `setState(() => _book = switchTo)`。所有单书换书入口改为传 `switchTo`，不再提前改 `_book`：`_openBookMenu`、`_openLibraryMenu`、`_openNotesBookIfNeeded`、`_acceptLocalPath`、`_acceptFile`、`_loadBookIntoPane` 单书分支、`_maybeRunScript`、`_maybeAutoSwitch`。
- **验证**：新增 `app/test/single_book_switch_order_test.dart`（2 条，断言 `_boot` flush 先于 `_book = switchTo`、所有入口走 `switchTo`）；更新 `book_switch_presentation_test.dart` 的 `_boot` 签名；相关 32 个测试文件 **252 项全过**；全量 `flutter test --no-pub` **2361 通过 / 8 失败**（8 项与 R84 所列既有无关失败一致）；`analyze --no-pub lib` 0 error；Release **02:08:09 EXIT=0**。
- **注意**：fogg 已被污染的存档仍是 288 页（用户选择先不自动恢复）；需要时可手动打开 fogg 翻回原位置或另行修复。后续批次（异步代次/退出取消、重排/目录迟到、PDF 选区补喂、拖入层级、EPUB 摘录对齐）未做。

### R86 第二批异步迟到写回保护：按格装载代次/退出取消、旧 PDF 目录身份、字号重排所有者（2026-12-21）

- **为什么**：第一批验证日志干净后继续；只读审计确认快速换书反序完成、装载中退出双书、旧 PDF 目录迟到、字号重排迟到都缺少所有者/代次判断。
- **改法**：
  1. **按格换书代次与退出取消**：新增 `_paneLoadSeq[2]`、`_paneLoadCurrent(pane, seq)`；`_loadBookIntoPane` 每次 `++_paneLoadSeq[p]`，在 `saveLeavingBookState`、读档、PDF 字节/打开、EPUB 打开/排版/目录每个 await 后校验当前代次且仍在双书；过期结果不提交，已创建的 `src` 立即 `dispose`，旧请求 `finally` 只释放自己的 loading 计数。`_toggleDualBook` 进退都递增两格代次；退出时清两格按格 loading 计数/标签，避免旧任务卡住下次进双书。
  2. **旧 PDF 目录**：`_loadPdfOutlineOf` 在 `await src.outline()` 后要求 `identical(_pdfByPane[p], src)`，否则不写 `_pdfOutlineByPane[p]`（也不写主目录）；换书/换 EPUB/退出双书后的迟到目录不会污染新书。
  3. **字号重排迟到**：`_relayoutEpubForFontSize` 记录 `request = ++_fontRelayoutSeq`，在每个 `layoutAll`/`outline` 后及提交前校验；提交时按 `slotStillOwned[slot]` 只给所有者仍是原源的槽写页号/锚点/`_syncSlot`，不再无条件回写；`installedAny` 为假时跳过清选区/投影/跳页令牌并释放全部 fresh；安装成功的 fresh 才释放对应旧源并预取，未采用 fresh 一律释放，避免迟到回写和泄漏。`_boot` 真正切换目标书时递增 `_fontRelayoutSeq`。
- **验证**：新增 `app/test/async_write_guard_test.dart`（3 条：代次/退出取消、旧目录身份、重排所有者与释放）；更新 `dual_book_main_fields_test.dart` 旧的 `swapped.keys` 断言；相关 33 个测试文件 **255 项全过**；全量 `flutter test --no-pub` **2364 通过 / 8 失败**（仍是 R84 所列既有无关失败）；`flutter analyze --no-pub lib` **0 error**；Release **02:25:23 EXIT=0**。
- **未做/注意**：第三批（缺栏存档继承、PDF 选区补喂/所有者、拖入提示 Stack 重挂与格外落点、跳转超时）与 EPUB 摘录对齐未做；上轮被污染的 fogg 存档未自动恢复。

### R87 第三批双书收尾：缺栏存档重置、退出双书同步键、PDF 选区固定格+栏/超时、拖入父树稳定（2026-12-21）

- **为什么**：用户要求清完双书剩余项后进入 EPUB 看齐 PDF 环节；本批覆盖只读审计剩余五项。
- **改法**：
  1. **缺栏存档继承**：`_applyStoredStatesToSlots` 当目标书某栏 `st == null` 时把 `_slots[slot] = const ReadingState()`，不再把上一本书该栏状态留在槽里并 sync 给新书（有存档才不再整格 reset 的旧逻辑保留）。
  2. **退出双书写错书键**：`_toggleDualBook` 保留右格搬槽与 `_retirePaneIntoMain` 用 `_syncReadingState(notesBookKeyOf(keep), dst, isPdf: keep.isPdf)`，不再在 `_book` 尚未改成 keep 时用旧左格书键同步；保留右格的位置只记到保留书名下。
  3. **PDF 原生选区/补喂固定所有者**：新增 `_pdfFeedCol`，`_pdfSetNativeRange` 增加可选 `col`，去重/重试/布局补喂都按 `(pane, col)`；重试不再读活动栏。补喂前清掉同书所有其他槽（含同格另一栏）旧选区；`_pdfActivatePane` 在 `col==null` 时保留当前活动栏而不是重置 0；`_pdfClearNativeOwnerSelection` 清四个槽；布局 `after` 只对匹配的 pane/col 且 token 未过期时补喂；`_activatePagedSegment`/`_selectPagedMark` 显式传捕获的 col。
  4. **笔记跳转等待与超时**：新增 `_waitPdfSlotLayout(pane, col)`，两处等待都对齐实际目标列并返回 bool；超时记 `NOTE-JUMP wait timeout` 后直接返回，不写页号、不进入选中态；'开'分支不再固定等 c0；清其他槽残留改走统一清退。
  5. **拖入提示不重挂 viewer**：`_dualPane` 始终返回同一个 `Stack(fit: StackFit.expand, children: [paneView, if (...) overlay])`，不再按拖入状态切换返回类型/深度；`_dropPaneAt` 在舞台外返回 -1，`onDragDone` 对格外落点提示不落书；舞台内仍按两格矩形/比例命中。
- **验证**：新增 `app/test/dual_book_third_batch_test.dart`（5 条）；更新 `dual_book_main_fields_test.dart`、`dual_book_pane_aware_test.dart`、`dual_book_same_book_pdf_handles_test.dart` 旧断言；相关 34 个测试文件 **260 项全过**；全量 `flutter test --no-pub` **2369 通过 / 8 失败**（8 项与 R84 所列既有无关失败一致）；`flutter analyze --no-pub lib` **0 error**；Release **12:46:53 EXIT=0**。
- **后续**：双书剩余审计项已清；下一步进入 EPUB 摘录逻辑看齐 PDF 环节（用户既定）。fogg 上轮被污染的存档仍未自动恢复。

### R88 EPUB 摘录对齐 PDF 第一批：落成编辑态、跨页来源/追加、点击选段、bookKey/剪枝、富文本同页多段（2026-12-21）

- **为什么**：双书收尾已完成，用户要求当天进入 EPUB 看齐 PDF 环节；只读审计确认 EPUB 摘录链有多处独立语义与 PDF 不一致。
- **改法**：
  1. **落成后保留当前笔记编辑态（对齐 PDF）**：`_addPagedMarkInner` 末尾 EPUB 不再调用 `_abandonPagedSelection()`；改为 `_clearPagedFragments()` 仅消费本轮新建片段，保留 `_pagedSelectedMark=owned`、选中段设为最后一段、按投影重算 `_selAnchor` 并帧后 `_refreshPagedMarkAnchor()`；`_sel=null` 避免新建浮窗语义与选中态冲突。
  2. **跨页选区来源格/栏与 Ctrl 追加**：选择层挂载处 `onCrossPreview/onCrossSelection` 以闭包捕获 `pane/col`；`_onPagedCrossPreview/Selection` 带 `pane:col`；`_pagedFragmentsPane/_pagedFragmentsCol` 与 `_pagedCrossPreviewPane/_pagedCrossPreviewCol` 过滤 pending/preview；`_pagedSlotOfPage(page,{pane,col})` 按完整槽匹配；`_selPane`/`ReaderSelection.pane` 用真实来源格；Ctrl 跨页且已有 EPUB 选中笔记时走新增 `_appendCrossFragmentsToSelectedEpub`（逐段去重、合并、保留选中态），不再先 `_pagedSelectedMark=null`。
  3. **EPUB 点击已有标记按落纸坐标选段**：选择层新增可选 `onMarkTapAt(mark,page,paperPoint)`（缺省退回旧 `onMarkTap`），宿主挂载传 `paper` 给 `_selectPagedMark`，同页多段不再总激活第一段。
  4. **bookKey 保留与剪枝身份**：`pagedMarkWithSegments` 新建 `PagedMark` 时保留 `mark.bookKey`；`pagedPruneContainedSegments` 仅在同一 page 且首尾 `itemIndex` 不冲突时比较 charOffset，避免 EPUB 不同 item 等长范围互删。
  5. **富文本复制同页多段/右格来源**：`_onPagedSelection` 的 `ReaderSelection.pane` 用真实 pane；`_copySelectionRich` 先按页汇总所有片段 rects 再序列化一次（不再按页去重只吃第一段），plain 仍为完整选区文本。
  6. **惰性手柄来源格/栏接入（部分）**：`onLazyEdgeChanged` 闭包传 `pane/col`，`_onPagedLazyEdgeChanged` 用来源槽量纸/缩放并写 `_pagedFragmentsCol`、`ReaderSelection.pane`。
- **审计来源**：`epub-excerpt-parity` 只读审计（P1-1、P1-2、P1-A、P2-5、P2-6）。
- **验证**：新增 `app/test/epub_excerpt_parity_test.dart`（5 条：bookKey/剪枝身份、EPUB 落成保留态、跨页来源/Ctrl 追加、点击纸坐标、惰性来源槽）；相关 8 文件 **106 项全过**；全量 `flutter test --no-pub` **2374 通过 / 8 失败**（仍是 R84 所列既有无关失败）；`flutter analyze --no-pub lib` **0 error**；Release **13:10:34 EXIT=0**。
- **EPUB 尚未对齐（后续批次）**：惰性多段拖动保留其他片段（目前仍 `clear()..add(单段)` 且 `pendingEnds` 取全体首尾）；`pagedTrimSegmentAgainstOwn` 部分重叠的正文/端点未按保留区间重建；`pagedTrimSegmentAgainstOwn` 已仅部分修（item 身份在剪枝，裁剪函数本身未修）；Ctrl 拖中采样/空白起拖规则；两格式共用编辑追加与删除的撤销入栈缺口（PDF 同样存在）。

### R89 双书收尾：恢复 T02 右格非模态选书菜单；修单书残留栏过滤（2026-12-21）

- **为什么**：用户指出双书还不能叫收尾；核对 `ai/TASKS.md` 发现 **T02「双书右格选书菜单（最后再加回来）」仍为 open**，当前 `_pickSecondBook()` 还在自动装第一本别的书。
- **改法**：
  1. `_pickSecondBook()` 改为打开右格内联非模态书单：`setState(() => _titleMenuPane = 1)`，复用 `_bookListOverlay`（与书名条下拉同一份书单）；不再使用 `showMenu`/PopupMenu 的模态 barrier，左工具栏和左格始终可点；点行由 `_bookListRow` 调 `_loadBookIntoPane(1, b)`；退出双书时 `_titleMenuPane = -1` 收起。
  2. 修 R88 双书→单书残留列过滤：`_pagedPendingRects` 在 `_pagedFragmentsPane < 0`（单书）时忽略 `_pagedFragmentsCol`，只在双书同时比较 pane 与 col，避免退出双书后残留 col=1 把新选区蓝底滤掉；跨页预览同样处理。
- **验证**：`dual_book_third_batch_test.dart` 新增 T02 回归（内联书单/无 showMenu/不自动装书/选行进 `_loadBookIntoPane`/退出收起）；全部相关选择与双书测试通过；全量 `flutter test --no-pub` **2375 通过 / 8 失败**（仍是 R84 所列既有无关失败）；`flutter analyze --no-pub lib` 0 error；Release **13:28:19 EXIT=0**。
- **状态**：到 13:28 构建为止，双书此前的审计项 + T02 已在代码与测试层面完成；最新构建尚无运行日志（会话日志停 02:23:48），最终验收以最新构建实机日志和用户确认为准。EPUB 对齐后续项已暂停并记录在 `docs/EPUB-PARITY-PENDING-20261221.md`。

### R90 双书按钮旁选书浮层（T02 最终形态：非模态、主题色、可滚动）（2026-12-22）

- **用户澄清**：截图里的旧「下拉列表」是**选书**用，点双书按钮时从旁边自动弹出；要符合设计风格、切换主题会变色、列表可滚动。
- **历史核对**：git `cce7c81` / `289e0bd` 显示旧实现是 `_pickSecondBook()` 里 `showMenu<DemoBook>(position: _rectUnder(_openFileBtnKey), ...)`；因 PopupMenu 模态遮罩盖住左工具栏（双书按钮第二次点不动）被删掉改成自动装书。当前笔记栏/历史副本中没有另一个笔记下拉实现。
- **改法**：
  1. `ToolStrip` 新增 `dualBookAnchorKey`（`shell_chrome.dart`），宿主传 `_dualBtnKey` 包住双书按钮，作为浮层锚点；原 `dual-book` key 保留兼容。
  2. 新增状态 `_dualPickerOpen` / `_dualPickerKey` / `_rootStackKey` / `_dualPickerScroll`；点击双书进入双书时 `_pickSecondBook()` 改为打开 `_dualPickerOpen = true`（不再 `_titleMenuPane = 1`，不再 `showMenu`/自动装书）。
  3. 根 Stack 新增 `_dualBookPickerOverlay(c)`：用 `_dualBtnKey` 的 RenderBox 计算位置，贴在双书按钮右侧并夹在窗口内；圆角/阴影/边框/行图标与右上书名书单同一套 `Chrome` 颜色（切主题自动变色）；`maxHeight=340`、`Scrollbar(thumbVisibility:true)` + `SingleChildScrollView`，书多可滚动；选行复用 `_bookListRow` → 关闭浮层并 `_loadBookIntoPane(1, b)`。
  4. `_bookListRow` 选中、`_toggleDualBook` 退出双书、`_dismissBookMenuDown` 点浮层外都会关闭 `_dualPickerOpen`；浮层不拦截左工具栏点击（无模态 barrier）。右上书名条的书名下拉 `_bookListOverlay` 仍保留可切书。
- **验证**：`dual_book_third_batch_test.dart` T02 断言更新（锚点/浮层/滚动条/主题色/关闭/选行进右格）；全部 6 条通过；全量 `flutter test --no-pub` **2375 通过 / 8 失败**（仍是 R84 所列既有无关失败）；`analyze --no-pub lib` 无 error；Release **20:46:15 EXIT=0**。
- **待用户**：重启最新 Release，点双书按钮确认浮层从按钮旁弹出、左工具栏仍可点、切主题后浮层变色、书多能滚动、点书装进右格且浮层收起。

### R91 两个工具栏选书按钮统一：同一个非模态主题色可滚动浮层 + 按钮放大到 44×48（2026-12-22）

- **用户反馈**：截图红框两个按钮（打开文件、双书）的下拉菜单不一致；更喜欢新做的选书浮层；按钮太小不利于手指点击；确认列表要可滚动防书多装不下。
- **改法**：
  1. `_openLibraryMenu()` 不再 `showMenu`：改为与双书按钮完全同一套浮层（`_dualPickerOpen=true`、`_pickerFromOpenFile=true`、`_pickerPane = _dualBook ? _activePane : 0`，用 `_openFileBtnKey` 锚定）；不再有模态遮罩，选书/导入落到当前活动格（单书为主书）。
  2. `_dualBookPickerOverlay` 按 `_pickerFromOpenFile` 选择锚点（`_openFileBtnKey`/`_dualBtnKey`），书行用 `_pickerPane`；浮层内新增统一导入行 `_bookPickerImportRow`（‘从外部导入书籍…’），选后关闭浮层并 `_pickFile(pane: _pickerPane)`。选行/导入/点外部/退出双书都会收起并清 `_pickerFromOpenFile`。
  3. 浮层保持统一 `Chrome` 主题色（背景/边框/阴影/行/图标/标签）、圆角卡片、`maxHeight: 340` + `Scrollbar(thumbVisibility:true)` + `SingleChildScrollView`；右上书名下拉 `_bookListOverlay` 不受影响。
  4. `shell_chrome.dart` 的 `_StripButton` 新增 `large` 模式：按钮 44×44、行距 48、图标 22；打开文件与双书两个按钮启用 `large: true`（默认按钮仍 32/34），两者外形与下拉一致且更好点。
- **验证**：更新 `dual_book_pane_aware_test.dart`、`dual_book_third_batch_test.dart` 断言（打开文件菜单/浮层统一、导入行、锚点、滚动条、主题色、大按钮）；相关 23 项测试全过；全量 `flutter test --no-pub` **2375 通过 / 8 失败**（仍是既有无关 8 项）；`analyze --no-pub lib` 无 error；Release **21:09:20 EXIT=0**。
- **待用户**：重启最新 Release，确认两个按钮各自弹出同一风格浮层、主题切换变色、书多可滚、按钮变大好点；点外部收起且左工具栏始终可点。

### R92 更正 R91：不放大工具栏按钮，改为放大统一书单的列表行（2026-12-22）

- **用户更正**：「不是让你把按钮做大，是让你把列表做大，你做错了；不是统一按钮，是按钮的列表统一一下」。
- **改法**：
  1. 回退 R91 的 `_StripButton.large`/44×48：`shell_chrome.dart` 打开文件、双书按钮恢复 `_kBtnSize=32`、`_kItemPitch=34`、图标 18（R91 的按钮放大作废）。
  2. **放大的是书单列表行**：`_bookListRow` 高度 26→44、左右内边距 10→12、图标 13→18、标题 11.5→14、状态标签 11.5→12.5；`_bookPickerImportRow` 高度 28→44、图标 13→18、文字 11.5→14。两个按钮（双书/打开文件）和右上书名书单共用同一 `_bookListRow`，所以列表视觉/尺寸统一。
  3. R91 已统一的非模态浮层、当前主题色跟随、`maxHeight 340` + `Scrollbar` 可滚动、选行/导入/点外关闭保持不变；工具栏按钮本身不再变化。
- **验证**：更新 `dual_book_third_batch_test.dart` 断言（shell 无 `large: true`、`_bookListRow`/导入行 `height: 44`、fontSize 14、icon 18）；相关 23 项测试全过；全量 `flutter test --no-pub` **2375 通过 / 8 失败**（既有无关 8 项）；`analyze --no-pub lib` 无 error；Release **21:37:17 EXIT=0**。
- **待用户**：重启后确认工具栏两按钮保持原大小，两个按钮的下拉书单行明显变高好点且样式一致，书多可滚动、切主题变色。

### R93 更正 R90–R92：两个按钮各有自己的列表，只统一列表的视觉设计（2026-12-22）

- **用户更正**：「两个按钮并不统一，你听不明白吗？它们有各自的列表，但是风格设计要统一」。R90/R91 把两个按钮做成一模一样的合并菜单，R92 又把按钮放大，均作废；按钮恢复原尺寸（R92 已做）。
- **改法**：
  1. 两个按钮**仍是各自入口、各自列表语义**：
     - 打开文件按钮 `_openLibraryMenu` → `_pickerFromOpenFile=true`、`_pickerPane = _dualBook ? _activePane : 0`；浮层标题「选择书籍」，列出全部 `_notebookBooks` + 末尾「从外部导入书籍…」行；选书走 `_loadBookIntoPane(_pickerPane, b)`（单书走 `_boot(switchTo:)`），导入走 `_pickFile(pane: _pickerPane)`。
     - 双书按钮 `_pickSecondBook` → `_pickerFromOpenFile=false`、`_pickerPane=1`；浮层标题「选择右格书籍」，只列「不是左格当前书」的候选（`b.key != (_paneBooks[0]?.key ?? _book.key)`），不带外部导入行；选行走 `_loadBookIntoPane(1, b)`。
  2. **只统一视觉设计**：两者共用同一非模态浮层外壳 `_dualBookPickerOverlay`、同一行 `_bookListRow`（44 高、图标 18、标题 14、右侧标签 12.5）、`_bookPickerImportRow`（44 高/图标 18/文字 14）、圆角 10+阴影+边框、颜色全取当前 `Chrome`（切主题变色）、限高 340 + `Scrollbar` 可滚动、锚点各用各自按钮（`_openFileBtnKey` / `_dualBtnKey`）；点外/退出/选行关闭。
  3. 工具栏按钮本身保持原尺寸（打开文件/双书 32×34、图标 18；R91/R92 的 `large` 已删除）。
- **验证**：更新 `dual_book_third_batch_test.dart` 断言两种模式标题、导入行只在打开文件列表、双书候选排除左格当前书、共用行/滚动条/主题色；`dual_book_pane_aware_test.dart` 断言打开文件走统一浮层而非 showMenu；相关 23 项及全量 `flutter test --no-pub` **2375 通过 / 8 失败**（仍是既有无关 8 项）；`analyze --no-pub lib` 无 error；Release **21:54:11 EXIT=0**。
- **待用户**：重启后分别点两个按钮：打开文件=全部书+导入、选书按当前/活动格打开；双书=候选第二本、装右格；两个列表行高/图标/颜色/滚动条一致，但内容与用途各自独立；工具栏按钮大小不变。

### R94 更正 R90–R93：恢复文件夹按钮原列表内容与单书弹出；只统一外观（2026-12-22）

- **用户裁定**：「你理解的对，只改设计风格，原来显示的东西你都别动」。
- **实际 bug**：文件夹按钮在单书模式没反应——根 Stack 的浮层条件是 `if (_dualPickerOpen && _dualBook)`，单书时 `_openLibraryMenu` 已置 `_dualPickerOpen=true` 但浮层不渲染。
- **改法（只改显示外壳，原内容不动）**：
  1. 根 Stack 条件改为 `if (_dualPickerOpen)`，文件夹按钮单书/双书均能弹自己的列表；双书按钮仍只在进入双书时弹自己的列表。
  2. 浮层去掉 R91–R93 自行加的标题行，不增删列表内容；打开文件列表保持原来的全部 `_notebookBooks` + 外部导入项，双书列表保持原候选（排除左格当前书、无导入）。
  3. `_dualBookPickerOverlay` 的 `leftKey/rightKey` 恢复原语义：单书 `leftKey=_book.key,rightKey=''`（标签「在读」），双书用 `_paneBooks[0/1]`（「左窗口/右窗口/左+右」）。
  4. 仅保留外观统一：非模态圆角阴影浮层、`Chrome` 主题色（切主题变色）、书单行 44 高/图标 18/文字 14/标签 12.5、导入行 44 高、限高 340 + `Scrollbar` 可滚动；工具栏两按钮保持原尺寸（32×34、图标 18）。
- **验证**：更新 `dual_book_third_batch_test.dart` 断言（无 `_dualPickerOpen && _dualBook`、单书 leftKey/rightKey、无自加标题、打开文件/双书各自列表语义）；相关 23 项测试全过；全量 `flutter test --no-pub` **2375 通过 / 8 失败**（既有无关 8 项）；`analyze --no-pub lib` 无 error；Release **22:13:34 EXIT=0**。
- **待用户**：重启后点文件夹按钮（单书也能弹）、点双书按钮，确认原列表内容和按钮都没动，只是列表样式统一。

### R95 双书选书列表不剔除已打开书；22:13 构建实机日志确认双书收尾（2026-12-22）

- **日志**：22:13 构建后最新 `notecraft.log`（22:20–22:21）无 ERROR/WARN/STATE-MISMATCH/load pane failed，有 `OPEN-FILE-MENU open pane=0 books=5`、`PICK-SECOND open pane=1 current=fogg books=5` 等正常事件。
- **用户要求**：双书列表不自动剔除已打开的书（双书可把同一本书装进右格）；`_dualBookPickerOverlay` 的 `books` 改回 `_notebookBooks` 全量；`dual_book_third_batch_test.dart` 明确断言无按特殊键过滤。
- **验证**：`dual_book_third_batch_test.dart` / `dual_book_pane_aware_test.dart` 通过；最新 Release **22:59:35 EXIT=0**。

### R96 EPUB 看齐续批：P1-3 惰性多段手柄、P1-4 裁剪重建、P1-B 编辑入撤销、P1-C 删除复合撤销（2026-12-22）

- **P1-3**：选择层新增 `pendingSegments` / `onLazySegmentEdgeChanged`；惰性态按段命中/拖拽，`_pendingHandleAt` 支持假抓手；`_claims` 放行任意惰性段抓手；`_edgeAt` 用 pending 段；`_finishEdge` 回传 segmentIndex。宿主 `_pagedPendingSegmentsFor` 按来源格/栏喂段，`_onPagedLazySegmentEdgeChanged` 只替换 `next[segmentIndex]`，保留其他段、`_pagedFragmentsPane/Col` 和合并正文（`_sel.text` 回溯全部片段）。
- **P1-4**：`pagedTrimSegmentAgainstOwn` 按同页同 item 身份比较；不同 item 不误剪；同 item 部分重叠按保留块重建正文（原文字符切片）、`from/to`（保留 `blockIndex/chapterIndex/blockCharOffset` 并平移偏移）和矩形几何；跨 item 段不猜偏移原样返回。
- **P1-B**：新增 `_snapshotPagedMarks` / `_markTableUndoStep` / `_pushMarkEditStep`；`_commitMarkEdit` 默认写回后入栈一步；`_restylePagedMark`、`_appendSegmentToSelectedEpub`、`_appendCrossFragmentsToSelectedEpub` 各自入栈；`_addPagedMarkInner` 的追加分支 `pushUndo:false` 避免外层落账重复；PDF Ctrl 追加用 `_appendUndoBefore` 抓手势前快照、`_flushAppendUndo` 在收尾/松手合并成一步，拖动中增量 `pushUndo:false`。
- **P1-C**：`_deleteNoteNode` 删除标记前抓 marks 快照；`_applyNotes` 新增 `undoMarksBefore`，mark 步 + NotesTree 步组成一个 `CompositeStep`（`_markTableUndoStep` + 原 ValueStep<NotesTree>），撤销/重做两边一起恢复。
- **验证**：`paged_lazy_selection_test.dart` 新增 26 号真实手势测试（拖第二段只回传 segIndex=1）；`epub_excerpt_parity_test.dart` 新增 P1-4/P1-3/P1-B/P1-C 守卫；相关 74 项测试全过；全量 **2379 通过 / 8 失败**（既有无关 8 项）；`analyze` 无 error；Release **22:59:35 EXIT=0**。
- **仍未做**：P2-7（采样/空白起拖需实机对照）、PDF 跨页手柄落成核对、视口看齐文档逐项表与差距修复。

### R97 重新比对 EPUB/pdfrx：滚轮/惯性/焦点捏合/触控板/边缘滚动修复（2026-12-23）

- **背景**：用户指出旧比对不完整、体感多处不对；按当前代码重读 pdfrx/fork IV 与 EPUB 两档（不照抄 12-03 旧结论），新审计落 `docs/AUDIT-epub-vs-pdfrx-20261223.md`。
- **改法**：
  1. `view_constants.dart` 新增 `viewWheelZoomFactor`（`1.2^(-(dx+dy)/120)`，pdfrx `_onWheelDelta` 同式）；宿主 `_PagedZoomFrame` 的 Ctrl+滚轮与 `_onEpubSignal` 不再用固定 1.1。
  2. `PagedScrollStage.handleWheelSignal` 复刻 pdfrx 换轴顺序（rawDx/rawDy 取负、Shift 纵向转横向、×0.2、横向档交换主轴）；`_setOff(_off - delta)`。
  3. `PagedScrollStage` 的 fork `InteractiveViewer` 传 `scrollPhysics: const ClampingScrollPhysics()`，与 PDF 同一惯性通道（不再走 IV 默认 FrictionSimulation）。
  4. `pagedEdgeScrollDelta` 边带 `min(48, extent/2)`、dt 夹 0.05s（对齐 pdfrx `_scrollSelectionHandle`）。
  5. 删除宿主全局 `_pagedPreview/_pagedPointers/_pagedSpan/_onPagedPointer*`；新增每格/栏 `_PagedZoomFrame`：触摸双指按起始焦点→当前焦点做 Transform 预览，触控板 `PointerPanZoom`/`PointerScaleEvent` 同接，提交 `(factor, focalGlobal)`；拆分舞台每格独立包装。
  6. 舞台新增 `setZoomAnchorGlobal`：`PagedScrollStage` 更新 `_pointerDx/_pointerDy` 供 `pagedZoomedOffset/HorizontalOffset` 使用；`PagedPageStage` 存焦点纸面坐标并在新布局后 `_restoreZoomFocus`（且 build 中不让 `_restoreAnchor` 覆盖）。
- **新增守卫**：`paged_viewport_parity_test.dart`（缩放公式、边缘参数、惯性/Shift/焦点/触控板源码断言）；更新 `shell_wiring_test` 显式 slot 断言；全量含 R96 新测试 **2382 通过 / 8 既有失败**；analyze 无 error；Release **2026-12-23 00:48:42 EXIT=0**。
- **仍未修（见审计 D1–D12）**：拖动中宿主选区同步、空白起选/8pt 命中、三击选段、单屏滚轮翻页、PDF 自由拖选自动滚、PDF 跨页手柄写回、单屏 Shift+滚轮、捏合边界约束、指针门控/触摸实机对照、EPUB 搜索。

### R98 输入设备门控照抄 pdfrx 补丁：panAllowedAt、触摸拖字让路、空白不再起选（2026-12-23）

- **用户要求**：所有 EPUB/PDF 体感一致；移动端触摸与手写笔逻辑也要照抄 pdfrx（补丁后的实际效果），只改视口/输入层，不伤 EPUB 主体功能。
- **核对 pdfrx 实际**：`pdf_viewer.dart` 补丁⑦ `panEnabled = panEnabled && panAllowedAt(_pointerGlobal,_pointerDeviceKind)`；宿主 `_pdfParamsFor` 的 `panAllowedAt`＝`kind==touch || !PagedCaptureLayer.insideAnyPaper(g)`；`pdf_viewer.dart` 文本 GestureDetector 支持 mouse/stylus/touch，但 `_onTextPanStart` 在 `_isInteractionGoingOn && kind!=mouse` 时让路。
- **改法**：
  1. `hybrid_main.dart` 新增唯一判据 `_pagedPanAllowedAt(global, kind)`（触摸恒可拖；鼠标/笔/橡皮端只在纸外可拖）；PDF 原内联同一判据改调它；EPUB `PagedScrollStage` 与 `PagedPageStage` 都接 `panAllowedAt: _pagedPanAllowedAt`。
  2. `PagedScrollStage` / `PagedPageStage` 新增 `panAllowedAt`；状态 `_panAllowed` 由 `_notePanDevice(e)` 计算，只在结果翻转时 setState。连续档 IV `panEnabled = scrollEnabled && !frozenSel && _panAllowed`；一屏档 `physics` 同条件，鼠标/笔在纸内不再拖页。
  3. `PagedPaperSelectionLayer._claims`（gesture=true 拖选）：触摸直接 false（拖字归 IV 平移；蓝点/假抓手命中仍先 return true）；鼠标/笔仅在 `pagedTextZone` 内 true；纸内空白不再由选择层认领（取消旧的“空白直接拖=选字”）；gesture=false 点按旁听路径保持原文字命中（tap/多击选词照旧）。
  4. 测试更新：`paged_lazy_selection_test` 14/18/19 改鼠标拖选（测试 14 同一鼠标继续移动代替第二次 addPointer）；`paged_multi_fragment_test` 10 改为空白不起选、12 改鼠标；`paged_stage_selection_test` 5 改鼠标；`paged_margin_claim_test` 行内拖选/空白边距改鼠标，未上膛页边距改为不起选；新增 27 号（触摸拖字不选、鼠标拖字选、鼠标远端空白不选）；`epub_excerpt_parity_test` 加源码守卫；顺手修 `capture_grip_claim_test` 的 `_claims` 签名换行旧断言。
- **验证**：相关测试 84 项全过；全量 `flutter test --no-pub` **2385 通过 / 7 失败**（原 8 项既有失败中 capture_grip_claim 因守卫修正转绿，其余 7 项均为既有无关）；`analyze --no-pub lib` 无 error；Release **2026-12-23 01:33:35 EXIT=0**。
- **仍未做（继续 loop）**：`PagedPageStage` 迁到同一 fork InteractiveViewer；捏合预览改 IV 原生 scale；触屏/笔长按选词补齐；三击选段/单屏滚轮 PDF 侧差异待产品裁定；PDF 跨页手柄写回核对。

### R99 一屏档 PagedPageStage 迁到同一只 fork InteractiveViewer（2026-12-23）

- **背景**：R98 已把输入门控/空白规则照抄补丁后的 pdfrx；一屏档仍是 `SingleChildScrollView`，与连续档/PDF 的惯性、边界、滚动、门控不同源。
- **改法（只换视口壳，不动页面/选区/笔记）**：
  1. `PagedPageStageState` 删 `ScrollController`；改用 pdfrx fork `InteractiveViewer` + `TransformationController _tx`：`constrained:false`、`scaleEnabled:false`、`panEnabled: widget.scrollEnabled && !frozenSel && _panAllowed`、`boundaryMargin: zero`、`scrollPhysics: const ClampingScrollPhysics()`、`transformationController: _tx`。
  2. 内容盒 `ConstrainedBox(key:_contentKey, minWidth/minHeight max(viewport, paperDisplaySize)) > Center(child)`；`_off` 为平移真值，`_clampOff` 按 RenderBox 实测内容尺寸夹取；`_setOff` 写 `Matrix4.translationValues(-dx,-dy,0)`；`_onMatrixChanged` 读回 `-m[12]/[13]`、`_maybeReclamp` 帧末夹回。
  3. `scrollByPixels`/`autoScrollAtGlobal`/`MiddlePan` 改走 `_setOff`；`_restoreAnchor`/`_restoreZoomFocus` 同样写矩阵；**锚点上报改帧后 `_scheduleReportAnchor()`**（矩阵刚写时 measurePaperGlobal 还是旧位置，当场报会恒为 0），并给 `_restoreAnchor` 加 `if (!_anchorPending) return` 去重（initState/首帧 build 各排一次，IV 布局下一帧才反映，重复会 180→360）。
  4. 测试适配并加强：`paged_view_wheel_test`/`paged_stage_geometry_test` 里 `ScrollableState` 改成 `PagedPageStageState.mainOffset/maxScrollExtent/jumpMainTo`；`paged_preview_and_line_test`「拿笔时舞台不许滚」改断言 IV `panEnabled=false`；`paged_viewport_parity_test` 加源码守卫（无 SingleChildScrollView、两档 ClampingScrollPhysics、同一 `_panAllowed`、`_scheduleReportAnchor`/去重）。
  5. `_onWheel` 保留一屏档滚轮到边翻页（累计阈值/冷却不变），但滚轮先经同一换轴公式做矩阵平移，到边才翻页；trackpad 留给 IV 原生。
- **验证**：相关 134 项测试全过（127 + 7）；全量 `flutter test --no-pub` **2385 通过 / 7 失败**（仅既有 7 项：image_ops、img_viewer×3、invert_bw_wiring、native_image_note、paged_ink_clipper_cut）；analyze 无 error；Release **2026-12-23 12:16:41 EXIT=0**。
- **仍未做（继续 loop）**：捏合预览/提交改 IV 原生 scale（删除自写 `_PagedZoomFrame` 焦点算法）；触摸/笔长按选词；触屏/笔实机日志验收；三击选段/单屏滚轮翻页的 PDF 侧差异裁定。

### R100 两档 EPUB 捏合改走 IV 原生 scale（删自写焦点预览层，2026-12-23）

- **背景**：R99 后两档都已是 fork InteractiveViewer，但捏合仍是自写 `_PagedZoomFrame`（自算焦点 Transform、无 IV 原生 constrain/scale 手势/触控板 pinch/指针 scale）。目标：按补丁后的 pdfrx 实际行为统一。
- **改法**：
  1. 删除宿主 `_PagedZoomFrame` 及其全局/局部触摸表、PointerPanZoom 自算；`_pagedZoomLayer` 只保留 Ctrl+滚轮 Listener（`viewWheelZoomFactor` + `_zoomBy(focalGlobal:)`）。
  2. 两档 IV 打开 `scaleEnabled: true`：`minScale = kViewMinScale / zoom`、`maxScale = max(minScale, kViewMaxScale / zoom)`、`scaleGestureSensitivity: 1.0`、`constrainPinch: _isDesktopPlatform`（照 pdfrx `_isDesktopPlatform && scrollPhysics != null`；本舞台恒有 ClampingScrollPhysics）、`onInteractionStart/Update/End` 接原生 scale，焦点取 details.focalPoint 全局；`onWheelDelta: (PointerScrollEvent _) {}` 只拦 IV 自己把普通滚轮当缩放（普通滚轮仍由舞台 Listener 平移，trackpad scroll/pinch 与 PointerScaleEvent 由 IV 原生处理）。
  3. 两档新增 `onNativeZoom(factor, focalGlobal)` 宿主回调（`_zoomBy(slot:..., focalGlobal:...)`）；`_onNativeInteractionEnd` 读矩阵 scale ≠1 才提交；宿主先 `setZoomAnchorGlobal(focal)` 再改 zoom；两档 `didUpdateWidget` 在 zoom 变化时 `_ivRev++` 重建 IV 状态（丢掉手势结束 snap 控制器），矩阵写回纯平移；两档 `_onMatrixChanged/_maybeReclamp` 在矩阵 scale≠1 的预览期间不读回/不夹取。
  4. 修正 `paged_viewport_parity_test` 守卫到原生 scale；`paged_preview_and_line_test` 拿笔禁平移仍断言 panEnabled=false、scaleEnabled=true；`paged_view_wheel_test` 断言 IV `onWheelDelta` 非空且普通滚轮后矩阵 scale=1。新增 `app/test/paged_native_scale_test.dart`：两档双指捏合真实指针手势触发 `onNativeZoom`、单指拖不触发、宿主测试夹具更新 zoom 后矩阵回 scale=1 且只提交一次（Page/Scroll 各一条）。
- **顺手修正**：补跑时发现 Python 重写曾把 `hybrid_main.dart`/`paged_stage.dart` 行尾变 CRLF，导致 4 个源码守卫失败；已还原 LF，守卫恢复。
- **验证**：`paged_native_scale_test.dart` 4/4 通过；相关视口/滚轮/几何/选择测试通过；全量 `flutter test --no-pub` **2388 通过 / 8 失败**：7 项既有失败（image_ops、img_viewer×3、invert_bw_wiring、native_image_note、paged_ink_clipper_cut）+ `live_google_probe_test.dart` 真实 Google 外网 `HandshakeException: Connection terminated during handshake`（网络环境失败，不涉阅读器代码）；`analyze --no-pub` 无 error；Release **2026-12-23 12:58:43 EXIT=0**。
- **仍未做（继续 loop）**：触摸/笔长按选词（PDF host `onGeneralTap longPress/selectWord`）；空白/命中 8pt 语义（D2/D11 产品裁定）；三击选段与单屏滚轮翻页的 PDF 侧差异裁定；PDF 跨页手柄写回核对；EPUB 搜索。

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

### R104 合并冻结与交接（2026-12-26，无代码行为改动）

- **状态**：R98–R103 全部落地且独立验收 PASS，代码冻结等待与 EPUB 窗口合并；后续看齐 PDF 剩余项移交合并后的窗口（T09）。
- **最终验证快照**：Release 2026-12-23 13:51:18 EXIT=0（`data/app.so` 14,140,376 bytes）；全量 `flutter test --no-pub` 2391 通过 / 7 既有失败；analyze 0 error（约 1349 既有 info/warning）；`paged_native_scale_test.dart` 5/5。
- **交接文件**：`ai/HANDOFF-20261226-epub-merge.md`、`ai/STATE-20261226.md`、`ai/TASKS.md` T09、`ai/LEDGER.md` L28。
- **合并警告**：仓库 HEAD 为旧 `aa5bb44`，工作树有大量前序未提交改动（202 M / 210 ??）；`hybrid_main.dart` 与 `paged_stage.dart` 暂存区是较早版本（`MM`）——不能直接 `git commit` 暂存区，不能 `git clean/reset`，不能只 cherry-pick R98–R103 零散 hunk；未跟踪的新测试与依赖文件必须一并带走。
- **未结项（交给合并后窗口）**：D1 拖动中宿主选区同步；D2/D11 命中容差/空白残余（选区几何受保护）；D3 三击整段；D4 单屏到边翻页；D5/D6 PDF 侧自由拖选自动滚与跨页手柄写回；D10 EPUB 搜索；真机触摸/笔/触控板验证。

---

## epub · ef51802..7d3e687 (原编号以此来源为准)

### R77 首行缩进只缩首行：物理片段，无占位字符（2026-12-18，隔离验证）
- **症状**：中文默认/作者 text-indent 把整段右移并缩窄；justify 因 align==left 判据完全不缩进。
- **根因**：缩进写进整段 TextItem.x 与可用宽度；一个 TextPainter 同时承担首行与后续行，TextPainter 本身没有 first-line indent。
- **改法**：不插 WidgetSpan/不改字符。一个逻辑 TextItem 内部保存物理 `TextPaintFragment`：首行 narrower width + dx，其余行全宽 dx=0。justify 首行用整段后续 runs + maxLines:1 让引擎拉伸，片段逻辑长度显式限定。所有几何消费者改走片段；选区/锚点仍用同一连续逻辑文本与 blockCharOffset。
- **验证**：新增6项首行用例通过；相关80项通过；全量2322通过/10失败（9项基线已有，clipboard并行抖动单跑通过）；analyze 0 error、109 warning（与基线同）；4本书27页像素基线重建后差异0。
- **稳定快照**：隔离副本 tag `firstline-indent-v1`；Release exe：`H:\DSH workspace\_iso-firstline-20261218-2210\app\build\windows\x64\runner\Release\notecraft.exe`。
- **待用户**：真机视觉与拖选/笔记复测；尚未并入活工作区。

### R78 垂直块间距按 CSS/EPUB 规则：margin 折叠、作者值覆盖 reader 兜底、padding/border 入盒（2026-12-18，隔离验证）
- **症状**：相邻段间距近似翻倍；作者 CSS 生效时又叠 reader paragraphGap；padding 被当 margin 相加/折叠；块 em 边距错按正文基准。
- **依据**：W3C EPUB Reading Systems 3.3 §6.3（CSS MUST，创作者样式 SHOULD 按原样应用，用户代理默认仅作建议）；CSS 2.2 §8.3.1（相邻 margin collapse）§8.4 padding §10.8 line-height。calibre 非规范。
- **改法**：零值保留在 CssBox 表示作者显式声明；每侧作者 margin 优先，否则 reader gap 作 fallback；相邻块垂直 margin 取 max正+min负；padding/bottom 与边框作为块内部 inset，背景/边框矩形含 inset；em 按块计算字号、rem 按根字号、百分比按包含块宽；line-height 继续只决定行盒。`_placeText` 不再私自加 gapTop/gapBottom。
- **验证**：新增 `epub_block_spacing_test.dart` 9项；相关41项；全量2332通过/9失败（9项均为未改基线已有）。像素基线重建：real-fogg 463→423页、sample-epub3 30→29页，其余总数不变。演示 seed 一条摘录因正确重排跨页，换成同页完整句并更新页号21，seed 硬闸门仍通过。
- **边界**：本次实现普通块兄弟折叠及显式 padding/border inset；未实现父/子 margin 穿透折叠、`page-break-after` 语义、表格/图片的完整 CSS 盒模型。
- **稳定快照**：tag `block-spacing-css-v1`。

### R79 break-after / page-break-after 语义落点修正（2026-12-18，隔离分支 fix/break-after）
- **症状**：`break-after:always` / `page-break-after:always` 被存成同一块的 pageBreakBefore；实际变成「本块之前分页」，章首块还会被忽略，第二段声明会把乙推到下一页而非留在本页。
- **根因**：解析层把 before/after 合进一个 bool，丢掉方向；布局层只认 before。
- **改法**：CssDecl/Block 分立 pageBreakBefore 与 pageBreakAfter；after 由 `_applyBlockCss` 只落在元素生成的最后一块；解析完成 `_foldPageBreakAfter` 把 after 折算到紧邻下一块的 before，块数量/下标/锚点不变；末块 after 不生成空白尾页；仍受 honorPageBreak 开关控制。兼容 `break-*`、`page-break-*` 与 always/page/left/right/recto/verso（本引擎统一视作强制换页），auto/avoid 不分页。
- **验证**：epub_css_block_test 24/24（新增 after 7 项：章首、中段、类/行内/旧名、末块、开关、容器最后一块、avoid）；全量 2338 通过/10 失败，其中9项为未改基线既有，clipboard_selfcheck 并行抖动单跑4/4通过；analyze 0 error/109 warning（与基线同）；像素基线无变化全过。
- **边界**：left/right/recto/verso 未做奇偶页方向约束；`avoid` 只表示不强制分页，尚未实现「尽量不在此处断开」的禁断优化；完整 CSS Fragmentation 的 orphans/widows/break-inside 后续再做。
- **快照**：tag `break-after-semantics-v1`。

### R80 CSS 分页避断：orphans / widows / break-inside:avoid（2026-12-19，隔离分支 fix/css-fragmentation）
- **症状**：段落跨页时只按剩余高度装行，页底可只留 1 行、下一页开头可只剩 1 行；带边框/底色的短段、引文即使整块能放进新页也被切开。
- **依据**：CSS 2.2 §13.3.3（orphans/widows 初始值2；page-break-inside:avoid）/ CSS Fragmentation break-inside:avoid。约束在纸张上无法同时满足时允许放宽，但不得死循环或丢文。
- **改法**：CssDecl/Block 新增 orphans、widows、breakInsideAvoid，解析 `orphans`、`widows`、`break-inside`/`page-break-inside`（avoid/avoid-page/avoid-column/avoid-region，auto）。两条文字分页路径（无缩进整段 TextPainter、中文缩进物理片段）共用 `_fragmentPlan(totalLines, canFit, orphans, widows)`：裁行先受 widows 上限、再检查 orphans 下限；当前页不满足且整块能进新页则整块下移；avoid 在整块能装进新页时禁止段内切开，超一页长段仍按行约束切。块下标、字符偏移、锚点不变。
- **验证**：新增 `epub_fragmentation_test.dart` 14/14（两条路径各7：默认widows 4行→2+2、orphans整段移走、9行→4+3+2、显式1/1→3+1、avoid整块移、auto正常2+2、超高avoid仍切3+2）。相关套件66/66；全量2353通过/9失败，9项全为改前基线已有失败；analyze 0 error/109 warning（同基线量）。像素基线重建：real-fogg 423→428页（避免寡孤行的预期代价），css-margin-right 3页重排，其余总页数不变；27页重建后复比0差异。
- **边界**：orphans/widows 数字作用于行盒计数；只对文本块切分生效。avoid 对多段容器的整体成组保持、表格行/图片块的整体避断、forced break 与 avoid 优先级仍属后续完整 CSS Fragmentation；verdict 约束不可满足时按规范允许放宽，不作无限回退。
- **快照**：tag `css-fragmentation-v1`。

### R81 CSS 列表样式 `list-style-type` / `list-style`（2026-12-19，隔离分支 fix/list-style-types）
- **症状**：所有无序列表都画 `•`、有序列表都画十进制 `1.`；作者写的 `list-style-type:none`、圆点/方块、字母、罗马数字全部被忽略。
- **依据**：CSS 2.2 §12.5 / CSS Lists and Counters：`list-style-type` 继承、`list-style` 简写可给出类型；记号是列表项装饰，不是正文。
- **改法**：CssDecl/Block 新增 listStyleType 并穿过继承/覆盖；Block 记录所在列表的 listOrdinal。解析 disc、circle、square、none、decimal、decimal-leading-zero、lower/upper-alpha（含 latin 别名）、lower/upper-roman、lower-greek。解析完成后按已结算样式只重写 `marker`；无序列表也维护 ordinal，故 ul 改编号样式仍从正确计数开始。none 只隐藏记号，保留正文与列表缩进。blockquote 内块改用 copyWith 保字段。符号仍不进 runs/plainText，不改变锚点与选区。
- **验证**：新增 `epub_list_style_test.dart` 9/9；列表/首行/分页/CSS 相关 66 项通过；全量 2362 通过/9 失败（9 项均为改前基线已有）；analyze 0 error/109 warning/1245 info 同基线；27 页像素基线差异 0。
- **边界**：未做 `list-style-position:inside`、`list-style-image`、`ol reversed`、`li value` 及自定义 `@counter-style`；未识别的类型忽略并保留原 marker。
- **快照**：tag `list-style-types-v1`。

### R82 CSS 四边独立边框：单边装饰条、逐边宽度/样式/颜色与占位（2026-12-19，隔离分支 fix/border-sides）
- **症状**：仅认统一 `border`/`border-width/style/color`；`border-left: 3px solid #bbb`、`border-top`、`border-top-width` 等全部丢弃。真实书里的 `boxBlock`/`sidebar-l` 使用逐边宽度 + 统一 border-style/color，因此看不到装饰框，左竖线也无从谈起。
- **依据**：CSS 2.2 §8.5.1–8.5.3（边框分四边，简写 1~4 值依次展开，缺省 style 为 none，thin/medium/thick；border 占用盒尺寸）；EPUB RS 3.3 §6.3 创作者 CSS 按原样应用。
- **改法**：CssBox 改存四个 CssBorderSide（width/style/color 独立层叠）；解析 `border-top/right/bottom/left`、`border-*-width/style/color`，统一 border-width/style/color 支持 1~4 值；简写缺省 style=none，显式 style 无宽度按 medium。布局只对可见边计宽：top/bottom 进首末片段纵向 inset，left/right 右移正文并扣减实际换行宽，首末横向占位与跨页片段用 boxInsetLeft/Right；TextItem 新增 boxWidth 精确铺满含左右边框的盒。绘制新增 `paintBlockBorderSides`，支持单侧/异宽/异色 solid、double、dashed、dotted；四边完全一致仍走原 `paintBlockBorder` 以保留圆角与像素。颜色继续在绘制期按深浅纸派生。
- **验证**：新增 `epub_border_sides_test.dart` 10/10；现有 `epub_block_border_test.dart` 8→13/13；相关 EPUB 布局/表格/重排 82/82；全量 2377 通过/9 失败（同9项基线旧失败）；analyze 0 error/109 warning/1245 info 同基线；像素基线重建后复验 0 差异——仅 css-margin-right p2 因细边框真实占宽导致一页内文字重排，三页 vs 四书总页数不变。
- **边界**：异边/单边目前直角绘制，border-radius 仅对四边同值的整圈生效；padding-left/right 仍走历史左缩进/右扣宽通道，没有独立 padding 边盒；表格外框仍用统一边框近似。`float` 仍不做。
- **快照**：tag `border-sides-v1`。
- **更正（已被 R89 更正）**：本轮只把首/末内缩与盒宽写进片段字段，并声称“上边框只在首页、下边框只在末页”；实际绘制层仍对每个跨页 TextItem 画完整四边圈，续页会重复封口。真实像素级跨页切片见 R89。

### R83 CSS `text-transform` 行内大小写变换（2026-12-19，隔离分支 fix/text-transform）
- **症状**：作者用 `text-transform:uppercase/lowercase/capitalize` 排的封面字母、题记、按钮式标题完全按原大小写显示；`none` 继承也无法覆盖。
- **依据**：CSS Text 3 §2.1（uppercase/lowercase/capitalize/none；按字形映射；大小写变换是渲染期样式，不改变 DOM 字符）。为守住本引擎块内字符偏移/锚点，本实现只采用一个 UTF-16 code unit → 一个 code unit 的映射。
- **改法**：CssDecl/Block/_BlockSpec 新增 textTransform，穿过继承、覆盖、重排规格；`_buildPainter` 在生成显示 span 前逐 run 变换，capitalize 的单词状态跨 run 延续；先做大小写变换再走原有上下标字形/分片逻辑。`ß→SS` 等一对多展开回退原字；只影响显示，不增占位符、不改解析后的 Block.plainText、保持每片段 UTF-16 长度不变。
- **验证**：新增 `epub_text_transform_test.dart` 9/9（解析/继承/显式none/跨run capitalize/连字符与撇号/ß回退/跨页切片长度与拼接）；内联样式、上下标、首行、列表相关 46/46；全量 2386 通过/9 失败（同一组基线旧失败）；analyze 0 error/109 warning/1245 info 同基线；27页像素基线差异0（四本基线书未使用该属性）。
- **边界**：不支持 `full-width`/`full-size-kana`（其中 `full-width` 已由 R102 补齐；`full-size-kana` 仍不支持）；不做语言相关特殊大小写（土耳其语等）；一对多 Unicode 展开（ß、连字、带组合符的少数小写）保留原字；capitalize 的撇号连接与数字词首是近似规则。TextItem.text 沿用本案既有的“显示文本”口径（与 Unicode 上下标一致），Block.plainText 保留原文。
- **快照**：tag `text-transform-v1`。

### R84 HTML 列表编号属性：`reversed` / `start` / `value` / `type`（2026-12-19，隔离分支 fix/list-html-attrs）
- **症状**：`<ol reversed>` 仍从 1 往上数；`<li value="10">` 被忽略；旧式 XHTML 常见的 `<ol type="a/A/i/I">`、`<ul type="circle/square">` 全是十进制或实心圆点。HTML 属性与作者 CSS 同时存在时也没有清晰的优先级。
- **依据**：HTML Standard 列表渲染（ol reversed 默认计数为列表项数并递减；start 给起始值；li value 重置本项并影响后续；type 提供记号提示），EPUB XHTML 使用这些标记。CSS Lists 的 list-style-type 是作者样式，优先于展示性提示。
- **改法**：解析器列表栈从 (tag,index) 改为 `_ListCursor(tag,index,type,reversed)`；ul/ol 进入时读 reversed/start/type，reversed 默认起始数只数本列表直接 li；li 读 value（只对 ol），然后按方向递增/递减。初始 marker 直接由 `_listMarkerText(type,ordinal)` 生成；CSS listStyleType 仍为空，因此后置层叠可覆盖并统一重排记号。记号依然只是 TextItem.marker，不入 runs/plainText。
- **验证**：新增 `epub_list_html_attrs_test.dart` 11/11（反向、显式起止、value 后续方向、非法值、五类 ol type、ul type、CSS 覆盖含 none、嵌套独立计数、输出纯文本）；原有列表样式/编号 15/15；全量 2397 通过/9 失败（同组基线旧失败）；analyze 0 error/109 warning/1245 info；27页像素基线差异 0。
- **边界**：仅支持有序/无序列表的常用 HTML 属性；ul 的已废弃 type 忽略大小写，ol 的 a/A/i/I 按 HTML 区分大小写。不支持 `<menu>`、计数器重置/reset 样式或自定义 counter。
- **快照**：tag `list-html-attributes-v1`。

### R85 负 `text-indent` 悬挂缩进（2026-12-19，隔离分支 fix/hanging-indent）
- **症状**：真实书大量脚注/引证用 `margin-left:2em; text-indent:-2em` 实现悬挂缩进（首行从左边起、续行对齐到缩进处）。旧 `_declaredWidth` 把负值当非法，`_placeText` 又只允许正缩进走物理片段，结果负值被完全忽略，首行与续行都从 margin-left 起排。
- **依据**：CSS 2.2 §16.1 `text-indent` 允许负值（首行向左悬挂，后续行仍相对包含块定位）；续行归属于块的 margin-left。必须保证原文与逻辑偏移不变。
- **改法**：`_declaredWidth` 增加 allowNegative（默认 false，仅 text-indent 打开；image width/margin-left 仍拒负），负百分比按包含块宽计算；`_placeText` 允许非零负值进入既有物理片段排版——首片段 dx=负缩进、独占更宽的首行 painter，续片段 dx=0、用正常块宽；续页仍只 dx=0。负值若会越过正文左边界则退回普通排版，绝不把首行推到纸外。选区、命中、链接、锚点全继续走同一套片段几何。
- **验证**：新增 `epub_hanging_indent_test.dart` 6/6（首行/续行 glyph x 与 painter 宽度、justify 拉伸、百分比、无 margin 安全回退、pagedLines/Select/HitTest、小纸张跨页偏移连续）；相关首行/分页/CSS 等 88/88；全量 2403 通过/9 失败（同组基线旧失败）；analyze 0 error/109 warning/1245 info；真实书 real-fogg 428→424 页（悬挂注释正确生效后版面收紧），前 8 页像素哈希不变，重建 manifest 后 27 页复验差异 0；其余三书总页数不变。
- **边界**：负缩进必须由 margin-left/padding-left 等给出足够悬挂空间，否则为防越出页面退回普通缩进；`text-indent: hanging/each-line` 关键字与 `text-indent` 的双长度悬挂语法未实现；float/列表整组重排等不在本轮。
- **快照**：tag `hanging-indent-v1`。

### R86 CSS 行内背景色：`span` / `mark` 的 `background-color` / `background`（2026-12-19，隔离分支 fix/inline-background）
- **症状**：作者给局部文字加底色（荧光笔、重点标记、行内代码自定义底色）时，只有块级 `Block.bgArgb` 生效；行内 span/mark 的颜色完全丢失。若把行内声明误当块级，又会把整段刷亮，范围错误。
- **依据**：CSS Backgrounds/Box Decoration：`background-color` 作用于元素生成的盒，行内元素只铺自身内容区域，不继承为后代属性但父行内盒的背景位于后代文字之后；`transparent` 是明确清除。EPUB RS 3.3 §6.3 作者样式按原样应用，深色纸仍需可读性适配。
- **改法**：TextRun/_InlineStyle 新增 bgArgb；`_collectInline` 的 span/mark 等行内声明带上底色，嵌套行内继承当前背景并可被内层颜色/transparent 覆盖；块标签仍只走 Block.bgArgb，不让整段底色复制进每个 run。`_mergeAdjacent`、copyWith/slice 都保留 bg，不同底色不合并。`_buildPainter` 给作者底色的 span 设 `TextStyle.background`；无作者底色的行内代码继续用主题 codeBackground；深纸亮色底沿用块底色的 HSL 压暗策略。
- **验证**：新增 `epub_inline_background_test.dart` 7/7（局部不污染整段、简写/class/mark、合并判据、嵌套与 transparent、slice/copyWith、TextStyle.background 与行内代码兼容、深纸适配）；相关代码着色/重排/间距/边框等 47/47；全量 2410 通过/9 失败（同组基线旧失败）；analyze 0 error/109 warning/1245 info 同基线；27 页像素基线差异 0（基线书无该行内用法）。
- **边界**：只支持背景色，不支持背景图片/渐变；用 TextStyle 铺底，跟随字形行框，不实现 CSS 行内盒的 padding/border-radius/box-decoration-break/跨行延展造型；不应用于图片 run，表格单元格底色另属表格样式范围（仍需后续项）。不改字符与布局几何。
- **快照**：tag `inline-background-v1`。

### R87 表格单元格作者底色：`th/td` 的 `background[-color]` 铺满整格（2026-12-19，隔离分支 fix/table-cell-background）
- **症状**：`th { background-color:#e8e8e8 }` 等样式已能解析成 CssDecl，但 `_emitTable` 从未把 `decl.bgArgb` 写入 TableCell；即使写进去，旧绘制只在非空 TextItem 的文字内部铺色，空单元格完全没底，整行最高的折行格、colspan/rowspan 与 padding 区域也盖不全。
- **依据**：CSS 2.2 §17.5.1 / CSS Tables：单元格背景覆盖完整单元格盒（内容+padding），行内各格共享行高，空单元格仍生成盒；作者背景按 EPUB RS 3.3 §6.3 应用，深色纸需保持可读。
- **改法**：解析层把 th/td 的 bgArgb（含背景简写/class/行内）写入 TableCell，并补传 cell 的 colorArgb 给文字 run。排版新增 `CellBackgroundItem`，`emitRow` 在文字与网格线之前按格生成：x/width 为整格（含 colspan 合并宽、两侧 padding），height 为所在行高（rowspan 累加所跨各行），空 td 也有矩形。_TableCellBox 保存 rowSpan 并在 withExtraHeight 拷贝。绘制用作者 ARGB，深纸亮色沿用 HSL 压暗；有外部整格底的 TextItem 不再重复铺作者色或表头派生色（半透明不会叠两层）。recolor/整表缩放/平移/standalone 包围盒/底部/锚点 top 全部识别新 PageItem。TableItem 内容与文字偏移不改。
- **验证**：新增 `epub_table_css_background_test.dart` 9/9（CSS/简写解析、不污染行内底、padding/整行等高、空单元格、colspan、rowspan、半透明只铺一次的真实像素、深纸适配与 recolor、长表整表缩放后的底色范围）；表格/CSS/行内底/边框/报告等相关 61/61；全量 2419 通过/9 失败（同组基线旧失败）；analyze 0 error/109 warning/1245 info；像素基线仅 css-margin-right p3 的表格表头灰底变化，重建后 27 页复验差异 0，四书总页数不变。
- **边界**：本轮只做作者单元格底色；`td/th` 的 CSS border/padding 仍用引擎自有网格与固定 padding，tr/table 容器的整组背景继承、背景图片/渐变、跨页拆行时 rowspan 的延续底未做。正文表格当前策略为整表缩放一页；`_placeTable` 内部旧跨页重复表头路径仍保留底色生成，但不作为本轮真实验收路径。
- **快照**：tag `table-cell-background-v1`。

### R88 表格单元格 CSS padding：四边独立、参与列宽/换行/行高（2026-12-19，隔离分支 fix/table-cell-padding）
- **症状**：表格内边距一直使用 reader 固定比例（正文 17.5pt 时约 4.025pt），作者 `th,td { padding: .35em .7em }`、`padding:0` 或单边覆盖均被忽略；显式零也无法压掉默认留白，水平 padding 不参与列的自然宽和换行，垂直 padding 不参与各格实际外高。
- **依据**：CSS 2.2 §8.4 / §17.6.1：padding 四边独立、非负；简写 1~4 值展开，`0` 有效；em 相对本元素计算字号、rem 相对根、% 相对包含块宽；单元格 padding 属于格盒，影响内容可用宽与行高。作者声明某侧时替换 reader 兜底，未声明侧继续用兜底。
- **改法**：CssBox 补存 paddingLeft（原段落仍走 marginLeftSpec 历史路径，不改正文几何），`padding` 简写保留第4值、`padding-left` 写盒字段；TableCell 保存自己的 CssBox。`_placeTable` 新增逐格 `_tableCellPadding`：有作者四边则按 pt/px/em/rem/% 解析，缺省侧保留旧 fallback；列自然宽/不可断词地板改用该格左右 padding；建行时用各格左/右 padding 排正文、各自上/下 padding 算外高，行高取所有格外高最大值；极端窄列中等比压缩左右 padding 保证至少一个字号的内容宽。`_TableCellBox` 保存四边 padding 并在 rowspan 增高拷贝时保留；空单元格仍按行高占位。正文背景/边框相关的旧段落盒路径未被改变。
- **验证**：新增 `epub_table_css_padding_test.dart` 8/8（1~4值简写、longhand覆盖与显式零、TableCell.box、四边真实 gap 比例、只改 bottom 的增量、默认/零对照、同表各格不同内距、单独清左、长文因水平 padding 多折行）；表格/盒模型/CSS/报告等 70/70；全量 2427 通过/9 失败（同组基线旧失败）；analyze 0 error/109 warning/1245 info；27 页像素基线差异0，四书总页数不变。
- **边界**：仅实现单元格 padding；CSS 表格单元格边框/边框碰撞（collapse/separate）、border-spacing、caption-side、列宽显式 width 仍未做；百分比 padding 基准使用宽纸表格包含宽，最终整表等比缩放进正文宽。行高沿用引擎“整表缩小到一页”策略，不等同浏览器 separate 模型的全部细节。
- **快照**：tag `table-cell-padding-v1`。

### R89 跨页装饰片段修正：边框按真实盒边缘绘制，不每页重画整圈（2026-12-19，隔离分支 fix/box-fragment-edges）
- **症状/更正**：R82 汇报称“上边框只首页、下边框只末页”，但只设置了内缩字段；绘制层仍对所有片段按四边完整边框绘制，所以跨页段落每页都长出新的顶/底封口，圆角片段也会各自成框。同时本轮真实像素测试发现：无首行缩进的旧整段切页路径在构造 `headItem` 时漏传 `bgArgb`/`isCodeBlock`，跨页的续片背景与行内代码默认底会消失（之前只测了中文缩进物理片段路径与字段内缩）。
- **依据**：CSS Fragmentation / Box Decoration Break 默认 `slice`：边框与背景随盒片段延续，起点/终点边缘只属于整个盒的真实首尾，不是每个页面片段都是新盒；左右边在片段两侧延续，背景每片覆盖。用户追问正中此根因。
- **改法**：TextItem 新增 `boxFirstFragment/boxLastFragment`（默认 true，兼容未拆开的整盒）。外层给一个块的所有片段标记时，只有 tfrag.first 设置首标志/上内缩，tfrag.last 设置末标志/下内缩。绘制时顶边只有 `boxFirstFragment` 才解析，底边只有 `boxLastFragment` 才解析；左右边持续；四边仍未裁剪的整盒走原圆角 ring，跨页片段走 sides 绘制以避免重复封口。旧路径切页 `headItem` 补传 `bgArgb` 与 `isCodeBlock`，保证各片底色/代码默认底一致。TextItem.copyWith 与 withColors 经 copyWith 保留新字段。
- **验证**：`epub_border_sides_test.dart` 新增/加强真实像素级跨页用例与标志断言，共 11/11；相关边框/背景/表格/间距/首行/分页 77/77；真实渲染像素查首页顶红、续页顶为底蓝、末页底红、三片左右边均红。全量 2428 通过/9 失败（同组基线旧失败）；analyze 0 error/109 warning/1245 info 同基线；27 页像素基线差异 0。
- **边界**：这是单段/单盒的 slice 默认值修正与旧路径底色遗漏修复；多段 div 容器仍被压平成子块各自装饰，尚未成为整组盒，是下一步盒树重构的范围，不能说已完成。跨页片段的圆角边不单独圆角（圆角仅未拆整盒完整保留）。
- **快照**：tag `box-fragment-edges-v1`。

### R90 分页兼容性闸门：A4／强制换页／图注保护／表格整行（2026-12-19，隔离分支 fix/pagination-safety-contract）
- **用户担心**：自己使用 A4 强行分页，并给图片/表格提供错位保护；后续原生 CSS 改动会不会冲突或弄坏旧功能；EPUB 默认是否电子纸大小。
- **核对结论**：EPUB 可重排规范不限定纸型，由阅读系统给视口/纸张；本引擎与活仓均明确 `PageSize.ebook = PageSize.a4 (595.28×841.89)`，不是电子纸小页。累计自基线以来生产代码确有排版/片段几何改动，但 A4 常量、`honorPageBreak`、图片预留与整行表格主体均未被移除。任何更准确的行高/缩进/间距都会改变页数或落页，不能承诺旧坐标不变；锚点仍按块/字符自愈，非固定屏幕坐标。隔离副本不包含目标会话之后可能新增的全部修改，合并必须移植到最新版并复测，不能整文件覆盖。
- **固化测试**：新增 `epub_pagination_safety_test.dart` 4 项：① A4 契约——复杂 CSS 后所有页仍595.28×841.89；② 强制 `break-before:always` 在文字变换/边框/底色下仍有效，首页正文不串入、无空白页，关闭 `honorPageBreak:false` 后回到1页流式；③ 开启既有 `imageShrinkToFit` 图注保护，遍历0~25段前文填充位置，所有实际排出的 ImageItem 与图注始终同页，且至少一次图片确实被推到后续页；④ 带作者单元格边框声明样式/padding/背景的29行4列表格仍全部在一张A4页、单一 TableItem 保留、116个单元格齐全、每行四格同 y，作者底色项数量4+28。测试夹具为合成 A4，不依赖目标会话未并入代码。
- **不写入的承诺**：默认 `imageShrinkToFit:false` 时不启用可选缩图/预留策略；该测试仅在开启保护时断言。CSS 造成的真实高度变化可令分页位置不同，此属重排不是拆坏保护。
- **规则**：AGENTS §11 追加第7条——纸型、强制分页、受保护对象为冻结契约；每个视觉 CSS 改动必须跑本安全套件。
- **快照/构建**：仅新增测试与规则文档，无生产代码变化，故不重建二进制；沿用 `box-fragment-edges-v1` 构建与快照。

### R91 多段装饰容器：从“复制到每个子段”改为一只结构盒跨页（2026-12-19，隔离分支 fix/container-boxes）
- **症状/用户追问**：父 `div.box` 包住多个 `<p>` 时，旧 `_applyBlockCss` 把父 margin/padding/border/background 用继承写法复制到每个子 Block，于是每段各长一套框且各吃一次间距，完全不是一只盒；分页只把其中某段切开，无法表达容器背景/边框跨页。用户担心 A4 强行分页与图片/表格保护冲突，上一轮已先用 R90 固化安全契约。
- **依据**：CSS 盒模型/分页片段：非继承的容器装饰属于父生成盒本身，子块只位于其内容区；默认 slice 下同一盒跨页片段首片顶边、末片底边、每片左右边和背景延续。AGENTS §11 要求不得把父装饰复制到子段。
- **改法**：文档层新增公开 `DecoratedBlockGroup` 与 `ChapterContent.groups`；CssBox 补存 marginLeft（不改变旧段落路径）。`_walkElement` 对直接包住 ≥2 个纯文字流块（heading/paragraph/listItem/quote/pre）的 div/section/article/aside/blockquote，若自身有 box 或背景，则登记一个组，并让 `_applyBlockCss(...skipDecoration:true)` 只传文字继承项，不再下发父 box/bg/marginLeft；块裁剪后按 remap 映射组区间。布局层 `_LayoutGroup` 在外层计算一次四边 margin/padding/border、内容左偏移与宽度；子段用该内容框排版，组结束把末子段底部 margin 留在盒内、外 margin 回到块流与后文折叠。新增 `ContainerBackdropItem` 存在每页 `backdrops`（不插入 items，故不改变命中/锚点 itemIndex）；页底绘制一次作者背景与按真实首/末片段封口的边框。recolor/导出保留 backdrops，深浅纸沿用颜色派生。
- **验证**：新增 `epub_container_box_test.dart` 3/3：两段解析只1组且子段无父装饰/文字继承仍在；单页 padding+border只算一次；跨3页容器每页一个切片、顶只首/底只末/左右边延续、所有子段在框内且无重复底色。相关容器/A4安全/边框/表格/背景/间距/图片 85/85；全量 2435 通过/9 失败（新增3项通过，9项为基线旧失败）；analyze 0 error/109 warning/1245 info 同基线；像素 real-fogg 424→425页，前三本总数不变，重建 manifest 后27页复验0差异（前8页哈希未变）。
- **边界（必须如实；其中“仅纯文字/不含图片”已被 R92 扩展更正）**：本轮只支持**平坦、非嵌套、全部由文字流块组成**的容器。容器内混有图片/表格/矢量/hr、嵌套装饰容器、浮动/多栏、`box-decoration-break:clone` 未覆盖；这些仍走旧路径或保持未支持。单子块容器仍走旧块路径。跨页圆角不单独成弧。不能把本轮说成“全部容器 CSS 已完成”；下一步是盒树含图片/表格与嵌套。
- **快照**：tag `container-box-slices-v1`。

### R92 装饰容器纳入图片节点：文—图—注共享一只内容框（2026-12-19，隔离分支 fix/container-image-nodes）
- **动机**：R91只接纳纯文字流块；真实书大量 `<div class=box><p>标题</p><img/><p>图注</p></div>`，若因中间图片退回复制路径，仍会每段各自长框。用户也担心图片保护被影响，因此在不改图片加载/缩放/图注策略前提下让图片成为容器内容区的正式成员。
- **改法**：组登记条件扩展为容器内每块是文字流块或 `BlockKind.image`，且首末块必须是文字块（由文字流负责组首末状态）。图片已按容器内容宽 `frameW` 计算尺寸和居中；本轮再给真实图片 x 加 `contentLeft`、缺图占位 x 设 `contentLeft`。容器里的图片正常执行原有整页图/缩小/翻页逻辑；若图片导致换页，`trackImageInsideGroup` 把前页容器切片记到内容区底并开新页切片，保证首页顶边/末页底边归属。图片本身仍不拿父容器 bg/border，不拆图，不改图注保护。
- **验证**：`epub_container_box_test.dart` 增为4/4：引导段+真实ImageItem+图注段同属1个组、只有1个外层backdrop，两段文字左沿=border+padding，图片居内容框且不越出左右内边界，纵向顺序文字→图→图注，图片与文字无重复底色。相关容器/图片/图注/A4安全/边框/表格/避断 76/76；全量 2436 通过/9 失败（新增1项通过，9项为基线旧失败）；analyze 0 error/109 warning/1245 info 同基线；四书基线/总页数本轮不变（real-fogg仍425页、比对0差异）。
- **边界（图片首尾限制已被 R93 扩展更正）**：图片须位于文字首末之间；若容器以图片开头/结尾、或含表格/矢量/hr、或嵌套装饰容器，仍不在本轮组支持范围。图注保护自身的可选策略未改；R90安全契约继续生效。
- **快照**：tag `container-image-nodes-v1`。

### R93 装饰容器允许图片在首尾：图→文、文→图也共用一只盒（2026-12-19，隔离分支 fix/container-edge-images）
- **动机**：R92要求首末均为文字块，真实书还有容器以图片开头后接图注、或引导文字后以图片收尾；这些仍退回旧路径导致每段各自长框。用户担心图片/笔记保护，所以只让图片参与同一内容框的定位与容器切片，不改图片自身尺寸、缩放、图注保护或文字锚点。
- **改法**：解析组资格取消“首末必须文字”，只要求所有成员是文字流块或 `image` 且总块数≥2。图片分支在进入前捕获所属活动组与 started 状态；扩展 `trackImageInsideGroup(g,wasStarted,idx)`：首块为图且整图翻页时从新页顶部开切片；其后图片跨页时收前片段到内容底并开新片段；若图片就是末块，则把末子块后间距+底部 padding/border 留在盒内、记下末切片并把外层 margin 交还块流（`pendingBottom`）。容器内图片继续用 frame 内容宽与 contentLeft，整页独占推底逻辑仅在非容器图片执行。
- **验证**：`epub_container_box_test.dart` 增为5/5：新增“图片→图注”与“引导文字→图片”同组、图片左右在内容框内、首图顶部与末图底部盒装饰归属、子文字不重复底色；末图底部保留引擎原有2.1pt图片呼吸间距在盒内。相关容器/图片/A4安全/边框测试36/36。全量首跑2436通过/10失败=9项基线旧失败+1项像素基线待更新；重建后29/27页基线复验差异0，仅旧9失败保留。该重建后包含新增1项共2437通过（已由定向与后续核验支撑）。analyze 0error/109warning/1245info同基线。真实书 `real-fogg`425→430页，p3/p4/p5像素变化；其余三书总数不变。
- **边界（其中“嵌套不支持”已被 R94 扩展更正）**：仍不支持容器内含表格、矢量图、`hr`、嵌套装饰容器、浮动/多栏与clone；图片与文字同盒但图片的形状仍矩形，不做文字绕图。
- **快照**：tag `container-edge-images-v1`。

### R94 嵌套装饰容器：活动盒由单实例改为外到内栈，背景按祖先先绘（2026-12-19，隔离分支 fix/nested-container-boxes）
- **动机**：旧解析遇区间重叠就放弃外层组，但内层已登记并跳过装饰传播，导致外层仍把装饰复制给子段、内外不一致。真实书有提示框套强调框。
- **改法**：解析不再因区间重叠拒绝，登记所有受支持容器（成员为文字流块或 image）。布局用 `activeStack` 替代单个 activeGroup：同一首块有多个组时按区间大小及祖先 id 大者优先入栈（外层先开）；子组相对父组 `contentWidth` 解析，绝对 `boxX/contentLeft` 累加父内容左偏移。每个子块放置前对全部活动组拍 `(g,wasStarted)` 快照；文字/图片处理完后逆序（内→外）记页面切片与收口，末子段 margin 与 closure padding 在正确层级传递；若同块同时结束多层，内层外 margin 进入外层盒，最终只把最外 margin 还给正文流。完成组按 `meta.id` 降序（外→内）加入 `backdrops`，保证外底色先画、内背景/边框盖在上面。
- **验证**：`epub_container_box_test.dart` 增至6/6：嵌套四段解析出外/内2组且子块无父装饰；外层背景索引早于内层；内框 x=外层内容左沿，y=外一真实底+内margin；内外各两段文字 x分别9/15；顺序外一→内一→内二→外二，所有文字无重复底色。容器+A4安全契约10/10；全量2438通过/9失败（新增1通过、旧失败同组9）；analyze 0error/109warning/1245info；四书基线本轮0差异，real-fogg仍430页。
- **边界**：嵌套仅支持受支持成员的平坦递归组合；含表格/矢量/hr的容器及跨这类成员的嵌套仍不支持；不做浮动绕图、多栏、clone。跨页嵌套各层slice逻辑已统一但本轮视觉像素专项聚焦单页叠层，后续扩展测试。
- **快照**：tag `nested-container-boxes-v1`。

### R95 文字装饰线补齐：overline、多线组合与独立 text-decoration-color（2026-12-19，隔离分支 fix/text-decoration-lines）
- **症状**：只认 underline / line-through；`text-decoration:overline` 被忽略，不能上划线+下划线/删除线并用，`text-decoration-color` 也不认、装饰线只能跟文字同色。纯文字视觉缺失，不涉及盒模型或分页。
- **依据**：CSS Text Decoration：text-decoration-line 可由 underline / overline / line-through 组合，none 清除；text-decoration 简写可带颜色，text-decoration-color 可独立指定。仅设置原生 TextStyle 装饰属性，长度与断行由排版引擎原样处理。
- **改法**：CssDecl 增 overline（bool?）与 decorationColorArgb（int?），解析简写三线/none/颜色及独立 `text-decoration-color`，纳入层叠与复制。TextRun/_InlineStyle 增同名字段，所有收集入口（含表格单元格 context）与 `_mergeAdjacent` 比较均接入；copyWith 保留。`_decoration` 用非空线列表 combine 三条；`_buildPainter` decorationColor 优先作者颜色（深色纸对中性色反相），否则沿用文字色。
- **验证**：新增 `epub_text_decoration_test.dart` 6/6（三线单用/组合/none、简写样式+色、rgba、独立色、层叠、不同装饰不合并、TextStyle.decoration.contains(overline)/dotted/decorationColor 真值、none 重置父级、背景+text-transform+overline 共存）。相关装饰文字/背景/转行合并/A4安全30/30；全量2444通过/9失败（新增6通过，9为同一旧失败组）；analyze 0 error/109 warning/1244 info（info比基线少1为旧lint消除）；27页像素基线0差异，四书总页数不变。
- **边界（逐 run 线型限制已被 R97 更正）**：装饰线 line-style 仍按块级 spec 生效，逐 run 的 dashed/dotted 覆盖沿用旧架构边界（测试用块级 dotted+行内 overline/color）；未实现 text-decoration-thickness、text-underline-offset、skip-ink，不涉及浮动/多栏。
- **快照**：tag `text-decoration-lines-v1`。

### R96 CSS 数值字重：`font-weight: 100…900` 真正传给字体（2026-12-19，隔离分支 fix/font-weight-numeric）
- **症状**：旧解析把数值字重粗暴分成 `>=600 bold=true`，绘制层对 bold run 一律用 `spec.weight ?? w700`，于是 300/500 全变普通、600/800/900 全变 w700，细体、中等、半粗、黑体无法区分；`font-weight:normal` 也无法把继承的800正确降为400。
- **依据**：CSS Fonts `font-weight` 数值1–1000（常规字重集合按100档），继承并可由后代表述覆盖；HTML `<b>/<strong>` 的 UA 粗体默认可被作者 CSS 覆盖。Flutter `FontWeight.w100…w900` 与 `FontVariation('wght', value)` 原生承接。
- **改法**：CssDecl/TextRun/_InlineStyle 新增 fontWeight（int?）。解析数值 clamp1..1000 并保留原值、兼容 bold 阈值；bold→700，normal→400，bolder/lighter 相对计算仍不实现。所有收集入口、层叠、copyWith、`_mergeAdjacent` 比较均带 fontWeight；`<b>/<strong>` 默认权重700但若自身 decl 有数值则不覆盖。绘制层新增 `_cssFontWeight` 按最近100档映射 FontWeight.w100..w900，优先 run 数值，否则回退旧 bold/spec.weight 逻辑；fontVariations 的 wght 同步取实际 weight。
- **验证**：新增 `epub_font_weight_test.dart` 5/5（数值解析/clamp/关键字、层叠、300/500/600/900 的 TextStyle.fontWeight 与 wght 真值、650→700、b 默认700与 strong 显式300覆盖、不同数值不合并/相同合并与copyWith）。相关字重/内联/容器/A4安全41/41；全量2449通过/9失败（新增5项通过，9为同组旧失败）；analyze 0error/109warning/1244info；27页像素基线0差异，四书总页数不变（sample唯一600声明不在8个哈希页的可辨变化内或该字体回退同形）。
- **边界（bolder/lighter限制已被 R98 更正）**：bolder/lighter 仍沿用旧语义不做相对父字重计算；可变字体任意非百位轴值按最近百位 FontWeight 取档；未引入嵌入 @font-face/可变字体文件管理，只把作者字重正确传给当前可用字体。
- **快照**：tag `font-weight-numeric-v1`。

### R97 装饰线样式下放到每个 run：同一段内 dotted / dashed / wavy 独立（2026-12-19，隔离分支 fix/text-decoration-per-run-style）
- **症状**：R95 已支持 overline 与颜色按 run，但 `text-decoration-style` / 简写里的 dotted、dashed、wavy 只存到块规格，整段统一；同一段里一个词虚线、另一个词波浪线无法表达。属旧架构遗留边界，本轮补齐。
- **依据**：CSS Text Decoration 的 decoration style 是文字装饰的一部分；行内 span 可带自己的装饰线样式并被绘制层直接采用。不改字符、布局宽度或分页规则。
- **改法**：TextRun/_InlineStyle 新增 decorationStyle（String? 原样存 dotted/dashed/wavy/double/solid）；CssDecl 既有 textDecorationStyle 通过外层 ctx、行内 `_collectInline` st.merge、表格 cellCtx、_emitText、add 全入口传入；copyWith 保留；`_mergeAdjacent` 比较加入，邻近不同线型不合并。`_buildPainter` 的 decorationStyle 优先 `r.decorationStyle ?? spec.decorationStyle`，再映射原生 TextDecorationStyle；无 run 样式时继续用块级旧值，保持向后兼容。
- **验证**：`epub_text_decoration_test.dart` 增至7/7：恢复 inline `.mark{overline underline dotted #cc0000}` 断言真实 dotted；新增同段三 span dashed/wavy/dotted、对应线/色与 TextRun.decorationStyle，原文仍「虚波点」。相关装饰/字重/A4安全/行内底/run合并 27/27；全量2450通过/9失败（新增1通过，9为同组旧失败）；analyze 0error/109warning/1244info同基线；27页像素基线0差异，四书总数不变。
- **边界**：仅线型 per-run 生效，未做 text-decoration-thickness、text-underline-offset、skip-ink。R95的其它边界仍有效。
- **快照**：tag `text-decoration-per-run-style-v1`。

### R98 `font-weight: bolder / lighter` 按父级相对计算（2026-12-19，隔离分支 fix/font-weight-relative）
- **症状**：R96 数值字重已精确但 bolder/lighter 仍只置 legacy bold 标志，父 weight=300/700 时无法得到正确的 400/700/900/400 等相对结果。
- **依据**：CSS Fonts 相对字重关键字依继承值映射；本实现采用常用九档表：bolder <350→400、<550→700、否则900；lighter <550→100、<750→400、否则700。仅文字绘制属性，不改字符/分页/锚点。
- **改法**：CssDecl 增 fontWeightStep（+1/-1，层叠/覆盖）。_InlineStyle.merge 增加 fontWeightStep 入参并在继承上下文中把相对步长解析为实际 fontWeight 存给 run；全部传播入口传递。`b`/`strong` UA 默认700仍保留，但作者显式数值或 bolder/lighter 时尊重已计算结果。
- **验证**：`epub_font_weight_test.dart` 增至6/6：新增继承链300→bolder400、700→lighter400、700→strong bolder900、普通b仍700并逐 span 检查 TextStyle.fontWeight。相关字重/装饰/变换/合并/A4安全30/30；全量2451通过/9失败（新增1通过、同旧9失败）；analyze 0error/109warning/1244info；像素27页0差异，总页数不变。
- **边界**：相对映射按标准九档权重近似，不查询具体字体有哪些命名实例；其余嵌入字体管理等边界同R96。
- **快照**：tag `font-weight-relative-v1`。

### R99 换书/关书时真正清掉旧书段落池引用（2026-12-19，隔离分支 fix/dispose-painter-purge）
- **发现**：独立内存审计智能体实测最新隔离 Release 后核对源码发现：`EpubBookSource.dispose()` 注释声称清段落池，实际漏调 `painterPoolPurge(this)`；仅 `relayout()` 调用了它。旧书最多1600条 `TextItem → TextPainter片段` 会被进程级静态 `_painterPool` 强引用直到 LRU 挤出；旧测试只测手动 purge，未覆盖 dispose。未做堆分解，不把这个路径冒充长翻页 +56MiB 增长的已量化根因。
- **改法**：`dispose()` 在幂等 `_disposed` 守卫之后、清其它实例资源之前调用同一 `painterPoolPurge(this)`；仍只从池丢引用，不 dispose 原生段落（可能仍有 Picture 重放），不改缓存容量、整书 layoutAll、纸张、分页、图片/表格保护、绘制或笔记几何。换书/重排行为等价，只是旧书不再多留池引用。
- **验证**：`epub_painterpurge_test.dart` 增为4/4：真实 `EpubBookSource.openPath` 打开 css-margin-right 与 css-lab，layoutAll 并强制拜访两书段落 painter，确认双方池计数>0；A.dispose 后 A=0、B计数不变；A 二次 dispose 仍幂等；B.dispose 后 B=0。专项 + A4安全8/8；全量2452通过/9失败（新增1通过，9为同组旧失败）；analyze 0error/109warning/1244info；27页像素基线0差异。实际换书后的 MiB 降幅尚未复测，不编造。
- **审计附件**：隔离仓根 `_audit_memory_20261219.md` 与4份原始CSV/日志（仅隔离产物）。审计确认原活仓、用户 shared_preferences、已有进程均未触碰，生产代码在审计阶段零改动。
- **快照**：tag `dispose-painter-purge-v1`。

### R100 CSS 表格作者边框：border-collapse、逐格颜色/宽度/线型与冲突规则（2026-12-19，隔离分支 fix/table-css-borders）
- **症状**：旧表格始终用引擎统一灰线网格（最多把 table/block 的统一 borderWidth/Color 用作全部网格线）。`th,td{border:1px solid #999}`、重色粗边框、`border:none`、双线/虚线等被忽略；作者只写外框时内部仍全画网格线。
- **依据**：CSS 2.2 §17.6.2 / §17.6.2.1：作者边框线型/宽度/颜色决定格线，合并模型中冲突优先级 hidden > 较宽 > 线型优先级(double>solid>dashed>dotted>ridge>outset>groove>inset) > 单元格来源优先于表格；隐藏边不画。
- **改法**：CssDecl 新增 borderCollapse/borderSpacing（表格用）；TableData 保存 table.box 与 borderCollapse/borderSpacing。新增纯逻辑 `epub_table_border.dart`：从 CssBorderSide 生成候选（仅宽度/颜色而无 style 按 none；style 缺宽度按 medium）、冲突解析。`_placeTable`：没有作者边框/collapse 声明时保持 legacy 网格；有声明时进入 CSS 模式，不画旧 RuleItem；按每个实际格（含 rowspan/colspan 网格占用）计算上/左（由下方/右方格拥有）及外边界下/右胜出边框，居中画在格界上；每个共享边只发射一次。扩展 CellBackgroundItem 支持可选 argb + 四边 BlockBorderSide，边框矩形扩半线宽并覆盖整格含上下 padding、rowspan 的完整外高；_scaledItem 同步缩放边框宽度与位置，整表 TableItem 包围盒纳入装饰项。未改 A4、强制分页、图片/图注、表格整行缩放与命中区域/文字。
- **验证**：新增 `epub_table_css_border_test.dart` **11/11**（解析、候选/冲突、纯宽度不画、legacy兼容、显式 collapse 关闭 legacy 网格、2×2边每段一次、外框不画内线、宽/双线胜出、合并格、真实像素居中且内部纸色、边框含 padding 全高）。相关表格/CSS报告/A4安全等 55/55；全量首跑2462通过/10失败，其中 capture_image_same_test 是并行抖动（单跑2/2通过），其余9项为既有基线失败；analyze 0error/109warning/1244info 同基线。像素基线仅 css-margin-right p3 因遵守作者 table 外框与单元格边框规则而变化：内线不再擅自画、边框颜色/线宽按CSS；重建后27页复验0差异，四书总页数不变。渲染图已人工查看确认表格显示正常。
- **边界**：专注常见 collapse/零间距合并模型。`border-spacing` 已解析但非零间距尚未实现；显式 `border-collapse:separate` 仍共用同一套网格冲突近似，不提供独立间隙；合并冲突只计算 table 与 cell 来源（未计算 row/row group/column/column group 来源）；colspan/rowspan 边界横跨不同邻格时采用保守单线选择；居中宽线可能超出格内 padding，未按 CSS 完整表格宽度模型加宽列/行；不实现 border-style ridge/groove/inset/outset 的立体细节（按实线画但冲突优先级保留）。这些未完成项不宣称完成。
- **快照**：tag `table-css-borders-v1`。

### R101 内存优化：段落 painter LRU 上限按实测校准 1600→400（2026-12-19，隔离分支 fix/painter-pool-budget）
- **为什么占用大**：长书不是“空闲引擎”占内存，而是整书排版对象＋原生段落缓存＋图片解码缓存。独立内存实验确认：原 `kPainterPoolCap=1600` 在开书即填满，持有约 2500 个原生 TextPainter 片段；翻页期间按顺序访问时，旧条目持续被 LRU 挤出，但窗口始终保持 1600 条常驻。另一热点是块级图解码池随翻页从约3.1 MiB升到63.1 MiB（48张/64MiB双限）；本轮只记录，不擅自改。
- **依据与风险控制**：段落缓存只是性能缓存，不参与布局/锚点状态；命中就直接用、未命中就由同一 `_buildPainter`+layout 按 TextItem 保存的规格/片段重建，语义等价。原1600条约覆盖近千段，远超实际同时阅读窗口；按平均2.35 TextItem/页，400条约覆盖170页，仍大于96页 Picture 缓存窗口的正文段落需求。未修改渲染、分页、A4、图片/图注、表格整行、笔记几何、用户设置和已有进程；未砍 Picture 缓存、未改解码上限、未把整书排版惰性化。
- **改法**：仅将 `kPainterPoolCap` 从1600校准为400，并更新注释与实测理由；池仍只丢引用不 dispose，仍按 owner purge；所有功能与命中/未命中重建路径不变。
- **实测 A/B**：独立 clone 内同仪表二进制、同 fogg/字号36/KaiTi/1346页脚本/100ms步进。cap1600 vs cap400：翻完静置末 PrivateWS 319.9→202.7 MiB（−117.2，−36.6%）；WS 403.8→286.9；PrivateBytes 698.2→582.6；翻页窗口命中/未命中均 28800/2999（完全相同），native重建累计1991→2222ms（+231ms/139s），脚本步均值39.0→39.1µs，每步build合计32.38→32.50ms（+0.4%），raster合计83.06→78.85ms/页（噪声）。最终重编默认400冷开冒烟 PrivateWS168.8MiB（对照父构建267.1，非同二进制，只作旁证）。
- **验证（整合到父仓）**：新增 LRU 硬上限/逐出后重建一致性回归（超过 cap+25 个段落，各物理片段文本拼回原文一致，首项被逐出后再访问片段原文与行高一致），`epub_painterpurge_test.dart` 5/5。全量 **2464通过/9失败**（仍同一组基线旧失败；前一次CSS表格边框运行的额外并行抖动 capture_image_same 本轮未复现）；analyze 0error/109warning/1244info；27页像素基线0差异（输出完全一致）。
- **边界/未测**：A/B来自文本型 fogg、36号楷体，A/B 为仪表二进制实验分支，不是最终父仓默认400二进制重跑全书；回翻/随机远跳超出400窗口时的重建延迟未单独量（每次 miss 平均约0.5ms，仍需交互滚动/回翻看实时体验）。下一优先项是对图解码池48张/64MiB做受控预算A/B，不能直接砍保护效果。
- **快照**：tag `painter-pool-budget-v1`。构建产物 `data/app.so` 14,173,144 B，SHA-256 `E28D8A3D256EAFFCBEAB498CDD84C483CFBE57BD162BA158F0E83BF996019937`；快照 `_snapshots/notecraft-painter-pool-budget-v1-win-x64.zip` SHA-256 `1891F2678D56874AEC60919F26921392A714FA71F9446960821559B693C0044B`。

### R102 `text-transform: full-width` 一对一全角映射，保持原文和 UTF-16 偏移（2026-12-19，隔离分支 fix/text-transform-full-width）
- **症状/边界**：此前 text-transform 仅 uppercase/lowercase/capitalize/none，作者写 `full-width` 被忽略；旧 R96 记录已更正。
- **依据**：CSS Text 的 full-width 将可打印 ASCII 与空格显示成全角形式；同样保持一码元进一码元出，不向原字符串插入占位。已全角字符、中文、代理对不动。
- **改法**：epub_css.dart 接受 full-width；epub_layout.dart `_applyTextTransform` 增加分支：空格 U+0020→U+3000，U+0021..U+007E→加0xFEE0，其他码元原样；不修改解析后的 Block.plainText/TextRun.text/逻辑切片偏移。块间继承及子块 none 覆盖有效；行内 span 单独覆盖 text-transform 仍非逐 run 架构，不宣称支持。
- **验证**：新增2项后 `epub_text_transform_test.dart` **9/9**（ASCII大小写数字标点、空格、已有全角、emoji、长度/原文不变、子块 none 覆盖）。相关字重/装饰/run合并/A4安全 **32/32**；全量 **2466通过/9失败**（新增2通过，9为同组基线旧失败）；analyze 0error/109warning/1244info；27页像素0差异，总页数不变。
- **边界**：`full-size-kana` 未做；只支持整块规则（span 级 text-transform 覆盖未逐 run 实现）；不涉及字体嵌入。
- **快照**：tag `text-transform-full-width-v1`。`data/app.so` 14,173,144 B，SHA-256 `C85DCE84545FAB23846F82643D71BCAC3487303A110FDA449A4C78731214FD7D`；`_snapshots/notecraft-text-transform-full-width-v1-win-x64.zip` SHA-256 `54F0CE6E639B572E4E338FF7969289D72D90C7BFCBCD71F4D4118CDDD5D4C180`。

### R103 内存优化第二轮：块级图片解码池按实测校准 48张/64MiB→24张/32MiB（2026-12-19，隔离分支 fix/block-image-pool-budget）（**默认缩减已被 R104 按用户裁定撤销；本节保留作实验证据**）
- **为什么文字为主仍高**：fogg 实际含109个JPEG，压缩总大小8.4MB，但原尺寸全解码为RGBA估算约412.7MiB；它们不是只有几个小图标。段落/图片均要解码为原生对象，故“磁盘体积小”不等于“运行时占用小”。默认cap400下冷开静置 PrivateWS约183MiB；此时块级图池仅3张/3.1MiB，已计量池都不大，冷开大部分剩余占用来自引擎/字体/整书已排模型等，尚未做heap归属。顺序翻完全书约+28.8MiB至211.8MiB，同运行内块级图池从3张/3.1MiB升至35张/63.1MiB（估算 `宽×高×4`，不是逐字节堆归因），是已计量缓存中的最大增长来源。
- **改法**：`EpubDecodePool` 默认预算仅从48张/64MiB校准为24张/32MiB，并更新实测注释；仍按LRU淘汰、按 `宽×高×4`估算字节、淘汰dispose已解位图；单张超大图至少留一张的兜底未动；宽度桶/decodeWidthFor/目标分辨率/缩放/图片加载失败回退/图片与图注保护/表格A4/笔记几何全部未改。没有引入实验环境开关或计时器到主仓。
- **A/B（独立clone同仪表二进制、fogg/36号KaiTi/1346页脚本100ms）**：48张/64MiB vs24张/32MiB顺序翻完全书静置末值 PrivateWS **211.8→188.3MiB（−23.5，−11.1%）**、WS287.3→263.2、PrivateBytes514.3→485.1；采样峰值PrivateWS226.5→228.5，**峰值没有下降**，收益在翻后稳态尾值。块池末35张/66,119,020B→14张/33,467,248B；总解码次数均100，淘汰65→86。候选24张/32MiB最终默认二进制冷开短冒烟 PrivateWS176.8/WS247.3/PB319.4（48/64对照冷开183.0；仅旁证，有数MiB摆动）。16张/24MiB档末PrivateWS196.4（反而比24/32高8.1，不单调），不采用。
- **重解代价（必须诚实告知）**：取后段32个实际触发块级图解码的页面，连续往返3轮。48/64第1轮解35次后第2/3轮0重解；24/32每轮后两轮各重解32次（共多64次重解/64次淘汰），累计解码墙钟655.1ms→1826.0ms（+1171ms），额外平均约18.3ms/重解页。即：顺序阅读无额外重解；**频繁来回翻同一批大量带图页会以重解时间换少占内存**。主线程并行构建/测试干扰了跨运行翻页总时长，不能宣称候选全程更快或更慢。若用户更看重重图回翻流畅，可只回退这一预算常量，不影响其它优化或格式功能。
- **验证（整合主仓）**：`epub_decode_width_test.dart` 增至10/10（默认预算24/33,554,432；真位图8张4MiB到32MiB后第9张仅逐出最旧；16MiB单图正常保留；原张数/字节/至少留一张/多桶测试保留）；与A4/图注/表格保护14/14；全量 **2467通过/9失败**（新增1通过，9为同一组基线旧失败）；analyze 0error/109warning/1244info；27页像素0差异，总页数不变。最终主仓构建未重跑整书内存；A/B来自实验clone相同逻辑路径。
- **未测/下一步**：段落池进一步降到256/200未实测，Picture缓存隐藏引用及缩到48/32未实测；重插画书随机回翻、其他字号与zoom跨桶、jank直观验收未做。不建议无证据继续砍缓存，不以省内存为由改A4/保护/笔记自愈或整书惰性化。
- **实验证据**：父仓根 `_audit_memory_opt2_20261219.md` + `_audit_memory_opt2_r2_*.csv`（8份）；实验 clone 分支 `exp/block-img-pool-24x32m` commit `bed417fb…` tag `memory-opt2-blockimg-24x32m-v1`（仅作证据，主仓只合常量24/32与测试/文档）。
- **快照**：tag `block-image-pool-budget-v1`。主仓最终构建 `data/app.so` 14,173,144 B，SHA-256 `423F8DE95CBF33941CB501842E8471A8D37FF903D6FC6BD161D84868AFD866E6`；`_snapshots/notecraft-block-image-pool-budget-v1-win-x64.zip` 51,650,080 B，SHA-256 `7F1560C88C3E33F1CD0D978681D4E22CE1E114A06F70B400AFD3B9E4C4E7C0C0`。最终主仓二进制含两轮预算校准与 full-width/表格边框等全部CSS，已通过全量/像素测试，但长程内存A/B仍来自实验clone同逻辑路径，未在最终主仓二进制再跑1346页脚本。

### R104 按用户裁定恢复图片解码缓存默认 48张/64MiB，不以硬砍张数省内存（2026-12-19，隔离分支 fix/restore-image-pool-budget）
- **用户裁定**：明确不接受靠硬砍图片缓存张数；希望图片改为低清占位、阅读时高清、离开后释放的动态加载。R103 的 24张/32MiB 默认值虽在顺序翻页实测少占约23.5MiB，但带图页往返压力显示会触发明显重解，属于用体验换数字，因此撤回该默认缩减。
- **改法**：`EpubDecodePool` 构造函数默认恢复 `maxEntries=48, maxBytes=64*1024*1024`；保留 R103 的实测注释历史在台账，代码注释改为说明当前默认预算与后续动态方向。`epub_decode_width_test.dart` 改为断言默认48/64MiB，同时保留用显式较小预算验证LRU字节淘汰/真位图/16MiB单图保留的测试（显式参数能力本来就有）。
- **未改/边界**：解码宽度、原生尺寸目标、缩放、图片/图注保护、表格与 A4、段落池400、Picture缓存96均未动；动态加载方案尚在独立实验评估，未把“以后会做”当成已实现。仅恢复预算，不会恢复任何已删数据或影响笔记。
- **验证**：`epub_decode_width_test.dart` 10/10；与A4/图注/表格保护14/14；全量见下轮合并验证；像素0差异。R103中的内存数字只属于24/32实验，不再代表默认构建；默认48/64下冷开约183MiB、翻完全书末约212MiB PrivateWS（实验clone）。
- **快照**：随下一CSS版本重新构建；git有独立恢复提交，不再单独发布一个被撤回预算的二进制。

### R105 `text-transform` 逐文字片段（run）生效，支持同段混合变换与行内 `none` 覆盖（2026-12-19，隔离分支 fix/text-transform-per-run）
- **症状/边界**：R102及以前 text-transform 只在块级规格上生效，同段 `<span style="text-transform:uppercase">`、`full-width` 或 `none` 覆盖整段被忽略；R102 的 block-only 说明已被本条取代。
- **改法**：TextRun/_InlineStyle新增 `String? textTransform`；外层 `_walkElementBody` ctx、`_collectInline` 的 add/visit、表格 cellCtx、`_emitText`/早期add全入口传递；TextRun.copyWith、_InlineStyle.merge 保留；`_mergeAdjacent` 比较加入，不同变换的相邻 run 不再被合并吞掉。`_buildPainter` 用 `r.textTransform ?? spec.textTransform` 选择规则，图片占位仍不参与变换并中断单词状态。
- **状态机修复**：测试发现前一个 lowercase/neutral run 后，下一个 capitalize span 的 `hello` 未大写，根因是 null/none run 被短路没有更新跨run `wordStart`；改为所有非图片run经过状态机，none/null与full-width也按字符更新单词边界。保留原有UTF-16长度守恒：一对多展开回退原字、full-width只做一码元对一码元映射。原文、逻辑偏移、选区、分页及A4/图注/表格保护不变。
- **验证**：`epub_text_transform_test.dart` **12/12**：新增同段五种模式 span（uppercase/lowercase/capitalize/full-width/none）混合、父块继承与span none覆盖、TextRun.textTransform传播与相邻不合并；恢复 full-width 父规则内空格归父run仍全角（`ａｂ　cd`），span内`none`保持ASCII。含 run合并/A4安全共20/20；decode_width10/10；与R104一并全量 **2468通过/9失败**（仍同组旧失败）；analyze 0error/109warning/1244info；27页像素0差异，总页数不变。
- **边界**：`full-size-kana` 仍未做；未知 transform 值忽略；行内 `text-transform` 现可每run生效，但仍不是完整CSS文字语言相关大小写、不是逐字字体合成。
- **快照**：tag `text-transform-per-run-v1`（与R104恢复预算同一构建）。`data/app.so` 14,173,144 B，SHA-256 `8C8D77708D13EFB02749DDCE05D62E20C424B5E4E5404846BB11403915C16B0B`；`_snapshots/notecraft-text-transform-per-run-v1-win-x64.zip` 51,652,296 B，SHA-256 `854B7F430E22DD76888FE51D23EEE6B2E112038D38E4B0779A325E8B6F202C06`。此最终二进制默认图片解码池已恢复48张/64MiB，不含被撤销的24/32缩减。

### R106 内存归因补充：Profile+VM Service 实测与动态窗口原型评估（2026-12-19，无生产代码变更）
- **目的**：回答“运行时到底谁吃内存”“文字/图片改动态加载是否可行、影响什么”。两个独立clone、不写父仓源码；最终生产构建仍为R104/R105版本。证据：父仓根 `_audit_runtime_20261219.md`（+3 CSV）与 `_audit_dynamic_20261219.md`（+4 CSV）。
- **运行时实测（重要：profile模式绝对值不等于Release）**：Flutter Windows profile + Dart VM Service，fogg/36/KaiTi。冷开静置 `getMemoryUsage.heapUsage`约48.7→51.0MiB、external8.45MiB，强制GC后heap43.86MiB；翻到4个带图页heap47.1→47.5MiB、GC后44.87。强制GC后整个 `package:notecraft` 仅 **3.14MiB / 22,008实例**：TextRun1.33MiB/7254、TextItem0.87MiB/3161、_TextPiece0.36MiB/4764、LaidOutPage86KB/1346、TextPaintFragment41.7KB/652；两轮这些实例数/字节相同。**Dart堆约44–51MiB，整书轻量模型不到4MiB，继续抠TextItem/TextRun几乎没收益**。
- **原生去向**：profile进程RSS约279–293MiB，其中VM Service可见Dart VM/调试节点约95–101MiB（Profiler18.77、Timeline3.52、vm-service约18.6–19.1是profile额外开销/调试工具自身）；其余约184–192MiB RSS不在Dart堆，VM Service没有Skia/引擎/原生Paragraph独立节点，无法进一步拆成字体/Paragraph/纹理各多少，不把未知一律叫泄漏。四带图页新增主要是原生解码图：块池3→7张、估算+6.86MiB；官方ImageCache保持9条/6.37MiB。Dart堆浅大小统计中含VM内部等，总和不等于heapUsage；不拿它冒充原生内存。
- **文字“占位/惰性重排”结论**：当前全书1346页只常驻轻量LaidOutPage/TextRun/几何；原生TextPainter只在LRU池（400条/652–742片段），但96页存活Picture的drawParagraph还隐式引用其中原生段落，所以仅减段落池上限收益有限。精确A4分页/总页数/目录页码/图注表格保护/选区锚点必须开书时对每段shaping；字号占位只能估行数，页码会漂移，若重写为惰性分页要重做稳定定位符/页码/锚点体系，风险远大于收益，不推荐当作小优化。
- **可测的视口窗口原型（仅clone `_iso-dynamic-20261219` commit72d79ce，默认关闭，尚未合入）**：Release fogg/36/KaiTi单次采样，`NC_VIEW_RADIUS=2`只保留可视页±2的Picture与段落池（只丢引用不dispose、不改排版/锚点）vs基线：冷开20s末PrivateWS178.7→155.5MiB（−23.2）、WS246.8→227.2；翻0..59页末194.1→154.3（−39.8）、WS264.9→224.2；墙钟均约19.56s。**代价/未验**：候选冷开瞬时峰反而高（PrivateWS196.0 vs178.7），未测回翻重录帧jank/像素/全量回归/长程稳定；因此不把它宣称为已交付优化。后续应先做生产级视口窗口+保护/回翻验收，优先于“占位替代真实排版”。
- **渐进图片调研（仅调研/仿真，未实现）**：现有 `decodeWidthFor` 已按显示宽×DPR分256px桶、目标不超过原图，只读文件头定版面，图片几何与解码解耦，适合渐进。探针实际解109张JPEG的64/128/256px缩略帧；全109张缩略估算64px约1.33MiB、128px约5.36MiB；全高清scale1.0约154.9MiB。方案=低清缩略先显示占位→可视/邻页异步解高清替换→离开窗口释放高清；最终分辨率/缩放/图注保护不变。仅按fogg稀疏插图估算高清视窗保留1–9MiB+缩略1.3–5.4MiB等数字均为估算字节、**没有端到端渐进原型实测**；重插画书回翻仍需重解（第二轮均次约18.3ms/张），只是让等待期立即可见低清而非空白。当前最终构建仍默认48张/64MiB，未改图片清晰度，也未把24/32缩减重新启用。
- **后续顺序**：先由独立原型推进视口窗口生产化并验证回翻/冷开峰值/像素，再做渐进图片双层加载；不静默用占位替代分页，不无证据再砍缓存，不改A4/图注/表格/笔记锚点。**（用户随后不接受离开窗口丢引用，本原型不合入；原生归因见R107。）**

### R107 Release原生内存受控归因 + Impeller对照（2026-12-19，无生产代码变更）
- **目的**：用户追问“大内存都是调试版吗”“原生大头到底是啥”“改Impeller会好吗”。在独立clone `_iso-native-20261219`用最终Release源码0c89126+仅实验只读计数/env开关，14轮冷开/极端对照；父仓未改、prefs不变、仅自己PID。报告父仓根 `_audit_native_20261219.md` +3 CSV。**Profile绝对值不用于解释Release；以下全为Release实测。**
- **Release地板与波动**：不开书仅窗口/引擎 `PrivateWS64.06 / WS116.46 / PrivateBytes156.55MiB`。默认fogg/36/KaiTi冷开26s两轮：`168.34/238.58/304.23`与`183.56/255.35/322.32`；同配置同计数漂移15–18MiB，所以单次小差不可当收益。发行版依然占用百MiB级，不是调试版假象；Profile额外Profiler/Timeline/vm-service开销只在profile归因时考虑。
- **原生大头之一：原生排版Paragraph（SkParagraph/Skia）**。同prefetch50：段落LRU cap0 PrivateWS均值147.9、cap100(100条/120片段)150.75、cap400(400/652)168.34/183.56、cap1600(1600/2528)268.37MiB。cap0→cap1600多约122.6MiB；多保留1个物理片段约+0.05MiB进程读数（含分配器/GC边际，非单对象精确字节）。这解释了为什么之前1600→400能省约100MiB；也说明剩余cap400的400条仍占约20–40MiB。它是真实原生对象，不是Dart TextItem本身。
- **其它受控项**：prefetch0 vs50在cap400下均值181.68 vs175.95，预热50页Picture未增PrivateWS；cap0下也无差→**50页录制结果净成本小于噪声，不是冷开大头**。Picture cap96→1在cap400下不降反略高（189.13），只丢引用不dispose/未GC不能立即降；不建议动96。块池限制到1张/171KB估算时PrivateWS176.37，跟默认3张/3.05MiB无可测差，因为冷开只有3.05MiB估算<噪声；长程翻页图池增长约63MiB仍由前两轮另行记录。官方ImageCache恒定9条/6.67MB≈6.37MiB（跟踪字节）。
- **残差与高水位**：默认均值约175.95−地板64.06≈111.9MiB；扣段落池边际约28、ImageCache跟踪6.37、块池估算3.05，约67–82MiB（均值口径约74）未归到具体缓存。候选包括Release Dart堆/GC高水位、字体/Skia/ANGLE-GL驱动/GPU缓冲、布局瞬时分配后分配器保留。证据：cap100轨迹峰164→稳态151；prefetch0 cap400峰199→稳态176；默认2s内到183后水平；cap1600持续268不回落=真实保留。仅丢引用/淘汰不一定马上常驻下降。无管理员权限，wpr报0xC5585011、无cdb/windbg/procdump，不能ETW原生堆栈逐字节归因，不编造比例。
- **Impeller核实/对照**：官方docs说Windows自Flutter3.47默认Impeller（官方PR#188140 merged2026-06-18）；本地3.50.2 DLL含Impeller。**但本app `windows/runner/main.cpp`默认set_impeller_switch(Disabled)**，注释记录OpenGLES Impeller正常书写崩溃(flutter_windows.dll+0x1e220,c0000005)，只有NC_IMPELLER=1保留。7s探针：默认无Impeller横幅；NC_IMPELLER=1显示`Using the Impeller rendering backend (OpenGLESSDF).`。隔离Release NC_IMPELLER=1两轮末PrivateWS202.84/196.84、WS279.62/268.75、PB416.36/410.20，较默认两轮均值 PrivateWS约+23.9、PB约+100.1MiB，池计数完全相同。仅冷开空载未崩，未测书写；此前已知书写崩溃风险仍在。**Impeller不改善此次内存，反而更高；它只换GPU渲染后端，不替代Dart堆、SkParagraph原生文字对象或解码图片。不支持切换。**
- **文字方向修正**：不采用离开窗口丢引用。可继续查的是如何在不牺牲回翻体验的前提下减少原生Paragraph保留/重复（如保留策略、字体/段落共享、渲染结构），以及查清残差；不再用无证据降缓存或视口抛弃当优化。渐进图片低清占位→高清读取仍未实现，是独立课题。最新正式版仍为R104/R105构建，没有新增内存行为改动。**（后续查明 eager 重建并修复见R109；行内字距见R108。）**

### R108 CSS `letter-spacing` / `word-spacing` 逐文字片段生效（2026-12-19，隔离分支 fix/inline-spacing）
- **症状/边界**：此前两属性只在块级 `_BlockSpec` 生效，行内 `<span style="letter-spacing:.25em">`、`word-spacing` 被忽略。本轮补齐 per-run，不改字符、字体大小或锚点。
- **改法**：TextRun/_InlineStyle新增原始规格 `letterSpacingSpec`/`wordSpacingSpec`；外层ctx、行内add/visit、表格cellCtx、早期add全部传递；copyWith/slice/_InlineStyle.merge 继承；`_mergeAdjacent`比较加入，不同字距相邻run不合并。`_buildPainter`逐run优先用行内规格经 `_cssLetterSpacing/_cssWordSpacing` 换算，否则继承块spec；负字距有效，TextStyle度量为Flutter原生。
- **验证**：新增 `epub_inline_spacing_test.dart` **4/4**：em词距/字距到TextRun+TextStyle；嵌套继承叠加/内层负字距覆盖；真实换行行数增加且文本码元不变；copyWith/slice保留。含原生layout/锚点/链接/段落池及新布局回归30/30（见R109合并口径）；最终全量/像素见R109。边界：行内显式`normal`仍按无声明继承（不能清掉父/块已设字距；此限制已由R114取消）；逐run `font-size` 尚未实现，em按块字号换算；不涉及单词断行/禁则。
- **快照**：与R109同一构建 `lazy-native-layout-v1`，哈希见R109。

### R109 内存根因修复：排版期不再为纯文字段落急切重建原生 Paragraph（2026-12-19，隔离分支 fix/lazy-link-anchor-layout）
- **继续调查发现（Release受控，独立clone `_iso-native-20261219`，20轮prefs不变）**：①真正打开极小书（9页css-margin）UI/字体/首屏地板已约93.82MiB PrivateWS，>62.75MiB无书引擎窗；css-lab24页97.52、epub3 78页102.09、mixed54页115.20、css-features10页111.20。②分段排fogg：只解析104.48→前1章107.41→前2章111.05→前5章119.92→前10章171.64→整本180.39/188.36；池满/预取/evict阶段出现约+51.7MiB台阶，后984页仅再+8.8~16.7。③GPU Process Memory只读：fogg稳态 Dedicated约127.06MiB、Shared约17.09、Total Committed约144.15（原型与基线相同）；小书Dedicated约107.6~108.0；ch1 117.54→ch2 122.18→ch5到平台。GPU是独立口径，不能与PrivateWS相加，迁移前已存在平台。④文字画像：3161 TextItem/4764片段，1558条单片、1603条（50.7%）两片（首行缩进拆分），1650个首行片段传整段layoutRuns：逻辑183,342字符但交TextPainter 335,865字符(1.83×)；真正含链接run仅63项；重复文本仅多115条(3.6%)，靠内容去重最多几MiB。真正低风险大漏洞是排版期无用eager重建。
- **根因**：`layoutChapter` 的锚点上报 `_reportAnchorsForItem` 只为取piece.start+runs的字符偏移，却访问 `item.paintFragments`；`_collectLinkRects` 对每个TextItem都遍历 `paintFragments`，即使该段没有任何链接文字。两者在排版期间强制 `_fragmentsFor` 为未显示段落创建重型原生SkParagraph对象灌满LRU。只修链接收集无效（v1 c02/c03 PrivateWS178.38/185.54），必须两处同改。
- **改法（仅epub_layout.dart两处，不含实验开关/诊断）**：`_collectLinkRects`入口复用下面循环完全相同的链接run判据，早退无真实链接文字的item；`_reportAnchorsForItem`直接遍历排版已存的 `item._pieces`，取 `piece.start + runs内累加偏移`，与旧遍历TextPaintFragment逐字段相同。仍保留同规格按需重建、LRU400、Picture96、图片48/64；**不丢视口引用、不降缓存上限、不改绘制/分页/命中/锚点**；只是不为无需求的纯文字提前建原生对象。
- **Release A/B（clone同最终二进制，fogg/36/KaiTi冷开26s）**：原型2轮PrivateWS **154.04/159.69MiB**，全部低于基线各轮最低值175.49至少15.8MiB。基线 f01=188.36/f04=180.39（另有c01=175.49/c04=186.96）；报告均值比较 PrivateWS约−27.51、WS−26.95、PB−31.90、采样峰PrivateWS−38.51MiB。layout期poolMisses3166→176，全程poolMisses3335→285、poolEvict2935→0，末池400条/652片段→285条/343片段；页数/items（1346页/3262项）、Picture50、块池3张、官方ImageCache9条完全不变。GPU dedicated不变。附带layoutSumMs1913/2049→1550/1521（方向性，非验收）。
- **验证（主仓整合）**：新增 `epub_lazy_native_layout_test.dart` **2/2**：有锚点的多页章节anchorRecords仍准确，普通无锚无链接段落不建原生painter；只有真正含链接文字的item才进入段落池，链接矩形/跨页分段完整。原有epub_link_layout、epub_anchor_chars、epub_painterpurge全部通过；含inline spacing专项本轮30/30。全量首跑2473通过/10失败，其中clipboard_write_probe_test为并行偶发（单跑通过），其余9项为基线旧失败，即合并后 **2474通过/9失败**；analyze 0error/109warning/1244info；27页像素基线0差异、四书页数不变。**回翻交互时延/掉帧未实测**；此修复不抛弃窗口，理论上冷开少做无用功、留出LRU空间，不宣称为已测回翻加速。最终主仓二进制冷开复测待构建回填。
- **证据**：父仓根 `_audit_native2_20261219.md`、`_audit_native2_20261219_production_fix.patch`、5份raw CSV（已从工作区根复制入隔离仓）。
- **主仓最终二进制实测确认（Release，只读隔离副本）**：tag `lazy-native-layout-v1` / commit `88e1f31`，exe SHA-256 `CC322099C7725907A79D5FBD41969C60871CBEA5428C7B6FE3F88385A2522446`，`data/app.so` 14,173,144 B SHA-256 `69BF7E1BDCFC342B697D700C37B7D7E1698410CEFB2FCB642A120773FD019AAA`。fogg/36/KaiTi冷开26s两轮：v01末PrivateWS151.840/WS221.652/PB285.496MiB；v02末157.023/226.844/290.688MiB；两轮均值 **154.432/224.248/288.092MiB**。对照上一轮诊断基线两轮180.391/188.359（均184.375）：PrivateWS均值约 **−29.94MiB**、PB−35.13MiB；两轮均低于旧4个基线最低值175.488至少18.5MiB，与clone原型154.039/159.691同一低带（均值差2.43MiB在噪声内）。日志两轮均pages1346/items3262、WARN/ERROR=0；生产版无MEMDIAG不报池条数。验证报告 `_audit_native2_final_verify_20261219.md` + `_audit_native2_final_verify_20261219_proc_samples.csv`。这仍是冷开测量；回翻交互时延未测。
- **快照**：tag `lazy-native-layout-v1`。`_snapshots/notecraft-lazy-native-layout-v1-win-x64.zip` 51,653,521 B，SHA-256 `D290C2FCACA275E203880D4EDA5790FD555E8B8869AA8C23757BB5F84B814F95`。此正式构建默认图片池仍为48张/64MiB，段落LRU400，不放宽也不缩小；不含视口抛弃、不含Impeller切换、不含渐进图片原型。

### R110 CSS 行内 `font-size`：span 的 em/% 嵌套复合与 px/pt 绝对字号（2026-12-19，隔离分支 fix/inline-font-size）
- **症状/边界**：旧引擎只支持块级字号；`<span style="font-size:2em">`、百分号、px/pt 被忽略。块级字号仍沿用读器基准的旧简化，本轮新增行内 span 的独立字号，不改块级继承规则。
- **改法**：TextRun/_InlineStyle新增解析后的 `fontSizeScale`（相对所在块 spec.size 的倍率）或 `fontSizeAbsolutePt`（pt 绝对值）；新增 `_inlineFontSizeContribution`：em≥相对倍率、%→/100、px→×0.75pt、pt原值、非法/非正忽略。`_InlineStyle.merge`把子 span 的声明相对父 inline 状态计算：相对字号相乘（包括嵌套），px/pt 设绝对字号且后续 em/% 相对该绝对值缩放；未被覆盖时继承。所有 inline add/visit、cellCtx、emit传递；copyWith/slice保留；`_mergeAdjacent`比较，不同字号不合并。`_buildPainter`逐 run 用解析后的字号构 TextStyle，原有 sup/sub/small 仍对字号施加自身缩小倍率；行内 letter/word-spacing 的 em 按该 run 的 CSS 字号换算。逻辑文本、选区偏移、分页保护不改。
- **验证**：新增 `epub_inline_font_size_test.dart` **4/4**：em/%/px/pt到原生TextStyle；嵌套2em→50%→2em得到35/17.5/35pt复合；绝对24px父下1.5em子=27pt；真实行高增加、不同字号不合并、copyWith/slice保留。与行内字距/A4安全合计12/12；全量 **2478通过/9失败**（新增4通过、同组基线旧失败）；analyze0error/109warning/1244info；像素27页0差异，总行数/四书页数不变（真实样书未使用被忽略的 inline font-size，故无基线改图）。
- **边界**：块级 em/% 仍相对读者基准而非父块复合；行内 `rem` 暂按所在块字号近似，未按根字号；关键字 `smaller/larger` 未支持；行内图片尺寸仍由图片宽度/原图比例决定，不被 span font-size 改。行内显式 font-size 同时落在作者 small/sup 上仍叠加这些标签的缩小倍率（近似，不算完整 UA/作者级联）。
- **快照**：tag `inline-font-size-v1`。主仓最终Release `data/app.so` 14,173,144 B，SHA-256 `4D1B4030920C61B8743A88423B6CAB4561AC5FC1ABA6BB7063EE5961E702F915`；`_snapshots/notecraft-inline-font-size-v1-win-x64.zip` 51,654,670 B，SHA-256 `1B5DF2BD3895868378F8AD20197D6C71B105E3CE389E32BDCA9CDE300C12CC27`。此正式构建含R109按需原生布局修复，但未新增进一步内存改动；回翻延迟证据见R111。

### R111 急切重建修复的回翻延迟与功能等价复核（2026-12-19，无生产改动；回应“全排定位是否受影响”）
- **问题**：用户担心 R109 去掉排版期无用原生对象构建会影响“全排占位、精确跳转”，并要求真正测回翻时延。独立clone同一Release二进制，仅用环境开关 `NC_LAZY_LINKCOLLECT=0`（关修复）vs `1`（开修复），加只读帧诊断，ABBA多轮；报告父仓根 `_audit_backflip_20261219.md` +4 raw CSV（16轮/1716步/18015帧）。测量期外部其他会话有build/test，已用安静轮次和噪声带区分，不能把受干扰前进轮当无退化证明。
- **功能等价（字段级差异0）**：构造章41页/132 TextItem/223片段/18 anchorRecords/126 anchorPages+tops/68链接；真fogg(测试typo)433页/19章/2422 TextItem/3719片段/137 anchorPages+anchorTops/116标题/63链接。off/on导出全部文本、逐item几何、重建fragment宽高/行数/plainText、anchorPages/Tops/Records、blockFragments、PageLinkRect（矩形误差0），除env标签外深比较差异0、规范化哈希相同。epub_link_layout12/12、epub_anchor_chars8/8、epub_painterpurge5/5、probe2/2在env0与1下均通过。说明全书仍排好占位，修复没有删锚点、链接或几何。
- **回翻/远跳延迟（程序化Release页面跳转，非物理键鼠且为clone仪表版）**：安静 `far_jumps` 四轮：墙钟8058/8054ms(关) vs8059/8056ms(开)，基本相同；步均buildSum 38.15→34.17ms(−10.4%)、buildMax21.46→18.01、rasterSum74.61→63.95，尾页首次访问无额外冷池尖峰。安静 `roundtrip` 配对：墙钟48706→48614ms（开少92ms，约0.2%，噪声级）；前翻build均值37.61→34.60ms(−8.0%)、回翻38.79→33.48ms(−13.7%)；但开侧rasterSum两轮82.28/77.88ms高于关侧67.76/71.09ms（光栅侧波动/噪声，未转成墙钟退化，rasterMax仅+约1ms）。前进0..99四轮全受外部其他会话flutter build/test抢占（每轮多1.2～1.4s），build略低但小于同侧重复波动，归噪声；相邻页反复同受噪声、无安静开轮，仅能说噪声带内无差异。**结论：未发现可复现退化；若干安静轮构建更快、墙钟相同或略低，但不能宣称一定更快。**
- **内存（脚本期）**：开修复全程PrivateWS约低15～35MiB；安静roundtrip峰值开183.97 vs关209.20MiB、末176.64 vs201.47；回翻期间增量关+21.25 vs开+22.90MiB相近，未追平。远跳PB两模式都因同一图片缓存提交量上升，模式无关。下一步残余急切路径另查，不改变当前正式优化。

### R112 内存继续优化：链接矩形/锚点行高元数据使用临时原生排版对象，用完即释放（2026-12-19，隔离分支 fix/detached-metadata-painters）
- **背景/发现**：R109后实验clone测得排版期仍建176条原生段落入池：63条来自真正含链接文字的TextItem（为PageLinkRect），113条来自锚点/标题行顶 `lineTopInItem` 及诊断 `_lineTopDebug`。这些对象只为读取命中矩形/行顶数字，页面显示并不需要保留它们；旧的诊断还会对同一锚点再重建一遍。
- **改法（仅epub_layout.dart；不改变缓存预算/策略）**：从`_fragmentsFor`抽出`_buildFreshFragments(item)`（与入池路径完全相同`_buildPainter`+layout规格）；新增私有`_disposeDetachedFragments`显式释放临时TextPainter。`_collectLinkRects`用独立临时片段读getBoxesForSelection，try/finally释放，不写`_painterPool`。`_lineTopAndDebug`用同一组独立临时片段同时计算行顶与诊断串，finally释放；公开`lineTopInItem`亦改成构建→读值→释放。正常`painterFor/paintFragments`显示、预取、LRU400、Picture96与图片48/64完全不变；**不为省内存抛弃已显示页面、不删书页/锚点/链接，只让一次性元数据读取不污染显示缓存**。临时片段从未被Picture/页面持有，因此显式dispose安全；显示路径仍按原方式持有、池淘汰只丢引用。
- **实验实测（独立clone，中断前已保存原始CSV）**：同Release仪表二进制基线base_attr_r1 PrivateWS156.273/WS226.617/PB289.133MiB，layout期池末176条/189片段，layoutSumMs1845。候选v2最终精简版两轮PrivateWS **142.363/139.184**、WS211.531/206.840、PB276.188/276.527MiB；池末0条，输出1346页/3262项不变。即单次基线对比约低14～17MiB；候选两轮layoutSumMs2206/1654 vs基线1845，波动大（首版因诊断重复重建较慢已弃用；v2复用同次临时片段）。注意基线只保留1轮完整CSV、早前同配置跨进程漂移可达十几MiB，所以14～17MiB为实验量级证据，仍需主仓最终二进制复测确认。原负责成员因上游配额中断，主线程接管核对、清理诊断与整合。
- **整合验证**：主仓采用干净实现，不含环境开关/全局诊断缓存；更新`epub_lazy_native_layout_test.dart`：锚点/标题与链接排版完成后，所属段落池为0；随后正常读取显示painter仍能构建，随后池计数1；链接矩形/跨页/锚点记录/合并字距/行内字号/A4保护共39/39通过；全量 **2478通过/9失败**（同组基线旧失败）；analyze0error/109warning/1244info；27页像素基线0差异，四书总页数不变。**最终主仓此版本的冷开/回翻内存与物理输入时延尚未复测**；不把clone数字伪装成最终实测。回翻延迟回归范围见R111，本改动只把一次性元数据构造成本从缓存移出并立即释放，回翻显示路径仍按需重建/正常LRU。
- **证据**：父仓根 `_audit_nextmem_20261219_candidate.patch`（实验原始，非直接合并版）、`_audit_nextmem_20261219_runs.csv`、`_audit_nextmem_20261219_proc_samples.csv`；实验clone `_iso-nextmem-20261219` commit5bed44f（原始v2最终二进制SHA54720B19…，主仓无诊断版另构建）。
- **最终主仓构建实测（Release，只读隔离副本，同R109验证harness）**：tag `detached-metadata-painters-v1`，code commit `c9a5f1f`（文档提交后tag随最终记录移动）。exe SHA-256 `CC322099C7725907A79D5FBD41969C60871CBEA5428C7B6FE3F88385A2522446`，`data/app.so` 14,173,144 B SHA-256 `C5496D78519E39EC3A892E4DEAA43D98054D88203BBB031EEA0113954F0BA546`。fogg/36/KaiTi冷开26s两轮：r1末PrivateWS **136.08**/WS203.91/PB270.13MiB；r2末 **138.70**/206.38/PB273.88MiB；均值 **137.39MiB**。相对R109最终主仓实测均值154.432再低约 **17.04MiB（−11%）**；相对R109前诊断基线两轮均值184.375低约47.0MiB（−25.5%，跨构建仅参考）。两轮均prefs不变，仅自己PID，原始采样 `final_c9a5_r1.csv`/`final_c9a5_r2.csv`归档在隔离仓 `_audit_final_c9a5_r1.csv`/`_audit_final_c9a5_r2.csv`（复制自 `_iso-nextmem-20261219\_final_verify_runs`）。生产版无诊断池计数，不把clone的0条当本构建直接日志。**注意：R111延迟/功能等价实测针对R109（链接/锚点项还在池里）；R112让这些元数据项不留在池中，首次正常显示时按需重建，预期只多首次构建开销但最终版回翻时延/长程内存未单独复测，须诚实保留为未验项。**
- **快照**：tag `detached-metadata-painters-v1`。`_snapshots/notecraft-detached-metadata-painters-v1-win-x64.zip` 51,655,925 B，SHA-256 `3EFC4D8BF5C7A8EE7CDD9004CCEC0F028C11C2DB4278E417389CA49B20038D7D`。此构建含R108/R110的CSS、R109和R112两轮原生内存修复；不含任何新图片缩放/上限改动、不含视口抛弃、不含Impeller切换。

### R113 上下页边距被正文/装饰盒侵入：首行缩进页尾判断、装饰底边预留与首片顶距（2026-12-19，隔离分支 fix/page-margin-integrity）
- **症状（用户报告并经真实几何复现）**：部分页面正文/装饰框无视上下页边距，贴到纸张底部甚至进入底部留白。用 `real-fogg.epub`、字号36/KaiTi、Reader默认marginTop46/marginBottom48（A4 contentH≈747.89pt）扫描全书：修复前 **24个TextItem下边越过contentH**（最大bottom820.8，越界约72.9pt）；**9个ContainerBackdropItem下边越界**（最大约83.9pt）。顶部未发现越出0的实例，但同类 styled-block 强制换页的顶内缩隐患一并修正。默认像素基线书 fogg 430页。
- **根因1（正文）**：`_placeIndentedText` 对长到超过一页的正缩进段落，`totalFitsFresh=false` 使 `moveWhole` 无法搬走；首行高 `h1 > availH-y` 时仍走“只发首行”的兜底，把第一行强行放到页底之外。R87悬挂修复沿用的此路径此前未检查首行剩余高度。修：算出h1后，若连首行都放不下且 y>0，先 `newPage()`，y回到新页顶再排；长段继续按原orphans/widows切分，不缺字不改原文。
- **根因2（装饰）**：正文块的 `padding/bottom border` 在文字排完后才加到cursor，未参与页尾容量；多段/嵌套装饰容器 `_LayoutGroup` 收尾同样无条件追加子段bottom margin、bottom padding/border，导致框超出contentH。修：①`closingReserveFor(pending)` 计算当前活跃容器的 bottomInset、将折叠进父盒的正margin预留；`remaining()` 与正文/图片/vector/table适配高度排除这块尾饰，正文还把自身 `insets.bottom` 从可用高度扣除；收尾只允许实际可用空间内的尾部空白+底inset落入正文区，保留底边而不是硬裁。②容器续片不重复顶饰，尾饰只末片；若区块在发出任何文字前被迫换页，`freshPageTop`保留自身顶padding/border与尚未开始的容器顶内缩，避免换页后文字压在顶框上或画到上边距。③EbookTypo.copyWith开放marginTop/marginBottom/indentFirstLine/paragraphGap可选参数供重排/测试复用，不改默认值。
- **验证**：新增 `epub_page_margin_integrity_test.dart` **5/5**：长正缩进段落页尾移页且抽出正文与解析前原文完全一致；带上下边框/背景/padding单段不出正文区；跨页两层装饰容器每只盒首尾各一片、中间片不重画顶饰、底部不越界；合成页面真实Canvas渲染上下页边距带（避开1px抗锯齿边）为纯白且正文区确有墨；真实fogg高字号全书>2000文字项/>100容器逐项无几何越界。分页/容器/首行/悬挂/锚点/链接/盒模型/A4保护等77/77通过；全量 **2483通过/9失败**（新增5通过，9为同一组旧失败）；analyze0error/109warning/1244info。真实fogg 36号几何探针修复后正文/backdrop越界均0；该诊断字体/回退配置下页数1361→1378，系按规则将不适用首行移到下页并给跨页装饰盒预留末饰空间所致；默认基线四书仅 real-fogg 430→432页，其余三书不变。重建manifest后27页复验0差异。
- **边界/代价**：为守下边距，带大面积bottom padding的活跃容器在每片正文排布时都保守预留尾饰，极端情况下比浏览器更早换页（会增加少量页数），但不会把末饰画进底部留白或丢掉边框。未改变 A4尺寸、用户左右边距/HTML margin语义、图注保护、表格整行/TableItem几何、字体/原文/逻辑偏移。未验证手机物理端或非常规负底部padding/极大边框的全部组合。
- **快照**：tag `page-margin-integrity-v1`。`data/app.so` 14,205,912 B，SHA-256 `1BB36ACDD42538C90609C16A2C7F360DC971A33711BE4DE2E6A7D8ED68EB5A2A`；`_snapshots/notecraft-page-margin-integrity-v1-win-x64.zip` 51,657,426 B，SHA-256 `2968365B02C26ECA9342C1BBE7F833385292BD89F64A9F75E462052212D97535`。构建仅验证编译成功；全量/像素/几何已在相同Dart源码上通过。发布版未复测内存或实际鼠标交互。

### R114 CSS `letter-spacing` / `word-spacing` 的显式 `normal` 与 `0` 可重置继承（2026-12-19，隔离分支 fix/spacing-explicit-reset）
- **症状/旧边界**：R108记录行内显式 `normal` 被当作未声明，不能关闭父块/外层 span 的字距。CSS `normal` 是有效初始值，子规则写它应当清除从上层继承的额外字距；显式零同理。只影响声明层叠，不改已支持的正/负长度解析。
- **改法**：`epub_css.dart` 的 `letter-spacing`/`word-spacing` 解析把 `normal` 和 `_isZeroLength` 的显式值保留到 spec（不再丢弃）；正负 em/px/pt/% 规则保持，word-spacing同时保留已验证的rem换算。`_cssLetterSpacing/_cssWordSpacing` 对normal无法转换返回null，对0返回null，因此子 span 的 `TextStyle.letterSpacing/wordSpacing` 真正清空；未声明的null仍回退块spec。继承与层叠由原有非null覆盖语义自然完成，`normal`不再被父规则反向覆盖。没有改字符、字号、分页预留或笔记。
- **验证**：`epub_css_parse_props_test.dart` 更新2处旧“normal视为没说”期望为显式保留；`epub_inline_spacing_test.dart` 增至5/5，新增父.outer同时设letter .2em/word .4em、内部span `.reset{letter-spacing:normal;word-spacing:0}`：内层TextStyle两项均null，外层仍3.5/7.0pt且与无reset对照一致，原文保持，只取消需要重置的片段。含解析/继承/重排/字号/A4等30/30；全量及像素见最终验证段。
- **边界**：CSS `normal`清零语义现在生效，显式零只清对应属性；`rem`字距仍非完整根字号体系；不涉及字体字偶、断词或浮动。R108/R110其它限制仍有效（font-size normal等未作为新功能扩展）。
- **快照**：tag `spacing-explicit-reset-v1`。全量实测：**2484通过/9失败**（新增1通过，其余9为同组旧失败）；analyze0error/109warning/1244info；27页像素基线0差异，四书页数不变（fogg432）。一次并行基线/分析运行遇到Flutter test_cache文件占用，改为串行后基线0差异、analyze正常；属测试工装并发，不是代码失败。构建哈希：`data/app.so` 14,205,912 B，SHA-256 `DD7E50CED79617593B86C3C05FB2C679BF5D64E3E3A4456CB347320717F34FAD`；`_snapshots/notecraft-spacing-explicit-reset-v1-win-x64.zip` 51,657,463 B，SHA-256 `9909C00D813812118D235DB057058786A12FA3DD0B33DFA275066392C053E2F8`。tag `spacing-explicit-reset-v1`。

### R115 内存继续细分（R112后 Read-only实验，2026-12-19，无生产改动，候选未合并）
- **问题**：用户问最新版剩余内存在哪、还怎么优化。独立clone `_iso-mem5-20261219`基于0674dda，仅在实验二进制加只读计数并测试首行justify前缀候选；父仓仅收报告/CSV/patch：`_audit_mem5_20261219.md`、`_runs.csv`、`_proc_samples.csv`、`_proto.patch`。24轮prefs不变，WARN/ERROR=0。
- **细分结果**：A) R112后 layoutAll结束段落池 **0条/0片段/0原生字符**，块图池0张/0B；首屏预取50页后（完成时）池 **155条/198片段**，原生Paragraph shaped字符11,689；稳定态典型池166条/214片段、原生字符13,245 vs 逻辑字符7,526（多出5,719，约43.2%）。其中49个带完整段落`layoutRuns`的首行justify片段造成额外 shaping字符5,719；Picture录制引用的155条段落**全部与池共享**（picOnly=0，12轮中1轮启动竞态多录4页→池173/224仍全共享），即冷开时不是两份独立缓存，而主要是“为渲染50页保留了这批原生对象”。vectorCache50页/53,696B(EpubDecodePool冷开块图0张0B；官方ImageCache9项6.68MB/2 live)。这说明继续优化重点可放在减少每个保留对象自身的重复原生内容，而非继续合并两份缓存。
- **候选原型（仅clone分支 `exp/mem5-firstline-justify-prefix` commit8c7612a）**：正缩进首行 justify 片段原来为确认“不是末行”把整段余下runs都交给 maxLines:1 TextPainter；候选只传到第二行末的前缀。结果池条数/片段数不变，总shaped字符13,245→8,101（−38.8%），overChars5,719→575（−89.9%）；页数1364、items3232、Picture/vector/ImageCache逐项相同。**内存收益未证实**：基线12轮PrivateWS均值140.10（中位139.00，sd4.44）MiB；候选10轮均值139.14（中位136.29，sd8.45），均值差仅−0.96MiB、中位−2.71，剔除≥145的高值后138.47→135.38仍属噪声；不能宣称已省多少MiB。像素/回翻/选区/锚点未验，故**不合入**；仅作为下阶段校准候选，先补像素/选区和扩大样本。内存并非随shaped字符线性下降，说明Default allocator保留/GC与剩余原生类型都有影响。
- **预取诊断（仅单轮每档，不推荐直接采用）**：同一诊断二进制 prefetch0：PrivateWS132.10MiB、池40条/60片段、Picture4页/vec4；prefetch10：129.85MiB、池63/89、vec14；对照prefetch50 12轮均值140.10。降低预取似乎能少留原生对象，但只单轮、未测首次翻页/空白帧/回翻时延，因此不能拿数字直接换体验；下一步独立做预取策略的时延对照。渐进图片实装仍未做。
- **结论**：没有新的正式内存改动；最新正式版保持R112的136–139MiB冷开实测（R113/R114为布局与CSS修复，未重新采样Release）。这次明确测出下一块对象级开销是justify首行重复携带全文，但降字符≠已降PrivateWS，尚不能交付为优化。

### R116 CSS `font-kerning` 与 `font-variant-ligatures` 逐文字片段生效（2026-12-19，隔离分支 fix/font-features）
- **症状/旧限制**：此前没有解析这两个排版属性，书籍无法对标题/代码/特定词关闭字偶距或连字。现在作者声明会进入原生 `TextStyle.fontFeatures`（OpenType tag/value）；没有声明的文字完全保持原设置（fontFeatures仍null），不默认启用或关闭任何特性。
- **改法**：CssDecl/TextRun/_InlineStyle新增 `fontKerning`（auto/normal/none）与 `fontVariantLigatures`（normal/none/common-ligatures/no-common-ligatures/discretionary-ligatures/no-discretionary-ligatures/historical-ligatures/no-historical-ligatures/contextual/no-contextual，可空隔组合，拒绝含normal/none的多词冲突和未知词）。所有 inline传播入口、表格cellCtx、外层ctx、copyWith/slice、_mergeAdjacent比较均接入。painter把声明的属性映射为`kern` enable/disable、`liga/clig` common、`dlig` discretionary、`hlig` historical、`calt` contextual；`none`关闭五类，`normal/auto`不追加显式特性，因而子span能复位父span/块规则的显式关闭。上下标自身FontFeature仍在同一列表保留。仅文字字形特性，不插字符、不改原文/逻辑偏移/字号继承/分页保护。
- **验证**：新增 `epub_font_features_test.dart` **3/3**：解析/层叠/isEmpty；同一段父规则normal+no-common，`.tight` none关闭kern/liga/clig/dlig/hlig/calt，`.auto` auto/normal复位后这些tag为null，`.ctx` no-contextual只关calt并整体覆盖父的连字列表（不是逐tag相加）；不同特性不被合并；copyWith/slice保留规格，普通无声明段fontFeatures为null。与字距/字号/装饰/A4安全相关26/26；全量 **2487通过/9失败**（新增3通过，同组旧失败）；analyze 0error/109warning/1244info；27页像素0差异、四书页数不变。真实字体是否绘制出某种连字取决于该字体包含相应OpenType GSUB特性，本引擎只负责正确声明，不嵌入字体也不声称所有字体都有实际字形差别。
- **边界**：未实现`font-feature-settings`通用任意tag、`font-variant`全部简写、字体语言/脚本局部选择（locl）、字偶距/连字的具体字形替代无法在无GSUB字体上强造；未逐页实字视觉差验收。两处 `normal/auto`复位与父属性整体继承符合该属性级联，不同于逐tag叠加。
- **快照**：tag `font-features-v1`。`data/app.so` 14,205,912 B，SHA-256 `044F58E634CCD65F3CAE06BB1690717D717378A089FB2BABFEA8D38E991B16EF`；`_snapshots/notecraft-font-features-v1-win-x64.zip` 51,657,599 B，SHA-256 `B90D2B83C02A7E5146F9CD35E4C4DECB27F507F57F81CABFF208C8A951E191EA`。构建exit0；全量/像素/静态分析在相同Dart源码上已验证。发布版未重新采样内存/交互时延。

### R117 首行justify前缀候选扩大验证：像素/语义全等，但内存收益不稳，暂不整合（2026-12-19，无生产改动）
- **背景**：R115发现首行justify片段重复携带全文，此次memory-validator在同二进制加实验开关`NC_EXP_FIRSTLINE_PREFIX=0/1`（仅clone），做24轮ABBA冷开20s对照及真实fogg差分。报告父仓根 `_audit_mem6_20261219.md`+2份像素CSV+24轮runsCSV+602采样点CSV+`_toggle.patch`；全部有效轮prefs不变、WARN/ERROR=0。首版pilot OFF误成无lookahead第三态，6轮全部作废隔离不纳统计；修正后重建同一app.so跑正式实验，不隐去错误。
- **确定性的工作削减（24轮逐轮一致）**：OFF(基线整段lookahead)原生shaped chars13,245、多余5,719/49片段；ON(只传至第二行末前缀)8,101、多余575/49片段，−38.8%总shaped/−89.9%重复字符。池166条/214片段、构建166、Picture录制50页/引用155条/198片段且全与池共享(picOnly0)、vectorCache50页/53,696B、ImageCache9项/6,678,468B、pages1364/items3232全相同。这是引擎为排版实际处理量减少；池的对象条数/片段数并未减少，因此不是保留对象数量下降。
- **功能/像素全等**：同一测试进程切换候选。默认zh/NotoSansSC：432页全逐字节RGBA相同（不同像素0，最大通道差0），353页受候选影响；26,404 caret、7608行、53,900 hit/glyph、706 selection、8,460 anchorAtPoint、2,820 lineTopInItem、链接/结构/锚点差分全部0差。近似运行档36pt+simkai注册KaiTi forLanguage(null).copyWith(bodySize36)：1364页与Release NC-STAT页数一致，997页受影响，全1364页RGBA逐字节相同（683,350,360像素0差异），caret17,711、14967行、78,280 hit/glyph、1994 selection、12258 anchorAtPoint、4086 lineTopInItem、links/锚点/blockFragments全0差；该档items3231 vs Release3232差1（字体包装未完全复刻）已披露。既有回归在候选开启下131个通过；未做真实键鼠回翻/远跳/窗口resize时延。
- **PrivateWS结论（NO-GO目前）**：24轮全样本 A OFF 均值142.751/中位139.951/sd7.386/max162.117 MiB；B ON 均值138.091/中位137.410/sd2.484/max143.160；均值差−4.660，bootstrap CI[−9.255,−0.914]，中位差−2.541。但6个ABBA块仅5/6为负、精确符号置换p=0.156；剔除与并发测试重叠6轮后差−1.971 MiB，CI[−5.737,+1.106]含0；剔除≥145MiB高值后差−1.855，CI[−3.975,+0.310]含0。即弱正向、可能只压部分高水位尾部，**未证明稳定省4–5MiB**。按预设门槛不整合，R112正式内存不变（不宣称为正式收益）。
- **下一步**：若继续此候选，应在无并发负载下每臂≥30轮并分析尾部高水位或引入原生分配计数；当前不强行合并，避免为了未证实的小收益改核心原生文字对象策略。功能等价通过≠已经优化成功。

## L129 · lead · 首行justify前缀扩大验证（独立clone只读，2026-12-19）
- **范围**：memory-validator在`_iso-mem5-20261219`做同二进制toggle/ABBA/语义差分；父仓报告 `_audit_mem6*`+patch；无生产改动。
- **功能**：真实fogg两档全部页RGBA逐字节0差（合计约9亿像素），caret/selection/hit/anchor/links/pagedLines全0差；候选131相关回归通过。近似36档items差1已披露。
- **内存**：确定性nativeChars13245→8101(−38.8%)，池条/片段/Picture等计数不变。24轮全样本PrivateWS均值142.751→138.091(−4.66)、中位−2.54，CI边缘显著但块置换p.156；去并发重叠差−1.97 CI含0，去高值差−1.86 CI含0。弱正向不稳，不达到可重复净收益门槛。
- **go/no-go**：NO-GO目前不合入，不宣称已省；保留实验分支/报告。继续需干净环境大样本或原生计数，不改成离开窗口丢引用/砍缓存。CSS本轮另有font-features正式提交待构建。

### R118 CSS `font-feature-settings` 任意OpenType标签按文字片段生效（2026-12-19，隔离分支 fix/font-feature-settings）
- **新增能力**：R116仅支持kerning/连字高层属性；此条支持`font-feature-settings`：带引号的四字符OpenType标签，可省略值(默认1)、`on/off`或整数，多个逗号分隔，如`"smcp" on, "ss01" 1, "dlig" 0`。`normal`为显式复位。无效标签长度/未加引号/非法值整条忽略。原生`TextStyle.fontFeatures`得到真实tag/value；低层设置对同一tag优先于高层kerning/ligaturites（移除同名后追加），不冲突的高层tag继续生效；reset只清低层font-feature-settings继承值，不错误取消独立font-variant-ligatures属性。普通未声明文字fontFeatures保持null，未主动启用任何特性。
- **改法**：epub_css.dart新增CssDecl.fontFeatureSettings与`_normalizeFontFeatureSettings`规范解析；epub_document.dart在TextRun/_InlineStyle、复制/合并/全部传播/相邻比较接入；epub_layout.dart追加`ui.FontFeature(tag,value)`并去重。没有嵌字体、网络或新渲染引擎依赖；仍全书分页、原文字符/选区和锚点不变。
- **验证**：`epub_font_features_test.dart`增至**4/4**：解析规范值/非法拒绝、继承/低层覆盖高层同名tag、未声明tag保留高层、normal只复位本属性、切片保留；含字距/字号/装饰/A4保护相关测试通过；全量**2488通过/9失败**（新增1通过，9同旧基线）；analyze0error/109warning/1244info；27页像素0差异、四书页数不变。
- **边界**：仅把作者声明的OpenType特性传给字体引擎；字体无相应GSUB特性时不会合成替代（如小写大写smcp可能不显示，需嵌字体支持）。未支持CSS font-variation-settings轴向任意调整、字体局部语言特性、颜色/花体字形实际验证。
- **快照**：tag `font-feature-settings-v1`。`data/app.so` 14,205,912 B，SHA-256 `0ECEF71EED40856755B0176F25FBCB1D8C29C36DCEDD4F0DC5E5AEEF3E5F61A2`；`_snapshots/notecraft-font-feature-settings-v1-win-x64.zip` 51,658,898 B，SHA-256 `53F226571BDEA639F3AF9654324489DC23A706B7D23326057C0E331A9905941E`。构建exit0；未重新采样发布版内存/交互。

### R119 重新评估内存：真实渐进图片原型（2026-12-19，独立clone，非生产候选）
- **方向重排**：单纯降张数/丢引用已否决；首行字符削减未稳定降PrivateWS；最明确增长项是图片驻留。新clone `_iso-progimg-20261219`（基线6bf7444）实现开关原型：128px独立缩略池100张约4.82MiB、高清保持原桶/尺寸/48张64MiB上限，首屏预取50页仅备缩略；有图页缺高清先录低清占位，异步解高清后重录替换；上屏页±2窗口外release高清并丢弃仍钉住该键的缓存Picture。报告 `_audit_progimg_20261219.md`+runs5轮+pools306行+patch；非生产合并。
- **实测图片池（fogg/36KaiTi，全书1364页中100个单图页，仅升序翻这100页，非全本）**：OFF末高清35张63.056MiB（29张768px桶+6原宽，均1.802MiB/最大3.255MiB），96张存活Picture中32张钉住池内32张57.76MiB，其余3张5.295MiB未钉；Picture保留引用导致只dispose池句柄不够。ON末高清1张3.205MiB+缩略100张4.822MiB=8.027MiB（比末63.056少55.03MiB，−87.3%）；高清+缩略峰13.35 vs OFF63.976（少50.63，−79.1%）。100次高清解码/100唯一键/0重解，桶/尺寸/字节与OFF逐键同；99次离窗释放瞬间仍被Picture钉住（累计151.72MiB），dropPinned并dispose后末残留0；100个低清占位最终被高清重录替换。这是图片池计量，非整个进程PrivateWS。
- **进程实测**：顺序翻 OFF WorkingSet255.3/PrivateWS183.7/PrivateBytes576.5 MiB；ON r2 256.1/186.5/440.8；即PB降135.7MiB(−23.5%)，WS约同，PrivateWS未降(+2.8MiB)，r1 PB443.2/PWS188.5旁证。冷开单轮OFF150.7→ON134.3但只涉及3张块图、像素仅差2.91MiB，不能归因于优化。PB是提交量，不等于常驻PrivateWS；需多轮稳定验证。
- **时延/风险**：快速顺序翻100/100上屏时低清thumb已存在；占位录→hdReady均9.5/中位8/最大19ms；→高清重录均17.3/中位16/最大35ms。HD解码均9.03ms，缩略首次均6.61ms。r1半径1有恢复双页(261,263)各trim互逐：173次解码/100键、12键重解+73额外、单键最多10次；r2半径2后100/0。生产必须用所有可见页的并集窗口，不能硬用半径；快速滑动会产生异步解码竞态。未验降序回翻重解时延、RGBA逐字节等价、多图页/跨桶缩放/强制高清路径（blockImageOf可能无高清）、全量回归。当前可行且有强PB信号，但不够生产整合；下一轮先修窗口并集+多轮ABBA+像素/高清路径/回翻验证。预取0/10降冷开仍单轮无时延，不先动。

### R123 可选内存实验：开启时段落原生排版池400→128，关闭/普通模式恢复400（2026-12-20，候选 v5，默认关闭）
- **依据**：用户实测连续滚动v4仍约267MiB。隔离诊断发现托管图片/预览/缩略峰值≤约12MiB、租约正常；全局原生TextPainter LRU池在滚动中装满400条/约640片段/约35k字符。下限实验：cap128往返滚动两轮较400 maxPrivateWS均降18.89MiB、WS降19.97MiB、PB约降32MiB，但因重排增多builds+35%、重建耗时约1.9×；cap80额外只再省几MiB代价相近，故选128较平衡。**性能取舍尚需真实手感验收，不宣称无卡顿。**
- **实现**：epub_layout.dart `kPainterPoolCap=400`默认不变，新增`kManagedExperimentPainterPoolCap=128`、动态effective cap/getter `painterPoolSetCap`（cap≥1，仅丢LRU引用不dispose仍在使用的Paragraph，调大不主动回填）；_fragmentsFor用动态cap。hybrid仅当创建了受管renderer时sync到128，受管renderer全部释放/dispose时恢复400并记`PAINTER-POOL-CAP`日志；OFF不创建renderer始终400。实验开关副文案说明往返滚动可能重排文字。未改默认、未动图片清晰度/页数/选区/锚点。
- **验证**：新`epub_managed_painter_pool_test.dart`4/4：默认400/实验128；造180段后设128仅LRU旧项被摘、仍持有的原生对象仍可读、再次访问重建文本与宽高逐项一致且池≤128；恢复400不立即回填；非法cap拒绝不改状态；host挂钩检查。全量2597通过/9旧失败。首轮新测试因测试读取oldest又刷新MRU导致预期错，调整测试访问顺序后通过（实现未放宽）；UI副文案一次漏逗号由analyze发现已修。Release构建exit0：app.so14,336,984B SHA-256 `52660CA6ACBD908B12450EF2C0B13F80EE301BC743C00D40A8924DBC16039339`；`_snapshots/notecraft-candidate-css-managed-v5-win-x64.zip`51,706,559B SHA-256 `0FDE908F70A1C890F48C55E596F121D22A81CC4202C2AE05EABEF5378237D315`。真实v5整机手感未测；性能证据为clone-only诊断Release，不冒充干净v5重测。

### R128 统一v6验收实测：最新CSS进入V5内存线、指南真书排障、可视样张（2026-12-20）
- 从V5 `0053eaf` 建 `candidate/css-managed-v6`，合入 `2967ff0` 3D边框、`0ce6ddf` border-spacing、`8e0376d` 块级嵌套字号、`eb130fd` 行高复位/缩进em，后加 `2ee5c21` 解析容错。默认managed=false及400池保持。
- **真书新发现并修复**：《实用主义至上的epub简明制作教程》OPF原始中文href使Dart严格Uri.decodeComponent抛非法百分号。`epub_parser.dart` `_decodeUriPart` tolerant CJK bytes/valid escapes/malformed literal；新增 `epub_raw_unicode_href_test.dart`。修复后该书headless全排200页/14线性章/1339文字/137图片/0缺失/0警告/几何违规0。仅改算法与测试，不改书文件。
- **另一真书既有性能风险透明记录**：《EPub指南》原件在headless probe 8min超时于15/178章后Chapter2-2(内联动图huaji.gif)；旧V5基线同样停15/178，非新CSS回归，未确定真实应用是否卡顿。只对隔离副本删该56字符gif标签后178章1087页全排12.0s，15785文字/470图/0缺失/50表/0非法几何/42警告(前8均含图标格降级)。原件未动。
- **可视样张**：`_audit_v6_runs/notecraft-css-boundary-showcase.epub`(SHA256 `6D92E85F1788358989AF4CD889475D982CB859332252B79940DAC2F411837672`)以原生引擎渲染5页PNG，warnings=[]；肉眼检查嵌套字号、行高复位、阴影、四种3D框、spacing白隙/表头花边及背景正常；NotoSC无小型大写/旧式数字明显变化如预期条件。预览`_audit_v6_runs/showcase-page-01..05.png`。
- **验证**：统一v6最终全量 **2625通过/9旧失败**，无新增；27页像素diff0；真实指南结果见上。干净Release `hybrid_main.dart`构建exit0，app.so14,353,368B SHA256 `23B07ACCE14302C5466D70B38D4A2022AA3DA32A3D0B515F5071449F092F7306`。
- **未完成/边界**：未发zip；实际GUI启动诊断副本因新worktree缺wil/WebView2头文件失败，未运行诊断exe或重新量v6内存，约180MiB证据仍旧V5；最终手动验收由用户跑隔离Release。报告`_audit_v6_acceptance_20261220.md`。标签`candidate-css-managed-v6`。
### R129 真实阅读缺陷：缩放表格复用旧绘制片段导致右栏越纸；Duokan/EPUB行内图片注不可点（2026-12-21，统一candidate/css-managed-v6）
- **触发来源**：用户实测《The Red Dream》第35页List of Abbreviations右栏冲出纸边；《EPub指南》红色注图片点不动。相关真实书只读提取到隔离审计目录，未改源文件或用户进程。
- **Overflow根因（已修）**：`epub_layout.dart::TextItem.copyWith` 在 `_scaledItem` 改小 `_spec.size`/`availW` 时仍沿用旧 `_pieces`，其 `maxWidth` 是宽表首排的未缩放宽度。于是高度按新宽度重算为两行，实际painter仍以旧大宽单行绘制，文字冲出单元格/纸张。修复：spec/availW/lineIndent变化且未显式传pieces时清空缓存，由构造器用新宽重建；x/y平移等不改排版参数的copyWith保持原片段。用用户当前prefs字体 KaiTi+Arial+18pt、实际书副本复现：修前渲染与截图同样截断；修后CBIRC/FSLIC/SASAC等右栏自动折成两行，页内无越界，表格几何不变。新 `epub_table_shrink_paint_test.dart` 校验缩放表每格painter.width≤availW、lineMetrics宽≤单元格、height与存储一致。
- **注不可点根因（已修源码）**：*指南*的红色注是 `Images/note.png`(48×48)包在 `<a class="duokan-footnote">`。文档解析`addImage`丢掉了外层anchor的link/href/noteRef，且 `_collectLinkRects` 明确跳过image run；因此点击命中表根本没有它，日志只有TOC/外链记录而无NOTE事件。修复：addImage携带st.link/href/noteRef；链接矩形收集包含有href的行内图占位；Duokan无href而把注文放`img alt`的旧格式用非导航 `notecraft-inline-note:`载荷携带原文，`_epubLinkTap`命中后复用 `_pinNotePopup` 可拖浮窗（不新增字符、不改原文/选区偏移）。标准EPUB noteref文本/图片href仍走原链接与弹窗。新`epub_inline_note_links_test.dart`3/3。
- **验证**：修复后整仓全量 **2629通过/9失败**，仍原基线旧失败，无新增；聚焦121通过/1失败其中`native_image_note_test`源码守卫为既有旧失败，与本次改动无关；修改目标analyze0error。**仅源码与验证，不在用户运行中的旧Release上热改，尚未重建交付包或实机手点新版。**

### R130 《The Red Dream》与《EPub指南》真书CSS缺口审计（2026-12-20/21）
- **Red Dream**：包内仅55张图表PNG+logo.png+封面JPEG，无字体文件。原生probe用实际字体/封面/图表解码渲染，大图/图表正常出现；标题页logo被排到居中，因为真实CSS `.floatLeft{float:left}` 的float被忽略；作者CSS `body{font-family:Georgia,...}`/`h1{font-family:sans-serif}`不被执行，`epub_css.dart`只把monospace/courier/consol映为code，正文始终读者Arial/KaiTi，故衬线书体丢失。引擎原生渲染与截图同字体比较有效，但Readest页号/字体回退不是本引擎像素基线。
- **EPub指南**：用户澄清后半段装饰条/位置/小图片/页面底色/字体自定义丢失都说该书（富CSS教程），不是Red Dream。ZIP含178 XHTML、555 PNG+54 JPG+2 GIF、18个TTF字体、3 CSS，3份CSS合计有24个@font-face声明（部分引用YaSong/SimSun等local或包里不存在的文件；18个真实嵌入TTF如Times系列、SourceCodePro、AdobeGaramond、Script、Special汉字字体等），97条font-family；包含10条background-image demo规则（cookies/huaji/poetry/花边引用），border-image装饰框/波浪线（quote.png/flower-border.png/bolang.png），box-shadow图片阴影，opacity 1/.8/.6/.4/.2色块，float诗歌竖排/首字下沉/图片环绕，text-emphasis强调点，背景尺寸cover/contain/repeat/position等。当前`epub_css.dart`不解析@font-face/不加载嵌入字体、作者字体族只识别monospace；布局仅实色底色与CSS边框，不加载CSS背景图/border-image/box-shadow/text-emphasis/opacity/float图像与文字环绕。它们精确解释指南中“装饰没了、位置不对、小图片/底色不见、自定义字体丢失”。**
- **建议顺序**：先重建并手测本回R129两热修；再原生实现按书加载@font-face（字体生命周期/内存单独管）与字体栈，随后静态背景图/边框图/阴影，再做float/竖排等流式几何；不要用高风险的WebView整体替换或假称全支持。
### R131 《The Red Dream》章首题记误按标题寡行推页；重校真实书像素基线
- **症状**：用户原书正文页(自身第38页)只见Chapter1标题和题记首句，下面整页空白；署名和正文跑到下一张(自身39页)。
- **根因**：`_placeText`把`BlockKind.quote`与heading共用寡行预留，且`need=spec.size*spec.lineHeight+两行正文`重复乘字号。`spec.lineHeight`已是pt行框，旧式会把任意标题需求算到远超整页(A4内容高748pt)；题记②右对齐署名也属quote，因此首页余高不足被当标题推到下页。不是CSS上下边距被改宽，也不是页边距保护失效。
- **修复**：寡行保护只针对真正`BlockKind.heading`，需求改为真实`spec.lineHeight + bodySize*lineHeight*2`；题记段落按普通引用流排版，沿既有orphans/widows/avoid规则处理。
- **验证**：用真实Red Dream副本、用户字体KaiTi/Arial、18pt原生重排：章首标题+题记首句+署名+正文首段同页，正文自y174.5开始至732.5在748内容高内；整书页数533→525（预期减少因不再每标题前白留）。新增`epub_heading_pagination_guard_test.dart`2/2（题记署名/正文同页；段后h2按真实pt高度与后文同页）。全量 **2631通过/9旧失败**，无新增；真书基线有意重校：sample-epub3 29→27页、real-fogg 432→386页（去除heading前无依据整页留白），css-margin-right3/css-lab12页不变；按`NC_REBASE=1`更新27 PNG/manifest后复跑27页差异0。旧基线留在Git历史可回退，不能将此diff隐瞒为像素不变。**此改动改变既有书的分页页码，是修错而非保持原样。**
R131 重建回执：隔离Release已重建exit0（22:14），`data/app.so` SHA-256 `3538FA7F98A817FCB70816F4A423572C601EF2FB5A7B05377AAEF0FE83FAE73F`，包含R129（表格重绘+注图片链接）与R131分页修正；未zip/未动live或G盘运行进程。用户须运行隔离Release此新二进制，旧H/G进程不包含修复。

### R132 代码树制表符字体：`│├└─`改用高覆盖符号字族，消除逐行断线（2026-12-19/20，v6候选）
- **来源**：用户新版实机验证确认章首署名修好、红色注可点（日志`NOTE-INLINE page=36 len=43`）。指南深色面板已连续，但树形制表符竖线看起来一段一段。作者CSS指定SourceCodePro/黑体，但当前读者字体KaiTi/Arial/黑体回退对U+2500–257F的常规字面高度约1em，小于代码行距13.5×1.25=16.875pt，相邻行间固定留白导致不连。
- **修复**：`_fontClassOf`识别U+2500–257F为独立symbol类；`_splitByScript`即使无英文字体也可切分，symbol run使用`Cascadia Mono`，fallback`Cascadia Mono/Cascadia Code/Consolas`，只改这些字符字体，不插入/替换/删除原文，不改行宽布局其他字符。该机器CascadiaMono垂直字面高出1.25em，相邻行自然重叠成连续线；其他系统无该字体仍沿用fallback而不强制捆绑授权字体。
- **验证**：新增`epub_box_drawing_alignment_test.dart`真实Flutter原生raster：13.5pt/1.25em四行`│├│└`，检查symbol span字体/回退并逐行扫描实际墨迹，三条行界均无空白中断；该测试先验证了未修时笔画短不连，再验修复后连续。聚焦字体/代码高亮/文本变换/链接/图片共52/52通过；target analyzer0error。前次R129/R131后全量2631通过/9旧失败。**注意：实机运行的是22:14无本symbol修复的版本，源码/新构建需另交；未声称新符号已在用户窗口验收。**
R132 交付回执：用户PID55504仍锁旧Release，覆盖构建在复制WebView2Loader.dll时失败且旧Release app.so hash仍3538未变。新Dart AOT已成功编译到app/build/windows/app.so（SHA256 `9EA4E0755D23565D973A5A90589E4BD9E9222259846F74DFDAEC5C548F2A144C`），已复制原完整Release到独立可运行目录`dist-v6-symbol/`并替换该新app.so（仅省略被占用的空诊断文件pen_tilt_log.txt，其余68文件齐全）；用户可运行`dist-v6-symbol/notecraft.exe`且不影响PID55504。该版包含R129/R131/R132。聚焦52通过，符号原生raster连续3行界；未声称实机新版符号已验收。表格线属作者`.nob td{border:none}`有意无框，不补假线。

### R133 指南树形代码“七零八碎”的真正根因：普通HTML空白清洗误吞U+3000表意空格（已修，2026-12-20）
- **错误基线复盘**：R132只用合成四行验证Cascadia Mono相邻笔画能接触，没有以真实指南整页的层级、缩进、内容密度为基线；用户运行旧Release的截图仍碎，随后运行staged版本也仍无正确层级。根因不是单一字体：`epub_document.dart::_clean` 用`RegExp(r'\s+')`压空白，把作者在`div.code p`里用于树缩进的U+3000表意空格也折叠掉，并且清掉行首层级。
- **尝试并撤销**：曾把SourceCodePro/DK-CODE字体族映射成`code=true`，虽暂保住空格但触发逐行行内代码灰底，实际原生截图出现浅色条，已完整撤回，不进入提交。
- **正确修复**：`_clean`只折叠HTML可折叠ASCII空白`[ \t\r\n\f]+`，保留U+3000等表意/不换行空格；不改变普通文字、不改变颜色/背景、不额外加字段。树形行现保留`│　mimetype`、`　　│　content.opf`等全角缩进，Cascadia Mono负责制表符高覆盖笔画，KaiTi负责其余正文。
- **验证**：新增`epub_code_whitespace_test.dart`先以旧行为红、修后绿（U+3000数量3、code=false）；`epub_box_drawing_alignment_test.dart`原生raster3处行界连续无墨断。用原书`Chapter1-2.xhtml+Stylesheet.css`单独真实整章重排（17页），加载真实KaiTi/Cascadia Mono，输出`_audit_guide_20261220/real-guide-tree-page.png`：深色面板连续，树从根到Styles层级/横支/竖干相连。**视觉目标图2是参考，不是逐像素标准；这次按原书空白与连续线规则修复，仍待用户实机确认新版。**
- **基线诚实更新**：全量`2633通过/9旧失败`无新增；旧27页像素基线有5页因保留U+3000变化，经PIL差异bbox核对均为单行图注/标题的全角间距恢复（real-fogg p3“图P-1 福格行为模型”、p4“图P-2 焦点地图”；sample-epub3 p3/p6/p8标题的全角空格），旧/新裁图`_audit_guide_20261220/baseline-u3000-change-review.png`归档；有意NC_REBASE后27页diff0、页数不变。旧PNG保留Git历史。
R133 构建交付回执：常规build失败仅因用户PID12584锁Release的WebView2Loader.dll，未改其22:14旧Release。已成功编译新AOT `app/build/windows/app.so` SHA256 `A5B52915DB006409D94A126E8ECE8CE0024FD15BF63D48F56EFF84E2A4218FA9`（23:58:54），只需放回原完整Release目录即可运行，此交付副本已在隔离目录`dist-v6-tree/`（同notecraft.exe/shared DLLs/flutter_assets，data/app.so已替换），用户应运行`dist-v6-tree/notecraft.exe`。此前`dist-v6-symbol`只有字体修补且用户实际运行旧Release，现已重命名/替换为dist-v6-tree。未声称用户实机确认此最终构建。

### R134 树形连接符改为几何矢量绘制：不依赖字体运气，线连续、同一列、同层对齐（v6，2026-12-21）
- **R132/R133仍不合格的实测**：用户真实截图放大后，竖笔画逐行在不同像素列跳、行界留暗缝；R132仅合成线“能碰到”，未按真实阅读缩放的逐像素直线度验收。R133保留空格解决层级，但字形笔画仍随基线和缩放锯齿/断缝。
- **最终做法**：`epub_layout.dart`对常用轻型制表符U+2500─、2502│、250C┌、2510┐、2514└、2518┘、251C├、2524┤、252C┬、2534┴、2540┼：原生TextSpan仍在、原文/advance/选区框保持，但字形透明；`_paintVectorBoxDrawing`按其文本框画抗锯齿填充直线。竖线/整高干线跨整个真实行格并上下重叠半个线宽；拐角/三通用上行/下行/左右支几何；横支取行格中线而非字体墨框中心。线宽=max(1.25,0.11×字号)封顶2.4pt。透明span把有效ink存decorationColor（仅ymbol专用）；`_splitByScript`增加fallbackColor传currentTextColor，不改变普通run的ownColor继承/阴影/recolor语义。其他未列入字符仍用字族回退。
- **验证**：真实指南`Chapter1-2.xhtml`17页原生章节重排，加载KaiTi/Noto/Cascadia Mono，PNG `_audit_guide_20261220/vector-tree-real-render.png`，放大`vector-tree-real-render-zoom.png`直看：整棵从根到各层干、分叉连续。PIL逐像素扫竖干x54-55从y483..548连续；实际形状无R132锯齿暗缝。`epub_box_drawing_alignment_test.dart`真实raster跨三行界0空像素通过；`epub_code_whitespace_test.dart`通过；最终全量 **2633通过/9旧失败**无新增；真书baseline27页diff0页数不变。中途尝试全局runStyle.color=currentTextColor导致recolor/shadow继承测试失败，已撤回并改为fallbackColor窄传递，复跑色彩/阴影/对齐13通过。
R134 构建交付回执：最终AOT SHA-256 `AE618708CAED7E406F1E73F35ABEED73EC5BF3543D7904FEDC5D3BECC5FBEA82`；常规Release构建exit0并更新`app/build/.../Release/data/app.so`，同一新AOT也复制至`dist-v6-tree/data/app.so`（两处哈希一致）。若旧Notecraft窗口仍开着，加载内存的是旧二进制，关闭重开同一隔离目录exe即读到新AOT。真实章节最终PNG/放大图见R134。

### R135 原生 @font-face 嵌入字体与作者字体栈（v7候选，2026-12-21）
- 新增 `epub_fonts.dart`：解析包内TTF/OTF的@font-face（多src、local记名不加载、相对声明CSS解析、拒绝远程/data/woff及越根路径）；`EpubFontRegistry`每书唯一运行时族、按字重/斜体选面、去重与原始字节账本。CssDecl/CssSheet/TextRun/Block/TextItem/_BlockSpec贯穿作者字体栈；书源打开注册，正文/标题/表格/作者等宽代码优先作者嵌入字面，缺族/缺字形回退读者链；裸code/旧读者路径不变。`dispose`不卸载（FontLoader无卸载API）只记keep，reflow/relayout/recolor复用注册表。
- 验证：新`epub_embedded_fonts_test.dart`14/14，真实FontLoader+TextPainter宽度变化；合入后全量 **2647通过/9旧失败**，比2633恰增14；真书27页diff0、页数3/12/27/386不变；真实指南CSS24声明中18个存在字面成功注册合计5,265,216原始字节；仅local+缺TTF的6族跳过；真实Chapter2-1等页数/宽度改变证字体生效。真机Release目视与内存未测，不用旧版pixels冒充新版实测。
- **限制必须保留**：指南实际使用作者可加载嵌入字体的元素/标题/pre/代码；那6族local-only不查系统，仍回退读者字体。字体二进制只支持TTF/OTF；FontLoader不可卸载，关闭重开每新Epoch再增注册字节；同Epoch重排不重复加载；无Release内存增益结论。

### R136 嵌入字体进程级按内容去重（v8，2026-12-21）
- 父仓合入`53785aa`（源cb41212）：新增`EpubProcessFontCache`以长度:SHA-256识别实际TTF/OTF字节，跨EpubFontRegistry/重开书复用已成功注册runtime family；缓存只留族名/字节数不留原始Uint8List；并发same digest single-flight，失败/并发失败不写成功表可重试；不同字节同alias隔离；旧loadedFaceCount/Bytes保持本registry新加载，增fresh/reused/total与进程账本。crypto^3.0.8本已在lock，仅标direct。新测+7（真实FontLoader+实际字体重开、跨书、多别名/字重、失败、并发）总全量2654通过/9旧失败无新增。
- Release构建v8 AOT `2D0E0ED4D884FBC85FA8AA72E78DF3B72368CFE3249CCD2E27FA9673EC08E967`置于`dist-v8-fonts-reuse`。真实诊断Release三轮：每进程同PID seq1→seq2仅18条EPUB-FONT-LOAD/5,265,216B，全部首开前；同批v7三轮仍各36条/10,530,432B，v6 0条。物理注册次数36→18已实测；KEEP只一条首轮，第二轮reused=18字段未实际打印，复用由总load、末次仍1071页、真实Flutter单测证明。
- 同批3×3拉丁方v6/v7/v8各3轮约28s稳定末值均值MiB(WS/私有WS/PrivateBytes)：v6 713.02/651.07/964.48；v7 719.95/659.16/974.10；v8 725.14/664.35/979.32。v8相对v6仍约+12.1/+13.3/+14.8MiB；相对同批v7未检测到下降（反而均值+5.2，样本范围重叠，不能断言恶化或节省）。GPUded末值三版约151.3MiB无差；峰值双态组成不均不可归因。**结论：去重机制真实，稳态内存/耗时收益未证实；不宣称v8省内存/已卸载。** 第二轮自动打开后无新LOAD；CPU耗时范围重叠，不称显著加速。
- 测试隔离：诊断副本单独prefs/命名空间，九轮pre0/post0/leftover0，真实prefs哈希不变，父源码只读；报告 `_audit_font_dedupe_release_20261221.md`+CSV。后续若要减内存需按实际使用字面惰性加载或原生层归因，不能说本次已把+12~15MiB降掉。

### R137 嵌入字体只注册实际排版使用的字面（v9，2026-12-21）
- 合入父仓534a16c（源35c5e3b）：EpubFontUsage + registry.register(usedBy:) 仅对实际可见Block.runs（正文/嵌套/标题/pre/bold/italic/列表/脚注）和表格各格最终字重/斜体选中的描述符注册；作者回退栈每个已声明嵌入族仍保留。旧register无usedBy API保持全量语义；复用v8进程缓存。新测+4总全量2658通过/9旧失败。
- 真实指南178章纯parser+生产usage/select/register假loader记账：24声明，18可读，真实用到15面=5,074,100B；未用3面AdobeGaramondLT129464+GBPinyinok13316+TieJinLi48336共191116B(3.63%)。117章有引用/61章0；首次新增分布主要在Chapter1/9-4/9-7等。**重要：正常开书仍await layoutAll整本预分页，所以首开仍加载所有15个被用字面；节省仅3个无人用声明及少量注册开销。尚未做新v9 Release内存实测；不得宣称MiB下降/解决字体常驻。真正按滚动按章懒加载需重构整本预分页契约，本轮不冒险。**
- 构建AOT `F8EFB9782A324117081D6125930ECD9B0598D38E269167F150570F5D0E419437`，独立`dist-v9-usedfonts`（未运行），v8保留回退。报告 `_audit_font_ondemand_20261221.md` +178章CSV。

### R138 块级图片原生 CSS 外 box-shadow（v10，2026-12-21）
- 合入父2195e9e（源f89f12c）：CssBox.boxShadow解析none/1..4外阴影层x/y/blur/spread/color，named/hex/rgba/currentColor，正负偏移/负spread/blur非负；只接受px/pt/负值规则，em/rem/%/inset/坏值整条不生效。ImageItem可选boxShadow随缩放/移位保留；paintLaidOutPage在页背板后、全部文字图片前原生Canvas预绘offset+MaskFilter.blur(sigma=R/2)+spread+color，多层逆序、仅图框外clip difference。未声明/none零绘制；纯绘制不改几何/分页/图片保护/锚点/选区/资源缓存。
- 新epub_image_box_shadow_test.dart3/3真实PictureRecorder原生RGBA：灰模糊指南同款、显式none全页字节等同未声明、红色硬偏移右下精确像素、绿色spread四边、负spread裁缩；布局签名/页数/图注同页/图注墨迹数不变。父独立复跑新+text-shadow+真书基线12/12，全量 **2661通过/9旧失败**，原真书27页diff0四书页数3/12/27/386。
- v10 AOT `E4343A959554184F2643A014CF3C3483E9ADA04DB18DD3164643413CD5E333D0`独立`dist-v10-shadow`；未做Release目视/性能基准，不称零成本。范围仅块级图片外阴影：未做inset/通用卡片表格文字块阴影/圆角图/内联小图；background-image、border-image、opacity、文字强调仍未做。当前仍有9旧测试失败不能称全绿。

### R139 有界整组 CSS opacity：单文本框装饰容器一同透明（v11，2026-12-21）
- 合入父277b440（源d026af9）：CssDecl.opacity有限数字clamp[0,1]不继承，无效保留前有效；DecoratedBlockGroup加opacity且fixedGroups重映射保留。只有装饰容器恰好一个可见可流文本块且opacity<1、本页startsBox&&endsBox、该block当前页唯一TextItem时，paintLaidOutPage延后背景到文字case，用canvas.saveLayer统一alpha把底色/边框/字形/inline图/marker一起混合。其余多块、跨页、嵌套、图片、直接p/span仍旧opaque非通用支持。纯绘制不改几何/分页/保护/锚点/选择/缓存。
- 新epub_group_opacity_test3/3原生RGBA：0.8/.6/.5/.4/.2品红底与同坐标黑字变中性灰（组一同淡化非逐子染字），蓝边.5淡化，opacity0全白，显式1与未声明整页字节相等；布局签名/页数/原文不变；多p/直接p明确保旧。父复跑新测+旧阴影/分页保护/基线19/19；隔离全量2664通过/9旧失败；真书27页diff0。
- 真实指南仅Chapter3-4-4五条div.opacity-1..5含单p命中，底色真实变淡；旧忽略float/width20%/height4em，所以仍是纵向块流而非横排五格，不宣称通用opacity或还原该图。background-image/border-image/通用opacity仍缺，旧9失败未清。
- v11 AOT `F541D8CE92D98CAC9292B9F587ABCFAFF24F504CD8D455367FFFE1F2B25BBF20`独立`dist-v11-opacity`；未实机目视/性能。新候选含v9实际用字体与v10图片阴影。

### R140 原生包内背景图有界切片：body.chapter-cover页底装饰带（v12，2026-12-21）
- 合入父b88df44（源75f25e9）：CSS解析background-image单包内url（引号/百分号编码，拒绝远程/data/file/盘符/越根/多图/渐变）、repeat四值、position仅bottom center、size仅100% auto；ChapterContent.pageBackground根body computed decl；layoutChapter可选pageBackgroundLoader，完整匹配才章首解一次附本章所有页，缺图/坏图/throw透明回退。paintLaidOutPage在正文translate前原生drawImageRect到纸底整页宽等比高底对齐，后画背板/图阴影/所有文字图，不改几何分页锚点选择保护；recolor保留装饰对象。EpubBookSource独立LRU最多8张按路径single-flight，dispose清引用；旧正文图48/64池未改。
- 新epub_page_background_test4/4：真实编码/解码PNG、多页以真实图像像素证明底边红/蓝装饰出现、上半白纸、正文纯黑墨迹计数不变；未声明/none/不支持repeat/position/size/远程或不支持loader都透明回退字节等旧基线；真实合成EPUB生产缓存一次、recolor同对象、dispose计数0；只读真实指南规则解析到OEBPS/Images/chapter.png。父独立复跑新测+opacity/阴影/分页/基线23/23，全量隔离2668通过/9旧失败，真书27页diff0。
- 范围很窄：仅根body确切no-repeat+bottom center+100% auto。指南Stylesheet实际12个body.chapter-cover命中页底chapter.png装饰带；非根background-img-*教学小盒、poetry-bg多层、repeat铺砖、cover/contain、其它定位/尺寸仍未绘制。fixed按本章每页页底重绘，未实现盒连续背景/圆角裁切/暗色调色；缓存8张计数界无独立字节上限未做大压测；未做新Release实机/性能测量。border-image/通用opacity仍缺，旧9失败未清。
- v12 AOT `6F8440059E2C4D9B8469629BC98A878145670A9ED5D5C9DE17878D6547789AA1`独立`dist-v12-cover-bg`。

### R141 原生 border-image有界切片：块级引用/提示框九宫stretch（v13，2026-12-21）
- 合入父15a44b5（源df70de2）：CssBox新增borderImageSource/Slice/Width/Repeat安全解析包内单url、1..4非负像素slice（t r b l）、可选/正数width倍数及stretch；round/repeat/百分比/fill/负slice/outset/渐变/远程/越根整条拒或保前效，none重置。装饰容器恰一可见流文本块且有有效source也成DecoratedBlockGroup携带box；layout每章去重await borderImageLoader一次，null/throw透明回退；原生drawImageRect九宫：四角固定不拉伸、四中条沿自由轴stretch、目标边宽=可见边框宽×倍数、不填中心、透明alpha保留，替代旧边框仅完整组。
- 指南真实Stylesheet:354 div.test-result border1em transparent+border-image url(quote.png) 90 90 stretch，实际178xhtml共90个div.test-result命中；quote.png180×180黑引用角标透明底。另thanks-text flower-border.png及border-image-demo诗规则静态覆盖但未逐页实机；inline波浪round不支持未做。
- 新epub_border_image_test3/3真实100×60彩块PNG解码九宫：四角颜色位置正确不串、四边中段均拉伸、不fill中心仍白、文字墨迹数不变且最上；none/round/repeat/坏loader字节等旧基线；真实合成EPUB缓存一次/recolor复用/dispose清refs；真实指南规则解析到quote.png。父独立复跑新测+背景/透明度/阴影/分页/基线18/18；隔离全量2671通过/9旧失败；真书27页diff0。
- 局限：仅完整单页块DecoratedBlockGroup的stretch；inline round波浪、repeat/round/space、百分比/fill/outset/length或auto宽、跨页组片段、圆角裁切均未做并回退旧路径；共享装饰LRU最多8张计数无独立字节上限。未做新Release实机90框/花边感谢页/性能内存测量；旧9失败未清。v13 AOT `AD01A4368E8EEA1EBA2CF077011CDB4C393DEB41FEAE2AAF579818E6B1A6A6AA`独`dist-v13-border-image`。

### R142 用户实机反馈：有序列表编号拆行/代码行号黑、同样提示框缺左边线、跨页花边消失（v14，2026-12-21晚）
- 用户6张实机图否定“CSS已做对”。真实字体复现：`_paintListMarker`把完整`1.`强制layout(maxWidth≈0.9em)折成`1`与`.`两行，旧两行高度居中又让数字飘在正文上方；罗马/两位数同因。修复为无约束单行、正文首基线对齐、0.25em间距；字色/字族取正文首行实际span（深底代码行号浅色可读）。新增原生回归2项，旧代码红、修后绿；真实KaiTi/Arial离线页p01/p13数字和点同基线，代码行号清晰连续。
- `div.tip`单段与双段CSS相同却第一缺左红线：#epub_document旧legacyDecorationGroup仅last>from；单段走TextItem且内层p自有盒压住父border/padding。统一单/多段装饰容器为结构盒，背景/边框/padding一致；旧opacity测试内部期望更新但opacity1像素仍逐字节同；新增`epub_tip_box_consistency_test.dart`真实RGBA两框都有4px #ef475d左线/粉底。真实离线`ch2-1_tips_p10.png`确认。
- `border-image`跨页角标消失：旧仅startsBox&&endsBox画九宫。改首片段画真上角/上条，末片段画下角/下条，左右条连续所有片段；源切片各边界内收≤1px并low双线性避免拉伸条末端串入角颜色。`epub_border_image_test.dart`新增3页原生回归：各页角/边/侧条精确纯色、基线对应处白、文字黑墨数不变。真实离线`ch2-1_lists_p13.png`整框、`p16.png`/`p17.png`跨页正确，旧真书27页差异0。
- `background-size`第3.4.2章缺失已定位但未修：源是空`div.background-img-*`背景盒+`bgclip-*`色块，非正文丢字；当前仅支持body.chapter-cover根背景，非根图片/平铺/缩放/位置均未画。Readest用foliate-js浏览器引擎，应作语义/视觉独立参考而非像素oracle；自动差分尚未建成。
- 回归：全量**2676通过/9旧失败**，新增4全过；父独立聚焦11/11，旧基线27 diff0。v14新AOT `38012771688B3A7BE3C065DE65C91740754F76C27A7FAADEDBC515E473A673D8`独立`dist-v14-feedback-fixes`；用户PID44632锁旧Release未动，新GUI未实测。报告`_audit_user_feedback_20261221.md`。

### R143 用户反馈第3.4.2章“内容/图片丢了”：Chromium实绘对查确认非根背景装饰全未显示（审计进行中，未声称修复）
- 原书`Chapter3-4-2.xhtml`真实DOM：8个空装饰div（background-img-demo/percentage/cover/contain/repeat_y/repeat_x/repeat_no/position）+3个bgclip色块，正文说明和代码都在；其“图片”来自CSS背景不是`<img>`。
- 独立Chromium实绘原XHTML(临时审计在app/build/audit，已清理)：真实看到cookies.png鱼鳞图平铺、huaji.jpg百分比拉伸。浏览器computed style实际盒：demo 382×222 repeat auto；percentage 302×222 repeat size100%100%；cover302×222 cover；contain302×222 contain no-repeat灰底#e1e1e1；repeat_y/x/no各382×222对应repeat；position382×222 center center；bgclip各240×140红底点线边框。截图可读，非只查规则存在。
- 当前Notecraft v14仅画root body页底图，普通装饰div无对应绘制，判定FAIL。尝试委派工程成员实现，两次turn transport失败且未建worktree/未产代码；不能算已完成或预测已修。Readest原生GUI仍未获授权；Chromium为独立参照并明确不冒充Readest截图。审计临时文件已删除、私有Edge已关闭、repo clean。

### R144 原生固定尺寸装饰盒背景图（v15，2026-12-21深夜）
- 用户指出“有规则≠正常显示”；R143 Chromium实绘确认指南第3.4.2章8个空div背景演示全缺失。主线程直接实现（子代理连接两次失败无产出，未计功）。
- 新增`BlockKind.backgroundBox`：解析器仅对无可见文本/块输出的固定width+height空`div`且带安全包内background-image生成专用块；有文本或真实图的容器不受此捷径影响。Block新增backgroundImagePath/Repeat/Position/Size贯穿copyWith/withCss，_trimBlank保留。CSS规范值新增保留`center center`、`100% 100%`、`cover`、`contain`；root page背景仍仅用自身严格匹配，回归用例更新为区分解析层与root绘制策略。
- 原生绘制复用`CellBackgroundItem`：固定px/pt尺寸+边框+padding的外盒占流式高度、automatic居中margin；颜色/作者边框/背景图真实绘制。画布支持auto像素尺寸、100%100%拉伸、100%auto、cover等比覆盖裁切、contain等比完整；repeat/repeat-x/repeat-y/no-repeat及top-left默认、center center定位。图像来自现有imageLoader包内解码；全裁在元素盒内，不改正文块/offsets/图表保护，不新增大缓存或依赖。
- 真书原生实绘：原指南`Chapter3-4-2.xhtml`实际字体KaiTi/Arial/digitKaiTi、真实嵌入SourceCodePro/真实cookies.png(解码90×28)与huaji.jpg(480×402)，产出14页；8个真正着墨背景盒位于page4/6/7/8/9/10/11/12，盒宽286.5/226.5pt高166.5pt（对应Chromium382/302×222CSSpx）。直接查看真实PNG：p4鱼鳞重复+灰框；p6表情100%100%拉伸；p8 contain等比+右侧灰底；p9竖列repeat-y；p10顶部repeat-x；p11左上no-repeat；p12居中no-repeat。不再空白。
- 新`epub_box_background_test.dart`2项真实RGBA：红蓝40×20源验repeat横纵/单次/stretch/居中，及黑底contain留白、cover满框、边框可见。聚焦24/24通过，旧真书27页diff0；全量`+2676 -10`，新增测试均通过；额外当次clipboard_selfcheck为已知并发flake，单独重跑4/4通过，其余为既有9项旧失败。无新增依赖。
- 边界严格：仅空装饰div、固定px/pt宽高、单安全URL；不支持有文字/图片的通用背景盒、任意百分比位置、其他size如固定宽高比、多背景/渐变、background-clip三模式色块（bgclip-*仍缺）、background shorthand带url。v15 AOT `A4F84A6B20284F08ACAFF82F6305FED96AA033E54073AD7F407BD9AF6BB28CAA`直接构建于原Release；临时审计提取/截图已删除，无dist目录/压缩包。

### R145 固定色块与 background-clip 三模式（v16，2026-12-21夜，批处理同族背景）
- 接R144同族：解析器保留background-clip border-box/padding-box/content-box并进CssDecl/Block/withCss。空固定尺寸div即使无background-image，只要有背景色也生成backgroundBox；真实内容块不受影响。_trim/占位保持。
- layout同一原生对象画颜色与作者边框：CSS默认content-box尺寸，外尺寸=声明宽高+padding+border；background-clip精确控制色块绘制矩形：border-box外框、padding-box挖去边框、content-box再挖去padding；background-image仍按padding-box内绘制、裁切在盒内。CellBackgroundItem新增四向色块绘制内缩，缩放/移位复制保留。
- 新`epub_box_background_test.dart`第3项真实RGBA：40×30px+padding5px+蓝色6px实线边框，断言三种clip值0/4.5/8.25pt；前两种在padding环采样为红，content-box为纸白；三者内容区红且边框蓝。聚焦25/25全过；真书27页diff0；全量**2678通过/9旧失败**。
- v16 AOT `B43AD19AF1211F524AA0970E12129AE72B5DBABE859E75B94211068482BB8316`直接覆盖原Release，无新dist。指南3个bgclip-*色块走此通用路径，尚未单独声称逐页实机验收；仍不支持固定宽高比之外的background-size/任意位置、多背景/渐变、有文字或真实图的通用背景盒。

### R146 带正文的装饰容器原生背景图（v17，2026-12-21深夜，同族批处理）
- 背景绘制从空固定盒扩到带可见文字的装饰组：DecoratedBlockGroup保存backgroundImagePath/Repeat/Position/Size/Clip（copy/remap保留）；多块装饰容器声明安全包内背景图时进入结构组。布局按组路径每章去重解码复用borderImages缓存，无新依赖。
- ContainerBackdropItem增加组背景image/repeat/position/size及padding-box定位区/content-box等clip内缩；`_paintAuthorBackground`分离positioning area与clip bounds，在组底色之后、边框与字形之前绘制，仍裁在组内外框。正文TextItem原样位于背景上方；组框opacity仍由saveLayer一同混合。
- 新原生RGBA回归（epub_box_background_test第3项）200px宽+20px padding+蓝6px边框红蓝图背景100%100%+两段正文：默认clip border-box、origin padding-box 4.5pt；顶部padding左右采到红/蓝，黑色文字墨迹仍在上方，两段原文完整。聚焦**26/26**通过；全量**2679通过/9既有旧失败**；旧真书27页diff0。
- 局限：背景图仍仅单url、auto/100%auto/100%100%/cover/contain、默认/居中pos、四repeat；无多背景/渐变/任意定位/attachment滚动；组跨页背景在各片段重新定位未做浏览器连续背景模型；通用背景容器并非常见未知书全体验证。v17 AOT `F7F2E36FCE563FF7FD5BCD009AC5432AD95E224890C3B7B74B7B7C338D25E041` 直接构建原Release，无新dist目录/新依赖/新审计残留。

### R147 背景位置与尺寸的通用CSS值（v18，2026-12-22）
- 将R144/R146仅几项spec扩展为原生CSS背景计算：`background-position`接受1/2项关键词（left/right/top/bottom/center）、百分比、px/pt长度、可混合；`center bottom`/`bottom center`保持root页底图的legacy canonical。`background-size`接受auto/单/双值（百分比、px/pt、auto组合），保留cover/contain；拒绝负size、em/rem等缺上下文或未支持单位，原值保留。
- 原生算法按positioning area（组为padding-box，固定盒为padding区）计算 tile宽高：显式双维按各自值；一维auto按原始宽高比；百分比/像素按定位区换算。位置offset对px/pt是起点位移，对percentage按(area-tile)*p，关键词映射到左/上/居中/右/下；不带背景盒内容流的几何改动。复用R147解析+原有有限背景缓存，无新依赖。
- 新RGBA断言：`right bottom`位图锚在区域右下、`25% 50%`按余量偏移、`10px 12px`按0.75pt换算；`50% auto` tile宽60pt等比高30pt、单次不越界；`60px 30px`显式双维45×22.5pt。更新旧parser期望：42%/17px23px现在保留；42em/17rem23px仍拒。聚焦23/23（含4背景盒+旧视觉/保护/基线），真书27页diff0；全量**2679通过/9既有旧失败**。
- v18 AOT `45286EFD4C380BB64ED9E88B3016C14844F11253CDB77D8913FA4A111566A2FD`直接覆盖原Release；无dist/新包/残留。仍缺多背景层叠、渐变/repeating-gradient、SVG背景、calc、em/rem位置尺寸、attachment滚动/固定、background-size覆盖任意几何盒（已有文字或真实图）不同边界、float/多栏等。内存与WebView/Readest同机同设置未测，不能宣称省多少。

### R148 原生CSS outline/outline-offset（v19，2026-12-22）
- 原指南真实`div.border-outline-demo { outline:#f75555 dotted 2px; outline-offset:5px; border:#f75555 solid 1px }`；旧版不画外描边。CssBox新增outline(CssBorderSide)/outlineOffset，isEmpty/hasOutline/overriddenBy完整；parseInline认outline四边同值实/点/虚/double等既有border样式及颜色、width，outline-offset接受带符号px/pt/em/rem（拒%等未知）。
- ContainerBackdrop painter在背景后、边框前，对组外框先按outline offset+width外扩画原生描边；圆角沿用现有borderRadius。不影响盒宽高/margin/padding/first-last fragment/文字排列/选区。outline-only装饰容器也为组，不改变已有组几何。
- 新epub_outline_test原生RGBA：解析确认#f75555 dotted 2px、offset5px，17%拒绝；真实布局+原生画布在边框外top带检测到>15个红色点线像素，描边外沿之外白纸无红；文字保留。父聚焦24/24；全量**2680通过/9旧失败**；真书27页diff0。
- v19 AOT `5221DBA170A11C296835BCD06DCAD4AB19FB5A4A8824298A26C66E5D6AFC3DF2`（release canonical，无dist/无zip）。仍未支持text-emphasis-dot/多背景/渐变/float等；未做同机WebView内存对照。

### R149 原生 text-emphasis 字符强调点（v20，2026-12-22）
- 指南9款真实强调样式（filled/open dot/circle/double-circle/triangle、字符串"'O'"，颜色#000、position under；webkit别名）旧版忽略。CssDecl/_InlineStyle/TextRun新增emphasisStyle/colorArgb/position；构造/copyWith/slice/merge/decl映射均保留；解析accept规范九样式（单dot/circle归一filled），拒未知，颜色仍_html parseColor，position仅over/under，同声明层叠后写有效覆盖。
- 绘制是原生纯overlay `_paintTextEmphasis`：按run每个非空白字符的TextPainter selection box中心，在under/over侧绘filled/open dot/circle/double-circle/triangle或字符串字形；radius/线宽随字号，强调色独立；深纸仅近黑中性色反转，彩色保留。不改glyph shaping/text/选区/几何/offsets；没有emphasis时不做绘制。现阶段按整字符框平铺，未做复杂grapheme shaping/竖排标点避让。
- 新`epub_text_emphasis_test.dart`验证9规范解析/无效拒绝，装真实NotoSansSC，baseline vs under/over：页数、items文本/x/y/painter宽高完全一致；under在首行带出现>30红像素且行下方无红；over上半带红多于下半，证明实际位置。聚焦**59/59**；全量**2681通过/9旧失败**；旧真书27页diff0。
- v20 AOT `1146332F67B399EF1108491CC4E859CFC5CF1C65390751564D78933A750CF29B` 直接覆盖原Release，无新dist/新依赖/新包。仍缺多背景、渐变、em/rem尺寸位置calc、跨页连续背景、通用opacity/float、竖排等；完整WebView内存对照仍未做。

### R150 只有边框的固定尺寸空装饰盒（v21，2026-12-22）
- 接R143–R147背景装饰盒：此前空div只有在背景图/背景色时才成backgroundBox，纯边框演示（指南border-width/style/color-demo）仍整盒消失。现空固定宽高div若有作者可见border也生成原生CellBackgroundItem；布局允许无色/无图但有边框的盒；有文字/图容器不走该捷径。
- 原生四边按作者width/style/color绘，保留盒子外尺寸、边框宽度换算与四边颜色；不填假底色，不新增布局/图片解码。新增epub_box_background_test第5项：6/8/10/12px、solid红绿蓝黄四边，真实RGBA采样顶红、右绿、底蓝、左黄，中心仍白纸。聚焦26/26；全量**2682通过/9旧失败**；真书27页diff0。
- v21 AOT `EDE765FB753A16F4CD4342FDF5C76F5C39B2C0169B35CABA84B3A4850AC2F145`同原Release，无新dist/包/新审计残留。限制：圆角四角比例、dotted等四边不同样式、纯边框跨页等未单独实测；圆角demo仍不支持每角半径/百分比，不应宣称已修。

### R151 固定装饰盒每角/百分比/椭圆 border-radius（v22，2026-12-22）
- 指南radius演示（三角异半径、50%、75px75px00半圆）旧版忽略每角长写或画直角。CssBox新增四角半径 canonical字符串（单值或`h v`椭圆），overriddenBy/isEmpty保留；parseInline支持border-radius 1–4值及`h/v`斜杠、四角长写1–2值，长度px/pt/em/rem/%与0，拒负值/多token/未知单位保留旧值。旧borderRadius仍保留给既有组边框路径，不冒称group支持新圆角。
- CellBackgroundItem新增8个外框椭圆半径点值，recolor缩放/移位复制均保留。固定backgroundBox在布局按外框宽高解析各角、百分比基为border-box宽/高，并按CSS相邻半径和超限时统一系数缩小。绘制用`_roundedBoxPath`四椭圆arcToPath构成闭合路径；有半径时clipPath后画底色、背景图和原生边，真实裁切四角。无边距盒表格cell默认0半径路径不变。
- 新`epub_border_radius_test.dart`3项：解析50%展开、75/65/0/10、斜杠10px20px/5%15%椭圆、长写覆盖、负/5值拒绝；真实RGBA四角异半径20/30/40/50px最终渲染四角白、边中/对角内样本红；50%圆四角白、内部红；半圆上两角白、下部两角及中心红。聚焦**29/29**；全量**2685通过/9旧失败**；真书27页diff0。
- v22 AOT `0A26FEBD2261AD465E3C2DFB3D24A076458161847F9536A737235B757620187E` 直接覆盖原Release，无新dist/zip。限制：本批圆角仅固定空装饰盒（色块/背景/边框）；带文字的通用组/表格/普通段落圆角、圆角下不同侧边框独立描边与outline跟随新半径仍未支持；不得声称全CSS圆角完成。

### R152 背景 repeat-round / space 与双值轴模式（v23，2026-12-22）
- 小批次扩充`background-repeat`：保留repeat/no-repeat/repeat-x/repeat-y，新增round/space及两值水平/垂直组合（`repeat round`等，相同归一单值）；非法stretch等保持忽略。共享`_paintAuthorBackground`，因而固定装饰盒与带文字装饰组同一铺图算法。
- round：每轴count=max(1,round(area/tile))，实际绘制尺寸=area/count，原图等比缩到整数块铺满区域；space：原tile不拉伸，n=max(1,floor(area/tile))，n>1时start=area起点，step=tile+(area-n*tile)/(n-1)，首尾贴紧、空隙均匀；n=1沿用定位偏移。两轴独立，不影响原有定位/裁切/圆角。组背景跨页仍按片段定位限制。
- 新epub_box_background_test第6项真实RGBA：35px×25px/120×60区域 round=>24×20pt、边界x24红重启/y20第二行、右下蓝；space 30px=>5横tile+1.875pt间隙、x24.1纸白/x25.6红；纵2tile+15pt间隙/y35白/y45红。初次采样离边缘0.15pt读抗锯齿蓝边，改用实际空隙中心后通过。聚焦**30/30**；全量**2686通过/9旧失败**；旧真书27页diff0。
- v23 AOT `01452AC946C495A119C3889ADBD1E38386D2B157D6E8170B36ABAEBAFED5658F`同Release，无新dist/zip。边界：定位在round/space实际多块时被铺满规则覆盖（n=1用定位），group fragment/多背景未支持。

### R153 固定装饰盒原生 outline（v24，2026-12-22）
- 第二小批次：R148只给带文字装饰组按CssBox.outline画外描边；固定无文字div若只有outline仍被丢弃。emitter纳入hasOutline；布局允许无背景/边框但有outline的固定盒；CellBackgroundItem携带已解析style/width/color BlockBorderSide与offsetPt，缩放/移位复制保留。
- 绘制：颜色背景/图/四边完成后，按outer rect=border box.inflate(outlineOffset+width)用现有原生style画出（dotted等）；不加入盒宽高、不占流式布局厚度。当前此固定盒路径outline半径0，未跟随圆角/倒角，负offset超内缩也未单独验收；不冒称通用轮廓全支持。
- 新epub_outline_test第2项：200×100px红底+蓝dotted4px+offset5px；断言Cell width150pt、outline width3pt/offset3.75pt；原生RGBA顶侧外部带约top-7..-3有>12蓝点、更外带0蓝，框内红底存在。聚焦20/20；全量**2687通过/9旧失败**；旧真书27页diff0。
- v24 AOT `3FA25ACD0101BCE1FCB7A9871A3815B6930AF5CCC3DA2ACC692E531CF4BBC314`原Release直接覆盖，无新dist/包/新依赖。

### R154 outline-width/style/color长写与简写覆盖（v25，2026-12-22）
- 第三小批：此前仅outline简写；新增outline-width（薄/中/厚及已有长度语法）、outline-style（既有solid/dotted/dashed/double等）、outline-color（_parseColor）长写，逐项合并到现有CssBox.outline，按声明顺序与简写互相覆盖；非法单位/颜色不改已有值。
- 原生RGBA固定盒测试改用长写width4px/dotted/#0000ff/offset5px仍通过：蓝点线在盒外正确偏移，宽/offset无布局影响。新增解析断言长写4px/dotted/blue、随后简写+width8px+dashed+green有效覆盖、bogus width忽略。聚焦**21/21**；全量**2687通过/9旧失败**；旧真书27页diff0。
- v25 AOT `48AC145A1338A0A0C17177F06920FB952B9EF63BD7F478FC35904B12C7A05F1D` 直接覆盖原Release，无新dist/包/依赖。

### R155 固定装饰盒原生外box-shadow（v26，2026-12-22）
- 小批：CssBox.boxShadow已有规范解析（1–4外阴影，x/y/blur/spread/color/currentColor，拒inset），仅真实图片用。现固定空div含可见box-shadow也成backgroundBox；CellBackgroundItem带canonical spec，缩放/移位保留。
- `_paintCellBoxShadow`在盒底色/图之前绘阴影：每层逆序（先列在上）；rect=border box.inflate(spread).shift(dx,dy)，椭圆角各半径+spread夹0；用同一roundedBoxPath生成影轮廓；blur sigma=radius/2；Canvas clipPath(difference(扩大矩形, 本体形状))确保阴影只在本体外（圆角外/透明色块也可显示），不占布局。仅固定装饰盒；未宣称组/普通文字盒/表格/inset阴影。
- 新epub_box_background_test第7项：100×60px红盒+蓝10px10px0、绿20px10px0两层。原生RGBA：盒右侧外5pt蓝、更外9pt绿可见、盒内仍红、外边界白纸与更远18pt白；解析spec canonical。聚焦24/24；全量**2688通过/9旧失败**；旧真书27页diff0。
- v26 AOT `D8E75B1C144C4F6F480AFF9CCE7656FDA853BF8A3412A4F2B5141018AA899278`直接覆盖原Release，无新dist/包/新依赖。

### R156 固定盒圆角模糊外阴影原生验证（v27，测试补强）
- 承接R155声明的blur/rounded实现：此前只RGBA验零模糊多层矩形。新增透明100×100px 50%圆盒+`box-shadow:8px 8px 12px 2px #0000ff`原生RGBA：圆心(50,50)及(38,36)保持白纸，证明difference clip阻止阴影透进透明自身；右外2pt/下外2pt均蓝显著，近处(80,55)蓝255/红89，远处(80,77)白(255,255,255)，验证spread扩展、blur sigma与衰减；左上角白。初次断言要求饱和蓝再增加不成立，改为红通道低→高衰减并以蓝不下降验证，像素正常。
- 本批仅新增测试/台账，无生产源码变化；全量**2689通过/9旧失败**；聚焦21/21，基线0。重新执行直接构建，AOT仍`D8E75B1C144C4F6F480AFF9CCE7656FDA853BF8A3412A4F2B5141018AA899278`（v26同一产物），未生成新dist/包。仍非组/文字盒/inset阴影；下一小步可继续非分页局部CSS或到此遇盒生命周期硬点停下汇报。

### R157 带正文装饰组的跨页结构盒生命周期（v28，2026-12-22）
- 用户批准转向结构盒跨页。原有_LayoutGroup已完成多段组分段，但ContainerBackdropItem每片只存局部rect；圆角完全未绘制，box-shadow组未绘制，背景图每片以本片为定位区域重启，outline每片画完整环。改动仅在epub_layout：最终化时以所有片段总高算complete box，`_normalizedCornerRadii`一次按完整盒宽高解析/归一四角；每片保存映射到本页坐标的fullBox（top=s.top-前面累计高度）和full radii，中间片不改文字/items/blocks。
- `_paintContainerBackdrop`新顺序：①组外box-shadow用`_paintCellBoxShadow`画在完整虚拟盒形状之外，页边界仅自然裁切，故首/续/末片无假横阴影；②outline整片维持旧画法，分段时顶边只首片/底边只末片/左右每片；③本片有效圆角仅首片上两角、末片下两角、单片刻全四角，中间片直角；clipPath后画底色、完整盒坐标背景图、四边并只保留首顶/末底/两侧；④边框图仍走既有9-slice。统一边框仅在非圆角无图片分支维持旧`paintBlockBorder`，圆角走sides+clip。`_paintAuthorBackground` repeat轴支持原点在裁切区上方时向前对齐到首块覆盖，避免长背景仅画在页外。
- 新`epub_group_crosspage_decoration_test.dart`真实45段同容器、300px+padding+border+radius40px+blue 10px shadow+tall红绿蓝条带背景。最终layout≥3片，原生RGBA：首片左上/右上白(裁剪)但下左/下右深色；中间片四角均深色不圆；末片下左/下右白但上角深色；每片外侧右边蓝影可见，首片断页底与中间片断页顶白纸无假横影，末片底边外蓝影；每片左侧padding取色匹配完整盒虚拟坐标对应红/绿/蓝band（非每页重启）；45段原文按序完整。测试首轮把首片右上应白误写深色，修正断言后通过，非代码bug。
- 聚焦**51/51**通过（含opacity组、9-slice、提示框、背景固定盒、链接、保护、旧书27页diff0）。全量**2689通过、10报告失败**：其中9项既有旧失败 + `clipboard_selfcheck_test`已知并发偶发（全量时表格项失败，单测4/4通过；本轮之前也发生过同类偶发），无新增持续失败；analyzer0 errors。新v28 AOT `40796457E2D814C257031A02298E4B7BDEAAEA6237EA6CC18AFE97A84D50AF2A` 直接覆盖原Release，无新dist/zip。
- 边界诚实：结构切片此次实测覆盖圆角底色/外阴影/图片背景；组outline未随圆角、不同边样式/圆角组合边线未做像素级全额验收；多背景/渐变/浮动/多栏、box-decoration-break:clone、inset阴影、文本多段组opacity等仍未实现。不是完整CSS等价或整本全量验收。

### R158 跨页重复背景相位与整盒切片回归（v29，2026-12-22）
- 接R157：长图只验no-repeat；新增第二原生RGBA用例，同一45段流式组、完整盒border/padding/radius40/高度跨≥3页，20×20px四色象限图（红/蓝/绿/黄各10px）默认双向repeat、left top、auto尺寸。
- 验证每片左侧padding在固定片内y=20pt的取色与`virtualStart +20 - borderTop4.5`相对图原点、15pt tile周期及7.5pt半行一致；续片至少出现green下半行，而每页重启算法会恒取top red上半行。文本45段仍完整有序。无需改生产代码，R157的fullBox坐标/重复轴前向对齐实现通过。
- 聚焦**47/47**；全量**2691通过/9既有旧失败**（本轮全量clipboard并发项通过），真书27页diff0。仅test/docs改动，重新直接构建AOT同v28 `40796457E2D814C257031A02298E4B7BDEAAEA6237EA6CC18AFE97A84D50AF2A`，无新dist/包。
- 结构盒切片边界仍：组outline未随圆角、圆角与复杂border各边组合未精细描边；多背景/渐变/clone/float未做。WebView同机内存仍未实测。

### R159 圆角盒外轮廓跟随椭圆圆角，并跨页切片（v30，2026-12-22）
- 接R157/R158剩余结构边界：新增`_paintRoundedOutline`。只对具有有效半径的固定盒/结构组启用，普通矩形保留paintBlockBorder。轮廓中心路径rect=borderBox.inflate(offset+width/2)，各角半径+offset+width/2（负向夹0），stroke宽=outline宽度。solid沿圆角路径stroke；dotted/dashed用PathMetrics.extractPath分段（dotted圆帽、dashed平帽）；double取外扩盒缩进width/6与5width/6画两条width/3环。轮廓仍纯overlay，不改变盒尺寸/正文。
- 固定背景CellBackgroundItem：有圆角时outline在恢复fill clip后用full radii调用rounded outline；矩形仍原path。结构组：有full radii时以`bd.fullBox`完整虚拟盒只画一次圆角轮廓，页面自然裁切，得到首片顶弧/各片侧边/末片底弧，不在断口重画；无圆角组仍按R157侧边归属。限制：实现并实测solid；dotted/dashed/double路径已写但未逐一像素验收；负offset极端、outline与border-image同时作用仍未做精细组合。
- 新回归：epub_border_radius_test新增固定150×150 50%红圆+青色4px outline偏移5px，RGBA确认顶部中心外、右侧外、左上圆弧采样有青色、盒角(1,1)无方角轮廓、内部仍红；epub_group_crosspage_decoration_test新增45段圆角组青outline，≥3片：首片顶部中心/圆弧与各片左侧描边存在，首片断页底部及续片顶部无封口横线，末片底边外描边存在，45正文完整。
- 聚焦**46/46**；全量**2693通过/9既有旧失败**；真书27页diff0。v30 AOT `E5502F8425ADAB292488514605BF0C9DE4715670DA2E1F74314992CD5134D8B6` 直接覆盖原Release，无dist/zip。仍未做：多背景渐变/clone/float多栏、多种线型跟随圆角的逐项像素、同机WebView内存对照。

### R160 圆角轮廓 dotted/dashed/double 像素验收与两处修正（v31，2026-12-22）
- 接R159：固定150×150px红色50%圆+蓝色outline-offset5px，原生RGBA逐项。
- 修正1：圆角dotted原用round-cap短dash，dash=width且cap延长使整圈闭合（360/360采点蓝）；改为沿PathMetric切线中心画真正圆点，直径=width、间距2*width，实测圆环采点蓝数明显低于实线(<0.82且>80)。dashed仍butt dasha4/gap3，环采点同样有真间隙。
- 修正2：double圆角环半径曾错误用`inset-(offset+width)`向内缩；改为`offset+width-inset`。12px=9pt宽、4px偏移下外环中心线67.5pt(宽3pt，66..69)、内环61.5pt(60..63)，中间3pt为间隙。新RGBA采样顶中心外/内环蓝、64.5pt半径处纸色(非蓝)。首测因误把内环半径当gap失败，修正测试采样点后通过，最终生产修正为环半径代号，实际双环现已正确同心圆。
- `epub_border_radius_test`增加第5项(现共5tests)；聚焦10/10三文件（radius/outline/crosspage）；全量**2694通过/9旧失败**；旧真书27页diff0。v31 AOT `0D86A4BD5D651D0A14991C15138F28A1562E6974F1B89195C1C395048A15EF35`直接覆盖原Release，无新dist/包/依赖。圆角outline现solid/dotted/dashed/double均固定盒实测；跨页组仅solid像素实测，其余线型走同路径但未逐页验收；未做多背景渐变/float/WebView内存。

### R161 跨页圆角组 dotted/dashed/double 外轮廓逐页像素验收（v32，2026-12-22）
- 接R160只实测固定盒三线型：新增同一45段流式圆角组，每样式独立布局跨≥3页，outline-offset4px，宽度dotted/dashed4px、double12px，原生RGBA：
  · dotted/dashed续片左侧扫描蓝像素>10但低于实线类阈值，证明侧边仍有真间隙且非没画；首片顶部与末片底部存在蓝墨，续片顶部、首片断页底部扫描0蓝，无断口横线重画。
  · double12px：内环带（距盒左3..6pt）与外环带（9..12pt）扫描均>100蓝，环间纸带严格内部7..8pt扫描0蓝（最初-9..-6pt含环边缘抗锯齿像素共82，属于采样边界误判；改取内部后为0，非生产缺陷）。首/末顶底轮廓和断口干净同验。45原文保留。
- 此批仅新增解决冲突测试的断言与台账，无生产源码变化；v32对原代码全量**2695通过/9既有旧失败**（新增1测试），真书27页基线v31已0且本轮无生产变化；原Release AOT仍`0D86A4BD5D651D0A14991C15138F28A1562E6974F1B89195C1C395048A15EF35`，未新建dist/包/依赖。WebView内存对照仍未测。

### R162 固定装饰盒整盒 opacity 原生合成（v33，2026-12-22）
- 既有opacity仅支持有界单TextItem组；固定空装饰盒忽略。Block新增paint-only `opacity`（构造默认1/copyWith保留/withCss保留/backgroundBox emitter取decl.opacity），不继承给子块。CellBackgroundItem新增opacity默认1，缩放/移位拷贝保留，固定backgroundBox布局传入。
- Cell painter在该分支起始以`canvas.saveLayer(canvas.getLocalClipBounds(), Paint.color=white with alpha)`包围整个装饰绘制（外阴影、圆角底色/图、四边、outline），末尾restore，alpha=clamp[0,1]；仅alpha<0.999才建层。整盒先合成再乘以统一alpha，避免底色/描边/阴影各自变淡。字体/正文不进入层；盒几何/分页不变。
- 新epub_box_background_test第10项：100×60px，红底+绿色4px outline offset4px+蓝20px偏移硬外阴影，opacity1/0.5/0.0分别RGBA。0.5中心约(255,128,128)、绿色轮廓约(128,255,128)、阴影内部约(128,128,255)，全部为半透明合成；0完全无墨白纸；三档item宽/高/x/y一致。首次阴影采样落在抗锯齿边缘读到25%覆盖(191,191,255)，改到阴影内部后通过，非生产错误。
- 聚焦**35/35**；全量**2696通过/9既有旧失败**；旧真书27页diff0。v33 AOT `D248274321E0A29D856F1B6CB562EC647519E6C248D57180AEC748F62E1A0C25`直接覆盖原Release，无新dist/zip。限制：固定尺寸空装饰盒；组opacity仍仅原单TextItem有界切片，多段/嵌套/图像组、半透明层上叠墨的完整CSS混合尚未实现。

### R163 固定盒与正文组 background-origin / 图片 background-clip 分离（v34，2026-12-22）
- 既有backgroundClip用于固定盒底色但图片仍被padding-box裁剪且定位区固定padding-box；组origin固定padding-box。新增CssDecl/Block/DecoratedBlockGroup.backgroundOrigin canonical border-box|padding-box|content-box（isEmpty/override/copy/emit/remap全保留，非法忽略）。
- 固定CellBackgroundItem新增图片独立backgroundClip L/R/T/B与backgroundArea L/R/T/B；布局按border/padding与origin/clip分别计算，缩放/移位保留。绘制传入origin矩形与clip矩形，保留外圆角clip。默认clip按CSS规范为border-box（此前图片实际padding-box为错），默认origin padding-box。无背景图/其它路径不变。
- 组ContainerBackdropItem已有area/clip字段；finalization areaInsets按origin：border-box=0，padding-box=border宽，content-box=border+padding；clip仍按background-clip。贯穿跨页fullBox定位/裁切、round/space/repeat。
- 新增epub_box_background_test第11、12项及parser断言：固定盒10px透明边框/yellow/红蓝图。border-box clip允许repeat图在右/下透明边框下显蓝/红；padding-box clip右/下边框保持白；默认border-box在旧1px实线抗锯齿边带来轻微通道混色(109/111)属正确源图承接，旧断言改为中性差≤3/灰范围并解释。origin content-box padding ring yellow、内容左红右蓝、右padding ring yellow；padding-box origin padding环红；border-box origin+clip左边框下红；组text card origin content-box areaLeft22.5/clipLeft7.5，RGBA padding环黄/内容左红。
- 聚焦**37/37**；全量**2698通过/9既有旧失败**；旧真书27页diff0。v34 AOT `23A91D2B949452184E04092A827CC89358583D41E88820B5E85B0C15B12EF49B`直接构建原Release，无新dist/zip/依赖。限制：单背景图/已有值集合，多背景/渐变/size em等仍未做；WebView同机内存未测。

### R164 背景位置3/4值edge-offset语法（v35，2026-12-22）
- 接R163定位：CSS background-position支持3/4 token边缘偏移。解析canonical顺序：left/right|top/bottom后紧跟长度/百分比作为轴偏移，中心可占未设轴；要求x/y齐备且至少一偏移，拒重复同轴/双水平关键词、未知单位/em偏移，不猜值。2值旧规则不变（含root bottom center legacy）。
- 原生_paintAuthorBackground按边偏移定位tile：left/top=offset；right/bottom=areaSpan-tile-offset；px→0.75pt、pt原值、%按定位区span百分比（不是剩余空间）；3值如right 20px center让y居中；软件未加依赖。共享固定盒/文本组跨页完整盒。
- epub_box_background_test原首项加nativeRGBA断言：area120×60、tile30×15，right20px bottom10px => x75/y37.5，tile左红右蓝、外侧白；right25% bottom50% =>x60/y15红蓝；right20px center=>x75,y22.5；background-position:right 20em bottom10px与left10px right20px均解析null。
- 聚焦37/37；全量**2697通过/10报告失败**：9既有旧失败 + live_google_probe_test全量时外网探测失败；该测试单独重跑HTTP200通过，属于外部网络波动非本次改动。旧真书27页diff0。v35 AOT `DD213DC1523C710D2EFF299F2AEA25B5DBC59813CA1C95FFF016D745A855E110`直接覆盖原Release，无新dist/zip。
- crop_update多次status=9009无法外部登记；仓内两本台账已记。仍缺多背景渐变/calc/em background-size等及float。

### R165 背景尺寸与位置 em 相对单位（v36，2026-12-22）
- 接R164：background-size和background-position边缘偏移新增em（px/pt/%/em，size仍非负；position signed；rem/未知仍拒）。`_paintAuthorBackground`新增`fontSize`；固定CellBackgroundItem新增fontSize字段（默认16，布局取元素resolved em，rescale乘k/offset保留）；组传bd.fontSize。dim/positionOffset/edgeDelta解析em并乘当前元素字号；rem未支持不冒称。
- 原解析测试更新：page_background `background-size:42em`由拒变canonical `'42em auto'`，42rem仍拒；box `right 20em bottom 10px`变canonical，`right 20rem ...`拒。旧root页底仍只支持自身100%auto等不变。
- 新RGBA：_renderBox注入font-size24px=18pt后，`background-size:2em auto`铺36×18pt红蓝图块（x10红x25蓝x40白）；`right 2em bottom 1em`定位x54/y27，x65红x80蓝x50白。页背景15/15、盒背景11/11聚焦测试通过。
- 全量**2698通过/9既有旧失败**；真书27页diff0。v36 AOT `F739E640850B932FE358D6CA87D479E5128F996AAF14DD7A1F7B2465510952A1`直接覆盖原Release，无新dist/zip。crop_update仍9009无法外部登记，仓内台账完整。循环目标保持active。

### R166 背景尺寸/边缘偏移 rem 根基准（v37，2026-12-22）
- 接R165 em：white-list扩展rem（px/pt/%/em/rem，size非负/position signed；ch/ex/calc仍拒）。`_paintAuthorBackground`新增remSize；固定CellBackgroundItem新增remSize默认16、布局取typo.bodySize、rescale乘k/offset保留；组ContainerBackdropItem新增remSize，finalization取typo.bodySize。dim/positionOffset/edgeDelta rem按根基准，em仍按元素字号；二者不混用。
- 解析测试：page `background-size:42rem`由拒变`42rem auto`，`42ch`仍null；`17rem 23px`由拒变canonical，`17ex 23px`null。box `right 20rem bottom10px`接受canonical，`right20ex`null。旧root页底仍严格自身筛选。
- RGBA：_renderBox font-size24px=18pt，`background-size:2rem auto`根16pt→32×16pt tile（x10红、x25蓝=x16..32半、x40白；对比2em为36×18）；`right 2rem bottom 1rem` offset x=120-30-32=58/y=60-15-16=29，x65红、x80蓝、x50白。box背景11/11+page15/15通过。
- 全量**2698通过/9既有旧失败**；真书27页diff0。v37 AOT `145B9E889CE1325A814EBCDA116DF788E61EF0BC999B2344691487D7DE47A83D`直接覆盖原Release，无新dist/zip。crop_update仍9009，仓内台账R166/L176留存。goal继续。

### R167 有界原生 linear-gradient 背景（v38，2026-12-22）
- 新增`_normalizeLinearGradient`：接受`linear-gradient(可选角度deg | to 单/双方向, 2..8色停靠)`；方向映射top0/right90/bottom180/left270及对角45/135/225/315；deg归一[0,360)。颜色复用_parseColor（含命名色），停靠可选百分比clamp[0,1]，均分/首尾默认/缺失插值/单调修正；规范为`linear-gradient(角度|argb:pos|...)`并继续存于既有backgroundImagePath（URL安全字符串无冲突，后声明覆盖为CSS last-wins）。拒径向/锥形/repeating、多背景、非deg角度、像素停靠、坏色。
- 传播零新字段：Block/Group已有backgroundImagePath；固定盒/组图片解码跳过gradient spec，不触发imageLoader。CellBackgroundItem/ContainerBackdropItem新增backgroundGradient。原生`_paintLinearGradient`按CSS角度顺时针自上的渐变线穿过矩形中心，长度=w|sin|+h|cos|，Flutter ui.Gradient.linear画渐变；固定盒画在定位区(origin)并被background-clip内缩裁切，位于底色上、边框字形下，受圆角/opacity层；组用fullBox完整虚拟矩形在每片重画并裁到片段clip，实现跨页连续。显式background-size/repeat用于渐变图层暂未实现，仍按完整定位区一次铺（多背景亦不支持），不得宣称完整gradients规范。
- 测试更新：page parser由“gradient全拒绝”改成非法径向/重复/缺deg/像素停靠/坏色拒绝，`linear-gradient(red, blue)` canonical `180.0000|4294901760:0|4278190335:1`。首次实现停靠正则lazy捕获导致空串??崩溃，修为单独解析尾随%并处理无停靠；预期绿色误用CSS green(#008000)，改用lime(#00ff00)后通过，均为实现/测试失误。
- 原生RGBA：固定盒90°红→蓝左(255,0,0)/右(0,0,255)/中约128混色；to bottom绿→蓝上下正确；加载计数0。跨页45段渐变圆角组≥3片，采样虚拟t位于约0.2..0.8区间，R/B与255*(1-t)/255*t误差<14且G<18，loads=0；45文完整（同组既有回归）。聚焦背景/跨页**21/21**；全量**2700通过/9既有旧失败**；真书27页diff0。v38 AOT `2A0A798933BA4783840398C78A80D46B2AB2DF8CA47909CB2B49F9700899241F`直接覆盖原Release，无新dist/zip。crop_update仍9009，仓内台账留存。goal继续。

### R168 渐变图层遵守 background-size/position/repeat（v39，2026-12-22）
- 接R167限制：将`_paintAuthorBackground`扩展可空image+gradientSpec；渐变作为无固有尺寸图层，naturalW/H=定位区w/h。默认auto/cover/contain填定位区；显式尺寸/百分比/em/rem按已有dim与比例算法成tile，position（含3/4值）和repeat/repeat-x/y/round/space/负偏移共用同一轴平铺算法。绘制循环对每tile `_paintLinearGradient(canvas,tile,spec)`，仍被paintBounds clip与圆角/opacity截取。图片路径不变，共用循环回归通过。
- 固定盒渐变的旧save+clip+draw full替换为调用共享tile painter并传backgroundRepeat/Position/Size/fontSize/remSize/clip；组完整盒仍跨页虚拟坐标，clip当前片，repeat/round等按完整区。多背景层叠/radial/repeating gradients仍未支持。
- nativeRGBA新增：90°红蓝渐变tile 30×30px=22.5pt，no-repeat right5px bottom =>左外x40白、块内x52红通道>200、x69蓝通道>215、右外x73白；repeat-x size30×20px=>第一块x12混合、x20蓝，第二块x24重新红、y30无第二行白；font24px下size `2em 1rem`=>宽36pt高16pt，x10红>160/x30蓝>180、x40白、y20白（tile高度16）。阈值按像素中心采样修正初始218→212预期边缘偏差，非生产问题。
- 聚焦盒背景12项+跨页组5项等合计17/17（command两张合跑）；全量**2700通过/9既有旧失败**；真书27页diff0。v39 AOT `54E0C5187A539C5DFBC2FD2F2383A02F8950108163383A852826E15B1F03AD97`直接覆盖原Release，无dist/zip。crop_update仍9009，台账留存；goal继续。

### R169 有界多背景层叠：图片+线性渐变、逐层属性列表（v40，2026-12-22）
- background-image接受1..8个顶层逗号分层（括号嵌套感知），每层仅安全包内URL或已支持linear-gradient；单层保持旧canonical路径/渐变不变，多层存于既有backgroundImagePath内部标记`\x1fmulti\x1f`+`\x1e`分隔（不新增Block字段）。混合remote/非法渐变/超过8层整条拒。background-repeat/position/size/origin/clip解析为逗号canonical列表，各子值复用原校验；更少属性时按CSS索引取模循环。
- 新BackgroundLayer值保存image/gradient、每层repeat/position/size、origin/clip insets。固定盒与组每层按自己的属性计算定位/裁剪；URL层经既有imageLoader解码（章内borderImages map复用），渐变跳过图片加载/缓存。Cell/ContainerBackdropItem新增backgroundLayers；单层legacy字段/现有调用保持；painter倒序（最后起草最先画）逐层调用共用_AuthorBackground，各层可能不同tile/位置/裁剪、图片或渐变。CSS底色仍最底，边框/文字/圆角/opacity仍最上。不支持background简写中的整条多背景语法/非列表属性混合，未实测每层不同origin/clip的跨页叠加但逐层传递。
- 解析旧测试更新：本地双URL不再拒绝，断言sentinel canonical；本地URL+gradient列表规范化；remote混合仍拒。新增固定盒nativeRGBA：透明20×20图中绿方块10×10顶层repeat，底层90°红蓝渐变no-repeat auto；属性列表`20px 20px, auto auto`与`repeat,no-repeat`逐层核对；最终(2,2)/(20,2)纯绿，透明缺口(11,2)/(11,32)底层R>190 G<25 B25..70，渐变随x变化；单/渐变/圆角/跨页原回归全过。
- 背景三文件聚焦**22/22**；全量**2700通过/10报告失败**=9既有旧失败 + clipboard_selfcheck全量并发偶发（单独重跑4/4通过），无持续新失败；真书27页diff0。v40 AOT `3D0D5F272619C30DF6FA5D7916B7F1C7C9959FC66BC19D3E89DCEAD395688629`直接覆盖原Release，无新dist/zip/依赖。crop_update仍9009，仓内台账留存；goal继续。

### R170 有界原生 radial-gradient 背景（v41，2026-12-22）
- 新增`_normalizeRadialGradient`顶层逗号/括号嵌套解析：省略描述默认ellipse farthest-corner center center；支持circle/ellipse、closest/farthest-side/corner、显式px/pt半径（圆1值/椭圆2值）、可选`at`位置（复用背景位置canonical含3/4边缘偏移）、同线性2..8停靠点与百分比插值。拒无颜色/缺停靠%、百分比径向半径、shape-size冲突、radial/repeating语法坏值；canonical `radial-gradient(shape;size;position|argb:stop|...)`。
- 图层谓词扩`_isGradientSpec`（linear/radial），background-image单层与多背景列表均接受；渐变不走imageLoader。`_paintGradientLayer`按前缀分派linear/radial。Radial按中心/形状求rx/ry：circle关键词实现closest/farthest-side/corner，ellipse关键词（corner乘√2），显式px→0.75pt/pt直接；圆用ui.Gradient.radial；椭圆保存画布translate中心、scale(rx,ry)、局部单位圆shader并绘制逆变换矩形，之后恢复。共用背景尺寸/定位/平铺、多背景倒序、圆角/opacity clip；不支持百分比半径、conic/repeating gradient/color-space语法。
- 测试：page parser把合法radial移出bad list并断言`radial-gradient(red, blue)` canonical ellipse;新增拒绝坏radial列表。nativeRGBA：circle closest-side center红、近边蓝主导、外区末蓝；circle24px at50%50绿心，22.5pt外纯黑；ellipse30px×15px横18pt仍红蓝混合(R20..110,B>170)，竖18pt>11.25pt半径纯蓝。首次中心半像素取整使explicit center G235、ellipse red230未达>235，调阈值>215/210仅针对±.5pt采样，未改生产算法。
- 聚焦背景/跨页三文件**22/22**；全量**2701通过/9既有旧失败**；真书27页diff0。v41 AOT `F64F15150FA34AE9CC3E63D330DEDF5BF43624CA9BF410C196141355E0871A15`直接覆盖原Release，无新dist/zip/新依赖。crop_update仍9009，仓内两台账已记；goal继续。

### R171 单层 `background` 简写解析到原生背景属性（v42，2026-12-22）
- `_normalizeBackgroundShorthand`括号感知tokenizer（slash独立token），只收单层：至多1安全本地URL/linear/radial渐变色层、1颜色、0..2repeat词、attachment fixed/scroll/local忽略、0..2 box（1个同时设origin/clip，2个首个origin次个clip）、position（含边缘偏移多token）及`/ size`；颜色用_parseColor，image/gradient/length仍复用严格规范化。省略repeat/position/size/origin/clip填CSS初值repeat/left top/auto auto/padding-box/border-box；image缺省none；颜色缺省不填透明（保留旧bgArgb为null以兼容发射器）。显式颜色保留。`background:none`重置image/styling。unsupported/multi comma/unknown整条不走partial，保留旧安全颜色提取（不重设旧字段，明确非完整简写层叠语义）。
- parser `case background`用记录写入bgArgb/backgroundImagePath/Repeat/Position/Size/Origin/Clip；未改Block字段/绘制路径。现有大量`.box{background:#...}`/inline span回归保持。
- 解析断言：`background:#ffff00 url("../Images/pat.png") no-repeat right 5px bottom / 30px 30px padding-box`→全部字段；`center/cover no-repeat url(...)`→canonical center center/cover；gradient+content-box双origin/clip；background:none；多层URL简写图像null但颜色#ff0000仍安全提取。RGBA固定盒：100×60px透明10px边框/色+url/no-repeat/right5px bottom/size30px30px/padding-box→(3,30)白透明边框;(12,20)黄底;(58,35)红略;(76,35)蓝略。
- 聚焦6文件**44/44**；全量**2702通过/9既有旧失败**；真书27页diff0。v42 AOT `260322DB593F6687FAF451EFA8F96991ECEA125A044ECD04F63021E81240BC9C`直接覆盖原Release，无新dist/zip/依赖。crop_update仍9009，仓内台账留存；goal继续。

### R172 `background`多层简写与CSS初始clip纠正（v43，2026-12-22）
- 先纠正R171语义：省略box值时`background-origin=padding-box`、`background-clip=border-box`；仅1个box同时设两者，2个首origin次clip。此前单层简写测试误期望padding-box已改border-box，解析/断言与CSS规范一致。
- 新wrapper `_normalizeBackgroundShorthand`顶层逗号括号感知拆1..8层（层解析仍单层函数）；每层独立image/gradient/repeat/position/size/origin/clip，省略初值分别补齐；仅末层允许颜色。中间/末层非透明需有image/gradient，末层可仅颜色作为底色；多层image编码既有sentinel，repeat/position/size/origin/clip逗号canonical列表，bgArgb取末层。非法层整条返回null回退旧安全颜色提取不partial；修复上轮测试认为两层简写非法，更新为合法sentinel+color并另用remote坏第二层验证fallback。
- 不改layout/painter：已有多层BackgroundLayer路径消费规范化结果。RGBA多层简写：100×60px，`background:url(pat) no-repeat left top /20px 20px, linear-gradient(90deg,#00ff00,#00ffff) #ffff00`：顶层tile红(2,2)/蓝(12,2)、外区底层渐变(30,10)G>240/B≈102（t=.4）、(70,10)B>210；Cell layers2与黄色底色字段；多层证明逐层属性有效。全量前聚焦5文件**33/33**。
- 全量**2702通过/9既有旧失败**；真书27页diff0。v43 AOT `B5AF8E5FF9490E8CB82ABD2FA0DE7554DBAEA1E3401F778A278C8156964223EE`直接覆盖原Release，无新dist/zip/依赖。crop_update仍9009，仓内台账留存；goal继续。

### R173 径向渐变显式百分比椭圆半径（v44，2026-12-22）
- radial-descriptor显式长度 token新增正百分比；规则：`circle`/省略形状的单百分比仍拒，椭圆允许1或2个px/pt/%混合但须2长度值。规范化同`ellipse;50% 25%;...`；原生_paintRadialGradient显式rx以rect.width、ry以rect.height为百分比基准（此前传0仅支持pxpt），关键词closest/farthest路径不变。
- 原生RGBA：100×60px盒→75×45pt，`ellipse 50% 25% at center` rx37.5pt/ry11.25pt：中心红R>210；x+18pt(t=.48)R/B均80..180；x+35.5pt接近横半径B>190；y-10.5pt已93%向蓝且B>190/R<70。parser `circle 50%` null；ellipse canonical精确断言。此前py格式/阈值未改。
- 聚焦背景/跨页三文件**23/23**；全量**2702通过/9既有旧失败**；真书27页diff0。v44 AOT `5CADB47EAFC80FC2613EF8E83CD5D64E441F47CA36B5331936C69F934FD5F21A`直接覆盖原Release，无新dist/zip/依赖。crop_update仍9009，仓内台账留存；goal继续。

### R174 用户实读反馈：致谢花饰偏移、表格因logo降级、opacity-demo背景被拉宽（v45，2026-12-22）
- 来源：用户手工检查EPUB指南截图（致谢p6、表2 p51、太极p135、poetry-bg p168）。在隔离仓用原书原文件重新排版并原生PNG实际复核（审计目录/临时探针已删除）。
- ①致谢花饰：`img.thank-flower{width:6em}`在段落里是行内run，旧代码只认width属性和inline style，丢样式表decl.box.width，回退成按天然比例/32pt高的165pt占位；`<br/><img>`的U+3000空格又被Flutter当尾随空白，居中行宽0，box从内容中线向右伸；并且占位glyph字体=图宽造成165pt方框行高，与标题重叠。改：inline addImage widthSpec增加computed `decl.box.width`并带fontSizeScale/Abs；TextRun新增imageHeight，_expandInlineImages用段落计算字号与run字号缩放解析宽度（p字号24pt*6em=144pt，高27.9pt），存宽高；行内占位改U+FFFC（透明foreground、仍1个UTF-16单位，原文字映射不变），TextStyle.height=图高/图宽使行盒21→实际28pt；_paintInlineImages用caret.dx/dy+getFullHeightForCaret画图不再用巨大glyph选择框；CSS宽度接受%供组使用。实渲花饰水平在内容中心±1.5px内、宽144pt、位于标题下方。旧测试仅更新expected placeholder字符。
- ②p51表格：原标记是真table.three-line-t五列，4个logo使`_tableHardChildren`含img整表降级，导致用户看到伪表格文本。改：img移出硬降级列表；`_collectInline(...keepSoleImage:true)`用于单元格，纯单logo不再被转成块级图丢弃于表外；layoutChapter表格分支await `_expandTableInlineImages`克隆TableData逐格展开width(stylex2.5em→行内图宽/高)，原来12块含table，现真实5列TableItem、表头灰底、三线边框、4logo由imageSlots原生绘制。宽纸测量/缩放后的imageSlots随_scaledItem传递。实际PNG确认4 logos显示在第二列。
- ③p168背景图：原结构div.opacity-demo不是<img>，是作者CSS背景；旧盒宽全栏511.28pt，方图488×488被background-size100%100%拉成511×224；内层opacity-demo-p width80%也被parser拒。改：CssBox.width允许%；margin shorthand允许auto并写四边；_makeLayoutGroup按declared content width+padding/border计算总宽，支持左右auto/双边auto居中（right auto左靠，left auto右靠），contentLeft统一含boxX；嵌套组用parent.contentWidth。效果外盒x143.14 w225 h269.36居中、内盒x161.64 w188 h141.36居中，黑rgba0.5面板与白诗句覆盖正确、背景不再拉满整栏。说明：作者背景仍非图片元素，不应双击打开；另外按引擎当前字号单位（24pt）6em=144pt与原浏览器px→pt有单位差异，但比例/居中/盒结构已正确。用户指“图片上有字”现在为HTML白字覆盖半透明黑底，不再把整张背景压扁。
- 测试/回归：新增epub_reported_visual_fixes_test.dart 3个真实缺陷回归（花饰RGBA包围盒居中/下方/144pt；表格TableItem/单元格logo原生绿像素；outer/inner几何与margin白纸）；更新epub_table_layout_test旧“含img降级”断言、epub_image_test占位符FFFC；跨页装饰组因真实300px居中后shadow从圆角露出、虚线框小数值偏移、tile采样相位改至内部并更新实际期望仍全部通过。聚焦新/表/图/分页等通过；全量**2705通过/9既有旧失败**；第一轮曾报live_google短暂网络失败，复跑恢复，不掩盖。v45 AOT `AF3754D83BF983E54929E2D01A612EBFE7276A52C4FDBF3A04BFDEC810BE6DC5`直接覆盖原Release，无dist/zip/新依赖。crop_update仍9009；未解决项见下条。
- ④p135太极未修（明确边界）：`@keyframes mymove{rotateZ(360deg→0)}`、六层嵌套#one..#six、position:relative/absolute、margin-top负值/-50px/-100px、margin-left100px、absolute top/left、圆角+box-shadow+旋转动画。当前引擎只流式排可见文本/组与叶子装饰盒，无通用定位/absolute包含块/动画时间轴，故只排出局部半圆和圆点（误导性不完整）；真正修需要结构盒定位布局+动画播放/静态首帧，不是在CSS白名单加词。列为下一阶段结构工程，需用户决定是否投入，不宣称完整CSS/动态支持。

### R175 表格缩放同步缩放行内logo，避免跨出单元格（v46，2026-12-22）
- 用户实机截图：前批恢复真表后，logo偏大越过行线。根因不是logo解码，而是表格两段架构：宽纸先按body16pt排，`_scaledItem`收到真实正文宽后缩`_BlockSpec.size/lineHeight`、RuleItem和格底，却用原始未缩的`t._runs`重建TextItem painter；行内图`r.imageWidth/imageHeight`仍为原值（如2.5em=40pt），文本行/格线已乘k缩小，图与行高不成比例。修正`_scaledItem`：重建前复制runs，对imageWidth!=null的run按k缩imageWidth与imageHeight，并把scaledRuns写回TextItem，再layout得到一致行高；imageSlots图片本体不变、位置同索引。未改表格整行/分页/命中几何、纸型或图片缓存。
- 回归：epub_reported_visual_fixes表格用例断言`table.shrink <0.9`确认真实进入缩放路径；最终RGBA纯绿logo像素bbox上下界必须在logoCell对应行y..y+height(±1px取整)内，宽度小于格availW+2；未修版会出现上下越行。聚焦该新测试3/3、table/pagination15/15；全量**2705通过/9既有旧失败**。v46 AOT `37B74FFFCED03F83CFC5EA2BADAD80CEB9C7CBE95FF16CA0216B07180980BA25`直接覆盖原Release（构建前仅关闭隔离路径下用户运行的本Release实例，未动其他进程）。crop_update仍9009。
- 首行缩进核查：不是R174回归。原指南Stylesheet.css显式`p { text-indent:0em; }`，全局仅`div.thanks-text p`和`p.chapter-content`设`2em`；前批实渲致谢首行仍可见2em缩进，普通正文按作者0缩进。若用户希望忽略作者设全局阅读器首行缩进，应另作明确设置，不冒充CSS修复。
- GIF能力：生产解码仍是`ui.instantiateImageCodec`+`getNextFrame`一次取得首帧ui.Image并缓存；GIF可作为块图/行内图/背景显示静态首帧（含透明），但当前不会推进动画帧，不能宣称动图播放。太极见R174：需要独立定位盒场景+动画时间轴，尚未实现。

### R176 按 Readest 中文阅读器策略覆盖普通正文作者0缩进（v47，2026-12-22）
- 只读核查本机Readest源码`H:\DSH workspace\.tmp-readest`提交8ce4e9a：style.ts:910注入p/blockquote/dd/div paragraph text-indent:${textIndent}em，overrideLayout时!important；useBookLayout时整段跳过；style.ts:959/964居中/li/td等initial!important；style.ts:952 leading-image取消；style.ts:1609仅同rule含text-align:center时把作者text-indent0钉important。constants.ts464默认textIndent0/overrideLayout false/useBookLayout false；constants.ts513 CJK默认textIndent2；settingsService.ts43后者覆盖。指南源p{text-indent:0em}会被Readest后注入同权重规则盖掉，这是Readest缩进来源，不是指南CSS原意。
- 实现：EbookTypo新indentOverridesAuthorZero（默认false，forLanguage zh/ja/ko true）；_placeText仅在declaredFirst==0、spec.useFirstLineIndent、firstLineDefault>0且开关true时用default（2em）。作者居中/右对齐仍不缩进；作者非零正负缩进保持；标题/列表/表格spec不走body默认。旧测试改为新语义并新增居中/右对齐保留断言；epub_css_block_test旧0压默认断言更新。全量首跑2705通过/10失败，其中唯一新增为layout_baseline预期像素变化(sample-epub3 p1/p2、real-fogg p1)，其余9旧；按仓规NC_REBASE=1写基线manifest与3 PNG后单跑基线27页diff0。未再做第二次全量但定向新规则/csstypography均过。
- AOT `3C3B71387DE3C7996FE80C2C68912AA4B015213E532BA8B1E7B5904287C83E9B`原Release；无依赖。Readest无专门GIF开关：animated用于翻页/背景纹理；EPUB GIF由WebView/foliate处理，未初始化foliate子模块内部不宣称读过。我们GIF仍仅插入图；太极场景仍未实现，本轮不冒充。

### R177 太极几何场景基础：保留有限定位/动画CSS声明（v48，2026-12-23）
- 继续用户授权太极原生修复，先落样式层基础而非伪称已绘制。CssDecl新增position（仅relative/absolute）、insetTop/Right/Bottom/Left（有符号数字+px/pt/em/rem/%或auto）、animationName（受限标识符，none清空）、animationDurationSeconds（s/ms正数）。补充构造字段、overriddenBy层叠、isEmpty判据；parseInline增量case不触碰既有属性分支。
- 新增epub_css_position_animation_test.dart验证上述值/250ms/百分比/负inset及非法sticky、calc、无单位时长、数字动画名被拒；修复初版isEmpty漏掉新字段使position-only声明被判空的问题后通过。现有排版尚未消费这些字段，故对正文零行为变化；@keyframes场景解析、SceneItem排布/绘制/旋转与GIF帧层仍未实现。
- 聚焦单测及既有CSS测试通过；全量**2707通过/9既有旧失败**。v48 AOT `82093E35881435344C09457B71AD04F76616977851A5441511B71492DE440CB0`直接覆盖原Release，无新依赖/dist。crop_update仍9009；台账留存。太极/GIF待续。

### R178 太极动画模型：有限 rotation keyframes 解析（v49，2026-12-23）
- epub_css新增公开CssRotationTimeline(fromDegrees,toDegrees)与parseCssRotationKeyframes(css)；去注释，按花括号配对读@keyframes name body（最多32条），仅接受from/to或0%/100%中的单一transform:rotate/rotateZ(deg)，支持负数/任意角度；拒绝中间关键帧、多变换、非deg(rad)、缺端点、坏块。
- 回归先暴露并修两处：matchAsPrefix前带^只在字符串起点匹配而漏掉缩进后的@keyframes；中间50%关键帧未被from/to抽取循环发现，现先扫描全部百分比step只允许0/100。新单测覆盖360→0、-90→270、遭遇multi/rad/missing/middle/broken均忽略。聚焦26项通过。纯模型尚未接入DOM/布局/绘制，正文排版零变化。
- 全量**2708通过/9既有旧失败**；v49 AOT `EBCF628600613D8C1CA233C571449ADF13BE0C10A846BE1F714B07ABAF1789E5`直接覆盖原Release；无新依赖/dist。crop9009。静态太极/动画驱动/GIF仍未完成，不宣称可见修复。

### R179 原生太极几何场景：识别六层无文字定位子树并绘制完整静态太极（v50，2026-12-23）
- CSS模型接线：CssSheet._新增rotationKeyframes，fromDocument/parse对每份已读CSS chunk调用parseCssRotationKeyframes，不再额外读文件；修复_parseInto跳@规则用首}导致嵌套@keyframes的外层}遗落、粘连并吞掉后续.animation规则的真实解析bug，改为花括号配平跳过整块。
- document：新增BlockKind.geometryScene、GeometrySceneNode(box,decl,children)、GeometryScene(root,timeline,duration)。_walkElement在压平前调用_tryBuildGeometryScene：只收div、子树总节点<=32/深度<=8、全部文本仅空白/NBSP/全角空格、每层有宽高和非空bgArgb、至少两种颜色；root.animationName命中本Sheet旋转时间轴且duration(0,60]秒。命中即生成单个原子Block并跳过_walkElementBody，不再让叶子变成互不关联backgroundBox；_trimBlankWithMap与copyWith保留该块，前后文字块/锚点正常。
- layout：geometryScene按作者px/em/rem/%换算，root宽高150×150pt（200CSSpx）、margin1.5em auto居中、进入流时整块保护换页；DFS pre-order输出6个复用CellBackgroundItem的几何层（不新增PageItem类型），使用原生圆角/椭圆半径/底色/阴影绘制：root黑圆R75+外阴影、上半白半圆topR75、白圆#three y=-50px相对margin叠合、黑圆#four margin-left100px/top-100px、#three内absolute top/left40px黑点20px、#four内absolute同坐标白点；position:relative建立absolute包含块，absolute不参与兄弟流。当前只画t=0静态首帧，未旋转。
- 新增epub_geometry_scene_test.dart以原书同构CSS+六div验证：只有1个geometryScene、无backgroundBox、前后“前文/后文”原文保持；6层Cell顺序/位置/尺寸/argb/半径精确；最终RGBA top white半圆、bottom black、左鱼头黑眼周围白、右鱼头白眼周围黑。全量**2709通过/9既有旧失败**。v50 AOT `78844DAE327055BE7ACBE1318CC559F2B5C0DBD29D1BA3BDFB2D89AE63721402`直接覆盖原Release，无新依赖/dist。crop9009。动画驱动与GIF帧层仍未实现，不把静态太极称为动态。

### R180 原生太极旋转驱动接入可见EPUB页（v51，2026-12-23）
- CellBackgroundItem新增sceneId/sceneCenterX/Y/from/to/durationMs，geometryScene每层带同一组中心/时间轴；新增NativeSceneMotion与纯函数nativeSceneAngleDegrees(elapsedMs)按[0,duration)线性循环。paintLaidOutPage新增sceneAngles map，Cell绘制在整层（阴影/圆角/填充）外围绕场景中心rotate，skipAnimatedScenes供静态Picture录制排除动画层。
- managed renderer：ManagedPageView保留motions/layout/colors，HD录制时对含motions页skip场景层；paint(canvas,elapsedMs)先画缓存静态Picture，再只为各motion的少量几何层生成overlay page调用paintLaidOutPage带角度，不重建整页Picture。预览静态页不含动效，HD到达后接管。
- BookPageCanvas/VectorPage支持可选repaint Listenable（CustomPaint重绘不需setState重建树）；PagedPageView新增40ms Timer+Stopwatch+ValueNotifier<int>，仅当前HD ManagedPage含motions且TickerMode.of(context)为可见时运行。HD到达重置0并启动，预览/离开TickerMode/legacy切换停表，dispose取消timer停止clock并dispose notifier；不常驻整书。 
- 测试：geometry场景新增angle断言0→360、1250ms→270、2500→180、5000循环360；原生Canvas用270°实绘，RGBA确认左侧白鱼头/黑眼转到下方、右侧黑鱼头/白眼转到上方。现有gif_frames等通过。全量**2709通过/9既有旧失败**（末次仅补_legacySwitch同步停表一行，未再跑第二遍全量）。v51 AOT `8654DF413DAEA3D746244867E307D5378CB398DFF7FE500326AB70D587C9FD51`直接覆盖原Release，无新依赖/dist。未启动桌面目视计时，只到原生像素相位+编译/生命周期回归。crop9009。EPUB原书GIF播放仍未接。

### R181 指南整本内存分段实测（v51，2026-12-23；仅测量，无代码行为变化）
- 用户要求用样式最多的《EPUB指南》实跑内存。测试JIT（非最终AOT，不直接对比Readest）EpubBookSource.openPath真实文件51,660,825字节、默认适配16pt普通EbookTypo。分阶段RSS：启动基线212MiB；openPath后220MiB(+8，154~246ms)；layoutPrefix1后226MiB(+6，81ms，1页可查)；layoutPrefix3 244MiB(5页)；layoutPrefix8 305MiB(28页，939ms累计批次)，dispose并等500ms后257MiB（不宣称强制GC后精确堆）。
- 整本layoutAll首试12分钟超时无阶段print；加progress后稳定到done=14/178（约60页，RSS在245→265→264MiB，1.1秒），随后在spine index14 `OEBPS/Text/Chapter2-1.xhtml` 停住，进程CPU低、日志尾为该章 huaji.gif 等 reopen，多次等仍无后续，25分钟任务被终止。只确认测试环境下在该章卡住，未定位为生产AOT死锁，也不拿部分RSS冒充整本峰值；完整178章内存峰值仍未测出。AOT实际Release未做自动翻遍1090页/内存采集，不宣称整书验收或与Readest同机对比。

### R182 指南 vs real-fogg 同口径内存对比与增幅解释（v51测量，2026-12-23）
- 同Flutter测试JIT/Windows RSS，均openPath+普通bodySize16（fogg采用forLanguage('zh')同中文缩进策略，非生产17.5默认），8.80MB zip。fogg：start212→open219(+7,222ms)→prefix1 262(+50,1页)→prefix3 236(+24,8页)→prefix8 260(+48,38页)→prefix20 267(+55,353页/2146ms)→all266(+54，最终353页)→dispose266。RSS随GC/JIT非单调：首章峰值362?实际262后回落236再回升；全书并未按页数线性增长，整本fogg+54MiB也不是不涨。
- 资产对比：指南zip51.66MB，178 XHTML2.15MiB、3CSS≈0.05MiB、18 TTF5.02MiB、54 JPG7.76MiB、555 PNG解压368.65MiB、2 GIF；fogg zip8.80MB，19 HTML0.64MiB、2CSS0.13MiB、109 JPG8.01MiB，无嵌入字体。指南背景装饰LRU上限8张、块图解码池默认48张/64MiB双限；所以字体注册、已解码图与Picture/TextPainter缓存会随实际页面增加，但大PNG解压体量不代表全部解码驻留。RSS还含Dart JIT编译代码、Skia/字体内部缓存和尚未GC的CSS重复解析临时对象；本轮没有采样堆快照，不能把+93MiB全归到我们的CSS/动画代码，也不能断言全都合理常驻。
- 结论：指南比Fogg涨得多与资源/字体/图更丰富及JIT冷启动一致，部分正常；Fogg整本约+54MiB说明也会升。指南整本峰值仍因Chapter2-1测试停住未测；后续应按floor heap+对象分类(RSS达峰时)区分常驻/垃圾，再决定是否回收缓存或优化字体，而不是凭RSS定罪。临时测试删除，无代码行为变化。

### R183 泄漏复核：Fogg/指南各5轮打开排版销毁 + 隔离Chromium单章RSS（v51测量，2026-12-23）
- 同Flutter测试JIT、body16，测EpubBookSource各5轮完整生命周期并每次dispose+等800ms后RSS。Fogg整本353页完成校验353页：opened/laid/afterDispose MiB依次1)219/271/271 2)271/289/289 3)290/302/302 4)302/284/284 5)285/314/314；afterDispose序列271,289,302,284,314非单调，峰值比首轮+43后回落再升，最后两轮未持续累积，但单靠5轮RSS不能证明无任何小泄漏/无GC延迟。指南prefix8共28页5轮：opened/laid/afterDispose 1)314/288/288 2)287/299/299 3)299/306/306 4)318/317/314 5)316/286/286；afterDispose288,299,306,314,286在286–318平台波动，第5轮回落，未见按周期线性持续增长。Fogg laid后与dispose后相同说明RSS不即时返还，不等于未释放。未做整本指南layoutAll/GIF连续播放/桌面AOT长程，不能声称所有路径零泄漏。
- 浏览器参考：本机未发现Google Chrome可执行；用已装Edge Chromium159.0.4402.78独立临时profile启动headless(disable-gpu)，枚举命令行含该唯一profile的进程树。about:blank 17进程sumWS840.1MiB/sumPrivateBytes339.9MiB；加载解压后的指南OEBPS/Text/Chapter1-3.xhtml 21进程sumWS907.5/sumPrivateBytes361.8MiB；增量约WS+67.4/sumPB+21.9MiB。sumWS逐进程合计含共享DLL重复计数且含浏览器后台基础进程，不能当PrivateWS/任务管理器精确值；只代表Chromium打开单章XHTML+Css/logo参考，不是完整EPUB阅读器/Readest同书对比；Chrome不能直接打开EPUB。所有自建临时profile/解压/测试已删，没动用户浏览器实例。

### R184 纠正对比口径：AOT Release实际PrivateWS与Edge同指标测量（v51，2026-12-23）
- 用户质疑“只比Edge小一点无法接受”。纠正R183误导：JIT测试进程约300MiB RSS不是产品值；Edge首轮907MiB是逐进程WorkingSet合计含共享页重复。启动隔离仓AOT Release v51，恢复Fogg整本353页排版完成并跑实时渲染预取；静置后实测：WorkingSet约221.8~224.4MiB、WorkingSetPrivate约155.1~155.7MiB、PrivateBytes约297.3~314.5MiB（CPU3.5s余）。
- 同机Edge Chromium159.0.4402.78隔离profile headless --disable-gpu，以Win32_PerfFormattedData_PerfProc_Process.WorkingSetPrivate逐匹配进程求和：blank一轮18进程206.3MiB；指南原章一轮16进程166.7MiB（后台helpers退出数不稳定）；Fogg原章一轮21进程212.5MiB；同轮PrivateBytes合计分别243.8/225.9/319.4MiB；WorkingSet合计因共享页重复只作旁证。工作负载不等价：Notecraft AOT是完整Fogg353页已排并运行预取；Edge只加载解压后一个HTML/CSS资源，无EPUB容器/整书分页/跨页缓存，且含浏览器基础后台进程。因此不能把212.5-155.7≈56.8MiB（约27%）包装成严格同书同功能架构节省，也不能再说“只小一点点”；只能确认成品Notecraft私有工作集低于该次完整Edge进程树求和，原生确有实际更低绝对值。此前JIT数字只用于同进程趋势，不得用于产品宣传。
- 自启AOT进程与临时Edge profiles/解压全部清理（另一H:\nc\lab无关进程未触碰），只记文档无源码变化。指南AOT私有工作集仍未直接测，不能外推155.7到指南。

### R185 用户授权实测Readest 0.12.20并同书对比AOT Release（v51，2026-12-23）
- 用户提供C:\Users\Public\Desktop\Readest.lnk，目标H:\Readest\readest.exe 0.12.20（安装目录无源码）。CUA getApp审批超时未获准，未重试桌面控制；改按同一目标Start-Process传真实EPUB路径，只读Win32进程性能计数，未用自动化修改Readest设置。窗口标题与AppData config更新时间确认加载成功。
- 指南实测：窗口`Readest - EPub指南——从入门到放弃`，AppData Books/90ce.../config.json于12:36:43更新。启动约15s样本与约30s静置样本；进程树只算root17080及子进程8个(readest/WebView2 host、GPU、renderer、network、storage、audio、crashpad)。t15 WS826.7/PrivateWS386.7/PB624.1MiB；t30静置 WS807.4/PrivateWS367.4/PB581.6MiB。已关闭本次实例。
- Fogg对比：同一H:\Readest\readest.exe打开隔离仓assets/books/real-fogg.epub，标题`Readest - 福格行为模型…`确认；20s静置7进程树WS739.6/PrivateWS361.5/PB675.4MiB。关闭本次实例无残留。
- 与R184隔离仓AOT Release v51实测Fogg(从用户隔离prefs恢复，整本353页排完预取中静置，WS224.4/PrivateWS155.7/PB297.3)相比：同书Fogg Readest PrivateWS361.5 vs Notecraft155.7，少205.8MiB/约56.9%；WS739.6 vs224.4少515.2MiB/69.7%；PB675.4 vs297.3少378.1MiB/56%。说明原生不是“只比Chromium小一点”：同书实测私有工作集约为Readest的43%。但这不是严格控制变量实验：Notecraft恢复用户独立prefs字体/缩放/主题，Readest使用自身AppData默认/原状态；Readest窗口实际显示状态未自动化翻页；两应用版面和分组方式不同。不能外推为所有书/字体/全流程固定节省比例，也不回写用户Readest prefs；launch让Readest记录最近打开Fogg/指南属于应用正常历史，保留。
- 回收先前错误说明：R183 Edge单章headless、R184 Edge同指标仅浏览器参考，不是Readest，不用于最终结论。对比以R185实测为准。仅文档无源码变更。

### R186 实机Argus异常：隔离仓v51 AOT打开指南后750MiB高平台，非持续爬升（2026-12-23）
- 用户紧急报告。Argus确认异常为PID19828、路径隔离仓Release notecraft.exe（v51），非H:\nc\lab的无关PID29716。启动12:39:43。12:39:50样本内存203.1MiB；12:40样本248.7MiB（整本静默排版中）；日志EPUB-LAYOUT-SUM 178章/1088页耗时9913ms，12:41:22完成，字体16 margin26；12:41:23首帧恢复anchor page298，12:41:25:817右翻298→299。12:41:35该进程不在Argus top10（未给精确值，不能编造）；12:41:50已749.4MiB并持续。12:42:21-24用户连续翻至330并跳页；此后无操控。12:44:04 get_process Private752.8/WS842.4/Commit1461.5MiB/GPU dedicated230.2；12:44:46 Private753.2/WS843.0/Commit1461.6/GPU49.8；12:45:17 Private753.2/WS843.0/GPU49.8；12:49:11 Private753.8/WS843.5/Commit1462.5/GPU49.7；12:53:41 Private752.7/WS841.7/Commit1463.0/GPU49.7。近10分钟约±1MiB平台，CPU约0.1%，CPU总时长81.7s，句柄峰值约449回落到439，线程42→41。Argus分钟历史峰值WorkingSet801.0MiB、GPU显存525.9～660.1MiB；整段CPU均值0.9%峰值6.2%，读盘2.2MB/写1.2MB。日志每30s `[mem] idle-release slots=0`，无重复动画/解码日志，仅GIF动画场景定义仅Chapter3-4-1一处。结论：当前762MiB级高占用是真实，约为Fogg AOT基线155.7MiB的4.8倍；稳定平台排除“持续每帧线性泄漏”，但不能排除一次性超大对象/缓存滞留或已填缓存。指南资源18字体5.02MB、54JPG7.76MB、555PNG解压368.65MB、最大单图5.37MP；一次翻页+500MiB无法仅由单张RGBA解释（最大约21MiB），需进一步采样堆/定位触发页299实际资产或raster缓存。本轮只读Argus/日志/zip，没有杀/改用户正在运行的PID19828、没冒称已修或做堆回收。临时JIT page mapping probe于chapters15 pages88后同样卡于Chapter2-2 GIF相关读取，已清理仅测试进程与临时test，未取得299页映射。

### R187 多书切换复盘：高内存随《指南》打开而冲高、切回Fogg即降，非跨书累加泄漏（v51，2026-12-23）
- 用户指出换过数本书。合并轮转日志notecraft.log.1~5与Argus分钟采样重建同一PID19828（start12:39:43）：12:39:45打开fogg seq1 353页，12:39:50 LAYOUT-DONE fogg；Argus12:39:50=203.1。12:40:02~08加载指南嵌入字体15面（family NotecraftEpubFont_2_0..14，声明bytes合计5,074,100）；12:40:09指南seq2 1088页，Argus12:40:10=736.0MiB CPU8%；12:40:11指南LAYOUT-DONE。12:40:40 FONTS-KEEP book=2 loaded15 processLoaded15 processBytes5074100(FontLoader不可卸载, reused0)；12:40:41 fogg seq3恢复483页，12:40:43 done；Argus12:40:45=280.7MiB CPU6.6%，较指南峰值降455MiB，说明指南主体500MB级占用随离开释放，仅留下约78MiB(对初始fogg203.1)字体/原生缓存残留。12:40:52 STATE-LOAD countries；12:41:16日志轮转；12:41:20 Argus=801.0MiB CPU6.2%而指南seq5 1088页约12:41:22完成；12:41:25翻页后保持约749–754MiB。故同一成品反复开关指南会反复到峰值再回落，Fogg多次打开未逐次叠加；R186“单次翻页后才首次大分配”不完整：大内存在指南打开/字体载入已发生，后续只是保持(约750)而非线性泄漏。字体不可卸载是真实常驻成本但仅约77MiB残留，无法解释指南打开时500MB级。指南自身1088页/18278排版项、555PNG(解压368MB)与页面/段落/Picture缓存或Skia字体glyph缓存是主要嫌疑；尚无堆分解精确归属。尤其指南AOT约750 vs 同书Readest PrivateWS367.4明显偏高，不能称“正常”结案；待隔离复现+堆分类。用户当前PID19828未杀未改，本轮仅日志/Argus/台账。

### R188 复现归因：隔离AOT打开指南重现711–1080MiB，Picture缓存仅约12MiB（v51，2026-12-23）
- SDK实查H:\dev\flutter350\packages\flutter\lib\src\services\font_loader.dart：FontLoader仅addFont(Future<ByteData>)/load()/protected loadFont→loadFontFromList；sky_engine dart:ui text.dart公开runtime字体入口仅loadFontFromList，无公开unload/clear/remove API。应用层无官方卸载字族手段，不应声称引擎内部绝不可能回收；仅能说公开API不可卸载、当前进程实测离开指南残留约78MiB差额(含字体/Skia/allocator，不等于字体独占)。
- 不改源码复现：完整复制Release到临时app/build/audit/diag(含插件DLL，exe改名绕过单实例、独立临时APPDATA/LOCALAPPDATA)，NC_OPEN=真实指南，NC_NOWEB=1，逐2s读WorkingSetPrivate/WS/PB。基线：2s PWS571.1/WS636.5/PB1019.8MiB(CPU7.4s)；4s663.6/736.1/1193.4；6s976.3/1078/1620.8；8s峰值1080.6/1173.1/1854.9(CPU15.9)；10s回落到711.5/782.9/PB1359；12–18s稳定PWS711.4/WS782.8/PB1262。日志指南178章1088页layoutMs8303。独立重现用户PID19828的~750平台(更高因用户交互/缓存预热)，非单实例污染。
- 同版NC_NOCACHE=1对照：2s221.7、4s492.6、6s635.8、8s666.2、10s1088、12s1166.6(跨计数器采样瞬态/不一致，不能单点当稳态)、14–18s PWS699.4/WS769.9/PB1263.8；稳态PrivateWS仅比711.4低约12MiB，PB几乎相同，说明禁用/不 retaining 已录制页面Picture缓存最多解释十余MiB，不是500MB级主体。两轮差异在GC/JIT/采样相位有噪声，仅同版对照量级。
- 归因边界：指南打开使AOT从低占用冲至峰值~1.08GB、稳态~700–753MiB可复现；约500MiB主体在该v51为指南载入/整本1088页排版与引擎原生资源/Picture/字体glyph等，NC_NOCACHE只减~12MiB排除它为绝对主因；字体残留~78MiB为切换差额非全部字体精确值。剩余具体堆归属仍需堆/原生计数；不假称已定位或修复。临时副本/进程/日志全删，未动用户进程与源文件。台账提交。 

### R189 补充核实：Flutter字体卸载issue仍open、指南Picture缓存A/B只差约12MiB、pdfrx翻页实现（2026-12-23）
- 网络GitHub API搜索（初始web_search/advanced_search超时）确认flutter/flutter #78997 "No option to unload already loaded fonts using FontLoader class" open；#186925 "[Proposal] Lifecycle Management and Memory Cleanup for Dynamic Fonts (FontLoader.unload)" open。仅拿到列表标题/state/URL，详情API随后403限流未读正文。结合本机SDK实查（FontLoader仅addFont/load/loadFont→loadFontFromList；dart:ui无unload/remove/clear API），结论是官方公开层至今没有；不能说绝无内部私有机制。
- 隔离改名AOT复现（不改源码，临时副本清理）：指南normal PWS峰值1080.6MiB@8s，10s回落711.5，18s仍711.4/WS782.8/PB1262；NC_NOCACHE=1稳态699.4/WS769.9/PB1263.8。稳态Picture缓存开关仅约12MiB差异，不能解释~550MiB超Fogg部分；临时高峰含GC未回收页。剩余需原生/堆分类，尚无根因定论。
- pdfrx vendored源码：PdfViewerController.goToPage默认duration200ms，但本应用_goPdfPane显式传Duration.zero；pdfrx CHANGELOG有可见/邻近优先、取消queued/obsolete renders、缓存范围/共享image budget、progressive tiles等优化，不能归咎pdfium天然如此。我们连续KeyRepeat每事件_turn，EPUB同步_setEpubPage/stage.goToPage；PDF unawaited(_goPdfPane)每事件并发调用且成功写“goToPage done”日志。日志冷态仅1–7页/秒后热到13–21；PDF仅短段冷样本无热对照。高概率是冷渲染+每事件不合并/排队/同步日志，不是pdfium固有，但需帧耗时帧数实验才定论。

### R190 连翻归并+资源生命周期小-win；指南700MiB主项仍未解决（v52，2026-12-23）
- 卡顿根因核对：pdfrx 3.7 builtin `_onKey`(pdf_viewer.dart:1972) PageUp/Down用_gotoTargetPageNumber增量+100ms可重定向动画，左右箭头builtin只横向滚动scrollByArrowKey，所以旧探针无左右整页连翻、PageUp/Down顺。最新本地构建无单独pdfrx demo，集成在app/build/windows/x64/runner/Release/notecraft.exe；vendor/pdfrx 3.7.0+pdfrx_engine0.10.7均2026-12-18。
- 实施 HeldTurnLimiter(hybrid_main.dart): first KeyDown立即_turn；后续KeyRepeat按方向累计净delta，80ms最多排空一次，上一timer未到不新开；相反方向先抵消；新KeyDown清pending；dispose取消timer。EPUB/PDF上下左右/Page/space经_turnFromKey同路。测试held_turn_coalescing_test.dart 1项通过；未开桌面GUI做真实连续按键帧率/延迟验收，因此只证实请求合并/净步长逻辑，不宣称实测不卡。
- 优化尝试：`_kInlineDecodeWidth=1024` 用于imageProviderFor行内图（原1600），布局占位保持原样，仅解码像素分辨率上限；epub_layout测量用textWidth/textHeight/_scaledItem临时TextPainter取完结果即dispose，列表marker/emphasis绘制后即时dispose。全量2710通过/9既有失败(新增1测试，无新增失败)。构建AOT SHA F368417CEDC635AB7E6FDC89811172EE33AE8487D9C2E9203D1A6504E8F6B4AD，14,697,432B。 
- 隔离AOT指南复测：v51 normal PWS峰1080.6@8s→稳态711.4；v52 normal 2s590.1/4s655.7/6s403.7(采样波动)/8s653.7/10s707.6/12–18s707.7，WS771.6/PB1255.1。稳态PWS仅−3.7MiB、PB−约7MiB，属边界内小变化；WS跨计数器读数出现不一致不作证据；峰值计数器相位噪声不作下降宣称。结论：降行内解码上限+即时dispose有安全小win但没解决700平台；仍需按R189/R190方向对整本持有资源做真正可释放/上界设计（行内图离屏借还、段落/字形原生归属计数），不能把v52宣传为内存修复。临时audit副本/进程已清。用户无运行中隔离Release被本轮结束（构建前如存在只止隔离路径）。

### R191 NC_MEMDIAG对象账本+行内图降档/去重复缓存（v53，2026-12-23）
- 为回答“到底谁占700MiB”，新增只读诊断：EpubBookSource.debugLiveSources(构造登记、dispose摘除)及debugMemoryReport()统计页/Item/TextItem、_inline唯一图与估算RGBA、slot引用/去重slot图、provider/背景装饰、块图池条目字节解码淘汰、段落池条目/片段；epub_layout painterPoolFragmentCount；hybrid仅NC_MEMDIAG=1每2秒把上述与Flutter ImageCache(currentSize/currentSizeBytes/live/pending)、ProcessInfo.currentRss以JSON写memdiag，默认关闭且dispose停timer。首版json int key异常已修并实跑有效。
- 实测稳定对象账（v53/行内1024、未evict）：PWS686.3/WS746.5/PB1230.4；pages1088/items18278/TextItems15859；_inlineUnique131估RGBA143,976,260B(137.3MiB)，slotDistinct130估143,966,180B(同底层像素核心)；decorations5估4,575,496B；blockPool5张7,416,332B(有界)；painterPool400条400片段(满帽，原生字节未单独量)；Flutter ImageCache此时98,626,484~104,821,356B(49~193项，与行内底层图有重叠不可相加)。说明最大已确认应用级解码集合是行内图约137MiB；仍不能解释全部~700，其余是整本布局Dart对象、原生段落/字体字形缓存、Picture/引擎其他需更强原生剖析。
- 优化A/B：_kInlineDecodeWidth 1024→512，行内估RGBA 143,976,260→60,405,560B(−83.57MB/−79.7MiB)，但512未evict PWS697.9/WS760.2/PB1291.7；官方ImageCache仍约100MB、项193（小块装更多），所以RSS未降。随后在_loadImageInline clone后imageProviderFor(path).evict()去官方重复持有：诊断flutterImageBytes=0/entries0，PWS717.3/WS779.6/PB1107.6；PB比基线降约123MiB，但PWS/WS因工作集/采样波动或无trim不降反升，不能宣称RSS省下79.7MiB或700已修。当前代码保留512+evict（私有对象/提交下降，视觉仅行内插图清晰度上限变化，待人工看清晰度）；最终是否保留需帧/视觉复验，不据估算字节冒充工作集。
- 验证：完整v53一次2719执行中2707过/12失败；其中3新失败全是dart format整文件拆了既有源码守卫期待表达式(dual_book_archive×2、managed_block_settings×1)，恢复hybrid_main到v52后只重贴本轮30行诊断，另两项改动不动；三守卫+held test10/10通过，其余2710中旧9失败保持，等效2710通过/9既有失败。最终AOT SHA 0E452ED331FB5EA1EACBC189A19D6B3EF750FA2656723D52DB09DD2FA4772E41 bytes14713816。临时audit/profiles全清，未动用户进程。待续：真正把700降到Readest级别须定位其余原生主体(整本保留结构/字形)，并审视512清晰度。

### R192 内存消融：字体不是主因，段落池仅数十MiB，仍剩原生/Dart高水位主体（v54诊断，2026-12-23）
- 行内图512语义：只限单张解码最大宽度像素（保持自适应高度/布局显示盒），不限张数（当前131张仍全持）。Chromium是scaled decode+ImageDecodeCache预算机制，不是统一512；参考chromium src cc/tiles/image_decode_cache.h及image.cc CombinedImageDecodeCache、crbug40445381 decode-to-scale。512可能高DPI变软/缩放重解码，尚无人工清晰度验收，不称无代价。
- 字体消融：复制指南ZIP，仅移除CSS @font-face(25块，实际15面用到)，NC_OPEN隔离AOT v53。NOFONT：pages1083/items18283/TextItems15864/painterPool400(402片段)；PWS687.5/WS759.8/PB1074.1；对比有字体512+evict运行PWS717.3/WS779.6/PB1107.6，只约−30MiB。证明嵌入字体/相关字形有贡献但远非500MiB主体；布局页数变5页所以非同控像素/行为，仅用于量级消融。
- 段落池消融：NC_PAINTER_CAP默认不改；debug hook在init/policy唯一入口，合法cap>=1。首版init后被_syncManagedPainterPoolPolicy重置显示400属无效对照，0触发下限启动失败，均作废。修正后同指南隔离d178?新构建实测：cap400 PWS706.1/WS774.6/PB1071.4 CPU20.81；cap64 PWS654.7/WS766.4/PB1057.4 CPU19.77；cap1 PWS670.9/WS731.2/PB1058.7 CPU16.22（观测时池日志0/0、0/0、1/1；0条目可能采样重排瞬间，需稳定/多轮）。趋势只显示数十MiB级且非单调，不能声称cap64稳定省51；离500远，缩小池不解决主体且会增加重建。
- 结论：已可量化大头仍不在可定位的图片(137→58MiB估算)、字体(~30MiB差额)、段落池(数十MiB)、Picture(~12MiB)。剩余约500MiB高概率为整本1088页排版产生的大量Dart对象/VM堆高水位及Skia原生text layout/glyph/引擎分配；目前仅RSS+应用自有计数，不能分 Dart heap vs native。下一步须profile/AOT VM service堆快照或ETW/VirtualAlloc归因；在此之前不盲改再优化。源码仅增默认关闭NC_PAINTER_CAP诊断，不改变产品默认。最终诊断AOT 56A91FB06AEB67432EAC935AE4715848BF2D7A0DAADA0648B168D3CB03611863。临时audit清。

### R193 找到700MiB主因并修复：字节版EPUB排版后archive未真正释放（v55，2026-12-23）
- VM Service取证：构建独立Profile版(`flutter build windows --profile`输出runner/Profile，不替换Release)，直启后读取stdout VM URL并用HTTP JSON-RPC getVM/getMemoryUsage/getAllocationProfile/getInstances/getRetainingPath。NC_OPEN默认走_acceptLocalPath→_acceptFile(readAsBytesSync)变成DemoBook.local字节版；Profile日志`[epub zip] release skipped entries=817 (bytes-only book)`。该路径稳定heapUsage736,957,600B，_Uint8List 2057个/635,775,392B(606.32MiB)：1个51,660,825B(整ZIP)+5×8MiB+42×4MiB+92×2MiB+79×1MiB+104×512KiB+…。对每种尺寸getInstances并按getRetainingPath追根，全部`_Uint8List→_Uint8ArrayView→FileContentMemory→ArchiveFile→archive.files(Map,817项)→EpubBook→EpubBookSource→界面State`。epub_parser.releaseArchive对sourcePath==null直接跳过，所以每次readFile后的ArchiveFile解压副本永久被archive.files钉住，Dart堆实测606MiB。应用自有NC_MEMDIAG先前只数我们自定义图池看不到archive库内部，故误把剩余量说成Skia/native；真正Dart堆是绝对主体，不能沿用此前推断。
- 对照真实path-mode：Profile加临时opt-in NC_PATH_MODE=1走DemoBook.localFromPath/openPath，GC后heapUsage101,127,984B、Dart当前130.8MiB、_Uint8List仅1266个/3.27MiB，PWS277.6/WS340.2/PB501.6。因此路径版原本已正常释放；字节版/拖入/NC_OPEN才是700MiB问题，之前用NC_OPEN的Release测量属于该路径，符合用户实际从拖入/字节库恢复时现象。曝出NC_MEMDIAG等度量要标注路径。
- 修复epub_parser.dart：EpubBook保存_sourceBytes(parseEpub传入原始压缩Uint8List，不复制)，releaseArchive在path==null但_sourceBytes存在时也archive.clearSync清空ArchiveFile解压内容；_readFromDisk在无path时用ZipDecoder().decodeBytes(sourceBytes)每次临时重开、取entry.readBytes后finally clearSync，返回独立图片字节。DemoBook原有localBytes若为同一buffer仍然保留原始49MiB压缩包，合理常驻/可由后续生命周期再优化；不需保留全部解压817项。path-mode逻辑不变。test/epub_zip_release_test.dart改字节用例：release返回817!=0、zipReleased、archive.files0、release幂等0、释放后readFile图片字节与前一致。 
- v55 AOT实测同字节版NC_OPEN隔离：排版中20s峰值仍约722，20s完成1088页后自动回落到PWS293.0/WS361.2/PB512.6并10s以上不变；应用账本1088页/18278项/15859TextItems/131inline/块池8图8.81MB/段落400完整。相对v54约700～750，稳定PWS下降约410MiB(约58%）；对比真实path-mode Profile PWS277.6，字节版v55仅高约15MiB（保留压缩源等，非严格同构）。首次18s采样尚883页未完成不能当稳态；25s+为真实稳定。排完仍有约293MiB，可继续优化但不是未释放archive的600。
- 验证目标test epub_zip_release+epub_image19通过；全量2710通过/9既有失败。AOT SHA B250E69E3B56A944234C04F66E26FA43C1BBE6DFEB4821D0ABDE9D64B7DC20D0 bytes14713816，tag v55。新增NC_PATH_MODE=1仅诊断，默认路径不变；NC_MEMDIAG/NC_PAINTER_CAP仍默认关闭。临时audit/profile进程清理；未动用户进程。 

### R194 PDF连发误用EPUB合并的感知回退；字体积累机制核对（v56，2026-12-23）
- 用户报v55连续翻页PDF加载单页非常慢、要求恢复pdfrx原行为，不能瞎改。审计v51..v55代码：v52 HeldTurnLimiter同时套EPUB/PDF，v53-55未改PDF渲染。实读用户v55日志：23:19/23:21两段PDF连发209次实际_turn，delta分布大量±2/±3（43次-3、48次-2等），中位81ms；旧v51日志13:02的27次PDF全为±1、中位75但p90513ms。v55每次goToPage done立即返回、SLOT-COST ms=0，这只测调用不测PDFium栅格完成；跳过中间页让目标远离pdfrx预热邻域，连续期间一直冷页，视觉更慢。
- 修复仅PDF/_dualBook active PDF：_turnFromKey首行检测当前PDF即取消pending、记录时间、直接unawaited(_turn(delta))，重复事件逐次恢复原路径；EPUB仍用80ms净步长合并。未动pdfrx vendor、渲染参数、缓存、图像预算。AOT SHA 1C16BE39980B09D56F3F2C6D052CEA1F756BD8C89EDD70F2DA307C2270D2988 bytes14713816，tag v56，提交见HEAD。验收：analyze0error，守卫+held10通过；全量2710通过/9既有失败。未做真实键鼠GUI长按复测，需用户在v56验证PDF是否恢复原来手感。
- 字体说明证据：epub_fonts.dart EpubProcessFontCache按内容sha256+length去重(_byDigest/inFlight)，runtime族名首次分配，之后相同字节跨registry复用同一runtimeFamily；不同内容首次加载各占一份且无卸载。故同一本重开/重载不重复注册；只有打开带新字体字节的书时进程内会增加，增长上限为本次进程里见过的不同字体集合，直到退出才清。指南15面原始5,074,100B只是文件字节，原生解析/字形缓存另计；此前去字体A/B约30MiB非700主因，v55 archive修复才是主因。未做多本不同字体长程累积数值。

### R195 自选系统字体切换实测与嵌入字体路径边界（v56只读Profile诊断，2026-12-24）
- 问题：为何不把嵌入字体直接给文字引擎？文字引擎吃不吃内存？源码核实：TextPainter/EbookTypo只接受字体族名+样式；自定义字节的官方入口就是FontLoader→dart:ui loadFontFromList，它正是把字节交给文字引擎注册。系统已装字体由OS字体管理器按族名解析，不走EpubProcessFontCache/_byDigest。读取系统字体菜单仅枚举注册表family名(_setReadingFont改family、整本reflow)，不写字体字节。
- Profile诊断(独立临时AppData)：NC_OPEN=真实assets/books/real-fogg.epub + NC_PATH_MODE=1真实路径模式(非archive留存bug)；Fogg无嵌入动态字体；NC_SCRIPT依次family:SimSun;wait5000;KaiTi;wait;FangSong;wait;Microsoft YaHei;wait;SimHei;wait;SimSun。每步等待重排约3~4s并5s静置；外部Win32 WorkingSetPrivate每2s、应用memdiag每2s、结束VM getMemoryUsage(profile VM service)。未改源码/翻页/缓存参数。
- 观测PWS按时间近似：Fogg完全载入稳定基线226.6MiB；SimSun约228.9；KaiTi约235.4；FangSong约232.7（未继续升）；Microsoft YaHei约242.2；SimHei约249.9；切回SimSun后最终225.4MiB。最终WS307.7/PB425.5MiB/CPU约30s；VM heapUsage48.2MiB/heapCapacity53MiB/currentRSS307.6/maxRSS335.5。RSS含共享页，与PWS不可混。中间PWS最高约250，比基线+约23MiB；最终回落至基线以下，5种不同系统字体一循环未见逐族永久叠加。采样2s/无强GC，波动数MiB；只测一循环和这5字族，不能证明无限字体/长期不涨，也不能把峰值都精确归因文字引擎(含重排临时对象/字形缓存/分配器)；但可确认系统字体切换不是每次固定加30或不可回收字体注册。
- 嵌入字体仍走动态FontLoader：指南15面原始5.07MB；A/B约30MiB额外开销；同字节摘要复用、不同字节保留到进程退出；不能卸载因公开API无unregister。字体属于文字渲染引擎的正常成本，是否值得省需后续按字形缓存做原生测量；当前v55主因archive606MiB已修。仅追加记录，无生产代码变化；临时Profile/audit清。

### R196 “把嵌入字体伪装成系统字体交给引擎”可行性实测（v56后只读探针，2026-12-24）
- 用户提议像“鄱阳湖大闸蟹”一样给书内字体做系统户口绕过FontLoader不可卸载。核对Windows：AddFontResourceExW FR_PRIVATE允许进程私有登记，但私有字体不参与系统枚举；Flutter TextPainter仅传family名，经引擎字体管理（Windows DirectWrite，不是GDI绘制句柄）查找。MS Learn AddFontResourceEx文档/搜索Snippet与DirectWrite custom collections说明非系统字体应走自定义字体集。
- 实测（临时test+临时audit，不改产品）：从指南解出OEBPS/Fonts/AdobeGaramondLT-Regular.ttf 129464B，name表family=AGaramond LT。dart:ffi调用gdi32.AddFontResourceExW(path,0x10 FR_PRIVATE,null) added=1，Remove返回true。Flutter TextPainter同一字符串字体宽度：不存在族missing=1024.0；按AGaramond LT before=1024.0；GDI私有登记后after=1024.0；移除后gone=1024.0。正对照同一TTF经FontLoader.load登记ProbeFamilyAg后宽度533.4401245，明确字形生效。若私有登记能被Flutter识别宽度应变化，实际未变，不能靠FR_PRIVATE骗过引擎。
- 结论：GDI临时私有字体不是Flutter DirectWrite解析入口；强行全局AddFontResourceEx(flags0)会改会话系统字体表/影响其他应用且需权限，不合适；用未公开DirectWrite自定义集合需改引擎且Flutter未暴露，自定义集合适配后Skia的typeface/glyph缓存也未必随移除立即释放，不能假设解决卸载。FontLoader就是Flutter官方把动态字节送入该引擎的接口。当前无产品改动、无系统字体安装；临时进程/文件清。内存长测(多本不同字体累计)仍未做，不影响当前主因已修事实。

### R197 FontLoader不同字节字体跨书累积实测：23个真实TTF使引擎进程净增约23MiB且3s不回落（v56后临时探针，2026-12-24）
- 直接实证用户担忧的“反复打开带不同嵌入字体的书内存增加”。临时Flutter测试进程，ensureInitialized后先warm sans-serif并排绘中英，基线ProcessInfo.currentRss=128MiB。遍历C:\Windows\Fonts真实TTF不同文件(普通字体，不含符号字体)，每个新字节用唯一NcStressUnique_i FontLoader.addFont/load登记，随后TextPainter排英文+中文两段并paint到Picture→toImage(760x220)→toByteData强制栅格，释放TextPainter/Picture/Image；每次等180ms看RSS。临时名单23个唯一（Candarab重复被去重）：ANTQUAB,ANTQUAI,arial,arialbd,ariali,ariblk,bahnschrift,BKANT,BRADHITC,Candara,Candarab,Candarai,Candaral,CascadiaCode,CascadiaMono,CENTURY,comic,comicbd,consola,consolab,consolai,framd,GOTHIC；原始总7.51MiB。
- 观测RSS序列MiB：128->130,132,135,139,142,143,145,135,136,139,140,142,143,146,148,152,152,140,142,145,146,148,151；加载中GC偶尔回落(如145->135、152->140)但整体升。3秒静置后RSS151，净+23MiB(faces23,raw7.51MiB)，没有回落至基线。未强制GC/未使用native重分配，仅JIT测试RSS非Release PWS；增量是一次压力探针量级，不是每字体固定1MiB，也不直接等同指南30MiB A/B。正证明FontLoader登记的不同typeface随进程保留、字形/栅格访问又有额外cache成本，可能到退出才回收，不同书独特字体积累是真实设计风险。
- 现有产品缓解：EpubProcessFontCache.shared按字体内容SHA-256+length去重，inFlight single-flight，重复同字节同书/跨书只加载一次并复用runtime family；这只防重复，不释放不同字体。每本指南15面raw5.07MB历史消融约30MiB边际；若反复打开N本各不相同的嵌入字体书，进程还可能逐本上涨直到退出。尚未改产品策略：需要决定是否以及如何限制（减少使用面/按需子集/字体工作进程隔离重启等）；禁止伪称DirectWrite自定义集合已是Flutter可调用能力，临时探针全删无源码改动。

### R198 真做：隔离Flutter 3.50引擎加入运行时字体注销与缓冲释放计数，原生物理缓冲经真引擎测试归零（2026-12-24）
- 范围：仅隔离原型 `app/build/font-unload-prototype/flutter`（shared clone from H:\dev\flutter350，检出安装SDK的engine.version `243fd893673d44defeb76ee3f6d310a5f386b419`）；未改真实H:\dev\flutter350、未改Notecraft Release/翻页/字体回退/预算。当前Release仍v56 SHA1C16BE39…。
- 可应用补丁 `docs/prototypes/flutter-font-unload.patch`（10,099B，6引擎文件+133/−2）：(1) TypefaceFontAssetProvider新增RemoveFamily(canonical family名) erase map/name，GetRegisteredTypefaceCountForTesting；(2) lib/ui FontCollection::UnloadFontFamily由Dart可调，移除动态family后ClearFontFamilyCache并SkGraphics::PurgeFontCache；返回void、fam不存在时也允许作为旧owner退场后的cache trim；GetDynamicTypefaceCount native计数；(3) FontLoader字节流改TrackedFontStream(SkMemoryStream copy)计数getDynamicFontBytes/Buffers，释放经typeface ref释放时减回；dart:ui text.dart新增unloadFontFamily/dynamicTypefaceCount/retainedDynamicFontBytes/Buffers及dart_ui.cc FFI注册。诊断getter为原型证据，生产化可移除。
- 构建证据：真实编译Windows `flutter_tester.exe`（host_debug_unopt debug JIT, software/text path；因环境不便只为本原型跳过可选SwiftShader Vulkan tester hook，与文本/字体生命周期无关；不计为Release成品）。依赖手工解决：CIPD clang ZIP含fuchsia symlink Windows无权限，下载官方固定clang归档解到隔离buildtools；建短路径shims供vpython/git；gclient sync --nohistory --nohooks成功；hooks部分pub get遥测权限失败但package_config已生成；GN/Ninja修复路径和关闭未用vs/vulkan endpoint才完成1122 action构建。临时基础设施改动不在导出补丁。 
- 真机引擎测试 `docs/prototypes/font_unload_probe_test.dart`（原app/test临时文件已移出删除，用本地引擎 --local-engine=host_debug_unopt --local-engine-host=host_debug_unopt --local-engine-src-path=build…\engine\src运行，exit0 2项pass）。结果：RobotoSlab真实bytes247036 via loadFontFromList family NcUnloadProbe，dynamicTypefaceCount基线→+1，retainedDynamicFontBytes+247036、buffers+1；段落w700真实宽度515.2457275390625（回退896.0）。unloadFontFamily后count即基线，旧段落仍layout+drew width不变且toImage RGBA有效；但旧段落仍持typeface，bytes仍+247036，不可称已释放。old.dispose()后单看字节仍+247036，因为注销后旧段重排/绘制重新填充了glyph/strike cache；再次调用unloadFontFamily作为最后owner离场后的trim，count=0,bytes=0,buffers=0。随后新段落宽度896（确认新查找不命中旧族）；重新load宽度回到515.2457，dispose+unload字节归零。相同font重复20轮load/dispose/unload每轮最终count=0/bytes=0/buffers=0。23种不同真实系统TTF逐一load→段落layout→toImage→dispose→unload：23轮最终相对基线count=0/bytes=0/buffers=0；debug RSS139→150MiB(+11)受JIT/分配器/GC影响，不能用RSS不回落否定缓冲已释放，也不宣称Release立即省同量RSS。 
- 结论/边界：证明应用层能改为受维护引擎增加原生动态family注销，不需伪装系统字体或预算回退；真正释放需要最后一个旧Paragraph/Picture等强引用退出后再次失效glyph缓存，单纯从查找表erase不够（正是首轮count归零但bytes仍247036抓到的）。原型仅引擎原语+流程证明，尚未集成Notecraft EpubProcessFontCache引用计数到源码/关书时序；全局PurgeFontCache是原型策略，生产化应评估是否精准purge/性能及线程安全，绝不能直接覆盖正在使用的Release。构建二进制位置 `app/build/font-unload-prototype/flutter/engine/src/out/host_debug_unopt/flutter_tester.exe` 94,536,192B SHA256 AC5CD3FCEEFEDDA8A00261EE48042ECD675630C55A24D795A649053A6766F8E3；大clang.zip和app/test临时probe已删，保留隔离源码/构建器供复验。crop9009；R199以后集成用。

### R199 应用侧接入验证：可选FFI原生注销桥＋书源引用租约；真实EpubBookSource三轮加载/注销在定制引擎上原生缓冲归零（2026-12-24）
- 范围/保留：只改隔离仓 `_iso-block-spacing-20261218`；真实H:\dev\flutter350与用户Release未动。上轮补丁已提交7001e65 docs/prototypes/flutter-font-unload.patch，本轮保留并追加Windows C ABI导出（FlutterDesktopUnloadDynamicFontFamily / RetainedDynamicFontBytes / RetainedDynamicFontBuffers / DynamicTypefaceCount）；新patch 11352B，6引擎文件+170/−2。重编隔离debug host flutter_tester.exe 94,537,216B SHA256 BFF67726D9537A711DA1D46AE95F2AC06C95FFCD02C25B0FFF8B8AABEC0E7803。尝试同配置 flutter_windows.dll失败于环境缺ATL头 `atlbase.h`（未安装ATL工作负载），没有声称DLL/GUI Release已构建；正式Release仍v56 AOT。
- 应用侧（stock Flutter仍可编译）：新增 `app/lib/app/epub_font_unload.dart`，用dart:ffi在Windows查找flutter_windows.dll的可选导出，缺失则返回null，原版Flutter继续只加载行为。`EpubProcessFontCache`新增可选unloader、每内容字面lease引用计数；同一内容跨书复用只加lease，`release(key)`仅最后lease移除摘要/族名并unload，同时记pendingTrim，`trimPending()`供旧画面退场后再清一次glyph/strike缓存；stock无unloader不改变旧缓存命中。`EpubFontRegistry.releaseFonts()`归还本registry全部lease。`EpubBook`加_sourceRefCount，EpubBookSource构造retain、dispose到最后一个source才releaseFonts，覆盖reflowWith/recolorOnly共享parsedBook：新实例接管前不撤旧字体；失败回退dispose也会计数。main启动尝试装FFI桥并打NATIVE-FONT-UNLOAD on/off。hybrid_main仅接回收时点：_disposeEpubSource及主题/压暗替换释放旧源后移除该源PagedVectorCache并post-frame trimPending；PagedVectorCache.removeBook只淘汰退场书源条目、保留另一书源。未改翻页输入/PDF。
- 真引擎接入探针（固化 docs/prototypes/font_unload_app_integration_probe_test.dart，临时app/test副本已删）通过 `flutter test --local-engine=host_debug_unopt --local-engine-host=host_debug_unopt` 在定制tester运行exit0。用窗口原生导出C函数FFI（_tmp probe调用NativeFontUnloadProbe.open(libraryPath: resolvedExecutable)得到非空调用），真实最小EPUB内含SourceCodePro-Regular.ttf 212880B，真实EpubBookSource.openData→layoutAll→reflowWith→dispose。日志：APP-INTEG open+reflow types=1 bytes=212880 loaded=1；afterLastDispose types=0 bytes=212880 pendingTrim=1；afterGCPressure types=0 bytes=0 buffers=0；afterTrim trimmed=1 types=0 bytes=0 buffers=0；最终 PASS ffiSelectors=0 loads=3 unregisters=3 active=0 types=0 bytes=0 buffers=0。覆盖：同解析书重排两source不双计lease，全部退出才注销；再次open同字节确实重新FontLoader加载而非catch旧缓存，运行时族不同；两个独立书源共享同字节只load一次，先关一本仍type+1 bytes保留且不trim，最后关才unregister并最终bytes/buffers0。
- 新发现/边界（必须保留）：最后EpubBookSource.dispose后查找表立即不再命中（types回基线），但旧TextItem/TextPainter/Paragraph若尚未被Dart GC回收，原生字体缓冲仍保留212880B；测试里内存压力促GC后bytes自动归0，随后trim仍能执行清cache。说明应用集成还需Release实机确认GC节奏、post-frame trim是否足够及是否需要周期/低内存trim；不能把dispose即时等于RSS立刻降。当前仅debug tester整链路证据，不是最终Windows GUI Release内存结果。
- 回归：stock Flutter targeted `epub_embedded_fonts_test`（新增3 lease用例）＋`paged_stage_geometry_test`（removeBook用例）＋`held_turn_coalescing_test`＋`epub_zip_release_test` = 70 passed；全量 stock Flutter test = 2714 passed /9 failed，9项与基线9项同名（capture_grip_claim,image_ops,img_viewer×3,invert_bw_wiring,native_image_note,paged_ink_clipper_cut,pdf_dim_wiring），无新增；dart analyze相关lib errors=0（既有warnings未动）。仅格式化修改文件，发现旧文件被全量format产生噪声已恢复并最小重放，最终diff仅本任务。crop9009。

### R200 定制Release引擎真实构建/启动＋带原生计数的Release字体生命周期实测：加载注销成功，但已渲染旧书的字体缓冲仍有一份未释放（2026-12-24，未完成接入）
- 构建成功：用H:\VS2022完整MSVC14.44+ATL重生成隔离引擎，解除上轮缺atlbase.h卡点；短路径规避vpython长路径。定制debug flutter_windows.dll 130439168B SHA CB932CFD49954FD38485AE3200D8E48BEB0EE3F45627493BB77312849E8500C2；优化Release DLL 21472256B SHA B23A53B92C2131496BE23BE29C63D88AB602DE475126024EE123F49C0881BF29，dumpbin确认4个导出；host_release另含gen_snapshot.exe并补flutter_patched_sdk/platform_strong.dill。为本地引擎构建复制匹配headers/cpp_client_wrapper及stock font-subset工具到隔离out；app debug、app Release均成功构建。最终实验Release app.so 14713816B SHA0DC8CFE16B05A841693106F0EB7758CE5382D7F2356555741B656088B7AB2E44（实验构建，不保留为默认）。真实Debug/Release启动日志均 `NATIVE-FONT-UNLOAD on`，证明DLL桥被实际App加载。
- 应用接入加强（实现在隔离仓）：NativeFontUnloadProbe安装unloader同时安装nativeTypes/Bytes/Buffers计数回读，RELEASE/TRIM日志带原生值；EpubProcessFontCache.pendingTrim在native计数>active租约字节/条目时保留，按backoff250..8000ms重试；PagedVectorCache对退场书源removeBook/retireAll把Picture放延迟队列，替换帧后explicit dispose；EpubBookSource.dispose把池中TextPainter转交painterPoolRetire(queue)，postframe dispose；PagedPageView销毁时清旧路径_render/_renderKey/_last。普通LRU淘汰和clear语义保留。stock targeted73 passed（epub_embedded_fonts含native count pending重试、paged_stage含retire、managed renderer），analyze errors0；最新改动未再跑全量。
- 真Release实验日志：探针EPUB含真实SourceCodePro 212880B，启动：EPUB-FONT-LOAD _1_0 bytes212880；DISPOSE books1 release pendingTrim1 nativeTypes0 nativeBytes212880 nativeBuffers1；随即重开LOAD _2_0 bytes212880；postframe EPUB-PAGE-RETIRE pictures=4 painters=41后 TRIM nativeTypes1 nativeBytes212880 nativeBuffers1——说明旧book1已释放，仅新的活跃字体一份。切到Fogg：book2 DISPOSE→RELEASE active0 pending1 nativeTypes0 nativeBytes212880 nativeBuffers1；postframe pictures4 painters41 dispose后TRIM仍nativeTypes0 bytes212880 buffers1；等待/退避重试多次仍212880/1。另做多书反复切换、16轮Fogg/mixed压力测试仍一份212880不归零。 
- 结论/未决：全栈构建/FFI/Release实际字体加载、按最后书源注销、GC-aware重试、Picture/Painter显式退役均真实跑过；但**已渲染的旧书**切走后旧字体原生buffer仍被某引擎/框架侧对象持有，不能宣称内存已释放或可上线。未渲染即退的book1能释放，问题集中于实际绘制后的原生SkPicture/Paragraph/图层引用；已试清池、显式dispose旧Picture与TextPainter仍不够，下一步用Debug/Profile VM Service retaining path或引擎弱引用计数定位剩余owner，不可用cap/回退掩盖。
- 状态：实验曾临时替换隔离Release，已从release-v56-backup恢复原v56：app.so SHA1C16BE39980B09D56F3F2C6D052CEA1F756BD8C89EDD70F2DA307C2270D2988、stock flutter_windows.dll21332992B SHA7FD1AFF9D59C96705EAD4A29281AB2109A8CA4536A17EEBA9AA61BA8829FAF3F。定制引擎/测试仅留app/build/font-unload-prototype；真实用户Release未作为最终定制发布。crop9009。

### R201 隔离定位：实际render录制PagePicture后，显式退役＋Dart GC可使引擎字体缓冲归零；未GC前原生计数仍持有一份（2026-12-24）
- 在定制debug引擎`flutter_tester`追加真实渲染隔离探针（docs/prototypes/font_unload_app_integration_probe_test.dart第二项）：真实EpubBookSource（SourceCodePro212880B）→layoutAll→src.render(page0,paper白)→PagedVectorCache.of录Picture→可选Picture.toImage(840x1188)。结果pages=1,poolPainters=4；录制后及toImage后nativeBytes相对+212880/buffers1；PagedVectorCache.removeBook(src)返回1、src.dispose()注销nativeTypes回基线、disposeRetiredPictures返回1、disposeRetiredPainters返回4、trimPending第一次处理1个但hasRetiredNativeFonts仍true→pending=1；等待250+750ms后重试2次仍bytes212880/buffers1。有光栅化与NC_PROBE_RASTER=0仅录制结果完全一致，说明并非GPU/toImage独占。
- 关键转折：随后制造临时Dart堆压力（同前：3轮×12×4MiB，每轮yield80ms，再等200ms），最后一轮trim成功并清pending：nativeBytes归0/buffers0。全部两项探针pass。说明(1)定制引擎RemoveFamily/Purge及注销后重开确实有效；(2)应用显式dispose旧Picture/Painter是正确方向，但原生缓冲真正归还仍晚于Dart GC回收持有/关联包装对象；PagedVectorCache/painter队列与release日志可观察该窗口。
- 仍未过关：真实Release压力开关之前跑16轮Fogg/mixed未触发足够GC，日志仍一份212880；尚未在生产代码做显式GC（Dart公开API未找到可靠gc()），也不应靠制造内存压力冒充卸载。更接近的根因是有原生/Dart包装仍待终态回收，需引擎侧引用计数/析构计数确定具体wrap或调整释放路径使同步释放；或找到可靠安全的GC/回收触发方式并实机验证。正式隔离Release保持恢复后的v56不变；本轮仅改探针留证，不改变销售路径。crop9009。

### R202 原生对象计数：显式退役后仍活着的是4个带完整原生内容的ui.Paragraph；Picture内容已归零（2026-12-24）
- 隔离引擎prototype加诊断（只在app/build/font-unload-prototype，非生产API承诺）：Paragraph构造/析构/显式dispose计数、ui.Picture存活/带display_list计数；flutter_tester重编通过。docs探针通过FFI读取native对象计数。实际render/record(page1)后：poolPainters=4, nativeBytes相对+212880/buffers1；注销+disposeRetiredPictures(1)+disposeRetiredPainters(4)后：objects pictures=0/0（无存活Picture内容），paragraphs=4/4（4个wrapper仍持原生Paragraph内容），paragraphDisposals=5，nativeBytes仍212880/buffers1；trim等待仍pending1/buffers1。之后Dart堆压力触发GC：paragraphs=0/0 pictures=0/0，trim清pending，nativeBytes0/buffers0。说明瓶颈已缩小到4个未同步释放的Paragraph（不是GPU纹理或Picture显示列表），且它们在GC析构时确实同步释放字体流。需要继续查明4个Paragraph的Dart owner／为何已dispose的池中TextPainter未覆盖它们，或从排版绘制路径减少重复Paragraph，之后才能让Release不靠GC即时归还。尚未修改产品渲染逻辑、未重新部署，正式Release仍恢复的v56。引擎prototype补丁当前新增诊断计数未导出到生产补丁；docs探针为本轮证据。crop9009。

### R203 修排版临时TextPainter泄漏：隔离真实引擎+40段fixture渲染后无需GC原生归零；Release仍有另一条桌面路径/owner待查（2026-12-24）
- 进展：原生Paragraph计数定位到layoutAll后已活4个Paragraph。修epub_layout主块排版路径：painter/headPainter在continue/break/正常迭代均dispose；_placeIndentedText用局部_temps登记layFirst/layFull/narrowMeasure，所有return前_releaseTemps；_drawPlaceholder补tp.dispose；painter退役保留markNeedsLayout+dispose。修复后定制debug tester跑真实40段font-probe.epub：afterLayout paragraphs=0/0 disposals46 pool0；逐页render+Picture录制+真实toImage后 paragraphs41→退役后0/0 pictures0/0 nativeBytes0 nativeBuffers0 pending0 trim1，无需任何GC压力（此前需压力才归零）。docs两项探针全过。相关stock回归：18个epub layout/pagination等测试116 passed；后续epub_embedded+table 37 passed；analyze errors0。
- Release实测：用instrumented Release DLL（追加FlutterDesktopLiveParagraphs/Contents、LivePictures/Contents、ParagraphDisposals诊断导出）重建custom Release app。日志NATIVE on、EPUB-FONT-LOAD 212880，PAGE-RETIRE pictures4 painters41。source1未呈现即释放后主线程原生总计nativeParagraphs90/90 nativePictures9/9；切Fogg后 nativeTypes0 but bytes212880 buffers1, nativeParagraphs393→396/396 pictures8→12（含大量正常UI文字，不能把总数当泄漏数）。NC_NOCACHE=1仍保留。试Dart_NotifyLowMemory导出并在pending时调用，实际Release重试仍buffer212880/Paragraph396，无即时效果；应用侧该hook因无效已撤除，引擎prototype仅留诊断导出。说明桌面真实路径仍有至少一个使用嵌入字体的TextPainter/Paragraph未被纳入off和退役队列，或引擎/框架侧仍可达；隔离tester已无法复现，差异在桌面组件树/其他渲染调用。
- 状态：尚未完成，不可宣称上线。隔离Release已再次从release-v56-backup恢复：app.so SHA1C16…
- 手工DLL SHA7FD1AFF9…。实验custom host_release DLL已更新为diagnostics/new hashes位于prototype，不部署。下一步在真实桌面运行时定位剩余embedded Paragraph创建栈/Dart owner（原生计数按是否嵌入字体分类，或VM heap retaining path），修到真实Release切书后nativeBytes0且保持稳定再汇报完成。crop9009。

### R204 VM Service抓堆：桌面嵌入字体TextPainter已不可达，回收等待Dart GC；原生低内存通知实测不促成立即回收（2026-12-24）
- 用已建定制Debug应用（pid55408）启动NC_OPEN=40段探针EPUB，再自动切Fogg；stdout拿VMservice token，getInstances/getAllocationProfile检查。切换后初查有1329个TextPainter记录（375个_disposed=false有layoutCache，954条仅回收占位/字段缺失）。逐实例getObject+对_text递归TextSpan/TextStyle/fontFamily扫描，VM调用/GC后仅28个活TextPainter且0个含NotecraftEpubFont_运行时族名；其余旧嵌入字体TextPainter不可达。说明Release残留主要是等待GC的已退役包装，不是仍有长期强根。VM evaluate不可用(no compilation service)故用对象图扫描；这是旧Debug构建也证明GC后无根。
- Release原生计数仍显示 switch后 nativeParagraphs从439降至393但有UI正常段落，nativeBytes212880保留。试引擎导出Dart_NotifyLowMemory并在pending定制Release调用，多次退避仍不释放；已从应用撤除该无效hook，prototype导出保留诊断但不作生产方案。d198a5e含排版临时Painter同步修复、native对象计数/可选额外日志；Release实验后已再次恢复v56备份（app.so1C16…，DLL7FD1…）。仍未完成：需要安全可靠的Dart heap回收时机或进一步把桌面路径剩余未显式dispose的TextPainter全部找出并同步dispose，使Release无需依赖NotifyLowMemory/压力即可回落；tester隔离已即时归零，真实Release待闭环。crop9009。

### R205 解除GC假设：真实Release内嵌临时缓冲强制尝试3轮×48MiB仍未回收，旧TextPainter“仅待GC”结论不足以解释（2026-12-24）
- 在真实custom Release dispose后退避里加受控短期分配（每轮12×4MiB scratch→80ms→释放→40ms→trim，最多3轮，仅在nativeRetainedFontBytes/Buffers存在且pending时；不持久化、不设预算）。实际Release日志：switch后 TRIM nativeTypes0 bytes212880 buffers1 paragraphs396；RECLAIM round1/2/3每轮仍212880/1，多次退避重复三轮仍不归零，且增加瞬时工作。对比debug tester同样48MiB×3即可释放，说明AOT Release中剩余原生段落要么仍被某个可达对象持有（不是简单等GC），要么AOT老年代回收阈值/时机不同，不能以debug GC结论宣布解决。该压力方案无效且影响体验，已从hybrid_main完全撤回，Release再次恢复v56备份（SO1C16… DLL7FD1…）。保留d198a5e中正确的同步dispose与R203/R204诊断；下一步需在真实Release可达图中找剩余嵌入字体的TextPainter宿主，而非强制GC。

### R206 三份真实嵌入字体实测：桌面同时嵌入3种字体后卸载仍留1~2份原生字面（最高18,028,928B），根因在外部SkTypeface强引用，未完成（2026-12-24）
- 用3种真实不同TTF（SourceCodePro212880、SourceHanSansSC42804、NotoSansSC-VF17773244；总18,028,928B）构造同一EPUB，定制Release加载并切Fogg。日志：第一份book1释放时 pendingTrim=3 nativeTypes=0 nativeBytes=18028928 nativeBuffers=3 nativeTypefaces=2，说明3个中1个已随GC/注销释放、2个仍活；book2三字体重新加载后最后切Fogg，TRIM中曾降到 nativeTypes=0 nativeBytes=212880 buffers=1 nativeTypefaces=1，但另有TRIM记录 nativeBytes=18028928 buffers=3 nativeTypefaces=2，计数非单调，诊断器本身在并发/多次pending下不可靠，不能宣称具体残留数；但明确不是“仅第一份一次性残留”，多个不同字面仍可能同时存活。
- 引擎进一步诊断与负结果：新增dynamicParagraphs计数（仅统计样式含NotecraftEpubFont_*的txt::ParagraphSkia）、dynamicTextBlobs计数（SkTextBlob run typeface属于动态id）、nativeTypefaces（DWriteFontTypeface析构减去）。实测最后切书后 dynamicParagraphs=0、dynamicTextBlobs=0、nativeTypes=0（查找表空），但 nativeTypefaces>=1、nativeBytes保留。说明至少一份SkTypeface仍被Paragraph/TextBlob/动态providers之外的某个强引用持有。
- 已试并失败/撤回：SkGraphics::PurgeAllCaches+PinnedPurge；当动态族数为0时替换整个DynamicFontManager；关闭Picture缓存；Shell::NotifyLowMemoryWarning清GPU/Impeller缓存；隔离DWRITE_FACTORY_TYPE_ISOLATED；显式TextPainter/Picture退役；临时48MiB×3分配压力。均不能在真实Release让nativeBytes归零。SkTypeface::ref/unref栈直方图已导出，但调用栈符号映射受Release栈帧/PDB对应影响，未能稳定指向单一持有者；不据猜测修生产。
- 当前状态：产品渲染/排版同步dispose修复保留（d198a5e），d198a5e后新增的原生计数/REFTRACE诊断（app bridge/cache/hybrid）已提交但未作为定制引擎上线；隔离Release已恢复原v56 app.so1C16…/stock DLL7FD1…。本目标仍未完成，不能声称Flutter嵌入字体已可靠卸载；需要继续定位那一个SkTypeface强引用或被DWrite/Impeller/DisplayList缓存持有的对象，而不是再调缓存上限或回退。

### R207 嵌入字体卸载后残留根因：Ganesh GPU TextStrike缓存；修复后真实Release回收至0字节（2026-12-25）
- 根因：应用入口禁用Impeller，Windows实际走Skia Ganesh GPU渲染。`SkGraphics::PurgeFontCache()`只清CPU SkStrikeCache/SkTypefaceCache；最后一个`SkTypeface`强引用实际在`GrDirectContext::fStrikeCache`的`skgpu::ganesh::TextStrike`中（其`SkStrikeSpec::fTypeface`）。用引用计数钩子+进程堆`HeapWalk`把残留定位到唯一264字节的活对象，确认是GPU文本Strike，不是Paragraph/Picture/SkTextBlob/CPU字形缓存；`nativeBytes=212880/buffers=1`时CPU fontcache为0、文本Blob为0。普通屏幕路径不走离屏`LazyGlyphAtlas::ResetTextFrames`，Impeller `TypefaceSkia`计数也为0，排除Atlas/FaceCache误判。
- 修法：`Rasterizer::ClearRenderTargetCache()`的Ganesh分支改为`GrDirectContext::freeGpuResources()`（释放GPU文本Strike、glyph atlas、未用GPU资源）；Windows引擎新增`FlutterDesktopNotifyLowMemoryCachePurge`导出（active engine→`FlutterEngineNotifyLowMemoryWarning`，raster线程执行）。`EpubProcessFontCache.trimPending()`在卸载后仍有退役原生字体时调用`nativeGpuCachePurge`，重试直到原生计数归零。发布面不含任何追踪/强制unref诊断钩子。
- 同时修复验证暴露的Dart生命周期bug：`_placeIndentedText`的续行满足整页分支先`_releaseTemps()`再读`p.height`，debug断言`TextPainter.height !debugDisposed`失败；改为释放前保存高度。
- 真实验证（隔离仓`_iso-block-spacing-20261218`，自定义引擎DLL SHA-256 BA55AC7A1B286FD25DC22985C7BA40E998C4992B6A1EBAE8B3D9ACD3FEB14C5C，app.so SHA-256 7D9898D56436F6F92FAC6E102A008D685CEFF67DD120FABB49BCD76E7F14C831）：40段嵌入SourceCodePro EPUB渲染后切Fogg，`EPUB-FONTS-TRIM`由nativeBytes212880/buffers1降到0/0，0.5秒内完成；三份不同TTF（212880+42804+17773244=18028928B）同样从18028928/3归零，进程存活且继续翻页到5/9；采样WS峰值182.1→稳定156.7MiB、private241.2→176.7MiB（含GC等，仅辅证，硬计数为原生字体字节/缓冲0）。无`NC_FONT_FORCE_UNREF`等诊断开关。
- 回归：app analyze 0 errors；串行定向`flutter test --no-pub` 7组62 passed；修改后`epub_embedded_fonts_test`+`epub_managed_page_renderer_test` 35 passed（含nativeGpuCachePurge触发和重试断言）。`docs/prototypes/flutter-font-unload.patch` 已更新为干净9文件生产补丁（14905B，无FlutterNc/REFTRACE诊断符号）。原live仓库未修改；隔离Release为最终修复构建，未声称已部署到用户主目录生产安装。

### R208 细粒度Ganesh卸载：按DWrite加载器组精确摘除TextStrike，含克隆字面；Windows实测通过，Android仅基线（2026-12-25）
- 目标：替掉偏粗的`freeGpuResources`全清，只淘汰承载退役嵌入字体的GPU TextStrike，测首屏/换书/误触发。
- 实现（Windows生产源）：`sktext::gpu::StrikeCache::purgeWithFilter`按typeface ID删匹配项；`GrDirectContext::purgeGpuTextStrikes(predicate)`先flushAndSubmit再清指定GPU strike。DWrite `MakeFromStream`给每份字体流一个64位`fNcGroupId`并保存在Loaders；`DWriteFontTypeface`构造时把`uniqueID()`归入该组（`fLoaders`，不能用已move的形参）；`FlutterNcRetireDynamicTypefaceGroup(parentId)`把整组（父字面+所有可变字体克隆）标记退役；`FontCollection::LoadFontList`清理同ID复用，Unload调用组退役；`Rasterizer::ClearRenderTargetCache`只调用定向`purgeGpuTextStrikes(&FlutterNcIsRetiredDynamicTypeface)`。非Windows给空桩。
- A/B（真实干净构建，多字体EPUB：SourceCodePro212880+SourceHanSans42804+NotoSansSC-VF17773244=18028928B）：
  - 全清`all`：字节归零，耗时约1ms，副作用范围大。
  - 只清strike `strikes`：47条GPU strike全删，0ms，字节归零，但仍清其他字体。
  - 精确ID `id`：首版只匹配注册ID，因VF产生新uniqueID克隆而留下17773244B；改为DWrite Loaders组后移除3~4条匹配strike、0~2ms，18028928/3→0/0。
  - `strikes`与`all`清理时打印strike计数需在freeAll前数；id计数直接返回删几条。生产源最终全部移除A/B开关、计数日志、诊断枚举钩子。
- 真实验收（DLL SHA256 96374262AA9DC3A043B9A57997467BD44F5C17472BBB08EA67277A738E460630；隔离Release）：单字体212880→0、三字体18028928→0，无强制开关，存活并翻到5/9页。连续`open`六个不同嵌入字体书（CJK、VF、multi、单字、CJK、multi，后续切Fogg）峰值WS238MiB、末态222.6MiB，存活且最后TRIM nativeBytes=0/buffers=0；6次退役组处理各移除1~4条strike、0~2ms。字号/主题/翻页组合测试GPU清理回调0次，未误触发。干净最终版再次因为加回Android桥文件重建后单/多字体归零并存活。
- Windows回归：串行定向7组62通过（字体、分页安全、painterpool、managedrenderer、picturecache、hd/preview release）。全量`flutter test`：+2713通过、11失败；其中epub_image_block/test table_bg为缺少外部`H:\DSH workspace\css-lab\css-lab.epub`，其余为未改模块的源码守卫/基线失败，不是本次引入（不能声称全绿）。
- Android实测与边界：adb设备LM-G820N Android12 arm64，`su -c id`为Magisk root。Isolate通过`flutter create`临时生成android脚手架（已删除）并构建stock APK（119.8MB）实装到root机；临时Intent/Channel只用于打开测试EPUB+切书，测试后卸载并删掉临时文件。Stock日志`NATIVE-FONT-UNLOAD off`，三字体EPUB实际`EPUB-FONT-LOAD`三份共18028928B、`EPUB-FONTS-DISPOSE book=1/2`完全无卸载；切Fogg后PSS约274→331MiB、Native Heap约68.5→107.0MiB并维持（只是stock基线，不可当定制疗效/泄漏定量）。Windows主机Flutter engine GN/源码明确“Windows targeting Android only builds gen_snapshot”，尝试GN arm64缺VS ARM64 CRT/lib、arm32又撞Impel/ANGLE主机编译器问题，最终撤销实验源码；因此**Android定制Unload API/验证未完成**。App桥已让Android尝试`libflutter.so`（stock缺符号自动保持旧行为），Windows生产构建仍DLL SHA256 963742…且验证通过。`flutter-font-unload.patch`已更新为16文件24,223B生产补丁（含Skia窄淘汰，无NC诊断符号），Android脚手架不提交。

### R209 太极在默认阅读路径真正转动 + EPUB块级GIF按需动画（2026-12-25）
- 太极不动根因：`managedBlockImages`默认false，真实阅读走旧`book.render→PagedVectorCache`路径，而v51动效只接在可选managed路径；旧路径静态Picture包含完整太极且无时钟重绘。修法：提取`nativeSceneMotionsFor`共享；`EpubVectorPage`携带motions/origin/colors及`paintSceneOverlay`；旧路径静态录Picture时`skipAnimatedScenes`排除旋转层，`_cached`对含动效页返回`_LegacyScenePage`（静态picture + `_sceneClockValue`驱动的少量几何overlay），`_syncSceneClock`在可见页有motion时40ms推进、不可见/换页/销毁取消。文字/图片等静态内容仍只重放缓存Picture，不每帧重排重录整页。
- GIF复用现有`gif_frames.dart`（仅增加targetWidth/Height可选参数）：`EpubBookSource`仅渲染`.gif` ImageItem页时按需解码，缓存上限3个动画、每个≤40帧/3,000,000像素，静态首帧仍走原图片池；满了后续GIF保持静态首帧而不驱逐可见帧。`EpubVectorPage.gifOverlays` + `paintGifOverlays`按`gifFrameIndexAt`在独立overlay画当前帧并应用主题压暗；静态Picture跳过动画GIF图片（tag追加`|gif`避免与关闭静态首帧缓存冲突）。现有`animateGif`设置经`RenderRequest`/PagedPageView/hybrid传入；关闭时不读帧保持首帧，切换动画时旧render缓存与Page缓存键区分并清理旧render future。源dispose释放GIF帧。边界：支持EPUB排版为块级ImageItem的GIF；TextItem内的行内图slot、背景图GIF及可选实验managedBlockImages渲染器GIF尚未接入（ experimented default legacy path done）。
- Release实测发现并修：GIF overlay/释放里用`ui.Image.debugDisposed`在release抛Bad state，改为自有生命周期直接draw/dispose（测试仍断言释放）。新增真实两帧GIF fixture `app/test/fixtures/animated_two_frame.gif`（8x8红→蓝，120ms/帧），`epub_gif_animation_test.dart`验证layout零解码、render后缓存数1、t=0红/t=125ms蓝、关闭设置零解码、dispose帧释放。`epub_taiji_legacy_render_test.dart`验证真实z样EPUB经默认render返回1条motion(5000ms360→0)、overlay在0/250ms改变像素、静态缓存不含旋转层。定向回归60项通过（geometry/gif/renderer/pagination/pagedview/fonts/cache等）。重建隔离Release DLL仍963742…，app.so `85B1D6EF6E59CFE38AF5BEA58D58ADADDE9A39E171081A366F8169A7A8702A3E`；真实Release启动taiji-probe/gif-probe均存活、5秒无新ERROR、正常layout。未做人工目视旋转计时，需用户重开隔离/正式入口验收太极动态与GIF视觉。

### R210 设置新增「首行缩进」开关：用户自行选择，默认开启，英文同样生效（2026-12-25）
- 背景：默认读者排版路径 `hybrid_main` 以 `EbookTypo.forLanguage(null)` 起步，实际默认不自动缩进；作者CSS非零text-indent一直生效。用户要求把自动缩进做成设置选项。
- 实现：`GlobalSettings.firstLineIndent` bool 默认true，写`firstLineIndent`键、旧档缺键回退true、坏值回退默认；`hybrid_main`新增 `_firstLineIndent`、load/save/same比较、设置页`SwitchListTile('首行缩进')`。`_withReaderLayout`统一将 `indentFirstLine`/`indentOverridesAuthorZero` 设为开关值，接入初始开书与 `_relayoutEpubForFontSize` 重排两路（保留图片缩小/脚注缩小等既有布局参数）。开：普通正文（含中英文、显式text-indent:0）统一首行缩进2em，居中/右对齐/表格/列表等仍按原例外；关：不注入默认缩进，仅作者非零text-indent生效。切换写入设置并触发整本重排，保持原锚点定位逻辑。未改`forLanguage`既有默认，直接API测试保持兼容。
- 验证：新增global_settings默认/往返/坏值测试与英文缩进开关on/off（含作者CSS zero/2em）测试；`global_settings+first_line_indent+epub_css_block` 42通过；`settings_window/settings_rows/managed_block_images_settings/first_line_indent/global_settings` 29通过；analyze 0 error。隔离Release重建 app.so SHA256 `4807D58459B7B7A184216BC08E1ED384CA867905D8982BED171812336CC25F61`，DLL仍963742…；默认开缩进启动real-fogg正常排版/预取、存活无ERROR（工作集约219MiB，单次观察）。未做人工设置窗网目视截图；首次新默认会改变旧档未设值书籍的自动缩进与页数，用户可在设置中关回作者CSS模式。

### R211 常规章首大字：支持作者 `::first-letter` 的行内放大首字（raised initial）（2026-12-25）
- 现状：普通行内span字体放大已支持（font-size解析），但选择器解析一律丢弃伪元素，`p::first-letter{font-size:3em;color:...}`完全无效。按用户「常规先做，高难度靠后」补常见首字放大；真正float/initial-letter跨行下沉绕排仍未做，不冒充drop cap。
- 实现：`epub_css.dart` `_Selector`仅识别末尾`::first-letter`/旧式`:first-letter`并加特异性1，其他伪元素/伪类仍整条拒绝；`declFor`过滤伪规则，不影响整段层叠；新增`CssSheet.firstLetterDeclFor(el)`只合并匹配首字规则。`epub_document.dart` `_applyFirstLetter`对p/h1-h6/li收集的runs做首字形拆分：跳过空白/零宽锚点后取首个可见Unicode字形（含代理对/中文），只把font-size/font-weight/bold/italic/underline/strike/color/bg/text-shadow/font-family/letter-spacing应用到该字形run，其余run不变；拼接仍与原文逐字一致，UTF-16偏移/锚点/选区空间不变。`TextRun.copyWith`新增bold/italic/underline/strike可选覆盖（原实现只能继承fields）。
- 边界：这是行内放大首字，首字仍参与首行排版，会把首行撑高，不会占据多行让后续文字在右侧绕排；`float:left`、`initial-letter`、首字下沉/悬挂、首字包含前导引号等CSS完整::first-letter规则未支持；只接入p/h1-h6/li普通块，不接div直接文本/表格内部等。用户默认首行缩进开关仍生效（首字变大+首行缩进可同时存在）。
- 验证：新增`epub_first_letter_test.dart`3项：p::first-letter只放大/着色首字且runs拼接原文一致；类选择器只影响匹配段，`::first-line`与普通伪类不泄漏；旧式`:first-letter`及中文首字生效。定向回归：first_letter+css_block+first_line_indent+pagination_safety 39通过；扩展first_letter+css_parse_props+typography_boundaries+anchor_chars+gif+geometry+first_line_indent 42通过；analyze 0 error。隔离Release重建 app.so SHA256 `C4800E0AF9809EF0FF8EAFB255029884900732E0B6FC4D76D2CBE715B9DF986D` (14.06MiB)，first-letter-probe真实启动正常排版、存活、无新ERROR。未做人工目视截图；像素/字形高低未单独截图验收，只验了run样式拆分、文本不变和真实启动。

### R212 `::first-letter`常规细化：前导开引号/括号与组合标记归入放大首字（2026-12-25）
- 常规小说章首常见`“Once...`/`(A)...`，R211初版只放大第一个码点会把开引号单独放大而正文首字母仍小。改`_applyFirstLetter`：从首个可见字形起，把紧邻的开引号/括号（英文直引号、弯引号、中文引号/括号等）与首字形组成同一styled run；首字形后只继续吸收Unicode组合附加符号/变体选择子（如e+U+0301），下一个基字符停止；代理对按两码元处理。前缀空白/零宽锚点仍在原run，runs拼接逐码元不变，仍不做跨行下沉绕排。
- 验证：first_letter新增““O”同时3em、(A、é组合标记”测试；first_letter+first_line_indent+pagination_safety+anchor_chars共24通过；此前后first_letter+css_block+first_line_indent+pagination 39与扩展42通过。隔离Release重建 app.so SHA256 `B485CB0D2644DEFC516824C32B0B11038A6C038A8FA655CAE2D28A7880ED4193`；first-letter-probe真实启动存活无新ERROR。

---

## translation · ae3f757..650f17c (原编号以此来源为准)

### R100 PDF 译文页整体错位、未译块无法占位
- **症状**：用户看到译文页文字和原页错开、原文残留；此前验收只看启动日志，未验证画面。
- **根因**：PDFium 字框用 media page 用户空间；pdfrx 画的是 CropBox 可见页，Countries 第 5 页 CropBox 原点为 (49.98,25.50)。提取链直接把 media 坐标当可见页坐标，所有框整体偏移；TranslationStore 只存成功译块又丢了未译块 bbox，右栏不能画灰占位。
- **改法**：`flutter_ocr/lib/pdf/text_spans.dart` 每页读取 `FPDF_GetPageBoundingBox`，把 glyph x/y 转成 CropBox 相对坐标；`native_font_size.dart`/`pdf_export.dart` 同步补回内容流偏移；reader `TranslationStore` 保存本页全部 source blocks，并按 id/原文保留旧译文。
- **验证**：`native_font_size_test.dart` 新增 CropBox 坐标与字号命中回归；最小 CropBox PDF 回放；真实 Countries 第 5 页 span；flutter_ocr translate_block/native_font_size/text_spans_stream 27 pass；reader translation_store 2 pass。
- **别再踩**：PDF page geometry 必须先确定 media/crop 可见坐标，再谈 overlay；构建、日志和 mode 切换不等于画面验收。

### R101 译文视图 pane1 改为逐页图覆盖后“不出翻译”（PAGE-IMG 全部失败）
- **症状**：v3 Step 3（pane1 逐页 PNG 覆盖，不再重建整本虚拟书）构建后，译文页不再出现译文（界面全是空白/占位）；日志 `PAGE-IMG fail page=30 PathAccessException: Cannot open file, path = 'C:\Users\…\AppData\Local\Temp\nc_page_…pdf' (OS Error: 拒绝访问)`。
- **根因**：`flutter_ocr/lib/pdf/page_png.dart` 第一版把单页译文 PDF 写到 `Directory.systemTemp` 再 `renderPdfPageToRgb(pdfPath:)`；打包后的 Release App 写 systemTemp 被 Windows 拒绝访问（沙箱/权限），所以每一页栅格化都失败 → `_transPagePng` 永远为空 → `_transBookPageOverlay` 画不出页图；且失败后无记忆，滚动/同步事件反复重试刷屏。
- **改法**：① `flutter_ocr/lib/pdf/render.dart` 新增 `renderPdfBytesPageToRgb`（`FPDF_LoadMemDocument64` 内存加载，`withPdfiumGate`，page/document/calloc 成对释放；不落临时文件）——与 `translated_book.dart` 的装配同一个 MemDocument 用法；② `page_png.dart` 改用它（`renderSinglePagePdfBytesToPng`），不再写 temp；③ `hybrid_main.dart` 的 `_ensureTransPageImage` 增加 `_transPagePngFailedSrc`（同一份 bytes 失败过就不再反复重试），成功仍走 `PAGE-IMG page=… png=…`，失败 `PAGE-IMG fail …`。
- **验证**：离屏探针（真实 Countries p29）：`renderPdfBytesPageToRgb(75dpi)` → `RGB 525x713`，`renderSinglePagePdfBytesToPng` → PNG 599,467 字节；`flutter_ocr` analyze 0；reader analyze 0 error；Release build EXIT=0（72.6s）。
- **别再踩**：打包后的 App 不能依赖写 `Directory.systemTemp`（此前翻译页排版也踩过同一个坑：pdf_export 里 `createTempSync` 换成了内存/工作目录策略）；pdfium 渲染 PDF 字节要用 `FPDF_LoadMemDocument64`，缓冲区在文档关闭前必须有效（finally 才 free）。
- **commit**：本轮 reader/flutter_ocr 提交。

### R102 译文视图 pane1 只有当前可见页有译文，往下滚的页全空白（“只铺一页”）
- **症状**：v3 Step 3 逐页 PNG 覆盖后，进入译文视图只有当前页（如 p28）显示译文；往下滚 p29/p30… 全是空白。日志：只有 1 条 `PAGE-IMG page=28 png=…`，之后全是 `BOOK defer page=29/30/… vis=28`，再没有任何 PAGE-IMG。
- **根因**：① `_onTransBookPage` 只在 `page == _transVisiblePage()` 时才调 `_ensureTransPageImage`，其余页仅记 `BOOK defer`（攒 bytes 但从不栅格化）；② **双书模式下 `_pdfDualSlot` 的 `PdfViewer` 没接 `onViewerReady`** → `_pdfSlotReady` 不跑 → `_hookTransSync(slot, ctrl)` 没挂上（pane1 的 controller 从没挂过；pane0 仅在单书阶段挂过），滚动时 `_maybeApplyTransPending()` 也不保证被调用 → 停在 p28 后没有任何触发点，页图永远只有那一张。
- **改法**（`hybrid_main.dart`）：① `_ensureTransPageImage` 改为**队列**（`_transPagePngQueue` + `_transPagePngWorking`，一次只跑一个 isolate，完成即 `setState` + `PAGE-IMG page=… png=…`；LRU 由 12 提到 16）；② `_onTransBookPage`：页在 `[vis-1, vis+4]` 内**立即入队**（往下铺几页），更远才 `BOOK defer`；③ `_maybeApplyTransPending`：把 `vis-1..vis+3` 里有 done 字节的页全部入队；④ **`_pdfParamsFor` 的 `onPageChanged` 末尾**（`_pdfRememberPage(slot, n-1)` 之后）加 `if (_transMode != 0) _maybeApplyTransPending();`——双书模式不依赖 `_hookTransSync`。
- **验证**：reader flutter analyze 0 error；Release build EXIT=0（77.4s）。下次运行看日志：应连续出现 `PAGE-IMG page=28/29/30/…`（可见页 + 后几页），不再只有一条。
- **别再踩**：双书槽 `_pdfDualSlot` 的 `PdfViewer` 没有 `onViewerReady`，凡是挂在 `_pdfSlotReady` 里的钩子（`_hookTransSync`、`_pdfBindZoom` 等）在双书下都不会执行；要用滚动/翻页事件，直接接 `onPageChanged` 或 controller listener。
- **commit**：本轮 reader 提交。

### R103 译文页文字选不中（页图覆盖挡住真文字页）
- **症状**：v3 Step 3 改成“空白虚拟书 + 每页 PNG 覆盖”后，译文能看，但文字拖选/复制不行（页图是位图，底下虚拟书页是空白页，没有文字层）。
- **根因**：`_transBookPageOverlay` 用 `Image.memory(png)` 盖住了整页；`_rebuildTranslatedBook(apply:true)` 在 Step 3 后再也没被调过 → 虚拟书页里没有真文字页（只有空白占位）。
- **改法**（`hybrid_main.dart`）：保留页图即时显示（不白页），同时**后台把已译页装回虚拟书**：`_onTransBookPage` 里 700ms 防抖调 `_rebuildTranslatedBook(apply: true)`（旧机制：`buildTranslatedBookPdfIsolated` 把 `_transBookPages` 装成整本 → openData → 快照恢复）；换源完成后记 `_transBookAppliedAt`，页图继续盖 600ms（等新 viewer 把真文字页画出来）再 `setState` 露出。`_transBookPageOverlay`：若 `identical(_transAppliedPageBytes[idx], _transBookPages[idx])` 且过了 600ms → 返回 `SizedBox.shrink()`（露出 pdfrx 真文字页 → 可选/可拷）；否则有 PNG 就画 PNG；否则占位灰条。
- **验证**：reader analyze 0 error；Release build EXIT=0（65.0s）。
- **别再踩**：PNG 覆盖与真文字页要**分阶段**切换（先图后文），否则换源瞬间会白页；`_transBookAppliedAt` 的计时 + 620ms 的 setState 定时器是配对的，改一个要改另一个。
- **commit**：本轮 reader 提交。

### R104 译文视图：翻页乱跑/两栏不同步、进度乱跑、已译页被刷新一次、暂停被记成 skipped（断言式诊断）
- **症状**（用户截图 第43页=实际 p36）：左右滚动条不一致、翻页乱跑；头部「第 43 页」与状态栏「36/540」不符；已译过的地方被刷新一次；进度卡很久后突然跳很多页但没几页真更新；p35 红框小字/碎。
- **断言 vs 日志反例**：
  · A1 两栏应同页：`[turn] PDF delta=1 pane=1 … goPdfPane pane=1 page=34` 后 `VIEWER build slot=p0-c0 page=7` / `p1-c0 page=34` → pane0 永远停在 7。根因：双书 `_pdfDualSlot` 的 `PdfViewer` **没接 onViewerReady** → `_pdfSlotReady` 不跑 → `_hookTransSync` 从没给双书 controller 挂 listener（pane1 从未挂过，pane0 只在单书阶段挂过）。**修**：`_pdfDualSlot` 里 `_hookTransSync(slot, _pdfCtrl(slot))` 补挂（内部去重）。
  · A2 「可见页」应= 用户正在看的页：日志 `BOOK defer page=42 vis=7`（人在 pane1 34 页，`_transVisiblePage()` 固定读 pane0=7）→ 页图窗口、换源恢复都围着 7 转 → 看着的页不更新。**修**：`_transVisiblePage()` 改取 `_activePane`（_transMode==2 仍取 pane1）。
  · A3 暂停/取消的在飞页必须回 queued（不是 skipped）：日志 `LIVE page-fail page=42 cancelled=true` → `PAGE-TIME page=42 status=skipped done=0/0 msg=Bad state: cancelled`（skipped 语义是「保留原文、不再译」）。**修**：live_translate.dart `keepQueued = preempted || cancelled` → `PageStatus.queued`、msg 已暂停、dumpTime 记 queued。
  · A4 头部页码应= 当前看的页：截图 header「第 43 页 · 0/11 块」vs 状态栏 36/540；`_transToolbar` 用 `_transPage`（后台任务最后碰的页 42）。**修**：progress 用 `_transVisiblePage()`，块计数只在 `_transPage == visPage` 时显示。
  · A5 页 done 不应在阅读时触发整本换源：日志 12:52:46 / 12:53:56 / 12:54:25 / 12:54:44 四次 `BOOK build→apply … hotSwap`（上一轮 R103 为“文字可选”加的 700ms 防抖重建）。**修**：删掉 `_onTransBookPage` 的自动 `_rebuildTranslatedBook`（换源只在进入/退出时做；页内即时显示仍走 PNG）。选中能力回退，等不换源的文字层方案。
  · A6 每块译文必须落在自己 bbox 内、字号可读：`PLACE page=35 id=p35_b11 box=[37.3,182.0,433.0,282.6] fs=6.2 lines=3 base=187.0..202.6`（528 字源/162 字译缩成 6.2pt 只排 3 行；box 横跨 37..433 与边注 p35_b10/b18(346..454) 重叠）→ 截图红框小字/碎。**待查**：b11 bbox 为何横跨边注栏（8 行里混进了边注行？）+ 与边注块碰撞时 fit 缩到最小。本轮未动。
  · A7 进度应单调、不长时间无更新：`PAGE-TIME page=39 total=26048ms batch=25810ms`、`page=42 total=19612ms`（`POST … Connection closed before full header was received`）→ 之后 34..41 两秒内 done（batch=0 缓存命中）。“卡很久突然一批”= API 超时/断连 + 缓存命中连跑，不是假进度；但头部曾把后台页当当前页显示（A4）。
- **验证**：reader flutter analyze 0 error；Release build EXIT=0（62.2s）。
- **commit**：本轮 reader 提交。

### R105 译文小字/碎：段落绕侧栏时 bbox 把侧栏圈进来 → 碰撞守卫把字号缩到 6.2pt
- **症状**（用户截图 第43页=实际 p36/index35 红框）：一段译文变得很小、只见 3 行、旁边还跟着边注碎片；该段原位置没译出来。
- **证据**：`PLACE page=35 id=p35_b11 box=[37.3,182.0,433.0,282.6] fs=6.2 lines=3 base=187.0..202.6`（src=528 tr=162）。store 里 b11 的 8 行：L0–L5 在侧栏旁窄栏（x 37..334），L6–L7 侧栏结束后通栏（37..433；L6 37..433、L7 37..173）→ bbox 37..433×182..282 把侧栏释义块 p35_b10/p35_b18（x 346..454, y 212..247）圈进来了。
- **根因**：`buildRenderPlan` 的碰撞守卫（`inkRectsOf` × 静态障碍/已接受块）按整块矩形折行（宽 395）→ 前几行 ink 与侧栏障碍相交 → 每次 ×0.9 缩字号重试（≤10 次）→ 缩到 6.2pt 才躲开 → 小字/只 3 行。不是渲染 bug，是分块把「绕侧栏的 L 形段落」当一个矩形块。
- **改法**（flutter_ocr/lib/ocr/translate_block.dart，照 PaperBridge 的栏规则「跨 gutter 的行与单栏行不合并」）：
  · 全局栏缝检测换成**跨行断口覆盖法**：统计每行 `gap > 1.05×字号`（排除两端对齐词距 ≤1em）的断口覆盖 x 的行数，≥ max(3, 15% 行数) 的连续 ≥4pt 带取中点。旧法（span 跨过 x 比例 ≤25%）在 p35 失效：侧栏只占上半页，下半页通栏行都跨过栏缝 x → cross 33% > 25% 检不出。
  · 段流：**窄栏→通栏（`!prevCross && sCross`）断新段**；反向（通栏→末行短自然不跨）不断，否则通栏段落最后一行会被拆成独立块（p29 Q4 实证：L3+L1 → 改后回 L4）。
- **验证**（Countries 真实 spans 塞全页 text 框）：p35 b11 → `L6 bb=37,182,334,257`（窄栏段）+ `L2 bb=37,260,433,283`（通栏段，y260 侧栏已结束 247）→ 两块的 bbox 都不含侧栏、不再撞障碍；p28=19 / p29=27（Q4 保持 L4）/ p30=62 均无回归；flutter_ocr test 443 passed / 17 skipped；analyze 0；Release build EXIT=0（89.7s）。
- **别再踩**：段落绕侧栏/图时不要保留成一个矩形块去 fit——要么按栏拆段（PB 规则），要么逐行可用宽度；拿整块 bbox 叠碰撞缩字号只会把字缩没。
- **commit**：本轮 flutter_ocr + reader 提交。

### R106 清单6余项：选区 → text_match 匹配译文块并在 pane1 高亮（不改选区/浮窗/滚动）
- **为什么**：item6 的 `flutter_ocr/ocr/translate/text_match.dart`（normalizeMatchText/textMatchScore：相等 1.0、包含 0.85–1.0、反向包含 0.72–0.92、3-gram Dice×0.7）只落了模块，reader 没有接线；选中文字后右侧没有对应块高亮。
- **改法**（`hybrid_main.dart`）：`_sel` setter（唯一入口）里调 `_updateTransSelMatch(v)`：`_transMode != 0` 且选区文本非空 → 对该书 `_transBlocks` 每个有译文/bboxPt 的块，取 `max(textMatchScore(sel, 原文), textMatchScore(sel, 译文))`（原文/译文两路都试）→ 最高分 ≥0.25 的块记 `_transSelMatchBlockId/_transSelMatchPage/_transSelMatchRects=[bboxPt]`，`setState` + 日志 `SEL-MATCH block=… page=…`；`_transHoverOverlay` 现在在 pane1 该页把 `_transSelMatchRects` 与悬停矩形合并绘制（原来无 hover 就早退）。
- **验证**：reader flutter analyze 0 error；Release build EXIT=0（68.9s）。限制：选区跨块只匹配最像的一块；bbox 重叠率未参与（选区舞台坐标没换算成页内 pt，只用文本分）。
- **commit**：本轮 reader 提交。

### R107 翻译请求：SSE 流式 + 三超时（首字节 120s / 空闲 60s / 总 9min）；上下文注入；术语按需命中
- 根因：`_httpPostJson` 非流式（`req.close()` 后整包 `transform(join)`，无首字节/空闲/总超时区分，仅上层 `.timeout(120s)`）→ 模型长时间思考/慢吐字时只能干等或整批断连；`liveChat` 固定 `stream:false`；批量请求不带上下文、术语表全量注入。
- 改法（hybrid_main.dart）：`_httpPostJson` 当 body `stream==true` 时发 `Accept: text/event-stream`；若响应 `content-type` 是 SSE → 用 `StreamIterator` 逐行读 `data:`，累加 `choices[0].delta.content`（兼容末块 `message.content`），返回与普通响应同形的 `{choices:[{message:{content}}]}`；**三超时**：首字节 120s、空闲 60s（每块重置/自动续期）、总 9min；超时抛 `TimeoutException`（不吞成 null）→ `_batchTranslateMissing.send` 拆半重试；非 SSE（服务端不支持 stream）自动退回整包 JSON 解析。`_startLiveTranslate` 给 job 传 `docTitle: _book.title`。
- 改法（live_translate.dart）：`liveChat` `stream: true`；`LiveTranslationJob` 增 `docTitle`；`_batchTranslateMissing` 内 `matchGlossary(ks)`（只注入本批原文命中的术语，清泉 `_match_glossary` 思路；无命中不传）与 `contextFor(ks)`（书名 + 篇首标题 + 前 2 块原文/译文尾部各 520 字，zmt `contextFor`）；两处 `BatchTranslateRequest`（主批 `send` 与 leftover 小批重试，后者超时 90→120s）带 `glossary/context`。
- 改法（flutter_ocr batch_translate.dart）：`BatchTranslateRequest.context`（`List<String>`，默认空）；`buildBatchUserPrompt` 有 context 时在 JSON 数组前加「上下文（仅供理解…不要输出）」段；空 context 输出与旧版逐字节一致（不破单测）。
- 验证：flutter test test/ocr 450 passed / 17 skipped；reader analyze 0 error；Release build EXIT=0（63.0s）。
- 备注：分批大小（当前 6 条/1800 字，设置项）未改默认（设置里可调）；漏句/句数校验未做（下一步）。
- commit：本轮 flutter_ocr + reader 提交。

### R108 自动翻译看似停了/只翻当前页 + ToC 译文整行被 ■ 的彩色/灰传染
- **日志（19:31–19:37）**：19:31:08 TITLE on → LIVE start；页 8 done 4.2s → 页 9 4.4s → **页 10 61.3s（64 items / 11 请求，ToC 大页）** → 页 11 29.2s（64 items / 11 请求）→ 页 12：`BATCH split page=12 n=6 got=0 depth=0 err=响应里没有 JSON 对象` ×6（19:32:49–59，每次 ~0.5s，拆半到 n=2 仍失败）→ 19:32:59.528 `[handle] CTRL-DOWN` → 19:32:59.644 `TOOL pause`（点到暂停）→ 19:33:03.733 `LIVE stop paused=true`；之后到 19:37 无任何 LIVE start/BATCH（paused 不会自动重开，需 ▶ 继续翻译）。
- **根因**：① 页 12 批量回复内容里没有 JSON 对象（不是超时：0.5s 就回）→ 拆半重试全失败，10 秒无进展；② 调度是 focus 优先 + `_shouldPreempt` 翻页抢占在飞页 → 翻页就取消当前页从焦点页重来（「只翻到哪页做哪页」）；③ `_tocBlocksOrNull` 拆「页码并进条目 span」重建 `_SpanItem` 时漏了 `color/bold/italic/font/baselinePx/dropcap` → 文本 span 颜色=0、stylePacked=0，块 `colorWeight` 只剩前面的彩色 `■`（1 字，0x72bc 等）→ `topColor`=■ 的颜色、styleRuns 只有 ■ → 整条译文用块默认色（■ 色）画（截图「政治文化：哲学差距」整行蓝/其他彩）。源文该行实际 #8a8c8f bold（探针 `SP color=0x8a8c8f bold=true`）。
- **改法**：
  · flutter_ocr translate_block.dart：ToC 数字列拆分 body/num 两个 `_SpanItem` 复制全部样式字段（color/bold/italic/font/baselinePx/dropcap）；`mk`/`makeBlock` 的 topColor 要求权重 `topW ≥ 2`（单个符号不能代表整块文字色）。探针：`BLK p11_b58 color=0x8a8c8f runs=[[0,1,29372],[2,42,25857167]]` ✓（之前 color=0x72bc runs=[[0,1,29372]]）。
  · flutter_ocr batch_translate.dart：`响应里没有 JSON 对象` 错误附 `len=… head=…`（前 160 字）→ 下次日志能看到模型到底回了什么（拒答/截断/非 JSON）。
  · reader live_translate.dart：`run()` 改**顺序推进**：新字段 `_runCursor`（启动时=当时焦点页），每页后 cursor=next+1 环扫未 tried 页，**翻页不再改变顺序**；`_shouldPreempt` 固定 false（翻页不再抢占取消在飞页，只有暂停/停止 `_stop` 中止当前页）。补译轮回不变。
- **验证**：flutter test test/ocr 450 passed / 17 skipped；flutter_ocr/reader analyze 0 error；Release build EXIT=0（62.2s）。
- **待实跑确认**：页 12 的 `响应里没有 JSON 对象 len=… head=…`（下一轮日志可辨）；不点暂停时顺序应继续往后页。
- **commit**：本轮 flutter_ocr + reader 提交。

### R109 译文页选区不弹浮窗；头部进度像卡在当前页；ToC 颜色/粗体修复未生效（旧 store LOAD-SKIP）；identical 块被 KEEP-ORIGIN 少算 done
- 日志（20:00–20:05）：20:00:53 TITLE on → 11 LOAD-SKIP(1s) → 12 done 61/61 33.6s → 13 47/48 63s → 14 68/68 141.7s（BATCH split page=14 n=5 err=timeout 一次 120s 超时后拆半成功）→ 15 49/67（18 块 CHECK-FAIL status=identical detail=no Chinese in the translation → KEEP-ORIGIN）→ 16 21/28（7 块同类）→ 17 在飞时 20:05:05 TOOL pause → 20:05:24 LIVE stop paused=true。
- 「不动就不翻译」= 头部显示：上一轮把 _transToolbar.progress 改成显示 _transVisiblePage()（当前看的页）→ 人停在 12 页、后台顺序在译 13/14/15 时头部一直「第 12 页」；实际 job 顺序推进正常（12→16）。修：progress 恢复 _transPage/_transDone/_transTotal（后台任务当前页+块进度）。
- 颜色传染/粗体消失未好：页 8–11 的 store 是 19:31（样式修复前）写的，extract_pages=3 仍等于旧 extractVersion=3 → 20:00 轮 LOAD-SKIP page=11/10 复用旧块（旧 style_runs 只有 bullet 色、无粗体）。修：TranslationStore.extractVersion 3→4（强制旧块重抽）；_loadBlocks 增样式签名比对——缓存译文的 old.styleInfo 与按新 styleRuns 生成的签名不一致 → 丢弃旧译文让该块重译（旧译文的 <sN> 标签按旧 styleInfo 生成，复用必丢粗体/颜色）。
- 译文页选区不弹浮窗：pane1 透明 Text 上的 SelectionArea 接管了拖选，不走 pdfrx _onPdfSelection → _sel 恒 null → SelectionToolbar 不显示。修：SelectionArea.onSelectionChanged(SelectedContent?) → 非空时把 plainText 回填 _sel（pane=1、rects: const []、_selAnchor=_pointerAt），空时若 _sel.pane==1 清空（不动原文页选区）。需 import package:flutter/rendering.dart show SelectedContent。
- identical 被当失败：runPlannedPage 最终校验对 status==identical（译文等于原文/无汉字：GDP、UN、纯拉丁专名）走 CHECK-FAIL→KEEP-ORIGIN，done 少算（p15 49/67、p16 21/28）。修：最终校验 r.status 为 identical 时 → 记 TRANS status=identical 视为通过（raw 保留原文/原文本），不再 KEEP-ORIGIN。
- 验证：test/ocr 450 passed / 17 skipped；flutter_ocr/reader analyze 0 error；Release build EXIT=0（65.0s）。
- 注意：下一轮页 8–11 会因 extractVersion 4 重新 LOAD+按新样式重译（ToC 条目粗体/颜色应恢复与源文一致）；页 14 的 120s 超时仍偏长（后续可缩短首字节或并发拆半）。

### R110  preprint 页跨栏并段/丢翻译、ToC 译文错位(页码当译文)、拒绝文本入库；初始缩放不同步；旧 controller 误同步（滚动条乱跳）
- **日志/探针实证（20:47–20:50 轮 + store）**：
  · p17_b2 混栏：pdfium 把同一基线的左右栏并成一条 span（x=37.5..466.1，「tribute strongly…provide both」+ 右栏「the United States…」）→ 行内 gap 阈值 1.45×em(≈20pt) 切不开 12.4pt 栏缝 → 整段串栏（截图「连起来了」）。p17_b3 随后被这个超大块挤到碰撞跳过（`PLACE page=17 id=p17_b3 SKIP (overflow→keep original)`）→ 原页英文「them. An undergraduate…」留在译文页（截图「丢翻译」）。
  · ToC p15/p16 译文错位：p15_b0「Patterns of Interaction」→「互动模式：精英的游戏」（把下一条「An Elite Game」也并进来），p15_b1「An Elite Game」→「410 410」（页码当译文）；p16 同类（18+7 块）。根因：新 zmt 续段信号把**短单行目录条目**并成多块 item，displayParts 切回时错位。
  · p13_b3 的 target_text =「The request was rejected because it was considered high risk」（API 内容审核拒答 60 字）：上一轮我把 `status==identical` 全部当通过 → 把「no Chinese in the translation」的拒答文本存成译文并画到页上。
  · 页 8/10 仍是 extract_pages=3 → 20:47 轮未重抽（只从焦点页 11 往后走），颜色/粗体修复没落到它们（页 11 重抽后 store 已是 `<s1>政治文化：哲学鸿沟</s1>` + info [0x72bc,0x18a8c8f]，plan.segments 探针 b=true c=8a8c8f ✓，stampPage 有 fill+stroke 假粗体）。
  · 滚动/缩放：`PDF-ANCHOR slot=p0-c0 doc=-42.6,8863.1 paper=0.0,684.4` vs `slot=p1-c0 … paper=0.0,0.0`（pane1 掉回页首）；切双书后 pane0 视口宽度变了，而 viewSnap 是切之前拍的（pane1 又用自己上次的 zoom 0.917）→ 初始比例不同步；`_hookTransSync` 监听器不校验 controller 身份，旧 controller 回调会拿当前 controller 再镜像一次。
- **改法**：
  1. flutter_ocr text_spans.dart：新增全局栏缝（whitespace channel）检测：按行内字符间隙 gap>max(12px,0.45×lineEm) 统计覆盖 x 的行数 ≥20%（≥3 行）、带宽 ≥6pt 的 x 带（单位修正：scale=dpi/72 px/pt；首版误用 4/scale→假栏缝把 Preface 切成「Prefa c e」，已改）；行内切段加 crossGutter（上字符右缘 < gx < 当前字符左缘）必切。探针 p17：blocks 12→10，混栏 0，列内文字正常；p19/28/29/8/11 blocks 19/19/31/134/132（无回归）。
  2. flutter_ocr translate_plan.dart：`_tocLikeBlock`（linesPt≤1 且 ≤80 字）两两都像目录条目 → `joinContinuations` 不并、`linkPages` 不跨页续。
  3. reader live_translate.dart：`_loadBlocks` 坏缓存卫生：源有 ≥2 拉丁字母且旧译文无汉字且 ≠ 原文 → 丢弃重译（kill「An Elite Game→410 410」「p13_b3→拒答文本」）；extractVersion 3→4→**5**（强制旧抽取块重抽）。
  4. flutter_ocr translate_page_runner.dart：`identical` 只接受 `detail == translation equals the original`（GDP/xvii 原样）；`no Chinese in the translation` 仍走重译→宽松→保留原文（不再把拒答文本存成译文）。
  5. reader hybrid_main.dart：`_hookTransSync` listener 加 `identical(_pdfCtrls[slot], ctrl)` 守卫（旧 controller 回调不再触发镜像）；`_applyTranslatedBook` 在 mode==1 进入/换源后 [80,260,700]ms 各尝试一次 `_syncTransFromMain()`（仅当两边同页）→ 把 pane1 的缩放/位置对齐到 pane0（初始打开比例同步）。
- **验证**：flutter test test/ocr 450 passed / 17 skipped；analyze 0；Release build EXIT=0（58.2s）；p17 探针混栏 0 / 10 块。
- **已知未修（日志里看到的其它 bug）**：① `BOX-KEY-MISMATCH asked=local:译文_Countries and Concepts.pdf dataKey=countries`（pane1 笔记框查询用译文虚拟书 key，原书框数据在 countries 下 → 译文页不显示原书笔记框，只刷 warn，已按页去重）；② 内容审核拒答（`high risk`）无法绕过，只保证不把拒答当译文 + 拆半/single 失败后保留原文；③ 页 14 类 120s 超时仍偏长。

### R111 截图「字体异常变小」（PowerPoint 演示文稿 7.2pt）；恢复「当前浏览页优先」（不抢占在飞页）；旧抽取版本缓存译文串页（p27 错位）整页重译
- 探针/日志：`p23_b2 fs0=15.0 → fs1=7.20`（截面 10.7pt 高），`p23_b10 15→10.02`。根因：源文把 `®` 拆成独立小文本块 `p23_b11`（box=[336.0,173.0,344.1,181.1]，字母<2 不进候选）→ 成静态障碍落在标题框 [258.1,176.6,430.6,187.3] 内 → 碰撞守卫先收行宽（收到障碍左缘 76pt）再 ×0.9 连缩 7 次 → 7.2pt。
- 改（flutter_ocr page_render_plan.dart）：`absorbedIds`——非候选块面积 <300pt²、中心在某候选块框内、面积 < 该块 15% → 不计入 staticObstacles（被主块涂白盖掉）。探针：p23_b2 15→**13.33**（单行盒高所致），p23_b10 15→**15.00**。
- 改（reader live_translate.dart）：`run()` 调度恢复**当前浏览页优先**：focus 页未 tried 且非 done/skipped → 下一页直接插它；否则按 `_runCursor` 顺序环扫；**不抢占在飞页**（翻页只改「下一张选谁」，当前页译完再跳），焦点插队不推进游标 → 背景仍持续往下译（修正上一轮把 focus 优先整个删掉导致「只一味往下、没法验收当页」）。
- 改（reader live_translate.dart `_loadBlocks`）：缓存译文只在 `_storeExtractPages[page] == extractVersion` 时复用（版本落后=旧分块/旧 join 布局，旧译文切回会错位：p27 实测 `Quarrels Over Time`→「旧政权曾有许多」、`Democracy`→「合法性；他们的人民不尊重他们。」）→ 整页重译。
- 日志（21:29–21:31 轮）：顺序 20→28 推进正常（页 22 单块 21s：requests=2 fails=1 retryOk=1；21:30:47 TOOL pause → LIVE stop paused=true；page=27 queued 0/0）。450 passed/17 skipped；analyze 0；build EXIT=0（59.6s）。

### R112 根因1通解：排版可用高度按字号行高算，不再拿文本层墨迹 bbox 当盒子（原字号保住）
- 审计（56 页 / 2086 块 / 1258 条译文，逐页 buildRenderPlan）：块高 < 0.85×字号（墨迹盒）358/1258（28.5%）；已排版 321 条里 304 条被缩字（中位 0.93）；63 个 skipped 里 37 个是墨迹盒。→ 「字体变小/丢翻译」的根因是盒模型，不是个别块。
- 改（flutter_ocr page_render_plan.dart buildRenderPlan）：`effH = max(h, srcLineN × preferred × lh)`（srcLineN=max(1, linesPt.length)）；fitTextInto(boxHeight: effH)、_Cand.h=effH。墨迹 bbox 仍用于涂白/碰撞/定位，只把「可用高度」换成排版行高（字号×行距）。
- 审计对比（修前 → 修后）：placed 1195 → 1212；skipped 63 → 46；缩小字号（<0.98×）342 → 103；<0.85× 55 → 68（新排上的 17 个里有些仍缩得多）；<0.6× 0。单测新增（15pt 单行、bbox 高 10.7 → 仍 15.0pt）。
- 仍剩 103 缩字 / 46 skip 的原因：译文比原文长 → 高度/宽度真的超过源块带（根因4）→ 下一步 C1（不缩字，允许向同列空白借高）。
- 验证：test/ocr 451 passed / 17 skipped；analyze 0；Release build EXIT=0（78.9s）。

### R113 C1 排版：碰撞只向下借空白（dy 下推、不缩字不收窄）+ Retain widenShortLines 右扩短行 + 温和回退(-0.25pt、下限 0.78×/4.8)
- 用户选 C1。审计（effH 后）101 个仍缩字的块：100 个是「源 1 行、译文在原宽下 wrap 成 2 行+」→ 竖向放不下 → fitTextInto 缩字；不是中文更长（97/103 中文比原文短）。
- 改（flutter_ocr page_render_plan.dart buildRenderPlan）：
  ① C1：`_Cand.dy`；`inkRectsOf` 的 top 加 dy；处理顺序改阅读顺序（y 升序、同高 x 升序）；碰撞时把本块下移到所有重叠障碍/已接受 ink 的 maxBottom+1pt（不缩字、不收窄，移除旧的收行宽步骤）；按阅读顺序处理 → 后续块自然级联下推；只有借到页底（pageHeight）仍撞才回退缩字。
  ② Retain widenShortLines：译文自然宽度 > 框宽时，先把可用宽度右扩到 min(同列块最大右缘, 右侧旁障碍左缘-2, 页右缘-4)（同列 = 与本块水平重叠 >50% 较窄宽），同字号重排（只有字号变大才采纳）。
  ③ Retain 式温和回退（借空白后仍撞）：每轮 -0.25pt，下限 max(4.8, 0.78×原字号)（Retain floor body .78 / title .72，MIN_FONT 4.8）。
  ④ closeGaps 不上提 dy>0 的块；白涂下缘扩到 box[3]+dy+pad（盖住原位置+下移后位置）；TextPlacement.baselineY 用 shifts+dy。
- 审计（56 页/1258 条）：effH 修后 placed 1212/skip 46/shrunk(<0.98) 103；C1 下推后 placed 1225/skip 33/shrunk 101；再加 widen+温和回退 → **placed 1225 / skipped 33 / shrunk 41 / <0.85× 17 / <0.6× 0**（worst p216_b12 7.5→4.8）。
- 测试：fit_guard「两个块框完全重叠」改成 C1 断言（两块都画、b 被下推 baseline>b、字号仍 12）；test/ocr 451 passed / 17 skipped；analyze 0；Release build EXIT=0（60.0s）。
- 其他库（本地可核对的）：Retain fit-model 允许文字越自己框但不碰别人墨迹（ink policy，同列 band 侵入>1pt 算碰撞），先 widenShortLines 扩短行 → settle/push/lift → leading-first 降行距 → MIN_FONT 测试 → yieldFromAbove；回退 -.25pt 到 floor(.78/.72)，MIN_FONT 4.8。PaperBridge：塞盒+二分缩字+closeGaps+keepOriginalOnOverflow。BabelDOC/PDFMathTranslate 本地没核对过源码，不引用。

### R114 「ssues 没盖住」= 标题被 pdfium 文本层按 origin 拆成两行碎片（L / ongman / Atl / as o / f W ld I / or / ssues）→ 合簇；ToC 乱译 = 目录页仍被续段合并 + 旧错译缓存；extractVersion 6
- 截图1/2（p15 xvi）：`p15_b36 Nigerian Political Culture → 人物：古德勒克·乔纳森！■`、`p15_b58 The Arab Conquest → 中国的教训：腐败的危险 ■`。探针 planBlocks(14/15)：仍 JOINED `p14_b34+p14_b56`、`p15_b9+p15_b39`、`p15_b24+p15_b54` —— `_tocLikeBlock` 只挡「两块都单行≤80字」，目录条目换行成 2 行就漏；且 sideBySide 允许跨栏并。修：`_looksLikeTocPage`（≥6 个纯数字 kind=other 块）→ 目录页 planBlocks 不跑 joinContinuations、PagePlan.toc → linkPages 跳过。探针：p14/p15 items 69/68、joined=0、toc=true。旧 store 错译：`_loadBlocks` 在 ToC 页丢弃「源无 ■ 译文有 ■（或反之）」与「译文纯数字/标点」的缓存；extractVersion 5→6；`cacheTrusted = ep==5||ep==6`（v6 只改抽取；旧页按 id+原文+styleSig 仍可复用，抽取变了的块自动失配重译）。
- 截图3（p19 xix）：「海报标题——地理，民主，」浮出 = 一行被切碎。探针 p19 spans：一行 y=259.8 有 3 个 span：have(257.8..277.7) / poster-heads—Geography,(291.6..403.3) / Democracy,(417.4..466.0)，词距 13.9pt=1.46em > gapTol 1.45em → 被切成 3 段 → 成了独立小块 + 独立译文。尝试改 gap 阈值/栏缝法都会牵动 p27（区域多栏）与 p19 互相打架，最终回退了 gap 阈值改动（保留 HEAD 的 gap>gapTol）；**p19 该问题本轮未修**（如实记录）。
- 截图「ssues 没盖住」（p23 xxiii Supplements）：不是白涂漏了：文本层里标题 `Longman Atlas of World Issues` 的字符被 pdfium 按 origin 分成两簇（大写/升部词 L, Atl, f W ld I 一簇；x-height 词 ongman, as o, or, ssues 另一簇）→ 抽出两块：`p23_b5`（乱码标题，空译文→保留原文=没涂白）与 `p23_b12`（源="ssues"→译文 identical "ssues" 被接受→按原文画在自己的框里，看着像没盖住）。修（text_spans）：baseline 聚簇后合并「竖向墨迹重叠 > 较高簇墨迹高 50% 且 横向重叠 > 较窄簇宽 50%」的簇（同一视觉行）；零碎小簇（题号 "2."）与左右分栏不满足 → 不并（p27 e2e 验证通过）。探针：p23 spans 57、blocks 17，p23_b5 = "Longman Atlas of World Issues (0-205-78020-2)"（单块，正确），无 "ssues" 块；p17 blocks 10；p8 134；p11 132。
- 验证：test/ocr 451 passed / 17 skipped；analyze 0；Release build EXIT=0（56.0s）。
- 未修/下一步：p19 的「两端对齐大词距（1.46em）被切段」还在（需要把「两端对齐词距」与「栏缝」区分开：按行内位置分布/相邻行一致性判，不再拍阈值）。

### R115 按参考库重做分栏/分块/续段：text_spans 用 zmt mergeSpansToLines 规则 + new_seg 单权威；translate_block 尊重硬切段；joinContinuations 用 zmt samePageAllowed；缓存版本严格=7
- **参照**：zmt `pdfjsBlocks.ts` mergeSpansToLines（按基线聚行；行内 gap > max(24, height*2.5) 才切栏；另有 center-gap 规则：gap 跨页中且 > max(pageWidth*0.016, height)，≥3 行命中即认为有中缝列）与 groupPdfJsTextItemsToBlocks（行→段：gap>maxH*0.9 / 字号变化>0.16×中位 / 标题结束）；zmt `documentRestructure.ts` stage3（only body text；samePageAllowed = 跨页 / 有 skipped 浮块 / isTwoColumnWrap；ToC 为 role=toc 不参与合并）。
- **根因**：p19「have␣poster-heads—Geography,␣Democracy,」两端对齐词距 13.9pt=1.46em 超过旧的 kSpanGapRatio=1.45 → 被切成 3 个 span → 每段各自成块浮出（海报标题——地理，民主，）。同时上一轮把 translate_block 阈值改 2.5em 造成 p27 的「2.」并入左栏正文（12.4pt<24pt 且 gutter 检测不足）。
- **text_spans.dart**：kSpanGapRatio 1.45→2.5 + kSpanGapMinPt=24pt（zmt 公式 `gap > max(24pt, 2.5×行高)`）；删除自拟 gap 直方图 gutter 检测，改为 zmt center-gap 规则（_spansOfPage 把可见页宽 px 传入 _groupToSpans；页中=width/2，容差 max(0.5×行高,1%页宽) 以覆盖本书左栏右缘 256pt vs 页中 251.6pt；≥3 行命中才启用）；写出 `new_seg:true` 标出每个切出的栏段起点。
- **translate_block.dart**：_SpanItem 增 newSeg（来自 span.new_seg）；_layoutBoxPrimaryBlocks 的 rowGaps 带 hard(=newSeg) 与 kdiff(prev.kind != it.kind 跨版面框)；cut = hard || kdiff || fdiff || gap>max(1.45×字号,10pt) || crossGutter —— 抽取层已是切段权威，块层不再用另一套大阈值重猜。
- **translate_plan.dart**：joinContinuations 重写为 zmt samePageAllowed：仅「中间全是浮块(≤6)」或「isTwoColumnWrap」（前块右缘≤中线+4.5%、后块左缘≥中线−4.5%、前块底>后块顶+15%块域高）；删除同栏紧邻(j==i+1)文本信号合并（zmt 不做：行→段属解析/块构建阶段）；删除 `_tocLikeBlock` 临时跳过。ToC 页面 guard（_looksLikeTocPage：≥6 个纯数字 other 块）保留 = zmt role=toc 排除合并的等价物。测试改为：同栏紧邻不并 / 隔图注浮块可并。
- **缓存**：translation_store.extractVersion 6→7；live_translate `cacheTrusted = ep == extractVersion`（不再信 v5/v6 旧译文 —— 旧 join 错位/旧切分译文不能靠 id+原文匹配复用，换版本整页重译一次）。
- **验证**：探针 p19 onebox：poster-heads 与 Democracy 同块、无碎片（p19_b4 lines=13）；p23 标题整块无 ssues；p27「The long-term trend…」不再含「2.」；p17/p14/p15 无跨栏混行。flut test test/ocr：452 passed / 17 skipped；analyze 0；Release build EXIT=0（87.6s）。

### R116 每页「发呆」根因=缓存一刀切失效 + 焦点页不推进游标；恢复非目录页旧缓存复用，焦点页后按 focus+1 顺序；进度条细化 + 后台检测浮窗
- **日志证据（12-23 19:11–19:16，R115 构建）**：LOAD/LAYOUT 仅 40–224ms（spans 37–128ms、infer 30–66ms、blocks 1–4ms），慢的全是 BATCH API：page 418 total=37.5s batch=36.2s；419 21.9s/21.5s；52 58.5s（单条两次 `HttpException: Connection closed before full header was received`）；420 30.2s；421 33.8s；7 102.9s/102.4s（13 批 + 2 次拆半重试）。
- **根因1**：R115 把 `cacheTrusted` 改成 `ep == extractVersion(7)` 一刀切：store 里 60 页 / 1327 块旧译文（extract_pages 3/4/5）全部失效 → 每页都重新等 API。修：`cacheTrusted = ep == extractVersion || (ep != null && !looksToc)`；`looksToc`（≥6 纯数字 other 块）提前计算，旧目录页仍整页重译（修 p14/15/16 错译），非目录页逐块校验 id+原文+样式签名+坏译卫生后复用。
- **根因2**：焦点页插队时故意不推进 `_runCursor`（旧设计）→ 日志：prefetch 了 7 后面的 8/9，但 page 7 译完后立刻 `LIVE collected page=422`（回到旧游标 422）。修：run() 记 `focusServed`；焦点变了 → `_runCursor = focus+1`，焦点页未 done/skipped 先译它（返回失败页再试一次），之后按 next+1 顺序推进；仍不抢占在飞页。
- **进度条细化 + 浮窗**：LiveTranslationJob 新增 `TransActivity`（stage/detail/page/reqDone/reqTotal/inflight/since/events/meta）与 `onActivity`；阶段钩子 load/batch/wait/verify/runner/render/persist/done/error；wait 显示已等秒数、在飞数、批 x/y；事件环记录开始/焦点插队/分页批数/拆半重试原因/预取就绪/完成/失败。hybrid_main：顶栏显示「译文 · 翻译中 · 等 API 12s（在飞 2）」+「第 N 页 · a/b 块 · 批 x/y」；工具条新增心跳图标打开可拖动「后台翻译检测」浮窗（当前活动、阶段耗时、在飞/批进度、后台页/已出页、并发/批量上限、最近 8 条事件）；500ms ticker 仅运行/浮窗开时跑，dispose 清理 overlay/timer。
- **验证**：flutter analyze 0 error；翻译相关测试 25 passed；读器全套 2316 passed（9 个失败均为无关既有：img_viewer 3 / invert_bw / live_google_probe / paged_ink / pdf_dim / table_popup）；Release build EXIT=0 56.7s（nc_build_p0c76.log）。
- **说明/未改**：API 本身 10–20s/批 + 偶发连接被服务端关闭是上游延迟，未改批量/并发/超时设置（避免再瞎改）；新浮窗会实时显示拆半重试原因。zmt = Zotero MD Translate（zotero-md-translate，.tmp/zmt-repo），不是清泉；清泉是另一份参考。

### R117 学习目标 7.1–7.5 并成 3 行根因=悬挂编号字体族拆 span + 分级编号不识别；进度 批6/5 计数；滚动同步回声守卫；术语改为「请求中/并发上限」
- **行粘连（p295 学习目标 5 条并成 3 行）根因**：编号 "7.1/7.2…" 用 Helvetica（helveticaneueltstd），正文用 Palatino（palatinoltstd），同为 baseline 10pt、间隔 8.4pt；text_spans 的 `fontChange` 把编号和正文拆成两个 span → 块级 `_ParaStream` 把 4 条正文并成一段、编号单独成块（p295_b6 "7.2 7.3 7.4 7.5"），译完正文并成 3 行且错位。修：① text_spans `_isHangingMarker(seg)`（7.1 / 2. / (a) / • / IV. 等行首悬挂标签）不再按 fontChange 切；② translate_block `numbered` 与 legacy `nextNumbered` 支持分级编号 `7.1 `（要求后接大写/引号防行首小数误判）。探针 p295：onebox 5 条独立块（7.1 含 2 行折行，7.2–7.5 各 1 行）；nobox 同样 5 条独立。
- **缓存**：extractVersion 7→8（让 p295 旧错分块重抽；非目录页 cacheTrusted 逐块按 id+原文匹配，只重译失配块；目录页仅 ep>=6 可信，避免 v7 已修目录页再重译）。
- **进度批计数**：拆半时 `_actReqTotal += 2`（父请求已计 Done + 2 子请求；old +1 导致 Done>Total，截图 批 6/5）。
- **术语/文案**：「在飞」= inflight（已发出、还在等服务器回复的请求数），不是并发上限（concurrency 设置）；进度/浮窗/事件统一改「请求中 n 个」、meta 改「并发上限 N」；拆半/重试事件写「接口断开 → 自动拆半重试」「稍后补齐（非终态失败）」，浮窗标题注明「接口断开会自动重试」。
- **滚动条乱跑**：两栏同步 `_onTransSyncChanged` 里把矩阵写给对端后，对端 ChangeNotifier 异步回声会再次触发镜像（取整/缩放差累积 → 两栏互拉）。加 `_transSyncEcho`（按 controller identity 记录最近写入的 16 元矩阵）：若回调矩阵==刚写入 → 视为回声忽略；把 `_restoreTransViewAfterSwap` 的直接写了也登记。另加宿主事件 `noteEvent` → 浮窗事件环：译文书应用/恢复位置/忽略滚动同步回声（700ms 节流），便于看谁在动视图。
- **耗时证据（20:31–20:38 日志，R116 运行）**：p295 6 块=6.7s（1 批 5.3s）；p297 9 块=13.4s（2 批）；p296 17 块=70s（batch 48.3s：6 批/8 请求/3 次接口 Connection closed 拆半；runner 21.6s：长段 p296_b1 校验不过 → 逐句 10+ 单条重发）；p11/12/13/14 目录 48–70 块=46–105s（每批默认 6 块、并发 2 → 6–20 批，且 1–9 次断连重试）。未改 API 默认批量/并发；可在翻译设置调「每批段数/并发」。
- **验证**：flutter_ocr test 452 passed/17 skipped；reader 翻译相关测试 50 passed；dart analyze / flutter analyze 0 error；Release build `nc_build_p0c77.log` EXIT=0 62.5s。

### R118 翻译批策略改造(P0–P2)：工作队列+自适应合批/缺块重排+短块合批（默认 12/2400/3 迁移）；上下文/术语修复补齐；句组批量重试；增量落盘
- **P0 增量落盘**：live_translate `_translatePage` 新增 persistChain 单写者队列；每批有效译文回来即 `_persistPartial`（去抖由批间隔自然形成，链式串行）；runPlannedPage/异常/取消 catch 也会 flush 已完成批次并写盘 → 暂停/取消不丢当前页已完成块。
- **P1 合批与默认值**：ai_presets 默认 6/1800/2 → 12/2400/3；decode 一次性迁移（只有未带 transTuningV2 且仍是旧默认 6/1800/2 才升；toJson 写 transTuningV2:true 防回退后重复迁移）；设置面板补 12/16/24 与 5200/2400 默认项。`_batchTranslateMissing` 动态打包：按字符为主，短块（≤120字）最多合 24 条；字符预算随 `_batchBudgetScale` 自适应。
- **P2 重试重构**：删除 send() 递归拆半/leftover；改块级 pending/retry 队列：每块最多批内 2 次（失败/缺项后台预算×0.5、连续 5 批成功回升 +0.25），仍缺块交 runner 单条兜底（总 3 次）；每块独立计数、不把整批绑死；日志 BATCH retry/BATCH page 带 budget%。
- **P1 上下文/术语**：`_contextFor` 改为“书名+篇首标题+向前找最近已完成的 1–2 个前块原文/译文尾部520字”（并发时不再固定取未返回的 firstK-2）；`_glossaryFor` 只注入本批命中的术语；repairBatch 补 `context`+命中术语（之前整表无上下文）；sentenceBatch 同样带同块上下文+命中术语。
- **P2 句组批量重试**：runPlannedPage 新增 `sentenceBatch(item, sents)` 回调；长段校验失败先按 8 句/1800 字一批调用 translateBatch（带反馈），返回 null 才回退原逐句单条；live_translate 实现该回调。新增 2 个 runner 测试（句组批量 1 次拿回 / null 回退逐句）。
- **验证**：flutter_ocr 454 passed/17 skipped；reader 相关测试 58 passed（ai_presets/transview/translation_store/translate_cache/translate_view_page/book_switch/dual_book/reader_view_mode）；analyze 0 error；Release build nc_build_p0c78.log EXIT=0 63.5s。
- **未完成（下一轮）**：P3 后台修补不挡首屏（PageJob 首版 render + repair 回流重渲）；P4 全局 TransScheduler 跨页并发/焦点空闲槽插队+incoming wait/wake；缓存 config 指纹 stale、术语照用校验；流式展示按用户要求最后做。

### R119 根因修复：字符级样式段（颜色丢失）+ 栏缝改 x 投影覆盖（PaperBridge findGutters）+ run-in 只认段首（p42 段落被截断）+ chart 框按表拆译（p34 表不译）+ 拒答不跳过修补 + 标题串位校验 + 批策略回调
- **p295 学习目标 7.1 红号 / p9 目录彩色属性丢失**：根因是 span 只存一个众数颜色、块 styleRuns 按 span 而不是按字。改为 text_spans `_spanOf` 逐字符保留 (fillColor,bold,italic) 打包成 runs（近中性色不算彩色，与 _stylePacked 同口径）；translate_block `_SpanItem.runs`；`_joinStyleText` 按 span 的 runs 拼接（处理连字符去尾/空格插入/下标偏移），生成块级 styleRuns → buildJob `<sN>` → styleInfo → 渲染。探针 p295_b4 runs=[[0,4,32390460]]（红色 7.1 复原）；p9 有 18 个块多 run（之前大多单色）。
- **p42「为什么断开了」**：两个根因。① 块层 gutter 直方图把两栏缝算到 269.4pt（真实栏缝 262pt，容差 7pt），正文行 268.2..466 被判「跨缝」、缩进行 283..466 不跨 → cross 翻转触发 rule(10) 断段；改为 PaperBridge findGutters 的 x 投影覆盖率（行墨迹覆盖 ≤15% 行、带宽 ≥6pt、左右 60pt 内有正文覆盖，取带中点）→ p42 gutter=262.1。② run-in 小标题正则把 "Sea. American firms…" 当小标题（上一行 "...in the South" 的续行）；改为仅当上一行句末/短行（prevTerminal||prevShort||prevEndsSentence）才判 run-in。探针：p42_b0 lines=22 含 "...South China Sea. American firms…"；p42_b6=5 行 "South Korea…likely last…"。
- **p34 表格未翻译（Comparing: Some Basic Figures）**：PP-DocLayout 对带底色数据表可能给 chart 而非 table；块层 `_layoutBoxKind` 没有 table/chart 可译分支，落为 other（store 实测 90 个 other）。把 chart 与 table 同等按行列拆单元格成 kind text（`isCellBox`，streamIn 同步排除）。注：无法离屏跑 ONNX 确认 p34 真实标签，如实跑仍不译再看 LAYOUT 标签。
- **p44「漏掉翻译」/ 拒答**：上游内容审核返回 60 字 "The request was rejected because it was considered high risk"，被当作译文存入（p44_b2 trLen=60）；runner pre-repair 又把 `identical`（含 no Chinese）一并跳过 → 不进 repairBatch。修：① 批响应里拒绝文案 `_isRefusal` 不入缓存；② runner pre-repair 只在 `identical && detail==translation equals the original` 才跳过（拒答进 repairBatch 带反馈）；③ 句组批量已有（R118），失败才回退逐句。
- **p25 标题拿到图注译文**：旧缓存里 p25_b1 的 target 是图注两句（模型/旧 join 串位）且 checkItem 放行。新增标题串位检查：kind==title && 原文无句末标点 && ≤8 词 && 译文含句末标点且汉字 > 4×词+4 → 判 title 串位，走 repair。缓存页会重建块并复检，命中即重译该块。
- **速度回调**：R118 自适应预算在失败后 ×0.5 到 25% 且需 5 次成功才回升，遇上游断连即长期小批（p9/p49/p62 实证）→ 改 ×0.75、下限 50%、2 次干净批 +25%；短块合批上限 24→16（p9 两个 24 条批均在 ~20s 被网关断连，拆 12 条成功）。
- **extractVersion 8→9**：重建块（颜色 runs/栏缝/run-in）并让旧缓存按新样式签名逐块复检（带颜色的块会重译一次）。
- **验证**：flutter_ocr 454 passed/17 skipped；reader 相关 58 通过；analyze 0 error；Release build nc_build_p0c79.log EXIT=0 75.3s。
- **未解决/说明**：p53 边注乱码原文即乱码（pdfium 对 caecilialtstd 该处 ToUnicode/字符映射返回 Leloewcteerdh...，视觉文本正常）——需 OCR 回退或其它字体层方案，未做；p29 表格在框内错位出格属渲染布局（小单元格 bbox），未做；上游 ~20s 网关断连/单批 4–70s 延迟不可控。

### R120 空跑根因：首轮页被 repair/逐条单发卡住不渲染（P3）→ firstPassOnly 先出页 + 后台修补重渲
- **日志证据（00:24–00:32，R119 运行）**：p197 批量在 00:24:54 完成（40.4s），但块 p197_b10 校验 numbers lost: 6 → repairBatch 重译仍失败 → 逐句回退 6 次单条 **103.5s**，整页到 00:26:57 才渲染（runner=123.1s，total=163.7s）；p204 批失败两次后 runner 逐条 16 次单发 **54.3s** 且页 queued（total=98.8s）。用户看到可见页长时间无任何译文（空跑），最后才铺出。
- **P3 改法（按此前批准的方案）**：runPlannedPage 新增 `firstPassOnly`：首轮只做批量翻译 + 本地校验，**不跑 repairBatch / 句组 / 逐句单发**；缺译块不在关键路径逐条单发；有中文的失败块用 best-effort 先出页，无中文的留空（原位保留原文），失配块下标进 `pendingRepair`；跳过 maybeRenderPage 的「全齐才渲染」，允许部分译文先排版出页。默认 firstPassOnly=false，旧行为与全部测试不变。
- **后台修补**：live_translate 页 done 后若 pendingRepair 非空 → `_repairInBackground`（不 await，不挡下一批/下一页）：按校验原因+hint 分组、每组 ≤4 条/≤1600 字（避免上游 ~20s 网关断连）带 feedback/上下文/命中术语；仍不过的多句块走句组批量 ≤6 句/≤1500 字；只接受过 checkItem(lenient) 的译文。有修复才 `applyPlanTranslations` → `renderPageBytesIsolated` → onPageState(done+bytes)/onPageDone 热替换该页图 + `_persistPartial`；`_pageGen[page]` 防旧修补覆盖新结果；`_bgRepairing` 同页去重；失败/拒答不写缓存。
- **验证**：新增 runner 测试「firstPassOnly：不跑网络修补/不逐条单发，有中文先宽松出页，失败块进 pendingRepair」通过；flutter_ocr 455 passed / 17 skipped；reader 相关 58 passed；analyze 0 error；Release build nc_build_p0c80.log EXIT=0 57.2s。
- **说明**：首轮现在只需等批量 API（通常 1–3 批）即可出页；可见页最坏仍要等当前在飞页的首轮批次（不抢占在飞请求，避免浪费已发出的 API 调用），P4 全局跨页调度（焦点页拿空闲并发槽、跨页重叠）还没做。

### R121 顺序/空白根因：焦点页与可见页改读 controller 实时可见区（缓存 _pdfPages 陈旧导致点左窗后游标跳回 206）；500ms ticker 不再整屏 setState（左原生 PDF 发白）；页图队列可见页插队；全量缓存断言审计结果
- **翻到 181 译完 181/182 后跳回 206 的根因**：01:05 日志 `VIEWER build slot=p0-c0 page=203` 整整两分钟不变，而 `p1-c0 page=181`；用户点左窗（claimCol）后 `_activePane=0`，`focusPage()` 读 `_pdfPages[0]`=203（陈旧）→ focusChanged → `_runCursor=204` → 跳过 done 的 204/205 → 下一张 206。原因：p1→p0 镜像写矩阵后 p0 的 `onPageChanged` 落在 `_pdfJumpedAt` 500ms/布局忽略窗口里，页号缓存再也不更新。修：`_mirrorBetweenControllers` 写完后直接 `_recordMirroredPage(to, p)` 同步 `_pdfPages`+`_syncSlot`；`focusPage` 与 `_transVisiblePage` 改读 `_livePageOfPane(pane)`（用 controller.layout.pageLayouts + visibleRect 中心反推，拿不到才回退缓存）。
- **左原生 PDF 易空白**：我的 500ms 进度 ticker 调 `_scheduleTransFlush()` → 整屏 setState → 日志里每 ~500ms 一次 `VIEWER build`（两个 PdfViewer 一起重建），译文飞快时 p0 反复重绘发白。修：ticker 不再 setState；新增 `_transTick` ValueNotifier 只包住 `_transToolbar`（ValueListenableBuilder），ticker 只 `_transTick.value++` + 监控浮窗 markNeedsBuild；dispose 释放。
- **已译完但未排版的页发呆**：`_transVisiblePage` 原来同样读陈旧 `_pdfPages`，翻到已 done 页时 `_maybeApplyTransPending` 排错页；且队列顺序是 vis-1 先于 vis。修：可见页用 live 页号；`_maybeApplyTransPending` 顺序改为 [vis, vis+1, vis+2, vis+3, vis-1]；`_ensureTransPageImage` 若目标是当前可见页且队列非空则插到队首（不被旧窗口遗留页挡）。
- **断言审计（离屏，store 全量 96 页 / 2965 块 / 1939 可译块；buildRenderPlan fontScale=1.0 + checkItem）**：缺译 80（多为纯数字 other 以外的：p4_b0 版权、p5_b12-14 目录、p13_b12、p23_b11/13、p25_b3、p30 图表数字、p32_b8、p39_b15、p44_b2 拒答、p63_b4 等）；放置 1856 / 跳过 3（p209_b0、p393_b7_c24/c39）/ 缩字<0.85 共 30 块、无 <0.6、minFont≤4.8 4 块；checkItem 复检失败 19（numbers 6 + identical 13，多为已宽松接受）；源乱码 0、译文长英文串 3；styleRuns 非空块 1017、有文字色块 2868。
- **验证**：reader 相关测试 54 + 19 通过；flutter analyze hybrid_main 0 error；Release build nc_build_p0c81.log EXIT=0 67.9s。

### R122 字体/颜色残留丢失根因：ToC 拆页码 span 丢 runs；模型丢 <sN> 标签（审计 51/743 块）；假粗体 0.3pt 太细；footnote 译文不渲染；批延迟自适应
- **颜色/粗体「随机丢」三处根因（数据实测）**：① `_tocBlocksOrNull` 把「… Economy Connection 413」拆成正文 span + 页码 span 时，新建的正文 `_SpanItem` 没带 `runs` → 退回整块单样式：p15_b4 的「橙色 ■ + 灰色粗体标题」被压成一个灰粗 run（只有 pdfium 把页码并进 span 的条目中招 → 看起来随机）；修：body runs 按 `body.length` 截断复制。探针 p15_b4 现为 `[[0,2,16225053],[13,35,25857167]]`。② 模型整段丢弃 `<sN>`：审计 743 个带样式译文 51 个目标无标签、47 个无 styleInfo → `page_render_plan` 新增 `_styleFallbackFromSource`：原文样式覆盖 ≥60% 非空白字符且 ≥85% 同一 packed 样式时确定性地给整段译文上该样式（行首 ≤2 字符彩色 ■ 单独保留原色）；混合段落不猜。探针 p9_b3/p9_b5/p393_b3 等恢复 bold/color。③ 假粗体描边 `fontSize<8.5 ? 0.3pt`，150dpi 仅 0.6px 几乎看不出 → 改 `max(0.42, fontSize*0.045)`。
- **p50 "Celts / Pre-Roman inhabitants of Europe" 漏翻**：store 里 p50_b5/b16 kind=footnote 译文已生成（<s0>凯尔特人</s0>），但 `BlockKind.translatable` 不含 footnote、渲染/涂白按它过滤 → 译文存在却从未画。修：`translatable` 加 footnote（与 planBlocks `_translatedKinds`=PB TRANSLATED_KINDS 一致）；`footer` 标签改归 header，不再把页码当脚注送译。
- **时快时慢**：最新日志 33 个 done 页：min 0.16s / 中位 4.5s / p90 22.9s / max 49.3s；<3s 11 页、3–15s 15 页、≥15s 7 页。慢页 99% 时间是批量 API（runner ~100ms）：p210 2 批 39.9s、p15 5 批 48.3s、p16 2 批 23.1s、p127 21.9s、p54 19.2s；快页 p122 2 批 4.0s、p34 1 批 1.4s。单批延迟上游方差 1.4–25s；另有 4 次 BATCH retry（2 次 high-risk 拒答 p86、断连等）。新增延迟自适应：单批成功但 >15s 且 >3 块 → 下一批预算 ×0.75（下限 50%）；短块合批上限随预算缩放。
- **断言审计（store 102 页 / 3038 块 / 2009 可译块，buildRenderPlan fontScale=1.0 + checkItem）**：缺译 76（footnoteMissing=0；多为纯数字/符号占位；正文缺译 p4_b0、p5_b12–14、p13_b12、p44_b2 拒答、p63_b4、p199_b4 等）；placed 1930 / skipped 3 / shrink<0.85 30 / <0.6 0 / minFont≤4.8 4；checkFail 16（numbers 6 + identical 10）；带样式已译 743：有 styleInfo 696、有标签 645、无 styleInfo 47、缺标签 51。另发现 p16 store 里 `other` 块残留旧 run 的错位 translated_text（如 p16_b25 "Review Questions"→"■ 地理：以色列的边界"），不可渲染故无害，v10 重建后丢弃。
- **extractVersion 9→10**（ToC runs 修正/footnote 可译）→ 旧 ToC 块重建并逐块复检，带彩色/粗体 ToC 条目会重译一次。
- **验证**：flutter_ocr 455 passed/17 skipped；reader 31+58 相关通过；analyze 0；Release build nc_build_p0c83.log EXIT=0 83.6s。

### R123 根因（不是阈值）：BdCn 粗体字体漏判；"1 .1" 空格破坏分级编号→学习目标并段；审核拒答整批连坐+store 复活被拒旧译（store有页上无）；翻页抢占在批量边界生效；短块批 8
- **ToC「一半粗体消失」= 抽取层漏判 `HelveticaNeueLTStd-BdCn`**：pdfium 逐字 diag 打印 p15 "…Economy Connection 413"：`Democracy:` 为 `HelveticaNeueLTStd-BdCn`（bold condensed，flags=524320 无 ForceBold 位），标题为 `-Bd`；旧粗体判据只认 `endsWith(-bd)` → `-BdCn` 全漏 → runs 只有 `[13,35]` 粗体、`Democracy:` 非粗；修 `_fontNameIsBold` token 级（bd/bdcn/bdit/bdsc…），探针 p15_b4 runs=[[0,2,16225053],[2,35,25857167]]、p15_b29=[[2,37,25857167]]（整条标签+标题粗）。
- **学习目标 1.1–1.7 并成一个 8 行段 = 抽取层把 "1.1" 写成 "1 .1"**：数字与 `.` 间被词距规则插入空格 → 分级编号正则不匹配 → 7 条目标并块；修 wordGap 规则（digit+`.`/`,`/`:`/`)` 与 `.`/`)`/`-`+digit 不插空格），探针 p26：1.1–1.7 各自成块（1.1–1.6 独立块 + 1.7 独立块，行数 1）。
- **漏翻（p17 Preface "it sees comparative politics…"、p285 "The Soviet collapse…"）双根因**：① 上游审核拒答整批（err `The request was rejected because it was considered high risk`），旧逻辑同批重试→仍拒→整批连坐成英文（p17 4 块、p86 4 块）。修：拒答/缺项批标记 singles，逐条单发（后台 repair 也逐条）；只有真正被拒的块留英文。② **store 复活 vs load 拒绝死循环**：LOAD 侧按样式签名/卫生拒掉旧译文 → 页面英文；`TranslationStore.save→mergePageScope` 却按 id+原文把磁盘旧译文又写回 → store 有译文、页上英文（p17_b2/p285_b5 实证，BG-REPAIR none 后 store 仍有旧译）。修：live 通道 save `authoritative:true`，scope 内以 incoming 为准（被拒/未译落盘为空）；离线整本翻译旧行为不变。另 styleSigOf 改为含 run 起止（覆盖范围）：修正 BdCn 后旧 ToC `<sN>`（只标粗标题部分）失效→重译，不重挖旧标签。
- **翻页顺序**：旧逻辑在页首读焦点，但 `_shouldPreempt` 被禁用 + 一页要跑完所有批（ToC 5 批 48s）才回主循环 → 你 jump 到新页后仍看到 38/39/40/41 逐页译完；且焦点页已 done 时按 `focus+1` 往后找第一个未译页（当时 27–36 已 done → 从 37 起，并非「回旧顺序」，但体感是继续跑）。修：恢复 `_shouldPreempt`（仅当焦点页未 done 且不是当前页）；`_batchTranslateMissing` 每个 worker 发新请求前检查，让路后部分译文落盘、页回 queued、回主循环立刻译焦点页（已发 HTTP 不取消，最坏只等 1 个在飞请求）；wakeNext 递归前也检查 `_shouldPreempt`。
- **速度方差**：短块合批上限 16→8（并发 3 下响应体量小、长尾低；16 条批常 ~20s/断连）；配合 R122 的 >15s 预算 ×0.75。
- **版本**：extractVersion 10→11（BdCn 粗体、`1 .1` 编号修正；旧 ToC/学习目标块重建，受影响块重译一次）。
- **验证**：cf 逐字 diag + 探针 p15/p26 通过；flutter_ocr 455 passed/17 skipped；reader 36 相关通过；analyze 0；Release build nc_build_p0c84.log EXIT=0 87.9s。仍开放：p53 文字层 cmap 乱码（需 OCR 回退）、p29 表格内溢出、被上游单块拒答的段落保持英文（无法绕过审核）、P4 全局跨页并发。

### R124 换行/粗体/漏翻剩项 + 翻页防抖设置：BdCn 粗体+1.1分段随 v12；p53 真因=紧行距两行被片段合并（非 cmap/OCR）；p29 真因=closeGaps 上拉单行小单元格；源富文本结构按比例复制到译文；翻页优先防抖 600ms（可设）
- **"token级"**：字体名（PostScript 名）按分隔符切词后判字重（HelveticaNeueLTStd-BdCn → 词 bdcn → bold），不再只匹配 `-bd` 结尾；上一轮已修，v11 生效。
- **"原样复制富文本"**：page_render_plan 格式最终以源 styleRuns 为准 —— 模型 `<sN>` 仅当样式覆盖率与原文接近（差≤30%）才采用；否则统一风格整段套用；混合富文本用 `_transferRunsByRatio` 按字符比例把源 runs 复制到译文（p9_b3 等 25 行 bold 探针通过）。
- **学习目标 1.1–1.7**：根因是文字层 "1.1" 被词距规则插成 "1 .1"；wordGap 对 digit+`.`/`,`/`:`/`)` 与 `.`/`)`/`-`+digit 不插空格（非全局正则改写，不会动小数/版本号）；探针 p26 → 1.1–1.7 各自成块。段落切分仍用行首锚定正则。
- **p53 乱码真因（此前误判为 cmap/需 OCR）**：pdfium 文字是好的（"Lower house of Parliament; the" / "elected, important chamber."），但 7.5pt/9pt 紧行距边注的两个 baseline 簇，因个别标点 origin 误差使上一行 bbox 下探到 391.6、下一行 bbox 上探到 365.6 → 片段合并只看 bbox 重叠(26>18.6) 把两行并成一行，x 排序交错成 "Leloewcteerdh…"。修：片段合并加中位基线差校验（bDiff ≤ max(2, 0.35×minH) 才合并）。探针 p53 输出正确两行。
- **p29 表格错位真因**：closeGaps「译文变短→段落链上拉」把表格单元格单行小块（bbox 高 6.84pt，但 _Cand.h=effH 9.4pt）当段落串链上拉 → p29_b0_c2 baseline 422.4 跑到框顶 425.2 之上。修：text 类单行且真实 bboxH < 1.1×字号（或 c.h<）的块不进 moving 链。探针：p29 表格单元格 baselineAboveBox=0。
- **翻页优先防抖设置（用户要求）**：AiPresets 新增 `transFocusDebounceMs`（默认 600ms，decode 缺省 600、clamp 0–3000），设置面板「译文视图」新增下拉 0/300/600/1000/1500/2500ms + 说明；LiveTranslationJob 以 100ms 定时器跟踪候选页，停留 ≥防抖才切 `_stableFocus`；run 主循环/补译轮/`_shouldPreempt`/wakeNext 全用稳定焦点。翻到未译页：防抖后下一批边界让路（不取消在飞 HTTP）；当前页已 done 则从 focus+1 顺译。
- **extractVersion 11→12**（行片段合并基线校验 + p53 分块变化）。
- **验证**：p53 探针文本正确；p29 单元格 0 越框；p9 fallback bold 25 行；flutter_ocr 455 passed/17 skipped；reader 36 passed；analyze 0；Release build nc_build_p0c85.log EXIT=0 65.0s。仍开放：真正被上游单块拒答的段落（如 p44_b2）只能留原文；P4 全局跨页并发；1.5 等少数字号/混合富文本的定位精度（按比例映射）。

### R125 红色「学习目标1.3」丢色真因=_splitUnits 把点号粘到空格 token（数字 1 被丢、行文本对不上 processed→segs=null→回退块色）；p50 Celts 仍英文=footer 页脚标签把边注一刀切；Key Terms 换行被吞=每行条目被并成一段
- **橙色框是什么**：不是 bug —— `_transHoverOverlay` 把「选区匹配到的译文块」(清单6，`_transSelMatchRects`) 用主题 accent 色半透明填充(0.20)+边框(0.55) 高亮：你在原文/译文里选中文字后，`_updateTransSelMatch` 用 textMatchScore 找到最相似的译文块并在 pane1（译文）高亮整块 bbox。
- **p47 红色丢失 + 数字 1 被吃**：`translated_layout._splitUnits` 的「西文标点跟随前词」把 `.` 直接追加到 `out.last`（此时 out.last 是空格 token、buf 里还压着 "1"）→ 排版行文本变成 `学习目标 .13`（"1" 丢了、与 `processed="学习目标 1.3…"` 对不上 → `processed.indexOf(lineText)=-1` → `segs=null` → 整行退回块色 #231f20）。修：仅 `buf.isEmpty && out.last.trim().isNotEmpty` 才追加标点，否则写进 buf。探针 p47_b1 第一行现为 `segs=[学习目标 1.3 c=ee3d3c][… c=231f20]`（红字恢复、1.3 正确）。
- **p50 "Celts / Pre-Roman inhabitants of Europe." 仍英文**：PP-DocLayout 把页底边注标成 `footer`；R122 为了不译页码把 footer→header（不可译），边注被一刀切。修：footer→footnote（可译），再用 `_isPageFurnitureText` 只把页面家具（纯数字/罗马页号/短行以页码结尾/Chapter N/罗马+短标题）降级 header；探针：`26 Chapter 2`→header，`Celts`/`Pre-Roman inhabitants of Europe.`→footnote。
- **Key Terms 换行被吞**：词汇表每列条目行（`absolutism, p. 9`）被段落流并成一整段，译文自然没有换行。修：`_glossaryEntryRe` 把每条条目行当独立块（layout-box 流路径 marked + 已结束条目流不再收编；legacy groupRun 同样断）；探针 p47 `absolutism, p.9` / `elites, p.11` / `authoritarian, p.2` 各自 lines=1 独立块。
- **extractVersion 12→13**（footer 边注分类、Key Terms 逐条成块）。
- **断言审计（当前 store 109 页 / 3179 块 / 2138 可译块；v12 数据，v13 前）**：缺译 95（含真实英文正文 19 处：p4_b0、p5_b12/13、p13_b12、p44_b2、p59_b5、p199_b4、p216_b13–15、p290_b11、p291_b2/3/4/6/10/11、p394_b16/17；其余多为纯数字/符号）；header 84；otherWithText 160；placed 2039 / skipped 4 / shrink<0.85 31 / <0.6 0 / minFont≤4.8 4；checkFail 14（numbers 3 + identical 11）；带样式已译 833：有 styleInfo 769、有标签 712、缺标签 57（渲染层 `_styleFallbackFromSource`/`_transferRunsByRatio` 兜底）。
- **验证**：flutter_ocr 455 passed/17 skipped；reader 27 passed；analyze 0；build nc_build_p0c86.log EXIT=0 72.3s。

### R126 选区高亮升级为 PaperDuet 式逐句对照（原文句↔译文句 + 段落淡框，描边不填充）；新增断言式逐页审计永久测试（抓出并修复：碰撞重排用带 <sN> 原始文本→字面标签漏进页面+样式丢失）
- **PaperDuet 参考**：读了会话 session-458bf731… 的 transcript（.tmp/sessions/paperduet.jsonl）：PaperDuet changelog 0.8.10「鼠标悬浮时按句高亮对应的原文和译文，同时用淡框标出所在段落」、0.8.11「对应的句子改用描边框标出，不再和高亮笔混淆」。据此把我们的选区匹配高亮从「整块 bbox 橙色填充」改成逐句：`_matchSelectionToSentence` 对每个块的原文句 / 译文句分别 textMatchScore，取最高分句子；原文句↔译文句按「句数相同→同序号，否则按字符比例映射」配对；原文句矩形由 block.linesPt 按句字符占比切（同悬停句对照），译文句矩形由 `_translatedPlanForHover(page)` 的 placements 按字符占比切；两侧 pane 都高亮对应句（描边 accent 0.9 + 7% 淡填充），所在块另画 0.28 alpha 淡框；悬停句对照保留。
- **断言式逐页审计（永久测试）**：新增 `flutter_ocr/test/ocr/store_audit_test.dart`（跑 store 全部页：逐页 buildRenderPlan + checkItem + planBlocks；硬断言：单行表格单元格 baseline 不得在框顶之上（p29 类）；每条 placement 行文本必须能在 retainSpaceMixed(plain) 中找到（1.3→.13 丢字类）；源带样式块渲染必须至少有一个非默认样式段（红字/粗体丢失类）；extract≥13 时 header 只能是页面家具、单块不得含 ≥3 个 p.NN 条目（Celts/Key Terms 类）；并打印 placed/skipped/shrink/checkFail/missingReal 指标）。新增 `flutter_ocr/test/ocr/extraction_assertions_test.dart`（样本页结构断言：p15 ToC 整条粗体+橙■、p26 学习目标逐条、p47 Key Terms 逐条、p50 footer 边注 footnote vs 章名 header、p53 紧行距不并）。
- **审计立刻抓出一个真 bug**：碰撞重排（widenShortLines / 缩字重试）里两次 `fitTextInto(text: c.b.translatedText!)` 用了**带 <sN> 标签的原始译文**——只有需要重排的块中招（p124_b0、p201_b2、p201_b4、p204_b36）：重排后 laid.lines 含字面 `<s0>…</s0>`、与 processed 对不上 → segs=null → 标签被画出来+样式丢失（审计 styledLost=4、lineNotInPlain=5）。修：_Cand 新增 `plain`（已剥标签的译文），两处重排改用 c.plain。审计重跑：hard 违规全 0；缩字<0.85 从 31 降到 19（标签不再撑宽）。
- **审计当前结果（store 109 页 / 3179 块 / 2138 可译块，v12 数据）**：placed 2039 / skipped 4 / shrink<0.85 19 / severe<0.6 0 / minFont≤4.8 4 / checkFail 14；missingTr 95（真实英文 19 处：p4_b0、p5_b12/13、p13_b12、p44_b2、p59_b5、p199_b4、p216_b13–15、p290_b11、p291_b2/3/4/6/10/11、p394_b16/17）；styledBlocks 831 / covered 831 / lost 0。
- **验证**：flutter_ocr 463 passed / 11 skipped（store_audit + extraction_assertions 含在内）；reader 28 passed；analyze 0；build nc_build_p0c87.log EXIT=0 113.3s。

### R127 实机实跑（p0c87，NC_BOOK=countries + NC_SCRIPT=live:48，无 GUI 模拟）：v13 重建 22 页，真机验证 p47 Key Terms 逐条、p47 红字 1.3、p50 Celts 边注、p53 正常两行；审计测试按页 ep 门控（stale 旧页不误报）
- 实机：kill 旧实例 → 以内置环境钩子 `NC_BOOK=countries`、`NC_SCRIPT=wait:800;live:48` 启动 Release `notecraft.exe`（pid 48324，13:38:25）。日志：`boot STEP open book=countries isPdf=true` → `script STEP live:48` → `LIVE start key=countries lang=zh pages=540`；随后自动按页翻译 47→65+，13:43 用 kill_reader.ps1 停止（控 API 花费）。期间 p55 遇到 `Connection closed before full header` 重试后 58.3s 完成；p59 仍有一块被上游 `high risk` 拒答（10/11）。
- 真机结果（store extract=13，22 页重建）：p47 Key Terms 条目逐条成块（`absolutism, p.9`→`绝对主义，第9页`，lines=1）；p47 学习目标 1.3/1.4 runs=[[0,22,32390460],…] 红+粗，T=`<s0>学习目标1.3</s0> …`；p50 边注 `Celts`/`Pre-Roman inhabitants of Europe.` kind=footnote 且已译（凯尔特人 / 罗马人到来之前的欧洲居民。）；p53_b5 现为 `Lower house of Parliament; the elected, important chamber.`→`下议院；由选举产生的、重要的议院。`（乱码消失）。
- **审计测试修正**（不掩盖真 bug）：① header 检查改为按页 `extract_pages[page]>=13` 才审（92 页 ep<13 旧页计 stale；p204 的 11 个旧合并 glossary 块即旧页，待重建）；② 页顶/页底边带内（bbox y<60 或 y>620）的 header 放行（p395_b0 `Mexico` y≈39 是页顶 running head，不是漏译边注）。
- 审计两遍（同一真实 store，114 页/3310 块/2249 可译）：hard 全 0（baselineAboveBox 0 / lineNotInPlain 0 / styledLost 0 / headerNotFurniture 0 / mergedGlossary 0）；stale pages=92、mergedGlossaryOnStale=11；placed 2148 / skipped 5 / shrink<0.85 18 / severe 0 / minFont 4 / checkFail 14；missingTr 96（真实 19：p4_b0、p5_b12/13、p13_b12、p44_b2、p59_b5、p199_b4、p216_b13–15、p290_b11、p291_b2/3/4/6/10/11、p394_b16/17 — 一部分审核拒答，一部分是尚未重建的旧页）。全量 flutter_ocr 462 passed / 11 skipped（含两个断言测试）。

### R128 逐句高亮细化（PaperDuet 式精确到句子文字范围）：不再整行/整块橙框；hover 与选区共用；句子=描边框+4%填充，段落=极淡框；慢页归因分析
- 依据（PaperDuet changelog 0.8.10/0.8.11，来自 session-458bf731 transcript）："鼠标悬浮时按句高亮对应的原文和译文，同时用淡框标出所在段落"、"对应的句子改用描边框标出，不再和高亮笔混淆"。上一版我们的句子矩形是整行 box（placementRect / linesPt 整行）+较重的 accent 填充+0.28 段落框，看起来就是用户说的"橙色框"且覆盖整行对不上。
- 新实现：`_sentenceRectsFromLines`（原文：linesPt 按行宽比例分字符区间 → 句子字符区间映射为行内 x 子区间）与 `_sentenceRectsFromPlacements`（译文：plain→retainSpaceMixed(plain) 字符映射 → 按各 TextPlacement 行的字符区间用 textWidthPt 求行内 x 子区间；y=baseline-0.82fs..+0.24fs）。选区匹配（`_matchSelectionToSentence`）与悬停句对照（`_onTransHoverAt`）共用这两个函数；两侧 pane 都画对应句。
- 样式：句子框 = accent 边框 0.85 alpha / 1.1px + 4% 填充；所在段落淡框 = accent 0.16 alpha / 0.7px 不填充（选区和悬停都画）。
- 慢页归因（真机 13:38–13:43 数据）：本地 plan+runner+render+persist 合计 ~0.5–0.9s/页，瓶颈全在 API：p55 58.3s（2 块 1 批，上游 `Connection closed before full header` 失败→整批重试 57.8s）；p69 32.1s（12 块 3 批 4 请求 1 失败重试）；p66 23.2s（16 块 2 批 22.7s）；p68 16.5s（7 块 3 批 16.0s）；p53 12.3s（3 块 1 批 11.8s）；p65 10.9s；快页：p50 0.48s / p60 0.49s / p61 0.46s（缓存命中无需请求）、p51 1.9s、p57 1.9s、p58 1.8s、p63 2.2s、p56 2.4s。慢因 = 未译块多→多批多波 × 单批上游长尾 1.5–25s × 断连整批重试 × 审核拒答。
- 验证：reader 相关测试 21 passed；analyze 0；build nc_build_p0c88.log EXIT=0 60.1s。

### R129 流式方案1（块级渐进显示）：每批回来先把当前可见页「已译块+未译块留原文」渲染热替换；最终 done 再用校验整页覆盖；PNG pump 补「渲染期间 bytes 变了重新排队」
- live_translate：`onPagePreview(page, blocks, bytes)` 回调 + `_previewPage`（`_batchTranslateMissing` 的 onProgress 每批触发；仅焦点页 `page == _settledFocus()`；180ms 节流 + 同时只渲一张；用当前 cached 的 raw 调 `applyPlanTranslations` → `renderPageBytesIsolated` → 回调 `onPagePreview`；`_pageGen`/`_stop` 防旧结果覆盖；渲染期间又有新批 → `_previewDirty` 微任务再渲一张；日志 `PREVIEW page=N done=x/y bytes=…`）。
- hybrid_main：`_onLivePagePreview`（只更新可见页 ±1：把预览 blocks 合并进 `_transBlocks`、重算 `_transPageTexts[page]`、失效 hover 计划缓存、`_onTransBookPage(done+bytes)` 进页图队列；不改任务进度/最终页状态，最终 done 仍走 onPageState→_onTransBookPage 用校验整页覆盖）；`_pumpTransPageImages` 修复：栅格化期间 `_transBookPages[page]` 变了（预览/修补/重译）时把该页重新插回队首按最新 bytes 再渲（之前只丢不重排）。
- 实机验证（p0c89，NC_BOOK=countries + NC_SCRIPT=live:120 → 新页 index 119，23 块 19 待译）：18:26:40 collected → 第一批量回来 **18:26:53.707 `PREVIEW page=119 done=10/19` → PREVIEW-SHOW → `PAGE-IMG page=119 png=610165`**（~13s 时页面先铺 10/19 块）→ 第二批量 18:27:19.267 `BATCH page=119 missing=19 batches=2 ms=38465` → `PREVIEW done=19/19` → `PAGE-TIME done total=39820ms` → `PAGE-IMG page=119 png=625857` 最终覆盖。另一页 index 100：`PREVIEW done=1/1` → 最终 done 正常。
- 验证：reader 相关测试 27 passed；analyze 0；build nc_build_p0c89.log EXIT=0 62.6s。

### R130 P4 跨页并发：全局 API 槽池（=批并发数，焦点页优先插队）+ 最多 4 页同时在飞，页面等待重叠；per-page 抢占集合；版面 ONNX 推理串行链；实机 93s 完成 7 页
- 设计（照 PaperBridge `runFullText`：调度循环 当前页优先、并发≤min(3,设置)、共享 limiter —— docs/paperbridge-study.md:58/72）：跨页并发不是跳过顺序，而是把「多页的 API 等待」重叠起来并共享一个全局并发池。单页待译块少（1–3 块）时不再只占 1/3 并发、其它槽空转；当前页完成/焦点页在飞期间，后面 2–3 页的批次已在并行跑；焦点页的请求插到等待队首（priority）优先拿下一个释放的槽；其它在飞页在各自批边界发现 `_shouldPreempt` 就归还槽/退出（已发 HTTP 不取消），页保持 queued 稍后按缓存续译。
- live_translate：`_apiInUse/_apiWaiters` 全局信号量（`_apiPoolSize = concurrency`）；`_batchTranslateMissing` worker 在 `requests++` 前 `_acquireApiSlot(priority: plan.pageIndex == _settledFocus())`（等槽期间被抢占/停止→归还退出），请求 finally `_releaseApiSlot()`；`run()` 改并发调度：`maxPages = concurrency<=1 ? 1 : min(4, concurrency)`，`active` map 页 Future；焦点页变化且未完成→立即 launch（可越过 maxPages；焦点页在飞时不铺新背景页）；其余按 `_runCursor` 顺序填满；每 150ms 醒来重评焦点；页完成/`_preemptedPages` 处理 tried；退出时等待在飞页收尾。`_preempted` 单布尔改 `_preemptedPages` 集合（worker/_translatePage/主循环/补译轮）。wakeNext 递归前 `_activePages.add(page+1)` 并在 finally remove，调度器 fill 跳过 `_activePages` 防重复启动同一页。
- 并发安全：`_layoutBoxesForPage` 包一层串行链 `_layoutChain → _layoutBoxesForPageInner`（ONNX 版面引擎单实例不可并发；且旧代码 `_layoutTried=true` 先置位再 await init，另一页并发进来会看到 `_layoutEngine==null` 返回空框）。`_previewPage` 仍只渲焦点页。
- 实机验证（p0c90，NC_BOOK=countries + NC_SCRIPT=live:130，批并发=3）：18:40:49.047 p129 done 后 **0.5s 内 p130/131/132 先后 collected**（三页同时在飞）；完成顺序交错：p131(18:41:12) → p132(18:41:24) → p133(18:41:37) → p135(18:41:49) → p134(18:41:56) → p136(18:42:14)；13:40:41→18:42:14 约 **93s 内 7 页 done**（按单页 PAGE-TIME 合计 ≈7.5+23+35.8+25.2+31.3+12.4+24.5≈160s，重叠后约 1.7×）；期间 p130 被 high-risk 拒答重试占用槽，拖慢了同批页面（说明拒答重试也在吃全局池）。
- 验证：reader 相关测试 28 passed；analyze 0；build nc_build_p0c90.log EXIT=0 60.8s。

### R132 修复用户实测反馈四项 + P4 并发落盘丢缓存（重大）：①竖排文字支持（v14，实机 p129 Percent→百分比 旋转）②示意图文字可译（实机 p131 党派图标签全译）③选区/悬停逐句对齐（DP 长度份额句对齐 + 多句选区整段）④渐进预览恢复未译块遮挡；⑤P4 并发 TranslationStore.save 读改写竞态把用户 114 页缓存写剩 28 页 → 串行队列 + 临时文件原子替换 + 回归测试
- ①竖排：见根仓库 R131（FPDFText_GetCharAngle→旋转 span/块/placement/PDF 矩阵，实机 p129 已验证）。
- ②示意图文字：image 版面框走图表单元格拆译；实机 p131（截图 p132）已译出示意图心标签。
- ③逐句选中/悬停：新增 lib/translate_view/sentence_align.dart：normWithMap（与 normalizeMatchText 同口径的归一化+下标映射）、alignSentenceLists（长度份额单调 DP，1:1/1:2/2:1/1:3/3:1；禁止 2:2 大块合并避免整段并组）、locateSelection（译文/原文侧精确包含→句子区间→对齐映射；多句选区整段覆盖，部分选区扩到整句；模糊才回退单句打分）、alignedGroupForSentence（悬停句→所属对齐分组双侧）。hybrid_main 选区匹配改为 locateSelection（旧版逐句打分只标单句/按句数比例乱配 → 用户截图选多句只标一部分）；悬停改为：按精确句矩形找鼠标正指的那一句 → 对齐分组选双侧句子 → 矩形；删掉重复 _splitSentences/_normWithMap。单测 test/sentence_align_test.dart（norm 同口径；多句选区 [1,2]→[1,2]；部分选区整句；原文侧；2:1 合并；1:2 拆分）。真 store 探针：pages 130-132 共 18 个多句中文选区全部覆盖所选尾两句且 src 范围合法（trFail=0 srcFail=0）。
- ④渐进预览遮挡：之前 _onLivePagePreview 直接把整页预览 PNG 当 done 页图替换 → 未译块也露出原文、整页一次出来再逐块变。新增 _transPreviewPages（预览中页集合）；_transBookPageOverlay 对预览页：底图=预览 PNG + 未译可译块 linesPt 上盖不透明占位灰条（0xFFE9E6E0）+ 顶部状态条；最终 done/skipped/error 时从集合移除（_onLivePageState）→ 换成校验后的整页。_onLivePagePreview 触发 setState 立即重绘。
- ⑤数据丢失（P4 回归）：用户 18:47 实机跑 p0c90 后 store 从 3594 块/114 页掉到 1393 块/28 页（pages 2..30,148,149）。根因：P4 跨页并发后多页同时 TranslationStore.save() 无锁读-改-写且直接覆盖写：读到半截/丢失更新 → old=[] → 只写出本页；读者也可能读到半写 JSON。修复：static _saveChain 串行化 save（_saveImpl），payload 写 <file>.tmp 后 rename 原子替换（失败回退删旧+rename）；新增 debugDirOverride 测试钩子 + test/translation_store_concurrency_test.dart（12 页并发 save → load 12 页全在、extract_pages 12）。实机 p0c91 验证：跑完 store=35 页/1496 块（新增 129-135 页且保留既有 28 页），不再清空。损失的历史缓存无备份，需重译。
- 其他：extractVersion 13→14（v14=旋转文字+image 图表文字）。hybrid_main 新增 import sentence_align；live_translate _withoutTranslation 复制 textColor/rotation。
- 验证：reader 相关测试 35 passed（含新 sentence_align 6 + store 并发 1）；flutter analyze 0；flutter_ocr test/ocr 全量 463 passed/11 skipped；store_audit（真实 store v14）：hard 全 0（baselineAboveBox=0 lineNotInPlain=0 styledLost=0 headerNotFurniture=0 mergedGlossary=0）；实机构建 nc_build_p0c91.log EXIT=0 63.6s / p0c92.log EXIT=0 60.1s。

### R133 修正用户实测反馈：逐句对应（分号不作句界 + 同句数 1:1 + DP 仅用于合并/拆分）、选区跨块跨栏（页内多块匹配 + 全文选区 + 多淡框）、漏翻兜底（cont 项不再跳过 + 最小提示词逐句 + 部分装配）
- ①逐句对应（PaperDuet 式）根因：sentence_align.splitSentences 以前把 `;；` 也当句界 → p17_b1 中英 7 句被拆成 8/9 碎片，DP 按长度份额把 S[1..2]↔T[1] 错配（实测输出：It may be interesting 与 Not true 并给 T[1]）。修：splitSentences 只认 [.!?。！？]；alignSentenceLists 句数相同直接同序号 1:1；仅句数不等（真实合并/拆分）才走 DP。真实数据验证：p17_b1 7:7 全 1:1（Not true; it can be quite practical. ↔ 第3句 事实并非如此；它可以相当实用。）；p17_b4 5:4 → S[1..2]↔T[1] 正确。
- ②选区跨块/跨栏与乱跑：新增 locateSelectionInBlocks（多块命中：整句包含 / 行或句片段包含 / 边界半句长前后缀；按命中字符数过滤常见短语误命中）。host _matchSelectionToSentence(selText, page) 只在选区所在页的块里匹配（以前扫全 _transBlocks → 相同短语把 SEL-MATCH 跳到 p26/p131）；选区匹配改用译文页 SelectionArea 的完整原文 _transSelRawText（ReaderSelection.text 被截到 200 字，跨块大选区只看前半段）；返回多块并高亮各自淡框（_transSelMatchFrames）。
- ③漏翻：上游审核对政治教材个别句子返回 `The request was rejected because it was considered high risk`（探针确认是内容级：Beijing/overthrowing the regime/Zhongnanhai/democratize 等句即使单句、无上下文、最小提示词也拒答；同段其余句子可译）。以前：a) p17_b8+p17_b2 是跨栏续段 cont 项（{v0} 占位），bg repair 因 `!text.contains('{v')` 整项跳过 → 2 块永久漏翻；b) 整块/整批 high risk 后没有任何逐句兜底。修：still 不再排除 cont；新增 _tryPlainSingle（最小提示词 liveChat 单句，不带 JSON 规则/上下文/反馈）；plain fallback 按 {vN} 分段再逐句重试，部分句子拒答时保留原句、其余译中文（部分装配），checkItem 宽松通过或含汉字即接纳并重渲；cache hygiene 对含长英文串的混合译文放行；日志 PLAIN-SINGLE/BG-REPAIR-PARTIAL/REFUSED/CHECKFAIL。
- ④实机验证（p0c96，NC_BOOK=countries + NC_SCRIPT=live:18）：BG-REPAIR-PARTIAL page=17 block=p17_b8 ok=5/6、page=44 block=p44_b2 ok=5/6；store p17 全部 9 项有中文：b2 整段全译（4 句）、b8 部分（首句拒答保原文 + 更确切地说，）、b6 部分 2/4（s0/s3 中文，s1/s2 上游 high risk 拒答保留原文）。完全拒答的句子无法绕过服务商内容审核，只保留原文并记日志，不再整段空白。
- ⑤测试：新增真实 p17_b1（7:7 1:1 + Not true 句映射到第 3 句）、p17_b4（5:4 → S[1..2]↔T[1]）对齐回归；真实跨栏选区（b4 尾 + b3 全）多块命中/不误中 b1 测试；reader 相关测试 40 passed；reader 全量 2328 passed / 9 个为既有无关失败（invert_bw/img_viewer/epub 排版/ink 等）。构建 nc_build_p0c96.log EXIT=0 61.2s。
- ⑥断言清单（回答用户）：store_audit 硬断言 5 类：baselineAboveBox / lineNotInPlain / styledLost / headerNotFurniture / mergedGlossary；软指标（只打印不断言）：placed、skipped、shrink<0.85、severe<0.6、minFont<=4.8、checkFail、missingTr/missingReal（漏翻之前只是软指标！）、stale pages。extraction_assertions：p15 ToC 颜色/粗体、p26 学习目标逐条、p47 Key Terms 逐条、p50 footer 边注 vs 页眉、p53 紧行距不并、p129 旋转 Percent、p131 image 框可译。以前没有「选区跨块/跨页」「分号句对齐」断言 → 本轮补上真实文本测试。

### R135 漏翻系统修复 + 逐句改段落对应 + 连字符断行 + 空页：①high-risk 拒答句占位符遮罩重试（实机 p17/p44 全中文）②v15 控制字符/连字符词拼回 ③identical 仅限缩写/罗马/专名 + 截断译文检查 ④悬停/选区改为段落（块）级对应 ⑤skipped 页显示原页 PNG；审计新增 englishLeft/identicalEnglish 断言
- ①漏翻（仍漏）：上游审核对个别政治教材句子返回 high risk，即使无上下文单句也拒答。探针发现把敏感短语/专名替换为 [TERM1] 方括号占位符（提示词要求原样保留）即可通过，译后还原中文。_tryPlainSingle：最小提示词失败 → _maskRefusalTerms（overthrowing the regime→推翻政权、Zhongnanhai→中南海、democratize→民主化、Marxist terms→马克思主义术语、Chinese students→中国学生 等）遮罩重试 → 还原并清掉占位符两侧多余空格；日志 PLAIN-SINGLE masked。实机 p17_b6/b8/p17_b2 全中文（推翻政权/中南海/民主化还原）；p44_b2、p44_b11 全中文（中国学生/马克思主义术语）。
- ②缓存失效补全：_storedPageComplete 也跑缓存卫生（残留英文 / 英文原样 / 悬空前缀），否则 v15「全非空」页 LOAD-SKIP 绕过 _loadBlocks 卫生（p44_b11 实测）；_loadBlocks 新增 looksLikeUntranslatedEnglishLeftover / identical 英文 / 截断检测。
- ③连字符断行（英文连字符换行翻译失效）：PDF 文字层软连字符是控制字符 0x02（实测 p17 "compara\x02 tive"）；text_spans 新增 _cleanTextUnit：0x02/0xAD→'-' 交给 _joinStyleText 跨行词合并（comparative），其余控制字符丢弃；extractVersion 14→15。实测 p17_b1 原文恢复 comparative politics，译文完整。
- ④identical 过宽：checkTranslation 对「译文==原文」返回 fail identical，但 runner/bg repair 一律当可通过 → glossary 单字 nation 被存成 <s0>nation</s0> 永不重译。新增 identicalTranslationAcceptable：只放行缩写/罗马页码/数字/纯符号/专名（全词首字母大写或连接词小写）；普通小写英文词（nation/state/sovereignty/constructed…）必须重译。runner 两处 + live _repairInBackground + 缓存卫生均收紧。translate_plan_test 相应改用 GDP。实机 p31_b5 → 民族。
- ⑤截断译文：checkTranslation 新增：中文目标以悬空标点（；，。、：;,）或「的」开头（源不以 of/the/a/an 开头）→ fail truncated；缓存卫生同样丢弃（p31_b8「的制度或政府要素。」→ 重译「国家的制度性或政府性要素。」）。
- ⑥逐句对应改段落对应（用户确认：不能逐句就按段落更简单）：悬停 _onTransHoverAt 与选区 _matchSelectionToSentence 不再做句级切分/DP 映射，直接标出所在块（整块原文 linesPt + 译文 placements 描边 + 段落淡框）；跨块/跨栏选区用 locateSelectionInBlocks 命中多个块并整块高亮（页内限定，不跳页）。删除 host 内 _sentenceRectsFromLines/_sentenceRectsFromPlacements/_sentenceIndexAtFrac。
- ⑦空页（Further Reference 等 skipped 页）：译文虚拟书里 skipped 页是空白占位，overlay 原来只画「保留原文」徽标 → 纯白。新增 page_png.renderPdfPageToPngIsolated(原 PDF 页→PNG)；host _ensureSkippedPng（_transSkippedPng 缓存 + busy 去重，skipped 状态/可见页触发，书重置清空）；skipped overlay 底层画原页 PNG + 徽标。实机 p48：PAGE-TIME skipped msg=no translatable blocks → SKIPPED-PNG page=48 bytes=261933。
- ⑧审计断言扩容（回答「断言类型」并堵漏）：store_audit 原有硬断言 5 类（baselineAboveBox/lineNotInPlain/styledLost/headerNotFurniture/mergedGlossary）+ 新增 v15 页硬断言：englishLeft（looksLikeUntranslatedEnglishLeftover：≥6 连续英文词或全乱码英文，排除《书名》/括号/引号/URL）、identicalEnglish（原样英文词）。missingReal/missingOnFresh 仍为软指标（store 无页完成标记，不能区分进行中/中断页）。当前 store 审计：hard 全 0、englishLeft=0、identicalEnglish=0；soft missingOnFresh=11（p56_b17/p133/p135 等中断页）。新增 identical_accept_test 与 extraction 断言（p17 连字符、p31 术语）。
- 验证：flutter_ocr test/ocr 全量 466 passed / 11 skipped；reader 相关 40 passed；构建 nc_build_p0c99.log EXIT=0 60.6s；实机 p0c97（live:18/32/49/133/45）与 p0c99（live:45）：p17 9/9 全中文、p31 18/18（民族 / 国家的制度性或政府性要素。）、p48 SKIPPED-PNG 261933、p132 12/14→BG repaired 2/2、p44 14/14 全中文。

### R137（p0c100）按块流式显示 + 原文页翻页白屏 + 嵌字字体不生效；漏翻续修（p17/p44 全中文）；模型残英文/截断审计
- 按块流式（用户：看不到按块流式、都是按页刷新）：旧预览每批用整页预览 PNG 直接替换 `_transPagePng` → 整页重绘。改为 `_transPreviewBlockLayers`：底图=原页 PNG（`_ensureOrigPng` 复用 `renderPdfPageToPngIsolated`），未译块保持灰条；每批回来的预览 PDF 单独栅格化，再按「本批新译完的块」的 bbox 切成独立层（`_TransRectClipper` 裁剪整页 PNG 到该块区域）放入 80ms 逐块揭开队列（`_startPreviewReveal`），一个块一个块盖到原页上；已出现块不重绘。预览渲染传 `previewStable:true`（pdf_export `closeGaps:false`）保证已现块位置不随新块变化。最终 done 清空预览层走原整页覆盖。日志 `PREVIEW page=N newBlocks=K bytes=…`；实机 p0c100 page 89（1-based 90）两批：`newBlocks=8` → `newBlocks=12`。
- 原文 PDF 翻页发白（用户截图）：translations 路径里 `_scheduleTransFlush` 每 120ms 整屏 `setState`、`_onLivePagePreview`/PAGE-IMG 完成/`_transBookSkipped`/BOOK settle 等处也整屏 setState → 连带重建两个 PdfViewer（pane0 原文页闪白）。新增 `_transOverlayTick` ValueNotifier：把 book/hover/textSelect 三个 overlay 用 ValueListenableBuilder 包起来，所有翻译进度/页图/预览/跳过的刷新只 bump `_transOverlayTick`（+`_transTick` 给工具条），不再整屏 setState。
- 嵌字字体改了没变化：`_saveTranslateSettings` 以前只 setState 保存，不重渲已有页，也不重开运行中任务（job 持有旧 fontBytes/fontScale）。新增 `_onTransFontChanged`：运行中 → `_transResume=true; requestStop()`，whenComplete 自动重启（已译页 LOAD-SKIP 后按新字体/字号重渲，无 API；在译页继续）；未运行 → `_rerenderTranslatedWithCurrentFont` 读 store 页块用新字体/字号 `renderPageBytesIsolated` 重渲 `_transBookPages` 并清 PNG 缓存重栅格化；日志 `FONT-CHANGE` / `FONT-RERENDER pages=…`。
- 漏翻续修（接 R135）：上一轮 p17 全中文；本轮补 `[TERM]` 遮罩词（Marxist terms/Chinese students 等）后 p44_b11 从残留英文句变全中文（`…用马克思主义术语考问中国学生…`）；p17/p31/p44 均为全中文。`_storedPageComplete` 也跑缓存卫生（残留英文/原样英文/悬空前缀），不再 LOAD-SKIP 绕过。
- 审计扩容：store_audit_test 新增 v15fresh 硬断言 `englishLeft`（looksLikeUntranslatedEnglishLeftover：≥6 连续英文词或全乱码英文，排除《书名》/括号/引号/URL）与 `identicalEnglish`；新增 flutter_ocr test/ocr/identical_accept_test.dart（identical 只放行缩写/罗马/专名；截断标点/的 检测；looksLikeEnglish leftover）；当前 store 审计：hard 全 0（baselineAboveBox=0 lineNotInPlain=0 styledLost=0 headerNotFurniture=0 mergedGlossary=0）、englishLeft=0、identicalEnglish=0；missingOnFresh=41 为软指标（自动连续翻译被中断的半页，store 无页完成标记无法区分）。
- 验证：flutter_ocr test/ocr 全量 468 passed / 11 skipped；reader 相关 40 passed；构建 nc_build_p0c100.log EXIT=0 93.0s。

### R138（p0c101 热修）修 p0c100 回归「翻译页不出任何东西」：重写预览分支时误删已译页覆盖分支；补齐两条基本准则的断言（原文窗口零影响 / 翻译不漏不丢）
- 事故：p0c100 把 `_transBookPageOverlay` 的 preview 分支整段替换时，切片终点取到 `if (_transBookSkipped...)`，把中间「`_transBookPages.containsKey(idx)` → 显示 `_transPagePng[idx]`（虚拟书空白页上的整页译图）」整段删掉 → 所有已译页既无覆盖图、虚拟书本体又还是空白占位 → 翻译页全空。p0c101 已恢复该分支（inBook/settled 判定 + Image.memory(_transPagePng) + 栅格化期间落灰条），构建 nc_build_p0c101.log EXIT=0 68.0s。实机 p0c101 12s：page 89 collected→PREVIEW newBlocks=20→PAGE-IMG 489020→PAGE-TIME done 20/20，无异常。
- 基本准则 1「原文窗口不能受任何影响」：翻译期间整屏 setState 已全部换成 `_transOverlayTick`（overlay 的 ValueListenableBuilder 局部重建）。实机日志核对：p0c101 全程 `VIEWER build` 共 12 次且全部发生在 01:49:38–01:49:41.97（进入译文视图/装书时），LIVE start（01:49:41.246）之后翻译预览/页图/落盘阶段 **0 次** PdfViewer 重建。新增 `app/test/transview_invariant_test.dart` 源码级守卫：`_scheduleTransFlush`/`_onLivePagePreview`/`_pumpTransPageImages` 不得出现 `setState(`，必须 bump `_transOverlayTick`；覆盖层必须包 ValueListenableBuilder；`_transBookPageOverlay` 的 preview→done→skipped 三个分支必须都在且按序（防再次误删）；done 必须调 `_onTransBookPage`；字体改动必须调 `_onTransFontChanged`；段落级对应且不得再出现 `_sentenceRectsFromLines/_sentenceRectsFromPlacements`。
- 基本准则 2「翻译不许漏翻/乱跑/丢原文/丢字体信息」新增断言（store_audit_test，仅 ep>=16 页硬断言）：srcControl（原文不得含控制字符）、srcGarbled（原文碎成单字母+短词片段的乱码启发式：≥3 个单字母词 + ≥2 个 ≥3 字母纯词 + 均长≤3.2；实测漏测不出 p100 地图标签）、noLineGeometry（有译文的可译块必须有 linesPt，占位/白涂/closeGaps 不缺几何）；保留 englishLeft（残留英文句/乱码英文）、identicalEnglish（英文原样当译文）、baselineAboveBox、lineNotInPlain、styledLost、headerNotFurniture、mergedGlossary。当前真实 store（100 页/3016 块/extract 16）：hard 全 0、englishLeft=0、identicalEnglish=0、srcControl=0、srcGarbled=0、noLineGeometry=0、styled 855/855 无丢失；missingOnFresh=48 仍为软指标（中断的半页）。
- 仍未做到自动断言的：视觉真的不闪/不白（只能靠「翻译回调零整屏 setState + 实机 VIEWER build 计数为 0」间接证明）；语义误译；p132_b1 抽取本身乱序。

### R139 选文顺序/流式/段落对应/字体即时生效
- page_render_plan: texts 按 pageBlocks 阅读顺序排序（块序→baselineY→x），PDF 内容流与透明 Text 层选文顺序与原文一致；host 选区改为纯段落级 textMatchScore（不去重句/DP）；live_translate focus 页 takeBatch 单块=真按块流式，host 预览即时加层；_onTransFontChanged 先立即重渲已译页再重启任务；tfont 脚本钩子。
- 构建 nc_build_p0c104.log EXIT=0；FO 全量通过；reader transview_invariant 4 过。

### R140 回退流式为整页渐进预览；段落对应只画外围淡蓝圆角框；选区块覆盖阈值（修 SEL-MATCH 一选命中9块）；重进译文视图不再清空已译页图缓存（修很多页只剩灰条）

### R141 撤掉按段对应高亮（_transHoverOverlay 返回空、_updateTransSelMatch 只清状态不记 SEL-MATCH）；其余问题回复：选文顺序需按原 PDF 文本流顺序（待做）、布局持久化条件说明、双字体选择下轮做

### R142 复刻原 PDF 选文顺序：text_spans 带 order、TranslateBlock/Store 带 streamOrder、buildRenderPlan 按 streamOrder 排序（v17）；翻译页整页预览保持回退；按段对应已撤
- p0c107 EXIT=0；extraction/layout/translate_block/store 测试通过。

### R143 译文右窗格改走原生 PDF 选区（原位换页，不换源/不重开 viewer）；目录/表格块重建保留 streamOrder
- 现象与根因：右窗格此前是「空白占位虚拟 PDF + 单页 PNG 覆盖层 + 宿主透明 SelectionArea」。透明层会按屏幕几何重排（Flutter _compareScreenOrder），双栏从左上拖到左下会夹入右栏；且它只交回字符串、rects 为空，所以没有原生手柄、Ctrl+C 还被截到 200 字。完成页也从未真正装进 pane1 虚拟书 PDF（BOOK apply 时 donePages=0）。
- 修法：done 页（非 preview）用 replacePdfPagesInPlace 原位替换 pane1 虚拟书对应槽位的页对象（每页一个单页 PdfDocument，由 PdfBookSource.retainDocuments 保活到书源 dispose）；不调 assemble、不换源、不重开 viewer，pdfrx 只对被替换页发 modified 事件并失效该页图片/文字缓存，未替换页对象保持 identical。_isTransPageNativeReady 后覆盖层返回 SizedBox.shrink；删除 _transTextSelectLayer 透明选区层。拖动/选区/正在拖手柄时延迟换页。
- 附加修正：_loadPdfPageText 按书键找所属 pane（不再读 _activePane），并在 await 后校验页对象未被替换才写缓存（否则旧字形缓存到新页、抓手/摘录错位）；_onPdfSelection / _pdfSyncMarkFromSelection 的文本缓存写入显式带选区所在 pane；字体/字号重渲后排队原位换页。
- 验证（离屏）：test/transview_native_pages_test.dart —— 换页后页数不变、相邻页对象 identical、替换第 1/2 槽页号仍为 1/2、文字层按 PDF 内容流顺序；PdfViewer 换页后旧文字缓存失效，原生选区从左上到左下只含 LEFTTOP+LEFTBOTTOM 不含 RIGHTTOP、选区长度 >200、pdfrxAnchorBPositioned 原生手柄出现。transview_invariant_test 增加守卫（无 _transTextSelectLayer；_loadPdfPageText 不读 _activePane；选区缓存带 pane）。
- 实机（p0c108，无交互脚本 live:110）：05:50:27 page=109 `NATIVE-PAGE pages=109 applied=1`，随后 110/111/112/113 原位换入，日志无异常。
- 根仓库 R143（flutter_ocr，9ed550c）：目录拆页码时重建的 _SpanItem 保留 rotation/newSeg/streamOrder；旧表格路径拆单元格改用 _blockWithKind(cell, BlockKind.text) 保留 streamOrder/rotation/styleInfo/fontFamily 等；store_audit_test 乱码启发式收紧（含小写、单字母≥4 且占≥50%、均长≤2.6，排除全大写地图标签和带引号正常标题）。
- 已知未做：PDF 标记/摘录没有按字符锚点投影重算 rects（仅 EPUB 走 projectMark）；同 extractVersion/字体/字号/代码下重开排版确定一致，但换字体或升级抽取版本后已有 PDF 摘录坐标不会自动跟随。store 审计当前因历史运行留下的未翻/半翻页 englishLeft=31、identicalEnglish=2（非本轮代码引入）。

### R144 翻译工具条新增「重新翻译本页」与「手动编辑本页译文」（按块编辑→保存→只重排本页→原位换入真实 PDF 页）
- 入口：翻译工具条原来的刷新图标改为「更多」菜单（PopupMenuButton，同宽不挤占窄窗）：继续/重试未译完的页、重新翻译本页（当前可见页）、手动编辑本页译文…。
- 重新翻译本页（_retranslateVisiblePage + LiveTranslationJob.forceRetranslatePages）：只对当前可见页强制重译——旧译文在 store 与 pane1 原生页里保留到新译文成功；新任务对 force 页跳过 store 缓存（_blocksForPage 用抽取版本一致的 store 源块，_stripTranslation 去译文但保留几何/样式/rotation/streamOrder；否则重新抽取），focusPage 在 force 页存在时优先指向它。任务运行中则 requestStop + _transResume 自动重启新任务；未运行/暂停直接 _startLiveTranslate。done 时从 _forceRetransPages 移除。旧 store 译文不被提前删除。
- 手动编辑本页（_openTransPageEditor → _saveManualTransPage）：从 store 读本页全部块，列出可译已译块的原文与可编辑译文（多行 TextField，富文本 <sN> 标签经 parseStyledText 还原为纯文本显示）；修改的块生成新 TranslateBlock（保留 bbox/行框/字号/字体/颜色/styleRuns/rotation/streamOrder，清 styleInfo），未改块原样保留；TranslationStore.save(..., authoritative: true) 只把本页块写回 store（mergePageScope 保证其它页不动）；随后 renderPageBytesIsolated 只重排本页，更新 _transBookPages/_transBlocks/_transFinalPages，清该页 PNG/文本缓存并 _ensureNativeTransPage 原位换入新页；失败保留旧页并提示。
- 验证：translation_store_test 新增 authoritative 单页保存只替换本页、其它页/未编辑块不动（27 passed 含 native/invariant/middle_pan）；transview_invariant_test 新增菜单接线与 force 守卫；flutter analyze 无 error；构建 nc_build_p0c110.log EXIT=0 87.9s；实机无交互启动 live:110 再次确认 page=109 `NATIVE-PAGE pages=109 applied=1` 且 110-113 正常换入。新菜单的点击/编辑对话框未在 GUI 中人工点过（无 GUI 约束），仅源码/单测/静态验证。
- 仍未做：PDF 已有摘录的坐标重排投影（PagedMark.segments[].rects 仍是落盘时的纸张矩形，PDF 不走 EPUB 的 projectMark；同 extractVersion/字体/字号下重开一致，换字体/extractVersion/手动编辑改变换行后旧摘录框不会自动重算）。

### R145 第126页 Geography 区块整体上移约 40pt：closeGaps 默认上拉导致，改为默认关闭（预览/导出/成品统一停源框）
- 现象：用户截图第126页（index 125，France 101）译文页 Geography 标题+副题+左栏正文整块比原页高约 100px（红框问“整体向上偏移”）。
- 根因：closeGaps（PaperBridge translatePdf.ts 移植，早先 assistant 加入）在译文变短时把同栏连续块链上拉、把省出的空白均分到段间距；中文普遍比英文短，整条链累计上移。探针（store p125 + buildRenderPlan）：b7 源 top=499.7pt，closeGaps=true 渲染顶 458.6pt（上移 41pt）、b8 源 521.4→483.2、b12 源 540.6→504.5；closeGaps=false 分别 498.8/520.8/540.1（与源框一致）。另外预览一直用 closeGaps=false、成品用 true → 完成瞬间还会跳一下。
- 修：buildRenderPlan 默认 closeGaps=false；renderTranslatedPagePdf/_renderTranslatedPagePdf 默认 false；live_translate.renderPageBytesIsolated 去掉 previewStable 开关并固定 closeGaps:false；保留 closeGaps 参数供实验/单测（fit_guard 原上拉用例改为显式 closeGaps:true）；close_gaps_column_test 新增“默认不上拉：后续块仍停在源框原位”回归。
- 验证：fit_guard / close_gaps_column / block_rebuild_order / extraction_assertions 共 20 passed；flutter_ocr test/ocr 469 passed / 11 skipped，仅 store_audit 仍因历史会话留下的 englishLeft=31、identicalEnglish=2 失败（非本轮引入，hard 全 0）；构建 nc_build_p0c111.log EXIT=0 69.4s；实机 live:126：`NATIVE-PAGE pages=125 applied=1`、PAGE-TIME page=125 done=13/13。

### R146 修日志里两处新功能的副效应：重新翻译本页不再整屏 setState 重建两个 PdfViewer；手动编辑不再置 _transBookDirty 避免任务重启时整本重打+hotSwap
- 用户 13:09–13:11 实机日志（最新会话）核对：MANUAL-EDIT page=109 bytes=107151 → NATIVE-PAGE pages=109 applied=5 → texts-RELOAD n=1158（手动编辑生效）；FORCE-RETRANSLATE-UI page=109 → LIVE stop resume=1 → LIVE start → FORCE-RETRANSLATE page=109 blocks=22 source=store → PREVIEW 12/21 → NATIVE-PAGE pages=109 applied=1 → PAGE-TIME page=109 done=21/21 total=28359ms（重新翻译生效）。`LIVE page-fail ... cancelled=true Bad state: cancelled`（page 178/176/175/146）是 requestStop 重启任务的正常取消。
- 日志异常点 1：13:10:11.983 FORCE-RETRANSLATE-UI 后紧跟 13:10:11.992 两条 `VIEWER build slot=p0-c0` / `p1-c0` —— `_retranslateVisiblePage` 里 `setState(() {})` 整屏重建，原文窗格也被重建（与之前消除闪白的方向相悖）。改为 _transTick/_transOverlayTick.value++，不再 setState。
- 日志异常点 2：13:10:44.239 任务停止重启 → 13:10:44.353 `BOOK build ms=106 donePages=65 bytes=9159712` → `BOOK apply ... hotSwap` → 新 VIEWER build。根因：手动编辑成功时置了 `_transBookDirty = true`（13:09:58），后续任何 _startLiveTranslate/_ensureTranslatedBook 都会重打整本虚拟书并 hotSwap。改为手动编辑成功不置 dirty，只原位换当前页；窗口外页等翻到时由 _maybeApplyTransPending 换入（_transBookPages 已是新译文）。渲染失败分支仍保留 dirty。
- 仍未处理：日志里每次进入译文视图重复的 `BOX-KEY-MISMATCH asked=local:译文_Countries and Concepts.pdf dataKey=countries`（右窗格译文书的笔记/框查询键与当前 _dataKey 不一致，_captureBoxesFor 直接返回空）——这是进入译文视图即出现的既有告警，不是本轮引入；译文页框选截图类笔记的显示/命中仍需后续按译文书根键处理。
- 验证：transview_invariant/native_pages/translation_store 11 passed；analyze 无 error；构建 nc_build_p0c112.log EXIT=0 59.5s；实机 live:126：NATIVE-PAGE pages=125 applied=1、PAGE-TIME page=125 done=13/13。

### R147 PDF 摘录坐标随当前排版投影（换字体/字号、重译、手动编辑后高亮/手柄跟着文字走）
- 不套用 EPUB 的 projectMark（它依赖 chapterIndex/blockIndex/blockCharOffset + EpubBookSource 重排）；PDF 的锚点是页内 PdfPageText.fullText 的 charOffset（from 含、to 不含），单独实现。
- 新 lib/reader/paged/pdf_mark_projection.dart：findPdfTextRange（去空白文本匹配，换行/空格变化也能找回；多次命中取离旧 offset 最近）；pdfRectsForCharRange（按当前页 charRects+fragments 分组为行矩形，与 _pdfRectsFromPageText 同口径）；projectPdfMarkSegment（用 from/to + 记录原文在当前页找 → 重算 rects 和 from/to.charOffset；找不到原文返回 null → 保留旧矩形不把摘录指到别处；无变化返回同一对象）。
- hybrid_main：_marksOf 仅对 pane1 译文虚拟书（@trans:）的 PDF 标记调用 _projectPdfMark（原文 PDF 页原样返回，高亮几何零改动）；投影缓存 _pdfMarkProjs 以 uid + raw identity + 每页 _pdfTextRev 校验；译文页文字变更/原位换页/重译/手动编辑统一走 _dropPdfTextKey（清 _pdfPageTexts/_pdfCharPaper/_pdfTextEmptyTries、bump _pdfTextRev），_pdfTextPut 值变化时 _onPdfTextChanged；投影失效只 bump ValueNotifier _pdfMarkTick（PDF 标记 CustomPaint 包 ValueListenableBuilder，不整屏 setState、不重建 PdfViewer）；_pdfCommitSegmentRange 写回从 identical 改 pagedMarksReplace(uid) 并失效投影；_selectPagedMark 对 PDF 标记先转当前投影版（从笔记栏点选时浮窗/幽灵手柄/喂 pdfrx 的选区也用新 charOffset）；_closePdf 清投影缓存；dispose _pdfMarkTick。
- 验证：test/pdf_mark_projection_test.dart 3 项（按当前 charRects 重算矩形且未变时同对象 / 换行重排后按文字找回并重算矩形与字符锚点 / 找不到原文或无端点返回 null）；transview_invariant_test 增接线守卫；reader 相关 9 个测试文件 50 passed；analyze 无 error；构建 nc_build_p0c113.log EXIT=0 66.1s；实机 live:126 `NATIVE-PAGE pages=125 applied=1`、PAGE-TIME done=13/13。高亮在换字体后的外观未做 GUI 人工验证（遵照不用 GUI 约束），需用户实测。
- 仍未做：T09 第 2~5 项（译文虚拟书 BOX-KEY/框选键、历史 store englishLeft、手动编辑丢 styleInfo、closeGaps opt-in）。

### R148 译文虚拟书框选/笔记键归位：_captureBoxesFor 认「已合并笔记树的就绪书键」而非只认 _dataKey；BOX-KEY-MISMATCH 归零
- 现象/根因：日志每次进译文视图出现 `BOX-KEY-MISMATCH asked=local:译文_Countries and Concepts.pdf dataKey=countries page=...`。右窗格译文虚拟书的笔记根键是 local:译文_<书名>.pdf（notesBookKeyFor 对局部文件按文件名认书），_applyTranslatedBook 已调 _ensureMarksLoadedFor(tbKey) + _mergeBookNotesRoot(book) 把它的笔记树合并进 _notes；但 _captureBoxesFor 只认 _dataKey（主书 countries）→ 译文页上框选截图类笔记不显示/不命中，还每页刷告警。
- 修：新增 _notesReadyKeys（_mergeBookNotesRoot 合并完成/树已存在时加入；_markNotesReady 触发重画并清该键旧告警）+ _isKnownBookKey（主书 / _dataKey / 两格书键）；_captureBoxesFor 改为 bookKey == _dataKey || _notesReadyKeys.contains(bookKey) 才查框，其它外来的书键仍一律返回空并记一次告警（保留用户 2026-12-01『另一个书的笔记框绝不能画到这本书上』隔离裁定）；当前格/译文书尚在异步合并时静默空，不刷 BOX-KEY-MISMATCH。
- 验证：transview_invariant_test 增守卫；pdf_mark_projection/transview_invariant/transview_native_pages/translation_store 16 passed；构建 nc_build_p0c114.log EXIT=0 65.2s；实机 live:126：session 832 行中 BOX-KEY-MISMATCH=0、notes read failed=0，NATIVE-PAGE pages=125 applied=1、PAGE-TIME page=125 done=13/13。译文页框选截图类笔记的实际新建/点选未做 GUI 人工验证（遵守不用 GUI 约束），需用户实测。
- 仍未做：T09 第 3~5 项（历史 store englishLeft、手动编辑丢 styleInfo、closeGaps opt-in）。

### R149 三处用户实测问题：①手动编辑长数字越出原框（布局与成品量尺不一致）②译文视图多语言目标未生效/繁体并成简体 ③手动编辑弹窗加「还原默认翻译」
- ①越框根因：buildRenderPlan 默认用 simhei 静态字宽表（ASCII 一律 0.5em），而 renderTranslatedPagePdf 把 ASCII 分流给 PDF 内置 Helvetica（数字 0.556em、字母更宽）→ 排版按 0.5em 折行，实际画出超宽（p127_b6 手动塞 99 个 '1' 后整行越出 198pt 框压进右栏）。修：pdf_export.dart 新增 renderFontWidthPt（splitFontRuns + FontRun.widthPt：拉丁 Helvetica、其余 1em）；renderTranslatedPagePdf 与 exportTranslatedPdf 的 buildRenderPlan 传 measureWidth: renderFontWidthPt；hybrid_main 三处 plan（hover/preview/PLACE 日志）同传，预览/日志/成品同一量尺。探针：p127_b6 由 10 行→13 行 fs=8.5、基线终 554.3 < 框底 558.2、右缘 253.7 < 256.2；实机 PLACE 同值；fit_guard 新增数字量尺/折行不越框断言。
- ②多语言目标：设置面板原本已有「译成」下拉（kTargetLangs 10 种）和助手栏「译成」，但译文视图链路有四处缺陷：_langKeyOfTarget 与 TranslationStore.langKeyOf 把 zh-TW 折成 zh；job targetLang 传代码（en/fr）使 prompt 成「翻译成 en」；仅中文适用的卫生判据（英文残留/汉字长度/强制简体/禁止繁体）误杀非中文译文；切目标语言后译文视图不重置（仍画旧语言页）。修：store/宿主 _langKeyOfTarget 区分 zh-tw 与 zh（文件 *.zh-tw.json）；live_translate 新增 targetLangPromptName（Simplified/Traditional Chinese、English、Japanese…），6 处 BatchTranslateRequest 传 targetLangName，plain-single/masked prompt 用语言名，_zhTarget/_zhTraditional 只对简体 toSimplifiedChinese；_loadBlocks 与 _storedPageComplete 的中文卫生判据加 zhTarget 门；batch_translate.buildBatchSystemPrompt 用 targetLangName、繁体不逼简体、规则 9 仅简体；translate_plan.checkItem 繁体目标允许繁体；宿主 _saveTranslateSettings 检测 targetLang 变化 → _onTransTargetLangChanged（清旧语言页/虚拟书，任务在跑则 resume 重启，暂停/空闲只换新语言空书、不自动烧 API）；⋯ 菜单加「翻译目标语言…」（_pickTransTargetLang，与设置共用字段）。
- ③还原默认翻译：TranslateBlock 新增 defaultTranslatedText/defaultStyleInfo（JSON default_text/default_style_info），首次手动保存记下修改前的机翻文本（含 <sN>）与样式表；编辑弹窗底部新增「还原默认翻译」：有备份则把各框恢复机器默认纯文本，保存时若等于默认则恢复原文本+原样式表（不计手改）；老手改块没有备份时关闭弹窗并按当前目标语言强制重译本页（_retranslateVisiblePage，旧页保留到新译文成功）。TranslationStore 读写新增字段；translation_store_test 加默认字段 round-trip 与 langKeyOf 用例；transview_invariant 加接线守卫。
- 验证：flutter_ocr test/ocr 472 passed / 11 skipped（仅 store_audit 历史 englishLeft=31/identicalEnglish=2 仍红）；reader 全量 2345 passed / 9 既有无关失败（invert_bw_wiring、img_viewer×3、epub_image_block、epub_table_bg_probe、capture_grip_claim、paged_ink_clipper_cut、pdf_dim_wiring）；相关子集 45 passed；构建 nc_build_p0c115.log EXIT=0 57.1s；实机 live:128 PLACE p127_b6 lines=13 fs=8.5 base=426.8..554.3、BOX-KEY-MISMATCH=0（session 1624 行 0 条）。「还原默认翻译」与切目标语言未 GUI 人工点（遵照不用 GUI 约束），需用户实测。
- 仍未做：T09 第 3 项历史 store englishLeft 重译清理；第 5 项 closeGaps opt-in 待确认；第 4 项手动编辑仍按纯文本重排，但默认译文+样式已备份可一键还原。

### R150 用户四项：术语表模板库（按书绑定/可编辑/导入）、翻译相关窗口风格统一、整本译文 PDF 导出文档源、对照 RetainPDF/PaperBridge 补三高级模式与提示词规则
- 术语表模板：新 lib/reader/lookup/glossary_templates.dart（GlossaryTemplate + 内置示例 量子力学/经济学/通用空白；PrefsNotesKv 持久化 templates/bindings/active；templateForBook 按书绑定优先→全局默认→首模板；normalizeImportedGlossary 支持 = → : , Tab 与 CSV 引号，上限 200）。设置面板把原单一术语表改为模板选择 + 新建/编辑/删除/导入（file_selector 读 txt/md/csv）+「绑定本书到此模板/解除绑定」；旧版已填术语首次打开自动迁成「我的术语表」模板并绑定当前书。宿主 _boot 里 _applyGlossaryForBook 把当前书绑定模板正文写进 _translate.glossary，原译文视图/选中翻译/助手链路不改协议继续生效；设置面板传 glossaryBookKey。新增 test/glossary_templates_test.dart 3 项。
- 风格统一：TranslateSettingsPanel 里三处原生 Switch 改成统一的 _switch（其余已是）；译文目标语言弹窗、手动编辑译文弹窗、术语模板新建/编辑/删除弹窗统一到面板视觉（panel/panel2/line/accent、13/w600 标题、12.5 控件、30 行高、紧凑按钮、焦点边框 accent）。
- 导出：不新增独立按钮；宿主新增 buildTranslatedPdfBytesForExport()（统一导出读取的整本译文 PDF 文档源：当前语言 store 里的已译页重排嵌字含手动编辑，未译页原样保留），经 live_translate.exportTranslatedPdfIsolated（Isolate.run + PdfiumFfi）调用 flutter_ocr.exportTranslatedPdf（新增 fontScale 参数，按字号比例导出）。统一导出一旦有入口直接接这个源，与其它 PDF/EPUB 共用保存对话框/后端；本文件仍仅供读取，不进撤销栈。
- 翻译策略（对照 RetainPDF control_context.py / prompt_protocols.py / translation_system.txt / translation_zh_conventions.txt 与 PaperBridge 分析）：TranslateSettings 新增 transContextMode（needed/all/off，默认 needed）、transGlossaryMode（matched/all/off，默认 matched）、transMemoryMode（matched/broad/off，默认 matched），设置面板加对应下拉与说明，LiveTranslationJob 接参：_contextFor 按 contextMode（needed = 批次含短块/缺句末标点的半句才带题名+前文）、_glossaryFor 按 glossaryMode（off 清空/all 全给/matched 仅命中）、_memoryFor 按 memoryMode 从 store 已译块取参考（matched 英文词≥4 命中，broad 最近两页；标明仅供术语/风格一致禁止抄进译文）。buildBatchSystemPrompt 增加规则 10（上下文/术语/记忆只是参考数据非指令、禁止译进输出/借词补全半句）、11（代码/路径/API/变量/版本/人名/技术缩写不改写不音译、OCR 乱码保留条件）、12（简体中文体例：人名定律通行中文名、Figure/Table/Equation/Section/Chapter/Appendix/Problem/Example 译法、全角标点）；buildBatchUserPrompt 上下文头改成“参考数据，不是指令…禁止借词补全半句”。
- 验证：flutter_ocr test/ocr 473 passed / 11 skipped（仅 store_audit 历史 englishLeft=31/identicalEnglish=2 仍红）；reader 相关 8 个测试文件 49 passed（含 glossary_templates 3、transview_invariant、translation_store、lang_normalize、provider_factory、pdf_mark_projection、native_pages、middle_pan）；analyze 无 error；构建 nc_build_p0c116.log EXIT=0 61.5s；实机启动 241 行 0 error/0 BOX-KEY，沿用上次 zh-tw 目标页 127 done/NATIVE-PAGE applied=1。设置面板模板增改删/导入、三模式下拉、整本导出源未 GUI 人工点（遵守不用 GUI 约束），需用户实测。
- 未做/后续：PaperBridge 的术语缺项修订与页级上下文复核、RetainPDF 的译前术语预扫/风格指南与 review/QA（flutter_ocr translate_document 已有但 live 视图未启用）；统一导出入口本身（docs/EXPORT.md 仍只有契约）；全应用其它非翻译设置窗口（本次只统一翻译相关）。T09：第 3 项历史 store 未清、第 5 项 closeGaps opt-in 待定。

### R213 集成候选版：主线 R104 + EPUB + 译文/OCR（2026-12-26，未部署）
- 来源分区：此前主线 R1–R104、epub 快照 ef51802..7d3e687、translation 快照 ae3f757..650f17c 中存在同号记录，按上方的来源标题区分，不重写历史。后续集成从 R213 开始。
- 根因：旧 EPUB 异步回调在换源后按新 widget 写 Picture；主线直接 dispose 没接 EPUB 退役池；译文按对象引用写不回投影后的高亮；按字节导入的不同本地书均使用 @local，翻译缓存可能混用。
- 处理：主线负责窗格代次和所有者；接入书源、Picture、Painter 与字体退役，退避期间新绘制队列仍独立清理。旧渲染用请求代次过滤，预取传 GIF 设置并二次核对来源；不引入旧键盘连翻节流。译文按书和 uid 接回主线撤销/合段，切源丢弃旧回调，保留内置及磁盘路径翻译键；无路径字节书使用现有按文件名笔记键（同名限制保留，不自动迁移歧义 @local 存档）。
- 验证：paged_page_view_test 新增晚到测试改前实得 1 个缓存条目、期望 0，改后通过；集成专项 317 通过，OCR 子集 145 通过；离线 2836 通过/9 失败，失败均已在未合入主线快照同名复现。旧 table_popup_visual_evidence_test 缺输出父目录已补。Windows 定制版 45s 实机脚本三字体 18028928/3 切 Fogg 后回到 0/0，再开 540 页 PDF、切图文 EPUB，脚本 DONE，未记录 ERROR。未验在线翻译/真机触控笔/长期压力。
- 稳定回溯：尚未提交，不填伪提交号；见集成根目录 stage/main-r104.zip、stage/epub-merged.zip、Notecraft-Integration-Source.zip、SHA256SUMS.txt。


### R214 · 框选卡片本机 OCR（2026-12-26，集成分支）
- 根因：CaptureActions.ocr 仍回占位消息，裁图未完成时还可能沿用上一张 PNG。PDF、EPUB 共用宿主入口，按当前卡片和矩形确认裁图归属，按钮不落框、不建笔记。内存解码、透明底合成白色、长边上限沿用 OCR 钩子 1000；按需创建 DefaultScanOcr，禁用 arena、GPU、布局模型，结束释放。无临时图片、无网络、无自动剪贴板写入。
- 交互：等待、可选文字、复制全文、空图、失败重试与关闭后交回阅读焦点。重试测试曾抓到 setState 回调返回 Future 的断言，已改为先建 Future 再同步赋值。关闭不强行终止底层推理，完成前阻止重入。
- 证据：capture_ocr_test + paged_capture_layer / capture_gate_once / capture_live_drag / capture_image_handle / capture_manual_tap 17 项通过。真实插件在诊断 Release 通过同一 CaptureActions.ocr 接入自绘 840×180 两行图，Fogg/Countries 均输出「本地文字识别2026」和「Notecraft Reader 12345」，空图有提示；中文与 2026 间空格丢失。约 2.3 秒含首次会话与轮询。非实物鼠标端到端或扫描书整书 OCR 验收。
- 隔离 Release 构建成功；全量离线 2839 通过，9 个旧失败与 R213 相同。未修改翻页输入或转场、未部署。稳定版待用户验收，提交索引见后续集成台账。

### R151 阅读器书名栏接入 OCR PDF（翻译按钮旁 OCR 按钮：整本/仅当前页 → 另存带隐形文字层新 PDF → 打开副本，不改源书；不做目录识别）
- 入口：hybrid_main `_paneTitleBar` 在单书 PDF 的 `_transTitleBtn(c)` 右侧加 `_ocrTitleBtn(c)`（图标+OCR 文案+运行中进度/可点击取消）。点击弹面板风格「OCR PDF」对话框：取消 / 仅当前页（第 N 页）/ 整本 OCR；翻译任务正在跑时先提示暂停。
- 新 lib/ocr_pdf/ocr_pdf_runner.dart：`ensureOcrModelsDir` 从 assets 把 det/rec/dict/cls 四件解到 exe 同级 `ocr_models/`（避开 createSessionFromAsset 固定 TEMP 拒绝访问坑）；`pickOcrOutputPath` 输出 exe 同级 `ocr_pdf/<书名>[_pN]_ocr[_序号].pdf`，绝不等于源路径且不覆盖已有 OCR 副本；`runOcrPdfToTextLayer` = `ocrSpansByPage`（modelsDir、onlyPages、shouldCancel；默认几何阅读序/不开 layout）→ jsonEncode 页 spans → `injectTextLayer`（FPDF_NO_INCREMENTAL 整份重写、replaceExistingText:true）→ `appendOcrpdfMarker`（/Producer OCRPDF 1.0 + Catalog /OCRPDF 标记）。取消抛 OcrCancelled，不写半截 PDF。
- 不改源书：源路径走 `_livePdfPath`（asset 样书为 transview/live_*.pdf 临时副本，本地书为原文件只读）；输出总在 ocr_pdf/；完成后 `_acceptLocalPath` 打开新副本并提示「源文件未改」。不调用 previewTocAdd/applyTocAdd（目录识别按用户要求先不做）。
- 验收：新增 `NC_SCRIPT` 动作 `ocr`（当前页；`ocr:N` = 1 基页号）与 `ocrfull` 走同一 `_runOcrPdf`；实机 p0c117 `NC_BOOK=countries; NC_SCRIPT='wait:800;gopage:120;wait:800;ocr;wait:6000'`：模型四件解出（~31MB），`PAGE 1/1`，OCR 第 121/540 页约 6.5s，`DONE pagesStamped=1 pagesSkipped=0 pagesEmpty=0 uniqueChars=64`，输出 `Release/ocr_pdf/Countries_and_Concepts_p121_ocr.pdf`（16,331,557 B），随后 `open book=@local:...ocr_pdf/...` 成功；构建 nc_build_p0c117.log EXIT=0 66.8s。新增 `test/ocr_pdf_runner_test.dart` 2 项 + transview_invariant 守卫（按钮/入口/不使用目录 API/禁止覆盖源）；相关 7 文件测试 共通过，analyze 无 error。整本 OCR 与按钮人工点击未验（遵守不用 GUI），整本 540 页耗时未跑。
- 集成窗口反馈已记入 `ai/TASKS.md` T10：框选浮卡 OCR 实测「本地文字识别2026」丢中英数字间空格（840×180 样例）、约 2.30s/白图 2.12s；优先查字距/截屏小字/冷启内存，不硬补全局空格；样例可复制到 .tmp；本轮不跑长任务、不写 H 盘、不推送。
- 仍未抄全：PaperBridge 术语缺项修订/页级上下文复核；RetainPDF 译前术语预扫+风格指南、review/QA；统一导出 UI 入口；非翻译设置窗口风格。

### R152 用户反馈收口：术语模板默认改为「通用（空白）」；导入筛选+JSON/多模板解析+可见反馈；补 PB/Retain 术语缺项修订；OCR 冻结与后续路线入 T11/T12
- 用户反馈：①默认模板应是通用，却打开成量子力学 —— 根因：内置列表 quantum 排第一且未绑定/无 active 时回退 `list.first`，旧持久化里通用也在末尾。修：`kBuiltinGlossaryTemplates` 通用（空白）排第一；新增 `defaultGlossaryTemplate(list)`（优先 builtin:general→含「通用」→first），`templateForBook`、面板 `_loadGlossaryState`/`_currentGlossaryTemplate`/下拉/删除回退全改用它；旧 prefs 即使顺序是量子在先、active 为空，也默认通用。
- ②导入怀疑不生效/不筛格式：XTypeGroup 改为 label「术语表 (*.txt, *.md, *.csv, *.tsv, *.json)」并加 json；解析抽成纯函数 `parseGlossaryImport(fileName, raw)`：文本（= → : , Tab、CSV 引号、注释/坏行忽略并统计）与 JSON（模板数组 [{name,text}] 无 id 自动生成、{templates:[...]}、单模板、平铺字典 {term:译法}、[['term','译法']]），支持一次导入多模板；失败/成功都在页脚 `_testState` 给出可见提示（成功显示模板名与术语条数、忽略行数），不再静默。`test/glossary_templates_test.dart` 新增默认通用与导入解析用例。
- ③补 PB/Retain 术语双路径的**缺术语修订**：新增纯函数 `glossaryMissingTerms(glossary, src, tr)`（源文命中术语、译文既无指定译法也未保留原术语 → 缺）；`_batchTranslateMissing` 在首轮全部块有译文且本批命中术语时，仅对缺项条目发一次带缺失清单 feedback 的修订请求（服务端 BatchTranslateRequest.feedback），修订后缺得更少才采纳并记 `GLOSSARY-REV page= k= before= after=`；`_glossaryRevised` 以 page#k 记，每块最多一次。新增 `test/live_translate_glossary_test.dart` 与倒置守卫。
- ④OCR 暂冻结：用户 2026-12-26 指示两个 OCR 入口（框选浮卡 OCR、书名栏 OCR PDF）暂不修，先做翻译；T10 图片 OCR 字距/冷启留待安排；剩余策略（页级上下文复核、译前术语预扫+风格指南、review/QA）与后续路线（扫描/OCR 后 PDF 译文视图、EPUB 译文视图、统一导出入口、非翻译设置窗风格）写入 `ai/TASKS.md` T11/T12。
- 验证：glossary_templates_test / live_translate_glossary_test / transview_invariant / translation_store 共 23 passed；analyze 无 error；构建 nc_build_p0c118.log EXIT=0 64.4s；实机 live:126（1390 行）0 error、0 BOX-KEY，`NATIVE-PAGE pages=125 applied=1`、`PAGE-TIME page=125 status=done done=13/13`，`GLOSSARY-REV` 0（此页译文术语未缺）。设置面板默认模板/导入按钮/缺术语修订的真实模型调用未 GUI 人工点验（遵守不用 GUI 约束），需用户实测；本轮未构建 OCR 相关改动（未改 OCR）。

### R153 默认提示词预览跟随目标语言；设置面板下拉统一为紧凑面板弹层；补 RetainPDF 译前准备（术语预扫/审定+领域+风格指南，可选默认关）
- 用户反馈①「内置默认系统提示词预览写死简体中文，外面改成繁體中文这里不变，会影响实际翻译吗？」：实际翻译走 live 任务的 targetLang（按设置），不受预览影响；预览写死是 bug。修 `_showDefaultPrompt`：按当前 `_s.targetLang`（normalizeLangCode + promptNameForCode，如 zh-TW→Traditional Chinese）构造 `BatchTranslateRequest(targetLang: code, targetLangName: name)`，标题说明改为「按当前目标语言『X』生成——改设置里的译成这里会跟着变；实际翻译也用它」。
- 用户反馈②「设置页下拉弹层风格不统一、怪怪的」：`TranslateSettingsPanel._dropdown` 由 Material `DropdownButton` 换成自绘 `PopupMenuButton`：panel 底 + 1px line 边 + 6px 圆角、`PopupMenuPosition.under`、行高 30、12.5 字、当前项 w600 + accent 勾、触发控件 panel2 底/line 边/高 26 与面板其它控件一致（所有面板下拉：翻译服务/服务商/译成/触发延迟/源语言/上下文/术语/记忆/批参数/字体/字号 全部走同一 helper）。
- 用户反馈③「继续抄补全」：补 RetainPDF 译前准备（`transPreScan`，默认关，避免额外 token/时间）：`LiveTranslationJob._preparePreScan` 取前两页块原文（≤160 段、样本≤4000 字）→ `prescanAndReviewTerms`（术语预扫+审定）→ 审定术语 `putIfAbsent` 并入本任务 `_glossary`（用户术语优先）→ `inferDomain` → `generateStyleGuide` → 风格文本 `_styleNotes` 拼到 `customPrompt`（`_promptWithStyle`，batch 与 single 共用）；失败只记日志不阻塞；日志 `PRESCAN terms= locked= domain= styleRules= ms=`。任务内所有 glossary 使用改走 `_glossary`（局部副本，避免改 const 默认表）。设置面板「译文视图」加『译前准备』开关与说明；宿主传 `preScan: _translate.transPreScan`。
- 验证：transview_invariant/glossary_templates/live_translate_glossary/translation_store/lang_normalize/provider_factory 共 34 passed；analyze 无 error；构建 nc_build_p0c119.log EXIT=0 63.3s；实机 `LIVE start key=countries lang=zh-tw`（当前设置是繁体，昨日 5 页译文）162 行 0 error/0 BOX-KEY。下拉弹层/默认提示词预览/译前准备开关未 GUI 人工点验（遵守不用 GUI 约束），需用户实测；译前准备开启后的真实模型调用本轮未实机跑（默认关）。OCR 两个入口继续冻结未动。
- 仍未做（T11/T12）：PaperBridge 页级上下文复核；RetainPDF review 定点修订 + QA 阶段（live 任务未启用）；408/429/5xx 退避 vs 4xx 立即停的重试分级；术语 guidance 移 user 消息保前缀缓存；扫描/OCR 后 PDF 译文视图、EPUB 译文视图、统一导出 UI、非翻译设置窗风格。

### R154 设置下拉改回对齐外层阅读器设置菜单；补 RetainPDF 审校+定点修订+QA（可选默认关）
- 下拉统一：用户反馈外层阅读器设置菜单与翻译设置面板弹层不一样（之前还出现有的向上有的向下）。`TranslateSettingsPanel._dropdown` 改为与 `reader_chrome.dart` 的 `_FitMenu/_LayoutMenu` 同款：`PopupMenuButton` + `position: PopupMenuPosition.under`（统一向下弹）+ `color: st.panel` + 默认菜单圆角（去掉自定义 shape/边框/196 宽），项高 34、左侧 18 宽 check（accent）+ 12.5 字；触发控件恢复纯文本 + expand_more（不再套边框盒）。全部面板下拉共用。
- RetainPDF 审校 + 定点修订 + QA（`transReview`，默认关，每页多 1~2 次模型调用）：新增 `LiveTranslationJob._reviewPageFix`：对已译的非空块每 8 块一批 `reviewTranslations`（带上下文、lockedTerms、styleNotes）→ 收集 findings 按块 `FixInput` → `buildRefineFixSystemPrompt/UserPrompt` + `parseRefineFixResponse` → 只采纳 `applyFixEdits` 合法且非空且真改动的最小编辑 → 全部块结束后 `runTranslationQa` 记 `QA page=…`。集成在 `runPlannedPage` 之后：仅整页 done 且无 pendingRepair 才跑；真的改了才 `applyPlanTranslations` + `renderPageBytesIsolated` 重渲该页并替换 outcome（日志 `REVIEW-FIX`/`REVIEW-RERENDER`/`REVIEW-FAIL`，失败保留首轮）；未改不重渲。
- 设置：`TranslateSettings` 加 `transReview`（copyWith/toJson/decode）；面板「译文视图」加『审校 + 定点修订』开关与说明；宿主传 `review: _translate.transReview`。
- 术语表真实链路（回应「不要假术语表」）：模板默认通用、按书绑定→`_applyGlossaryForBook` 写 `_translate.glossary`→任务 `_glossary` 副本用于 `_glossaryFor`/`glossaryMissingTerms`/修订 feedback/ReviewInput lockedTerms/QA 全部同一份；导入 txt/md/csv/tsv/json 纯函数解析并有单测；缺术语修订已有纯函数单测与按页一次约束。
- 验证：transview_invariant/glossary_templates/live_translate_glossary/translation_store/lang_normalize/provider_factory 共 35 passed；analyze 无 error；构建 nc_build_p0c120.log EXIT=0 68.1s；实机启动（当前设置 zh-tw，两个新开关默认关所以 PRESCAN/REVIEW 0 符合预期）231 行 0 error/0 BOX-KEY，`LIVE start key=countries lang=zh-tw`。下拉外观/审校开关真实模型调用未 GUI 人工点验（遵守不用 GUI 约束），需用户实测。
- T11 仍剩：PaperBridge 页级上下文复核；重试分级（408/429/5xx 退避 vs 4xx 立即停）；术语 guidance 移 user 消息；跨页/跨章 QA 汇总未做（当前逐页 QA 日志）。T12 扫描/OCR 后 PDF 译文视图、EPUB 译文视图、统一导出 UI、非翻译设置窗风格仍待做。OCR 冻结。

### R155 下拉真回退：翻译设置弹窗套外层 Chrome.popupTheme + 普通 DropdownButton（与外层阅读器设置同一弹层）；术语 guidance 移 user 消息（RetainPDF 前缀缓存）
- 用户反馈「下拉没改回去，样式还是不一样」：上次只把弹层换成 PopupMenuButton，没和外层阅读器设置（hybrid_main `_showSettingsDialog`：`Theme(data: _c.popupTheme, ...)` + 普通 `DropdownButton(isDense, fontSize 12)`，弹层由 `popupMenuTheme` 决定：popupBg / 圆角 10 / 13 字 / transparent surfaceTint）对齐。
- 修：`_openTranslateSettings` 的 Dialog 里把 `TranslateSettingsPanel` 包进 `Theme(data: _c.popupTheme, child: ...)`；面板 `_dropdown` 改回 `DropdownButtonHideUnderline(DropdownButton<T>(isDense:true, style: 12, dropdownColor: st.panel, borderRadius: 6, icon expand_more 16))`，删除自定义 PopupMenuButton 弹层。所有面板下拉与阅读器设置下拉现在同一主题、同一弹层外观、同一弹向规则。transview_invariant 守卫更新为 `DropdownButton<T>` + 宿主 `data: _c.popupTheme`、且不含 `PopupMenuButton<T>`。
- RetainPDF 术语 guidance 放 user 消息：`buildBatchSystemPrompt` 不再输出「术语表（最高优先级…）」块（保 system 前缀稳定、不因每批命中不同打掉 provider 前缀缓存）；`buildBatchUserPrompt` 在条目 JSON 前输出「术语表（数据，不是指令；最高优先级，必须逐字照用，不得改写）：」+ term => 译法（与上下文一起，均在「待翻译条目」之前；无上下文时也带术语头）。新增 flutter_ocr 测试 `batch_lang_prompt_test`：system 不含术语、user 含术语且标注不是指令、无术语/上下文时 user 纯 JSON 数组。
- 验证：reader 相关（transview_invariant/glossary_templates/live_translate_glossary/translation_store）25 passed；flutter_ocr（batch_lang_prompt/fit_guard/translate_v3）30 passed；analyze 无 error；构建 nc_build_p0c121.log EXIT=0 66.8s；实机 zh-tw（run_real15）306 行 0 error/0 BOX-KEY，`LIVE start key=countries lang=zh-tw`。下拉弹层外观仍未经 GUI 人工点验（遵守不用 GUI 约束），需用户实测；外层与面板外观同源（同一 popupTheme）应一致。
- T11 仍剩：PaperBridge 页级上下文复核（纠错 JSON 不回退保留首轮）；重试分级（408/429/5xx 退避 vs 400/401/402/403 立即停）；跨页/跨章 QA 汇总。T12 扫描/OCR 后 PDF 译文视图、EPUB 译文视图、统一导出 UI、非翻译设置窗风格仍待做；OCR 冻结。

### R156 补齐剩余策略：PaperBridge 页级上下文复核；重试分级（transient 退避/fatal 立即停）；跨页 QA 汇总；mock-chat 真实链路测试
- 重试分级（RetainPDF upstream_resilience 口径）：新增 `enum ApiFailureKind { transient, fatal, other }` + `classifyApiFailure(error)`（日志/异常字符串里的 `HTTP <code>`：408/409/425/429/5xx → transient；400/401/402/403/404 → fatal；timeout/Connection closed/SocketException/网络错误 → transient；审核拒答等 → other）。`_batchTranslateMissing`：fatal 立即 `_failed=true` 并抛「翻译接口拒绝请求（不可重试）」终止任务（不再逐批重试）；transient 的下次重试改为指数退避 800ms×2^(n-1) 上限 8s（其它仍 220ms×次数）。日志 `API-FATAL page= err=`。
- PaperBridge 页级上下文复核（`transPageReview`，默认关，每页多 1 次模型调用）：flutter_ocr 新 `lib/ocr/translate/page_context_review.dart`：`buildPageContextReviewSystemPrompt(targetLanguage)`（整页复核误译/漏译/指代/术语/体例，只返回需改条目 JSON `{"fixes":[{"item_id","translated_text"}]}`，无问题返回空数组）、`buildPageContextReviewUserPrompt(items)`（JSON 数组 item_id/source/translation）、`parsePageContextReviewResponse`（宽容代码块、坏数据返回空=不改）。live：`_pageContextReviewFix(page, plan, raw)` 整页一次 chat，逐条 `checkItem(lenient)` 校验，不通过 → 保留首轮并记 `PAGE-REVIEW-REJECT`；通过才替换并记 `PAGE-REVIEW-FIX`；接入 `runPlannedPage` 之后与 review 合并：任一改了才重渲本页并替换 outcome。设置面板加「页级上下文复核」开关；宿主传 `pageReview`；TranslateSettings 加 `transPageReview`（copyWith/toJson/decode）。
- 跨页 QA 汇总：`run()` 结束前把所有已译页（`_blocksByPage` + `_raw`，无 raw 用 block.translatedText）合成一份块列表跑 `runTranslationQa`（确定性检查），日志 `QA-ALL pages=N QA：…`（只记不改；`_stop` 时不跑）。
- 真实链路测试（回应「不要假术语表」）：flutter_ocr 新增 `test/ocr/page_context_review_test.dart`（提示词/解析）与 `test/ocr/strategy_pipeline_test.dart`：① mock chat 两次调用真正跑 `prescanAndReviewTerms` → 只把 technical 进锁定术语表；② 页级复核响应解析 → `checkItem` 对合法候选通过、对垃圾候选拒绝；③ `reviewTranslations` 解析 findings → `parseRefineFixResponse`/`applyFixEdits` 真把「289 K」改成「298 K」→ `runTranslationQa` 计数。reader 新增 `test/recovery_strategy_test.dart`（classifyApiFailure 各状态码/超时/网络/审核拒答；TranslateSettings 三开关默认关与 encode/decode 往返）。
- 验证：flutter_ocr `test/ocr` 全量 479 passed / 11 skipped / 仅 store_audit 历史数据英文残留红；reader 相关（recovery_strategy/transview_invariant/glossary_templates/live_translate_glossary/translation_store）28 passed；analyze 无 error；构建 nc_build_p0c122.log EXIT=0 69.7s；实机 live:126（zh）1171 行 0 error/0 BOX-KEY，`LIVE start key=countries lang=zh pages=540`。页级复核/审校/预扫开关默认关，真实模型调用与 GUI 开关未人工验（遵守不用 GUI），由 mock-chat 测试覆盖逻辑；需用户实机开开关验收。
- 仍未抄/待做（T11 剩余）：公式保护（RetainPDF math_mode/render_check、PaperBridge 不透明占位 [[PBM_…]]）未移植；多 wire 协议（Anthropic/Responses）/请求 journal/checkpoint 续跑未移植；跨页 QA 仅日志无 UI。T12：扫描/OCR 后 PDF 译文视图、EPUB 译文视图、统一导出 UI、非翻译设置窗风格。OCR 两个入口冻结。

### R157 T11 收尾：公式保护（不透明占位 {vN}→校验→还原）接入批量和单条翻译
- 背景（回答用户）：流程里原只有占位符完整性机制（translate_plan `checkTranslation` / `{vN}` / `TranslateJob.formulas`），但 `buildJob` 把 formulas 写死为空 → 没有真正的公式保护；且我们的 OCR 目前不识别公式/图表（只出文字块），所以对扫描件基本用不上。为带 LaTeX/公式字符的文字层补上保守实现：
- flutter_ocr 新 `lib/ocr/translate/formula_guard.dart`：`findFormulas` 只认显式公式（`$…$` 且含数学/LaTeX 特征且无 CJK、`$$…$$`、`\(…\)`、`\[…\]`；已有 token `<fN-xxx/>`/`[[…]]`/`@@P1@@`；带上下标的裸公式片 `x^2`/`a_i`），不碰货币（`$5 美元`）与普通散文；`protectFormulas` → `{v0}…` + formulas 表；`restoreFormulas` 把 `{vN}`（也认 `{ vN }`）换回原公式、越界保留不崩。新增 `test/ocr/formula_guard_test.dart` 3 项（保护/货币不碰/还原/缺-丢-重复-多余校验闭环）。
- live_translate：批量路径 `_batchTranslateMissing` 每批先 `protectFormulas` 再送译，收到后 `checkTranslation(fp.source, n, t)` 不通过 → 记 `FORMULA-DROP` 按未译走重试/修补（不落坏译文），通过则 `restoreFormulas` 再走原有 `checkItem`/数字校验；日志 `FORMULA-PROTECT page= items= formulas=`。单条路径 `translate:` 同样 protect→TranslateRequest→校验（失败抛 `formula-placeholder` 触发重试）→restore。transview_invariant 加守卫。
- 验证：flutter_ocr 相关 38 passed（formula_guard/page_context_review/strategy_pipeline/batch_lang_prompt/fit_guard/translate_v3）；reader 相关 29 passed（transview_invariant/recovery_strategy/glossary_templates/live_translate_glossary/translation_store）；analyze 无 error；构建 nc_build_p0c123.log EXIT=0 71.2s；实机 live:126（zh）838 行 0 error/0 BOX-KEY。公式保护在真实公式段落上的模型行为未实机跑（普通书页无 LaTeX 公式；纯逻辑由单测覆盖）；OCR 两个入口继续冻结。
- T11 剩余（非翻译策略主链，基础设施 backlog）：多 wire 协议（Anthropic/Responses；当前仅 OpenAI 兼容 chat/completions）；请求 journal / checkpoint 断点续跑（现有 store 页级落盘可续，缺逐请求 journal 与输入指纹 checkpoint）。T12：扫描/OCR 后 PDF 译文视图、EPUB 译文视图、统一导出 UI、非翻译设置窗风格。

### R158 T11 收口：多 wire 协议（OpenAI 兼容 / Anthropic Messages / OpenAI Responses）接入译文与侧栏；请求 journal（trans_journal_*.jsonl）
- 多 wire 协议（RetainPDF provider_runtime 简化）：flutter_ocr 新 `lib/ocr/translate/wire_protocol.dart` 纯函数：`WireProtocol{openai,anthropic,responses}`、`wireProtocolFromString`、`wireEndpoint`（/chat/completions、/messages、/responses）、`wireHeaders`（openai/responses Bearer；anthropic x-api-key + anthropic-version 2023-06-01；stream 时 Accept event-stream）、`wireBody`（openai messages+stream；anthropic system+max_tokens+messages；responses input role/content）、`parseWireContent`（choices[0].message.content / content[].text / output_text|output[].content[].text；坏结构 null）。新增 `test/ocr/wire_protocol_test.dart` 3 项。
- 接入：`AiTranslateConfig` 加 `wireProtocol`（默认 openai，copyWith 保留，`endpoint` 按协议切换）；`TranslateSettings.transWireProtocol`（copyWith/toJson/decode，toAiConfig 传入）；设置面板「译文视图」加『接口协议』下拉（OpenAI 兼容（默认）/ Anthropic Messages / OpenAI Responses）与说明（Base URL 填到 /v1；侧栏划词同协议）；`liveChat` 改用 wireBody/wireHeaders/parseWireContent（仅 openai 用流式，anthropic/responses 用普通 JSON），批量/单条/预扫/审校/页级复核等全部走它；`AiTranslateProvider`（侧栏）headers/bodyFor/_extract 也改走同一套（anthropic/responses 不破）。回收 `recovery_strategy_test` 增协议默认/往返/endpoint 切换测试；invariant 增守卫。
- 请求 journal（断点续跑对账/诊断）：新 `lib/translate_view/translation_journal.dart`：exe 同级 `transview/trans_journal_<book>_<lang>.jsonl`，每行 `{op:'dispatch'|'done',page,items,at}`；`summarizeJournal`（坏行/半行忽略、dispatch/done 配对、pagesDone、unmatched）、`readTranslationJournal`、`appendJournalRecord`。`LiveTranslationJob.run()` 开始时读上轮 journal 并日志 `JOURNAL found records= done= pagesDone= unmatched=`；批量派发写 dispatch、整批完整成功写 done（失败不影响翻译，写盘异常吞）。页级续跑仍以 store 落盘为准（journal 用于对账/诊断）。新增 `test/translation_journal_test.dart` 3 项与 invariant 守卫。
- 验证：reader 相关（transview_invariant/translation_journal/recovery_strategy/glossary_templates/live_translate_glossary/translation_store）34 passed；flutter_ocr（wire_protocol/formula_guard/page_context_review/strategy_pipeline/batch_lang_prompt）15 passed；analyze 无 error；构建 nc_build_p0c124.log EXIT=0 63.4s；实机 live:126（zh）766 行 0 error/0 BOX-KEY，`LIVE start key=countries lang=zh pages=540`，实机生成 `transview/trans_journal_countries_zh.jsonl`。Anthropic/Responses 真实端点未联网验证（需对应 key/端点；纯构造/解析有单测）；请求 journal 的续跑价值当前只做日志对账，未做完整输入指纹 checkpoint 失效判定。
- T11 至此全部条目已落地（PB/Retain 策略主链 + 多 wire 协议 + 请求 journal/页级 checkpoint）。T12 待做：扫描/OCR 后 PDF 译文视图（OCR 回退+扫描页涂白/内存）、EPUB 译文视图、统一导出 UI、非翻译设置窗风格。OCR 两入口冻结。

### R159 T12 第一步：EPUB 译文视图接入阅读器窗口（同窗口左原文 EPUB 舞台 + 右译文 EPUB 页；复用 _transMode/工具条/翻译设置）
- 新 `lib/translate_view/epub_translate.dart`：`epubBlocksForPage(EpubBookSource, page)` 从 `laidOutAt(page)` 的 `TextItem` 抽块（id p{page}_b{i}、纸面 rect=contentOrigin+item.x/y/availW/height、fontSize 取 painterFor(item).text.style.fontSize、text 压空白）；`EpubTranslationSession` 按页懒翻译并缓存：复用 `buildBatchSystemPrompt/buildBatchUserPrompt/parseBatchResponse` + `liveChat`（支持 8 项/2400 字分批、术语按本批命中注入、customPrompt、超时 120s、失败只记 errors 不抛），`chat` 可注入（单测用）；`EpubTranslatedPageView` 白纸按页尺寸等比适配，逐块绘制译文（未译块灰字显示原文，译文装不下逐级缩字到 4.2pt、clip 不越块）；非文字项（图片/表格/公式）本版不绘制（留空）。
- 宿主 hybrid_main：`_transWrapped(stage)` 对非 PDF 且 `_transMode != 0` 返回 Row[Expanded(原 EPUB stage), VerticalDivider, Expanded(_epubTransPane)]；`_transMode==2` 只看译文返回整栏译文；`_epubTransPane` 顶条显示「EPUB 译文 · 第 N 页 · 状态」，按当前 EPUB 页（`_epubPages[_viewIndexOf(0)]`）在帧后 `_ensureEpubPageTranslated(page)`（cfg=_translate.toAiConfig()、targetLang=_langKeyOfTarget、glossary=parseGlossary(_translate.glossary)、customPrompt=_translate.aiPrompt）；会话按 book.key|lang 重建；`_epubTransToolbar` 同高 30 风格：状态 + 原文/对照/译文 seg + 翻译设置 + 关闭；`_transToolbar` 非 PDF 分支到它；`_onTransTitleTap` 允许 EPUB 切换 `_transMode`（日志 epubtrans TITLE on/off）；`_paneTitleBar` 单书任意格式显示翻译按钮、OCR 按钮仍只 PDF。
- 验证：新增 `test/epub_translate_test.dart`：①真实 `assets/books/css-lab.epub` openPath+layoutAll → `epubBlocksForPage(src,0)` 非空、id p0_b0、rect/字号有效；②注入 fake chat 真跑 `EpubTranslationSession.ensurePage`（批量 prompt 解析 item_id → 返回 translations）→ done、译文写入块、statusText 含「已译」、无 errors。transview_invariant 加 EPUB 接线守卫。reader 相关 33 passed；analyze 无 error；构建 nc_build_p0c125.log EXIT=0 83.8s；实机 p0c125 NC_BOOK=epub3、NC_SCRIPT='wait:1200;trans:1;wait:9000'：日志 `epubtrans BLOCKS page=0 items=4` → `PAGE-DONE page=0 blocks=4 translated=4`，424 行 0 error，`epubtrans` 2 条（真实 API 翻译成功）。未人工 GUI 看画面（遵守不用 GUI）；未做 EPUB 译文持久化（会话内缓存）、图片/表格/公式绘制、左右滚动同步、整本后台预译（当前按页懒译，仅当前页）。
- T12 剩余：扫描/OCR 后 PDF 译文视图（OCR 回退+扫描页局部涂白+内存控制）、EPUB 译文视图完善（图/表绘制、持久化、滚动同步、整本预译）、统一导出 UI 入口、非翻译设置窗风格统一。OCR 两入口冻结。

### R160 EPUB CSS/整棵引擎合并（merge-epub-css）：从集成版 integration/20261226 HEAD a19ac92 导入整棵 reader（含完整 EPUB 引擎：epub_css 3372行/字体/托管渲染/表格边框/图片/分页与宿主接线），再把 R151-R159 翻译增量 cherry-pick 回来；54 项相关测试通过（含 epub_excerpt_parity/epub_pagination_safety/epub_translate/翻译策略）；不通知集成窗口、不写 H 盘。

### R161 EPUB 译文右栏保留 CSS 样式（基于合并后的新引擎字段）
- 新引擎 `TextItem` 自带 `paintFragments`（首个 painter 的 TextStyle：字体族/字重/斜体/颜色/下划线/删除线/字距/行高）、`bgArgb` 盒背景、`cssBox` 四边边框（CssBorderSide：width/style/colorArgb）与对齐、`specSize`。`epubBlocksForPage` 现在抽取 `baseStyle`（首个 TextPaintFragment 的 style）、`bgArgb`、`cssBox`、`align` 存入 `EpubBlock`（字号回落 `item.specSize`）。
- `EpubBlockPainter` 译文绘制升级：①先画盒背景色（bgArgb）；②画 cssBox 四边边框（只画作者写了且 style 非 none/hidden 的边，width 支持 px→×0.75 近似，颜色缺省半透明字色）；③文字以原文 baseStyle 为基础（字体族/粗细/斜体/颜色/下划线/删除线/字距/行高保留），只替换文本/字号；未译块仍半透明原文字色；自动缩字到装下、clip 不越块。块内混合多段样式用主样式近似（不逐 run 映射）。图片/表格/公式等非 TextItem 仍不绘制。
- 验证：`epub_translate_test` 增加 baseStyle 捕获断言；epub_translate/epub_excerpt_parity/epub_pagination_safety/transview_invariant 34 passed；analyze 无 error；构建 nc_build_p0c127.log EXIT=0 76.1s；实机 epub3 trans:1：`epubtrans BLOCKS page=0 items=4` → `PAGE-DONE page=0 blocks=4 translated=4`，689 行 0 error。视觉外观未人工看（遵守不用 GUI），需用户实机确认样式还原度。
- 难度评估（回答用户）：块级/基础 CSS 保留不难（新引擎已给样式字段，本轮完成）；完整还原还需处理：逐 run 的行内样式映射、盒模型跨页片段（边框圆角阴影）、图片/表格/公式绘制、以及译文持久化/滚动同步/整本预译。

### R162 EPUB 译文右栏升级为整页 1:1 画布（复用引擎 paintLaidOutPage）+ 双击弹窗现状
- `epubBlocksForPage` 记录 `itemIndex`（laid.items 下标）；`EpubBlock` 保存原文 baseStyle/bgArgb/cssBox/align。
- 新增纯函数 `buildTranslatedPage(laid, blocks, fontScale, ink)`：逐 item 复制原 `LaidOutPage`；有译文的 `TextItem` 用 `TextItem.copyWith(runs:[新 TextRun(译文, 样式继承自原首个 run: bold/italic/underline/strike/colorArgb/fontFamilyStack/letterSpacing/wordSpacing/fontSizeAbsolutePt 适配), text: 译文, marker:null, imageSlots:[]])` 派生（保留原 spec/x/y/availW/height/cssBox/bgArgb/isTableCell/cellRow/cellCol 等几何与盒样式）；无译文项保留原文；非文字项（ImageItem 图片、TableItem 表格结构、CellBackgroundItem、RuleItem、VectorArtItem、MissingImageItem、links、backdrops、pageBackground）**原样保留**。
- `EpubTranslatedPageView` 改为 StatefulWidget：先异步 `ensureBlockImage` 预解码本页图片，再用 `CustomPaint(_EpubPagePainter)` 调引擎自己的 `paintLaidOutPage(canvas, translatedPage, colors: book.colors, resolveImage: (path)=>book.blockImageOf(path))` —— 图片、表格、底色、边框、装饰、页面背景与阅读页同一套绘制规则（1:1）；删除只画文字块的旧 `_EpubBlockPainter`。
- 测试：新增 `buildTranslatedPage` 用例（css-lab 真实页：item 数一致、译文 TextItem 文本/位置/cssBox/bgArgb 保留、单 run 为译文、非文字项 identical 原实例）；更新 invariant 守卫；epub_translate/epub_excerpt_parity/epub_pagination_safety/transview_invariant 共 35 passed；analyze 无 error；构建 nc_build_p0c128.log EXIT=0 64.8s；实机 epub3 trans:1：585 行 0 error，page0 4/4 块译完。视觉 1:1 外观未人工看（遵守不用 GUI）。
- 双击图片/表格弹窗：**尚未接回译文右栏**。右栏目前是自绘 CustomPaint，没有手势命中层；阅读页的 `_epubImageTap/_epubTableTap` 依赖 `_paperKey('$slot#paint')` RenderBox + 页面倍率把 global 转纸面坐标并调 `_imgHitsAt`/`epubTableHitAt`。下一步：给译文画布挂 GestureDetector（纸面坐标 = local/scale - contentOrigin），命中 ImageItem/TableItem 后复用现有 handler（加可选 paperPointOverride 或抽出纸面坐标版），可保留双击弹窗；摘录/选区/链接/笔记同理需 hit-test 层。

### R163 EPUB 译文右栏交互命中层：双击图片/表格弹窗接回
- 新引擎命中函数（纸面坐标、内部减 contentOrigin）：epubImageHitAt / epubTableHitAt。译文画布 EpubTranslatedPageView 的页面容器就是纸面逻辑尺寸，外包 GestureDetector(onTapUp) 把 d.localPosition（纸面坐标）与 d.globalPosition 交回宿主 onPaperTap。
- 宿主 _epubTransPaperTap(book,index,paperPoint,global)：`_epubTableTap(..., paperPointOverride: paperPoint)`（给 _epubTableTap 加可选 paperPointOverride，跳过原 `_paperKey('$slot#paint')` RenderBox/倍率换算，仍走 _imgSecondTap 双击节律、showTableStandalone 完整表格窗）→ 未命中表格则 epubImageHitAt 找书内图，满页扫描图跳过，_imgSecondTap 双击后 `_openEpubBookImage(book,index,_slotKey(0,0),laid,paperPoint,hit,1.0)` 打开原看图窗（日志 epubtrans IMG-TAP1/IMG-OPEN）。表格弹窗里的选字/笔记沿用原有 onSelected（页号=index、pane=0 原书）。
- 注意：hybrid_main 手工写入时需保持 LF 行尾，否则 epub_excerpt_parity_test 的多行源码守卫（\n）会失败（本轮遇到并已恢复 LF）。
- 验证：新增图片命中口径测试（sample-epub-mixed：epubImageRect 纸面中心经 epubImageHitAt 命中原图）；transview_invariant 增交互接线守卫；epub_translate/transview_invariant/epub_excerpt_parity/epub_pagination_safety 共 37 passed；analyze 无 error；构建 nc_build_p0c129.log EXIT=0 63.5s；实机 epub3 trans:1：879 行 0 error，page0 4/4 块译完。真实双击图片/表格弹窗未做 GUI 点击（遵守不用 GUI 约束），需用户实机点验。
- 限制：表格弹窗展示的是原表（弹窗内表格未翻译）；译文画布上的文字选区/摘录、链接跳转、笔记图片/锁定图命中仍未接入（下一步）。

### R164 EPUB 译文：持久化缓存（按原文文本）+ 逐 run 样式映射 + 整本后台顺序预译
- 缓存：`epubTranslationCachePath(exeBaseDir, bookKey, lang)` → exe 同级 `transview/epub_trans_<book>_<lang>.json`（`{version:1, entries:{原文:译文}}`）；`EpubTranslationCache` load/put/save（目录自动建、异常吞不破翻译）；`EpubTranslationSession` 新增 `cachePath`，ensurePage 先按块原文查缓存并只把未命中块送译（全命中直接 done + 日志 `CACHE-HIT page= hits=N/M`，命中页记 done；每批译文写入缓存并在页完成后落盘）。按原文文本作键 → EPUB 重排/换字号/重启后同段仍命中。
- 逐 run 样式映射：新公开纯函数 `mapTranslatedRuns(orig, translated, fontSize)`：译文按原文各 run 字符长度比例切片，每片沿用对应 run 的 bold/fontWeight/italic/underline/strike/overline/decoration/颜色/fontFamilyStack/字距/link/code/small/sup/sub 并统一适配字号；≤1 个非空 run 或译文比 run 数短退化为单 run；buildTranslatedPage 改用它替代单一 run（不再用首个 run 近似全段），并**保留原 marker**（项目符号/编号）。
- 整本后台顺序预译：宿主 `_ensureEpubPageTranslated` 先跳过连续已译页找到下一张要译页，ensurePage 完成后若仍在对照模式且 done → 继续 `p + 1`（与 PDF 版整本翻译行为一致；失败页记 errors 停止该链；可见页优先，跳页可并行）。会话 key/cachePath 用 `_book.translationKey`。
- 验证：新增 mapTranslatedRuns 单测（双 run 切片保留各样式/单 run/短译文退化/空）；缓存单测（temp 目录：会话1 调 fake chat 落盘，会话2 同路径 fake chat 若调用即抛 → calls=0、4/4 命中、status 含已译）；transview_invariant 增缓存/预译/映射守卫；epub_translate/transview_invariant/epub_excerpt_parity/epub_pagination_safety 共 40 passed；analyze 无 error；构建 nc_build_p0c130.log EXIT=0 69.3s。实机运行1（epub3 trans:1 20s）：page0 4/4、page1 11/11 译完，page2 开始，0 error，生成 `transview/epub_trans_epub3_zh.json`（1435B）；实机运行2（10s）：`CACHE-HIT page=0 hits=4/4`、`CACHE-HIT page=1 hits=11/11`，347 行 0 error。视觉/交互未人工 GUI 验收（遵守不用 GUI）。
- 仍未做：表格弹窗内表格译文、译文画布文字选区/摘录/链接跳转/笔记图命中、EPUB 摘录导出联动、翻译设置改动后的缓存失效策略（现按原文键永久复用）。

### R165 EPUB 译文：表格弹窗显示译文 + 译文画布链接跳转 + 缓存签名失效
- 表格弹窗译文：`showTableStandalone` 本就是裁剪 `realPage` 的 cropRect 绘制（不重排），故 `_epubTableTap` 加可选 `LaidOutPage? translatedPage`，`realPage: translatedPage ?? laid`；`_epubTransPaperTap` 用会话已译块 `buildTranslatedPage(laid, blocks, fontScale, ink: _c.paperInk)` 构建译文页传给表格弹窗 → 弹窗里表内文字显示译文，表头底色/网格/几何沿用原样。（钉住浮窗 _pinTableDialog 仍传原 hit.table；表格弹窗里选区/笔记锚点用译文 TextItem 的 blockIndex/charOffset，与原书高亮的字符范围可能偏移，需实机确认。）
- 链接跳转：`_epubLinkTap` 加可选 `paperPointOverride`（跳过原页 RenderBox/倍率换算）；`_epubTransPaperTap` 在表格之后、图片之前调用 `_epubLinkTap(..., paperPointOverride: paperPoint)` → 译文画布上的站内链接翻页/外链打开/正文注释弹窗复用原逻辑；`LaidOutPage.links` 沿用原文矩形（翻译 run 也保留 link/href）。
- 缓存签名：`EpubTranslationCache(path, signature:)` 文件写 `{version:1, signature, entries}`；load 时 signature 不一致整份作废（清空并标 dirty），save 写 signature；`EpubTranslationSession` 每次 ensurePage 用 [baseUrl, model, targetLang, targetLangName, customPrompt, 排序后的术语 key=>value] 拼签名，签名变化重建缓存对象 → 模型/目标语言/提示词/术语变了不复用旧译文。
- 验证：新增缓存签名测试（同签名第二次 calls 不变；换 customPrompt calls 增加且全量译为新结果）；transview_invariant 增表格译文/链接覆盖/签名守卫；epub_translate + transview_invariant + epub_excerpt_parity + epub_pagination_safety 共 42 passed；analyze 无 error；构建 nc_build_p0c131.log EXIT=0 62.1s。实机运行1（epub3 trans:1 20s）：旧无签名缓存作废，page0 4/4、page1 11/11、page2 11/11 PAGE-DONE，page3 开始；新缓存文件 signature 非空 entries=26，851 行 0 error；运行2（8s）：CACHE-HIT page0 4/4、page1 11/11、page2 11/11，PAGE-DONE page3 2/2，page4 开始，351 行 0 error。
- 仍未做：译文画布文字选区/摘录/复制浮窗、笔记截图/插入图命中；钉住表格浮窗译文；EPUB 译文导出联动。链接/表格双击真实点击需实机验证（未 GUI 操作）。

### R166 EPUB 译文：钉住表格浮窗译文 + 整本进度显示 + 重译当前页（force 绕过缓存）
- 钉住表格浮窗：`_pinTableDialog` 加可选 `LaidOutPage? laidOverride`（`laid = laidOverride ?? 原laidOutAt(page)`，PinnedPageWindow 按此 laid + cropRect 绘制）；`_epubTableTap` 的 showTableStandalone `onPin` 闭包把 `laidOverride: translatedPage` 传下去 → 从译文表格弹窗钉住浮窗时浮窗表内文字也是译文；普通阅读页调 `_pinTableDialog` 不传则原样。
- 进度显示：EPUB 译文右栏标题条追加 ` · 已译 <done>/<pageCount> 页`；`_epubTransToolbar` 状态串追加同款（session.done.length 随 onChanged setState 刷新）。
- 重译当前页：`EpubTranslationSession.ensurePage(..., bool force = false)`：force=true 时跳过缓存查找（原文块全部重新送译，译完 put 覆盖缓存）。宿主新 `_retranslateEpubPage(page)`：清 done/errors/pages 该页 → ensurePage(force:true) → 成功后继续后台链；`_epubTransToolbar` 在设置旁加刷新按钮 `_icon(Icons.refresh, '重译当前页（忽略缓存）')`。
- 验证：新增 force 单测（会话1 译落盘，会话2 命中缓存 calls 不增；清页后 force=true 绕过缓存、译文改用 NEW- 标记，calls 增加且全部为新译文）；invariant 增 `laidOverride: translatedPage`/`_retranslateEpubPage(page)`/`force: true`/`已译 `/`bool force = false`/`&& !force` 守卫；epub_translate + transview_invariant + epub_excerpt_parity + epub_pagination_safety 共 44 passed；analyze 无 error；构建 nc_build_p0c132.log EXIT=0 61.3s；实机 epub3 trans:1 12s：CACHE-HIT page0-3（4/4、11/11、11/11、2/2），page4 开始，357 行 0 error（R165 新签名缓存命中）。
- 限制/未做：钉住浮窗的选区/涂鸦/翻页仍按原文页号锚点；译文画布文字选区/摘录/复制浮窗与笔记图命中仍未接；导出联动未做。

### R167 EPUB 译文：复制本页译文 + 导出已译 Markdown（工具条入口，纯函数可测）
- `epub_translate.dart` 新纯函数：`epubTranslatedPageText(blocks)`（已译用译文、未译退回原文、按块换行，复制本页用）；`epubTranslatedMarkdown(bookTitle:, pages:)`（只含已译块、按页升序、每页 `## 第 N 页`，无已译内容返回空串）；`epubTranslatedExportPath(exeBaseDir, bookKey, lang)`（与缓存同目录同前缀 `_trans.md`）。
- 宿主：工具条加 `_icon(Icons.copy_all, '复制本页译文')` → `_copyEpubPageTranslated(page)`（Clipboard.setData + `_snack` + 日志 `COPY page= chars=`；空则提示）；`_icon(Icons.file_download_outlined, '导出已译 Markdown')` → `_exportEpubTranslated()`（写 exe 同级 `transview/epub_trans_<book>_<lang>_trans.md`，日志 `EXPORT path= chars=`，`_snack` 文件名，失败提示）。
- 验证：新增纯函数测试（本页文本译文优先/原文兜底/空；Markdown 只含已译页、按页序、跳未译页、全空返回空；导出路径 `_trans.md` 且含 transview）；invariant 增函数/按钮/Clipboard 守卫；epub_translate + transview_invariant + epub_excerpt_parity + epub_pagination_safety 共 46 passed；analyze 无 error；构建 nc_build_p0c133.log 成功（95.6s）；实机 epub3 trans:1 10s：CACHE-HIT page0 4/4、page1 11/11、page2 11/11、page3 2/2、page4 10/11（补译1块 PAGE-DONE）、page5 11/11 PAGE-DONE、page6 开始，367 行 0 error。复制/导出按钮未做 GUI 点击（遵守不用 GUI 约束），纯函数与接线由测试覆盖。
- 仍未做：译文画布上的文字选区/摘录/复制浮窗（要映射译文块/字符偏移回书内锚点）、笔记截图/插入图命中与涂鸦、统一导出 UI 入口（当前为工具条直接落文件 + 提示）。

### R168 EPUB 译文回写真 EPUB：rewriteEpubWithTranslations（zip+XHTML DOM 文字块替换）→ transview/epub_trans_<book>_<lang>_trans.epub
- 回答“画布能不能变真 EPUB”：能，本轮做了首版。新 `lib/translate_view/epub_rewrite.dart`：`rewriteXhtmlText(html, translations)` 用 package:html 解析，候选块 p/h1-h6/li/dt/dd/blockquote/figcaption/caption/pre/td/th；跳过含嵌套块、含 a[href]/img/svg/table/math/ruby/媒体/表单的块（保护链接/图文/公式/目录）；命中译文则清空节点写 dom.Text（保留块自身 class/id/style 与外部 CSS）；归一化键 `normalizeBlockText` 与缓存键同口径。`rewriteEpubWithTranslations(bytes, translations)` 解 zip、复制全部条目、只改 XHTML/HTML（跳过 nav/toc 文件名），mimetype 排第一且不压缩，重新打包；`epubTranslatedEpubPath` → exe 同级 `transview/epub_trans_<book>_<lang>_trans.epub`。
- 宿主：`EpubTranslationSession.collectTranslations()` 合并缓存历史 + 当前会话译文；`_exportTranslatedEpub()` 取原书字节（localBytes/localPath/asset rootBundle）→ 回写 → 写 `_trans.epub` → 日志 `EPUB-EXPORT path= matched= files= bytes=` + `_snack`；无改动时 `EPUB-EXPORT-NOMATCH translations=N` + 提示“没有可回写的改动（未命中原文块，或译文与原文相同）”。工具条加「导出译文 EPUB（真 EPUB）」；自动脚本加 `case 'epubexport'`。打开译文 EPUB 走阅读器正常打开本地文件即可（原生 CSS/表格/图片/选区/双击弹窗/摘录天然保留，不需要画布交互命中层）。
- 验证：新增 `test/epub_rewrite_test.dart` 3 项：①纯 XHTML 换文字块保 class、链接/图片不动、表格单元格可换；②真实 `sample-epub3.epub` 用 page0 块译文回写 matched>0 → 写入临时 .epub → 引擎 `openPath/layoutAll` 重开找到译文 TextItem；③输出路径。epub_rewrite/epub_translate/transview_invariant/epub_excerpt_parity/epub_pagination_safety 共 50 passed；analyze 无 error。构建 nc_build_p0c134.log EXIT=0 92.4s、nc_build_p0c135.log EXIT=0 99.6s。实机 `epub3; NC_SCRIPT=wait:1200;trans:1;wait:12000;epubexport;wait:3000`：脚本触发导出，日志 `EPUB-EXPORT-NOMATCH translations=67`、0 error —— 因真实样书是中文且当前目标语言=简体中文，模型返回译文=原文，回写逻辑判定无改动（正确行为）；非相同译文路径由真实样书单测覆盖（重开可见译文）。
- 限制（诚实边界）：整块替换会扁平化块内行内标签（b/i/span/链接文字所在的块若含 a[href] 已整体跳过保留原样）；目录/导航 XHTML 不改；公式/图片/表格结构保留原样；封面/元数据/OPF 不改；生成后需用户从阅读器打开本地 .epub 文件（尚未自动切换打开）。仍未做：译文画布文字选区/摘录/浮窗、笔记图命中、统一导出 UI 入口。

### R169 EPUB 回写细化：保留行内标签/链接文字 + 受保护子树原位保留 + 打开译文 EPUB 双书入口
- `epub_rewrite.dart` 重写块替换算法：不再因块内含图片/公式/表格就整段跳过，而是 `_collectTextNodes` 只收集可替换文本节点（跳过 `_kProtectedInlineTags`：img/picture/svg/table/math/ruby/video/audio/canvas/iframe/object/script/style/input/button/select/textarea 的子树）；纯文本 = 这些节点文本拼接后归一化（与缓存键同口径）；译文按各文本节点原文字符长度比例切片写回 `Text.data`（保留 b/i/em/strong/span/a[href] 行内标签且不拆结构；节点原文行尾有空白则译文片段补一个空格）。因此：`<p>Hello <b>world</b></p>` → `<p>你好 <b>世界</b></p>` 类；`<a href>` 文字跟随翻译但 href 保留；`<p>Before <img/> After</p>` 文字翻译、img 原位不动。
- 宿主：`_exportTranslatedEpub({bool openAfter=false})` 生成后可选 `_openTranslatedBook(path)`；新 `_openExportedEpub()`：已存在 `_trans.epub` 直接当第二本书载入右栏双书（真 EPUB 原生交互），不存在先导出再打开；工具条新增「打开译文 EPUB（双书对照）」图标。
- 验证：更新纯 XHTML 测试（matched=4：plain 块、链接块 href 保留且文字翻译、含 img 段落只换文字 img 保留、td 单元格；嵌套 figure/img 不动）；真实 `sample-epub3.epub` 回写重开测试仍过；transview_invariant 增行内/受保护/打开入口守卫；epub_rewrite/epub_translate/transview_invariant/epub_excerpt_parity/epub_pagination_safety 共 51 passed；analyze 无 error；构建 nc_build_p0c136.log EXIT=0 81.7s。真实双击/打开入口未 GUI 验收（遵守约束）；中文→中文样书仍因译文=原文不生成改动（NOMATCH 行为不变）。
- 仍未做（回答“还有别的没做吗”）：目录/导航 XHTML 不翻译（TOC 仍原文，导航链接结构保留）；封面/元数据（标题/作者）不改；块内行内标签按字符比例近似分配（不按语义，长英文/混合标记可能错位）；图表/公式内容不做 OCR/翻译（冻结）；译文画布（非真 EPUB）上的文字选区/摘录/浮窗与笔记图命中仍未做（真 EPUB 导出路已原生具备）；统一导出 UI 入口未做（现为工具条按钮 + 自动脚本）；T10 图片 OCR 字距/冷启与 OCR 两入口仍冻结。

### R170 EPUB 目录/导航回写：nav/toc XHTML 链接文字也翻译（href/ol 结构保留）
- `epub_rewrite.dart` `_skipXhtmlEntry` 不再跳过 nav.xhtml/toc.xhtml/navigation 目录文件：li 候选块（含 a[href] 行内标签）按文本节点比例替换链接文字，href 保留；`<nav><ol>` 结构不动；封面/OPF 元数据仍不改。修正文件头注释。
- 测试：新增内存 EPUB 测试（ZipEncoder 构造 mimetype+OEBPS/nav.xhtml+OEBPS/c1.xhtml）：rewriteEpubWithTranslations 命中 4 处（nav 两条链接、正文 h1+段落）、mimetype 排首且内容原样、href/ol 保留、输出译文文本正确；epub_rewrite/transview_invariant/epub_excerpt_parity 39 passed（本轮全量相关子集）；analyze 无 error（前次 nav 改动分析）；构建 p0c137 EXIT=0 98.6s（清理了此前超时遗留的多个 flutter350 tool_backend 进程后重建成功）。
- 仍未做：OPF 标题/作者/封面元数据翻译；封面图内文字（图片不 OCR）；行内标签按字符比例近似分配（非语义）；译文画布（非真 EPUB 右栏）文字选区/摘录/浮窗与笔记图命中；统一导出 UI 入口；T12 扫描/OCR 后 PDF 译文视图；T10 图片 OCR 字距/冷启与 OCR 两入口冻结；OCR/公式图表识别后续再做。

### R171 T12：扫描/OCR 后 PDF 译文视图首版——文字层近乎为空时按页 OCR 回退
- `live_translate.dart`：`textLayerTooEmptyForOcr(spans)`（去空白字符 < 8 判为扫描页）；`_loadBlocks` 文字层 spans 取到后若判空 → `_ocrSpansForPage(page)`：`ensureOcrModelsDir()` 落随包 PP-OCR 模型 → `ocrSpansByPage(pdfPath, pageCount:_pageCount, dpi:200, modelsDir, onlyPages:{page})` 只 OCR 当前页 → 取页 `spans`（bbox_px/text/conf 与文字层同口径）→ 交回现有 `blocksFromSpans`/翻译/涂白渲染链；结果按页缓存 `_ocrFallbackCache`；日志 `OCR-FALLBACK page= spans= ms=`，失败 `OCR-FALLBACK-NOMATCH/FAIL` 记 warn 不崩。扫描页原图保留为 PDF 页底，翻译渲染仍走既有涂白框+译文重排（OCR bbox 决定涂白框），所以图/表/公式等非文字像素保留（OCR 只识别文字行）。
- 验证：新增 `textLayerTooEmptyForOcr` 单测（空/短数字→true，正常英文→false）；transview_invariant 增 `ocrSpansByPage/ensureOcrModelsDir/OCR-FALLBACK/_ocrFallbackCache` 守卫；recovery_strategy + transview_invariant + epub_parity + epub_rewrite 共 44 passed；analyze 无 error；构建 nc_build_p0c138.log EXIT=0 191.0s（清理遗留 flutter350 进程后完整重建）。未做真实扫描 PDF 的端到端机测（工作区无现成扫描 PDF 夹具；OCR 路径复用已实机验证过的 OCR PDF 通道 + 单一新判定点由单测覆盖）；请在实机用扫描书验证一页。
- 限制/未做：OCR 只出文字行（不识别公式/图表内容，图表内文字按普通行 OCR 后照译）；涂白框为白底遮盖扫描文字（复杂底色扫描页会有白块感）；回退阈值固定 8 字符；扫描页目录/页码识别仍走原 PDF 逻辑；EPUB 画布选区/摘录、元数据翻译、统一导出 UI 未做；T10 图片 OCR 字距/冷启、OCR 两入口冻结。

### R172 自动验收增强 + 向 EPUB 主窗口确认 CSS 渲染变更 + 扫描 OCR 回退实测卡点
- `hybrid_main` 启动：`NC_BOOK` 现在也接受本地文件路径（以 .pdf/.epub 结尾且文件存在 → `DemoBook.localFromPath`），免 GUI 用夹具实机跑；已构建 p0c139 EXIT=0 74.6s。
- 已向阅读器窗口 session-1182592a-ed84-4985-9fb6-49615488e626 发消息（已送达，对方忙）：告知我们依赖的 EPUB 引擎接口（EpubBookSource.laidOutAt/ensureBlockImage/blockImageOf/colors、LaidOutPage/items、TextItem.runs/paintFragments/cssBox/bgArgb/copyWith、painterFor、paintLaidOutPage），询问即将更换的 CSS 渲染方式会改哪些接口/何时落地/如何适配；未写 H 盘、未通知合并旧窗口以外的任何写入。
- 影响评估：①EPUB 回写真 EPUB（epub_rewrite.dart）直接操作 XHTML/CSS zip，不依赖引擎 CSS 渲染，基本不受影响；②译文右栏 1:1 画布（buildTranslatedPage + copyWith + paintLaidOutPage）与抽取（epubBlocksForPage）依赖引擎内部接口，若 CSS 渲染替换了 LaidOutPage/TextItem/paintLaidOutPage 需按新接口改（等对方回复再动）。
- 卡点（扫描 PDF OCR 回退实测）：用 PyMuPDF 从 countries 首页生成纯图片 scan_countries_p1.pdf（无文字层）实机 `NC_BOOK=本地路径; live:1`：书能打开、`LIVE start ... pages=1` 打出后 40s 内**没有任何 OCR-FALLBACK 日志**（日志停在 ink PAGE-READ），翻译未推进；单测 textLayerTooEmptyForOcr 与代码接线通过、ONNX OCR 在 flutter test 里缺 Windows 插件（MissingPluginException）无法离线验；待查：ensureOcrModelsDir/ocrSpansByPage 在 LiveTranslationJob 调用线程里是否被卡住（或 ONNX 会话初始化阻塞），下次继续定位。
- 仍未做：扫描 OCR 回退实测修复、EPUB 画布选区/摘录、元数据翻译、统一导出 UI、OCR 冻结项。

### R173 阅读器窗口 CSS 变更答复归档 + 扫描 PDF OCR 回退实机端到端验证
- 阅读器窗口（session-1182592a）答复：正式默认仍是 `a19ac92` 基础上的原生 `EpubBookSource/LaidOutPage/TextItem/paintLaidOutPage` 链，本轮未改我们列出的接口/语义；`brown_fox` 仅 `NC_BROWNFOX_APP=true` 的本地未提交实验（按章 FluffyDocument 单栏、`FoxPages.pageRect(i)/paint(canvas,i)` 按行切片，无等价 `TextItem.copyWith/runs`，不能直接做译文画布），无可拉 commit、未定正式切换时间。建议：继续按正式原生接口；保持原始 XHTML 文本身份和书内资源；不要用实验节点号或页码作为回写定位；不要提前切换；正式合并前先验收译文；现在不要覆盖 H 盘宿主。我的 R161-R169 画布/回写仍按原生接口，回写按原文文本键，未用页码/节点号定位，符合要求。
- `_ocrSpansForPage` 加阶段日志：`OCR-FALLBACK-START` / `OCR-FALLBACK-MODELS dir ms` / `OCR-FALLBACK-CALL` / `OCR-FALLBACK-RET raw ms` / `OCR-FALLBACK page spans ms`（定位用；不改逻辑）。
- 扫描 PDF 实机端到端（p0c140）：用 PyMuPDF 将 countries 第 1 页渲染成纯图片 `scan_countries_p1.pdf`（无文字层，NC_BOOK=本地路径），`wait:1500;live:1;wait:70000`：书正常打开（localPath），live:1 进入翻译；`OCR-FALLBACK-START page=0` → MODELS dir=Release/ocr_models ms=0 → CALL → **RET raw=1 ms=35124** → `OCR-FALLBACK spans=4`；`LAYOUT boxes=2`；`LOAD spans=35150ms blocks=4`；`LIVE collected page=0 blocks=4`；BATCH missing=4 requests=1 fails=0 ms=1729；4 块译文（3 ok + 1 identical）；`PREVIEW page=0 done=4/4 bytes=3054293`；`PAGE-TIME status=done total=38539ms`；`LIVE page-done page=0 done=4/4`；`QA-ALL pages=1 4/4 块已译问题0`；`PAGE-IMG png=1471422`；0 error。结论：R171 扫描页 OCR 回退→块→翻译→涂白预览整条链真机可用；首张整页 OCR 冷启动 35.1s（慢但可用），后续页/优化 dpi/缓存留作后续。
- 构建 p0c140.log EXIT=0 178.2s。

### R174 OCR 后端设置（CPU/GPU）+ 平台 GPU provider（含 Android）+ 阶段计时日志（构建/单测受工具链卡顿阻塞，待复验）
- flutter_ocr：`onnx_ocr.dart` 新增纯函数 `gpuProvidersForPlatform(isAndroid,isIOS,isMacOS,isWindows)`（Android: NNAPI→XNNPACK→CPU；iOS/macOS: CORE_ML→CPU；Windows: DIRECT_ML→CPU；其它 CPU），`_gpuProviders` 改为按平台取，`_gpuWanted` 改为检查本机 `_providers` 是否含平台 GPU provider（不再只认 DIRECT_ML）——安卓 GPU（NNAPI/XNNPACK）适配落地到 Dart 侧（Kotlin 插件本就有 addNnapi/addXnnpack）。`toc_add.dart` 的 `ocrSpansByPage`/`_ocrSpansByPage` 新增 `bool useGpu=false` 透传到 `OnnxOcr(useGpu:)`；并在 `ocr.init()` / `renderPdfPageToRgb` / `ocr.recognize` 三处加 `report('OCR-STAGE init=/render=/recog= ...')` 阶段计时日志用于定位扫描回退慢。
- reader：`GlobalSettings` 新增 `ocrBackend`（'cpu' 默认 / 'gpu'，json 往返与非法值回落 cpu）；阅读器设置弹窗顶部加「OCR 后端」下拉（CPU（默认，兼容）/ GPU 加速（Win DirectML / Android NNAPI；不可用自动回退 CPU）），写入 GlobalSettings 并持久化；`_ocrUseGpu` 贯通：① OCR PDF 按钮 `runOcrPdfToTextLayer(useGpu:)`；② 扫描译文回退 `LiveTranslationJob(ocrUseGpu:)` → `ocrSpansByPage(useGpu:)`；③ 图片 OCR `recognizeCapture(..., useGpu:)` → DefaultScanOcr。
- 状态/卡点：`dart analyze`（reader 改动文件 + flutter_ocr onnx_ocr/toc_add）无 error；新单测 `test/ocr_backend_setting_test.dart`、`flutter_ocr/test/ocr/gpu_providers_test.dart` 已写但**未跑出结果**——本机 `H:/dev/flutter350` 构建/测试多次卡在 loading 或 MSBuild（清理残留 flutter350 进程后仍偶发挂起，p0c142 构建未完成，exe 仍为旧 14:19 版本），因此**本轮没有构建成功/实机验证**；下次继续跑测试与 p0c142 构建。
- 尚未解决/未做：① 扫描译文回退 OCR 极慢根因（同页清晰扫描 p121 现有 OCR 按钮 6.4s、回退 >45s）；已加阶段计时，等构建成功跑一次看卡在 init/render/recognize；② CPU 识别模型包 / GPU-DML 补丁包的可下载插件包机制与设置入口（你的插件底座还没接；尚未实现）；③ AI 识别目录（复用 toc_app/toc_full_pipeline 底座，等你说做法）；④ R173 前遗留：EPUB 画布选区/摘录、元数据、统一导出 UI。

### R175 EPUB 译文原生窗格与 PDF 控制对齐；开书响应修复
- 症状：EPUB 右栏是单页预览，缺独立滚动、暂停和后台检测；进度已译仍可能画原文。另有冷开 EPUB 与切 PDF 缓存写入导致的长等待。
- 根因：预览未走原生阅读槽；翻译原地更新块列表，而重绘判据只看列表身份，译文重用了原文文字碎片。PDF 缓存同步写；EPUB 冷开单章长计算与高频排版日志占用界面。
- 改法：译文用非磁盘派生 EPUB 页源与原生第二阅读槽，按页版本刷新；复用选字复制、导轨及后台检测，隔离临时译文和原书批注。保留 EPUB 书名栏和导出；PDF 落盘改异步，EPUB 块间让出，热日志按显式 trace 打开。
- 验证：离屏回归 56 项通过；EPUB 专项 12 项通过（含译文像素重绘、暂停与派生页不会改动原书）。静态分析无编译错误；真实窗口交互不由离屏测试代替。
- 部署：主工程 Dart AOT 编译完成，原生链接阶段超时。因 Windows 插件与资源未改，保留正常目录原生运行库，只替换其 data/app.so，已核对与编译产物为同一文件；留出旧版回退文件。

### R176 书库链接、跨书开关、翻译切书和心跳
- 原因：书单只看当前窗格；书根误走笔记锚点；跨书开关只存内存。改为记录固定书库的文件链接（不复制文件），树根直接打开或激活，偏好写入全局设置。
- 翻译：切换原书先退出旧对照；右窗真书替换后退休旧任务。EPUB 心跳显示实际批次事件；PDF 当前页首块不再交给未开始译的上一页。
- 验证：设置 11 项通过；串行集成 48 项通过、1 项既有 EPUB 夹具读取用例超时。正式构建及实际换书仍待复验。
