# 阅读器 BUG 总表（所有窗口 / 所有 AI 必读，发现即登记）

> 用户 2026-11-15 立：「把这个 bug 做成做这个阅读器任务的所有窗口都会自动读取的 md，
> 每次发现 bug 就加上去，确认解决了就把这条备注掉加上时间。」
>
> **规矩（硬）**
> 1. **发现新 bug → 立刻在 §3 加一行**（编号 `B-xx`，不复用、不重排）；
> 2. **确认修好 → 把状态改成 `✅ 已修`，并在同一行末尾加 `（YYYY-MM-DD 验证：<证据>）`**；
> 3. **不许删行**：结论变了就改状态并注明，历史留着；
> 4. **状态只有四种**：`🔴 待修` / `🟡 待复现` / `🔧 进行中` / `✅ 已修`；
> 5. 每条必须能指到**代码位置或日志证据**，禁止"感觉不对"。
>
> 与 `docs/READER-BUG-LEDGER.md` 的分工：**台账记"修过的"（含根因与稳定 commit），
> 本表记"全部状态"（含未修的）**。两边都要更新。

---

## 1. 接手顺序

> **给远程 GPT 的常驻信在 `ai/MAILBOX.md`** —— 每次交给它任务时**只改那一份**，
> 别新建一堆 TO-GPT-*.md。历史细节放 `ai/HANDOFF-*.md`。

1. 本文件（看现在还剩什么）；
2. `docs/READER-BUG-LEDGER.md`（看修过的怎么修的、§A 高频误改模式）；
3. `docs/backlog/BACKLOG-7-ITEMS-20261113.md`（真实待办 7 项，含代码位置）；
4. `ai/TASKS.md` + `ai/LEDGER.md` 最后 5 条。

---

## 2. 状态汇总（2026-12-01）

| 状态 | 条数 |
|---|---:|
| 🔴 待修 | 7 |
| 🟡 待复现 | 2 |
| 🔧 进行中 | 3 |
| ✅ 已修 | 18 |

---

## 3. 全部条目

### 3.1 ✅ 已修（禁止再动，除非能复现）

| 编号 | 事项 | 状态 | 证据 |
|---|---|---|---|
| B-01 | 截图笔记不落回各自树根 | ✅ 已修（2026-11-15 核实） | `rootId = bookIdFor(bk)`、`parentId = 已钉 ?? rootId`，日志 `cap NOTE-ADD` |
| B-02 | 选中联动（页面 → 笔记栏） | ✅ 已修（2026-11-15 核实） | `_selectPagedMark` 里 `_notesSelId = markNid` |
| B-03 | 笔记树操作没有撤销 | ✅ 已修（2026-11-15 核实） | `_applyNotes` 里 `_undo.push(ValueStep<NotesTree>)` |
| B-04 | 「进入蓝框」倒数光标在所有页面都显示 | ✅ 已修（2026-11-15 核实） | 圈画在 **Overlay**、位置取屏幕按下点（`hybrid_main.dart:15753` 注释） |
| B-05 | 笔记栏橙色并列顺序指示条误亮且不消失 | ✅ 已修（2026-11-15 核实） | `Stack + Positioned` 只画不占位（`hybrid_main.dart:15244` 注释）；`_notesDropHint` 四处清空 |
| B-06 | R11 选中态退出（点别处蓝框不退） | ✅ 已修（2026-11-15 核实，**台账 R11 已过时**） | `hybrid_main.dart:18634`：点别处立刻清 `_selImgKey`，带"点 pin 不清"例外 |
| B-07 | 翻译缓存键缺配置身份（T07 Q20） | ✅ 已修（2026-11-14） | `translateConfigKey`（服务/模型/端点/提示词版本/术语表/上下文）+ 源语言入键 |
| B-08 | 分片切出孤立代理项 / `maxChars<=0` 死循环（T07 Q23） | ✅ 已修（2026-11-14） | 切点避开代理对；`maxChars` 夹到 ≥1 |
| B-09 | 翻译结果无请求归属（T07 Q19） | ✅ 已修（2026-11-14） | `AssistantController._reqSeq`，过期请求丢弃 |
| B-10 | 磁盘缓存 TTL 不生效（T07 Q21） | ✅ 已修（2026-11-14） | 信封 `{v,at,e}`，读时校验 age |
| B-11 | 缓存索引读改写未串行（T07 Q22） | ✅ 已修（2026-11-14） | `SerialQueue` 串起写/清 |
| B-12 | 图片笔记「加入笔记」按钮缺失 | ✅ 已有（2026-11-15 核实） | `img_viewer.dart` 的 `onAddNote` + 宿主三处接线 |
| B-32 | 表格弹窗复制为空 | ✅ 已修（2026-11-30 验证：`rich_html_test.dart`、`epub_table_standalone_test.dart`；目标集 27 项通过） | `layoutTableStandalone` 不产 `TableItem`；复制改为从原始 `TableData` 生成 CF_HTML 和 TSV，并在富文本写入失败时退回纯文本 |
| B-33 | 正文复制表格时单元格数据重复出现 | ✅ 已修（2026-11-30 验证：`rich_html_test.dart`；目标集 27 项通过） | 选区中表格单元格 `TextItem` 原先又经普通文本通道输出；现在跳过 `isTableCell`，由 `<table>` 通道唯一输出 |
| B-34 | 表格高亮/笔迹在正文、弹窗或重排后错位 | ✅ 已修（2026-12-01 用户实测打回后重修，见 R64；验证：139 passed / 0 failed，真 widget 截图 table-modal-actual-dark.png 只含表格） | 打回的四点：弹窗未真裁切（InteractiveViewer child 是整页且 -crop 平移做了两次）→ 改为 crop 尺寸 ClipRect 包裹、矩阵只缩放；Pin 反向切回模态 + 全局点外自动关 → Pin 改单向只留 Close；表头底色不对 → 绘制补传 LayoutColors；字号按钮无反应 → step 后 entry.markNeedsBuild()。另删 build 热路径 VIEW 日志、CACHE 诊断加 NC_TRACE_INK 门控 |

