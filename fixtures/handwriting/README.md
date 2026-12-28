# 手写识别测试样本（handwriting）

用系统手写风格字体**合成**的测试样本，分三档难度，真值已知。
用途：**回归判卷**——验证换模型/改参数后手写识别没退化。

> ⚠️ **这些是合成样本，不代表真人手写识别率。**
> 字体渲染再抖也是同一种字模，无法模拟真人连笔（行书/草书）。
> 真人手写识别率会**低于**这里的数字，降多少无法从合成数据推断。

## 三档难度

| 档位 | 目录 | 做法 | 样本数 |
|---|---|---|---|
| `easy` | 根目录 | 工整，无变形 | 5 |
| `hard` | `hard/` | 倾斜 3.5–4° + 逐字抖动 | 4 |
| `real` | `real/` | ±5° 旋转 + 笔压双描边 + 模糊 + 噪声 | 4 |

## 实测基线（PP-OCRv6_small，2026-11-14）

| 档位 | 整行完全正确 | 字符正确率 | 单页耗时 |
|---|---|---|---|
| easy | **5/5** | 100.0% | 0.90 s |
| hard | **4/4** | 100.0% | 1.16 s |
| real | **3/4 (75%)** | **96.8%** | 1.09 s |

**已知失败**（`real` 档）：
- `r2`：`send the file to my email` → `sind the fie tomy email`（`e` 认成 `i`，空格丢失）
- `r4`：`dont forget the meeting` → `dontforgetthemeeting`（**空格全丢**）

→ 手写场景下 **v6 的词边界判断弱**，紧排手写会丢空格。这是实际问题。

## 怎么用

### 1. 生成样本（换机器/改字体后重跑）

```bash
pip install Pillow
python fixtures/handwriting/generate.py
```

字体来源（按平台自动找，找不到跳过该档）：
- Windows：`simkai.ttf`（楷体，中文）、`Inkfree.ttf`、`segoepr.ttf`（英文手写体）
- macOS：`/System/Library/Fonts/Supplemental/{Kai.ttf, Chalkboard.ttf, Bradley Hand Bold.ttf}`

### 2. 跑 OCR

把 PNG 拼成 PDF 后走产品链路：

```bash
# 拼 PDF（示例）
python -c "
import pymupdf, os
d = pymupdf.open()
for n in ['e1_kai_zh','e2_kai_zh2','e3_inkfree_en','e4_inkfree_en2','e5_script_en']:
    p = f'fixtures/handwriting/{n}.png'
    img = pymupdf.open(p)
    page = d.new_page(width=595, height=144)
    page.show_pdf_page(page.rect, pymupdf.open('pdf', img.convert_to_pdf()), 0)
d.save('/tmp/hw_easy.pdf')
"

# OCR
TOC_APP_PDF=/tmp/hw_easy.pdf TOC_APP_OUT=/tmp/hw_easy_out.pdf \
TOC_APP_MODELS=flutter_ocr/assets/models TOC_APP_AUTO=ocr TOC_APP_EXIT=1 \
TOC_APP_NONINTERACTIVE=1 TOC_APP_DPI=200 ./toc_app.exe
```

### 3. 判卷

```bash
python fixtures/handwriting/score.py /tmp/hw_easy_out_textlayer.pdf --tier easy
```

## 与 Windows Ink 的关系

**本仓库的 `flutter_ocr/lib/handwriting/` 是矢量笔迹识别**（Windows Ink / WinRT），
吃 `InkStroke`（含笔顺、压力、时序），信息量远大于图片。

| 场景 | 推荐 |
|---|---|
| 笔记软件**实时手写输入** | **Windows Ink**（矢量笔迹，信息更全） |
| **扫描/拍照的手写稿** | 本目录的 v6 图片 OCR 可用（real 档 96.8%） |
| 跨平台（macOS/Android）不依赖系统服务 | v6 是零成本选择，但识别率低于 Windows Ink |

**官方事实**：PaddleOCR **没有**发布开箱即用的中文手写权重，只有教程教你自建微调。
详见 `docs/手写识别-交接给业务项目.md`。
