# Dart 隐形文字层 — 输入夹具与 Python 基准

> 用途：给 Dart 侧「隐形文字层」实现提供**同一批输入**（扫描 PDF + SpanList）与**Python 参考实现的 golden 输出**，供逐项对账。
> 参考实现：`G:\OCRPDF\src\ocrpdf\inject\`（`_core.py` / `_font.py` / `_geom.py` / `_layout.py`，__version__ 0.1.0）
> 本节所有数字均由 `G:\OCRPDF\.build` 下 5 个脚本实跑产生，日志见 `G:\OCRPDF\.build\pipeline.log`、`G:\OCRPDF\.build\fixture_report.json`、`G:\OCRPDF\.build\cross_check.txt`。

## 0. 产物清单（绝对路径 + 字节数）

| 产物 | 绝对路径 | 字节数 | 说明 |
|---|---|---|---|
| 输入夹具 | `G:\OCRPDF\.tmp\fixtures\scan.pdf` | **953,966** | 纯扫描单页 PDF，无任何文字对象 |
| 输入夹具 | `G:\OCRPDF\.tmp\fixtures\spans.json` | **9,668** | 契约 SpanList（1 页 / 61 span），**canonical** |
| 输入夹具（可选） | `G:\OCRPDF\.tmp\fixtures\spans_dart40.json` | **6,407** | Dart OCR 原框（1 页 / 40 span），对账变体 |
| golden 输出 | `G:\OCRPDF\.tmp\fixtures\scan_python_layer.pdf` | **963,396** | Python 参考实现注入后的 PDF |
| golden 回读 | `G:\OCRPDF\.tmp\fixtures\scan_python_layer.txt` | **1,293** | PDFium 回读文本（UTF-8） |

## 1. 环境

| 项 | 值 |
|---|---|
| Python | 3.12.14 (AMD64)，`H:\DSH-data\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\python\python.exe` |
| 第三方包目录 | `G:\OCRPDF\.tmp\site`（`sys.path.insert(0, ...)`） |
| pikepdf | 10.17.0 |
| pypdfium2 / PDFium | 5.14.0 |
| Pillow | 13.0.0 |
| fonttools | 4.67.0 |
| rapidocr_onnxruntime | 1.4.4（onnxruntime 1.31.0，opencv 5.0.0.93，numpy 2.5.4） |
| 源图 | `G:\OCRPDF\.tmp\exp\v_raw.png` — **3934×5463**，PNG 为 RGB 但三通道完全相同（`rgb_is_gray=True`），等价灰度 |
| 字体 | `C:\Windows\Fonts\simhei.ttf`（9,745,792 B） |

## 2. 步骤 1 — 造纯扫描夹具 `scan.pdf`

命令：

```powershell
& "H:\DSH-data\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\python\python.exe" "G:\OCRPDF\.build\fixture_scan_pdf.py"
# [step1] png=G:\OCRPDF\.tmp\exp\v_raw.png mode=RGB rgb_is_gray=True
# [step1] px=3934x5463 page_pt=1416.2400x1966.6800 bytes=953966 sha16=5a9215aacb09203e
```

做法：PNG `convert("L")` → raw 样本 `zlib.compress(raw, 9)` → 手写 `/XObject /Image`（`/DeviceGray`，8 bpc，`/FlateDecode`），页面只含一条内容流把图像铺满整页：

```
q 1416.2400 0 0 1966.6800 0 0 cm /Im0 Do Q
```

实测记录：

| 项 | 值 |
|---|---|
| 页数 | 1 |
| MediaBox | `[0.0, 0.0, 1416.24, 1966.68]`（= 3934×72/200 , 5463×72/200，严格相等） |
| /Rotate | 无（等价 0） |
| 图像像素 | 3934 × 5463 |
| 图像 DPI（换算） | **200.0**（3934 px ÷ (1416.24/72 in) = 5463 px ÷ (1966.68/72 in) = 200.0） |
| 图像流字节 | 压缩 **953,021** / 解压 **21,491,442** |
| 解压样本 == PNG 灰度原始字节 | **True**（sha256 `c214b06e9e14e2bfa048d427c237ded5d8237b14b442b46bf3ebc24548e7c58f`） |
| 页面资源里的 /Font | **不存在** |
| PDF 对象数 | 14 |
| 文件字节 | **953,966** |

## 3. 步骤 2 — 造 `spans.json`

### 3.1 数据源选择（有据可查的取舍）

- `G:\OCRPDF\.tmp\dart_ocr_result.txt` **可用但被截断**：文件头写 `boxes: 54`，实际只打印了 **40** 个框 —— 原因是 `G:\OCRPDF\ocr_test\lib\main.dart` 的打印循环里有一行硬上限 `if (i >= 40) break;`（本次未改动该源码）。后 14 个框的坐标**没有落盘**。
- 该文件的字符分隔符是 **`\r`**（不是空格），解析时必须先 `replace("\r", "")`，否则 "1.4多元函数…" 会被拆成单字行。
- 因此：**canonical `spans.json` 用 Python `rapidocr_onnxruntime` 在同一张 3934×5463 原生图上跑一遍**（全页覆盖，61 框，y 覆盖到 5350 px）；Dart 的 40 框另存 `spans_dart40.json` 作为对账变体。
- 两套框不是同一批（见 §7 交叉核对），但 **SpanList 是两端共用的唯一输入**，用哪套都不影响 Dart/Python 的对账公平性。

命令：

```powershell
& "…\python.exe" "G:\OCRPDF\.build\fixture_spans_rapid.py"     # -> .build\_spans_rapid_raw.json
# [step2a] boxes=61 chars=525 unique=135 elapsed=12.4s

