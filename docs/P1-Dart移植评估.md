# Dart 移植评估报告（P1）

日期：2026-11 ｜ 结论：**可行，但有一处必须先验证的风险**

---

## 一句话结论

**Dart 移植的三大拼图都有对应包，体积可压到 ~25MB（对比 Python 侧 72-311MB）。**
但字体子集化包 `font_subset` 是 2026-10-12 才发布的 0.2.1 版（三个版本同一天），
成熟度未知，**必须先用真实中文字体跑通才能定案**。

---

## 三块拼图的实际情况

### 1. 识别（OCR）

| 方案 | 包 | 版本 | 平台 | 判断 |
|---|---|---|---|---|
| ML Kit 文字识别 | `google_mlkit_text_recognition` | 0.17.1（24 个版本，2022-2026） | ⚠️ **未声明 Windows** | 成熟但**可能不支持 Windows** |
| ML Kit 数字墨水 | `google_mlkit_digital_ink_recognition` | 0.16.1 | 同上 | 矢量笔迹路线 |
| PaddleOCR | `paddle_ocr_flutter` | **0.0.3** | 安卓/iOS | ❌ 版本号说明问题 |
| Tesseract | `tesseract_ocr` | 0.5.0 | 安卓/iOS | 需自带 traineddata |
| RapidOCR | — | **不存在** | — | ❌ |

**这是 Dart 移植最大的坑：识别层没有 Windows 上成熟的 Dart 包。**

`google_mlkit_text_recognition` 官方 README 未声明 Windows 支持（ML Kit 本身主要是移动端）。
如果它不支持 Windows，你面临：
  - 绕路：Dart 里 FFI 调 Windows.Media.Ocr（需要自己写 WinRT 投影，工作量大）
  - 或者：识别仍走 Python sidecar（那就失去 Dart 移植的意义）

### 2. PDF 写入（文字层）

| 方案 | 包 | 能力 | 判断 |
|---|---|---|---|
| `pdfium_dart` | 0.4.0 | **455 个 PDFium C API 绑定**，含 `FPDFText_LoadFont`/`FPDFTextObj_SetTextRenderMode`/`FPDFPage_InsertObject`/`FPDF_SaveAsCopy` | ✅ **已实测 API 齐全** |
| `pdfrx` | 2.9.0 | 查看器，README **无任何 save/write 关键词** | ❌ 不能写 |
| `syncfusion_flutter_pdf` | 35.1.41 | "written natively in Dart for creating, reading, editing" | ✅ 有商业版，社区版有条件免费 |
| `pdf` (DavidPH) | 3.13.1 | 主要生成，读取弱 | ⚠️ |

**`pdfium_dart` 是明确答案**——我之前已逐 API 验证过（本报告"附录 A"）。

### 3. 字体子集化（曾经的死结，现在有解）

| 方案 | 包 | 说明 |
|---|---|---|
| **Flutter 官方 font-subset** | `font_subset` 0.2.1 | **Flutter 官方出品，HarfBuzz 驱动，跨 Win/macOS/Linux，有 Dart API** |
| HarfBuzz FFI | `harfbuzz` 0.2.0 | 底层 FFI 封装 |

`font_subset` 用法（README 原文）：
```dart
await subsetFont(
  input: File('fonts/MyFont.otf'),
  output: File('build/MyFont.subset.otf'),
  codePoints: const [0xe047],
  optionalCodePoints: const [32],
);
```

**这直接解决了我之前判断的"Dart 生态没有现成子集化方案"。**
我之前那个判断是错的——今天第三次被数据纠正。

但风险：0.1.0/0.2.0/0.2.1 **三个版本同在 2026-10-12 发布**，
非常新，没有实战积累。且 `fetch` 模式要从 GitHub Releases 下载预编译二进制。

---

## 体积预估

| 组成 | 体积 |
|---|---|
| Flutter 引擎本身 | ~15-20 MB（你的 App 反正已经带了）|
| `pdfium_dart`（含 pdfium.dll）| ~10-12 MB |
| `font_subset`（HarfBuzz 二进制）| ~5-8 MB |
| 识别层（见下）| 0 MB（系统 API）或 0 MB（ML Kit）|
| 字库（OFL 母字体，子集化来源）| ~2-8 MB |
| **增量合计** | **~20-30 MB** |

对比 Python 方案：72 MB（激进裁剪）～ 311 MB（独立工具）。
**Dart 增量约 20-30MB，且不用带 Python 运行时。**

---

## 必须回答的问题（决定 Dart 移植是否成立）

### 问题 1：识别层在 Windows 上怎么办？

这是**唯一可能全盘推翻 Dart 方案的未知数**。三条路：

| 路 | 做法 | 代价 |
|---|---|---|
| A | FFI 调 `Windows.Media.Ocr` | 要写 WinRT 投影； Dart 无现成 winrt 包（Python 侧是我手工拼的）|
| B | `google_mlkit_text_recognition` 若支持 Windows | 需验证，官方未声明 |
| C | 自带 ONNX 模型 + `flutter_onnxruntime` 1.9.0 | 模型 16MB（RapidOCR 那套），体积仍可控 |

### 问题 2：`font_subset` 0.2.1 能处理 20902 字的中文字体吗？

需实测：子集化 3000 个汉字码位，看输出大小、耗时、字形是否保留。
（Python 侧基线：3000 字 → 0.95 MB，0.6 秒）

---

## 我的建议

**先花半天做这两个验证，再决定要不要全面移植：**

1. **`google_mlkit_text_recognition` 是否支持 Windows**（查它的平台目录/issue，或直接建 Flutter Windows 工程试跑）
2. **`font_subset` 子集化 3000 汉字**（建 Dart 命令行工程，喂 simhei.ttf，看输出）

两个都过 → Dart 移植成立，增量 ~25MB，全面开工。
任一不过 → 走 C 路（自带 ONNX 模型 + flutter_onnxruntime），或接受 Python sidecar。

---

## 附录：pdfium_dart 已验证的 API（v0.4.0）

之前从源码逐项确认过，写文字层需要的全在：

| 需求 | PDFium API | 状态 |
|---|---|---|
| 创建文字对象 | `FPDFPageObj_NewTextObj` | ✅ |
| 设置文本 | `FPDFText_SetText` | ✅ |
| 加载自定义 TTF | `FPDFText_LoadFont` | ✅ |
| **设隐形模式** | `FPDFTextObj_SetTextRenderMode(FPDF_TEXTRENDERMODE_INVISIBLE)` | ✅ |
| 逐字定位 | `FPDFPageObj_SetMatrix` | ✅ |
| 插入页面 | `FPDFPage_InsertObject` | ✅ |
| 生成内容流 | `FPDFPage_GenerateContent` | ✅ |
| 保存 | `FPDF_SaveAsCopy` | ✅ |
| 打开已有 PDF | `FPDF_LoadDocument` | ✅ |

渲染模式常量完整（`FPDF_TEXTRENDERMODE_INVISIBLE` = 3）。

## 附录：PDFium 不做字体子集化

`FPDFFont_*` 系列没有任何 Subset/Embed API——`FPDFText_LoadFont` 传完整 TTF 就嵌完整 TTF。
这就是为什么 `font_subset` 是必需的一环。