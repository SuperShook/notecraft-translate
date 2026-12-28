# 信箱：给远程 GPT 的常驻指令（**每次开工先读这一份**）

> 用户：「GPT 在远程公司电脑，别人手动键入指令；把信留在 GitHub 上，每次叫他读。」
> **规矩：只改本文件，不要新建散装 TO-GPT-*.md。**

仓库：`https://github.com/SuperShook/notecraft-reader`（分支 `main`）

---

## 1. 用户的要求（原文照录）

> 「EPUB 这方面我们都不做了，等着 GPT。我们先优化 PDF 的，后面等着组件复用就好了。」
> 「希望实现**无 WebView**，但能实现**媲美 WebView 的体验**。」
> 「我们这个自研 EPUB 阅读器**它可以随意处置、修改、优化**，就是想实现 **EPUB 和 PDF
> 几乎没有体感上的差别**。」
> 「还要实现**重排后笔记自愈**问题。」
> 「我甚至推荐它**重构一遍 EPUB 阅读器**，让我们留下的屎山消失掉。」
> 「基本样式不要改变就好。」

**请你（GPT）先给一份方案/初步报告，再动手。** 我们不预设路线，不限制你的发挥。

---

## 2. 现在的问题（按痛感排序，都是用户实测的）

1. **书内注释/脚注链接跳转：页号对，但页内落点始终偏上，偏移量不固定。**
   程序自己画的"落点闪烁条"也在目标行上方 ⟹ 算出来的 `top` 就错了；
   同一本书用 **Readest** 打开跳转正常 ⟹ 书没问题。
2. **重排后笔记自愈**：换字号/页边距/窗口后，已有笔记/书签能否仍指向原句。
   现在**没有自愈**，位置靠"页号 + 纸张矩形"，重排即失效。
3. **CSS 覆盖不足**：`app/lib/legacy/epub_engine/epub_css.dart` 只认 8 条声明
   （`display:none / font-weight / font-style / text-decoration / font-family(等宽) /
   page-break-before / text-align(center,right) / text-indent`）。
   `color`、`background-color`、`border`、`@font-face`、相对宽度、float、position 全部不认
   ⟹ 书里的绿框、彩色标题、图片相对大小、部分表格样式丢失。
4. **页模型的先天差异**：EPUB 的纸固定 `420×630`（`lib/engines/book_locator.dart`），
   多张纸纵向堆在可滚动画布里 ⟹ 有"页内 Y"这个概念；
   而成熟方案（见 §4）要么一页=一屏，要么由浏览器算位置，**都没有这个概念**。

已修的三个真 bug（供参考，别重复）：
- 锚点只记到"块"粒度 ⟹ 行内脚注号被记成段落开头；
- 片段字符起点用累加算，会漏 `_trimLeadingSpace` 丢掉的字 ⟹ 每跨页少算几个字；
- 锚点块下标是 `_trimBlank` **裁剪前**的，而 `blocks` 是裁剪后 ⟹ 整体错位一个块。

---

## 3. 失败过的方法（**别重复**）

| 做法 | 结果 |
|---|---|
| 把锚点记成"块 + 块内字符偏移"，排版后按 `ch - start` 推行 | 仍偏：解析器与排版是**两套字符空间**（空白折叠、行内图片占位、切片 trim） |
| 片段起点用 `fragStart += cutPos` 累加 | 每跨页少算几个字，误差累积 |
| 页内行改用"锚点附近文字"在该页 item 里搜 | 仍偏：重复文本会命中更早的行 |
| 锚点做成文字流里的**零宽字符**（`TextRun.anchorId` + `U+200B`），排版后记录 `(页, item, 字符下标)` | 仍偏。注意：有反证表明普通文字的行顶是能取到的（`test/epub_anchor_chars_test.dart` 里有一条通过的断言） |
| 用 `getBoxesForSelection(BoxHeightStyle.tight)` 取行顶 | 疑似对零宽/行尾空白不可靠，但**未证实** |
| 改 `_epubJumpPaperY[pane]` 为槽索引 | **错**：写与读都按"格"，自洽；被源码守卫测试拦下（`1ea5b3c` → revert `b3a3dff`）。**别再改这个口径** |

**已加的诊断**：点链接时日志会打
`[link] ANCHOR-DBG ...` 与 `[jump] JUMP row=… jumpPaperY=… originY=… zoom=… rowOff=… target=…`，
可以用来核对"算出来的位置"与"实际滚动位置"。

