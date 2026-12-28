> ⚠️ **2026-11-15 更正**：本文 §5「已证伪」表里的「碎裂」相关结论来自自造原型，
> 产品从未碎过。请以 `docs/给GPT的实话-更正.md` 为准。
# 交接说明（HANDOFF）

> 2026-11-16 更新：长中文行已加入保守的像素字距测量，四种假书的实际产品 PDF 验证通过。适用范围、残余问题和复跑脚本见 [中文文字层字距修复](修复-中文文字层字距.md)。下文保留此前的调查记录。

给接手这个仓库的人 / AI。目标：15 分钟内知道**代码在哪、怎么验证、什么事已试过别重试**。

## 1. 先读这三份

| 文件 | 为什么读 |
|---|---|
| `README.md` | 项目全貌、构建、已知问题 |
| `docs/文字层-已验证事实.md` | **最重要**：十几轮实测结论与死因 |
| `src/ocrpdf/` | Python 参考实现，Dart 逐行移植自它 |

## 2. 代码地图

### OCR 管线 `flutter_ocr/lib/ocr/`

| 文件 | 职责 |
|---|---|
| `onnx_ocr.dart` | 主流程：det → cls → rec → CTC 解码 → OcrBox |
| `det_postprocess.dart` | DB 后处理：轮廓 → 最小外接矩形 → unclip |
| `rec_charset.dart` | rec 字符表与空格类别索引 |
| `span_split.dart` | 跨栏并框切分 + 词间空格补全 |
| `reading_order.dart` | XY-Cut 阅读顺序 |
| `layout_detect.dart` | PP-DocLayout-S 版面模型（可选） |

### 文字层 `flutter_ocr/lib/pdf/`

| 文件 | 职责 |
|---|---|
| `inject.dart` | 注入入口：读 spans → 建字体 → 逐页盖章 → 保存 |
| `text_layer.dart` | `stampPageSpans`：逐 span 排版、建 text object、`3 Tr` 隐形 |
| `layout.dart` | `layoutSpan`：**逐字排版的唯一入口**（`k = boxW / natural`） |
| `ttf_builder.dart` | 合成 CID TrueType（cmap/hmtx/ToUnicode） |
| `pdfium_ffi.dart` | pdfium 加载 + 手工 lookup 缺失符号 |
| `pdf_incremental.dart` | 增量写书签（经典 xref 追加） |

### 桌面应用 `toc_app/lib/`

`toc_page.dart` 是主界面：选 PDF、设参数、跑 `runFullPipeline`。

## 3. 关键约定（改代码前必读）

1. **一行必须是一个文字对象** —— 否则选中框碎成"一个个连不起来"。硬约束，违反过的方案全部回退。
2. **文本必须与 OCR 结果逐字相同** —— 任何让文本变化的"优化"都要放弃。
3. **体积是底线** —— 不引新原生库（当前 Release 约 66MB）。
4. **A 不 OCR，B 不改文字层** —— 两个模式互不干扰。
5. **判卷只用假书真值** —— ⚠️ **绝对不要相信 Adobe DC / 出版社留下的文字层**。
   它不是真值：那层本身是早期 OCR 产物（α→a、β→B、γ→丫、顺铂→顺粕），框顺序还是"随便画的"。
   用它当参照，**修复越准分数越差**，方向会完全反过来。详见 `docs/求助-逐字定位偏差.md` §0.1。

## 4. 怎么复现 / 验证

### 假书格式

- `*_truth.json`：`{book, dpi, width, height, pages:[{blocks:[{kind,text,lines:[{text,bbox}]}]}]}`
- `F<n>/p0001.png`：光栅化扫描图（200dpi）
- 逐字真值：同款字体 `msyh.ttc` 的 `getlength()` 逐字累加

### 判卷三步（缺一不可）

1. 跑 exe 产出 `*_textlayer.pdf`
2. 用 `get_text("rawdict")` 取**逐字** `bbox[0]`（不是行框）
3. 同时看：① 文本逐字相同 ② 行数/span 数不变 ③ 逐字误差

**陷阱**：dump 坐标是**封顶图坐标系**，与真值原图差仿射（实测 `truth = 1.1942*crop − 4`），混用会得假数据。

## 5. 已证伪，不要重试

| 方案 | 结果 |
|---|---|
| 全局校准系数乘 `k` | 跨版式矛盾（F1 需 1.013、F2 需 0.999） |
| 手写 TJ 位移数组 | 英文劣化 5.9%；加大后撑裂行 |
| 逐词 `Tz`+`Td`（抄 ocrmypdf） | 文本插入换行 |
| 每字一个 pdfium text object | 对象 40→1458，文本插 262 换行 |
| 逐字 `Tm`/`Td` 同一内容流 | 40 行碎成 302 段 |
| `FPDFText_SetPositions`（pdfium 158+） | **传全 0 也碎成 1459 行**，此路封死 |

**唯一未试方向**：逐字内容放进 **Form XObject overlay**（Python 原版做法，见 `src/ocrpdf/inject/_core.py:319-342`），页面只加 `q 矩阵 cm /OcrpdfTextLayer Do Q`。理论能兼顾精度与整行选中，改动面较大，未验证。

## 6. 当前状态

- 门禁：`flutter analyze` 干净、`flutter test` 全过
- 配置：rec = PP-OCRv6_small 默认（v4 保留）、det unclipRatio = 2.0
- 未完成：逐字定位

## 7. macOS 注意事项

- 能正常构建：`pdfium_dart` 支持 `macOS + arm64`，`flutter_onnxruntime` 有 macos 平台
- `scripts/*.ps1` 是 PowerShell，需自备等价 bash
- 约 13 个测试文件硬编码 Windows 路径，会跳过/失败，不影响 lib 编译
