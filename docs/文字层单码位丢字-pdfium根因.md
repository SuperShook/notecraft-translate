# 文字层「单码位 Tj 丢字」根因报告：pdfium 把只含一个 code 的 Tj 解析成零字符 text object

日期：2026-11-06　｜　代码：flutter_ocr/lib/pdf/text_spans.dart（**本次未改动**，理由见 §6）

## 0. 一句话结论

big_02 目录页第 12 页（0-based 11）上，条目 `150` 只剩 `50`、行首 `第` 消失，**不是** _isWhitespace 跳码位、**不是** GetCharBox 返回 0、**也不是**行聚类把它分到别的行：那个 `1` 从来没有进入 `FPDFText_CountChars` 的范围。pdfium（149.0.7811.0、156.0.8076.0 以及 syncfusion 自带的构建，三者行为完全一致）在解析页面内容流时，**把解码后只有一个 code 的 `Tj` 解析成了一个零字符的 text object**：字符既不出现在字符表里，也无法从对象层（`FPDFTextObj_GetText` / `FPDFPageObj_GetBounds`）取回。MuPDF（pymupdf）能正确读到这个 `1`，说明 PDF 本身是合法的，这是 pdfium 的问题；任何 pdfium 公开 API 都无法在不篡改用户文件的前提下补回它，因此**本次不改 text_spans.dart**，也不为了交差做启发式硬改。

（速记：这个缺陷不是「这一页的怪事」。三本书抽样 14 页，pdfium 比 MuPDF 少 **738** 个非空白字符，**丢失数逐页精确等于该页零字符 text object 的个数**，1:1，无一例外。）

## 1. 现场：内容流里它明明在

page 12（0-based 11）的 contents 是单对象 xref 5668，30382 字节，全页只有 1 个 `BT…ET` 块，443 个 `Tm`/`Tj`。目标行（Tm y=383.76）原文逐字照抄（`.tmp/libcal/p12_content.txt`）：

```
/Suspect <</Conf 0>> BDC
9.36 0 0 6 39.12 383.76 Tm
<7B2C> Tj                       % 第
4.5601 0 0 6 52.81 383.76 Tm
<00310030> Tj                   % 10
10.65 0 0 6 65.76 383.76 Tm
<7AE080C678B180FD4F209012FF0EFF0E> Tj   % 章胆碱能传递．．
0.1882 g
3.4452 0 0 6 153.12 383.76 Tm
<FF0EFF0E … FF0E> Tj            % 32 个 ．点线
3.36 0 0 6 267.36 383.76 Tm
<0031> Tj                       % ← 那个 1，完全合法的单字符 text object
0.3529 g
4.68 0 0 6 272.4 383.76 Tm
<00350030> Tj                   % 50
EMC
```

pymupdf 对同一页 `get_text('rawdict')` 在同一 y 上给出 `'1' bbox=[266.64,404.16,270.0,411.66]` + `'50' bbox=[271.68,404.16,281.04,411.66]`；`get_texttrace()` 显示这个 `1` 是独立 text object，字号 3.36（`50` 是 4.68）。上游工具能读，pdfium 读不到。

## 2. 三次否证：不是我们代码的三条候选路径

1. **不是 _isWhitespace / 码位为 0**：探针把该页 2590 个字符全部打印（index / codePoint / tight box / loose box），`FPDFText_GetCharBox` 失败次数 0、`GetLooseCharBox` 失败 0、`cp == 0` 计数 0、无 NaN。分解：2231 个真字符 + 233 个 cp=32 的零宽生成空格 + 63 CR + 63 LF = 2590。
2. **不是行聚类把它切到上一行/下一行**：全页 x∈[262,272] 的所有 y 上只有 i=484（`5`，L=272.40）与 i=485（`0`，L=277.08）；目标行 pdfium 实际字符序列是 i=440 `1`(52.81)、441 `0`(57.37)、442 空格、443 `章`(65.76) … 482 `．`(256.48)、483 零宽空格、484 `5`、485 `0`、486 CR、487 LF —— 该行读出来就是 `10章胆碱能传递…… 50`，**行首的「第」和页码首位的「1」两个字符都不存在**。相似地，`第`(U+7B2C) 和 `日`(U+65E5) 在整页 2590 个字符里各出现 **0** 次。
3. **切段逻辑不会丢字符**（读码确认）：每个 char 必落入某个 seg，seg 非空必产出 span，因此丢失只能发生在 char 采集之前——也就是 pdfium 没给。

