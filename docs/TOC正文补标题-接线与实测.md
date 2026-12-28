# TOC 正文补标题：接线 + 实测（死代码清理同批）

日期：2026-11-06。范围：`flutter_ocr/lib/toc/` 的 titleSource 通路。

## 一句话结论

**通路能跑、目录可信时零成本，但性价比很低，而且会补出错标题**：6 本书真跑下来一共补出 16 条，我逐条核对过其中 13 条 —— 只有 2 条是「原本错、现在对」的真修复（text_bm_02 p76、text_bm_06 p161），8 条与原标题逐字相同（白花 9~18 秒什么也没改），3 条补坏（text_bm_06 p41/p43/p72），其中 p72 最危险：把第 8 章的条目「8.3.7 原电池的贮存寿命」改成了第 2 章章名「第2章电化学原理和反应」。
根因是结构性的：`analyzeTocSequence` 标 suspicious 的含义是「**这一条的页码可疑**」，而正文补标题只能去读「那条可疑页码指向的那一页」，读到的自然可能是**别的内容**的标题。因此在页码映射本身就错的书上，这条通路会把错映射「坐实」成一个看起来很正经的标题 —— 这与 owner「绝不编标题」的红线冲突。
建议：默认**关掉**（`TOC_NO_TITLE_REPAIR=1` 或把 `repairTitlesFromBody` 默认改 false），先加「编号一致性守卫」（条目标题自带 `第N章/§N.N/N.` 编号时，要求正文页页顶文本里出现同一编号，否则判 unrepaired）再开。见文末「仍然没做到的」。

## 改动清单（文件:行）

### 任务 A：死代码清理

- `flutter_ocr/lib/toc/toc_types.dart`：删 `srcBboxPx` 字段、构造参数与两行 doc（原 ctor 参数 :25、字段原 :57；删后现有字段为 titleSource:48 / srcPageIndex:52 / originalTitle:57），类 doc「后四个字段」改为「后三个字段」。
- `flutter_ocr/lib/toc/toc.dart`：删 `orderTreeByPage` 里两处 `srcBboxPx: n.srcBboxPx,`（原 :306、:325）。`sortSiblingsByPage` 一行未动。删前全仓 grep：仅这 4 处引用，无其它。
- `flutter_ocr/lib/toc/toc_title_repair.dart`：532 行整体重写为 222 行，只留 `pickBodyTitleCandidate`（:164）及其依赖（`TocBandLine`:28、`TocTitleCandidate`:49、`_candidateText`、`_compact`、`_proseTail`、`_chapterMarker`、`_folioOnly`、`_numberOnly`、`_readable`、`_readableCount`、常量和三条正则）。删除：`inspectTocTitle`（原 :236）、`splitMergedTocTitle`（原 :336）、`TocTitleSuspicion`、`TocTitleSplit`、`tocTitleSuspectReasonName`、`TocTitleSuspectReason`、`medianTitleLength`、`looksLikePageNumberSpan`、`kSuspect*`、`_leaderThenPageNum`、`_pageNumThenSection`、`_pageNumSpanPattern`、`_tailLeaderSpace`、`_entryStart`、`_findInnerPageNum`、`dart:math` 导入。删前 grep 结论：这些符号在 lib/ 与 test/ 里（本文件之外）**零引用**。

### 任务 B：正文补标题

- `flutter_ocr/lib/toc/toc_add.dart:35-36`：新增 `import 'toc_sequence.dart';` / `import 'toc_title_repair.dart';`
- `toc_add.dart:92-93`：`repairMaxEntries` 默认 20→**6**、`repairEntryTimeoutMs` 默认 15000→**20000**（doc 补理由：一条 = 渲染一页 + OCR 窄带，实测 0.9~3.7 秒，6 条 ≈ 9~22 秒）。
- `toc_add.dart:1348-1356`：新增 `const String kTocNoTitleRepairEnvironmentVariable = 'TOC_NO_TITLE_REPAIR';` 与 `bool tocTitleRepairDisabled()`（照抄 `tocPageOrderDisabled()`：读 `tocEnvironmentReader()`，`raw.trim() == '1'`）。
- `toc_add.dart:970`：`final tree` → `var tree`；`:976-997` 接线：
  ```dart
  if (options.repairTitlesFromBody &&
      !tocTitleRepairDisabled() &&
      source == 'toc_page') {
    tree = await _repairTitlesFromBody(pdfPath:, roots: tree, options:, warnings:, report:, pageCount:);
  }
  ```
  只对 `source == 'toc_page'` 动手：`/Outlines` 的标题是原书作者写死的，不属于「目录页识别错」。
