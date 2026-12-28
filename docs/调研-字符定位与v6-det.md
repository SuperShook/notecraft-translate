# OCR 字符定位与 PP-OCRv6 检测器调研

> 状态：ready；仅新增本报告，未修改应用代码或测试。未运行阅读器验证高亮行为。

## 结论

- CTC forced alignment（Viterbi 或 forward-backward）可在不重训条件下把已知目标文本与 rec logits 对齐，得到每字符对应的 CTC 帧区间。它输出时间轴定位估计，不是字形的真实墨迹边界。须拥有 logits；仅 argmax/帧编号不足以作真正 forced alignment。
- 最先原型：保留当前识别文本与 logits，针对中英混合、纯 CJK、标点、空格与斜行样本做 CTC 对齐，再反算 rec crop 的 resize/padding，将帧段投到检测框的局部基线坐标；与等分字距、字体 advance、本地 `cal_ocr_word_box` 基线做真值 A/B。先不写 PDF。复杂度约 O(T·U)，T 是时间步、U 是目标字符数。
- PaddleOCR `CTCLabelDecode` 的 `return_word_box` / `get_word_info` 与 `cal_ocr_word_box` 能无重训给帧号派生粗框，但不是精确字符框。仓库 `docs/文字层-已验证事实.md:115-140` 记录此公式在其均匀中文真值上劣于均匀铺字；是本地记录，不外推为所有场景结论。
- Tesseract `ResultIterator` 的 `RIL_SYMBOL` 可直接取识别器符号框，不需重训 Tesseract；但这是更换/并行使用引擎的几何输出，不是 Paddle logits 的 alignment。连通组件及 x 投影在干净水平行可做低成本 baseline，面对中文笔画粘连、拉丁连字/间距、标点、斜行和表格线不稳。
- 官方 PP-OCRv6 small detector 存在：配置 `configs/det/PP-OCRv6/PP-OCRv6_small_det.yml` 的 `Global.model_name` 是 `PP-OCRv6_small_det`。官方有匹配 small tier detector，但本仓 v4 det/cls 与 v6 rec 的混搭是否可用，须检查 ONNX 输入输出、预处理、DB 后处理、类别/方向及坐标契约；版本名称不能证明完全兼容。当前本地有 `.tmp/v6_small_det_yml` 配置副本，但未证明可用权重和完整集成。
- PDF 规范允许一个文本对象内多条 text operator；TJ 可含字符串和数字间距，Tz 只提供统一水平缩放。逐字符非均匀位置不能由一个 uniform Tz 表达。TJ 技术上允许字距调整，不等于 PDFium/阅读器会给出预期连贯选区；须目标阅读器实测复制、搜索、逐字框、选区高亮与阅读顺序。
- 不建议随机扫 unclip/阈值：它改变检测框与 crop，并不增加字符级观测。先固定真值、坐标逆变换和 alignment 信息增益，再调模型参数。

## 算法对比

|方案|无重训|输出|约束/成本|
|---|---|---|---|
|CTC forced alignment|是，需完整 logits 与目标文本|目标字符对应帧段/后验|需正确转录；重复字符需 blank 状态；padding、裁剪变换、非等宽字符造成系统误差；帧段不是 glyph 边界|
|Paddle CTC return_word_box|是|按有效列编号推导词/字粗框|语言分组与时间列均分；必须反算 rec 输入变换；不是额外字符框检测头|
|Tesseract symbol box|对 Tesseract 无需训练|ResultIterator 的 RIL_SYMBOL 框|更换/并行引擎，受其分割/识别质量制约，不直接复用 Paddle logits|
|连通组件/投影切分|是|图像组件或投影谷|中文笔画可能断裂/粘连；拉丁 kerning、标点、斜行和噪线易误分；仅清洁行 baseline|
|专用字符 detector|通常需训练或另找现成模型|视觉空间字符框|要有字符级标注/模型；普通行文本 detector 不自动输出字符框|

CTC 对齐可将 blank 插入目标 token 序列，在每帧 log-softmax 上用动态规划求最优路径并回溯字符状态跨度；需正确处理相邻重复 token 的跳转限制。forward-backward 可给边际后验，但不消除 CTC 时间分辨率与视觉几何差异。混合 CJK/Latin 不应假设每字宽相同。字符粒度还需界定 Unicode grapheme、组合符、代理对与 PDF 编码。

## 一手来源