按内容流与字符表的逐条匹配（`.tmp/libcal/rule4.py`）：预测位置 L = x + k·a、B = y（容差 0.35pt / 1.0pt），2388 个 CID 中 2092 个命中；**未命中的 147 条全部是「只有一个 CID 的 Tj 对象」且 k=0**；逐条复查「每个单 CID 对象在其 (x,y) 是否有任何字符」→ **0/150**。

## 3. 对象层：字符真的不在对象里

`FPDFPage_CountObjects(page) = 446`，其中 text object = **443**（与内容流 443 个 Tm/Tj 一一对应）。逐个读 `FPDFPageObj_GetBounds` + `FPDFTextObj_GetText`：

```
objects=446 textObjs=443 degenerateBBox=147 emptyText=147
--- 目标行（baseline y=383.76）的 text object，按内容流顺序 ---
  #88 w=0.00 h=0.00 l=39.12  b=383.76 len=0 txt=            ← 第
  #89 w=4.56 h=0.00 l=52.81  b=383.76 len=3 txt=10 ␣        ← 10（注意 GetText 会给结尾补一个空格）
  #90 w=74.55 h=0.00 l=65.76 b=383.76 len=9 txt=章胆碱能传递．．
  #91 w=103.36 h=0.00 l=153.12 b=383.76 len=32 txt=．×32
  #92 w=0.00 h=0.00 l=267.36 b=383.76 len=0 txt=            ← 那个 1，零尺寸、空文本
  #93 w=4.68 h=0.00 l=272.40 b=383.76 len=2 txt=50
```

（`h=0.00` 是这套 OCR 文字层字体的普遍现象：所有 text object 的 bbox 高度都是 0，宽度正常。它不影响我们的 tight box 采集，也不解释丢字。）

所以对象层也没有可读的字符：`FPDFTextObj_GetText` 对这些对象返回空串，`FPDFPageObj_GetBounds` 给的是零尺寸框（原点 = 该对象的 Tm 平移）。

## 4. 决定性对照实验：触发条件是「一个 Tj 里只有一个 code」

只改内容流字节，把同一个 code 写两遍，别的都不动（脚本 `.tmp/libcal/dup1.py`，产物 `.tmp/libcal/big02_dup1.pdf`）：

| 对象 | 原始内容流 | pdfium 结果 | 改动后内容流 | pdfium 结果 |
|---|---|---|---|---|
| #92 | `3.36 0 0 6 267.36 383.76 Tm <0031> Tj` | len=0，L=R=267.36 | `… Tm <00310031> Tj` | **len=2 txt=11，R=270.72** |
| #93 | `4.68 0 0 6 272.4 383.76 Tm <00350030> Tj` | len=2 txt=50，R=277.08 | `… Tm <0035> Tj` | **len=0，L=R=272.40** |

同一页其余指标完全不变：`textObjs=443`、`emptyTextObjs=147`、`textPageChars=2590`（改前改后四个数字一模一样，只有丢字的对象换了人）。**加一个 code 就回来，减一个 code 就消失**——丢字与字形、字号、字体、codespace、我们的 box 全无关，只与「该 Tj 解码后的 code 个数 == 1」有关，判定发生在 pdfium 的内容流解析阶段。

三个不同构建的 pdfium 对同一页给出完全相同的 `446 / 443 / 147`：

