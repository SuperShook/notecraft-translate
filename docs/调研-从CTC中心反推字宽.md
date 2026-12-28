# 从 CTC 中心帧反推字宽：既有算法与一手来源

> 状态：ready（仅新增本报告，未改产品代码）。调研日期 2026-11-19。
> 前提（由派单方给定，本报告未复测）：把 CTC 帧号拟合到**原生字符中心**，残差 0.679；
> 拟合到**左边缘**，残差 0.871。单位按像素理解。

---

## 0. 一句话结论

**没有现成算法专门做「从中心反推字宽」——因为成熟工具根本不需要中心：它们手里有词框的左右边。**
中心只是宽度的**间接观测**；把中心变成宽度的两个既有规则是「相邻中心取中点」（ctc-segmentation 的
`compute_time`）和「中心对帧号做最小二乘回归、斜率即步距」（本仓 `text_layer_geometry.dart` 已在用）。
PaddleOCR 官方 `cal_ocr_word_box` 确实**假设中心**（`(i+0.5)*cell_width`），但它把帧号当等距网格、
分母用含右侧零填充的 T，这正是本仓实测劣化 140% 的原因（`docs/文字层-已验证事实.md:115-140`）。
**可用的组合是：仿射回归定 a、b → 中点法定边界 → 行框两端夹逼首末字。**

---

## 1. 源证事实（逐条带 file:line）

### 1.1 CTC forced alignment / CTC segmentation：输出的是**帧区间**，不是宽度

| 事实 | 来源 |
|---|---|
| `forced_align(log_probs, targets, ...)` 返回每帧的标签路径与分数；要求 `T ≥ L + N_repeat`，只支持 batch=1 | `torchaudio/functional/_alignment.py:12`（docstring 的 Note 段） |
| `TokenSpan` 字段为 `token / start（含）/ end（不含）/ score`，`__len__ = end - start` | 同上 `:77-93` |
| `merge_tokens` 用 `torch.diff` 找 token 变化点，把连续同 token 帧合并成 span，并丢掉 blank | 同上 `:96-124` |
| ctc-segmentation 把「字符帧号」变成「时间边界」用的是**中点**：`middle = (timings[index] + timings[index-1]) / 2`，begin 取 `max(timings[index+1]-0.5, middle)`，end 取 `min(timings[index-1]+0.5, middle)` | `ctc_segmentation/ctc_segmentation.py:364`（`determine_utterance_segments`），`:375-383`（`compute_time`） |

**要点**：这两家都只给「区间」，**没有任何一家把区间换算成宽度**——因为语音里没有「宽度」这个概念。
把帧区间映射到像素宽度，是 OCR 特有的、必须自己补的一步。

### 1.2 PaddleOCR 官方：`get_word_info` + `cal_ocr_word_box`（**假设中心**）

`ppocr/postprocess/rec_postprocess.py`：

- `:72` `get_word_info(text, selection)`：`valid_col = np.where(selection == True)[0]`（`:93`）就是有效字符的 CTC 帧号；
  按 `cn`（`\u4e00`–`\u9fff`，`:96-97`）/ `en&num`（`\w` 且非 `_`，`:100-101`）/ `splitter`（`:102-103`）三态分组。
- `:144` `decode(..., return_word_box=True)` 返回 `[len(text_index[batch]), word_list, word_col_list, state_list]`，
  第一项 `col_num` = **总时间步 T**（不是有效列数）。
- `:207` `CTCLabelDecode.__call__`：`:224` `rec[2][0] = rec[2][0] * (wh_ratio / max_wh_ratio)` ——
  把 T 按「本图宽高比 / 批内最大宽高比」缩放，因为整批被 pad 到同一张量宽。

`ppstructure/utility.py:243` `cal_ocr_word_box(rec_str, box, rec_word_info)`：

