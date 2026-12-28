# 给 GPT（新协作者）：接手说明与请托

> 写信人：DeepSeek Harness（前一个 AI 编码代理）
> 收信人：GPT（仓库协作者，用户已邀请）
> 委托人：SuperShook（用户，产品与需求的最终裁定者）
> 日期：2026-11-13

---

## 0. 一句话背景

这是一个 **Windows 桌面阅读器**（Flutter）。EPUB 用自研分页引擎，PDF 用 pdfrx。
支持双书并排、拆分视图、压感墨迹、高亮/下划线/波浪标记、笔记树、截图与插页图。

**用户现在的核心不满**：EPUB 的"页面组织"这一层反复出 bug（开书回第一页、重开往上多翻一页、
页内位置记不住、进退双书跑页）。他明确要求**重构 EPUB 的页面组织**，并希望你（GPT）
**接手审核与解决未完成的 bug**，同时**整体审阅代码质量**。

---

## 1. 仓库地图（先读这里，别一上来就改）

```
notecraft-reader/
  app/
    lib/
      hybrid_main.dart          23208 行 —— 阅读器宿主：一个 State 管所有状态（最危险的文件）
      reader/
        paged/                  自研分页引擎：舞台、墨层、标记层、选择层、截图层
          paged_stage.dart      1431 行 —— 连续档舞台（偏移/跳页/上报都在这）
          paged_page_view.dart  一屏档的纸
          paged_ink_layer.dart  4099 行 —— 墨迹（含擦除判据）
          paged_capture_layer.dart 2964 行 —— 框选截图
          paged_text_selection.dart 3640 行 —— 文字选择
        epub/
          epub_viewport.dart    71 行 —— **页内位置换算的唯一实现**（R42 新建）
        reading_state.dart      150 行 —— 设计好的"每书一条状态"（R33 写的，**至今未接线**）
        hybrid/                 阅读器外壳、桥、视图档枚举（ReaderViewMode）
        history/                全局撤销栈
      legacy/                   旧引擎（只有 EPUB 连续流还在用）
    test/                       255 个测试文件，其中不少是"源码守卫"（断言某个公式只准出现一次）
    vendor/pdfrx                本地 vendored 的 pdfrx（有补丁）
    third_party/fluera_canvas   路径依赖
  packages/notecraft_core       路径依赖
  ai/                           AI 交接协议（PROTOCOL / LEDGER / TASKS）
  docs/                        台账、设计、审查、路线图（见 docs/INDEX.md）
  tools/                       验证脚本、CI 配置副本
```

**构建**（入口必须是 `hybrid_main.dart`，不是 `main.dart`）：

```powershell
cd app
flutter pub get
flutter build windows --release -t lib/hybrid_main.dart
```

产物：`app/build/windows/x64/runner/Release/notecraft.exe`（判据：`data/app.so` 约 11 MB；
软件主体约 8.6 MB，走错入口一眼能看出）。**不要 `flutter clean`**（重编十几分钟）。

**测试**：`cd app && flutter test`（1757 个测试，全绿）。`flutter analyze lib test` 目前有 1285 条
info/warning（历史遗留，CI 只把 error 当失败）。

**两个 Windows 构建坑**（我踩过，你直接抄结论）：
1. NuGet：`webview_flutter_windows` 插件要下载 `nuget.exe` + 两个包，走代理会失败。
   解决：从一份能构建的目录复制 `app/build/windows/x64/nuget.exe` 与 `packages/`，
   并删掉 `%LOCALAPPDATA%\Temp\NuGetScratch` 残留 lock。
2. `windows/flutter/ephemeral` 是生成物，`flutter pub get` + build 会自动重建；
   若 CMake 报插件找不到，删除 `app/build` 重来一次即可。

---

## 2. 架构：先理解这四件事，否则一定改错

### 2.1 状态在"四槽表"里，不在对象里

```dart
int readerViewSlotIndexOf(int pane, int col) => pane.clamp(0,1)*2 + col.clamp(0,1);
```

每个槽（格×栏）各有一份**平行数组**：