| DLL | 文件版本 | 大小 | objects / textObjs / emptyTextObjs |
|---|---|---|---|
| flutter_ocr/build/native_assets/windows/pdfium.dll（当前 pin） | 149.0.7811.0 | 7176704 | 446 / 443 / 147 |
| .build/runtime/pypdfium2_raw/pdfium.dll | **156.0.8076.0** | 7381504 | 446 / 443 / 147 |
| syncfusion_pdfviewer_windows-33.2.15 自带 | （无版本资源） | 4652032 | 446 / 443 / 147 |

即：**升级 pdfium 也不解决**（至少升到 156 不行），这不是我们 pin 了个坏版本的问题。

## 5. 影响面量化：14 页抽样，1 字符 : 1 个零字符对象

口径：pdfium 用 `FPDFText_CountChars` + `FPDFText_GetUnicode` 逐字读，剔掉 0x20/0x0A/0x0D/0x0B/0x0C/0xA0；MuPDF 用 `page.get_text('rawdict')` 逐 char 读，剔掉 `isspace()`。

| 书/页 | MuPDF 非空白 | pdfium 非空白 | Δ | 该页零字符 text object |
|---|---|---|---|---|
| big_02 p11 | 2378 | 2231 | 147 | 147 |
| big_02 p12 | 21 | 19 | 2 | 2 |
| big_02 p13 | 1280 | 1222 | 58 | 58 |
| big_02 p100 | 5061 | 5046 | 15 | 15 |
| big_02 p400 | 3441 | 3433 | 8 | 8 |
| text_bm_02 p11 | 417 | 409 | 8 | 8 |
| text_bm_02 p12 | 913 | 902 | 11 | 11 |
| text_bm_02 p13 | 874 | 859 | 15 | 15 |
| text_bm_02 p100 | 1074 | 1016 | 58 | 58 |
| big_01 p11 | 295 | 260 | 35 | 35 |
| big_01 p12 | 793 | 753 | 40 | 40 |
| big_01 p13 | 1137 | 1046 | 91 | 91 |
| big_01 p100 | 1063 | 954 | 109 | 109 |
| big_01 p400 | 997 | 856 | **141** | 141 |
| 合计 | 19744 | 19006 | **738** | 738 |

14 页 19744 个非空白字符里丢 738 个（**3.7%**），最坏的 big_01 p400 一页丢 141/997（**14.1%**）。Δ 与零字符对象数 **逐页 1:1 相等**，说明这些对象每个恰好吞掉 1 个字符（没有一个吞 2 个或 0 个）。

## 6. big_02 目录页 p12 的可见损失（本次验收的那一页）

把这 147 个零字符对象的位置与 MuPDF 的字符 bbox 对齐（`.tmp/libcal/p12_entries.py`，容差 1.6pt / 2.2pt），得到：**163 行文本里有 33 个目录条目被破坏，23 条丢掉行首的「第」**，其余丢掉页码首位或点线里的一个字符。原文 vs pdfium 实际（`□` = 被吞掉的字符）：

```
TRUE=第21 章止血和血栓形成        | PDFIUM=21 章止血和血栓形成
TRUE=第22 章造血系统．．．…      | PDFIUM=22 章造血系统．．．…
TRUE=第29 章甲状腺                | PDFIUM=29 章甲状腺
TRUE=第33 章氨基酸递质类．．…    | PDFIUM=33 章氨基酸递质类．．…
TRUE=第41 章镇痛药                | PDFIUM=41 章镇痛药
TRUE=1 50                         | PDFIUM=50         ← 就是这次报的 150
TRUE=2 82                         | PDFIUM=82         ← 282
TRUE=7 39                         | PDFIUM=39         ← 739
TRUE=7 60                         | PDFIUM=60         ← 760
TRUE=26 2                         | PDFIUM=26         ← 页码首位在内容流里排在后面
```

也就是说：上一个代理在**解析层**补的那 7 条，根因就在这里；文字层本身永远拿不到这些字符，所以它们「不补就错」是 pdfium 的必然后果，不是我们抽取代码的 bug。

## 7. 用户可见效果

