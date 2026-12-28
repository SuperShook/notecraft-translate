# EPUB → PDF 交互/摘录看齐：待办与审计记录（2026-12-21）

> 状态说明：双书第三批（R87，12:46 构建）与 EPUB 第一批（R88，13:10 构建）之后没有新的运行日志（最新日志停在 02:23:48）。不能仅凭测试通过宣布双书或 EPUB 已验收；先按既有看齐文档重排完整清单，再逐项验证。

## 一、既有看齐文档（必须先逐项复核当前代码，不能照抄旧状态）

- `docs/DESIGN-epub-pdf-parity-full.md`：全模块比对；9 项交互必须对齐（一屏档平移容器、惯性无吸附、边界夹取、滚轮、捏合、中键平移、手势门控、双击缩放、缩放上下限）；另有显示类与搜索产品决定。
- `docs/ACCEPT-epub-pdf-parity.md`：惯性/滚轮/捏合/平移门控/视觉的可测验收标准（文档日期 2026-12-03，逐项是否已改需以当前代码与日志重核）。
- `docs/PDFRX-VS-EPUB-SELECTION.md`：选择链路具体差异（P0-1 全局点+当帧纸矩形口径；P0-2 全页几何命中/8 单位容差；P1 拖动中实时上报、边缘自动滚动；P2 dragStartBehavior.down、单一手势 owner）。
- `docs/DESIGN-viewport-parity.md`、`docs/EPUBJS-VS-PDFRX.md`、`docs/HANDOFF-paged-epub.md`：视口体感、架构对照与已知实现约束。

## 二、已改但待实机验收（R88，第一批 EPUB 摘录对齐）

- P1-1 EPUB 落成后保留新笔记选中态/锚点/手柄，只清新建片段。
- P1-2 跨页选区携带来源格/栏；跨页预览/待选按格栏过滤；Ctrl 跨页追加到当前 EPUB 笔记。
- P1-A `pagedMarkWithSegments` 保留 `bookKey`；包含剪枝比较 item 身份，避免不同 item 同偏移误删。
- P2-5 EPUB 点击已有标记传实际落纸坐标，按点击段激活。
- P2-6 富文本复制按页汇总全部片段矩形并用真实来源格；正常选区 `ReaderSelection.pane` 用实际 pane。
- 惰性手柄来源格/栏接入（仅量纸/缩放/pane 部分，见下项仍未修）。

## 三、审计发现但仍未修（`epub-excerpt-parity`，2026-12-21）

1. **P1-3 惰性多段手柄**：`_pagedPendingEnds` 仍取全体第一段 from/最后一段 to；`_onPagedLazyEdgeChanged` 仍 `clear()..add(单段)`，拖一段会丢其他段；需要按段身份传惰性片段并在库层只替换被拖段，同时保留来源格/栏。
2. **P1-4 追加去重的正文/端点**：`pagedTrimSegmentAgainstOwn` 仍只按 page+charOffset 比较（未按 item 身份），部分重叠时按矩形比例裁而正文/from/to 仍为原段；需要按保留区间重建实际文本、端点和几何（不改 item/blockIndex/blockFragments 契约）。
3. **P2-7 采样/起拖差异**：EPUB 只在起手时采样 Ctrl，PDF 在手势中可锁存；EPUB 空白直接拖会从最近文字起选区，PDF 规则不同。需先实机对照具体场景，只改 EPUB 判据，保留截图抓手/图片/触控滚动。
4. **P1-B 编辑未入撤销栈（PDF/EPUB 共用）**：新建有一步撤销，但 EPUB 追加/手柄写回/改样式、PDF `_commitMarkEdit` 直接改表未 push；需一次完成编辑手势/样式按钮/追加手势各入栈一步，拖动预览不入栈。
5. **P1-C 删除撤销不完整（共用）**：删除先从 `_marksTable` 删除标记，后 `_applyNotes` 只快照/恢复 NotesTree；撤销只恢复笔记行、标记不回来。需删除前同时抓该书的 marks + NotesTree 做一次 composite。
6. **PDF 跨页手柄落成也需实机核对**：审计指出 `_commitMarkEdit` 只消费当前页一个 range，跨页预览与最终写回是否一致未验证；不能把 PDF 当成绝对正确的标准照抄。

## 四、下一步顺序（待用户确认/日志）

1. 先用最新构建补一轮双书运行日志，确认 R87 双书第三批没有回归；不再提前宣布“双书收尾”。
2. 对照上述看齐文档逐项核实当前状态，建立一份按文档编号的 PASS/FAIL/PENDING 表（含验收日志值）。
3. 按“交互视口 → 选择口径/多段 → 撤销删除”的顺序修；每批先复现再改、验证、构建、更新 R/L 台账。

## 五、2026-12-22 续作记录

