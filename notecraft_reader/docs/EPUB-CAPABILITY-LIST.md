# EPUB 能力清单（2026-12-12 实测，含证据）

> 用户 2026-12-12：「你有好多东西都没做呢……给我列个清单」
> 规矩：每条都要能指到代码位置或测试。**没验证的不写「已实现」。**

## A. 已实现且有证据

| 能力 | 证据 |
|---|---|
| 段落首行缩进 `text-indent` | `epub_layout.dart` `_declaredIndent(block.indentSpec, …)`（约 2902 行） |
| 整段左缩进 `margin-left` / `padding-left` | `_placeText` 的 `indent:` 参数（约 2423 行） |
| **上下间距 `margin-top/bottom`、`padding-top/bottom`（本次新增）** | `epub_layout.dart` 块循环 `pendingBottom + boxTop`；测试 `epub_box_css_test.dart` 6/6 |
| **四边 margin/padding 解析（本次新增）** | `epub_css.dart` `CssBox` + `_sidesOfShorthand` |
| 引文块（`<blockquote>`）左竖条 | `epub_layout.dart:3128` `RuleItem(width: 2.5, tone: RuleTone.quoteBar)` |
| 引文逐层缩进 | `quoteDepth` → `_placeText` 的 `indent`（约 2884、3382 行） |
| 代码块：底色 + 圆角 + 1px 描边 + 左侧强调竖条 | `epub_layout.dart:1141-1175` |
| 表头底色、单元格行列号 | `TextItem.isTableHeader` / `cellRow` / `cellCol`（约 1141-1160） |
| 列表标记（·/数字） | `TextItem.marker`，绘制在 1103 行起 |
| 分隔线 `<hr>` | `RuleItem` + `RuleTone.rule` |
| 图片（含块级/行内、尺寸按 CSS `width`） | `ImageItem` / `_declaredWidth` / `imageBoxSize` |
| 字体族/字号/字重/斜体/颜色/字距/行高/对齐/下划线/删除线 | `CssDecl` 六个字段 + `TextItem` run 样式 |
| 块底色 `background-color` | `TextItem.bgArgb`，绘制在 1123-1229 |
| 上下标（Unicode 替换） | `_substituteSupSub`（台账 R46）— **有已知缺陷，见 C** |

## B. 只做了一半（数据有了，效果没有）

| 项 | 现状 | 缺什么 |
|---|---|---|
| **`border` / `border-radius`（装饰条）** | `CssBox.borderWidth/borderStyle/borderColorArgb/borderRadius` **已解析并进 Block** | **绘制层没做**：`paintLaidOutPage` 还不画。所以我那本验收书里 `border:1px solid #999` 看不到框 |
| `width` / `height` / `max-width` | 已解析进 `CssBox` | 只对图片生效；表格/文本块没接 |
| `padding-right` | 已解析 | 没有用于缩窄正文区（现在右边距不影响换行） |

## C. 完全没做（按真实书频次排）

| 项 | 书里频次（84 本统计） | 说明 |
|---|---|---|
| `vertical-align`（**角标真正抬起**） | 938 | `TextStyle` 没有 baseline shift；quill 用「每字符一个 WidgetSpan + Transform」，会改行高与页码。**没做** |
| `border` 逐边（`border-left` 单边竖线） | 70 | 现在只支持四边统一 |
| `white-space` / `word-wrap` | 各 70 | 不认 `pre` 之外的空白保留与长词断行 |
| `text-transform` / `hyphens` | 少 | 大小写与断词都不做 |
| `orphans` / `widows` / `page-break-inside: avoid` | 少 | 我们有自己的寡行保护，但不读这三个属性 |
| `list-style-type` | 少 | 列表标记只有一种 |
| **中文禁则**（行首不出现 `」）。，`） | — | 全项目 0 实现 |
| **Ruby 注音**（`<ruby><rt>`） | — | 全项目 0 实现 |
| `float`（图文环绕） | 406 | **用户 2026-12-11 明确不做**（怕碰锚点） |
| `flex` / `grid` / `position` / `transform` / `animation` | 84 本里 0 次 | 放弃，不做 |

## D. 我之前说过「没做」的其他事（与 CSS 无关）

| 项 | 状态 |
|---|---|
| EPUB 角标显示（`<sup>[1]</sup>` 退化成小字号） | 没做（方案已写，未实施） |
| 复制成真上标格式（CF_HTML） | 没做（台账 R47） |
| 图文环绕 `float` | 不做（你裁定） |
| TTS | 没开工（方案：系统语音 + BYOK + 插件） |
| Windows 屏幕尺寸适配 | 没做（`window_shell_io.dart:120` 写死 1440×900） |
| DPI 适配 | 没做 |
| 安卓适配 | 没做（只有 stub） |
| Flutter 触屏滚动/缩放 bug | 已报 `flutter/flutter#198160`，等上游；3.50.2 已备好待复测 |
| EPUB 笔迹 | **没定方案**（动态排版下墨迹如何跟随，未决策） |

## E. 你要的东西对应到哪一条

| 你说的 | 对应 | 状态 |
|---|---|---|
| 「章节缩进」 | `text-indent`（首行）＋ `margin-left`（整段） | **已实现**；如果你要的是「正文章节整体左右留白」，那是 `body { margin }`，`margin-left` 已生效、`margin-right` 未接 |
| 「装饰条」 | `border` / `border-left` | **解析有、绘制无**（B 表第 1 行） |
| 「引言块/特殊块」 | `<blockquote>` 左竖条 + 缩进 | **已实现**（A 表）；你那本书里没有 `<blockquote>` 所以看不到 |

## F. 下一步建议（按你的验收收益排）

1. **画边框**（B-1）：`TextItem` 加 4 个字段 + `copyWith` + 绘制在 `bgArgb` 旁边 → 装饰条立刻可见。
2. **`padding-right` 缩窄正文**：让右边距真正影响换行（现在是死值）。
3. **特性展示书**：一章里放 blockquote / 列表 / 代码块 / 表格 / hr / 图片，一次看全「已实现的都长什么样」。
4. 角标（`vertical-align`）单独排期，因为它会改行高。
