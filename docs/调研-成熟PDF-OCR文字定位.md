# 成熟 PDF OCR 文字定位调研

状态：ready。仅新增本报告，未修改产品代码。

## 结论
成熟系统使用 OCR 的行/词框与基线决定位置，再用字体 advance（自然宽度）及水平缩放拟合；字符框不是必要输入。不可见文本仍写入合法 Unicode/CMap 字体，并用 Tr=3 隐藏。PaddleOCR 默认输出四点检测框和 transcription，不是字符框。每行一个对象是本项目的兼容性选择，不是 PDF 要求。

## 一手源码证据

### OCRmyPDF/fpdf2
源码：https://github.com/ocrmypdf/OCRmyPDF/blob/main/src/ocrmypdf/fpdf_renderer/renderer.py，Fpdf2PdfRenderer._render_line。源码 379-387 行明确：建立 baseline matrix，变换每个 word bbox，并沿基线水平缩放。565-601 收集 WORD 并从 bbox 取宽度；640-661 用 pdf.get_string_width 计算 natural width，再以 word_width/natural_width*100 计算 Tz。287-296 使用 TextMode.INVISIBLE。618-638 说明不可见 Latin/CJK 采用 1:1 编码，避免 ligature 破坏 ToUnicode。

### Tesseract
源码：https://github.com/tesseract-ocr/tesseract/blob/main/src/api/pdfrenderer.cpp，TessPDFRenderer::GetPDFTextObjects。365-374 遍历 block 并写 BT、3 Tr；379-383 取 textline baseline；411-417 取 word baseline 和 word_length；420-435 用 Tm/Td；440-455 每词字体大小；462-488 聚合 symbol 为 UTF-16BE，按 word_length 和字符数算 Tz，并用 TJ 写出。519-679 建立 GlyphLessFont Type0/CIDFont。文件头 50-92 解释：不可见 glyph 仍需要字体和 CMap 才能复制/定位。351-354 的 TODO 明确 text object 边界可另行组织。

### PaddleOCR
源码：https://github.com/PaddlePaddle/PaddleOCR/blob/main/tools/infer/predict_system.py。sorted_boxes（162-180）按框排序；结果 JSON（244-249）为 {transcription, points}，points 是四点 dt_boxes。128-131 按 quad 框裁切。默认系统输出没有字符框。

### PDF API/spec
PDF 32000-1:2008：https://opensource.adobe.com/dc-acrobat-sdk-docs/pdfs/PDF32000_2008.pdf，Text operators/state：Tm 设置矩阵、Td 移动、Tj/TJ 显示字符串、Tz 水平缩放、Tr=3 invisible。规范允许 BT…ET 中多个操作，未要求一行一个对象。PDFium 官方 API：https://pdfium.googlesource.com/pdfium/+/refs/heads/main/public/fpdf_edit.h；FPDFPageObj_CreateTextObj、FPDFText_SetText、FPDFPageObj_SetMatrix、FPDFTextObj_GetMatrix。

## 逐项回答

1. 盒子/字符框/字体/图像：OCRmyPDF 和 Tesseract 都以行/词框（及基线）为几何输入并结合 font metrics；Paddle 默认四点框+文本。图像只是底图（Tesseract 代码的 /Im1 Do），不是语义定位。字符框不是必要输入（推断）。
2. selectable/highlightable：真实 Unicode 字符串、合法嵌入字体、CMap/ToUnicode、正常 text matrix；Tr=3 只隐藏墨迹。不要把每字符任意 Tm/TJ，提取器依赖编码、矩阵和间距重建顺序。
3. 一行一个 text object：产品/兼容性选择，不是 PDF 要求。Tesseract 按 block，OCRmyPDF 按 line/word 组织。

## 可迁移架构（当前约束）
1. Paddle 输出四点框+transcription，按阅读顺序聚合行；保留旋转角和原框。2. 将四点投影到基线坐标，求 origin、angle、line height、target advance；旋转行不能只用轴对齐 bbox。3. 选覆盖整行 Unicode 的嵌入字体；Dart 当前 font advances 作为 naturalAdvance。4. 建立一个 pdfium text object，设置字体/字号/矩阵；一次水平缩放 targetWidth/naturalAdvance（若 API 无 Tz，将缩放并入 text object matrix）。5. 写完整行 Unicode 和 ToUnicode，Tr=3 隐藏；对象边界固定一行。6. 用 PDFium/现有提取路径验收复制文本、行高亮矩形、旋转方向、阅读顺序。此路径不需要 Rust，也不是参数调优。

## 决策表
|方案|几何|风险|结论|
|每字符 Tm/TJ|字符框（Paddle默认无）|当前实验已破坏提取/高亮|否|
|每词对象|词四点框+advance|对象碎片、顺序风险|备用|
|每行一个对象|聚合框+基线、整行 advance|低|推荐|
|图像对齐|像素|不产生 selectable text|仅底图|
|纯轴对齐 bbox|bbox 宽度|旋转/斜行误差|不作唯一真值|

## 不可能及原因
- 仅凭 Paddle 默认四点框不能保证逐字符边界/逐字高亮：没有字符框，且 shaping/kerning 使 advance 不等于墨迹。
- 任意字体不能同时保证 OCR 框宽度、自然 advance、零形变；必须允许水平缩放或接受折衷。
- 不可见文字不能同时是像素级视觉真值和精确字符边界；选择仍按 glyph metrics/矩阵。
- Adobe 中文层不是真值，只能作对照。
- 不引入 Rust 不能直接复用 Rust layout engine；应在现有 Dart/pdfium API 实现。

## 事实与推断边界
源码函数和行号是来源事实；推荐架构、字符框非必要、当前实验导致破坏是工程推断/委托方约束，不冒充上游事实。上游行号随提交变化，链接指向主干。

## Evidence
报告文件：G:/OCRPDF/docs/调研-成熟PDF-OCR文字定位.md；产品文件修改：0。引用 URL：OCRmyPDF renderer、Tesseract pdfrenderer、PaddleOCR predict_system、Adobe PDF 32000、PDFium fpdf_edit.h。