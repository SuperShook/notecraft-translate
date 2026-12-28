# Dart 隐形文字层 — 实施计划与验收标准

生成：接管会话首轮 ｜ 档位：**L2**（跨模块、三处未验证未知、可并行） ｜ 协作模式：teammate

## 1. 访谈结论（已由用户敲定）

| 决策 | 选择 | 理由 |
|---|---|---|
| 交付形态 | **A 可复用库 + 可跑验证工程** | `flutter_ocr/lib/pdf/` 写库，`ocr_test` 加验证入口，真机跑一次出证据 |
| 字体策略 | **A 先实测 font_subset，失败回退预子集化字库** | 用好方案同时有兜底（注：读 `_font.py` 后出现第三条更优路径，见 D4） |
| 本次范围 | **A 全量对齐 Python 侧 5 项特性** | 逐字符铺满 / 过滤页眉页脚与公式 / 幂等跳过 / 字体子集 / 像素零差异 |

## 2. 参考实现的精确语义（`src/ocrpdf/inject/`，已全部读过）

### 2.1 坐标（`_geom.py`）
- `px_to_pt(v, dpi) = v * 72 / dpi`
- 显示尺寸：`rot ∈ {0,180}` → `(W, H)`；`rot ∈ {90,270}` → `(H, W)`
- 嫁接矩阵 `M=(a,b,c,d,e,f)`，映射 `(x_bu,y_bu) → (a·x+c·y+e, b·x+d·y+f)`：

| rot | a | b | c | d | e | f |
|---|---|---|---|---|---|---|
| 0 | 1 | 0 | 0 | 1 | 0 | 0 |
| 90 | 0 | 1 | -1 | 0 | W | 0 |
| 180 | -1 | 0 | 0 | -1 | W | H |
| 270 | 0 | -1 | 1 | 0 | 0 | H |

末尾 `e += MediaBox[0]; f += MediaBox[1]`。overlay 内部坐标 = 显示空间、**y 向上、原点在显示左下角**。

### 2.2 排版（`_layout.py`）
- `V_SIZE_RATIO = 1.0`，`size = max(box_h * 1.0, 0.5)`
- `natural = Σ width_pt(ch, size)`；`k = box_w / natural`，若 `k > 3.0` 则退回 `k = 1.0` + 左对齐
- 基线：`descent_frac = -descent1000/1000`；`baseline_td = y1 - descent_frac*size`；`y_bu = display_h_pt - baseline_td`
- 逐字：`x` 从 `x0` 起，每字 `x += w * k`
- `clean_span_text`：去掉**两个 CJK 之间**的空格（WinOCR 逐字带空格的系统性缺陷）

### 2.3 字体（`_font.py`）— 最关键的一条硬事实
> **空轮廓字形（numberOfContours = 0）会被 PDFium 整个丢弃**，`count_chars()` 直接返回 0，
> Chrome/Edge/pdfrx 全部读不到。
> 保留真实轮廓 1000 字 ≈ 240 KB（超 A3 验收线）；把每个 glyph 换成 **1×1 单位方块** ≈ 29 KB 且 PDFium 认。

这直接推出 **D4**：既然所有轮廓都被替换成同一个方块，子集化就退化成「合成」，
**可以完全不用 font_subset**，纯 Dart 造一份最小 TrueType。

## 3. 架构（照此实现，不要另起炉灶）

```
flutter_ocr/lib/pdf/
├── pdfium_ffi.dart   pdfium 动态库加载 + FPDF_InitLibrary/版本/关闭
├── ttf_builder.dart  最小 TrueType 合成：cmap / hmtx(真实advance) / head / hhea /
│                     maxp / glyf(1x1方块) / loca / post + 度量读取(upem/descent)
├── layout.dart       §2.1 §2.2 的纯函数移植（px_to_pt/display_size/matrix/layout_span）
├── text_layer.dart   逐字 CreateTextObj → SetText → SetMatrix → 3 Tr 隐形 → InsertObject
│                     → GenerateContent → SaveAsCopy；幂等检测 CountChars>25
└── inject.dart       入口：open → 逐页 → 造字体 → 排字 → 存盘 → 统计
```

## 4. 与 Python 实现的差异（有意为之，需在交付说明里写明）

| 项 | Python | Dart | 影响 |
|---|---|---|---|
| D2 文字载体 | overlay Form XObject（`/OcrpdfTextLayer`）+ `cm ... Do` | 逐字 text object 直插页面 | 等价；Dart 侧无法方便地造 Form XObject |
| D5 幂等 | 扫 `/Contents` + Form XObject 字节流数 Tj 字符 | `FPDFText_CountChars(page) > 25` | 更直接；语义等价（阈值相同） |
| D4 字体 | fontTools 子集化 + `_shrink_glyphs` 挖空 | 纯 Dart 合成最小 TTF | 体积同级（~29KB/1000字），少一个依赖 |
| 旋转 | 嫁接矩阵放进 `cm` | 合成进每字符 `SetMatrix` | 每字矩阵 = M ∘ (1 0 0 1 x y) |

## 5. 验收标准（四关全过才算交付）

| # | 判据 | 怎么测 | 通过线 |
|---|---|---|---|
| A1 | 文本可回读 | pypdfium2 `count_chars` + `get_textpage().get_text_range()` | >0 且与 golden 字符相似度 ≥ 99% |
| A2 | 像素零差异 | 注入前后同一页 fpdfium 渲染成图逐像素比 | 差异像素 = 0 |
| A3 | 体积 | bytes_out - bytes_in | ≤ 40 KB/页（1000 唯一字基准） |
| A4 | 幂等 | 对输出再跑一次 | pages_stamped == 0 且字节数不变 |
| A5 | 位置对齐 | 与 Python golden 的字符框中心比 | 中心误差 ≤ 3.4%（Python 实测基线） |
| A6 | 旋转 | rot=0/90/180/270 各造一页 | 回读字符框落在正确象限 |

## 6. 任务书派发记录

| 任务 | 承担 | 写入范围 | 状态 |
|---|---|---|---|
| 探针：pdfium_dart 真机跑通 | subagent edd3d3b9 | `.probe/pdfium/` | 进行中 |
| 探针：font_subset 中文子集化 | subagent f44732a7 | `.probe/fontsub/` | 进行中 |
| 夹具：scan.pdf + spans.json + Python golden | subagent 19aa0c58 | `.tmp/fixtures/`, `docs/Dart文字层-夹具与基准.md` | 进行中 |
| 实现：lib/pdf/ 五模块 | 待派 | `flutter_ocr/lib/pdf/` | 等探针 |
| 验证：ocr_test 验证入口 | 待派 | `ocr_test/` | 等实现 |