```python
cell_width = (bbox_x_end - bbox_x_start) / col_num          # :253
# 中文 run：k 个字跨 col[0]..col[-1]
char_seq_length = (word_col[-1] - word_col[0] + 1) * cell_width   # :262
char_width      = char_seq_length / (len(word_col) - 1)           # :263  ← 除数是 k-1
# 逐字框：以帧中心为心，左右各半个 char_width
center_x    = (center_idx + 0.5) * cell_width                     # :284
cell_x_start = max(int(center_x - avg_char_width / 2), 0) + bbox_x_start   # :285
cell_x_end   = min(int(center_x + avg_char_width / 2), bbox_x_end - bbox_x_start) + bbox_x_start  # :286-288
```

**三条源证结论**：

1. **官方公式明确假设「帧号 → 字符中心」**（`:284` 的 `+0.5` 就是格子中心）。
2. `:263` 用 `k-1` 作除数，算出来的 `char_width` 其实是**中心间距（步距）**，不是墨迹宽度。
   官方自己把「步距」当「字宽」用。
3. **全角标点在官方路径里被整段丢掉**：`get_word_info` 的 `cn` 判定只覆盖 `\u4e00`–`\u9fff`，
   `。，、；：？！` 既不是 `cn` 也不是 `en&num`（`\w` 不含它们），落到 `splitter`，
   而 `splitter` 分支**不写入** `word_content`/`word_col_content`（`:133-135` 的 `if state != "splitter"`）。
   → 走 `return_word_box` 时，全角标点**没有框**。这是官方实现的一个真实缺口，不是我们的误读。

### 1.3 Tesseract：词级，**左边缘 + 词长**，没有逐字宽度

`src/api/pdfrenderer.cpp`：

| 事实 | 行号 |
|---|---|
| `static const int kCharWidth = 2;` 注释「If the font is 10 pts, nominal character width is 5 pts」→ 名义字宽 = 0.5 em | `:184` |
| `GetWordBaseline(...)`：把词框左端点投影到行基线上得 `x, y`，`word_length = dist(word_x1..word_x2) * 72/ppi` | `:235-262` |
| 每词取 `res_it->Baseline(RIL_WORD, ...)` 得词基线两端 | `:415-417` |
| `h_stretch = kCharWidth * prec(100.0 * word_length / (fontsize * pdf_word_len))` 然后 `Tz` | `:484-485` |
| `pdf_word_len` 计 UTF-16 码元数；补的空格 `0020` 在 `pdf_word_len` 之后拼，**不进分母** | `:467-482` |
| 字体 `/DW 500`（= 1000/kCharWidth），`FontBBox [0 0 500 1000]` | `:550`、`:638` |

展开 `:484`：`Tz% = 200 × word_length / (fontsize × N)`。因为名义字宽 0.5 em，
**逐字步距 = word_length / N**，即「词宽均分给 N 个字」。**没有逐字信息，也不假设中心。**

`src/ccmain/pageiterator.cpp`：

- `:291` `BoundingBoxInternal`：`RIL_SYMBOL` 走 `it_->word()->box_word->BlobBox(blob_index_)`（或 cblob 的 `bounding_box()`），
  `RIL_WORD` 走 `word->restricted_bounding_box(...)` —— 这是**墨迹外接框**，不是 advance。
- `:543` `Baseline(level, ...)`：`RIL_WORD`/`RIL_SYMBOL` 都用 `word->bounding_box()` 的左右端点，
  再取 `row->base_line(left/right)` —— 即**符号级基线也退化成词级**。

**要点**：Tesseract 有 `RIL_SYMBOL` 的墨迹框，但它的 PDF 渲染器**不用**它算宽度，只用词长均分。
所以「Tesseract 的做法」不能回答「从中心反推字宽」——它压根没有中心。

### 1.4 OCRmyPDF `fpdf_renderer`：**词框宽 / 自然宽 = Tz**，左边缘定位

`src/ocrmypdf/fpdf_renderer/renderer.py`：

