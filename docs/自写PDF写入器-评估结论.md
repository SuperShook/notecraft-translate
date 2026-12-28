# 自写 PDF 增量写入器（路线 B）· 评估结论

日期：2026-10-21 ｜ 状态：**技术路线验证成功，但真实格式覆盖不足**

---

## 0. 一句话

1070 行纯 Dart 就能写出正确的书签（文字层/像素/读回全零差异，比 Syncfusion 快 10–100 倍），
**但三本真书里两本被拒**——它们用交叉引用流（`/Type /XRef`），而我们只支持经典 xref 表。

---

## 1. 交付物

| 文件 | 行数 | 说明 |
|---|---|---|
| `flutter_ocr/lib/pdf/pdf_incremental.dart` | **1070** | 纯 Dart，**只 import `dart:convert` + `dart:typed_data`** |
| `flutter_ocr/test/pdf/pdf_incremental_test.dart` | 605 | 19 个单测 |
| `ocr_test/bin/outline_incremental_e2e.dart` | 610 | 真书 e2e（5 输入 + Syncfusion 对比） |

对外 API：
```dart
Uint8List addOutline(Uint8List inputBytes, List<OutlineItem> roots);
class OutlineItem { String title; int pageIndex; List<OutlineItem> children; }
class PdfIncrementalUnsupported { String kind; String detail; }
```

---

## 2. 实测结果

### 2.1 成功的（348 页书，经典 xref 表）

| 指标 | 结果 |
|---|---|
| 书签读回 | **0 差异**（条数/标题/层级/目标页） |
| 文字层 5 页 CountChars | 71/850/871/698/104 → **完全相同** |
| 像素 3 页 @150dpi | **maxDiff = 0** |
| 增量体积 | **+25,422 B**（Syncfusion +23,078 B，同量级） |
| 耗时 | **102–324 ms**（Syncfusion 3,718–10,880 ms，**快 10–100 倍**） |
| 独立校验 | pikepdf（qpdf 内核，`attempt_recovery=False` 严格模式）解析无误 |
| 与 Syncfusion 对比 | 141 vs 141 条，**逐条 0 差异** |

**这证明增量写入路线本身完全成立**：不碰内容流，文字层与像素天然保持不变。

### 2.2 被拒的（真实发行方 PDF）

| 输入 | 页数 | 拒绝原因 |
|---|---|---|
| book1 `book1_no_outline.pdf` | 496 | **`xref-stream`** |
| book3 `book3_no_outline.pdf` | 465 | **`xref-stream`** |
| `…_searchable.pdf`（生产链真实产物） | 348 | **`existing-outlines`** |

---

## 3. 根因：真实 PDF 的格式分布

| PDF 来源 | xref 形态 | 我们的支持 |
|---|---|---|
| 我们自己的产物（pdfium SaveAsCopy） | 经典 xref 表 | ✅ |
| **发行方/出版社 PDF** | **交叉引用流 `/Type /XRef` + `/ObjStm`** | ❌ |

book1 的 `/Pages` 对象（obj 4）本身就在 `/ObjStm` 里。

### 要覆盖它们需要再加

1. xref 流解析：`/W` 数组、`/Index`、PNG Up 行滤波（Predictor 12）
2. `/ObjStm` 解压取对象
3. **写出新的 xref 流**（不能回退成经典表，因为原文件没有表）

量级估计：再 **300–400 行** + 相应测试。

---

## 4. 全部拒绝形态（设计上不写半成品）

```
not-pdf / no-startxref / not-classic-xref / xref-stream / object-stream-or-broken-xref
encrypted / hybrid-xref(/XRefStm) / linearized / existing-outlines / broken-xref
no-pages / page-tree-cycle / page-tree-too-deep / page-tree-bad-kids
```

调用方错误（roots 为空、pageIndex 越界）→ `ArgumentError`。
**任何不支持形态都抛 `PdfIncrementalUnsupported`，绝不写出半成品**，调用方可直接回退 Syncfusion。

---

## 5. 「已有书签」的处理：产品决策

生产链真实产物 `…_searchable.pdf` 会保留发行方书签 → 命中 `existing-outlines`。

| 语义 | 成本 | 说明 |
|---|---|---|
| **替换** | **约 20 行** | 重写 catalog 字典、丢掉旧 `/Outlines` 键，旧树对象成无引用死字节，阅读器不受影响。**等于现有 `rebuildOutline` 的行为** |
| **追加** | 大 | 要改旧 `/Last` 的 `/Next`、新首条的 `/Prev`、`/Parent`、逐级 `/Count`——**正是 Syncfusion 出「封底」变「Ł」bug 的地方** |

---

## 6. 其他残余风险

1. **内存**：API 返回整份文件，峰值 ≈ 2× 输入（76 MB 书约 152 MB）。调用方须知道它**不是**「只多 25 KB」
2. **线性化**：发行方 PDF 常是线性化的，与 xref 流叠加会双重拒绝
3. 目标页只写 `/Fit`（与项目现有 fitToPage 一档），无 `/XYZ` 缩放、不解析命名目标
4. xref 表 `/Size` 与实际不符时用 `max(Size-1, 最大对象号)` 兜底

---

## 7. 回归

`flutter test` = **125 passed / 1 skipped**（基线 106/1 + 19 新增）
`flutter analyze lib test` = 零 issue

---

## 8. 结论

**这条路值不值得继续，取决于 `pdf_document`（路线 A）能不能覆盖 xref 流：**

| A 的结果 | 建议 |
|---|---|
| 能覆盖 → | 用 A，这 1070 行留作零依赖保底资产 |
| 不能覆盖 → | 要么给自写版补 xref 流（+300–400 行），要么保留 Syncfusion |

**无论如何这轮没白做**：证明了增量写入路线正确、拿到性能基线（快 10–100 倍）、
摸清了真实 PDF 的格式分布。