### 3.2 🔴 待修（有明确做法，等排期）

| 编号 | 事项 | 状态 | 现状 / 做法 |
|---|---|---|---|
| B-13 | **判定简化**：图片命中 5 套判据并存 | 🔴 待修（**派给 GPT**） | `_imgHitsAt`(:9795) / `_singleHitAt`(:9886) / `_imgHitsAtWithPdf`(:10044) / `captureHitAt`(:7529 旧) / `hitImageAt`(:9154 旧)。做法：收敛成一个 `hitAt() → Hit{layer, owner}`，层序照 pdfcraft `page_cursor.rs:44` |
| B-14 | **PDF 手柄随机不出现**（单页模式概率大） | ✅ 已修（2026-12-02 真机复现并验证） | 两条独立根因：①`goToPage` 在 pdfrx 的 `_viewSize` 尚未上报时抛 `Null check operator`（栈：`_calcMatrixForPage`←`_goToPage`←`_goPdfPane`←`_openNotesBookIfNeeded`），异常把后面的「选中+喂选区」整段掐断 ⟹ 只剩跳页；修法：`_goPdfPane` 加 `_pdfViewSizes[slot] == null` continue。②单页档 `layoutPages` 的 cacheKey 带页号 ⟹ 跳页=新布局 ⟹ pdfrx 重排丢掉原生手柄控件但**保留选区范围**（日志 `APPLY-LATE has=true` 且无手柄；同页不重排所以同页正常）；修法：重排那一帧后重喂同一选区（与「假手柄点一下把选区喂过去」同一招法），不新增自绘手柄（自绘会导致双重手柄，已撤回）。 |
| B-15 | **跨页拖图（含触控）** | 🔴 待修（**派给 GPT**） | `paged_capture_layer.dart` 里 `crossPage` 零命中；`_imageMovedRect` 只在单页内平移；`_MoveImageStep.pages` 只含一页；`PointerDeviceKind.touch` 零引用。**先定交互**：拖到页边是否自动翻页？触控怎么起手？ |
| B-16 | **PDF 换主题过渡**（纸先变、界面后变） | 🔴 待修（**派给 GPT**） | 规格见 `ai/TO-GPT-20261114.md` §4.5：等纸换完 → 界面 120–180ms 渐变 → **禁止**全屏遮罩（用户否过） |
| B-17 | **PDF 暗夜：原生 PDF 秒变黑白 + 扫描件反色，设置里给开关** | 🔴 待修（用户 2026-11-15 定） | ①原生 PDF 照 pdfcraft 的渲染期换色思路（只映射文字/线稿，图片不动）；②扫描件走 **paper-tone 曲线**（近白→纸色、近黑→字色、中间调不动）；③**反色 / 压暗图片 二选一，进设置**。现状：扫描件已会自动压暗图片，但**翻页过快时遮罩会忘记加**（这是本条的子 bug） |
| B-18 | **右键菜单**（含「只删笔记、保留图片显示」） | 🔴 待修 | 规格见 `docs/TODO-context-menu.md`：两个菜单项都要**一步撤销**，不许退回"两下才能撤销" |

### 3.3 🟡 待复现（动手前必须先要现象）

| 编号 | 事项 | 状态 | 需要什么 |
|---|---|---|---|
| B-19 | EPUB 笔记列表高亮不对 | ✅ 已修（2026-12-02 用户确认修完） | 是"选中不高亮"/"高亮错行"/"高亮不消失"？探针打 `_notesSelId` 与行 build 比对 |
| B-20 | 弹窗笔迹/工具行为不一致 | ✅ 已修（2026-12-01 验证：source-page table crop/ink测试、img_ink_map测试；注释浮窗按用户决定不提供笔/橡皮） | 表格 modal 与 Pin 直接复用正文 page identity/crop；注释引用浮窗 `inkCtl:null`；图片预览仍使用 `paperRect` 映射；目标集108通过 |
| B-21 | 红梦 EPUB 图片位置错乱 | ✅ 已修（2026-12-02 用户确认修完） | 哪页哪图、偏多少？日志找 `OPEN page=… natural=… box=… zoom=…` |