- **双书收尾日志核对**：22:13 构建后的 `notecraft.log`（22:20:05–22:21:30 实机会话）中 `ERROR / WARN / STATE-MISMATCH / load pane failed` 均为 0；有 `OPEN-FILE-MENU`、`PICK-SECOND`、`DUAL-KEEP-DONE` 正常记录。
- **双书选书列表**：按用户最新要求恢复为列出全部 `_notebookBooks`（不剔除已打开/左格当前书），双书可直接把同一本书装进右格；`dual_book_third_batch_test.dart` 已更新断言。
- **EPUB 已落地（待实机验收）**：
  - **P1-3**：惰性多段手柄按片段处理（`pendingSegments` / `onLazySegmentEdgeChanged`）；拖哪段只替换 `_pagedFragments[segmentIndex]`，保留其他段与来源格/栏；`paged_lazy_selection_test.dart` 26 号真实手势测试通过。
  - **P1-4**：`pagedTrimSegmentAgainstOwn` 按 item 身份相剪，重建保留块的正文/端点/几何；`epub_excerpt_parity_test.dart` 覆盖同 item 前缀/中间挖空与不同 item 不误删。
  - **P1-B**：`_commitMarkEdit` 默认入撤销栈一步；改样式、EPUB 同页/跨页追加各自入栈；PDF Ctrl 追加用 `_appendUndoBefore` 在松手/收尾合并为一步，中间增量不入栈。
  - **P1-C**：删除笔记前快照 marks，`_applyNotes` 用 CompositeStep 合并 marks + NotesTree；一次撤销两边都恢复。
- **仍待办**：P2-7 采样/空白起拖差异（需先实机对照）；PDF 跨页手柄落成核对；按 `DESIGN-epub-pdf-parity-full.md` / `ACCEPT-epub-pdf-parity.md` 建立当前逐项 PASS/FAIL/PENDING 表并补视口交互差距。
- **验证**：相关 74 项测试通过；全量 `flutter test --no-pub` **2379 通过 / 8 失败**（仍是既有无关 8 项）；`analyze` 无 error；Release **22:59:35 EXIT=0**（尚未有该构建的实机日志）。

## 六、2026-12-23 重新全方位比对（新审计文档）

- 新文档：`docs/AUDIT-epub-vs-pdfrx-20261223.md`（区分旧文档已过时结论与当前代码事实，列出 PASS / FIXED / 仍不同 D1–D12）。
- 本批修完并构建（R97/L107）：Ctrl+滚轮公式对齐 pdfrx（`1.2^(-(dx+dy)/120)`）、连续档 Shift 换轴、连续档 IV 用 `ClampingScrollPhysics`、边缘自动滚边带/dt 对齐、逐格/栏焦点捏合预览 + 触控板捏合 + 焦点缩放落位。
- 本批仍待实机确认：焦点捏合/触控板捏合、惯性曲线、Shift 滚轮。仍未决：D1 拖动中宿主选区同步；D2/D11 空白起选与 8pt 命中；D3 PDF 三击选段；D4 单屏滚轮翻页差异；D5 PDF 自由拖选自动滚；D6 PDF 跨页手柄写回；D7 单屏 Shift+滚轮；D8 捏合边界约束；D9/D12 指针门控/触摸对照；D10 EPUB 搜索。
- 验证：全量 2382 通过 / 8 既有失败；analyze 无 error；Release 00:48:42 EXIT=0（尚无最新构建实机日志）。


### 2026-12-23 收尾：R98–R103 均已落地并独立验收 PASS
- R98 panAllowedAt 统一/触摸空白门控；R99 一屏档迁 fork IV；R100 原生 IV 捏合预览并删自绘层；R101 修复页顶缩小捏合矩阵残留（验收 fail→修复复核 pass）；R102 触摸/笔/鼠标长按选词；R103 右键过滤+表格弹窗开通长按。
- 最终 Release：2026-12-23 13:51:18 EXIT=0，app.so 14,140,376 bytes；全量 2391 通过 / 7 既有失败（另有 live_google_probe 外网 TLS 偶发，网络通时通过）。
- 未完成/待裁定（非本批视口范围或产品决定）：D1 宿主拖动中选区状态同步；D2/D11 命中容差/空白规则残余（选区几何受保护）；D3 三击整段（EPUB 既有、PDF 无）；D4 EPUB 单屏到边翻页（PDF 侧无）；D5/D6/D7 PDF 侧自由拖选自动滚、跨页手柄写回核对；D10 EPUB 搜索；以及真实触屏/笔/触控板实机日志验收。

> 2026-12-26 合并交接：见 `ai/HANDOFF-20261226-epub-merge.md` 与 `ai/STATE-20261226.md`；后续看齐 PDF 剩余项交合并后窗口（T09）。
