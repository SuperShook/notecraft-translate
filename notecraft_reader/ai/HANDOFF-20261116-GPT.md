# 交接给 GPT：自研 EPUB 引擎的窘境 / 2026-11-16 全部改动

> 作者：deepseek-harness（本窗口）
> 基线：`main @ bc791c7`
> **你（GPT）可以自由重写/优化 `app/lib/legacy/epub_engine/**`** —— 见 §5 的授权与边界。

---

## 0. 一句话

用户要的是：**不用 WebView，但要有 WebView 级的阅读体验；EPUB 与 PDF 在体感上几乎没有差别。**
现在**唯一卡住**的是：**EPUB 书内注释/脚注链接跳转，页内落点始终偏上、偏移量不固定**。
今天为此改了 10 个提交，**仍然没修好**。§3 把所有证据和尝试摊开，你可以从中挑一条重新走。

---

## 1. 今天新完成的东西（都已在 main，均有测试）

### 1.1 位置状态层统一（PDF / EPUB 同一套）

| 提交 | 内容 |
|---|---|
| `74c2807` | 新增 `app/lib/reader/state/reading_state.dart`：`ReadingState{page, anchorY(EPUB), docAnchor(PDF), zoom, followsFit}` + `BookReadingState{槽→位置}`；`sanitized()` 收在解码处；坏存档不抛。18 条测试 |
| `6a0f432` | 双写：存档写新键 `rs`，读档**优先 `rs`**，旧键（scales/follows/pdfPages/pdfDoc/epubAnchorY）全部保留 ⟹ 老版本仍能读 |
| `74c5dee` | 读点统一走 `_stateOfSlot()` + `_pageAt/_zoomAt/_followsFitAt`；**修 EPUB 副格页内 Y 丢失**（原来只灌主格两个槽） |
| `2fded0c` | **六套数组变成 `ReadingState` 的投影视图**（`_SlotList<T> extends ListBase<T>`）：存储只有一处，**72 处写点一行未改** |
| `cb3af94` | 修上一版回归（`_stateOfSlot` 曾"有记录就读记录"⟹ 读到旧缩放值，症状「EPUB 缩放不动」） |
| `6290112` | **读档按格式选键**：`pdfPages` 只在 PDF 书时解、`epubPages` 只在 EPUB 书时解。修「打开 PDF 永远回到第 1 页」（老存档里 PDF 书的 `epubPages` 全是 0，后解会覆盖正确页号） |

真机证据：`STATE-MISMATCH = 0`；存档 `rs["0"]={p:5, ay:419.87}` 与旧键一致；关窗重开回第 6 页。

### 1.2 PDF 横向连续视图（第七档）

| 提交 | 内容 |
|---|---|
| `410e4ff` | `ReaderViewMode.singleScrollHorizontal`；`horizontalPdfLayout()` 接进既有 `layoutPages`；`scrollHorizontallyByMouseWheel`；`_setMode` 里 `controller.invalidate()`；**换轴丢旧轴锚点**（纵轴 y≈12000 拿到横轴文档会落到页底） |
| `7ff6798` | 底部横向滚动条 `HorizontalScrollRail` |
| `e74174c` | 竖条**逐字节回滚**到 `ea477b6`（我一度把它改坏），横条改为**照抄竖条**的常量与手感 |
| `7233b44` | 删掉重复的那条竖条（`_readerBody` 与 `_pdfDualPane` 各挂一条）；横条做「隐形悬停带 + 标签在带内」 |
| `209e691` | 横条 34px→26px、轨道带 14→6、3px 轨道、浮在纸上（不再占正文、无独立色带） |
| `aa6d998` / `f6f8fa6` | 页码牌与滑块同轴；宽度随位数自适应（`FractionalTranslation(-0.5)` 按自身宽度居中） |

**已知限制**：横向档按页号落位（不认 `docAnchor`），纵↔横来回切会丢精确页内位置。

### 1.3 其它

- `65eca22` 分页确定性探针 `LAYOUT-DONE`（实测 real-fogg.epub：`pages=786 paper=420x630 font=100.0 margin=26.0`）
- `1562df3` 新增 `docs/BUGS.md`（所有窗口必读的 BUG 总表）
- `a9e1c3f` 登记 B-31（EPUB 锚点跳转）
- 文档：`docs/INDEX.md`、`docs/EVAL-craft-libs.md`、`docs/EVAL-horizontal-continuous.md`、`docs/DESIGN-reading-state.md`