& "…\python.exe" "G:\OCRPDF\.build\fixture_spans_final.py"
# [step2b] spans.json spans=61 chars=525 unique=135 bytes=9668
# [step2b] spans_dart40.json spans=40 chars=399 unique=122 bytes=6407 (dart declared 54)
# [step2b] media_box=[0.0, 0.0, 1416.24, 1966.68] rotation=0 pages=1

& "…\python.exe" "G:\OCRPDF\.build\fixture_cross_check.py"     # 仅做证据，不参与产物
# [step2c] matched=30/40 same_text=14 rapid_only=31
```

### 3.2 实测记录

| 项 | `spans.json`（canonical） | `spans_dart40.json` |
|---|---|---|
| span 数 | **61** | 40 |
| 字符总数（含重复） | **525** | 399 |
| **唯一字符数** | **135** | 122 |
| 文件字节 | 9,668 | 6,407 |
| bbox 范围 px | x∈[429,3565] y∈[215,5350] | x∈[431,3559] y∈[218,3793] |

坐标系：**原点左上、y 向下、基于 200 DPI 渲染图的像素坐标**；`source.dpi=200.0`，`display={width_pt:1416.24, height_pt:1966.68}`，`rotation=0`，`media_box` 直接读自 `scan.pdf` 的 `/MediaBox`。

格式（节选，字段与 `docs/P0-接口契约.md` §2 对齐，顶层是**数组**，可直接 `json.load` 传给 `inject_text_layer(pdf_in, pages, ...)`）：

```json
[
 {
  "schema": "ocrpdf.spans/1",
  "page_index": 0,
  "source": {"kind": "pdf", "dpi": 200.0, "engine": "rapidocr_onnxruntime (full page 3934x5463 native)"},
  "media_box": [0.0, 0.0, 1416.24, 1966.68],
  "rotation": 0,
  "display": {"width_pt": 1416.24, "height_pt": 1966.68},
  "spans": [
   {"text": "1.4多元函数的全微分及偏导数", "bbox_px": [2573.0, 218.0, 3559.0, 285.0], "conf": 0.9712}
  ]
 }
]
```

## 4. 步骤 3 — 跑 Python 参考实现注入

命令与返回：

```powershell
& "…\python.exe" "G:\OCRPDF\.build\fixture_inject_verify.py"
# [step3] inject={'pages_total': 1, 'pages_stamped': 1, 'pages_skipped': 0,
#                 'bytes_in': 953966, 'bytes_out': 963396, 'warnings': []}
```

即 `inject_text_layer(scan.pdf, spans.json, scan_python_layer.pdf, C:\Windows\Fonts\simhei.ttf)`：

| 返回键 | 值 |
|---|---|
| pages_total | 1 |
| pages_stamped | **1** |
| pages_skipped | 0 |
| bytes_in | 953,966 |
| bytes_out | **963,396** |
| warnings | `[]`（无告警） |
| 绝对增量 | **+9,430 B**（+0.99%） |

## 5. 步骤 4 — PDFium 回读校验 + 嵌入字体字节

| 断言 | 实测 | 结论 |
|---|---|---|
| `scan.pdf` 可被 pypdfium2 打开 | `len(doc)=1`，size=`(1416.239990234375, 1966.6800537109375)` | ✅ |
| `scan.pdf` 的 `count_chars()` | **0** | ✅ |
| `scan_python_layer.pdf` 的 `count_chars()` | **649** | ✅ >0 |
| 回读文本长度 | 649 字符（与 count_chars 一致） | ✅ |
| 回读中文 CJK(`U+4E00..U+9FFF`) | **226** 字 / **87** 个不同字 | ✅ 含正确中文 |
| span 文本逐字命中（去空白后子串匹配） | **54 / 61**（miss 7 见 §7） | ⚠ |
| 回读文本文件 | `scan_python_layer.txt` **1,293 B**，sha16 `9f1923c7c0ab5d62` | ✅ |

嵌入字体（`scan_python_layer.pdf` 内部对象，pikepdf 读取）：

| 对象 | objgen | 说明 |
|---|---|---|
| Font | (9,0) | `/Type0`，`/BaseFont /OCRPDFText`，`/Encoding /Identity-H`，有 `/ToUnicode` |
| DescendantFont | (10,0) | `/CIDFontType2`，`/CIDToGIDMap` 为流（解压 270 B） |
| FontDescriptor | (13,0) | `/FontName /OCRPDFText` |
| **FontFile2** | **(14,0)** | **存储 1,464 B（`/FlateDecode`，`/Length 1464`）/ 解压 5,284 B** |
| ToUnicode CMap | — | 解压 2,226 B |
| overlay Form XObject | (8,0) | 解压 21,884 B（隐形文字层本体） |

> 两个 Font 字典（Type0 与 CIDFontType2）**共用同一个 FontFile2 对象 (14,0)**，所以**唯一嵌入字体程序 = 1,464 B（压缩后）/ 5,284 B（解压后）**，不要重复累加。
> 页面 `/Resources/Font` 为空，字体挂在 overlay Form XObject 的资源里（符合 `_core.py` 的嫁接方式）。

## 6. 回读文本前 200 字（`scan_python_layer.txt` 原文，换行按 PDFium 输出保留）

```text
1.4多元函数的全微分及偏导数

