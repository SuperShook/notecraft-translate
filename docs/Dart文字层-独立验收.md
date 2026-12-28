# Dart 文字层 · 独立验收报告

- 验收对象：`flutter_ocr/lib/pdf/{pdfium_ffi,ttf_builder,layout,text_layer,inject}.dart`
- 被测产物：`G:\OCRPDF\.tmp\fixtures\scan_dart_layer.pdf`（962 883 B，sha256 `2ace6d80…544f0`）
- 验收方式：**全部数字由验收方重测**，不采信实现者陈述；重跑产物写 `.tmp\acceptance\`，脚本写 `.build\accept_*.py`
- 边界：验收期间未修改 `flutter_ocr/`、`ocr_test/lib`、`ocr_test/bin`、`src/` 中任何文件

---

## 0. 结论表

| 关 | 判据 | 实测值 | 结论 |
|---|---|---|---|
| **A1 文本回读** | count_chars>0、get_text_range 可用、与 Python 基线等价、span 逐字命中 | count_chars=**661**、textlen=656；difflib（去空白）vs Python 层 = **1.000000**；span 严格子串命中 **54/61 = 88.52%**；字符级召回 **520/525 = 99.05%**；未命中集合与 Python 基线**完全相同** | **通过（有已知缺字）**：文本层可读且与基线等价；`²`（U+00B2）5 个字符因母字体缺码位而丢失；严格 span 命中率未达 100% |
| **A2 像素零差异** | 首页渲染同尺寸逐像素比对，diff=0 | 原生渲染 3934×5464：**diff 像素 0 / 21 491 442**，max channel diff **0**；裁到 3934×5463 后同样 **0** | **通过** |
| **A3 体积** | bytesOut−bytesIn；FontFile2 解压 ≤ 8 KB | Δ = 962883 − 953966 = **+8 917 B**（+0.93%）；FontFile2 **5 896 B ≤ 8192**；字体程序只有 1 份、页面 `/Resources/Font` 只引用 1 个 Type0 | **通过** |
| **A4 幂等** | 二次注入 pagesStamped==0 **且输出字节数不变** | pagesStamped=**0**、pagesSkipped=1、文本仍 661 字符 ✅；但 bytesIn 962883 → bytesOut **966150（+3 267 B）** ❌；三次 → **966156（+6）**；文件里出现 **2 份字体程序（5896×2）**。Python 参考实现同路径 Δ=**0** | **不通过**（字节数判据失败；根因见 §5） |
| **A5 位置对齐** | 逐字符框与 golden_layout 同序 glyph 位置比对 | 用“笔位＝字符框左下角”口径：**匹配 525/525 = 100%**，误差 med **0.0000 pt** / p95 **0.0000** / max **0.0001 pt**（100% 字符 < 0.001 pt）。字符框本身退化为 **0.103×0.103 pt**（= size/256），故“框中心”口径会得到 med 21.20 pt 的**伪误差** | **通过**（口径见 §6） |
| **A6 旋转页** | ①count_chars>0 ②框心落在旋转后显示区域内 ③与旋转后像素墨迹对照（失败率<5%） | 字面场景（只改 /Rotate）：4 份 count_chars=**661/654/714/652**、框心在显示区域内 **100%**、墨迹覆盖 **516/520 = 99.23%**、输出像素 vs 未注入夹具 **max=0**。真实场景（内容预旋转＋/Rotate，显示仍正向）：4 份 count_chars=**661/615/661/615**（非空白字符均 520）、框心在内 **100%**、golden 原点误差 max **0.0001/0.2023/0.2860/0.2022 pt**、墨迹覆盖 **517/520 = 99.42%**、像素 vs scan.pdf **max=0** | **通过**（两种口径均过） |

> 一句话：**六关中 A4 不通过**（幂等只做到“不重复写字”，没做到“字节不变”），其余五关通过；A1 附带一个与母字体相关的、已声明但未消除的缺字缺陷。

---

## 1. 复跑环境与入口

```powershell
$dart = 'H:\dev\flutter\bin\dart.bat'
$pkg  = 'G:\OCRPDF\ocr_test\.dart_tool\package_config.json'
$py   = 'H:\DSH-data\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\python\python.exe'
$env:PYTHONPATH = 'G:\OCRPDF\.tmp\site'      # pypdfium2 5.14 / pikepdf 10.17 / fontTools
$env:PYTHONIOENCODING = 'utf-8'; [Console]::OutputEncoding=[System.Text.Encoding]::UTF8
```

两点实测坑（会直接影响复现）：

1. **pdfium.dll 解析**：`pdfium_ffi.dart` 依次试 `$PDFIUM_DLL` → exe 同目录 → `PATH` → 由当前目录向上找 `.dart_tool/native_assets.yaml`。在 `ocr_test` 目录内 `dart run` 能命中；**在 `.tmp\acceptance` 里自建入口必须显式给 `$env:PDFIUM_DLL='G:\OCRPDF\ocr_test\.dart_tool\lib\pdfium.dll'`**，否则抛 `PdfiumLoadException: 无法加载 pdfium.dll (error code 126)`。
2. **不要用 `ocr_test/bin/dart_layer_verify.dart` 做验收**：它第一步就 `File(kOutputPdf).deleteSync()` 然后重注入，会**删掉并覆盖交付产物** `fixtures/scan_dart_layer.pdf`。验收方改用自建入口 `.tmp\acceptance\acc_inject.dart`（参数化 输入/spans/输出/字体），重跑结果全部写到 `.tmp\acceptance\`。

自建入口（唯一新增的 Dart 文件，未改任何既有源码）：

```dart
// G:\OCRPDF\.tmp\acceptance\acc_inject.dart
import 'dart:io';
import 'package:flutter_ocr/pdf/inject.dart';
void main(List<String> args) {
  final sw = Stopwatch()..start();
  final st = injectTextLayer(inputPath: args[0], spansJson: args[1], outputPath: args[2], fontPath: args[3]);
  sw.stop();
  stdout.writeln('STATS ' + st.toString());
  stdout.writeln('ELAPSED_MS ' + sw.elapsedMilliseconds.toString());
  stdout.writeln('WARN ' + (st.warnings.isEmpty ? '(none)' : st.warnings.join(' | ')));
  exit(0);
}
```

```powershell
$env:PDFIUM_DLL='G:\OCRPDF\ocr_test\.dart_tool\lib\pdfium.dll'
& $dart --packages=$pkg .tmp\acceptance\acc_inject.dart `
   .tmp\fixtures\scan.pdf .tmp\fixtures\spans.json .tmp\acceptance\rerun1.pdf C:\Windows\Fonts\simhei.ttf
```

