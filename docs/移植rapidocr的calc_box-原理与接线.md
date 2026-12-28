# 移植 rapidocr 的 calc_box：原理、移植、以及为什么直接接线会变差

日期：2026-11-27 ｜ 状态：**算法已移植，接线方式待改（只改位置会恶化）**

## 一、为什么 408 不抽风（原理）

`rapidocr/cal_rec_boxes/main.py` 的 `calc_box` + `adjust_box_overlap`：

```python
avg_col_width = (bbox_x1 - bbox_x0) / line_txt_len

for col_idx in line_cols:
    center_x = (col_idx + 0.5) * avg_col_width        # ← 中心由「自己的帧号」独立决定
    char_x0 = max(center_x - avg_char_width/2, 0) + x0
    char_x1 = min(center_x + avg_char_width/2, width) + x0

# 相邻框重叠时各退一半
for i in range(len-1):
    if cur.right > nxt.left:
        d = cur.right - nxt.left
        cur.right -= d/2;  nxt.left += d - d/2
```

**关键在「中心独立」**：每个字的中心只取决于它自己的 CTC 帧号，不依赖前一个字的推进；
宽度统一，可能不准，但**位置不会累积**。

我们原来的做法是「整行宽度按字体比例均分」——中心也由累加得出。真值字距一旦不均匀
（同一行实测 `它→意` 35.59pt、`请→将` 11.84pt，3 倍差），误差就从行首累积到行尾
（实测累积到 12.63pt），到下一个词边界才归零。

## 二、移植（已完成）

`flutter_ocr/lib/ocr/word_cells.dart` 里的 `frameCenterCells`：

- `avg_col_width = 1000 / line_txt_len`（千分比口径）
- `line_txt_len = T * wh_ratio / max_wh_ratio`（官方口径，不是 T）
- `avg_char_width`：多字词的「首尾帧距 / (字数-1)」的平均，无多字词时退回 `avg_col_width`
- 每字 `center = (frames[i]+0.5) * avg_col_width`，`left/right = center ∓ avg_char_width/2`
- 相邻重叠各退一半

配套的 `wordRunsFromFrames`（官方 `get_word_info` 切词：字符类型切换 or 帧差 > 5）也已移植。

## 三、直接接线为什么变差

只把 `frameCenterCells` 的**中心**喂给 `layoutSpan` 的 `xBu`（位置），没改宽度：

```
接线前    中位0.12  p90 3.06  >3pt 10.2%  >5pt 6.6%   [CJK 0.10 | LATIN 0.70 | PUNCT 1.46]
帧中心法  中位0.11  p90 8.64  >3pt 24.3%  >5pt 16.0%  [CJK 0.09 | LATIN 2.45 | PUNCT 3.38]
```

**中位略好，p90 恶化 2.8 倍。**

### 原因：位置和宽度被我们分在了两个文件

| 项 | 在哪 |
|---|---|
| 每字位置 `xBu` | `layout.dart` 的 `layoutSpan` |
| 每字宽度 `advance/left/right` | `positioned_fonts.dart` |

帧中心法要求「位置独立 + 宽度统一」**一起用**。只改位置，宽度仍是「整格推进」，
于是位置跳、宽度不跳，框互相挤压。

## 四、正确的接线方式（下一步）

把 `frameCenterCells` 的结果**喂给 `positioned_fonts` 的 bounds**，而不是 `layoutSpan` 的 `xBu`：

```dart
// 在 positioned_fonts.dart 里，当 span 有 frames 时：
final cells = frameCenterCells(frames: ..., cps: ..., lineTxtLen: ...);
// left  = cells[i][0] 相对 1000 → 换算成 advance 单位
// right = cells[i][1]
// advance 保持「格子宽」，只改字形轮廓的 left/right
```

这和现有的 `contoursFromFrames` / `ink_bounds` 是同一条通道（字形轮廓），
不碰位置累加逻辑，风险更低。

## 五、离线验证的困境

想在 Python 里先验证，但**原生 PDF 排版复杂**（代码块、多列、缩进），
按 `top` 聚行不可靠：41 个真值行 vs 33 个 dump 行，文本相似度全部 < 0.6，行匹配失败。

**结论：这条路的验证只能靠产品产出物 + 真值按字符序列对齐**（不依赖行匹配）。

## 六、这一轮的净结果

| 项 | 状态 |
|---|---|
| `frameCenterCells`（帧中心法）| ✅ 已移植，`word_cells.dart` |
| `wordRunsFromFrames`（官方切词）| ✅ 已移植 |
| 接线到写层 | ❌ 只改位置会恶化，已回退 |
| 正确接法 | 改 `positioned_fonts` 的 bounds，待做 |
| 代码状态 | 干净，459 测试全过 |