- **目录页码**：三位数页码丢首位（150→50、282→82、739→39），两位数页码在部分行也会丢（126→26），`第N章` 丢掉 `第`（`第21章`→`21章`）。解析层若按「数字 + 章」的版式猜补，能救一部分，但 `150 vs 50` 这种必须靠版式推断，永远不如字符串本身可靠。
- **复制文本**：选中一段文字复制出去，会缺字（丢的首位数字常常在最容易被误解的位置），粘贴后用户看到的是 `50` 而不是 `150`。
- **检索**：搜 `150`、`第21章` 在这类书里搜不到命中，因为文字层里根本没有这些字符串；反过来搜 `50` 会命中一堆本不该命中的东西。
- **不是本仓库引入的**：同一页用 MuPDF 读完全正常，说明这些 PDF 的文字层是好的；问题只出在 pdfium 的解析与 pdfium 的字符表。

## 8. 为什么本次不改 text_spans.dart

我们这层能拿到的字符只有两个来源，两条都被堵死：

1. `FPDFText_CountChars` / `FPDFText_GetUnicode` / `FPDFText_GetCharBox` / `FPDFText_GetLooseCharBox` / `FPDFText_GetBoundedText` / `FPDFText_GetCharIndexAtPos` —— 字符不在表里，取不到（`GetBoundedText([260,375,285,395])` 只返回 `50`；命中测试在 tol=0.5/2/5 全为 -1）。
2. `FPDFPage_CountObjects` / `FPDFPage_GetObject` / `FPDFPageObj_GetBounds` / `FPDFTextObj_GetText` —— 对象还在，但零字符：GetText 空串、bounds 零尺寸。
3. 换渲染/抽取后端：`pdf_document`（pdf.js port 12.0.0，我们已有的渲染依赖）在 `lib/` 里没有任何 `getTextContent`/`textContent` 实现（grep 无结果），换后端不是一句话的事，且远超本次「只改 text_spans.dart」的边界。

在文字层做启发式补字（比如「页码列前有空隙就补个 1」）等于往用户的文档里写不存在的字符，属于**制造错误数据**，比丢字更难排查——所以不做。**结论：这是 pdfium 的缺陷，不是我们的 bug；本次不引入任何代码改动。**

## 9. 替代方案（按性价比排序）

1. **上游定位/上报**：触发条件已被压到最小形态——「一个 `Tj` 解码后只有一个 code」→ 零字符 text object。可直接作为 pdfium issue 的最小复现（把 `<0031>` 改成 `<00310031>` 就正常，见 §4），并附本页内容流片段。
2. **产品层兜底**（推荐，已有落点）：在 `lib/toc/**` 的解析层做版式推断（上一个代理已做，本报告为其提供根因背书）。要点：`第N章` 缺 `第` 可按「数字+章」正则补回；页码缺首位无法从文字层恢复，只能靠「目录页编号单调递增 + 与正文页数上限比较」这类跨条目约束推断，属于启发式，应可关闭。
3. **换抽取后端**：MuPDF（pymupdf 侧已验证正确）或 Poppler 的文字抽取；需要新建 FFI 后端 + 一套坐标/span 口径的对齐，超出本次边界。
4. **自建内容流解析**：从 PDF 里自己解 contents + 字体 CMap + `/W`，作为「pdfium 字符表为空但对象存在」时的补字来源。技术上可行（对象原点、字号、字体名都能从 pdfium 拿到，缺的只有 code 序列），但工作量大、风险高，不建议现阶段做。

## 10. 门禁与验证（本次未改代码，全部与修前同口径）

**本次未改一行代码**，所以下面四条门禁与修前同一口径；`text_spans.dart` 的内存修复 `kTextLayerPagesPerOpen = 64`（`flutter_ocr/lib/pdf/text_spans.dart:228`）原样保留，未触碰。

1. **静态检查**：`cd flutter_ocr && flutter analyze lib test`
   ```
   Analyzing 2 items...
   No issues found! (ran in 2.9s)
   ```
   （两次跑都为 0 issue：一次在临时探针还在树里时 `No issues found! (ran in 3.8s)`，一次在探针删净后 `(ran in 2.9s)`。）
