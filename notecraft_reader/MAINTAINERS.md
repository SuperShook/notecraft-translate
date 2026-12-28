# notecraft-reader · 维护卡（阅读器模块）

> 给以后接手阅读器维护/修 bug 的窗口看。只写阅读器自己的东西；通用规则见 `H:\DSH workspace\notecraft\MAINTAINERS.md` 与 `packages/README.md`。更新：2026-12-18。

## 1. 职责 / 不该塞进来
- **拥有**：独立阅读器窗口（产物 `notecraft.exe`，入口 `app/lib/hybrid_main.dart`）——EPUB 自绘分页排版、PDF 阅读（vendored pdfrx）、双书（2 格 + 格内再拆 2 = 4 视图）与视图/槽位状态、选区/手柄/标记/墨迹/摘录、注释气球与浮窗、阅读设置（GlobalSettings）、阅读器自有存档与撤销栈。
- **不塞进来**：书架/书库/导入副本管理（入口 `notecraft` 仓库）；共享资产服务/AssetRef 最终 schema（foundation 未定型）；通用 UI 令牌/控件实现（notecraft_ui）；OCR/翻译管线；freespace 画布/笔迹内核；第二套文件选择、剪贴板、拖放、日志实现（接共享层只走适配）。

## 2. 主入口 / 关键文件 / 外部依赖
- 入口：`app/lib/hybrid_main.dart`（构建 `-t lib/hybrid_main.dart`；**不要**用 `lib/main.dart`，那是主体/旧入口）。产物 `app/build/windows/x64/runner/Release/notecraft.exe`。
- 视图/状态：`app/lib/reader/hybrid/view_tree.dart`、`view_snapshot.dart`、`reader/view/view_mode.dart`、`reader/state/reading_state.dart`、`reading_state_bridge.dart`、`view_transition.dart`。
- 排版/渲染/选区：`app/lib/reader/paged/**`（`paged_stage.dart`、`paged_text_selection.dart`、`paged_mark_projection.dart`、`paged_ink_layer.dart`、`paged_capture_layer.dart` 等）。
- 外壳/主题/设置：`reader/shell/shell_chrome.dart`、`reader/shell/bottom_bar.dart`、`reader/menu/reader_menu.dart`、`reader/settings/global_settings.dart`、`reader/paged/` 的 `LayoutColors`（纸/墨色）；host 的 `Chrome/_c/_palette`。
- 存储/日志/撤销/剪贴板：`PrefsNotesKv`（notes/marks/ink/viewstate，键 `notecraft.*`）、`app/lib/app/log.dart`、`reader/history/{global_undo,document_undo,undoable_step}.dart`、`reader/clipboard/rich_html.dart`、`reader/table_standalone.dart`、`platform/clipboard_html_io.dart`。
- 书源：`app/lib/engines/book_model.dart`（DemoBook：localPath/localBytes/asset）、`engines/book_locator.dart`、`engines/pdf_source.dart`、`reader/book_input.dart`。
- 依赖：Flutter 3.50.2 / Dart 3.14.2（`H:/dev/flutter350`）；**vendored** `app/vendor/pdfrx` + `app/vendor/pdfrx_engine` 3.7.0（15 条补丁，见 `docs/VENDOR-PDFRX-PATCHES.md`，升级需重放）；`webview_flutter_windows`（旧连续 EPUB 路径）、`file_selector`、`desktop_drop`、`window_manager`、`shared_preferences`、`win32`、`archive/xml/html`；`packages/notecraft_core` 本地包（当前未 import）。

