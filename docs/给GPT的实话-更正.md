# 给接手 AI（GPT）的实话更正 —— 请以此为准

> 2026-11-16 更新：已加入长中文行像素字距测量，原有整行页面文字对象写入器保持不变。四种假书的真实 PDF 验证结果和适用限制见 [中文文字层字距修复](修复-中文文字层字距.md)。验证使用真值文本隔离几何，未运行完整 Flutter 套件或 GUI 框选验收。

> 本文取代 `docs/求助-逐字定位偏差.md` 与 `docs/交接说明-HANDOFF.md` 中
> **一切关于「文字层碎裂 / Form XObject / 逐字 Tm / 改善 61%」的内容**。
> 那些是前一个 agent 用自造原型 + 乱码产物测出来的误报，不是产品事实。
> 用户原话：「给 GPT 一个实话而不是编织出来的谎话他才能正常工作」。

## 0. 一句话现状

**产品没有碎裂 bug。** 现行实现一直能整行选中、有蓝框、能搜能复制。
真问题只有一个：**行尾累积约 5–6pt 的横向偏移**（选中框右端比印刷字短）。
它是「按整行框均匀铺字」这个规则的固有产物，不是 bug，也不是写层写法造成的。

## 1. 产品实际是什么（逐条可核对）

| 项 | 值 | 证据 |
|---|---|---|
| OCR | 纯 Dart 移植的 PaddleOCR：**det = PP-OCRv6_det_small**（2026-11-27 由 v4 换装）、cls = mobile v2.0、rec = PP-OCRv6_small | `onnx_ocr.dart:389` `recModel = RecModel.v6Small`；exe 打印 `[model] recModel=v6Small file=ppocrv6_small_rec.onnx chars=18708` |
| 界面文案 | 「引擎 PP-OCRv4 中英混合」已改为 v6（原为硬编码过期字符串） | `toc_page.dart:2310` |
| det unclipRatio | **2.0**（老库备份是 1.6；PaddleOCR 官方默认 2.0，MinerU 用 1.6） | `onnx_ocr.dart:362`、`det_postprocess.dart:50`；老库 `.tmp/eng/bak_ocr_test/onnx_ocr.dart:201` |
| 输入数据 | **整行一个 `bbox_px`**，rec 只给文字、不给逐字位置 | `toc_add.dart:1270-1281` |
| 排版公式 | `size=boxH`、`natural=Σ width1000(ch)*size/1000`、`k=boxW/natural`、`第i字 x = x0 + Σ(width[j]*k)` | `layout.dart:313-347` |
| 写层 | pdfium `FPDFPageObj_CreateTextObj` → `SetText` → `SetMatrix` → `3 Tr` 隐形 → `FPDFPage_InsertObject`，**一行一个页面文字对象** | `text_layer.dart:655-672`，从仓库第一个提交起没变过 |

## 2. 与 Python 原版（`src/ocrpdf/`）的关系

**位置逻辑逐行相同。** `src/ocrpdf/inject/_layout.py:76-120` 与 `flutter_ocr/lib/pdf/layout.dart:286-348`
是同一份代码移植（常量、注释都一样）。两版产物实测都是**字距完全恒定**：
Python 10.64pt × 9 段、Dart 10.68pt × 9 段，波动 0.00。

**不同的部分**（是「Python→Flutter 整体搬家」带出来的，不是为修偏移）：

| | Python 原版 | Dart 产品 |
|---|---|---|
| OCR 引擎 | rapidocr / winocr（Python 包） | 纯 Dart 重写 |
| 字体 | fontTools 子集化真实字体 | 自合成最小 CID TrueType（等宽 1000/500） |
| 写入库 | pikepdf | pdfium FFI |
| 内容流 | 每字 `Tm <CID> Tj` 全塞进 **Form XObject**，页面只加 `Do` | 页面 text object，一行一个 `[<hex>] TJ` |
| **选中蓝框** | **没有**（字在 Form 里，可搜可复制但不画高亮） | **有** |

**「改成能选中」= 从 Form XObject 改成页面 text object**，pdfium 的写法天然带蓝框。
字体/内容流/写入库的更换是换库换语言的连锁结果，不是为选中特意设计。
**这些改动全都没碰 `k=boxW/natural`**，所以偏移比例两版一样。

实测（同一假书真值、同一判卷口径）：

| | Python 原版 `--engine rapidocr --dpi 200` | Dart 产品 |
|---|---|---|
| 逐字误差中位 | 2.60pt | **2.47pt** |
| 行尾误差中位 | 6.29pt | **5.23pt** |
| 文字长度 | 1664 | 1711 |

Python 原版**没有更准，反而略差**；且 Form XObject 会丢蓝框。

## 3. 偏移的成因（能确定的 / 不能确定的）

正确判卷：F1 假书逐字真值、**按文字内容匹配行**（真值 42 行、产品 40 行，按行号硬对齐会全错）、
**绝对逐字 x 误差**、同时报行首/行尾。

| 指标 | 现行产品 |
|---|---|
| 左缘差中位 | −0.25pt（起点准） |
| **右缘差中位** | **−5.51pt** |
| 产品行宽 / 真值行宽 | **0.9881** |
| 产品字距 / 真值字距 | **0.9881**（与行宽比完全一致） |
| 逐字误差 | 首 +0.17pt → 尾 −5.37pt，单调累积 |
| 行尾中位 / p90 | 5.23pt / 6.24pt |