2. **全量测试**：`cd flutter_ocr && flutter test`
   ```
   01:09 +497 ~1: All tests passed!
   ```
   即 **497 passed / 1 skipped**，与基线一字不差（只多不少）。
3. **同步清单**：
   ```
   > powershell -NoProfile -ExecutionPolicy Bypass -File scripts/gen_sync_manifest.ps1
   manifest written: G:\OCRPDF\docs\android-sync-hashes.txt
   entries: 39

   > powershell -NoProfile -ExecutionPolicy Bypass -File scripts/check_sync.ps1
   RESULT: all in sync
     files checked: 39 source, 4 assets
   ```
   （注：直接 `powershell -File scripts/xxx.ps1` 会被本机 ExecutionPolicy 拒绝——`UnauthorizedAccess`，`about_Execution_Policies`；必须带 `-ExecutionPolicy Bypass`，不是脚本问题。）
4. **内存（1685 页 big_01 整本文字层抽取）**：临时探针直接量 `ProcessInfo.maxRss`（走公开入口 `forEachPageSpansFromTextLayer`，即 64 页一段重开句柄的真实路径），探针已删。
   ```
   MEMPROBE pages=1685 spans=142936 maxRssMb=617.1 elapsedMs=28676
   00:28 +1: All tests passed!
   ```
   对照 11-05 的修后基线（`.tmp/memprobe/aft_big_01.json`，同一台机、同一条 64 页分段路径）：`peak_ws_mb=618.2`、`spansElapsedMs=27196`。**617.1 MB vs 618.2 MB，差 1.1 MB（0.2%），远低于 700 MB 上限**，符合「同量级」。

### 10.1 关于 `.tmp/memprobe.py` 的两个非等价读数（如实记录）

- **pipeline 模式**（`python .tmp/memprobe.py big_01.pdf verify_big01`）：`peak_ws_mb=1916.0`、`secs=169.1`、`out_bytes=726452568`。这个数字**不能**用来判断文字层抽取是否退化：它跑的是 toc_app 的完整流水线，而 big_01.pdf 本身就有文字层（日志 `阶段 1/3 · OCR：输入已有文字层（1685/1685 页，100.0%），跳过 OCR`），峰值来自「读 726 MB 输入 + 在内存里拼一份 726 MB 输出副本」（输出 PDF 与输入仅差 532 字节），与 `text_spans.dart` 无关；同一份代码在 11-05 没有留下可比的 pipeline 读数。
- **analyze 模式**（修前基线用的就是它，`aft_big_01.json`: `out_bytes=0`、`peak_ws_mb=618.2`）：今天复跑 2 秒即退出、不做任何事——`toc_app.exe` 这两天被重编过（另一个代理改 `lib/toc/**` 后重建），`analyze` 入口已不再跑管线段落（日志只剩三行 non-interactive 说明 + `auto run finished (mode=analyze ...) quitting`）。`toc_app/` 禁改，我修不了这一条，所以改用上面第 4 条「直接量 `ProcessInfo.maxRss`」给等价证据——那恰好是被 `kTextLayerPagesPerOpen` 保护的那条路径，比整条流水线的数字更贴近这个门槛要问的问题。

## 11. 本次「没做到的」

- 第 1 条验收（`big_02 p12 的 150/135/282/688/739 从抽取层就正确`）**做不到**，原因见 §8；给出的是替代路径 §9。
- 第 2 条验收（三本 × 5 页 before/after span 文本对照）在没有代码改动的前提下退化为「无回归」证明：本次一行代码都没动，`flutter test` 全绿即回归面为零；真正有价值的对照换成了 §5 的 **pdfium vs MuPDF** 字符账目（那才是这个 bug 的证据面）。
- 未验证：其它 PDF 生成器（非这条 HiddenHorzOCR 流水线）产出的文字层是否也踩同一个坑；只测了三本同源书。
