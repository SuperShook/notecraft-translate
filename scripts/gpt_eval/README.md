# GPT 交接：判卷工具与测试数据（先读这里）

这个目录是给接手「文字层行尾偏移」问题的 AI 用的**自洽工具箱**：
克隆仓库 → 装依赖 → 跑产品 → 用这里的脚本判卷，全程不需要任何本机私有文件。

```bash
pip install pymupdf numpy
# 跑产品（构建 toc_app 后用无头模式，见根 README「环境变量」）
# 判卷：
python scripts/gpt_eval/score.py fakebook --pdf <产物.pdf> --book F1 --baseline <基线.pdf>
python scripts/gpt_eval/score.py grid     --pdf <cancer产物.pdf> --pages 51
python scripts/gpt_eval/score.py english  --pdf <roskin产物.pdf> --orig <roskin原生层.pdf>
```

## 数据（已入库）

| 文件 | 是什么 |
|---|---|
| `fixtures/F1/F2/F8b/S1_p1.pdf` + `*_truth.json` | 假书：PIL 画的扫描页，逐行 bbox 真值 |
| `fixtures/*_chartruth.json` | 逐字 x（pt）真值，**判卷直接读，不需要字体** |
| `fixtures/padtest/PADZH/PADEN.pdf` + truth + chartruth | 新增中英假书（8 行整行版式） |
| `fixtures/handwriting/` | 手写样本三档（与本题无关，见其 README） |

## 三个判卷子命令分别对应什么参照（这是全部方法论）

1. **fakebook**：假书逐字真值（内容与坐标都是我们生成的，唯一可信真值）。
   输出中位/p90/行首/行尾误差 + 全文一致 + 行/span 结构。
2. **grid**：中文真书专用。**不依赖任何文字层**——直接从页面光栅拟合汉字网格
   （全角字等距，间隙即网格线），量「文字层 vs 自己页面上的墨」的误差。
   方法在 F1 假书上交叉验证过：网格法测出中位 2.55pt vs 逐字真值 2.47pt，吻合。
3. **english**：仅用于**英文**原生出版物（Roskin）——它的 Adobe 层是排版数据不是 OCR，可信。

## ⚠️ 铁律（违反任何一条，你的结论无效）

- **中文书的 Adobe/出版社文字层不是真值**（α→a、β→B、框序乱）。
  中文真书只能用 grid 子命令；谁拿 Adobe 层判中文谁重来。
- **离线算出的改善不算数**，必须量产品 exe 实际产出的 PDF。
- 任何改动必须同时过三条硬约束：全文逐字一致、行数/span 数不变、误差改善；
  外加人工确认：拖选整行连续、有蓝框。
- **写层已实测容不下逐词/逐字定位**：同一 BT/ET 多次 Tm 在 MuPDF 下必碎
  （逐字→302 段、逐词→108 段、SetPositions 传全 0→1459 段）；Form XObject 丢蓝框。
  现行写层（一行一个 text object、一次 Tj）是唯一保住「整行可拖选」的写法。
  所以：行框 + 均匀 k 铺满是仅有的自由度，任何方案最终都要落到「每个 span 的
  origin/pitch 两个数」上。造词框本身不是目标，把 origin/pitch 测准才是。

## 当前状态（2026-11-16，提交 9581efe）

- 基线（均匀铺字）：F1 行尾 5.23pt；cancer 网格行尾 8.49pt、可测行 285
- 网格 refine（cccea1e+9581efe）：F1 行尾 **0.29pt**；cancer 触发 110 行（4.3%）、
  网格行尾 **7.63pt**；英文 0 触发（设计如此，网格法只适用等宽 CJK）
- 假书回归：F1 0.19/F2 0.22/F8b 0.22pt 中位，全文一致，蓝框人工确认通过

## 开放问题（T3，见 ai/TASKS.md）

**真书上改善很小（4.3% 触发、行尾 8.49→7.63pt）。在「一行一对象、一次 Tj、
只能改 origin/pitch」的框架内，精确对齐的上限在哪？做不到就明说依据；
做得到就拿三个子命令的判卷输出证明。**
## 远程能跑什么、不能跑什么（重要）

| 能 | 不能 |
|---|---|
| `fakebook` 判卷：假书 PDF + chartruth 全部在 `fixtures/`，克隆即跑 | （无——真书样本已入库 `fixtures/realbooks/`，grid/english 远程可跑） |
| 跑产品：`flutter_ocr` + `toc_app` 源码 + 模型（LFS）齐全 | 任何 `.tmp/...` 路径：那是前一 agent 本机目录，不存在 |
| 假书回归全自动闭环 | Adobe 中文层判卷：**禁止**（不是真值） |

开发循环节示例（全程远程可跑）：
```bash
# 1. 无头跑假书（TOC_APP_* 见根 README）
# 2. 判卷
python scripts/gpt_eval/score.py fakebook --pdf /tmp/F1_out_textlayer.pdf --book F1 \
       --baseline fixtures/F1_p1.pdf   # 基线用上一轮产物，自己存
```

## 2026-11-23 判卷与字距更新

`score.py` 已修正去空格后文字/坐标索引不一致，以及英文匹配块的行首/行尾
索引错误。请用同一新版脚本量基线和修复产物，勿混用旧分数。

一个对象内的 hmtx 和 /W 可以提供比例字距，因此「只能均匀铺字」不再是
正确的结论。产品仍保留一行一个对象，一次 SetText；比例模板从扫描词间空白
选择。61 次页面检查保留原样全文/结构，50 页英文中位 2.53→1.44pt。
详见 [T6 修复说明](../../docs/修复-英文比例字距与字体资源.md)。

新增扫描与逐字真值在 [fixtures/latin-spacing](../../fixtures/latin-spacing/README.md)，
`fakebook --book SERIF|SANS|MONO` 可直接判卷；全部内容均为栅格扫描，不需字体文件。