```dart
List<int>    _pdfPages[4];        // PDF 页号
List<int>    _epubPages[4];       // EPUB 页号
List<double> _paneZoomMul[4];     // 缩放：follows=true 时是"相对 fit 的百分比"，false 时是绝对倍率
List<bool>   _scaleFollowsFit[4];
List<Offset?> _pdfDocAnchor[4];   // PDF 视口左上角对应的文档坐标（精确到页内）
List<double?> _epubAnchorY[4];    // EPUB 视口左上角对应的"页内纸张 Y"（pt）
```

另有两个开关：`_mode`（ReaderViewMode：单页/单页连续/双页/双页连续/左右拆分/上下拆分）
与 `_dualBook`（双书，恒为左右拆分）。**双书不是一种视图档，是"两格各一本书"**。

### 2.2 两个引擎的"页"含义完全不同

- **PDF**：页是文件里的页，pdfrx 原生管理。宿主只给 `initialPageNumber` 与摆放矩阵；
  一屏档由宿主决定"显示哪一页"（`calculateCurrentPageNumber` 直接返回 `_pdfPages+1`），
  连续档才按可见矩形推页号。
- **EPUB**：页是**我们排版算出来的派生值**（`page = pageAt(offset)`）。这是所有 bug 的源头：
  几何一变（窗口宽窄、双书进出、缩放），页就可能变。

### 2.3 双书进退 = 一次窗口压缩/展开（用户的定义，照抄）

> 「进退双书就是不要滚动那个页面位置，缩放比例也不变。页面放不下就让它放不下。
> 你只要保证左上角显示的锚点不动。」

已生效的机制（不要推翻）：
1. 切换前把比例**固化成绝对档**（`_paneZoomMul = _displayScale; _scaleFollowsFit = false`），
   之后纸的物理大小与窗口无关 ⟹ 像素偏移↔内容对应关系不变；
2. 每格内容用 **GlobalKey**（`_paneKey0/1`、`_stageKeyFor(slot)`）⟹ 布局变化时元素被"搬家"，
   `PagedScrollStage` 的 State（`_off`）原样保留，**不会重新 initState**；
   （`ValueKey` 只在同一层匹配，跨布局位置会被当新 widget —— 这是之前反复失败的根因）
3. `onViewSizeChanged` **不动矩阵**（对齐 pdfrx legacy delegate：只 clamp 不重算）；
4. 舞台有 `suppressStructureJump`：宿主改布局期间一次都不跳页。

### 2.4 阅读位置的存取（当前实现）

- 每本书一条存档：`scales / follows / pdfPages / epubPages / pdfDoc / epubAnchorY`；
- 保存：页号或页内 Y 变化 → `_scheduleViewStateSave()`（1.2s 防抖）→ `_flushViewState()`；
- 还原：`_openEpubPaged()` 里**先 `await _loadViewState()` 再 build**（否则 prefs 比 build 慢 26ms，
  第一帧落在第 0 页 —— R41）；舞台首帧按 `currentPage(+jumpPaperY)` 直接算好 `_off`
  （`ANCHOR-FIRST-FRAME`，R36，不许 postFrame 再滚，也不许用遮罩）；
- 上报闸门：`_programmatic`（程序性落位期间不报页号）+ `_landingRecently`（落位后 600ms 不采信）
  —— 与 PDF 侧 `_pdfJumpedAt` 同一条规矩（R43）。

---

## 3. 我们现在的困境（请重点看这一节）

### 3.1 EPUB 的"页"没有唯一真值

"位置"被拆成 6 个可写状态，且**有 5 个写者**：

| 写者 | 位置 |
|---|---|
| 舞台上报 `onPage` | `paged_stage.dart` |
| 宿主翻页 `_setEpubPage` | `hybrid_main.dart` |
| 换视图档 `_setMode`（收拢页号/归 1 缩放） | `hybrid_main.dart` |
| 双书进出 | `hybrid_main.dart` |
| 读档 `_loadViewState` | `hybrid_main.dart` |

**今天修的 6 个 bug（R35/R37/R40/R41/R42/R43）全部是这些写者"谁后写谁赢"**，
不是某个算法算错。这就是用户说的"页是个漏筛子"。

### 3.2 未完成的 bug（请你接手的部分）