例 1 . 4 . 1 4

f（x，y）在（xo，yo）点的微分为3dx一2dy，设该函数在（xo，yo）点沿I方向

增长最快，沿12方向减小最快，（I，1均为单位向量），求I，2.

a x a y

方向，1为梯度反方向，

G 3√132 √ 1 3 I 3√ 1 3 2√ 1 3

1 3 1 3 13 1 3

1.4.5高阶偏导数

设函数u=f（
```

与源图可见标题「1.4 多元函数的全微分及偏导数」「例 1.4.14」「1.4.5 高阶偏导数」一致；行内空格是 PDFium 按字间隙自行插入的，不是注入内容。

## 7. 已知限制 / 对账时的坑

1. **Dart OCR 结果被 app 截断**：`dart_ocr_result.txt` 声明 54 框，只打印 40（`main.dart` 里 `if (i >= 40) break;`）。若 Dart 侧需要全 54 框坐标，需要另写一个只导出 JSON 的入口（本次按边界要求未改 `ocr_test/` 源码）。
2. **两套框不是同一批**（`.build\cross_check.txt`）：40 个 Dart 框里 **30 个**能在 rapidocr 61 框里找到 IoU≥0.5 的对应，其中 **14 个文本完全一致**，16 个只是 OCR 变体（如 `1`↔`I`、`（x，y)`↔`（x，y）`）；rapidocr 有 **31 个框**没有 Dart 对应（多为公式碎片 `du`/`x`/`ax`、上标、以及 y>3800 的整行正文——正好落在 Dart 被截断的那 14 个框里）。
3. **`U+00B2`（²，上标 2）在 simhei 的 cmap 里不存在**（`TTFont(simhei).getBestCmap()[0xB2] is None`），注入时这些字被静默丢弃且 **不产生 warning**。7 个"未逐字命中"的 span 中 **5 个**是 `²u`/`²`/`²z`/`²x` 这类上标（回读里确实没有 `²`），1 个是阅读顺序交错（`（x，x2，"，,）对x的偏导数若存在，则称` 各字都在回读里，但是被相邻 span 打断）。**Dart 侧对账时不要把这类缺字当成几何错误。**
4. **页面尺寸 1px 取整**：页高存成 float32 的 1966.6800537109375，按 200 DPI 渲染时 PDFium 得到 **5464** 行（多 1 行纯白，值 255），源图是 5463 行。**页尺寸本身是严格的 `px*72/200`**，做像素直方图对比（A2）时要裁掉这 1 行或改用 `render` 的显式尺寸，否则会得到 `diff max=198 / mean=1.2` 的假差异（图像样本本身是**逐字节无损**的，见 §2）。
5. **inject 输出不是逐字节确定**：同输入两次运行 `bytes_out` 会出现 ±1 B 抖动（963,395 / 963,396），字体子集流长度随之 ±1。**对账请比较文本、几何、对象结构，不要比较 PDF 文件哈希。**
6. `count_chars()=649` > span 字符数 525，差额是 PDFium 按字间距插入的空格，不是重复字。

