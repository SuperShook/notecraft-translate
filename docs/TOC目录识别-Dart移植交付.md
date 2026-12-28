# 目录/书签识别（TOC）· Dart 移植交付说明

日期：2026-10-21 ｜ 状态：**已跑通。outline 与 toc_page 两个分支均与 Python golden 逐节点零差异**

---

## 0. 一句话

`src/ocrpdf/toc.py`（525 行 Python）→ `flutter_ocr/lib/toc/`（5 文件 1,010 行 Dart）。
两个降级分支都对 golden 零差异，全链路烟测通过，可交付。

**这是此前遗漏的能力**：`HANDOFF.md` 记录过它，但「下一步任务」从未列出，Dart 侧一直是零。

---

## 1. 交付物（实测行数）

| 文件 | 行 | 内容 |
|---|---|---|
| `flutter_ocr/lib/toc/toc_types.dart` | 180 | `TocNode`(toJson/count) / `TocEntry` / `CalibrationResult` / `DriftPoint` / `TocExtraction` / `SpanPart` / `MergedLine` + `pyStrip` 系列 |
| `flutter_ocr/lib/toc/outline_reader.dart` | 121 | `readOutline`（pdfium bookmark API） |
| `flutter_ocr/lib/toc/toc_parser.dart` | 334 | `normNum` / `mergeLineSpans` / `parseTocPage` / `findTocPages` / `isJunkTitle` / `cleanOutline` / `dedupePages` |
| `flutter_ocr/lib/toc/toc_calibrate.dart` | 167 | `calibrateOffset` / `buildTree` / `nodesFromOutline` / `detectDrift` / `recalibrate` |
| `flutter_ocr/lib/toc/toc.dart` | 208 | 桶文件（export 四模块）+ `extractToc` + `verifyTargets` |
| **lib 合计** | **1,010** | |
| `flutter_ocr/test/toc/toc_test.dart` | 346 | 组件级单测 |
| `flutter_ocr/test/toc/toc_golden_test.dart` | 144 | golden 整树断言 |
| `ocr_test/bin/toc_verify.dart` | 120 | 逐节点对账 CLI |
| `ocr_test/bin/toc_golden_diff.dart` | 70 | 调度方写的对账工具 |
| `ocr_test/bin/toc_pipeline_smoke.dart` | 30 | 全链路烟测 |

**门禁**：`dart analyze lib` → **No issues found** ｜ `flutter test` → **54 passed / 1 skipped**（跳过项是需 `PDFIUM_DLL` 的端到端用例；设环境变量后单跑该文件全过）

---

## 2. 验收证据（调度方独立复跑，非执行者自述）

### 2.1 分支一：有内置 outline

```
Dart info : {"source":"outline","offset":12,"confidence":0.702,"matched":131,"total":151}
Dart roots: 15     Dart total: 151

--- info diff ---
  source       golden=outline    dart=outline   OK
  offset       golden=12         dart=12        OK
  confidence   golden=0.702      dart=0.702     OK
  matched      golden=131        dart=131       OK
  total        golden=151        dart=151       OK

--- node diff ---
  golden nodes=151  dart nodes=151   mismatched fields: 0
RESULT: IDENTICAL
```

逐节点比较 `title / level / page / print_page`，151 × 4 = **604 个值，0 差异**。

### 2.2 分支二：无 outline（降级到目录页解析）

pikepdf 生成去掉 `/Outlines` 的副本（70,015,281 B），Python 先算独立 golden：

```
Dart info : {"source":"toc_page","offset":null,"confidence":0.0,"matched":131,"total":143}
Dart roots: 14     Dart total: 143
--- info diff ---  五字段全 OK
--- node diff ---  golden nodes=143  dart nodes=143  mismatched fields: 0
RESULT: IDENTICAL
```

### 2.3 全链路烟测（OCR spans → 目录树）