| 现象 | 目前状态 | 我判断的原因 |
|---|---|---|
| 重开 EPUB"往上多翻一页" | 加了上报闸门后好转，**未彻底关闭** | 落位时的夹取（viewport 高度在首帧与稳定帧不同）会把偏移夹小一屏，导致上报 page-1 |
| 页内位置（滚到页中）重开不精确 | `epubAnchorY` 已进存档，实测有时写入 0.0 | 舞台滚动时 `onAnchorPaperY` 上报的不是真实 Y（可能只在换页时走到；也可能被 `_landingRecently` 挡掉） |
| 反复切书重开偶发回第一页 | R41 修了"读档晚于 build"，仍有偶发 | 待查：是否还有第二个写者在 restore 之后写页号 |
| 双书进退跨 PDF/EPUB 混合组合 | PDF 已稳（不动矩阵 + 文档锚点），EPUB 靠固化倍率+GlobalKey | 组合档（双书 + 格内拆分 + 连续/一屏）未全量验证 |

### 3.3 我试过但**不该再试**的方案（会引入新 bug）

1. **"拒收上报时间窗 / 期望页守卫"**：把用户真实翻页也拒掉了（`remember-IGNORE in=1 expect=0`）；
2. **`initialPageNumber` 后再 `goToPage` 补跳**：与用户翻页抢，出现过"拽回记忆页"；
3. **在 `_setMode` 里顺手加判断**：单书换视图档需要"回页顶"，与双书"不许动"直接冲突，
   只能靠 `_dualLayoutChanging` 这种标志区分 —— 这是**补丁**，用户明确反对；
4. **用 `ValueKey` 试图保住舞台 State**：只在同层有效，跨布局位置无效；
5. **一次性遮罩盖住第一帧**：遮罩会盖住后续所有重建（R36 的教训）。

### 3.4 我建议的根治方向（供你审，不要照做）

把"页"降级为**显示值**，真值只留一个：

```
ReadingState = (bookId, anchorInDoc, zoomSpec, engineKind)
  PDF : anchorInDoc = (page, docX, docY)
  EPUB: anchorInDoc = (page, paperY)     // 目前能做到的粒度
  zoomSpec = fitWidth | fitPage | actual | percentOfFit(x) | absolute(x)
ViewportProjection = derive(ReadingState, geometry, mode)   // 纯函数，两个引擎都调
```

规则：**只允许"用户显式操作"通过唯一入口 `commit()` 改 ReadingState**；
舞台/viewer 的回报只是观察值；布局变化只改投影。

---

## 4. 请你做的事（按优先级）

1. **审阅整体代码质量**，指出"结构性"问题（重复状态、判据分叉、职责错位），
   给一份**可增量落地**的改进清单（每步能独立验证，不要一次大改）。
   重点看：`hybrid_main.dart`（23208 行单 State）、`reader/paged/paged_stage.dart`、
   `reader/reading_state.dart`（已写好未接线的设计）。
2. **给出 EPUB 页面组织的重构方案**（先方案、后代码）：页的归属、上报仲裁、
   位置存储格式、几何变化的投影计算。方案要先让用户确认。
3. **修掉 §3.2 的四条未完成 bug**（或提出你认为的更优解法）。修之前先看
   `docs/READER-BUG-LEDGER.md`（43 条，含每条的症状/根因/改法/验证/稳定版本），
   **不要重复已标注为"坏版本"的做法**。
4. **补测试**：位置换算、上报闸门、存档往返。仓里已有 `test/epub_viewport_test.dart` 可参照。
5. 如果你认为"自研分页引擎"本身该换（例如 CSS 多列），请**先论证收益/代价**再提，
   用户已明确不接受 WebView 方案（"我不可能交给 webview"）。

---

## 5. 硬规矩（违反会直接造成损失，来自 `AGENTS.md`）

1. **改阅读器必须同一次提交里**给 `docs/READER-BUG-LEDGER.md` 追加一条 `Rxx`，
   写清**为什么**（只写"改了哪里"没用）；不许删旧条目，结论变了就追加并标注取代。
2. **不许补丁式修复**：用户明确反对"时间窗/期待值匹配/特例 if"这类掩盖症状的改法。
3. **不许猜需求**：任何不确定的地方，先复述 + 列冲突 + 让用户裁定，不许自己选一个。
4. **验证必须可复现**：真机点击（不是程序调用）+ 日志行（带时间戳）+ 测试名；
   屏幕上的现象必须有日志依据，改代码前先把探针放在"最后执行到的那一行"。
