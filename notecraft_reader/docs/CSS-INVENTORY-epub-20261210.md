# EPUB 常用 CSS 清单 + 我们缺什么（2026-12-10）

## 0. 数据来源

扫了仓库内真实书 `app/assets/books/real-fogg.epub`（136 文件，2 个 CSS），统计全部声明：

```
margin-right(391) margin-bottom(391) margin-top(391) text-align(390) margin-left(390)
font-size(330) text-indent(324) line-height(258) vertical-align(67)
padding-top(66) padding-bottom(66) padding-left(66) padding-right(66)
width(45) float(29) border-*-width(17~19) border-radius(17) border-style(17)
border-color(17) background-color(9) height(6) font-family(5) color(5)
text-decoration(5) margin(2) padding(1) background(1) page-break-before(1)
```

**32 种属性。最常用的四个（margin-right/top/bottom 各 391 次）我们都不支持。**

## 1. 我们现在支持的（`epub_css.dart` 实测 29 个）

```
color background background-color line-height letter-spacing font-size font-family
font-weight font-style text-decoration text-decoration-line text-align text-align-last
text-indent margin margin-left padding padding-left display
break-before page-break-before break-after page-break-after
（以及 center/right/end/left/start/justify 这些关键字）
```

## 2. 分类清单：常用 EPUB CSS 与我们状态

### A. 文字（我们基本齐）

| 属性 | 书中频次 | 我们 | 备注 |
|---|---|---|---|
| `font-size` | 330 | ✅ | |
| `font-family` | 5 | ✅ | |
| `font-weight` / `font-style` | — | ✅ | |
| `line-height` | 258 | ✅ | |
| `letter-spacing` | — | ✅ | |
| `word-spacing` | — | ❌ | `TextStyle.wordSpacing` 直接支持，**最容易补** |
| `text-align` | 390 | ✅ | |
| `text-indent` | 324 | ✅ | |
| `text-decoration` | 5 | ✅ | |
| `text-transform` | — | ❌ | 大写/小型大写，`TextStyle` 无直接支持，要自己转字符 |
| `vertical-align` | **67** | ❌ | **上下标靠它**；`TextStyle` 无 baseline shift（详见角标那份分析） |
| `white-space` | — | ❌ | `pre`/`nowrap` 影响断行 |
| `word-break` / `overflow-wrap` | — | ❌ | 中文断行与 URL 断行 |
| `hyphens` | — | ❌ | 连字符断词 |

### B. 盒模型（缺口最大）

| 属性 | 书中频次 | 我们 |
|---|---|---|
| `margin` / `margin-left` | 2 / 390 | ✅ |
| **`margin-right` / `margin-top` / `margin-bottom`** | **391 / 391 / 391** | ❌ **最常用却缺** |
| `padding` / `padding-left` | 1 / 66 | ✅ |
| **`padding-right` / `padding-top` / `padding-bottom`** | **66 / 66 / 66** | ❌ |
| **`width` / `height` / `min-*` / `max-*`** | 45 / 6 | ❌ | 图片与表格块会用到 |
| `box-sizing` | — | ❌ | 与 width 配套 |

### C. 边框与背景（缺口大，但**我们自己画**，能兑现）

| 属性 | 书中频次 | 我们 |
|---|---|---|
| `background-color` / `background` | 9 / 1 | ✅ |
| **`border-width` / `border-style` / `border-color`** | 17~19 | ❌ | 已能画 `bgArgb` 底色，加边框成本低 |
| **`border-radius`** | 17 | ❌ | `canvas.drawRRect` 现成 |
| `border-collapse` / `border-spacing` | — | ❌ | 表格 |

### D. 布局（**需要布局引擎，不是属性问题**）

| 属性 | 书中频次 | 我们 | 说明 |
|---|---|---|---|
| **`float`** | **29** | ❌ | 图文环绕。`TextPainter` 排不了，必须自己算行宽 |
| `clear` | — | ❌ | 同上 |
| `display: flex/grid/table` | — | ❌ | 需要独立布局 |
| `position: absolute/relative` | — | ❌ | 需要定位上下文 |
| `columns`（多栏） | — | ❌ | 与分页冲突，慎做 |

### E. 分页（我们已有专用语义）

| 属性 | 我们 | 备注 |
|---|---|---|
| `page-break-before/after`、`break-*` | ✅ | 已映射到分页 |
| `orphans` / `widows` | ❌ | 寡行保护我们已有代码，但没有读这两个属性 |
| `page-break-inside: avoid` | ❌ | 表格/图片不该被拆页 |

### F. 列表与表格

| 属性 | 我们 |
|---|---|
| `list-style-type` / `list-style-position` | ❌ |
| `caption-side` / `vertical-align`（表格单元格） | ❌ | 已有 `TableItem`，但样式面很窄 |

### G. 中文/日文排版（**完全空白**）