| 事实 | 行号 |
|---|---|
| `_render_line` 建 `baseline_matrix`（行框左上 → 旋转 → 平移到行底 → 加 baseline intercept → 按 slope 旋转） | `:379-517` |
| 字号 `font_size = line_size_height + intercept_pt`；`STRETCHED_LINE_RATIO = 1.5` 时改用引擎度量 `x_size - x_descenders` | `:32`、`:519-541` |
| 词宽：竖排取 `word_bottom - word_top`，否则 `word_right - word_left`（**bbox 宽，不是 advance**） | `:565-601` |
| `natural_width = Σ pdf.get_string_width(run.text)`（`:653-656`）；`word_tz = (word_width_pt / natural_width) * 100`（`:660-661`） | `:653-661` |
| 一行一个 `BT..ET`，词间用 `Td`，逐词 `Tz`；注释明确「poppler 不跨 BT/ET 保留 Tz」 | `:814-830` |
| CJK 相邻词：`gap = advance - word.width`（`:906`），若 `gap <= 2*font_size` 则 `word_tz = word_tz * advance / word.width`（`:907-908`，把词拉到与下一词相接） | `:906-908` |
| `_is_cjk_only` 的码位表**包含** `0x3000-0x303F`（CJK 标点）与 `0xFF00-0xFFEF`（全角形式） | `:1028-1065` |

**要点**：OCRmyPDF 的「advance」来自**下一个词的左边缘减本词左边缘**（`:891` 的 `advance = next_word.x_baseline - word.x_baseline`），
即**左边缘差分**。它不需要中心，也不需要逐字宽度。

### 1.5 其他「宽度拟合」实现

- `pdf_textlayer`（本仓 `.deps/pdf_textlayer/core.py`）：`width_at_1pt = font.text_length(text, fontsize=1)`，
  `font_size = box.width / width_at_1pt`，再 `min(font_size, max(box.height*1.2, 1.0))` 封顶（`:139-156`）。
  **用字号缩放代替 Tz**，输入是 bbox 宽 + 左边缘。
- 本仓 Python 写入器 `src/ocrpdf/inject/_layout.py`：`layout_span()` 里 `k = box_w / natural`，
  超过 `max_stretch_ratio` 退回 `k = 1.0` 左对齐；文件头注释即「契约要求不依赖字体自身 advance 宽度」。
- 本仓 Dart 写入器 `flutter_ocr/lib/pdf/text_layer.dart`：一行一个对象，`TextRun.scaleX` = 该行 `k`，
  对象内每步前进 = `k × width1000(ch)/1000 × Tf`（`:177-200` 的注释与 `buildTextRuns`）。

### 1.6 已发表的「字符中心」方法：都要训练一个头

| 方法 | 输出 | 与我们的关系 |
|---|---|---|
| CRAFT（Baek et al., arXiv:1904.01941） | 字符 region score + affinity score 热图，从词级标注弱监督出字符框 | 需训练；输出墨迹区域，不是 advance |
| SPTS（Single Point Text Spotter, Peng et al.） | **每个字符回归一个中心点** | 与我们的观测同构（中心），但需训练 |
| CharNet（Xing et al.） | 字符级检测 + 识别联合 | 需训练 |

**结论**：文献里「中心」是**检测头的回归目标**，不是「从中心反推宽度」的后处理算法。
我们的约束（无新原生依赖、已有 CTC 帧、不重训）把这一类整体排除。

---

## 2. 实测：CJK 全角标点是否按全宽 advance

**方法**：MuPDF（PyMuPDF 2.0 / MuPDF 1.28.5）`page.get_text("rawdict")` 读原生中文 PDF 的逐字
`bbox` 与 `span.size`，算 `advance/size`。

样本：`H:/BaiduNetdiskDownload/化学甲种本/甲种本化学1-现代重编版(适合打印).pdf`（原生文字层，非 OCR 层）。

| 类别 | n | advance/size 中位 | min–max | 字号 |
|---|---:|---:|---|---:|
| 汉字 | 256 | **1.0000** | 1.0000–1.0000 | 9.96 |
| 全角标点 `。、《》` | 7 | **1.0000** | 1.0000–1.0000 | 9.96 |
| 拉丁字母 | 14 | 0.5560 | 0.3610–0.8490 | 9.96 |

第二份样本（`甲种本化学2`，p1）：汉字 n=503 全 1.0000，全角标点 n=16 全 1.0000。

**源证结论**：**全角标点就是全宽 advance（1 em），与汉字无差别。** 不需要为标点单独设宽度。
（同一份数据里拉丁字母 0.36–0.85 em 浮动，说明「按字符类别给固定宽度」在混排行必然错。）