### PaddleOCR
- PP-OCRv6 算法说明（系列 tiers）：https://github.com/PaddlePaddle/PaddleOCR/blob/main/docs/version3.x/algorithm/PP-OCRv6/PP-OCRv6.en.md
- 官方 small detector 配置：https://github.com/PaddlePaddle/PaddleOCR/blob/main/configs/det/PP-OCRv6/PP-OCRv6_small_det.yml；`Global.model_name` 为 `PP-OCRv6_small_det`。检测配置目录：https://github.com/PaddlePaddle/PaddleOCR/tree/main/configs/det/PP-OCRv6
- `ppocr/postprocess/rec_postprocess.py`：`CTCLabelDecode.decode(return_word_box=True)`、`get_word_info`，从有效 CTC 列生成 word/char grouping；这是帧派生几何，不是专门训练的字框头。https://github.com/PaddlePaddle/PaddleOCR/blob/main/ppocr/postprocess/rec_postprocess.py
- `ppstructure/utility.py::cal_ocr_word_box`：按 `col_num` 均分框宽，帧列中心映射成粗略框；用途为 OCR word-box/结构处理。https://github.com/PaddlePaddle/PaddleOCR/blob/main/ppstructure/utility.py
- `tools/infer/predict_system.py::sorted_boxes` 排序检测框，系统默认输出文本和检测四点框，不是字符框。https://github.com/PaddlePaddle/PaddleOCR/blob/main/tools/infer/predict_system.py
- 官方模块说明：https://www.paddleocr.ai/main/en/version3.x/module_usage/text_recognition.html 与 https://www.paddleocr.ai/main/en/version3.x/module_usage/text_detection.html。模块可独立配置不等于本仓自研 ONNX runner 跨代际自动兼容。

### Tesseract
- `include/tesseract/resultiterator.h` 的 `GetBoundingBox(PageIteratorLevel,...)` 可请求 `RIL_SYMBOL`；这是符号级识别区域 API：https://github.com/tesseract-ocr/tesseract/blob/main/include/tesseract/resultiterator.h
- 遍历/区域实现：`src/ccmain/resultiterator.cpp` https://github.com/tesseract-ocr/tesseract/blob/main/src/ccmain/resultiterator.cpp
- `src/api/pdfrenderer.cpp::TessPDFRenderer::GetPDFTextObjects` 以基线、word length 和字符数生成 PDF 隐形文字与水平缩放，按词/符号组织；并非从逐字符真值框拟合：https://github.com/tesseract-ocr/tesseract/blob/main/src/api/pdfrenderer.cpp

### OCRmyPDF / PDF
- OCRmyPDF `src/ocrmypdf/fpdf_renderer/renderer.py::Fpdf2PdfRenderer._render_line` 使用行基线/word bbox 和字体自然宽度求水平缩放，位置以行/词几何为主：https://github.com/ocrmypdf/OCRmyPDF/blob/main/src/ocrmypdf/fpdf_renderer/renderer.py
- OCRmyPDF `src/ocrmypdf/_hocr.py` 按 hOCR box 与字体自然宽度计算 horizontal scale：https://github.com/ocrmypdf/OCRmyPDF/blob/main/src/ocrmypdf/_hocr.py
- Adobe PDF 32000-1:2008 文本运算符章节定义 `BT/ET`、`Tm`、`Td`、`Tj/TJ`、`Tz`、`Tr`；同一文本对象可有多个操作；Tr=3 控制不可见绘制，不生成字符边界：https://opensource.adobe.com/dc-acrobat-sdk-docs/pdfs/PDF32000_2008.pdf
- PDFium 编辑 API 包含 text object/text/matrix 接口：https://pdfium.googlesource.com/pdfium/+/refs/heads/main/public/fpdf_edit.h。规范/API 不保证人工 TJ 间距在所有阅读器的 selection highlight 表现。

## 当前仓库证据与行动

`docs/给GPT的实话-更正.md:20-25` 记载产品 rec 为 PP-OCRv6_small、det/cls 为 v4 ONNX，输入文字层为整行 bbox + 文本。`docs/文字层-已验证事实.md:115-140` 记录官方粗框算法与仓内真值 A/B。`.tmp/v6_small_det_yml` 是配置副本；它首行指示 small detector 名称，但本次未核实本地权重是否可运行。

推荐步骤：
1. 建固定真值样本，覆盖中英混排、CJK、拉丁、标点空格、倾斜、粘连、裁剪/方向。
2. 将 forced alignment 帧区间逆变换至 crop，再投影到检测四边形基线；分层报告字符 x 边界 median/p90/max、失败率/低置信率，对比均匀铺字、字体 advance、Paddle 粗框。
3. 仅当 alignment 有稳定净收益，才试单行对象内 TJ 字距或 glyph matrix；检查 Unicode/CMap、复制/搜索、PDFium char boxes、阅读器选区连续性、行尾与阅读顺序。保留低置信回退。
4. 对 v6 detector 先核对 ONNX tensor/预处理/输出与 DB 后处理接口，再做固定书页 detector 和端到端对比；cls 单独核方向标签、旋转及输入契约。接口不符就需要适配/转换或整体切换，不能以阈值随机扫描替代。

## 事实/推断界线

- 事实：列出的上游函数、配置与 API 存在；本仓说明文件记载当前模型搭配及既有实验。
- 推断/建议：forced alignment 值得作为第一个算法原型；v4 det/cls 能否与 v6 rec 混用取决于契约与实测；逐字 TJ 是否带来可用高亮无法从源码推定。
- 未验证：本地 v6 detector 权重有效性、混合模型端到端兼容性、目标 PDF 阅读器的 highlight/selection 行为。本次没有运行阅读器。