原始输出（独立重跑一次）：

```
STATS pagesTotal=1 pagesStamped=1 pagesSkipped=0 bytesIn=953966 bytesOut=962883 fontBytes=5896 uniqueChars=135
ELAPSED_MS 88
WARN 母字体缺少 1 个码位（这些字的文字层会丢）：²
```

> **产物可复现性**：独立重跑得到**同样 962 883 B**、16 个对象、对象级字节完全一致，**唯一差异是 trailer 里 `/ID` 的第二段随机值**（sha256 因此不同）。即体积与内容可复现、字节不可复现（PDF /ID 正常行为），不算缺陷。

---

## 2. A1 文本回读

命令：`& $py .build\accept_a1.py`（等价逻辑如下）

```python
doc = pdfium.PdfDocument(r'...\scan_dart_layer.pdf')
tp = doc[0].get_textpage(); tp.count_chars(); tp.get_text_range()
difflib.SequenceMatcher(None, dart_nospace, python_nospace).ratio()
```

原始输出：

```
[A1] dart pages=1 count_chars_total=661
[A1]   page 0 count_chars=661 textlen=656
[A1] python-layer count_chars_total=649
[A1] dart text non-space chars=520
[A1] difflib dart_vs_pylayer      raw=0.994636  nows=1.000000
[A1] difflib dart_vs_python_txt   raw=0.859770  nows=1.000000
[A1] difflib pylayer_vs_python_txt nows=1.000000
[A1] spans total=61 非空clean=61 多字span=52
[A1] span 逐字命中(去空白子串): 54/61 = 0.8852
[A1] python层同样口径命中: 54/61
[A1] 唯一字符逐字命中: 134/135 = 0.9926
[A1] 缺失字符: '²'
[A1] spans 串接总字符(去空白)=525, 回读字符(去空白)=520
```

