# 脚注 / 上标实现方案（含未采用的后备方案）

日期：2026-11-27。对应 `docs/RESEARCH-SUPERSCRIPT.md` 的落地部分。

## 已实现（当前行为）

### 方案 A：Unicode 字形替换（纯数字/字母）

`<sup>2</sup>` 的**显示文本**换成 `²`（U+00B2），`<sub>2</sub>` 换成 `₂`（U+2082）。
映射表在 `epub_layout.dart` 的 `_kSupChars` / `_kSubChars`，覆盖：

- 数字 `0-9`；
- `+ - = ( )`；
- 上标 `n i`；下标 `a e o x h k l m n p s t`。

**不变量：一个 UTF-16 code unit 换一个**，所以 `TextItem.text.length` 不变，
块内锚点 / `blockFragments.start` / 选区几何全部不受影响。

### 方案 A 的退化：全有或全无

`<sup>[1]</sup>` 里方括号**没有** Unicode 上标字形（`⁅`U+2045/`⁆`U+2046 语义对但
字体几乎不支持），逐字符替换会得到「`[` 正常 + `¹` 上标 + `]` 正常」的怪样。
所以 `_substituteSupSub` 先整串扫一遍：**只要有一个字符没有对应字形，整串都不替换**，
退回「按 `EbookTypo.footnoteShrink` 决定是否缩到 0.72 倍」。

### 读者开关：`footnoteShrink`

设置 → 「脚注/上标标记缩小显示」：

| 值 | 行为 |
|---|---|
| `true`（默认） | sup/sub 的 run 缩到 0.72 倍，像上标那样小一号 |
| `false` | 与正文同字号、同基线，完全正常显示 |

开关存在 `EbookTypo.footnoteShrink`，经 `_BlockSpec.supScale` 落到每个 `TextItem`
（必须进 spec：`TextItem` 只持有 spec，池化重建 painter 时拿不到 typo）。

## 未采用的后备方案（留档）

### 方案 C：双层绘制，真基线抬升

**目标**：`[1]` 这类混合字符也能真正抬起，且**字符索引完全不变**。

```
主 TextPainter：  ... 一句话 [1] ，后面 ...   ← [1] 位置照常占位，但画成透明
第二层 TextPainter： [1] 画在 (box.left, box.top - 0.35 × fontSize)
```

实现要点：

1. 排版时对 sup/sub run 记下 `(startOffset, endOffset)`；
2. `_buildPainter` 里把这些 run 的 `color` 设成透明（**文字仍参与布局与断行**）；
3. 绘制时用 `painter.getBoxesForSelection(...)` 拿到每个字符的真实 box；
4. 用第二个 `TextPainter`（同样的 runs、字号 0.72）画在 `box.topLeft - (0, shift)`。

**优点**：视觉与浏览器 `vertical-align: super` 一致；文本内容、长度、索引全不变。
**代价**：约 150 行；要保证两层在换行/跨页时同步（第二层必须按主文本的 box 定位，
不能自己断行）。

### 方案 D：整串 WidgetSpan

一个 `WidgetSpan` 替掉整个 sup run。`InlineSpan.toPlainText(includePlaceholders: true)`
会把它算成 **1 个 U+FFFC**，而原 run 可能是 3 个字符 ⟹ 长度变化 ⟹ 锚点整体漂移。
要保索引就得逐字符 placeholder + 偏移映射，复杂度最高。**不推荐**。

### 方案 B：`⁅` `⁆` 补方括号

把 `[` `]` 也映射到 U+2045 / U+2046。**未实测字体覆盖**；若字体缺字形会显示豆腐块。
要做之前先写探针：排一串 `⁅⁆` 与 `[]`，比较宽度与是否 `.notdef`。

## 相关文件

- `app/lib/legacy/epub_engine/epub_layout.dart`：`_kSupChars` / `_kSubChars` /
  `_substituteSupSub` / `_BlockSpec.supScale` / `_buildPainter` 的字形替换
- `app/lib/legacy/epub_engine/epub_document.dart`：`TextRun.sup/sub`、`_mergeAdjacent` 比较
- `app/lib/reader/settings/global_settings.dart`：`footnoteShrink`
- `app/test/epub_sup_unicode_test.dart`：字形替换与长度不变量
- `app/test/epub_run_merge_test.dart`：sup/sub/colorArgb 不被合并吃掉