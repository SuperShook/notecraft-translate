# hyper_render 评估报告（针对 EPUB 样式适配）

- 对象：`hyper_render` 1.15.2 + `hyper_render_core` 1.15.2（2026-12-07 发布）
- 目的：判断能否用它提升我们 EPUB 的 CSS/样式支持
- 结论：**不能替换我们的排版，但有三块可以搬进来自用**（CSS 级联、禁则、ruby）

## 1. 它的架构（两个包）

| 包 | Dart 文件 | 职责 |
|---|---|---|
| `hyper_render` | 19 | 适配器（html / markdown / delta）、sanitizer、插件、`hyper_viewer` 组件 |
| `hyper_render_core` | 53 | 文档模型、CSS 解析与级联、**自研布局引擎**、绘制、选择、表格、ruby、公式 |

依赖：`html`、`csslib`、`markdown`、`highlight`、`flutter_svg`、`vector_math`、`flutter_highlight`（无原生插件）。

## 2. 它的 CSS 能力（关键）

| 层 | 文件 | 规模 |
|---|---|---|
| 样式表解析 | `hyper_render/lib/src/plugins/default_css_parser.dart` | 300 行，内部用 `css_parser`（即 `csslib`）→ `ParsedCssRule` |
| 规则索引/特异性 | `hyper_render_core/lib/src/style/css_rule_index.dart` | 227 行，按「最具体选择器成分」建索引，支持 ID / class / tag / `>` `+` `~` `[` |
| 属性解析与级联 | `hyper_render_core/lib/src/style/resolver.dart` | **4483 行**，`StyleResolver.resolveStyles(DocumentNode)` |

**支持的 CSS 属性约 200 个**（从 `resolver.dart` 的 `case` 提取），包含：

```
color background(-color/-image/-size/-repeat/-position) font-size/weight/style/family
text-decoration(-style/-color) line-height letter-spacing word-spacing text-align text-indent
vertical-align margin(-top/right/bottom/left) padding(...) border(-radius/-left/-top/-right/-bottom/-style/-color/-width)
width height min/max-* display position top/right/bottom/left box-sizing
float clear flex-* grid-* gap justify-*/align-* list-style-* white-space word-break overflow-wrap
text-overflow text-transform direction opacity box-shadow text-shadow filter backdrop-filter
animation-* transition aspect-ratio
```

## 3. 我们的 CSS 能力（对照）

`app/lib/legacy/epub_engine/epub_css.dart` 里实际 `case` 处理的属性共 **29 个**：

```
color background background-color line-height letter-spacing font-size font-family
font-weight font-style text-decoration text-decoration-line text-align text-align-last
text-indent margin margin-left padding padding-left display
break-before page-break-before break-after page-break-after
center right end left start justify
```

**缺口（我们有、它没有的不用管；它有明显更好的）**：

| 能力 | 我们 | 它 |
|---|---|---|
| 选择器特异性 | 未确认完整实现 | `css_rule_index.dart` 按最具体成分索引 |
| `vertical-align` | **没有** | 有（这也是角标问题的另一半） |
| `border-*` | **没有** | 有 |
| `padding-*`（除 left） | **没有** | 有 |
| `width/height/min/max` | **没有** | 有 |
| `white-space` / `word-break` / `overflow-wrap` | **没有** | 有 |
| `float` / `clear` / `flex` / `grid` | **没有** | 有（但依赖它自己的布局引擎） |
| **中文禁则（行头行末禁则）** | **完全没有**（全项目 0 命中） | `kinsoku_processor.dart` 360 行，按 JIS X 4051，`kinsokuStart` / `kinsokuEnd` 字符表 |
| **Ruby 注音** | **完全没有**（0 命中） | `render_ruby.dart` + 模型 `RubyNode` |

## 4. 能不能用它替换我们的排版 —— **不能**

| 理由 | 证据 |
|---|---|
| 它是滚动/虚拟化渲染器，没有页表 | 布局产出 `fragment`（`fragment.dart`），按视口分块；我们的 `blockFragments` + 页码是自愈契约 |
| 它基于 `RenderBox` 自研布局 | `render_hyper_box_layout.dart` 3432 行，自己的 block/inline/float 布局 |
| 换掉 = 放弃锚点体系 | `paged_mark_projection.resolveHit` 依赖 `blockFragments[blk] → (page,start,itemIndex)` |
| 它 `<sup>/<sub>` 没有实现 | sanitizer 白名单有，adapter 无处理（另案处理） |

## 5. 能搬进来的三块（按价值排序）

### ① CSS 级联引擎（价值最高）
- 现状：我们 29 个属性、手写 `switch`。
- 它：`csslib` 解析 + 特异性索引 + 200 属性映射。
- 接入方式：**不引入它的布局与渲染**，只借「解析 + 级联 + 属性表」这一层；我们的 `epub_css.dart` 从手写 `switch` 换成 `csslib` 的 AST + 一个属性映射表。
- 代价：属性表要自己写（不能直接用它，因为它映射到 `ComputedStyle`，我们要映射到 `_BlockSpec`/`TextRun`）。**但可以照抄它的属性清单和默认值**。
- 注意：`float/flex/grid` 即使解析出来我们也用不了（`TextPainter` 排不了），必须列为「解析但忽略」。

### ② 中文禁则（价值高，成本低）
- 我们完全没有：`kinsokuStart`（不能让行首出现的字符，如 」』），、。）与 `kinsokuEnd`。
- 它 360 行，核心是两张字符表 + 判定。
- **难点**：断行是 `TextPainter` 做的，我们不能直接干预；但可以在**排版前**对文本插入不可断点（word joiner U+2060）或把禁则字符与相邻字绑定为一个 run，从而影响断行结果。**这条要实验验证，不能空谈。**

### ③ Ruby 注音（价值中，视书源）
- 我们 0 支持；它 `render_ruby.dart` + `RubyNode`。
- 但我们先把 `<ruby>` 解析成 run 也是可行的（ruby 文本作为小字放在上方），不一定需要它的 widget 方案。

## 6. 不建议做的
- 引入 `hyper_render` 当我们的渲染器（会毁掉分页与自愈）。
- 用它修上下标（`<sup>` 未实现）。
- 现在就把 `float/flex/grid` 接进排版（需要它的布局引擎，等于重写）。

## 7. 建议的下一步（等你点头）
1. 写一份「我们 vs 它」的属性映射表（29 → 目标属性集），只挑 `TextPainter` + 我们自绘能兑现的属性；
2. 先做 ②（禁则）的实验：拿一段中文，验证插入 word joiner 能否让 `TextPainter` 遵守禁则；**这一步能证伪，成本最低**；
3. 再做 ① 的解析层替换，属性表分批加（先 `vertical-align`、`border-*`、`padding-*`、`white-space`，这几类我们现在完全没有）。