逐字补充指标（`accept_a1c.py`）：

```
[A1c] spans 总字符=525 回读中存在=520 (0.9905)
[A1c] 最长公共块之和: dart=518/525 (0.9867) python=518/525 (0.9867)
[A1c] 回读非空白字符: dart=520 python=520
```

未命中的 7 个 span 与归因（`accept_a1b.py`）：

```
[A1b] dart 未命中 span: [27, 38, 40, 46, 47, 48, 52]
[A1b] python 未命中 span: [27, 38, 40, 46, 47, 48, 52]
[A1b] 两者一致: True
[A1b] span#27 exp='（x，x2，"，,）对x的偏导数若存在，则称' 最长公共块 21/22 => 'aneaxix，x2，"，,）对x的偏导数若存在，则称xax为对x'
[A1b] span#38 exp='²u' 最长公共块 1/2  => '偏导数设函数u=f（x，x'
[A1b] span#40 exp="ax?'" 最长公共块 3/4 => "导数，常记作ax?u'或f，当"
```

归因两类（**均与 Python 参考实现逐 span 完全一致**）：

1. **母字体缺码位（5 个 span：#38/#46/#47/#48/#52）**：fontTools 实测 `simhei.ttf` 的 cmap 有 28 522 个码位，**不含 U+00B2**：

   ```
   [font] simhei numGlyphs=28562 cmap=28522
   [font] U+00B2 '²' in cmap: False
   [font] U+FF0C '，' in cmap: True
   ```

   实现侧确实报了 warning（母字体缺少 1 个码位：²），5 个 `²` 被丢弃 → 回读 520 字符而非 525。
2. **阅读顺序交错（2 个 span：#27/#40）**：字都在回读里，只是被相邻上标/其它 span 打断成不连续子串（#27 缺首字 `（`，#40 中间夹了一个 `u`）。属抽取顺序问题，非数据丢失。

**判定：通过（有已知缺字）**。文本层可读、可复制，与 Python 基线在去空白口径下完全一致（1.000000）；严格“逐字子串”命中率 88.52%，全部缺口有明确归因且与参考实现同源。

---

## 3. A2 像素零差异

命令：`& $py .build\accept_a2.py`

```python
a = pdfium.PdfDocument(scan.pdf)[0].render(scale=200/72).to_numpy()
b = pdfium.PdfDocument(scan_dart_layer.pdf)[0].render(scale=200/72).to_numpy()
np.abs(a.astype(np.int16) - b.astype(np.int16)).max(axis=2) != 0   # 逐像素
```

原始输出（**同时给原生尺寸与裁到 3934×5463 两种口径**，以排除“多 1 行白边”假差异）：

```
[A2] raw render shapes: input=(5464, 3934, 3) output=(5464, 3934, 3)
[A2] fit shapes: (5463, 3934, 3) (5463, 3934, 3)
[A2] pixels compared: 21491442
[A2] diff pixels (any channel !=0): 0
[A2] max channel diff: 0   mean abs: 0.00000000
[A2b] shapes (5464, 3934, 3) (5464, 3934, 3) equal=True
[A2b] native-size diff pixels=0 max=0
```

**判定：通过**。渲染结果是 3934×5464（ceil 导致 1 行），两文件完全同尺寸，逐像素 0 差异；裁到 3934×5463 仍是 0，说明隐身文字层（Tr 3）零视觉影响。

---

## 4. A3 体积与字体程序

命令：`& $py .build\accept_a3.py` / `accept_a3b.py`

```
[A3] bytesIn=953966 bytesOut=962883 delta=8917
[A3] python layer bytes=963396 delta=9430
[A3-dart] distinct FontDescriptor objgen with embedded program: 1
[A3-dart]   obj (10, 0) /FontFile2 bytes=5896
[A3-dart] TotalFontObjects=2 [((7, 0), '/Type0', '/OCRPDFText'), ((8, 0), '/CIDFontType2', '/OCRPDFText')]
[A3-dart] page0 /Resources/Font: [('/FXF1', (7, 0), '/Type0', '/OCRPDFText')]
[A3] 去重字体程序合计=5896  ≤8192? True
[A3-python] distinct FontDescriptor objgen with embedded program: 1
[A3-python]   obj (13, 0) /FontFile2 bytes=5284
```