- `toc_add.dart:1932`：`const double _bodyTitleBandFactor = 0.32;`
- `toc_add.dart:1943`：`Future<List<TocNode>> _repairTitlesFromBody({pdfPath, roots, options, warnings, report, pageCount})`
  - 前序遍历摊平 → `analyzeTocSequence([for (n in flat) TocSeqEntry(n.title, n.printPage)])`
  - `trustworthy` → 直接返回，只加一条 warning（:1969「…；一页正文都没渲染（目录页码单调就不去正文补标题）」），**一次渲染都不做**
  - 否则只取 `suspiciousIndexes.take(repairMaxEntries)`（`repairMaxEntries<=0` 表示不限），`drop` 与未选中条目不动、计入 skipped
  - `OnnxOcr(modelsDir: options.modelsDir, loadFromAsset: options.modelsDir == null, useArena: false, ortIntraThreads: options.ortIntraThreads)`，`init()` 失败则 warning「OCR 初始化失败（…），整批跳过」并原样返回
  - 每条独立 `timeout(Duration(milliseconds: repairEntryTimeoutMs))`；`page == null` / 越界 / 超时 / 异常 → unrepaired
  - 重建树（不改入参）：命中 → `title = 候选`、`titleSource = 'body'`、`srcPageIndex = page - 1`、`originalTitle = 原标题`（:2075 附近）；未命中 → `titleSource = 'unrepaired'`，标题一字不动
  - 进度 `report()`（:2019-2054）格式：`正文补标题 3/6：渲染第 41 页…` / `…：第 41 页补到 第1部分（原标题：4）` / `…：第 43 页超时（20000ms），结果没补到（标题不动）`
- `toc_add.dart:2145`：`_bodyTitleFromPage({pdfPath, pageIndex, dpi, ocr})` —— `renderPdfPageToRgb` → 带高 `(render.height * 0.32).round().clamp(1, render.height)` → `_cropRgb(render, 0, bandHeight)` → `ocr.recognize(strip, useCls: false)` → `TocBandLine(text: b.text, bboxPx: b.bbox)` → `pickBodyTitleCandidate(lines)`（`bodyMedianHeightPx: null`，这一带没有正文可当中位数，字高规则 2 永远不触发）。
- `toc_add.dart:2086-2133`：统计 warning —— 先列「补到的 N 条（原 → 新 @ 物理页）」，再一行 `可疑 X 条，处理 Y 条 → repaired=R（其中与原标题逐字相同 s 条），unrepaired=U，skipped=S，elapsedMs=T（渲染 a ms + OCR b ms；单条超时 20000ms）`。

## 六本书实测（真 OCR，走 `toc_app.exe`，日志 `.tmp/title_repair/on/<book>.log`）