```
pages=348  load=~40ms  extract=~100ms
info  = {"source":"outline","offset":12,"confidence":0.702,"matched":131,"total":151}
roots = 15  nodes = 151

  封面                        L1  PDF p1    印刷 p-11
  扉页                        L1  PDF p2    印刷 p-10
  版权                        L1  PDF p3    印刷 p-9
  前言                        L1  PDF p4    印刷 p-8
  目录                        L1  PDF p8    印刷 p-4
  第1章  多元函数及其微分学      L1  PDF p13   印刷 p1
        1.1  n维Euclid空间Rn            L2  PDF p13
        1.2  n元函数与n元向量值函数        L2  PDF p20
        1.3  多元函数（向量值函数）的极限与连续  L2  PDF p25
  第2章  含参积分及广义含参积分    L1  PDF p110  印刷 p98
  ...
  第7章  Fourier级数            L1  PDF p307  印刷 p295
TOC_PIPELINE_OK
```

层级、物理页码、印刷页码全部正确。

---

## 3. 实现要点

### 3.1 读书签：pikepdf → pdfium（零新依赖）

实际用到的符号与签名：

```
FPDFBookmark_GetFirstChild(DOCUMENT, BOOKMARK) -> BOOKMARK   // 第二参数 nullptr = 顶层第一条
FPDFBookmark_GetNextSibling(DOCUMENT, BOOKMARK) -> BOOKMARK
FPDFBookmark_GetTitle(BOOKMARK, void* buf, ulong len) -> ulong  // 返回字节数（含 NUL），UTF-16LE；先传 (nullptr,0) 探长度
FPDFBookmark_GetDest(DOCUMENT, BOOKMARK) -> DEST
FPDFDest_GetDestPageIndex(DOCUMENT, DEST) -> int              // 0-based，-1 = 不指向页面
```

`FPDFBookmark_GetCount` 有导出但**刻意不用**——Python 用 `/First`+`/Next` 遍历，用 count 会换口径。

### 3.2 十个必须照抄的语义细节（漏一条就与 golden 不一致）

| # | 细节 |
|---|---|
| 1 | `page_x_min = sorted_x[int(len*0.8)]` 是**取下标**（floor），不是插值百分位；`len<=4` 时为 None |
| 2 | `right_zone = max_x * 0.75` 的 `max_x` 取各行 **x0** 的最大值（不是 x1） |
| 3 | `calibrateOffset` 用**众数**，并列取**最先出现**的 offset（Dart 用 Map 插入序 + 严格大于比较复现） |
| 4 | `matched < 5` 或 `confidence < 0.5` → 返回 `(None, conf, matched)`，不采纳 |
| 5 | `cleanOutline` 栈重编层级，`min(newLevel, 6)` |
| 6 | `normNum` 的中文数字是**子串判定**（`raw in cn`）：「十二」会命中 index 3 → 返回 3。这是 Python 真实行为，按原样保留 |
| 7 | 排序稳定性：Python `sort` 稳定、Dart `List.sort` **不稳定** → `mergeLineSpans` 必须加原始序号 tiebreak，否则同 y 的并行 span 顺序会飘、合并文本变 |
| 8 | Python `str.strip()` 空白集比 Dart `trim()` 宽（`\x1c-\x1f`/`\x85`/`\u2000-\u200a`/`\u3000` 等）→ 自写 `pyStrip` |
| 9 | Python `\d` 是 Unicode Nd → 改用 `\p{Nd}` + `unicode:true`；`int(str)` 只认 ASCII/全角数字 |
| 10 | `confidence` 原始值 `92/131 = 0.70229…`，**只有 info 里 round 成 0.702**；断言要用 `closeTo(92/131)` |

### 3.3 ⚠️ `print_page` 允许为负数（重要）

```
封面  page=1  print_page=-11
扉页  page=2  print_page=-10
```

**这是正确语义。** `print_page = page - offset`，封面/扉页/版权在印刷页码体系里位于第 1 页之前。
用户侧也合理：这些前置页书里本来就不印页码，但**仍能正常跳转**（跳转用物理页 `page`）。

**绝不能 clamp 成 0 或 null**，否则与 golden 立刻不一致。

---