**判定：通过**。字体程序 5 896 B（≤ 8 KB 判据，余量 2 296 B）；整份文件只增 8 917 B（+0.93%），与 Python 参考（+9 430 B）同量级；嵌入确为子集（135 字形，见 A5 的字体表统计）。

---

## 5. A4 幂等 —— **不通过**

命令（对交付产物做二次注入）：

```powershell
& $dart --packages=$pkg .tmp\acceptance\acc_inject.dart `
  .tmp\fixtures\scan_dart_layer.pdf .tmp\fixtures\spans.json .tmp\acceptance\rerun_twice.pdf C:\Windows\Fonts\simhei.ttf
```

原始输出：

```
STATS pagesTotal=1 pagesStamped=0 pagesSkipped=1 bytesIn=962883 bytesOut=966150 fontBytes=5896 uniqueChars=135
ELAPSED_MS 91
WARN 母字体缺少 1 个码位（这些字的文字层会丢）：²
```

三次注入（对二次产物再跑）：

```
STATS pagesTotal=1 pagesStamped=0 pagesSkipped=1 bytesIn=966150 bytesOut=966156 fontBytes=5896 uniqueChars=135
rerun3 size=966156
```

重复注入后的文件状态（`accept_a4c.py`）：

```
[A4c] pass0 input size=953966   objects=6   count_chars=0    textlen=0    FontFile2=[]            total=0
[A4c] pass1 产出  size=962883   objects=16  count_chars=661  textlen=656  FontFile2=[5896]        total=5896
[A4c] pass2 产出  size=966150   objects=23  count_chars=661  textlen=656  FontFile2=[5896, 5896]  total=11792
[A4c] pass3 产出  size=966156   objects=23  count_chars=661  textlen=656  FontFile2=[5896, 5896]  total=11792
```

**对照组（Python 参考实现，同一路径）**：

```
[PY-A4] result={'pages_total': 1, 'pages_stamped': 0, 'pages_skipped': 1, 'bytes_in': 963396, 'bytes_out': 963396, ...}
[PY-A4] bytesIn=963396 bytesOut=963396 delta=0
```

### 最小复现

```powershell
cd G:\OCRPDF
$env:PDFIUM_DLL='G:\OCRPDF\ocr_test\.dart_tool\lib\pdfium.dll'
$dart='H:\dev\flutter\bin\dart.bat'; $pkg='G:\OCRPDF\ocr_test\.dart_tool\package_config.json'
Copy-Item .tmp\fixtures\scan_dart_layer.pdf .tmp\acceptance\a4.pdf
(Get-Item .tmp\acceptance\a4.pdf).Length          # 962883
& $dart --packages=$pkg .tmp\acceptance\acc_inject.dart `
   .tmp\acceptance\a4.pdf .tmp\fixtures\spans.json .tmp\acceptance\a4b.pdf C:\Windows\Fonts\simhei.ttf
(Get-Item .tmp\acceptance\a4b.pdf).Length         # 966150  ← +3267，判据要求“字节数不变”
```

### 关键证据

- `pagesStamped=0 / pagesSkipped=1`、count_chars 前后都是 661、文本长度都是 656 → **没有重复写字**（幂等语义达成）。
- 但输出体积 **+3 267 B**，对象数 16 → 23，多出来的是**第二份 /FontFile2（5 896 B）**：`accept_a4b.py` 的对象级 diff 只有两条流 —— `(21,0) raw=1208 dec=5896`、`(23,0) raw=646 dec=1282`。
- **根因（读源码定位）**：`flutter_ocr/lib/pdf/inject.dart` 在逐页幂等判定**之前**就无条件 `buildMinimalTtf(...)` + `loadCidTrueTypeFont(engine, doc, synthetic)`，字体对象因此被挂进文档并随 `FPDF_SaveAsCopy` 落盘；Python 参考的 `_core.py` 在“全部页跳过”分支里提前 save/return（`_core.py:89-95` 早于 `:113 font_obj = build_pdf_font(...)`），所以 Δ=0。
- 影响面：二次运行不破坏文字层（文本 661、像素一致），但“重复执行不改变文件”这一工程属性不成立；每次保存都会带上无用字体对象（第三次起 +6 B 收敛，因为 pdfium 复用了已嵌入的那份）。

