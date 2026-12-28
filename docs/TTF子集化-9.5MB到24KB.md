# TTF 子集化：9.53 MB → 24.4 KB

日期：2026-11-27 ｜ 依据：既有规矩「只嵌入文档里用到的字形」

## 一、为什么做

导出可见译文必须用**真字形**（合成字体的字形是实心矩形，可见时会画成黑块）。
而完整嵌入 `simhei.ttf` 的实测结果是 **9.53 MB/本**，原文件只有 4.6 KB。

**这条规矩文字层早就有**（README:103「字体程序满足 ≤100 字形/10KB」）：
文字层的合成字体「每个码位一个字形、整份文档只嵌一次」。
翻译这边要做的是**同一件事**，区别只是：文字层**造**矩形字形，这里**搬**母字体的真轮廓。

## 二、先试过但走不通的路

换更小的中文字体：系统里全是 9–18 MB（simhei 9.29 / simsun 17.47 / msyh 18.79），没有更小的。

## 三、实现

`flutter_ocr/lib/pdf/ttf_subset.dart`（499 行）：

```dart
TtfSubsetResult subsetTrueType(Uint8List src, Set<int> codePoints)
```

**保留**：`.notdef`(0) + 码位对应字形 + **复合字形的组件（递归）**。
**重建**：`glyf` / `loca`(long 格式) / `hmtx` / `cmap`(format 4) / `maxp` / `hhea` / `head` / `post`(改 3.0)。
**原样搬运**：`OS/2` / `name` / `cvt ` / `fpgm` / `prep` / `gasp`。
**任何解析异常都返回「失败」**，调用方退回完整字体 —— 宁可用大字体，不用坏字体。

## 四、两个踩到的坑（都是真实 bug）

### 4.1 `hmtx` 的 numberOfHMetrics 规则

只有前 `numberOfHMetrics` 个字形有完整的 `(advance, lsb)` 记录，**其余字形复用最后一档 advance**。
第一版直接按 `gid*4` 读，读进了 `lsb` 数组，汉字 advance 变成 8 / 12 / 7。

**症状**：渲染出来字全挤在一起（`DNA 损伤检验点` 画成 `DNA 赖点`）。

### 4.2 cmap format 4 的分段

第一版把 `glyphIdArray` 逻辑写乱了。改成「码位连续且 gid 也连续就合并成一段，
`idRangeOffset = 0`、`idDelta = newGid - cp`」—— 不需要 glyphIdArray，少了最容易错的部分。

## 五、验证（两道，缺一不可）

**Dart 侧 4 个单元测试**（`test/pdf/ttf_subset_test.dart`）：体积下降 / 空码位 / 非 TTF 不抛 / 缺失码位被记录。

**fontTools 反向校验**（`subset_dart.ttf`）：

```
Dart 子集字体 11.7 KB（原 9.29 MB，796 倍）
tables        15 个完整
numGlyphs     40
indexToLocFormat  1 (long)
cmap 条目     39，期望字符一个不缺
轮廓为空的字    (无)
advance       汉字 256 / 字母 128（正确）
实际渲染       'DNA 损伤检验点' 正确
```

**端到端**：导出 1 页 —— **9.53 MB → 24.4 KB**（390 倍），41 块涂白、41 行译文、失败 0。

## 六、全量

**503 测试全过**（原 499 + 4）。`analyze lib` 零问题。

注：`disk_space_ffi_test` 在全量并发时偶发失败（单独跑 13 个全过、重跑全量也过），与本次改动无关。
