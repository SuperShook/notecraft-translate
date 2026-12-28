# 批 1 规格：EPUB 的上下间距（margin-top/bottom + padding-top/bottom）

> 用户 2026-12-11：先给验收办法，再动代码。用一本 CSS 假书验收。

## 1. 本次只做四件事

| 属性 | 接受的值 | 落到哪 |
|---|---|---|
| `margin-top` | `px` / `pt` / `em` / `rem` | 块**上方**的垂直留白 |
| `margin-bottom` | 同上 | 块**下方**的垂直留白 |
| `padding-top` | 同上 | 暂时与 margin-top 同效（见 §5） |
| `padding-bottom` | 同上 | 暂时与 margin-bottom 同效 |

**不做**：`%`、`auto`、负值、`float`、`border-*`（批 2）、`vertical-align`（单独排）。

## 2. 实现方式（只改三处）

```
epub_css.dart      CssBox{marginTop,marginBottom,paddingTop,paddingBottom} + 解析
epub_document.dart Block.box（copyWith / withCss 全量拷贝，R48 教训）
epub_layout.dart   块循环顶部一处：
                     cursor += pendingBottom + topSpacing(本块)
                     pendingBottom = bottomSpacing(本块)
```

**为什么用 `pendingBottom`**：块循环有 6 个分支各自 `cursor += …; continue;`。逐分支加
等于 6 处判据（台账 §A 明令禁止）。把上一块的下边距留到下一块开头吃，等价且只一处。

**已知偏差**：分页发生在块边界时，`margin-bottom` 会先被 `newPage()` 吃掉。写进测试注释。

## 3. 验收（三层，前两层是硬门槛）

### ① 自动测试 `app/test/epub_box_css_test.dart`

同一份 `ChapterContent` 排两遍：A 组无 CSS、B 组带 CSS，比对第二段的 `y` 差值。

| 断言 | 期望 |
|---|---|
| `.mt{margin-top:2em}` | `yB - yA ≈ 2 × bodySize`（±0.5） |
| `.mb{margin-bottom:2em}` 写在**第一段** | 第二段 `yB - yA ≈ 2 × bodySize` |
| `.pt{padding-top:2em}` | 同 margin-top |
| `.sh{margin:1em 0 3em 0}` | 上 1em、下 3em（两次独立测） |
| 无 CSS 的块 | `yB - yA = 0` |

**用差值不用绝对值**：绝对值依赖 `typo.paragraphGap`，改主题就变；差值只反映新增 CSS。

### ② 现有护栏不得回归

`flutter test test/epub_reflow_css_test.dart`、`test/epub_table_bg_probe_test.dart` 必须仍全绿。

### ③ 真机：你那本 CSS 假书

建议一章里放：

```html
<style>
  .a{margin-top:3em}   .b{margin-bottom:3em}
  .c{margin:2em 0 4em 0}   .d{padding-top:2em}
  p{border:1px dashed #999}   /* 批 2 才认，现在应无效果 */
</style>
<p>对照段落（无样式）</p>
<p class="a">margin-top 3em</p>
<p class="b">margin-bottom 3em</p>
<p class="c">简写 上2em 下4em</p>
<p class="d">padding-top 2em</p>
<p>收尾段落（无样式）</p>
```

判据：相邻段空白**明显不同**；无样式段落的间距**不变**。

### ④ 台账

同一提交里追加一条 `Rxx`（症状 → 根因 → 改法 → 验证 → commit）。

## 4. 通用性

`CssBox` 放在 CSS 解析层，**不依赖 EPUB**。将来 DOCX 的段前段后间距映射到同一个
`CssBox`，排版层不用改。

## 5. 诚实边界

- `padding` 现在**当间距用**，不画盒子；批 2 做 `border-*` 时 padding 要改成「内缩 + 外扩」，
  **那时会再改一次**。
- 负 margin、`%`、`auto` 一律不认。
- 页数会变（间距进去必然变），自愈靠 `blockIndex`，不受页数变化影响。