**判定：不通过**（判据 `pages_stamped==0 且 字节数不变` 是 `docs/Dart文字层-实施计划.md` §A4 自己写的验收口径）。

---

## 6. A5 位置对齐

命令：`& $py .build\accept_a5c.py`（原点口径）/ `accept_a5b.py`（中心口径）

**匹配方法**：pypdfium2 `get_charbox(i)` 取每个字符框，用**框左下角当“笔位”**；期望笔位 = `(x_bu + MediaBox[0], y_bu + MediaBox[1])`（rot=0 时 user=display）。两侧按 40 pt 网格分桶，全局最近邻贪心 **1:1** 匹配（按距离排序，已配对双方不再复用）。

原始输出：

```
[A5] embedded font: bytes=5896 upm=256 hheaAsc=220 hheaDesc=-36 glyphs=135
[A5] golden glyphs=525  rotation=0
[A5] observed chars=661
[A5] observed charbox h: min=0.0000 med=0.1388 max=0.2022 ; w: min=0.0000 med=0.1388 max=0.2022
[A5c][dart] 前5个原始 charbox: [('1', 925.474, 1867.221, 925.577, 1867.324), ('.', 938.733, 1867.221, 938.836, 1867.324), ...]
[A5c][dart] 原点匹配 525/525 (1.0000) 距离: med=0.0000 p95=0.0000 max=0.0001
[A5c][dart] |dx|=obs.l-golden.x: med=0.0000 max=0.0001 ; |dy|=obs.b-golden.y: med=0.0000 max=0.0001
[A5c][python] 原点匹配 523/525 (0.9962) 距离: med=1.8944 p95=7.2445 max=59.3986
```

按“字符框中心”口径（期望中心 = `x_bu + adv/2, y_bu + size/2`）得到的是**伪误差**：

```
[A5][model=size/2] matched=524/525 (0.9981) center-dist max=41.7228 med=21.1976 p95=27.5648
[A5] dist 分位: p50=21.1976 p90=25.0893 p99=34.3476 max=41.7228
[A5][model=hhea(asc+desc)/2] matched=525/525 (1.0000) center-dist max=42.0441 med=17.6202 p95=21.8174
```

原因（可用数字自证）：字符框边长实测 **0.103 pt ≈ size/256**（字号 25.77、`upm=256`、字形是 **1×1 字体单位方块**），即框中心 ≈ 笔位；而期望中心离笔位有 `adv/2 ≈ 12.9 pt` 的水平偏移与 `size/2` 的垂直偏移，于是“中心误差”恒在 13~21 pt —— 这是**度量口径**问题，不是位置错误。

**判定：通过**。以笔位为准：**525/525 = 100% 匹配，最大误差 0.0001 pt（≈0.0003 px @200dpi），100% 的字符误差 < 0.001 pt**。附带发现：Dart 产物比 **Python 基线产物自身**更贴合 `golden_layout.json`（Python 层 med 1.89 pt / max 59.4 pt，因为那份 PDF 用的子集宽度与 golden 不是同一次生成）。

---

## 7. A6 旋转页

### 7.1 字面场景（只改 /Rotate，其余不变）

夹具：pikepdf 从 `scan.pdf` 派生 `/Rotate=0/90/180/270`（内容与 spans 均不动）→ 注入 → 检查。

命令：`& $py .build\accept_a6_make.py` → 4×`acc_inject.dart` → `& $py .build\accept_a6_literal2.py`

