# 拆分清单：hybrid_main.dart（25,278 行）

> 数据来源：脚本解析 43 个顶层声明 + `_HybridScreenState` 的 **840 个成员** + **68 个分区注释**。
> 各块的「行」是该分区注释之间的真实跨度，不是估的。

## 现状

```
hybrid_main.dart            25,278 行
  ├ HybridApp / DemoBook / Chrome / 各类枚举        约 1,000
  └ _HybridScreenState  1145..23778            **22,634 行 / 840 个成员**  ← 一头大象
  └ 40+ 个辅助类（_PdfMarkLayer / _MarkPainter / 各 Step …）   约 1,500
```

## 拆分原则（三条）

1. **先搬「不碰状态」的**：纯函数 / 枚举 / 已经自带测试的 → 零风险，先拿收益。
2. **再搬「只读状态」的**：纯展示组件（工具条 / 目录 / 菜单 / 对话框）→ 靠参数传入，低风险。
3. **最后搬「读写状态」的**：指针 / 选区 / 笔迹 / 截图 → 耦合最重，放最后，一次一块。

**每搬一块就跑一次全量测试 + 一个 commit。** 搬错立刻能回退到上一个绿点。

---

# 第 1 批：纯判据 / 枚举 / 已有测试（零风险，约 1,200 行）

| 新文件 | 内容 | 源行 | 行数 | 为什么先搬 |
|---|---|---|---|---|
| `reader/paged/paged_press_logic.dart` | `PagedPressTarget` / `PagedPressAction` / `PagedToolbarDismissAction` / `PagedEscapeAction` 四个枚举 + `pagedPressAction` / `pagedToolbarDismissAction` / `pagedEscapeAction` 三个纯函数 | 826-942 | ~250 | 已经是纯函数、`paged_lazy_selection_test` 27 条钉着 |
| `reader/view/view_mode.dart` | `ReaderViewMode` / `ReaderFitMode` / `pagedWithPanePage` / `pagedReplacePanes` / `pagedReplaceDoubles` / `readerViewSlotIndexOf` / 各类视图档换算 | 590-1016 | ~430 | 纯换算，已有 `reader_view` 相关测试 |
| `reader/state/dual_book_memo.dart` | `DualBookModeMemo` / `DualBookExit` | 969-1107 | ~140 | 已经是独立类，`dual_book_view_mode_test` 钉着 |
| `reader/notes/annotation_side.dart` | `AnnotationSide` / `AnnotationSideMode` / `sideFor` / `sideForIndex` / `annotationRailWidth` / `allocateAnnotationHeights` | `annotation_layout.dart` 已存在 | 0 | **已经抽出去了**，只需确认没有回头引用 |
| `reader/theme/reader_chrome.dart` | `Chrome` / `NotePalette` / `kReadingPaper*` / `kReadingInk*` | 314-508 | ~200 | 纯数据类 |
| `reader/store/book_kv.dart` | `PrefsNotesKv` / 键名迁移 / `.bak` `.broken` 容错 | 2587-2664 | ~77 | 已独立于 UI |

**合计约 1,200 行，风险 ≈ 0。**

---

# 第 2 批：只读状态的展示组件（低风险，约 4,500 行）

| 新文件 | 内容 | 源行 | 行数 | 备注 |
|---|---|---|---|---|
| `reader/shell/bottom_bar.dart` | 底栏（页号 / 跳转 / 状态条） | 23436-23541 | ~67 | 纯展示 |
| `reader/shell/tool_strip.dart` | 左侧竖工具栏 | 14276-14360 | ~85 | 纯展示（已有 `shell_chrome` 的同类） |
| `reader/shell/page_rail.dart` | 右缘页码轴 | 14276-14360 的一部分 | — | 已有 `PageScrollRail` |
| `reader/toc/toc_panel.dart` | 目录面板（EPUB + PDF 两套） | 20712-20990 | ~558 | 只读 `_toc*` |
| `reader/menu/reader_context_menu.dart` | 阅读区右键菜单（逻辑 + UI） | 609-702 + 18221-18587 | ~1,140 | 纯逻辑部分已在 609-702 |
| `reader/translate/translate_panel.dart` | 右侧助手侧栏（翻译） | 1264-1357 | ~248 | 已有 `lookup/` 模块 |
| `reader/translate/translate_cache.dart` | 翻译结果磁盘缓存 | 2009-2510 | ~606 | 纯 IO + 序列化 |
| `reader/settings/reader_settings_dialog.dart` | 设置弹窗（含批注侧位 / 页码标签 / GPU 换色开关等） | 18587-18620 + 18000-18996 | ~1,000 | 现在长在 `_showSettingsDialog` 里 |