**一个必须记住的陷阱**：MuPDF `rawdict` 的 `char.bbox` 宽度**等于 advance**（实测 `bboxw=9.963`、
`adv=9.963`、`diff=0.000`）。所以从 `rawdict` 量出来的「字宽」是步距，不是墨迹宽；
用它当「墨迹真值」会系统性偏大半字。

---

## 3. 决策表

约束回顾：**一行一个 text object、隐形文字（`3 Tr`）、PaddleOCR CTC 帧可用、不新增原生依赖。**

| # | 算法 | (a) 需要什么输入 | (b) 假设中心还是左边缘 | (c) 精度主张（带来源） | (d) 对我们的适用性 |
|---|---|---|---|---|---|
| A1 | **Paddle 官方 `cal_ocr_word_box`**：`cell_width = box_w/col_num`，中心 `(i+0.5)·cell_width`，框 = 中心 ± `avg_char_width/2` | 检测四点框、`col_num`(=T)、`word_col_list`、`state_list` | **中心**（`utility.py:284`） | 官方注释自称 "Calculate the detection frame for each word"，**无精度主张**；本仓 F1 实测逐字误差中位 24.33px vs 均匀铺字 15.81px（劣化 140%，`docs/文字层-已验证事实.md:130-136`） | ❌ 不适用。分母用含右侧零填充的 T（本仓实测末帧/T 中位 0.874），且全角标点被丢框（`rec_postprocess.py:135-137`） |
| A2 | **中点法（Voronoi 边界）**：`boundary_i = (c_{i-1}+c_i)/2`，`advance_i = (c_{i+1}-c_{i-1})/2` | 逐字中心序列 `c_i`（单调） | **中心** | 规则本身源证于 ctc-segmentation `compute_time`（`ctc_segmentation.py:375-383`，语音里用于定段边界）；**OCR 像素域无公开精度数据** | ✅ 适用。纯算术、零依赖；首末字需行框两端夹逼。缺点：中心噪声被放大 2 倍（除以 2 的差分） |
| A3 | **仿射回归**：最小二乘拟合 `c_i ≈ a·f_i + b`，`advance_i = a·(f_{i+1}-f_i)` | 逐字帧号 `f_i` + 逐字中心 `c_i`（或只用行框两端定 b） | **中心** | 本仓已在用同型拟合：`text_layer_geometry.dart:100-101` `pitch = covariance/variance`，`grid = _matchGrid(meanX - meanI*pitch, pitch, ...)`；该修复把 F1 逐字误差中位 2.596pt → 0.027pt（`docs/修复-中文文字层字距.md` 表） | ✅ **首选**。它把「帧号↔像素」的仿射（本仓实测 a≈1.1942、b≈-4）显式解出来，而不是像 A1 那样假设 `box_w/T` |
| A4 | **A3 + A2 混合**：回归定 a、b 与首字中心，中点定内部边界，行框左右端夹逼首末字 | 同 A3 + 行框 | **中心** | 无公开来源；属工程组合（**推断**） | ✅ 推荐落地形态。首末字用行框端点可消掉回归外推误差 |
| A5 | **Tesseract 式**：`Tz% = 200 × word_length / (fontsize × N)`，词内均分 | 词基线两端 + 字号 + 字符数 | **左边缘**（`GetWordBaseline` 取词框左端投影，`pdfrenderer.cpp:235-262`） | 无精度主张；是 20 年生产实现 | ⚠️ 部分适用。我们**没有词框**（Paddle 只给行框），且它不产生逐字宽度 |
| A6 | **OCRmyPDF 式**：`Tz = 100 × word_bbox_w / natural_w`，CJK 相邻词按 `advance/word.width` 拉伸 | 词 bbox（左右边）+ 字体自然宽 | **左边缘** | 无量化主张；注释记录 poppler 不跨 BT/ET 保留 Tz（`renderer.py:814-830`） | ⚠️ 部分适用。**它的 `advance` 就是「下一词左边 − 本词左边」**（`:891`）——这正是我们缺的那个观测；有词框就能照抄 |
| A7 | **字符级检测头**（CRAFT / SPTS / CharNet） | 训练数据 + 新模型 | 中心（SPTS）或区域（CRAFT） | 论文自报（arXiv:1904.01941 等） | ❌ 违反「无新原生依赖 / 不重训」 |
| A8 | **CTC forced alignment**（torchaudio `forced_align`+`merge_tokens`；ctc-segmentation） | **完整 logits** + 目标文本 | 区间（start 含 / end 不含），无中心/边缘概念 | `TokenSpan` 定义见 `_alignment.py:77-93` | ⚠️ 只在需要「比 argmax 帧号更稳的中心」时有用；**它不产出宽度**，仍需 A2/A3 换算。且我们已有 argmax 帧号，边际收益小 |