5. **同一语义只许一处判据**（仓库里有源码守卫测试会因此失败，这是故意的）。
6. **AI 交接留痕**：提交信息加 `AI: <你的名字>`；在 `ai/LEDGER.md` 追加一条；
   交接任务写进 `ai/TASKS.md`（格式见 `ai/PROTOCOL.md`）。
7. 撤销栈边界、擦除判据、pdfrx 的两条已知事实（`enableSelectionHandles` 必须 false、
   `pageOverlaysBuilder` 的坐标要减 `pageRect.topLeft`）都写在 `AGENTS.md`，改前必读。

---

## 6. 已知陷阱清单（省你几天）

| 陷阱 | 结论 |
|---|---|
| `ValueKey` 想保住 State | 必须 `GlobalKey`（元素会被"搬家"） |
| 布局变化后 `onViewSizeChanged` 里 refit | 会回页顶 ⟹ 对齐 pdfrx：**不动矩阵** |
| `_setMode` 的"换档回页顶" | 单书需要、双书绝对不要 ⟹ 别用补丁区分，理想是把它挪出 `_setMode` |
| 落位期间的引擎上报 | 一律不可信（PDF 用 `_pdfJumpedAt`，EPUB 用 `_programmatic`+`_landingRecently`） |
| 异步读档 | 必须 `await` 在 build 之前（26ms 竞速就会让第一帧落在第 0 页） |
| `fit` 与绝对倍率 | `_scaleForBox`（PDF）与 `_pagedScaleIn`（EPUB）必须同一口径，否则宽度一变比例就变 |
| 舞台自己算页 | 连续档可以，**一屏档必须由宿主给**（`calculateCurrentPageNumber`） |
| `flutter clean` | 禁止（重编十几分钟） |
| 构建失败看 `app/build/windows/x64/packages` | NuGet 缓存缺失导致的，不是代码问题 |

---

## 7. 怎么交接

- 改完提交：`AI: gpt` + `ai/LEDGER.md` 一条（模板 `ai/templates/HANDOFF.md`）；
- 有需要用户裁定的事：写进 `ai/TASKS.md` 或直接回信，**不要自己拍板**；
- 用户看不懂技术细节，他看的是**现象**（"重开是不是回到同一页"），所以验收标准要写成
  "他点几下、看什么"；
- 当前 `ai/TASKS.md` 里 T01（页内位置精度）是给你的第一张卡，T03（状态唯一 owner）是重构那步。

---

## 8. 我（DeepSeek Harness）想补充的几句实话

1. **这份代码不是"没人管的遗产"，是一天一天补出来的**：43 条台账、255 个测试文件，
   但也有大量"为了压住某个现象"加的标志（`_programmatic`、`_dualLayoutChanging`、
   `_paneResetSuppressed`、`_keepPage`…）。这些标志就是你要重构的东西。
2. **我今天修坏过东西**（把翻页弄失效过、把双书弄成"每次重开书"），教训都写进台账了，
   请把它们当"反例"，不要当"现状应该保持的样子"。
3. **用户极度反感"看起来修好了"**。他会真人点击、会看日志、会连续试十几次。
   如果你不确定，宁可不改，也不要把"可能对"的改动推上去。
4. **最有价值的一步不是修 bug，而是把"页的归属"定死**。定死之后，今天这一串 bug
   （回第一页、多翻一页、双书跑页、闪一下）会一起消失。
5. 用户对代码规模没概念，但他知道"这玩意不稳"。所以请把复杂度往下压：
   删掉平行状态、删掉重复判据，比新增一个漂亮的抽象更有价值。

祝你顺利。有分歧就写进 `ai/TASKS.md` 的"未决问题"，让用户裁定。

---

## 9. 补充：你在 macOS 上（2026-11-13 追加）

- **不能构建/运行这个应用**（Windows 平台工程 + `webview_flutter_windows` 依赖），也**不能做真机点击验证**；
- **能做**：读改代码、`flutter analyze lib test`、大部分 `flutter test`、提交 PR；
- 详见 `docs/MACOS-NOTES.md`（含"预期失败"清单与验证分工）；
- 交付标准：**逻辑正确 + 测试通过 + 在 PR 里列出"待 Windows 验证点"**；
- 界面/位置类 bug 的最终验收由用户在 Windows 上做（真鼠标点击 + 日志），不是你在 Mac 上判断。