### 3.4 🔧 进行中

| 编号 | 事项 | 状态 | 进度 |
|---|---|---|---|
| B-27 | **PDF 横向连续视图** | ✅ 已修（2026-11-15 验证：真机 `NC_MODE=singleScrollHorizontal` 打开 real-countries.pdf，恢复到第 13 页并横向排布） | 新档位 `ReaderViewMode.singleScrollHorizontal`（只对 PDF 出现在菜单）；`horizontalPdfLayout()` 横排 + `scrollHorizontallyByMouseWheel`；换轴时丢掉旧轴的 `docAnchor`（纵轴 y≈12000 在横轴文档里会落到页底 ⟹ 打开显示封面） |
| B-28 | **EPUB 横向连续视图** | ⏸ 暂缓 | 要自己给 `PagedScrollStage` 加横轴（150–250 行，动滚动链）。**回 WebView 后白送**，所以先不做 |
| B-22 | **批注气球收尾**（选中放大 / 三档侧位设置 / 新划词出空框） | 🔧 进行中（用户：不着急） | 几何+渲染+就地编辑+每格每层已完成；缺选中放大、侧位设置项、新划词入口 |
| B-23 | **架构实验**（`exp/arch`：状态分层 + 9 层路由 + 单击语义） | 🔧 进行中 | 合成页验证通过（10 条测试）；`PageSource` 适配器已写，7 条测试 6 过 1 挂；未接真实引擎 |

| B-29 | **位置状态单存储**（六套数组变 `ReadingState` 的投影） | ✅ 已修（2026-11-15 验证：真机 EPUB 翻页 `[turn] cur=7 → JUMP row=8 page=8` 正常，无异常；`STATE-MISMATCH=0`；全量 1999 过） | `_slots` 是唯一存储，`_paneZoomMul/_scaleFollowsFit/_pdfPages/_epubPages/_pdfDocAnchor/_epubAnchorY` 改为 `_SlotList` 投影视图 ⟹ 72 处写点一行未改；双书真机验过两格各自翻页/缩放互不影响 |

| B-30 | **点笔记/书签跳转总差一页半页** | ✅ 已修（2026-12-02 用户确认修完） | 根因：存的是「页号 + 纸上矩形」，两者都是**某一次排版的产物**；重排只做 `page*newCount/oldCount` 比例换算（近似）。改法：用已落盘的 `PagedTextHit(itemIndex, charOffset)` 当锚点，跳转时在当前排版里**重新定位**（= epub.js 的 CFI / Readium 的 Locator）。已加 `reader/paged/text_anchor.dart` + 7 条测试，跳转路径接入并打 `JUMP-ANCHOR` 日志 |

| B-31 | **EPUB 书内注释/脚注链接跳转错乱（差一页半页）** | ✅ 已修（2026-12-02 用户确认修完） | 根因：`epub_document.dart` 的锚点表是 `Map<String,int>` = **anchorId → 块下标**，只到"块"粒度，不记块内字符位置。行内锚点（脚注号、图注）因此被记成"该段开头"；段落跨页时跳到**上一页**。`epub_layout.dart:1552` 用 `blockPages[b]` 当锚点页也是同一个近似。修法三步：① 解析器记 `(block, charOffsetInBlock)`；② 排版后用 `pagedLines` 的 `start/end`（块内字符区间）换算成行 → 页 + 纸内 Y；③ `linkPage/linkTop` 与 `text_anchor.dart` 都改用这个精确锚点 |

### 3.5 已定性为「不做 / 换人做」

| 编号 | 事项 | 结论 |
|---|---|---|
| B-24 | 扫描件暗夜用 pdfcraft 方案 | ❌ 它只映射文字/线稿，扫描件整页是图 ⟹ 它也不行。改走 B-17 的 paper-tone |
| B-25 | 笔迹平滑设置项 | ❌ **废弃**（用户 2026-11-15：已在另一个项目开发笔迹功能） |
| B-26 | EPUB 书签跳歪 / 分页状态层（`page:int` → `Locator`） | ⏸ **暂缓**（用户：等换组件或优化后再做） |

---

## 4. 登记模板（复制粘贴）

```markdown
| B-xx | <一句话现象> | 🔴 待修 | <代码位置 / 日志证据 / 复现步骤> |
```

修好后改成：

```markdown
| B-xx | <一句话现象> | ✅ 已修（YYYY-MM-DD 验证：<命令/日志/测试名>） | <改法一句话 + 稳定 commit> |
```