## 3. 构建 / 测试 / 日志验证 & 本机注意
- 分析：`cd app && H:/dev/flutter350/bin/flutter analyze --no-pub lib`（目标 0 error；warning/info 为存量）。
- 测试：`cd app && H:/dev/flutter350/bin/flutter test <files>`（回归集见 §6；日志重定向到文件看尾部）。
- 构建：**先结束占用 Release 的 notecraft.exe**（`taskkill //F //IM notecraft.exe`）→ `touch` 改过的 `lib/**.dart`（Flutter 按 mtime 判断）→ `H:/dev/flutter350/bin/flutter build windows --release -t lib/hybrid_main.dart > build.log 2>&1` → 看 EXIT=0、`Release/data/app.so` 大小/时间。**禁止 `flutter clean`**；不要 `git checkout` 脏树；不要用 `start-desktop.bat` / `flutter run`。
- 日志：`app/build/windows/x64/runner/Release/logs/notecraft.log` 与 `.1..5`（2MB 轮转；`HANDLE-PAINT` 刷屏时约 20–25 秒轮完一轮，先按时间窗收集再 grep）。常用标记：`PANE-STATE`、`PANE-SAVE`、`STATE-LOAD`、`STATE-MISMATCH`、`BOX-KEY-MISMATCH`、`SETNATIVE`、`APPLY`、`GHOST-PAN END`、`EDGE-WRITEBACK`、`ACTIVATE seg=`、`[dual] ENTER|EXIT|LOAD|EXIT-STATE`、`[ERROR]`/`[flutter]`。
- 注意：英文/中文日志都走同一文件；widget 测试不要写真实系统剪贴板（会 flaky）；用户实际用的就是 Release exe，构建完直接生效。

## 4. 不可破坏的契约 / 已知限制
- **一个滚动视图一份 ReadingState**：槽 `slot = readerViewSlotIndexOf(pane,col) = pane*2+col`；`_slots[4]` 是唯一位置存储（`_pdfPages/_epubPages/_paneZoomMul/_scaleFollowsFit/_pdfDocAnchor/_pdfPageAnchor/_epubAnchorY` 只是 `_SlotList` 投影）；`_paneModes[4]`、`_pagedJumpTokens[4]`。操作 A 视图不得改 B 的 page/zoom/anchor/token。
- 视窗树 `_splitter`（ViewSplitter 可嵌套）是结构真值；`_mode`/`_dualBook`/`_paneInnerMode` 派生。根 2 格（双书或单书拆分），格内可再拆 2。
- 存档按书：默认共享模式按**栏 0/1**（`GlobalSettings.sameBookSeparatePositions=false`）；该开关打开才按槽 0..3。旧键 `notecraft.viewstate.v1.<safeKey>` + `rs` 必须仍可读；`GlobalSettings.storageKey = 'nc.global.settings'` 键名不可改。
- 书源所有权：同书两格共享同一实例；换格/独立开新源时**只 dispose 没有别的持有者的旧实例**（不能释放仍在 `_epubBook/_pdf` 或另一格使用的实例）；退出双书保留格按**实例 identical** 判断是否接管主字段（不是 bookKey 相同就跳过）——22:17 白页教训。
- PDF 选中是**单原生选区**状态机（`_pagedSelectedMark/_pagedSelectedSeg/_pdfFeedPane/_pdfFeedingRange/_pdfFeedToken/_pdfDragPointer`）：**不要同一范围同时喂两格 viewer**（两个原生选区 → 手柄退不掉）。EPUB 手柄自绘（`PagedMarkHandlesPainter/GhostHandlesPainter` 读共享 `_pagedSelectedMark`），所以两格天然同步；PDF 同书两格的另一格不要喂原生选区（已撤回扇出；正确做法见 §6 已知未完成）。
- `reader/paged/**` 的 item/blockIndex/blockFragments 自愈契约、标记投影、墨迹/选区/手柄几何、CaptureBox 坐标不得随手改；`vendor/pdfrx` 补丁清单在 `docs/VENDOR-PDFRX-PATCHES.md`。
- 撤销：焦点在可编辑控件时 Ctrl+Z 必须 `KeyEventResult.ignored` 交还控件；滚动/翻页/选区不入栈；改名/摘录只提交一步。
- 日志：`Log.instance.info/warn/error` 签名与关键字被大量源码守卫/验收测试依赖；保留 2MB 轮转 `.1..5`、批量落盘与 `Log.writeStartupFailure` 面包屑；不引入第二套日志初始化。
- 剪贴板：CF_HTML 头（StartHTML/EndHTML/StartFragment/EndFragment）、表格 HTML+TSV 双写、失败退化纯文本；保留纯序列化可单测路径。
- 独立运行：没有 foundation/platform 时阅读器必须能单独启动（localPath/localBytes/asset 本地回退；自带 file_selector/desktop_drop/日志/设置）。