**合计约 4,500 行。** 共同点：都是 `Widget`/纯逻辑，只读状态、不写状态（回调传出去）。

---

# 第 3 批：自成一体的子系统（中风险，约 11,000 行）

| 新文件 | 内容 | 源行 | 行数 | 风险点 |
|---|---|---|---|---|
| `reader/tools/capture_system.dart` | 矩形截图层 + 宿主侧 + 软件级截图四开关 | 5578-6337, 8710-8816, 16487-17276, 23216-23281 | ~1,900 | 与墨层、图片笔记共用指针 |
| `reader/tools/image_notes.dart` | 原生图片笔记 + 插图 + 剪贴板粘贴 + PDF 侧图片选择 + 双击看原图 | 9422-9876, 10311-12944 | ~3,300 | 与选区/指针强耦合 |
| `reader/notes/notes_tree_host.dart` | 笔记树（书根/目录/用户笔记/pin）+ 多选/焦点/键位 + 拖拽 | 2510-2587, 15102-16487 | ~1,920 | 与落盘层双向 |
| `reader/dual/dual_book_host.dart` | 双书装载 / 书名条 / 书单 / 按格一份的书与目录 | 3269-3568, 19565-20154, 21167-21224 | ~1,090 | 与 `_slots`、`_readingStates` 强耦合 |
| `reader/theme/gpu_theme.dart` | GPU 换色（两段） | 17276-18221, 22670-23151 | ~2,290 | 与 pdfrx 的 pixel filter 耦合 |
| `reader/anno/anno_host.dart` | 页外批注框 + 气球层 + 侧位判定 + 坐标对齐 | 1357-1449, 14376-14449, 18587-18620, 21110-21167 | ~725 | 刚改完，还在验 |

**合计约 11,000 行。**

---

# 第 4 批：最容易出事的三块（高风险，约 6,500 行，放最后）

| 新文件 | 内容 | 源行 | 行数 | 为什么最危险 |
|---|---|---|---|---|
| `reader/interaction/pointer_state.dart` | 指针状态（浮窗松手才弹 + PDF 多段判定）+ 自绘抓手 | 8345-8869 | ~1,580 | 微任务标志、顺序敏感（审计 P1-6/P1-7 就出在这） |
| `reader/interaction/selection_host.dart` | 选区浮窗 + 分页标记选中态 + 双书内栏指针分栏 | 6337-6941, 20154-20743 | ~2,000 | 与批注、笔记树、指针三方交汇 |
| `reader/ink/ink_host.dart` | 笔迹宿主 + 墨层 | 14009-14051, 23151-23322 | ~1,620 | 与截图、选区共用指针 |
| `reader/epub/epub_host.dart` | EPUB 滚轮判定 + 正文链接跳转 | 5113-5578, 9876-10311 | ~1,630 | 与视图档、双书交汇 |
| `reader/pdf/pdf_host.dart` | pdfrx 排版文本缓存 + 页面布局 + 页面摆放 | 7021-7403, 23978-24235 | ~630 | 与 pdfrx 生命周期绑定 |

---

# 剩下的东西

| 保留在 `hybrid_main.dart` | 行数 | 说明 |
|---|---|---|
| `_HybridScreenState` 的字段声明 + `initState` / `dispose` / `build` | ~1,500 | 这是装配点，本来该留 |
| 打开/装载流程 | ~600 | `_boot` / `_openFromPath` / 状态机 |
| 阅读状态记忆（`_slots` / `_readingStates` / `_syncSlot`） | ~350 | **核心状态，先不搬** |
| 视图模式 + 翻页 | ~1,000 | 与上面同一批 |
| 40+ 个辅助类 | ~1,500 | 逐批跟着它的使用方走 |

**预期终态**：`hybrid_main.dart` 从 **25,278** 降到约 **4,000 行**（装配 + 核心状态），
另有 25 个左右职责单一的模块。

---

# 我不建议做的事

1. **不改成 Provider / Riverpod / Bloc。** 那是换状态管理范式，不是拆分。风险远大于收益。
2. **不做 `part` / `part of`。** 那样还是同一个编译单元，只是看起来分开；
   正确做法是 `class _HybridScreenState` 拆成几个 mixin，或者把不变的状态收进一个小类再传参。
3. **不在拆分同时改行为。** 每批只搬不改，否则出问题分不清是搬错还是改错。

---

# 我给的建议顺序

```
第 1 批（1,200 行，零风险）      ← 立刻可做，建立节奏和信心
第 2 批（4,500 行，低风险）      ← 收益最大的一批（大象瘦 1/5）
第 3 批（11,000 行，中风险）     ← 一次一块，每块一 commit
第 4 批（6,500 行，高风险）      ← 等前 3 批稳了再说
```