```
[A6-make] check rot0: MediaBox=[0, 0, 1416.24, 1966.68] Rotate=0
[A6-make] check rot90: MediaBox=[0, 0, 1416.24, 1966.68] Rotate=90
[A6lit2][rot0]  count_chars=661 ；用户空间原点匹配 525/525 max=0.0001pt ；显示区域内=661/661=1.0000 ；墨迹覆盖=516/520=0.9923 ；输出渲染 vs 未注入夹具 max=0
[A6lit2][rot90] count_chars=654 ；用户空间原点匹配 525/525 max=0.0001pt ；显示区域内=654/654=1.0000 ；墨迹覆盖=516/520=0.9923 ；输出渲染 vs 未注入夹具 max=0
[A6lit2][rot180] count_chars=714 ；用户空间原点匹配 525/525 max=0.0001pt ；显示区域内=714/714=1.0000 ；墨迹覆盖=516/520=0.9923 ；输出渲染 vs 未注入夹具 max=0
[A6lit2][rot270] count_chars=652 ；用户空间原点匹配 525/525 max=0.0001pt ；显示区域内=652/652=1.0000 ；墨迹覆盖=516/520=0.9923 ；输出渲染 vs 未注入夹具 max=0
```

（“显示区域内”对 90/270 用互换后的 1966.68×1416.24；“墨迹覆盖”的做法：字符格四角在用户空间构造，按页面 /Rotate 映射到显示空间再落像素，检查格内是否存在 <128 的暗像素。）

### 7.2 真实场景（同一张正向扫描件以不同 /Rotate 交付）

夹具：把页面内容**预旋转**、交换 MediaBox、同时设 /Rotate，使 4 份夹具的**显示结果与 scan.pdf 完全一致**（`accept_a6_make2.py`：内容流前缀 `q <matrix> cm … Q`）；spans 只改 `rotation` 与 `media_box`，bbox 不变（`accept_a6_spans2.py`）。

```
[A6v3][rot0]   MediaBox=[0,0,1416.24,1966.68] rot=0   count_chars=661 非空白=520 框心在内=661/661=1.0000 像素差max=0
[A6v3][rot0]   与 golden: 匹配 525/525 med=0.0000 p95=0.0000 max=0.0001 pt ；墨迹覆盖=517/520=0.9942
[A6v3][rot90]  MediaBox=[0,0,1966.68,1416.24] rot=90  count_chars=615 非空白=520 框心在内=615/615=1.0000 像素差max=0
[A6v3][rot90]  与 golden: 匹配 525/525 med=0.1389 p95=0.1944 max=0.2023 pt ；墨迹覆盖=517/520=0.9942
[A6v3][rot180] MediaBox=[0,0,1416.24,1966.68] rot=180 count_chars=661 非空白=520 框心在内=661/661=1.0000 像素差max=0
[A6v3][rot180] 与 golden: 匹配 525/525 med=0.1963 p95=0.2749 max=0.2860 pt ；墨迹覆盖=515/518=0.9942
[A6v3][rot270] MediaBox=[0,0,1966.68,1416.24] rot=270 count_chars=615 非空白=520 框心在内=615/615=1.0000 像素差max=0
[A6v3][rot270] 与 golden: 匹配 525/525 med=0.1388 p95=0.1943 max=0.2022 pt ；墨迹覆盖=517/520=0.9942
```

夹具自校验：4 份未注入夹具的渲染与 scan.pdf 逐像素 **max=0**（“显示等价”构造正确）；注入后与 scan.pdf 仍是 **max=0**（旋转路径同样零像素影响）。

**判定：通过**。① 4 份 count_chars 均 > 0（615~714）；② 框心 100% 落在旋转后应有的显示区域内；③ 与旋转后像素墨迹对照失败率 **0.58%**（3/520，四个旋转下都是同样 3 个字符：两个 `2` 与一个 `由`，属 OCR 框偏窄），远低于 5% 容限。

### 7.3 旋转的契约风险（非失败项，但必须写清）

实现**不读页面 /Rotate**：`text_layer.dart` 的 `rotation`、`media_box`、`display` 全部取自 **spans.json 的页记录**（`pageSpans['rotation']` / `['media_box']` / `['display']`）。因此：

- 若 spans 的 `rotation`/`media_box` 与页面实际 /Rotate、实际 MediaBox 不一致，实现**不报错也不告警**，照 spans 写。实测（`out_rawspans_rot90/180/270`，spans 里 rotation 仍为 0 而页面已 /Rotate）：文字层随页面一起旋转、仍压在墨迹上（墨迹覆盖 99.23%，像素 max=0），但**回读/选择顺序与屏幕阅读顺序不再一致** —— 这类不一致几何验收查不出来，只能靠“spans.rotation == 页面实际 /Rotate”的前置校验。
- 建议：把“spans.rotation/media_box 与 FPDF_GetPageRotation/MediaBox 的一致性校验 + 不一致即 warning”写进契约（Python 参考 `_rotation(page, info)` 会优先取页面值核对，Dart 侧没有这一步）。