## 5. 与入口共享层怎么接
- 入口维护：`notecraft_foundation`（AssetStore/AssetRef 解析、原子文件、模块路径、CF_HTML、RotatingLogFile）、`notecraft_platform`（FileDialogGateway/ClipboardGateway）、`notecraft_ui`（NoteTokens/主题/通用控件）。
- 阅读器只加适配层：`book_model/book_locator` 加可选 `assetId`/resolver → 只读 `resolve(assetId)`（path 优先、bytes 可选，status=missing/permission/damaged）→ 原样交给现有 `_openPdfSource/_openEpubSourceFor`（单书/双书共用）；日志换 `RotatingLogFile` 后端（保留 `Log.instance` 调用）；文件选择/剪贴板/拖放注册到 platform 网关；外壳颜色经 `Chrome`/`NoteTokens` 适配，纸色/墨色/笔记颜色仍由 `LayoutColors`/`GlobalSettings` 决定，不随皮肤变。
- 接入时点：先完成/验收——双书与视图剩余项 + 批注框（气球，单书/双书分开验收）+ 同书 PDF 手柄方案定案；之后先做只读 AssetRef 解析 + 日志后端 + 文件选择/拖放/剪贴板适配。**不要**并行大改 `hybrid_main.dart`，不碰 `reader/paged/**`、`vendor/pdfrx/**`、双书槽位/视图路由、`LayoutColors`/笔记颜色语义。

## 6. 以后修 bug 先看哪些文件 / 测试
- 先读：`AGENTS.md`、`docs/RULES-reader-state.md`、`docs/READER-BUG-LEDGER.md`（R57–R76）、`docs/POSTMORTEM-view-model.md`、`docs/DESIGN-view-windows.md`、`docs/VENDOR-PDFRX-PATCHES.md`、`ai/STATE-20261210.md`。
- 看代码入口：`hybrid_main.dart`（`_slots`、`_paneBooks`、`_pdfOf/_epubOf`、`_activeColOf`、`_viewMode`、`_setMode`、`_toggleDualBook`、`_loadBookIntoPane`、`_pdfSetNativeRange`/`_pdfFeedRetry`、`_pdfCommitSegmentRange`、`_activatePagedSegment`、`_captureBoxesFor`、`_flushViewState`/`_applyStoredStateToPane`/`_loadViewState`）；视图树 `reader/hybrid/view_tree.dart`；渲染/选区 `reader/paged/**`。
- 必跑回归（改 `hybrid_main.dart` 后至少）：`flutter test test/view_transition_test.dart test/view_snapshot_test.dart test/reader_view_slots_test.dart test/dual_book_view_mode_test.dart test/dual_book_stamp_test.dart test/dual_book_archive_switch_test.dart test/reader_state_sync_test.dart test/reading_state_isolation_test.dart test/split_resize_zoom_test.dart test/paged_mark_edit_test.dart test/paged_stage_selection_test.dart test/paged_split_pages_test.dart test/epub_table_standalone_test.dart test/global_settings_test.dart`。
- 日志先看：`Release/logs/notecraft.log*` 的 `[ERROR]`、`STATE-MISMATCH`、`BOX-KEY-MISMATCH`、`SETNATIVE…giveup`、`[dual] EXIT-STATE`、`GHOST-PAN END` 后有无落账、`PANE-STATE`。
- 已知未完成（交接）：① 批注框（气球）仍不正常，待重做并单独验收（双书另行验收）；② 同书两格 PDF 手柄：需保持「单一原生选区所有者（操作格）」，另一同书格用自绘假手柄（`PagedMarkGhostHandlesPainter` 传 `activeSeg:-1` + 现有 ghost 点击/拖动路径）——方案待用户选 A/B，**不要**再扇出喂两格 viewer；③ `_relayoutEpubForFontSize` 按书/按槽；④ 剩余主书判据（`_dismissSelection`/`_onToolbarDismiss`、气球层已改按活动格、`_pdfCommit/…` 已按 owner pane）；⑤ 双书换左格书时 `_book`/主字段同步；⑥ 单书拆分 fit 口径；⑦ 书源释放审计；⑧ 文字选中统一等 EPUB 研究窗口收口。