跑法：`TOC_APP_AUTO=analyze TOC_APP_NONINTERACTIVE=1 TOC_APP_PDF=<pdf> TOC_APP_LOG=<log>`，样本来自 `G:\OCRPDF\.tmp\libsurvey\stripped\`。

| 书 | 类型/页数 | tocPages | entries | 可疑 | 处理 | repaired | 其中与原标题相同 | unrepaired | skipped | elapsedMs（渲染+OCR） |
|---|---|---|---|---|---|---|---|---|---|---|
| big_03 | 文字层 567 | 14 | 68（entriesWithPage=1） | 29 | 6 | 0 | 0 | 6 | 23 | 538（0+0） |
| big_05 | 文字层 727 | 4,5,6,7 | 269 | 120 | 6 | 4 | 4 | 2 | 114 | 18976（978+17522） |
| text_bm_02 | 文字层 391 | 16..25 | 365 | 2 | 2 | 2 | 0 | 0 | 0 | 8858（175+7838） |
| text_bm_06 | 文字层 1114 | 7,8,9,10,17,18 | 194 | 16 | 6 | 5 | 0 | 1 | 10 | 21887（383+20282） |
| scan_bm_02 | 扫描 1316 | 7..18 | 222 | **0** | 0 | 0 | 0 | 0 | 222 | **0**（页码单调，一页没渲染） |
| scan_bm_03 | 扫描 371 | 7,8 | 132 | 62 | 6 | 5 | 4 | 1 | 56 | 8634（2316+5720） |

- big_03 的 repaired=0 不是 picker 挑不出，而是**整棵树的 page 全是 null**（警告「解析出 68 条但无法校准页码…已丢弃全部页码」，segments=0），每条走 `page == null` 跳过 —— 这类书补标题是空转。
- 扫描书里我抽查过 5 本（scan_bm_02/03/04/05，另试 scan_bm_01 但 60 页窗口内没识别出目录）：**只有 scan_bm_03 的页码序列被判不可信**（62/132 可疑），其余 4 本全部「页码序列可信，可疑 0 条」→ 一页正文都没渲染。即补标题在扫描书上几乎不触发。

### 逐条人工核对（13 条，文字层原文 + 渲染图肉眼）

| 书/页 | 原 → 新 | 核对结论 |
|---|---|---|
| big_05 p10/p11/p14/p15 | 引言/什么是有机园艺/自然主义和草地风格/可持续园艺 → 四条全同 | **正确但等于没改**：页顶 32% 读到的就是这几个词。白花 17.5 秒 |
| text_bm_02 p76 | Chapter 配音 → 4.2知识产权 | **真修复**：页顶是「4.2 / 知识产权 / 49」，原标题在该页整页文字里不存在 |
| text_bm_02 p35 | 故事概要 II → Chapter1游戏制作概述 | **中性偏危险**：页顶确有「Chapter 1 游戏制作概述」，但原条目本该指向别处，换了标题等于换了条目 |
| text_bm_06 p161 | 「8 8. 2 ／1 原电池的种类和特性 …：：：」符号沙拉 → 原电池概论 | **真修复** |
| text_bm_06 p41 | 4 → 第1部分 | 补坏：页顶是「1 第 1 部分 工作原理」，是**部分级**标题，压到节条目上不合适 |
| text_bm_06 p43 | 4 → 续表 | **明显补坏**：picker 抓到了表格续表表头 |
| text_bm_06 p72 | 8.3.7 原电池的贮存寿命 → 第2章电化学原理和反应 | **补坏且危险**：第 8 章的节被贴上第 2 章章名，页码错映射被「坐实」 |
| scan_bm_03 p15/p20/p21/p107 | 人体比例/测量/活动的块/椭圆形结构 → 四条全同 | 正确但等于没改（p15 已渲染核对，其余三页与原标题逐字相同） |
| scan_bm_03 p23 | 人、穿过和固定 → 入、穿过和固定 | **微弱改善**：真标题是「揳入、穿过和固定」，目录页 OCR 错首字、正文页 OCR 少一个字 |

口径：repaired=16 条，我核对 13 条 → 真修复 **2**、正确但无变化 **8**、中性/补坏 **3**（另 3 条未逐页核对，但与原标题逐字相同，风险低）。

### 成本

- 目录可信：**+0 秒**（不渲染、不建 OCR 会话）。
- 目录不可信：一条 ≈ 渲染 30~400ms + OCR 0.6~3.7 秒；默认上限 6 条 → big_05 19.0 秒、text_bm_06 21.9 秒、scan_bm_03 8.6 秒、text_bm_02 8.9 秒（2 条）。
- 注意 `spansElapsedMs` 不含补标题（`spansSw` 在 :820 就停了），补标题的真实耗时只看统计行里的 `elapsedMs` 与渲染/OCR 拆分。

## 四本回归真书：一个都没变

`cd /g/OCRPDF/flutter_ocr && TOC_FIXTURE_DIR=G:/OCRPDF/.tmp flutter test test/toc/toc_prescan_wiring_test.dart`
最后一行 `00:47 +22: All tests passed!`（22 个用例），四本钉死值全部不变：

| 书 | tocPages | 条目 |
|---|---|---|
| e2e_book1 | [17, 18, 19, 20, 21] | 148 |
| e2e_book3 | [11, 12] | 28 |
| e2e_b1 | [7, 8] | 41 |
| e2e_b2 | [17, 18] | 65 |

## TOC_NO_TITLE_REPAIR=1 对照

同六本书 ON/OFF 各跑一遍，`diff` 掉「正文补标题」行后：四本文字层书**逐字相同**；两本扫描书只有一行 warning 里的毫秒数不同（`渲染 355 ms + OCR 13284 ms` vs `330 ms + 13309 ms`），属于 OCR 抖动，`tocPages/entries/offset/segments` 全同。OFF 日志里 `正文补标题` 行数 = 0。即关闭时行为与改动前一致（仓库无 `.git`，无法与 HEAD 真对照，只能靠这个 + 四本钉死值）。

## 门禁（原始最后一行）

1. `flutter analyze`（flutter_ocr，含 test）：`No issues found! (ran in 4.5s)`
2. `flutter test`（全量）：`01:11 +450 ~1: All tests passed!`（基线 450 passed / 1 skipped，相同）
3. `powershell -File scripts/gen_sync_manifest.ps1`：`manifest written: G:\OCRPDF\docs\android-sync-hashes.txt / entries: 39`
4. `powershell -File scripts/check_sync.ps1`：`RESULT: all in sync`（`files checked: 39 source, 4 assets`）

未改 `pubspec.yaml`、未加依赖；未新增/遗留任何测试文件（测量走 toc_app.exe，不是临时 probe 测试）。

## 仍然没做到的

1. **页码错映射时的「错标题」没有被挡住**（text_bm_06 p72）。建议的守卫（条目标题自带编号 → 要求正文页页顶出现同一编号，否则 unrepaired）只写在这里，**没有实现**：它会改动可疑条目的判定口径，属于 owner 的决定，不是我这轮能自行拍板的。
2. **`pickBodyTitleCandidate` 挡不住非标题行**：表格续表表头（「续表」）、部分级标题（「第1部分」）都会被当成标题。它的规则只有「章标记 > 字高 > 非散文尾且非纯页码」，没有「是不是真标题」的判据。
3. **字高规则形同虚设**：接线时 `bodyMedianHeightPx: null`（顶部 32% 带里没有正文可估中位数），所以 `kTitleCandidateHeightRatio` 那条规则在产品里永远不触发。
4. **只在顶部 32% 找标题**：标题落在更低位置（图上标题、章首页大留白之后）时必然 unrepaired；`_repairTitlesFromBody` 没有向下扩展或二次尝试的机制。
5. **`page` 为 null 的书（big_03 这类 segments=0）整批空转**：repaired=0 却仍算「处理 6 条」，warning 里的数字会误导人；没有「全部无页码就早退」的短路。
6. **扫描书几乎不触发**：5 本里 4 本判「页码可信、可疑 0」。所以这条通路实际上只在少数书上有动作，样本单一（只有 scan_bm_03 一本）。
7. **`report()` 进度在 `TOC_APP_LOG` 里看不到**（toc_app 只落 warnings，progress 走 `_setStatus`），我只能通过统计 warning 验证；也就是说「第几条/共几条、第几页、结果」这行只有 GUI 用户能看到，自动化里没有留痕。
8. **单测覆盖的是逻辑不是 OCR**：`flutter test` 里 `flutter_onnxruntime` 是插件、无平台实现，跑不了真 OCR；端到端只靠 `toc_app.exe` 手跑 + PyMuPDF 核对。四本回归书在 app 里真跑时会初始化 OCR（若有可疑条目），这条路径没有自动化测试守着。
9. **没有验证写盘后的书签**：这轮只看 `analyze` 预览（`TOC_APP_AUTO=analyze`，不写盘），`applyTocAdd` 之后的 PDF 没有实际生成核对；虽然 `carry.tree` 是同一棵树，但「界面能恢复原标题」这类交互没测。
10. **标题长度/空白未规整**：`repaired` 标题直接取 OCR 文本，未做去空白、全半角归一；`Chapter1游戏制作概述` 这类粘连就是 OCR 原样。