---

## 2. 当前测试基线（必须保持）

```bash
cd app
flutter analyze --no-fatal-warnings --no-fatal-infos lib test   # 0 error
flutter test                                                    # 2028 过 / 3 挂
```

**三条挂测是既有的，与本轮无关**（在 `HEAD` 上同样挂）：
`ai_presets_test`（TranslateSettings 往返）、`paged_in_host_test`（无 NoteTokens 外壳）、
`paged_page_view_test`（真 EPUB 也能画）。

---

## 3. 卡住的真问题：EPUB 书内注释链接跳转，页内落点偏上

### 3.1 症状（用户三次实测）

- **页号是对的**（能跳到"同一页"）；
- **页内位置始终偏上**；
- **偏移量不固定**（有的差一两行，有的差四行）；
- **程序在落点画的闪烁提示条也在目标行上方几行** ⟹ **算出来的 `top` 本身就是错的**，不是滚动换算；
- **同一本书用 Readest 打开跳转完全正常** ⟹ **书没问题**。

### 3.2 涉及的代码

```
解析：app/lib/legacy/epub_engine/epub_document.dart
       ctx.anchors[id] = 块下标；ctx.anchorChars[id] = 块内字符偏移
       （行内 <a id> 在 _collectInline.visit 里记录）
排版：app/lib/legacy/epub_engine/epub_layout.dart
       blockPages / blockTops（块级）、anchorPages / anchorTops（锚点级）、
       blockFragments（片段几何表）、anchorRecords（方案 A 的标记落点）
       _lineTopInItem()（把"item 内字符偏移"换成行顶）
       _topOfTextOnPage()（文字搜索兜底）
索引：app/lib/reader/epub_links.dart
       EpubJumpIndex.linkPage() → resolveEpubLinkPage()
       EpubJumpIndex.linkTop()
消费：app/lib/hybrid_main.dart
       `_onEpubLinkTap` 附近：linkPage → _epubJumpPaperY[pane] = top
                                    → _setEpubPage(target, keepPaperY: true)
舞台：app/lib/reader/paged/paged_stage.dart
       _jumpToCurrent() → EpubViewport.offsetFor(jumpPaperY)
换算：app/lib/reader/epub/epub_viewport.dart
       offsetFor(y) = rowOffset + pad + (y + contentOriginY) * zoom
```

**注意**：`_epubJumpPaperY` 的写（`[pane]`）与读（`jumpPaperY: _epubJumpPaperY[pane]`）
**都按"格"**，是自洽的。我曾误判成"应按下标槽"，被 `epub_table_standalone_test`
的源码守卫拦下（`1ea5b3c` → 已 revert `b3a3dff`）。**别再改这个索引口径。**

### 3.3 已经查明并修掉的三条（都是真 bug，但都没解决"偏上"）

| 提交 | 修了什么 | 证据 |
|---|---|---|
| `ae65023` | 锚点原本只到"块"粒度 ⟹ 行内脚注号被记成"段落开头"，跨页就跳上一页 | 加 `anchorChars`（块内字符偏移） |
| `07f13ab` | 片段字符起点用"累加 `cutPos`"算，会漏 `_trimLeadingSpace` 丢掉的字 ⟹ **每跨一页少算几个字** | 不变量测试抓到：`start=568` 处文字对不上；改成 `原始总长 − 当前剩余长` |
| `df3c3da` | `ctx.anchors` 记的是 **`_trimBlank` 之前**的块下标，而 `ChapterContent.blocks` 是裁剪后的 ⟹ 裁剪点之后**所有锚点整体错位一个块** | 加 `_trimBlankWithMap` + remap |

### 3.4 仍然失败的两条（**重点读这里**）