---

## 4. 参考过的库（**名字 + 地址**，请你自行判断，我们不预设结论）

| 库 | 地址 | 许可 | 我们核实过的事实 |
|---|---|---|---|
| **Rito** | https://github.com/Ringyuki/Rito | **AGPL-3.0-only** | Rust + **Stylo 0.19** + **Parley 0.11**；有 `rito_flutter` 包；`Host 不负责 Layout`；锚点挂在 fragment 树的 `node_anchors` 上（`crates/rito-core/src/runtime/fragment_backend.rs:349`）。**21 stars，PR 里还在修竖排命中/表格 rowspan/选区冲突，成熟度低；AGPL 不可闭源链接** |
| **Ferrous** | https://github.com/JuanSoFly/Ferrous | MIT | Dart；**不是自研排版**：`flutter_html` + `flutter_html_table`；分页 `safe_screen_paginator.dart`（803 行）**按屏幕高度切 HTML** ⟹ 一页=一屏、**没有页内偏移**；位置存 `(chapterIndex, scrollFraction, sentenceStart/End)` |
| **foliate-js** | https://github.com/johnfactotum/foliate-js | **MIT** | 已在我们仓库里：`app/assets/web/vendor/foliate/`（6,279 行 JS / 248 KB）；浏览器路线，用户**不接受 WebView**，仅供对照 |
| **epub.js** | https://github.com/futurepress/epub.js | BSD-2-Clause | CFI / Locations / continuous manager |
| **Readium CSS / kotlin-toolkit** | https://readium.org/css/ · https://github.com/readium/kotlin-toolkit | BSD-3 | `colWidth/colCount/pageGutter`；`PaginationListener.onPageChanged(pageIndex,totalPages,locator)` ⟹ **页状态由 Locator 驱动** |
| **Blitz** | https://github.com/DioxusLabs/blitz | **MIT + Apache-2.0** | 97,336 行 Rust；模块化 HTML/CSS 渲染（Stylo + Taffy + Parley + Vello）；**beta，无分页概念** |
| **stylo** | https://github.com/servo/stylo | **MPL-2.0** | Servo 的 CSS 引擎；crate `stylo 0.19`；MPL 是弱 copyleft（改过的文件要公开），**闭源可链接** |
| **parley / vello / taffy** | https://github.com/linebender/parley · https://github.com/linebender/vello · https://github.com/DioxusLabs/taffy | Apache-2.0 / MIT | 文本排版 / GPU 2D 渲染 / flex-grid 布局 |
| **Readest** | https://github.com/readest/readest | AGPL-3.0 | 用户实测"同一本书跳转正常"，可作**行为对照**（CFI + 浏览器定位） |

> WebView 路线（foliate-js）用户已否决，**只作对照，不要推荐。**

---

## 5. 其它约束

- 必须保住：`PagedMark`/`PagedLineBox` 的**逐行几何 + 字符区间**、选区/手柄、墨迹层、
  跨格式（PDF/EPUB）统一批注模型；PDF 侧共用 `ReadingState`（`app/lib/reader/state/reading_state.dart`）。
- 测试基线：`flutter analyze … lib test` 0 error；`flutter test` **2028 过 / 3 挂**
  （`ai_presets_test`、`paged_in_host_test`、`paged_page_view_test` 三条既有，`HEAD` 上同样挂，**别修**）。
- 构建：`cd app && flutter build windows --release -t lib/hybrid_main.dart`；
  产物 `data/app.so ≈ 11 MB`（8.6 MB = 走错入口）；**不要 `flutter clean`**；
  改完 dart 先 touch mtime；构建前杀 `notecraft` 进程；`Release/data/app.so` 可能是旧的，
  需要 `cp -f .dart_tool/flutter_build/*/app.so build/windows/x64/runner/Release/data/app.so`，
  **字节数常常一样，看 mtime 别看大小**。
- 源码守卫测试：`epub_table_standalone_test`、`scroll_rail_test`、`reader_view_mode_test`、`balloon_*`。
- 必读：`AGENTS.md` → `docs/BUGS.md` → `docs/READER-BUG-LEDGER.md`（§A 高频误改模式）。
- 详细历史（含所有失败尝试与日志证据）：`ai/HANDOFF-20261116-GPT.md`。