---

## 4. 与「一行一个 text object」的硬冲突（必须先讲清）

PDF 里一行一个对象 + 一个 `Tz`，意味着**行内每个字的前进量 = 字体 hmtx × Tz**，是**均匀缩放**，
不能逐字不同。所以「逐字 advance」在写入端只有三种用法：

1. **定行级 `scaleX`**：`scaleX = 目标行宽 / Σ自然宽`（本仓 `text_layer.dart` 现状，`k = box_w/natural`）。
   逐字 advance 只用来**判断这个均匀假设是否成立**（残差大 → 该行是混排/异常行）。
2. **按脚本切 run，各 run 独立 `scaleX`**：`text_layer.dart` 的 `splitByScript` 参数已存在但默认关闭，
   理由写在注释里：「同一个 span 内各段的 scaleX 恒等……切段只有代价没有收益」。
   **一旦有了逐字 advance，这个前提就不成立了**——混排行的 CJK 段与拉丁段目标步距不同，
   各段 `scaleX` 应当不同。这是逐字 advance 唯一能直接兑现的收益。
3. **TJ 数字微调**：PDF 允许，但阅读器选区行为不可控（本仓 `docs/调研-字符定位与v6-det.md` 已列为须实测项）。

**因此**：从中心反推字宽，真正的产出不是「逐字 Tm」（对象数爆炸、碎片化，本仓已否决），
而是 **(i) 行级 scaleX 的置信度判据、(ii) 混排行按 run 分段的依据、(iii) 行框宽度异常时的修复量**。

---

## 5. 源证事实 vs 推断（明确分离）

**源证（可直接引用，带 file:line）**

1. PaddleOCR `cal_ocr_word_box` 假设中心：`ppstructure/utility.py:284`。
2. PaddleOCR 的 `char_width` 用 `k-1` 作除数 = 中心间距：`ppstructure/utility.py:262-263`。
3. PaddleOCR 的 `col_num` 是总时间步 T，且按 `wh_ratio/max_wh_ratio` 缩放：`rec_postprocess.py:224`。
4. PaddleOCR 把全角标点归为 `splitter` 并丢弃其列号：`rec_postprocess.py:96-103,133-135`。
5. Tesseract 名义字宽 0.5 em（`kCharWidth=2`、`/DW 500`）：`pdfrenderer.cpp:184,550`。
6. Tesseract 的 Tz 公式与「词长均分」：`pdfrenderer.cpp:484`。
7. Tesseract 的 `RIL_SYMBOL` 框是墨迹框、`Baseline` 退化为词级：`pageiterator.cpp:291-330,543-566`。
8. OCRmyPDF 的 Tz = 词 bbox 宽 / 自然宽：`renderer.py:653-661`。
9. OCRmyPDF 的 `advance` = 下一词左边 − 本词左边：`renderer.py:891`。
10. OCRmyPDF 的 CJK 判定包含 `0x3000-0x303F` 与 `0xFF00-0xFFEF`：`renderer.py:1028-1065`。
11. torchaudio `TokenSpan` 是 `[start, end)` 帧区间：`_alignment.py:77-93`。
12. ctc-segmentation 用相邻帧号中点定边界：`ctc_segmentation.py:375-383`。
13. 原生中文 PDF 实测：汉字与全角标点的 `advance/size` 均为 1.0000，拉丁 0.5560（本报告 §2）。
14. MuPDF `rawdict` 的 `char.bbox` 宽 == advance（本报告 §2 的 `diff=0.000`）。