| 提交 | 想法 | 为什么不够 |
|---|---|---|
| `1703ea3` / `b4cbb90` | 排版期记 `(页, 块内字符起点, item 下标)` 成表；锚点按 `ch - start` 查表，再用 `getBoxesForSelection` 取行顶 | 仍是"两套字符空间"：解析器的字符计数 vs 排版文字（空白折叠、行内图片占位、列表标记、trim），**错位量随位置变化** |
| `c0985c6` | 页号查表；页内行改用"锚点后 10 个字"在该页 item 文字里搜索（从预期位置往后找） | 仍有偏；重复文本 + 空白差异会让它落到更早的行 |
| `bc791c7`（方案 A） | **锚点变成文字流里的零宽字符（U+200B）**，`TextRun.anchorId` 挂 id；排版时报 `(页, item, item 内字符偏移)` 进 `anchorRecords`，跳转直接查表 | **用户实测仍然偏上**。这是最接近 Rito 的方案，说明还有一环没接上——见 §3.5 |

### 3.5 方案 A 之后仍偏的可能原因（**给 GPT 的线索，按可疑度排序**）

1. **`_lineTopInItem` 取行顶的方式不对**
   现在用 `painter.getBoxesForSelection(TextSelection(baseOffset:a, extentOffset:a+1),
   boxHeightStyle: BoxHeightStyle.tight)`。
   - `tight` 给的是**字形框**，不是**行框**；
   - 若 `a` 落在行尾空白/零宽字符上，`getBoxesForSelection` 可能返回**空**或**下一行**的框；
   - 零宽字符（U+200B）很可能**根本不产生 box** ⟹ 落回 `null` ⟹ `anchorTops = item.y`（片段顶）⟹ 偏上，且偏多少取决于锚点在这一段里第几行 —— **与"距离不固定"完全吻合**。
   **这条最可疑**：零宽字符没有字形，`getBoxesForSelection` 对它的行为未定义。
   建议改成：用 `computeLineMetrics()` 逐行累加求"第 a 个字符所在行"的行顶，
   或者用 `getOffsetForCaret(TextPosition(offset: a))` 的 `dy`（它对零宽字符也有答案）。
2. **`anchorRecords` 的 `ch` 是"runs 长度累加"得到的，而 item.text 是 painter 的 `plainText`**
   两者在**行内图片占位**上可能不同（占位字符可能被替换/加宽）。
   建议：`_reportAnchors` 用 `painter.plainText.indexOf(kAnchorMark, cursor)` 来定 `ch`，
   而不是自己累加 runs 长度。
3. **零宽字符被 TextPainter 丢掉**（`plainText` 不含 U+200B）
   ⟹ 也可能整条链路失效。验证办法：断言 `item.text.contains(kAnchorMark) == true`。
4. **`_epubJumpPaperY` 与实际舞台之间还差一段**
   虽然闪烁条也偏（说明 `top` 错），但 `top` 修对后仍需确认：
   `offsetFor(y) = rowOffset + pad + (y + contentOriginY) * zoom` 里
   `contentOriginY` 是否被重复计入（`item.y` 已经是正文区坐标，`anchorTops` 也是）。

### 3.6 参考实现（用户认可的方向）

| 库 | 做法 | 关键文件 |
|---|---|---|
| **Rito**（Rust，**AGPL-3.0-only，不能链接**，只能抄思路） | 锚点挂在**排版树**节点上：`node_anchors: nodeId → anchorId`；跳转 `parent_y + fragment.rect().y` | `crates/rito-core/src/fragment_bridge.rs:81`、`runtime/fragment_backend.rs:349` |
| **Ferrous**（Dart，**MIT**，可抄代码） | **一页 = 一屏**，`PageSlice{html, startCharOffset, endCharOffset, pageIndex}`；书签存 `(chapterIndex, scrollFraction, sentenceStart/End)`。**它没有"页内偏移"这个概念** | `lib/core/utils/safe_screen_paginator.dart` |
| **Readest**（用户实测正常） | CFI → DOM Range → 浏览器 `scrollIntoView`，**页内位置由浏览器算** | — |

**结论**：两个成熟方案都**绕开**了"手算页内偏移"。我们的架构（固定 420×630 纸、多张叠在可滚动画布里）
**自己制造**了这个概念。要么把它做对（方案 A + 修 §3.5），要么放弃它（改成一页=一屏）。

---


### 3.7 补一条**反证**（别被 §3.5 带偏）

`test/epub_anchor_chars_test.dart` 里已有一条通过着的断言：

> 14 行的段落、锚点放在段尾，`anchorTops - item.y > 40`