## 8. 完整可复现命令

```powershell
$py = "H:\DSH-data\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\python\python.exe"
$b  = "G:\OCRPDF\.build"

# 清空产物（可选）
Remove-Item "G:\OCRPDF\.tmp\fixtures\*.pdf","G:\OCRPDF\.tmp\fixtures\*.json","G:\OCRPDF\.tmp\fixtures\*.txt" -ErrorAction SilentlyContinue

& $py "$b\fixture_scan_pdf.py"        # step1: scan.pdf
& $py "$b\fixture_spans_rapid.py"     # step2a: rapidocr 全页框
& $py "$b\fixture_spans_final.py"     # step2b: spans.json / spans_dart40.json
& $py "$b\fixture_cross_check.py"     # step2c: Dart vs rapidocr 交叉核对（证据）
& $py "$b\fixture_inject_verify.py"   # step3+4: 注入 + PDFium 回读 + 字体字节
```

脚本职责：

| 脚本 | 作用 | 输出 |
|---|---|---|
| `fixture_scan_pdf.py` | PNG → 单页纯图 PDF | `fixtures\scan.pdf` |
| `fixture_spans_rapid.py` | rapidocr 全页识别 | `.build\_spans_rapid_raw.json` |
| `fixture_spans_final.py` | 组装契约 SpanList（含 Dart 变体） | `fixtures\spans.json`、`fixtures\spans_dart40.json` |
| `fixture_cross_check.py` | Dart 框 vs rapidocr 框 IoU 匹配 | `.build\cross_check.txt` |
| `fixture_inject_verify.py` | 注入 + 回读 + 字体对象测量 | `fixtures\scan_python_layer.pdf/.txt`、`.build\fixture_report.json` |

## 9. 验收对照

| 验收标准 | 实测 | 结论 |
|---|---|---|
| `scan.pdf` 能被 pypdfium2 打开且 `count_chars()==0` | 打开成功，`count_chars()=0` | ✅ 通过 |
| `scan_python_layer.pdf` 的 `count_chars()>0` 且含正确中文 | `count_chars()=649`，CJK 226 字/87 种，首行「1.4多元函数的全微分及偏导数」 | ✅ 通过 |
| `spans.json` 能被 `inject_text_layer` 直接消费 | `pages_stamped=1`，无 warning | ✅ 通过 |
| 页面尺寸严格 = px×72/dpi（dpi=200） | MediaBox `[0,0,1416.24,1966.68]`，x/y 均严格相等 | ✅ 通过 |
| 图像铺满整页 | 内容流 `q 1416.24 0 0 1966.68 0 0 cm /Im0 Do Q`，图像样本与源 PNG 逐字节一致 | ✅ 通过 |
| 不允许有文字对象 | 无 `/Font`、`count_chars()=0` | ✅ 通过 |

## 10. Dart 侧对账建议（下一步输入）

1. 拿 `fixtures\spans.json`（61 span）作为唯一输入，用 Dart 实现 `inject`，产出 `scan_dart_layer.pdf`。
2. 与 `fixtures\scan_python_layer.pdf` 逐项比：`count_chars()`、逐字 bbox（PDFium `get_textpage().count_rects/get_rect`）、回读文本（去空白后应与 `scan_python_layer.txt` 一致）。
3. 期望值锚点：`count_chars()=649`、CJK 226、首行「1.4多元函数的全微分及偏导数」、页面增量 ≈ 9.4 KB、嵌入字体子集 1.4 KB（压缩）/ 5.3 KB（解压）。
4. 若 Dart 侧改用自己的 OCR 框，请换成 `spans_dart40.json` 对照本文 §7.2 的差异说明，不要直接拿 Dart 框去比 Python 的 golden PDF。