**推断（无直接来源，需实测确认）**

- I1：A4（回归 + 中点 + 两端夹逼）优于 A3 单独使用——因为首末字没有「相邻中心」可用，回归外推会放大误差。
- I2：逐字 advance 的主要收益在混排行按 run 分段（§4 第 2 条），而非逐字定位。
- I3：0.679 vs 0.871 的残差差（约 0.19）大致等于「半个字宽 × 帧量化误差」的量级，说明中心假设成立但帧分辨率仍是瓶颈。
- I4：Paddle 官方公式在 F1 上劣化 140%，主因是分母用 T（含 12.6% 右侧零填充）而非有效列数；若改用有效列数应显著改善——**未实测**。

---

## 6. 不跑阅读器就无法验证的部分

1. **逐 run 不同 `Tz` 在同一 `BT..ET` 内的选区连贯性**：OCRmyPDF 注释只说 poppler 不跨 BT/ET 保留 Tz
   （`renderer.py:814-830`），没说同一 BT 内多 Tz 的选区行为。MuPDF / PDFium / Acrobat 三家需分别实测。
2. **TJ 数字微调后的复制顺序与选区矩形**：本仓 `docs/调研-字符定位与v6-det.md` 已列为待实测，仍未做。
3. **中心回归在旋转行 / 竖排上的稳定性**：所有样本都是水平行；旋转行的帧号↔像素映射还叠加了旋转，
   本报告未覆盖。
4. **0.679 / 0.871 的口径**：由派单方给定，本报告未复测；单位（px 还是 pt）、样本量、是否分脚本统计均未知。
5. **A4 的实际精度**：需要真值（`.tmp/fakebooks/*_truth.json` 的逐字 `getlength()` 累加）才能给出数字，
   本报告只做算法梳理，未跑 A/B。

---

## 7. 建议的下一步（按 ROI 排序）

1. **先做 A3 的离线 A/B**：用现有 `frames` + 逐字中心，拟合 `c_i = a·f_i + b`，与「均匀铺字」在
   F1/F2/F8b/S1 四本假书上比逐字误差中位。判据：中位误差是否低于现行 15.81px（F1 口径）。
   这一步不需要改产品代码，纯离线脚本。
2. **若 A3 胜出，再上 A4**（首末字用行框端点夹逼），并统计「回归残差」作为行级置信度，
   用来决定该行是否走 `splitByScript` 分段。
3. **不要走 A1**：官方公式的分母口径（T 含零填充）与全角标点丢框两个缺陷都是结构性的，
   本仓已有实测劣化 140% 的记录。
4. **A8（forced alignment）暂不做**：需要改 Dart 侧保留完整 logits（现在只留 argmax 帧号），
   而它只改善「中心估计」，不产出宽度，边际收益低于 A3。

---

## 8. 复现命令（本报告用到的）

```bash
# 一手源码（已下载到 .tmp/res/）
curl -sSL -o rec_postprocess.py https://raw.githubusercontent.com/PaddlePaddle/PaddleOCR/main/ppocr/postprocess/rec_postprocess.py
curl -sSL -o pp_utility.py     https://raw.githubusercontent.com/PaddlePaddle/PaddleOCR/main/ppstructure/utility.py
curl -sSL -o pdfrenderer.cpp   https://raw.githubusercontent.com/tesseract-ocr/tesseract/main/src/api/pdfrenderer.cpp
curl -sSL -o pageiterator.cpp  https://raw.githubusercontent.com/tesseract-ocr/tesseract/main/src/ccmain/pageiterator.cpp
curl -sSL -o renderer.py       https://raw.githubusercontent.com/ocrmypdf/OCRmyPDF/main/src/ocrmypdf/fpdf_renderer/renderer.py
curl -sSL -o ta_align.py       https://raw.githubusercontent.com/pytorch/audio/main/src/torchaudio/functional/_alignment.py
curl -sSL -o ctcseg.py         https://raw.githubusercontent.com/lumaku/ctc-segmentation/master/ctc_segmentation/ctc_segmentation.py

# 全角标点 advance 实测（§2）
py -3 .tmp/res/probe_adv.py
```