| 能力 | 我们 | hyper_render |
|---|---|---|
| 行头/行末禁则（`」』），、。` 不出现在行首） | **0 命中** | `kinsoku_processor.dart` 360 行，JIS X 4051 |
| Ruby 注音（`<ruby><rt>`） | **0 命中** | `render_ruby.dart` + `RubyNode` |
| 标点挤压 / 两端对齐微调 | ❌ | 未确认 |

## 3. 从 hyper_render 能抄到什么（具体到文件）

| 想抄的 | 它的位置 | 怎么用 |
|---|---|---|
| 样式表解析 | `hyper_render/lib/src/plugins/default_css_parser.dart`（300 行，用 `csslib`） | **直接照搬思路**：我们也可以引入 `css_parser` 包，把 `<style>` 解析成规则表 |
| 选择器特异性 | `hyper_render_core/lib/src/style/css_rule_index.dart`（227 行） | 按「最具体成分」建索引，比线性匹配快；**可整段移植** |
| 属性 → 计算样式 | `hyper_render_core/lib/src/style/resolver.dart`（**4483 行**，约 200 属性） | **不整体引入**；抄它的**属性清单、默认值、继承规则**，映射到我们自己的 `_BlockSpec`/`TextRun` |
| 中文禁则 | `hyper_render_core/lib/src/core/kinsoku_processor.dart`（360 行） | **可整段移植**（两张字符表 + 判定） |
| Ruby | `hyper_render_core/lib/src/core/render_ruby.dart` | 参考布局算法；我们可先用「小字 + 上移」简化实现 |
| 表格布局 | `hyper_render_core/lib/src/core/render_table.dart` | 参考列宽分配算法 |
| **布局引擎** | `render_hyper_box_layout.dart`（3432 行） | **不要抄**。它是虚拟化滚动引擎，我们是页表 + `blockFragments`（自愈契约） |
| 渲染/绘制 | `render_hyper_box_paint.dart` | 参考边框/背景/圆角画法（我们已有 canvas 绘制层） |

## 4. 以后接别的文档格式，这套有用吗

**有用，而且比现在更有价值。**

| 将来要接的格式 | 需要什么 | 这套 CSS 引擎的价值 |
|---|---|---|
| **DOCX** | 段落/字符属性、表格、图片环绕 | OOXML 的段落属性与 CSS 高度同构（字号/行距/缩进/对齐/边框/底纹）⟹ 把 OOXML 映射到同一套「计算样式」是可行的 |
| **HTML / 网页存档** | 完整 CSS | 直接需要 |
| **Markdown** | 少量样式 | 通过主题即可 |
| **TXT** | 纯文本 + 少量排版规则 | 不需要 |
| **PDF** | 已经是固定版面 | 不需要 |

**所以：把「CSS 解析 + 级联 + 计算样式」做成我们自己的一个独立层（`doc_style`），而不是塞进 `epub_layout`，将来 DOCX/HTML 都能复用。** 这是唯一值得为“以后”做的设计。

## 5. flutter-packages（alihassan143/flutter-packages）评估

实际是一个 melos monorepo（Apache-2.0），`packages/` 下 7 个包：

| 包 | 用途 | 对我们 |
|---|---|---|
| `htmltopdfwidgets` | HTML/Markdown → PDF | 无关（我们是渲染，不是导出 PDF） |
| `htmltopdf_syncfusion` | 同上，Syncfusion 后端 | 无关（且 Syncfusion 商用要授权） |
| `docx_creator` | 生成 DOCX | 将来“导出笔记为 Word”时可用 |
| **`docx_file_viewer`** | **用 Flutter widget 渲染 DOCX** | **将来接 DOCX 时值得评估** |
| `native_pdf_engine` | 原生 PDF 引擎封装 | 我们已有 pdfrx |
| `native_video_toolkit` | 视频压缩/合并 | 无关 |
| `docx_creator_showcase` | 示例 | 无关 |

**结论：现在不用，将来接 DOCX 时看 `docx_file_viewer`。** 它和 hyper_render 是同一类思路（把文档转成 Flutter widget 树渲染），但**同样没有分页/锚点**，不能替换我们的排版。

## 6. 建议的补样式顺序（按「书里用得最多 + 我们能兑现」排）

| 优先 | 属性 | 理由 | 工作量 |
|---|---|---|---|
| 1 | `margin-right/top/bottom` | 书里各 391 次，最常用 | 小：`_BlockSpec` 已按块给 margin |
| 2 | `padding-right/top/bottom` | 各 66 次 | 小 |
| 3 | `border-width/style/color` + `border-radius` | 17~19 次，自己画 | 中：绘制层要加边框 |
| 4 | `word-spacing` | `TextStyle` 直支持 | 极小 |
| 5 | `vertical-align`（角标） | 67 次 | 中：见角标那两份方案 |
| 6 | `width/height`（图片/表格块） | 45/6 次 | 中 |
| 7 | 中文禁则 | 中文书的根基 | 中：可移植 360 行 |
| 8 | `float` | 29 次 | **大**：要自己算行宽，需单独立项 |