**它通过了** ⟹ `_lineTopInItem` 对**普通文字**是能取到行顶的（不是永远退回片段顶）。
所以 §3.5 第 1 条（零宽字符没有字形框 ⟹ 返回空）**只能说"可能"，不能当结论**。

### 3.8 现在最可疑的一条：**页号可能差一页**（虽然用户早前说过"同一页"）

最后一次实测的数字：

```
ANCHOR-DBG p=9 start=266 ch=889 iy=0.0 lt=457.4 ins=623 iLen=675 frags=3
[link] JUMP from=133 to=73 top=457.4
```

- `iy=0.0` ⟹ 这个片段是**该页第一个 item**（续排片段从页顶开始）；
- `lt=457.4` ⟹ 锚点行在片段内 457pt 处；
- 纸高 630、上下边距各 46 ⟹ **正文区只有 538pt**。

**457.4 已经逼近正文区底部（538）**，只剩约 80pt ≈ 2 行。
如果真实锚点在**下一页的开头**，那么我们跳到的这一页就会"差一页"，而闪烁条画在
第 73 页靠底的位置 —— 视觉上正是"条子在目标上方若干行"。

**验证办法（不用真机）**：在 `epub_anchor_chars_test.dart` 加一条断言 ——
当锚点落在片段最后 10% 的位置时，`anchorRecords[id].page` 必须等于
"那个字符实际所在页"（用 `pages[i].plainText.contains(标记字符前后文字)` 逐页核对）。

## 4. 用户的明确要求与底线

1. **不做 WebView 方案**（用户明确否决 B 路线）。
2. **但体验要媲美 WebView**：EPUB 与 PDF **几乎没有体感差别**。
3. **授权**：`app/lib/legacy/epub_engine/**` **可以随意重写/优化**，不必保留现有结构。
4. **不许瞎改**：仓库里已有**源码守卫测试**（如 `epub_table_standalone_test` 断言
   `_epubJumpPaperY[pane] = top;` 必须存在），改动前先跑全量测试。
5. **一次语义改动 = 一个提交**；commit message 写「为什么 + 怎么验证 + `AI: gpt`」。
6. 真机验证在 Windows 由用户/同事做；你只能保证 analyze + test 绿。

---

## 5. 硬约束（会踩坑的地方）

```bash
# 构建（入口必须是 hybrid_main，不是 main.dart）
cd app && flutter build windows --release -t lib/hybrid_main.dart
# 产物 data/app.so ≈ 11 MB（8.6 MB = 走错入口，那是书架）
```

- **不要 `flutter clean`**；
- 改完 `lib/**/*.dart` 先 touch mtime 再构建，否则 Flutter 判定无需重编；
- **构建产物可能没被安装**：`build/windows/x64/runner/Release/data/app.so` 可能仍是旧的，
  需 `cp -f .dart_tool/flutter_build/*/app.so build/windows/x64/runner/Release/data/app.so`；
- 构建前先杀占用 Release 目录的 `notecraft` 进程（MSB3027）；
- 提交前必读：`AGENTS.md`、`docs/READER-BUG-LEDGER.md`（§A 高频误改模式）、`docs/BUGS.md`。

**源码守卫测试**（改了会红，先看它们再动手）：
`epub_table_standalone_test`（链接跳转的落点必须交给舞台）、`scroll_rail_test`（滚动条契约）、
`reader_view_mode_test`（七个视图档）、`balloon_*`（批注气球几何）。

---

## 6. 我建议你先做的第一条

**在方案 A 的地基上只改一处**（半天内可验证）：

```
把 _lineTopInItem() 里 getBoxesForSelection(BoxHeightStyle.tight)
换成 getOffsetForCaret(TextPosition(offset: a), Rect.zero).dy
（并用 computeLineMetrics() 校核）
```

理由：零宽字符（U+200B）**没有字形框**，`getBoxesForSelection` 对它的返回值大概率是空，
于是我们一直退回 `item.y`（片段顶）—— 这正是"偏上且距离随行号变化"的形状。

**验证方式**（不需要真机）：在 `test/epub_anchor_chars_test.dart` 里加一条断言：
构造一段 20 行的段落、锚点放在第 18 行，断言 `anchorTops - item.y > 15 * 行高`。
现在这条会失败（说明退回片段顶），修好后应通过。
