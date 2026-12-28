# 假书测试夹具（fixtures）

用来**判卷**「文字层逐字定位」的合成测试数据。内容与坐标都是我们自己生成的，
因此是**唯一的可信真值来源**。

> ⚠️ **不要用 Adobe DC / 出版社留下的文字层当参照。**
> 那层本身是早期 OCR 产物（实测 `α亚基→a亚基`、`β亚基→B亚基`、`γ亚基→丫亚基`、`顺铂→顺粕`），
> 而且**框顺序是"随便画的"**。拿它当真值会得出完全反向的结论——**修复越准、分数越差**。

## 内容

| 文件 | 说明 |
|---|---|
| `F1_p1.pdf` | 假书 F1 第 1 页（单栏长行，最干净的用例） |
| `F2_p1.pdf` | 假书 F2 第 1 页（双栏） |
| `F8b_p1.pdf` | 假书 F8b 第 1 页（图文混排 + 两套字号） |
| `S1_p1.pdf` | 假书 S1 第 1 页（双栏短行） |
| `<book>_truth.json` | 逐行真值（`{book, dpi, width, height, pages:[{blocks:[{kind,text,lines:[{text,bbox}]}]}]}`） |
| `<book>/pXXXX.png` | 光栅化扫描图（200 dpi），可用来重跑 OCR |
| `score.py` | 判卷脚本 |

**坐标系**：`bbox` 是**原图像素**（200 dpi）。换算 pt：`pt = px * 72 / 200`。

## 怎么用

### 1. 跑产品产出文字层

```bash
TOC_APP_PDF=fixtures/F1_p1.pdf \
TOC_APP_OUT=/tmp/F1_after.pdf \
TOC_APP_MODELS=flutter_ocr/assets/models \
TOC_APP_AUTO=ocr TOC_APP_EXIT=1 TOC_APP_NONINTERACTIVE=1 \
TOC_APP_DPI=200 \
./toc_app.exe
```

### 2. 判卷

```bash
pip install pymupdf Pillow
python fixtures/score.py /tmp/F1_before.pdf /tmp/F1_after.pdf --book F1
```

### 3. 三条硬约束（缺一不可）

| 约束 | 含义 | 违反后果 |
|---|---|---|
| 文本逐字相同 | 结构没被破坏 | 复制/搜索出问题 |
| 行数 / span 数不变 | 一行仍是一个连续可选对象 | 选中框碎成"一个个连不起来" |
| 逐字误差改善 | 位置更准 | 白改 |

## 已发现的坑

1. **离线算出来的改善不算数**：曾两次出现「离线 +36%，产品 −187%」。必须量**产品实际产出的 PDF**。
2. **dump 坐标是封顶图坐标系**：与真值原图差仿射（实测 `truth = 1.1942*crop − 4`），混用会得假数据。
3. **逐字真值用 `getlength()` 重建**：整行 `getlength` 与 truth bbox 宽严格相等（实测 1260.0 == 1260）。
4. **跨版式必须复测**：F1 与 F2 的最优参数经常相反。

## 真值怎么生成的

PIL + `msyh.ttc`（macOS 上 `/System/Library/Fonts/PingFang.ttc`）按 `d.textbbox()` 逐行绘制并记录 bbox。
`score.py` 的 `truth_char_x()` 有完整重建逻辑。