## 4. 已知局限（不要在别处过度承诺）

### 4.1 只在一本书上验证过

`IDENTICAL` 只证明 **Dart 与 Python 一致**，**不证明算法本身可靠**。
Python 侧也只有一本书的基准（348 页，offset 12，**confidence 仅 0.702**）。

### 4.2 实测出的解析缺陷（正则探针验证）

| 场景 | 输入 | 结果 |
|---|---|---|
| 编号前有装饰线 | `—————— 1.1.1 集合 ……… 12` | ❌ 整行丢弃 |
| 页码在左 | `12 1.1.1 集合` | ❌ 编号被污染成 `121.1.1` |
| 全角句点 | `1．1．1 集合` | ❌ 漏识别 |
| **无编号靠缩进表示层级** | `　　集合与映射 12` | ❌ **完全无法解析** |
| 点号引导符 | `1.1.1 集合........12` | ✅ 不影响 |
| 纯装饰线 / 纯点号行 | `——————` | ✅ 正确丢弃 |

**根本假设**：层级由编号点数推算（`num.count(".")+1`）。**无编号目录、罗马数字/字母编号目录都会失效。**

### 4.3 一处 Python 与 Dart 的已知行为差异

命名目标（`/Dest` 是名字、真实页在 `/Dests` 里）：pikepdf 侧 `list(dest)` 抛异常 → Python 得 `page=None`；
pdfium 能解析出真实页码。**无法抹平**（pdfium 没有"原始 /Dest 是不是名字"的入口）。

实测影响：真实书 **0/165 条不同**，合成边界样张 1/14 不同。代码里已注释。

### 4.4 未做

- ❌ **写书签回 PDF**（pdfium 无公开写 API；Python 侧也没做）。当前只做**提取**，供应用内导航
- ⚠️ `detectDrift` / `recalibrate` 只有构造的单测，**未在真实缺页书籍上验证**
- ❌ **Android 未验证**（纯逻辑 681 行可复用；`outline_reader` 与文字层共享 pdfium 前置条件，任务 5 已解决 Android pdfium）

---

## 5. 用法

```dart
import 'package:flutter_ocr/toc/toc.dart';

final r = extractToc('book.pdf', spansByPage: spansJsonList);
// r.roots : List<TocNode>（title / level / page / printPage / children）
// r.info  : {source, offset, confidence, matched, total}

for (final n in r.roots) {
  print('${n.title}  L${n.level}  → PDF p${n.page}  印刷 p${n.printPage}');
}
```

另有 `verifyTargets(...)`：用 pdfium 逐条校验书签目标页是否真的能打开（辅助排错）。

---

## 6. 复现命令

```powershell
cd G:\OCRPDF\ocr_test
$env:PDFIUM_DLL='G:\OCRPDF\ocr_test\.dart_tool\lib\pdfium.dll'

# 全链路（spans -> 目录树）
H:\dev\flutter\bin\dart.bat run bin/toc_pipeline_smoke.dart `
  'C:\Users\THEST\Desktop\测试书籍\13714841_...pdf' `
  'G:\OCRPDF\.tmp\book_rapid\spans.json'

# golden 对账
H:\dev\flutter\bin\dart.bat run bin/toc_verify.dart --pdf <原书> `
  --golden G:\OCRPDF\.tmp\book_rapid\toc.json --spans G:\OCRPDF\.tmp\book_rapid\spans.json

# 无 outline 分支：--pdf 换成 .tmp\toc_verify_split\book_no_outline.pdf
#               --golden 换成 .tmp\toc_verify_split\toc_page_golden.json
```

---

## 7. 一句话

**链路已通：348 页 OCR spans + PDF 书签 → 151 节点嵌套目录树，层级/物理页/印刷页全对，两个降级分支均与 golden 零差异。**
**但只验证了 1 本书，`confidence=0.702` 意味着 70% 确定性；算法对"无编号缩进目录""编号前有装饰线"会失效——
多书 benchmark 与鲁棒性是下一阶段的事，当前不承诺泛化能力。**