---

## 8. 与实现者结论不一致的地方

| # | 实现者说法（出处） | 验收实测 | 差异性质 |
|---|---|---|---|
| 1 | 幂等判据写的是「`pages_stamped == 0 且 字节数不变`」（`docs/Dart文字层-实施计划.md` §A4）；`P0-交付说明.md` 记「A5 幂等 PASS，字节不增」 | Dart 侧 `pagesStamped=0` 成立，但字节 **+3 267 B**（二次）/ **+6 B**（三次），文件里出现 **2 份 5 896 B 字体程序**；同路径 Python 参考 Δ=**0** | **实质不一致**：判据未达成；“字节不增”只对 Python 成立，不能外推到 Dart |
| 2 | `docs/Dart文字层-夹具与基准.md` 记：7 个未命中 span 中「5 个是 ²，**1 个**是阅读顺序交错」 | 实测 7 个未命中 = **5 个含 ²**（#38/#46/#47/#48/#52）＋ **2 个**阅读顺序交错（#27、#40）。5+1 只覆盖 6 个 | 计数少 1（归因方向正确） |
| 3 | 未给出 span 逐字命中率的数字结论 | 严格子串口径 **54/61 = 88.52%**；字符级召回 **520/525 = 99.05%**；保序 LCS 518/525 = 98.67%；未命中集合与 Python 基线**完全相同** | 需把 88.5% 写进结论，避免“通过”被读成 100% |
| 4 | 「像素零差异」 | 零差异确认，但**原生渲染尺寸是 3934×5464 而非 3934×5463**（ceil 导致）；两文件同尺寸，按原生尺寸比也是 0。若一方先裁到 5463 再比，会因取整不同产生假差异 | 需补口径说明（本次“已知坑”未触发，但前提要写清） |
| 5 | 「四旋转已实现」（`P0-交付说明.md` 记 Python 契约含四旋转） | Dart 的矩阵与标准查看器变换一致（rot=90 时 `u=y, v=W−x` 等），4 份夹具两种口径全过；但实现**完全依赖 spans 里的 rotation/media_box**，不读页面 /Rotate，也无一致性告警 | 能力具备、**契约校验缺失**（风险项） |
| 6 | 关于字符框几何 | 字符框退化为 **0.103×0.103 pt（= size/256）**，因为合成字形是 1×1 字体单位方块；这使“字符框中心”类指标天然失真（med 21.2 pt 伪误差）。若下游用字符框做高亮/选区外框，会拿到几乎零面积框 | 设计属性，非注入缺陷；但影响下游功能与验收口径 |

---

## 9. 复跑清单（脚本 → 关卡）

| 关卡 | 脚本 | 说明 |
|---|---|---|
| 注入（通用） | `.tmp\acceptance\acc_inject.dart` | 参数化入口；需 `$env:PDFIUM_DLL` |
| A1 | `.build\accept_a1.py` / `accept_a1b.py` / `accept_a1c.py` | 回读、基线相似度、span 命中与归因 |
| A2 | `.build\accept_a2.py` / `accept_a2b.py` | 裁到 3934×5463 与原生 3934×5464 两种口径 |
| A3 | `.build\accept_a3.py` / `accept_a3b.py` | 体积差、FontFile2 去重统计、页面字体引用 |
| A4 | `.build\accept_a4b.py` / `accept_a4c.py` / `accept_pyref_a4.py` | 对象级 diff、多轮体积、Python 对照 |
| A5 | `.build\accept_a5b.py` / `accept_a5c.py` | 中心口径 vs 原点口径、嵌入字体度量 |
| A6 | `.build\accept_a6_make.py` / `accept_a6_make2.py` / `accept_a6_spans2.py` / `accept_a6_literal2.py` / `accept_a6_check3.py` | 夹具构造（两种口径）与检查 |
| 可复现性 | `.build\accept_repro.py` | 独立重跑 vs 交付产物的对象级字节对比 |