**能确定**：`k=boxW/natural` 把 det 给的整行框严格等比例摊到每个字；
det 框比真实文字行短约 1.19%，缺口均摊 → 每字窄 0.128pt → 42 字累成 ~5.4pt。

**不能确定（别当结论）**：这 1.19% 是 det 检测偏短、unclip 系数、还是字体宽度表不准，
**三者没拆开测过**。前一个 agent 说过「来自 det」是推断过头。

## 4. 前一个 agent 的误报清单（全部作废，别重试）

| 误报 | 真相 |
|---|---|
| 「逐字 Tm 改善 61%」 | 无留档、无法复现，作废 |
| 「Form XObject 38/38 没碎，结构可行」 | 那份 `F1_form_final.pdf` 全塞 `<0001>`，文字层是「识识识…」乱码，与基线全文一致率 **0.007** |
| 「碎成 302 段 / 108 段」 | 全是自造原型产物（CID 与词框数量不等、被 `min()` 截断、插换行），**产品从未碎过** |
| 「判卷三指标通过」 | 只看 `textlen/lines/spans`，**从没做全文逐字比对**；且按行号硬对齐 |
| 「Adobe/出版社层 50 页一致率」 | 可作相对变化参考，**不能当真值**（用户明确：「不要信 adobe dc 留下来的东西」，那层有 α→a、β→B 错字，框序乱） |
| 「PdfCraft 的 padding 修偏移」 | 原文修的是**识别时首尾字母被裁**（`The`→`he`、句号丢），结果 clip 回原框，**文字层几何不变**；移植实测中英两本：只撑裁剪图 0 效果、撑 det 框劣化 20–30pt |
| `FPDFText_SetPositions` 会碎 | 这个是**真的**实测过（40→1459 行），但它是另加的实验 API，**产品根本没用它** |

**判卷铁律**：只用自制假书 `*_truth.json`（内容与坐标都是自己生成的）；
必须同时看 ① 全文逐字相同 ② 行数/span 数不变 ③ 绝对逐字误差（含行尾）。
离线算出的改善不算数，必须量**产品实际产出的 PDF**。

## 5. PdfCraft 到底值不值得借（用户问过，如实答）

它是 **Rust 应用 + `ocrs`/`rten`**（`crates/ocr/Cargo.toml`），`ocrs` 模型
**CC-BY-SA-4.0** 且只读拉丁；中文靠**外部 tesseract 进程**。
**代码组件无法搬进 Dart/pdfium 栈**（要加 Rust 工具链 + 各平台 FFI = 换整套 OCR 引擎）。

它的成熟之处是**数据粒度**：`ocrs.rs:181-197` 的 `detect_words` → `find_text_lines` → 每词
`bounding_rect()`，输出 `Word{text, rect}`；写层按词框逐词摆字（`lib.rs:403-460`），
**不存在整行均匀铺满**。这与我们「整行一个框」是数据模型差异，不是 PDF 写法差异。

可借的两点（都不需要引 Rust 库）：
1. **词级数据契约**：让 OCR 阶段产出可信 `Word{text, rect}` 并传到写层。
   注意：`CalRecBoxes` 的框太粗（官方注释写明是给版面分析用的），F1 实测比均匀铺字**劣化 140%**，不能直接拿来当 rect。
2. **识别前给行框加 padding 救回被切的首尾字母** —— 但这是**识别质量**修复，与选中框偏移无关（见 §4）。

**不要照抄**：逐词 `Tm` / Form XObject / 每字对象 / TJ 位移 / `Tz`+`Td` / SetPositions。
PdfCraft 用**自己的渲染器**验证，不代表 MuPDF/Acrobat；我们这边实测要么等价、要么丢蓝框、要么碎。

## 6. 还剩哪些值得做（按性价比）

1. **假书真值下的 unclip 参数扫描**（1.6 / 2.0 / 2.4，或 det 框右缘修正）——最便宜，
   且能定位「1.19% 是不是 det 参数」。已有 50 页真书相对数据：1.6→2.0 英文右缘 0.49→0.39pt、
   中文 1.28→1.07pt，但参照是 Adobe 层，且没用假书逐字真值验过。
2. **让 OCR 阶段产出可信词框**（换引擎或训练，不是抄 `CalRecBoxes`）。
3. 词框到位后再验「逐词摆字」能否保住整行选中与蓝框。

**不要做的**：在写层乘全局校准系数（四本假书最优值互相矛盾，F1 需 1.013、F2 需 0.999）；
用 CTC 帧号当逐字位置（官方口径 F1 劣化 140%）。

## 7. 可复现的脚本与产物（都在本机，未入库）

- 判卷（正确口径）：`.tmp/fakebooks/final_verify.py`、`verify_correct.py`
- 成因反推：`.tmp/fakebooks/diagnose_drift.py`、`diagnose_box.py`、`dbg2.py`
- Python 原版对比：`.tmp/python_original_run/compare.py`、产物 `F1_python_out.pdf`
- 中英 padding 实验：`.tmp/padtest/`（`gen.py` 造两本假书、`eval3.py` 逐位判卷）
- 产品基线产物：`.tmp/fakebooks/F1_fresh_textlayer.pdf`
- 假书夹具（已入库）：`fixtures/`、手写夹具 `fixtures/handwriting/`

## 8. 当前门禁状态

`flutter analyze` 0 issue；`flutter_ocr` +402 ~22 全过；`toc_app` +155 ~2 全过；
43 源 / 7 资产 all in sync。产品源码无实验代码残留。
