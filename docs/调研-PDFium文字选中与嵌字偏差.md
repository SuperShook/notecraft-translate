# PDFium 隐形 OCR 文字层选中偏移调研

状态：ready

## 摘要

证据不支持把问题归因于“仅是 Flutter/viewer 选区 bug”。产品在 flutter_ocr/lib/pdf/text_layer.dart:646-670 将整行写成一个 text object，使用单一平移/水平缩放矩阵并设为 invisible render mode；OCR 每字 bbox 未直接进入 PDF 内容流。PDFium 因而会依据字体 advance、text matrix 和 text parser 重新推导字符几何。中文早、Latin 晚应按“文字层累计 advance/框宽与 viewer 命中规则共同作用”验证。

## API 合同

本地 .tmp/pdfium-android/include/fpdf_text.h:261-287：FPDFText_GetCharBox 返回字符 bounding box，坐标为 PDF user space；失败时输出不变。:289-307：GetLooseCharBox 是 Experimental API，覆盖整个 glyph bounds 且不考虑实际 glyph shape；同样不是拖选合同。:309-325：GetMatrix 是字符有效变换矩阵，亦为实验 API。:327-346：GetCharOrigin 返回字符 origin。:348-370：GetCharIndexAtPos 只定义为点或附近字符的索引，容差以 point 给出；无命中 -1，错误 -3。:397-409：CountRects/ GetRect 统计一段字符的矩形区域并缓存。以上都没有定义任意 reader 的 drag-selection endpoint、词切分或方向归一化。

PDFium native wrapper 的一手实现把 FPDFText_GetCharIndexAtPos 直接转发给 CPDF_TextPage::GetIndexAtPos(CFX_PointF, CFX_SizeF)，没有 viewer 语义层：[fpdfsdk/fpdf_text.cpp@b2f59ad](https://pdfium.googlesource.com/pdfium/+/b2f59ad0a5904129590a4ad0f64b56c287cd2c39/fpdfsdk/fpdf_text.cpp)。

## 产品路径

- text_layer.dart:646-670：整行 SetText、合成 user matrix、FPDF_TEXT_RENDERMODE_INVISIBLE。
- text_layer.dart:656-658 的注释记录 SetPositions 曾“位置完全精确”，但产品接入后 PDFium 将每字符视作独立 text run，出现一字一行；这是本版本观测，不是 API 合同。
- text_spans.dart:414-456：读取 GetCharBox；退化高度时才用 loose box 补高度，水平仍以 tight box advance 为准。因此扩大 loose box 不能直接修横向选中。
- pubspec.yaml:6-14 pin pdfium_dart ^0.4.1；pdfium_ffi.dart:34-40 注释记录 native pin chromium/7811（149.0.7811.0）。测试必须记录实际 dll/so 版本。
- docs/文字层-已验证事实.md:150-191 记录不能写死全局校准系数；:193-218 记录 frames/TJ 产品接入劣化并回退；:220-240 记录 SetPositions 探针精确但产品接入被证伪。docs/文字层-夹具与基准.md 当前不存在。

## 方向依赖模型

单一 scaleX 将整行自然 glyph advance 映射到检测框宽；若框略窄，字符边界误差沿行累计。中文每字通常近似全宽且 advance 稳定；Latin 混排有空格、宽度变化、kerning，因此同一端点误差可表现为中文较早、Latin 较晚。Invisible render mode 只控制绘制，不应自动消除 extraction geometry，但 size=1 与字体 metrics 仍需实测。GetCharBox/loose box 可确认 PDFium 几何，GetCharOrigin/Matrix 可确认每字符 matrix；只有与实际 reader 拖选端点逐点对照，才能区分注入、PDFium parser、viewer。GetCharIndexAtPos 的 tolerance 还会在紧密 CJK 或 Latin 空格附近制造跳变。

## 一手来源

1. PDFium public API：[public/fpdf_text.h](https://pdfium.googlesource.com/pdfium/+/refs/heads/main/public/fpdf_text.h)，查 GetCharBox、GetLooseCharBox、GetMatrix、GetCharOrigin、GetCharIndexAtPos、CountRects 注释。
2. Native forwarding：[fpdfsdk/fpdf_text.cpp](https://pdfium.googlesource.com/pdfium/+/b2f59ad0a5904129590a4ad0f64b56c287cd2c39/fpdfsdk/fpdf_text.cpp)。
3. Text-page implementation entry：[core/fpdftext/cpdf_textpage.h](https://pdfium.googlesource.com/pdfium/+/refs/heads/main/core/fpdftext/cpdf_textpage.h)。
4. Chromium integration：[chromium/src/pdf/pdfium](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/pdf/pdfium/)；这是 Chromium reader integration，不代表所有 Flutter viewer。

## ranked 实验

1. 三层几何对照：同一 PDFium 版本记录每字 Unicode、GetCharBox、loose box、origin、matrix、CountRects，再记录 Flutter viewer、Chrome/Edge、MuPDF/Adobe 拖选起止字符。若 GetCharIndexAtPos 已错先修注入；若它正确而 reader 错才进入 viewer adapter。
2. 字体/矩阵 A/B：嵌入子集 vs 非嵌入；字号 1 vs 正常字号；整行矩阵 vs 每字 Tm/TJ；invisible vs visible 仅诊断。保持 ToUnicode。比较文本、字符数、box/origin、跨 reader 端点。
3. 逐字定位隔离：SetPositions、单对象 TJ 累计差量、多个对象；检查 CountChars、行/段分组、CountRects。验收必须同时满足文本顺序不变、整行拖选为一段、CJK/Latin 端点 p95 不超过 1 字符、四版式无回归。现有实测的一字一行风险必须保留。
4. viewer 算法隔离：若源码可得定位 page-point→text-index、line/word segmentation、endpoint normalization；否则自动化鼠标轨迹。左右方向和跨行拖选应产生对称索引区间。
5. 不推荐只扩大 loose box 或调 tolerance：这是命中阈值变化，不是累计位置修复，且 loose API 是 Experimental。

## 未知与验收

当前仓库未找到实际显示/选择组件源码和版本；native asset 是否始终 149.0.7811.0 需运行时打印；不同 reader 是否使用 PDFium 或自有 text layer 未确认。最终 fixture 至少含 CJK、Latin、混合、空格、跨行，四种拖动方向；同时记录 PDFium GetCharIndexAtPos 与实际 viewer 字串。通过条件：方向互换只反转端点，不改变选中字串；CJK/Latin 端点 p95 不超过 1 字符；任何 reader 差异单独标注，不用 API 几何替代 reader 证据。

## Evidence

- 产品：flutter_ocr/lib/pdf/text_layer.dart:646-670；text_spans.dart:414-456；pdfium_ffi.dart:34-40；pubspec.yaml:6-14。
- 记录：docs/文字层-已验证事实.md:150-240。
- API：PDFium public/fpdf_text.h main（访问 2026-11）；native wrapper commit b2f59ad0a5904129590a4ad0f64b56c287cd2c39。
