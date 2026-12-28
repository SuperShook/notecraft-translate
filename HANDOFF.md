# 交接文档（HANDOFF）— OCRPDF 项目

目的：让新会话零上下文接手。**所有结论都有实测证据，未验证的会明确标注。**

---

## 0-A. 桌面端「目录书签」应用（2026-10-21 新增，独立工程）

**`G:\OCRPDF\toc_app`** —— 独立的 Flutter Windows 应用，不是 `ocr_test` 里的探针页。
桌面快捷方式 **`目录书签`** 指向它（无参数，`WindowStyle=1`）。

### 能力

扫描 PDF → 解析目录页 → **层级书签（`/Outlines`）+ 目录页内链（`/Link`）** → 可选注入**隐形文字层**。
输出永远是**新文件**，源文件只读（多轮实测 sha256 前后一致）。

### 三条性能事实（实测，别再试）

| 场景 | 数字 |
|---|---|
| 全书 OCR（465 页纯扫描 dpi200） | **34.4 分钟**（2061.6 s，≈4.4 s/页） |
| 快速通道（只扫 20 页） | **76.6 s** |
| 已有文字层的书 | **57.9 s** |

**多路并行 OCR 不可行**（源码级证据）：`flutter_onnxruntime` 的 `run()` 在 Windows 上是**平台线程同步执行**
（`flutter_onnxruntime_plugin.cpp` 里 `HandleMethodCall→HandleRunInference(L103)` 直接同步 `Ort::Session::Run`；
`windows/` 下 `std::thread`/`std::async`/`PostTask` **0 命中**），且单实例已吃满 6 物理核。
实测 1/2/4 isolate 与多进程全部 **0.94–1.00×**。正确性无损，只是**并发没有并行**。

**降 dpi 不换速度只换精度**：检测器 `limit_type=min` 会把短边统一放大到 736，
耗时由扫的页数决定。dpi 100 → 标题 0/28 错；dpi 60 → **6/28 错**且**不更快**（80s vs 82s）。
所以界面**已移除**质量档选择器，固定 dpi 100。

### 架构

| 文件 | 职责 |
|---|---|
| `flutter_ocr/lib/toc/toc_parse_v2.dart` | V2 解析器（照搬 toc_forge + 标注的偏离） |
| `flutter_ocr/lib/toc/toc_page_map.dart` | 印刷页 → 物理页分段映射 |
| `flutter_ocr/lib/toc/toc_full_pipeline.dart` | 一键流水线 + 断点续跑 + 快速通道 |
| `flutter_ocr/lib/toc/toc_add.dart` | `previewTocAdd`/`applyTocAdd`（两个三档策略） |
| `flutter_ocr/lib/pdf/pdf_outline_writer.dart` | 书签+内链写入（pdf_document，Apache-2.0） |
| `flutter_ocr/lib/pdf/text_spans.dart` | 文字层 → spans（支持「跳过 OCR」） |
| `flutter_ocr/lib/pdf/font_coverage.dart` | 静态码位表（**运行时不读任何字体文件**） |
| `toc_app/lib/toc_page.dart` | 唯一界面 |
| `toc_app/lib/pdf_thumb.dart` | 缩略图渲染（后台 isolate + LRU） |

### 门禁

```
flutter_ocr : flutter analyze 零 issue ; flutter test 174 passed / 6 skipped
toc_app     : flutter analyze 零 issue ; flutter test 54 passed / 4 skipped
```
（skip 是「需要真进程 + 40 分钟」的 OCR 端到端，理由写在用例里，**不是漏测**。）

### 真书回归基准（数字不得回退）

| 书 | 页数 | 条目/标准答案 | 跳转正确率 |
|---|---|---|---|
| 叙事的虚构性 | 465 | 28/33 | **100%** |
| 宏观经济学二十五讲 | 496 | 148/152 | **97.97%** |
| 英文观止 | 193 | 41/46 | **100%** |
| 癌症的分子基础 | 603 | 63/64 | **98.41%** |
| 高等微积分（回归基准） | 348 | 141/151 | **97.87%** |

未匹配条目**全是封面/书名/版权/前言/目录**——目录页本身不列这些。

### 交付与运维

完整说明见 **`docs/桌面端-目录书签应用-交付与运维说明.md`**：
用法、三条安全设计（另存为/覆盖确认/写入前预检）、性能构成、**四条已试过并证明不通的优化**、
失败模式排障（`errno=5` 是**输出临时文件**建不出来，不是源文件被占用）、杀毒排除建议、离线构建。

---

## 0. 下一个窗口先读什么（按顺序）

| 顺序 | 文档 | 用途 |
|---|---|---|
| 1 | **`docs/安卓移植-交接说明.md`** | **当前主任务**：把 OCR + 文字层搬到 Android |
| 2 | **`docs/安卓移植-文件同步清单.md`** | 协作规则：开工前必须跑 `scripts/check_sync.ps1` |
| 3 | `docs/安卓移植-交接说明.md` §5 | **反面清单**：六条已失败并回退的优化，别重做 |
| 4 | 本文档 §4 | 全部历史任务的结论与证据 |

**开工第一条命令**（退出码非 0 就先同步，别动手）：
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File G:\OCRPDF\scripts\check_sync.ps1
```

**权威源**：`flutter_ocr/lib/`。`ocr_test/lib/ocr/` 只是镜像，必须逐字节一致。

---

## 1. 项目目标

用户要做**自己的笔记软件**（Flutter，Windows 优先），三项 OCR 能力：

1. **手写笔迹转文字** —— 应用内采集的矢量笔迹（策略：只留接口，缺系统识别器时提示用户安装）
2. **图片/PDF 内嵌 OCR** —— 已用 Dart + ONNX 跑通
3. **OCR 结果写成 PDF 隐形文字层** —— Dart 侧已实现，6 关验收过 5 关

**用户硬约束（不可违背）**：

- 体积小 + 识别率高（拒绝 300MB 方案，拒绝"先上线再优化"）
- 默认离线；云只走第三方 API，用户自担费用，**绝不自建服务器**
- Windows 优先，移动端暂不考虑
- 不嵌整个字体，只嵌需要的字
- 公式功能定位是"噱头"，可牺牲

---

## 2. 当前真实进度（已逐条复验）

| 需求 | 状态 | 证据 |
|---|---|---|
| ① 手写 | 🟡 **探测完成，端到端已交接** | 本机实测有 3 个手写识别器含中文；`recognize()` 卡在 PIID，已交业务侧，见 `docs/手写识别-交接给业务项目.md` |
| ② OCR | ✅ **跑通且已优化** | **3,292 ms（原 11,145）** / 59 框 / 与 Python 61 框 IoU 匹配 56/61、平均 IoU 0.980 |
| ③ 文字层 | ✅ **六关全过 + 328 页压测** | 幂等重跑 SHA-256 相同；全量 +1.86 MB / 5.66 KB/页，像素 36.5 亿字节零差异 |

### 需求③ 验收结论（来源 docs/Dart文字层-独立验收.md，我已抽验 3 条属实）

| 关 | 判据 | 结果 |
|---|---|---|
| A1 文本回读 | count_chars=661、与 Python 基线 difflib=1.000000 | ✅ 过（附 `²` U+00B2 缺字 5 个，母字体 simhei 无此码位）|
| A2 像素零差异 | 首页渲染逐像素比对 | ✅ **diff 0 / 2,787,239，max 0**（我独立复验过）|
| A3 体积 | FontFile2 ≤ 8KB | ✅ +8,917 B，字体 5,896 B |
| A4 幂等 | 二次注入 pagesStamped==0 **且字节不变** | ✅ **已修复**：pagesStamped=0 但字节 +3,267（出现 2 份字体程序）；Python 参考实现 Δ=0 |
| A5 位置对齐 | 逐字符框 vs golden | ✅ 525/525 = 100%，误差 ≤0.0001 pt |
| A6 旋转页 | 字面/真实两种 /Rotate 场景 | ✅ 均过，墨迹覆盖 99.23%/99.42% |

**我（本次会话）独立复验的 3 条**：
- sha256 `2ace6d80…` 与文档一致（962,883 B）
- 像素 diff 0 / 2,787,239，max channel 0
- count_chars = 661，文本 `1.4多元函数的全微分及偏导数\r\n例 1 . 4 . 1 4…`

### 代码位置（需求③）

```
flutter_ocr/lib/pdf/
├── pdfium_ffi.dart   (14.3KB)  FFI 绑定加载 + dll 解析
├── ttf_builder.dart  (29.8KB)  合成字体（嵌进 PDF 的那份）
├── layout.dart       (12.0KB)  坐标换算 + 逐字铺宽
├── text_layer.dart   (14.5KB)  文字对象；INVISIBLE 在第 430 行
└── inject.dart       (10.9KB)  入口：读 PDF + spans JSON，写隐形文字另存
```

**隐形关键**：`text_layer.dart:430` 调 `FPDFTextObj_SetTextRenderMode(obj, FPDF_TEXTRENDERMODE_INVISIBLE)`。
注释正确记录了 PDFium 的硬要求：字形轮廓清空会导致 `count_chars()=0`，必须保留非空轮廓。

---

## 3. 已验证的事实（不要重新论证）

### Python 侧（G:\OCRPDF\src\ocrpdf\）

| 模块 | 状态 |
|---|---|
| inject（隐形文字层） | tests/run_acceptance.py PASS 10/0，11 条断言 |
| ocr（识别适配） | 独立复审通过，18/19 模块 import |
| toc（目录书签） | 348 页真书验证，151 节点，偏移 12 页 70% 置信 |

技术结论：

- 隐形 = render mode 3（`3 Tr`），叠加在扫描原图上，像素零差异
- 必须嵌**子集**字体：不嵌则 PDFium 读不到中文（Chrome/Edge/pdfrx 全废）
- 逐字符写入 + 按宽度比例铺满 → 对齐误差 ±3.4%（整行写入偏 -42.9%）
- 按需子集：1000 唯一字 → 22.8KB；完整嵌入 → 9.5MB
- 扫掠件快路径（抽内嵌图替代渲染）快 23%，OCR 结果零差异
- 多进程反而慢 40%（ONNX 单进程已吃 6.5 核）
- 垃圾书签（.pdg/纯页码）可直接删
- **增量保存会再嵌一份页面图像**（scan.pdf 953,966 → 1,916,845 B），必须整份重写（`_kSaveFlags = 2`）

### Dart 侧（G:\OCRPDF\flutter_ocr\ + ocr_test\）

```
flutter_ocr/lib/ocr/rgb_image.dart       (166行) 图像+双线性缩放/裁剪/旋转/CHW归一化
flutter_ocr/lib/ocr/det_postprocess.dart (378行) DB检测后处理（连通域/最小外接矩形/unclip）
flutter_ocr/lib/ocr/onnx_ocr.dart        (371行) det→cls→rec+CTC
flutter_ocr/assets/models/               15.47MB ONNX模型+字符表
```

算法 Python 交叉验证（.build/algo_verify.py）：最小外接矩形 0.00%、unclip 最终框 0.33%、CTC 一致。

font_subset 中文字体子集化已实测（.build/font_probe2.log）：
simhei 9.29MB + 3018 码位 → **0.78MB / 456ms / 91.6% reduction**，TTF magic 00 01 00 00。

---

## 4. 下一步任务（按优先级）

### 任务 0：~~修 A4 幂等缺陷~~ ✅ 已完成（根因：判定前就无条件造字体，字体随 SaveAsCopy 落盘；改为预检先行 + _passThrough 原样拷字节。复测 962,883 → 962,883，SHA-256 相同）

### 任务 1：~~OCR 性能优化~~ ✅ 已完成（11,145 ms → 3,292 ms）

**原判断「热点是 resize + 连通域」是错的。** 实测最大单项是 det-infer 4,660 ms，真因是 onnx_ocr.dart 漏实现 RapidOCR 的 reduce_max_side(2000)，把 21.5MP 原图几乎原样喂给 det。补上后 det 输入 1440x1984，det-infer 4,660 → 522 ms。顺带修掉 4 个与 cv2 的语义偏差（膨胀方向 / 4连通→8连通 / minAreaRect 退化 / 坐标漏 np.round），框数 54 → 59，与 Python 61 框 IoU 匹配 30/61 → 56/61，平均 IoU 0.817 → 0.980。调度方用 Python 真值三方比对裁决：保留修改，不回退。详见 docs/OCR性能优化-交付说明.md。封顶默认开启，关闭用 capMaxSide:false 或 DSH_OCR_NO_MAX_SIDE=1。

### 任务 2：~~框数对齐~~ ✅ 基本解决（54 → 59，Python 61）

随任务 1 的 4 个 cv2 语义修复一并解决。剩 5 个极小孤立字符（20-40px 高）在封顶后分辨率不足丢失，是封顶的固有代价。

（原计划：换真正的 CHAIN_APPROX 轮廓提取）

### 任务 3：~~`²` 缺字~~ ✅ 已解决

不需要换字体——所有字形都是 1x1 方块，为源 cmap 缺失的码位补一个方块字形 + 默认 advance 即可，代价 +40 B，字符级召回 520/525 → 525/525。⚠️ 但许可问题仍然成立

### 任务 3.5：~~328 页真书压测~~ ✅ 已完成

OCR 18.3 min（3,348 ms/页）/**0 失败**，注入 4.8 s，+1.86 MB（5.66 KB/页），回读 216,954 chars / **0 空页**，
召回 100%（10 页抽样），幂等**逐字节相同**，像素 **36.5 亿字节零差异**，内存 1.5 GB 不泄漏。

**归因纠正（重要）**：耗时由**字符数 / rec 输入量**驱动，**与框数无关**——
Pearson(boxes, ocr_ms)=+0.096，Pearson(rec_infer, boxes)=+0.006，Pearson(rec_infer, ocr_ms)=+0.968。
机制：rec 每批 6 框，`imgW = 48 × 批内最大宽高比`，同批被最宽那个拉伸。
**分片键用 Σ(48×aspect) 或 chars，绝不能用 boxes。** 优化方向：按宽度分档分批（padding 浪费 9.8%）。

**两个会误判的数字**：单页基线把耗时高估 3 倍（并发污染）、体积高估 11%（字体未摊薄）；
`count_chars` 比 spans 字数虚高 22%（pdfium 把换行/空格算进去了），别拿它直接对 spans 断言。

**⚠️ 原「静默退出」结论已作废（已排查，见 `docs/长跑静默退出-排查结论.md`）**：
进程**没有崩溃也没有退出** —— 328/328 页全跑完（json 328 个、CSV 328 行、checkpoint_0328 @ 05:53:11），
Windows 事件日志里 **ocr_test.exe 零条 Application Error**（同期 notecraft.exe 的崩溃被正常记录，说明日志有效）。
真相是 **stdout 重定向在 43 KB / 167 行后失效**，日志停了 13 分钟而进程仍在干活。

**内存也不是泄漏**：预热后（page 40+）线性斜率 **−0.164 MB/页（负数）**，
920→1575 是前 10 页预热（ORT arena + 模型权重），之后是 1.5 GB 平台期。RADAR_PRE_LEAK_64 是被那次跳变误触发。

**四项健壮性缺陷已修复并实测生效**（见 `docs/OCR健壮性加固-交付说明.md`）：
① 每页 OCR 加超时（默认 120 s，`DSH_OCR_TIMEOUT_MS` 可调）—— 强制 1 ms 超时实测：记录失败页、批次继续、3.9 s 正常退出
② 日志额外落盘 `<outDir>/run.log`，不依赖 stdout（两次测试均成功落盘）
③ 0 字节 PNG 显式拦截，报 `png is 0 bytes (render silently failed)` 而非含糊的 decode failed
④ resume 跳过路径不再 `catch (_)`，打印页号与原因
`flutter analyze lib` 零 issue、`flutter test` 22/22、正常路径零回归。

⚠️ 超时的真实限制：`Future.timeout` 只是不再等待，**native 计算无法取消**。超时页的 native 线程可能仍在跑。
若某页反复超时，应**重建 session** 而不是继续复用。

**产品侧要点（集成时照做）**：OCR 必须包超时 / 进度不靠 stdout / 失败带页号与原文 / 渲染后校验非空；
1.5 GB 建议跑独立 worker 并在结束时释放。
另：渲染会静默产出 0 字节 PNG（p323，pypdfium2 不报错），**渲染后必须校验文件大小**。

报告：`docs/全量压测-交付说明.md`（agent 详细版在 `.tmp/stress/STRESS_REPORT_328.md`）。

### 任务 3.6：~~Android 方案调研~~ ✅ 已完成

`flutter_onnxruntime` 1.9.0 **官方支持 Android**（pubspec platforms 实测）。
**纯 Dart 的 OCR 代码零改动可复用**（rgb_image / det_postprocess / preprocess / onnx_ocr 全部跨平台）——
这是当初"不依赖 OpenCV"的直接回报。
APK 增量约 **26 MB**：ORT arm64-v8a 压缩后 10.1 MB + 模型 15.5 MB（实测 AAR 解包）。
**不要换 Paddle Lite**（要用 .nb 模型 + 重写推理层，收益不明确、代价确定）。
详见 `docs/Android-OCR方案调研.md`。

### 任务 3.7：~~OCR 性能优化第二轮~~ ✅ 已完成（未达标，已停）

页级墙钟 **3,498 → 3,267（−231 ms，−6.6%）**，recognize 口径 3,129 → 3,044（−2.7%），
**结果逐字节相同**（30 页 1,399 span / 0 处框不符 / 坐标漂移 0.0000 px / 文本 0 处差异）。

⚠️ **测量噪声 ±130 ms**：同一份新代码重复跑 5 次，墙钟在 3,152–3,424 之间波动（spread 273 ms），
而旧代码只有 50 ms 波动。**任何单次数字都不可信，对外只给区间。**
一致性校验：三项独收益相加 −111−90−32 = −233 ms ≈ 聚合实测 −231 ms。

三项落地：零拷贝取 RGB（−111 ms）、cap-resize 三通道手工展开（−88 ms）、cls 批 6→32（−32 ms），
另有 GC/缓存被动收益 −70 ms。

**⚠️ 一条重要教训（会重复踩）**：**任何改变"同一批包含哪些框"的优化都会改变识别结果。**
「rec 按宽度分档分批」实测 `rec_infer` −179 ms，但 **28/30 页文本变了**——根因不是 padding，
而是 `imgW = round(48 × 批内最大 aspect)` 决定零填充宽度，双向 LSTM 反向看到的后缀长度随之改变，
CTC 解码输出被改写。框数和坐标完全没变，只有文本变。已回退。

**归因纠正**：那 394 ms「未归因」不是 toRGB，是 **rec 输出张量的平台通道编组**（305 ms），
`flutter_onnxruntime` 的固有成本，只能靠减小张量治。**加大 batch 是反向优化**（张量更大、编组更贵）。

**口径警告**：Python 计时**含** PNG 解码，Dart `ocr_ms` **不含**。做对比必须先换算到同口径。

**剩下 280 ms 已停止追**：唯一可动的是 Fork `flutter_onnxruntime` 改传 `Float32List`，
或裁张量宽 T——但按上面那条教训，动 T 极可能改文本，性价比不划算。

详见 `docs/OCR性能优化-第二轮.md`。

### 任务 7：~~目录书签写回 + 目录页内链~~ ✅ 已完成（真书跑通）

**这是「智能识别目录页并加书签 + 点击跳转」的实现**，用户要的两个能力。

- `flutter_ocr/lib/pdf/bookmark_writer.dart`（702 行，上层规划）+ `pdf_outline_writer.dart`（316 行，底层 `writeOutline`）
- 真书 348 页实测：**131 书签 + 131 内链**（5 个目录页），点击区**行覆盖率 100%**，文字层 **348 页逐页零差异**，像素零差异，耗时 **~2.1 s**
- 门禁：`analyze` 零 issue，`flutter test` **62/62**

**四个必须记住的坑**：
1. **Link `Rect` 的坐标系是「左上原点、y 向下」**（Flutter 口径），不是 PDF 用户空间。**PDF 原生是左下原点 y 向上，写之前必须翻**（`bottom = mediaBox.top - rect.bottom`）。翻错一行内链全错位。
2. ~~追加书签会写坏原有最后一个同级书签的标题~~ —— **旧写入库（Syncfusion）的 bug，迁移到 pdf_document 后已不存在**。该规避机制连同「读回旧书签再拼进来」一起移除；`rebuildOutline: true` 现在的语义是「清空旧书签，只写我们的」，不会翻倍。
3. **`/Outlines` 是直接字典的 PDF**：旧库（Syncfusion）连打开都 TypeError，需先 `make_indirect` 归一化。**新库 pdf_document 自动改成间接对象**，无需预处理。
4. **跳过 `page==null` 节点会让层级错乱**：要用写入栈同一套规则复算 level，不能直接用 `TocNode.level`。

**⚠️ 已知可用性缺陷（解析侧）**：A 路径 143 节点里 12 个 `page==null` 被跳过，**其中含「第1章」这类顶层节点**（章标题那行拿不到页码、页码与标题粘连如 `·.·130`）。后果：书签栏里找不到「第1章」，只有一堆 `1.1.x`。

**⚠️ 产品化风险**：70 MB 书 `save()` 内存常驻 **1.4 GB** / 峰值 **1.9 GB**（无流式返回整份 `List<int>`），Android 中端机有被系统杀的风险。建议书签写回放桌面端，或限制文件大小。

**✅ 许可**：写入层已从 Syncfusion（商业许可）迁到 **pdf_document 12.0.0（Apache-2.0）**，实现替代验证：三本真书书签/内链 0 差异、文字层相同、像素 maxDiff 0，写盘快 7–8 倍，包源码省 3,570 KB。**唯一剩余阻断项是内嵌字体 `simhei.ttf`**（商业字体），需换 OFL 字体，见 `docs/依赖许可与合规风险.md`。

详见 `docs/目录书签与内链-交付说明.md`。

### 任务 6：~~目录/书签识别（TOC）Dart 移植~~ ✅ 已完成

**此前遗漏项**：`src/ocrpdf/toc.py`（525 行 Python）在 HANDOFF 里记录过，但「下一步任务」从未列出，
Dart 侧一直是零。本轮补齐。

交付 `flutter_ocr/lib/toc/` **5 文件 1,010 行**：toc_types(180) / outline_reader(121) / toc_parser(334) / toc_calibrate(167) / toc(208 桶)。
测试 `test/toc/` 2 文件 490 行；验证工具 `ocr_test/bin/toc_{verify,golden_diff,pipeline_smoke}.dart`。

**两个降级分支都与 Python golden 逐节点零差异**（调度方独立复跑，非执行者自述）：
- outline 分支：151 节点，`info={source:outline, offset:12, confidence:0.702, matched:131, total:151}`，604 个字段值 0 差异
- toc_page 分支（pikepdf 去掉 /Outlines 的副本）：143 节点，`info={source:toc_page, offset:null, confidence:0.0, matched:131, total:143}`，0 差异
- 全链路烟测：348 页 OCR spans + PDF 书签 → 151 节点嵌套树（封面→扉页→版权→前言→目录→第1~7章），层级/物理页/印刷页全对

`flutter analyze lib` 零 issue ｜ `flutter test` **54 passed / 1 skipped**

**⚠️ 关键语义**：`print_page` **允许为负数**（封面 -11、扉页 -10）。前置页在印刷页码体系里位于第 1 页之前，
这是正确行为，**绝不能 clamp 成 0 或 null**，且不影响跳转（跳转用物理页 `page`）。

**⚠️ 已知局限（不要过度承诺）**：只在 1 本书上验证，且 `confidence=0.702` 只有 70% 确定性。
实测失效场景：编号前有装饰线、页码在左、全角句点、**无编号靠缩进表示层级**（算法靠编号点数推层级）。
另：命名目标（/Dest 是名字）在 Python 与 Dart 行为不同（真实书 0/165 条不同，合成样张 1/14），已在代码注释说明。

详见 `docs/TOC目录识别-Dart移植交付.md`。

**Android 侧待办**：TOC 的纯逻辑（681 行）零改动可复用，`outline_reader`(121) 走 pdfium bookmark API，
与文字层共享同一个 pdfium 前置条件（Android 版 pdfium 已于任务 5 解决）。**尚未在 Android 上验证。**

### 任务 5：~~安卓移植~~ ✅ 已完成（2026-10-21，真机一加 13 实测）

**结果读 `docs/安卓移植-实施报告.md`。** 一句话：OCR 真机 p0000=6框/62字、p0005=32框/951字，与 Windows 基线完全一致；文字层注入 962,889 B/662 字符、二次注入字节全等、与 Windows 产物只差 pdfium 自身的 `/ID` 抖动（13 字节）；Dart 侧新建 `lib/pdf/render.dart` 并证明与 pypdfium2 逐像素一致。

**遗留一个性能问题（已定位待优化）**：`rec-transfer` 真机 5,877 ms vs Windows ~394 ms（p0005 总耗时 11.4 s vs 6.4 s 的全部差额），纯搬运、与算力无关。

历史任务书摘要（供追溯）：
- OCR 算法 1,418 行**零改动**可用（架构无关，已逐项验证）
- PDF 文字层只需改 `pdfium_ffi.dart:21` 库名 + 版本解析（算法层 1,100 行不动）
- 内存**先测再改**：Android 侧插件返回 `FloatArray`→Dart `Float32List`→命中快路径，**可能本来就比 Windows 省**
- 初始化必须传 `loadFromAsset: true`（默认 false 在 Android 上必失败）

### 任务 4：手写接口（需求①）

**⚠️ 原结论已作废**：~~探测 `InkAnalyzer.SupportedLanguages`~~ —— **这个 API 不存在**
（.NET 反射 GetMember 返回 0 个成员；winmd 里搜不到该字符串）。`docs/选型报告.md` 里
"一个手写识别器都没注册、系统白嫖路线不成立"的结论就是这么来的，**它是错的**。

**实际情况（实测）**：本机装了 3 个手写识别器，含 `Microsoft 中文(简体)手写识别器`。
真正的列表在 `InkRecognizerContainer.GetRecognizers()`。

**已完成**：探测 + 接口骨架（`flutter_ocr/lib/handwriting/` 六个文件，`probe()` 真 FFI 跑通）。
**未完成**：`recognize()` 端到端——卡在构造 `InkStrokeContainer` 需要 `IIterable<InkPoint>` 的 PIID
（`RoGetParameterizedTypeInstanceIID`）。`win32` 6.4.0 已证伪（无 Ink/IIterable/RoGet 符号）。

**已交接给业务侧项目**（沙箱有 3 个硬限制：Dart 子进程管道被拒 / pwsh 7 加载不了 WinRT / 拿不到真实手写样本）：
详见 `docs/手写识别-交接给业务项目.md`。

**Android 侧**用 ML Kit Digital Ink Recognition（`google_mlkit_digital_ink_recognition` ^0.16.1），
0 体积（模型按需下载）、完全离线、300+ 语言含中文。

---

## 5. 本机环境关键事实

| 项 | 值 |
|---|---|
| Flutter/Dart | H:\dev\flutter\bin\ |
| Visual Studio | H:\VS2022（非默认路径）|
| Python（带全部OCR依赖） | H:\DSH-data\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\python\python.exe |
| 系统 Python | C:\Python315\python.exe（3.15，装不了 onnxruntime，勿用）|
| Python 依赖目录 | G:\OCRPDF\.tmp\site |
| ONNX 原生库（已解压） | G:\OCRPDF\.tmp\onnxruntime-win\onnxruntime-win-x64-1.28.3 |
| pdfium.dll（Dart 用） | G:\OCRPDF\ocr_test\.dart_tool\lib\pdfium.dll |

**Windows build 六个坑**：

1. flutter_onnxruntime 要从 GitHub 下载 onnxruntime zip，沙箱会卡死 → 手动解压放到
   `ocr_test/build/windows/x64/plugins/flutter_onnxruntime/onnxruntime/onnxruntime-win-x64-1.28.3`
2. ONNX 头文件含非 ASCII + MSVC /WX → windows/CMakeLists.txt 的 APPLY_STANDARD_SETTINGS 加 `/utf-8 /wd4819`
3. CMake install 默认装到 C:/Program Files 无权限 → `-DCMAKE_INSTALL_PREFIX=G:\OCRPDF\ocr_test\out`
4. flutter test 跑不了（缺平台实现）→ 必须 build windows 后跑 exe
5. **pdfium_dart 的 build hook 会崩**：native_toolchain_c 0.19.5 调 vswhere，VS2026 输出含中文+控制字符 →
   `FormatException: Control character in string`。解法：设 `VSLANG=1033` 让 vswhere 输出 ASCII，
   或给 pdfium_dart 传预编译 pdfium.dll 跳过编译（本条**已验证可用**——lib/pdf/ 就是这样建成的）
6. `dart run` 解析 pdfium.dll 依次试 `$PDFIUM_DLL` → exe 同目录 → PATH → 向上找 `.dart_tool/native_assets.yaml`。
   在 ocr_test 目录外跑必须显式 `$env:PDFIUM_DLL='G:\OCRPDF\ocr_test\.dart_tool\lib\pdfium.dll'`

**构建**：

```powershell
cd G:\OCRPDF\ocr_test
H:\dev\flutter\bin\flutter.bat build windows --debug
cd build\windows\x64
& 'H:\VS2022\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe' `
  -DBUILD_TYPE=Debug -DCMAKE_INSTALL_PREFIX='G:\OCRPDF\ocr_test\out' -P cmake_install.cmake
```

**跑 OCR 拿结果**：

```powershell
$exe='G:\OCRPDF\ocr_test\build\windows\x64\runner\Debug\ocr_test.exe'
$wd ='G:\OCRPDF\ocr_test\build\windows\x64\runner\Debug'
$p=Start-Process -FilePath $exe -WorkingDirectory $wd -PassThru `
   -RedirectStandardOutput 'G:\OCRPDF\.tmp\app_out.txt' -RedirectStandardError 'G:\OCRPDF\.tmp\app_err.txt'
# 结果同时写 G:/OCRPDF/.tmp/dart_ocr_result.txt
```

**警告**：`ocr_test/bin/dart_layer_verify.dart` 第一步就删输出文件，
**不要用它做验收**（会删掉交付产物 fixtures/scan_dart_layer.pdf）。验收用自建入口，输出写 .tmp\acceptance\。

---

## 6. 用户偏好与沟通方式

- 会追问"为什么"，**禁用含糊表述**（"效果更好"）。给数字和证据。
- 明确拒绝：体积妥协、先上线再优化、自建服务器、模糊承诺。
- 要求**每步有可验证产出**。
- 提过"市面软件用 ABBYY API"——已查明 MarginNote 确实用 ABBYY（官方案例），授权费未公开；我们的 pdfium 方案已验证够用。
- 对 AI 实现持怀疑态度（"AI 做的能信吗"）→ 所有关键算法都做了 Python 交叉验证。

---

## 7. 文档索引（G:\OCRPDF\docs\）

| 文档 | 内容 |
|---|---|
| Dart文字层-交付说明.md | 需求③ 交付说明 |
| Dart文字层-独立验收.md | 需求③ 6 关验收（A4 不通过）|
| P1-Dart移植评估.md | Dart 可行性、font_subset 发现 |
| 体积vs识别率-真实边界.md | 为什么 300MB、四路对比 |
| 选型报告v2.md | 引擎选型 |
 | P0-接口契约.md | Python 侧数据格式与验收线 |
 | P0-交付说明.md | 缺陷清单、教训、性能记录 |
 | 文字层-已验证事实.md | 全部实测数字 |

---

## 8. 一句话交接

**Dart 侧 OCR 与隐形文字层都已跑通（文字层 5/6 关过，A4 幂等字节不变未过）。
下一步：修 A4 → OCR 性能优化 → 框数对齐 → 换 OFL 字体解决 ² 缺字 → 手写接口。**
---

## 9. 给 PC 端开发的同步需求（2026-10-22）

**必读：`docs/给PC端-同步需求.md`**

要点速览：
1. 你用的 **pdfrx 2.9.0 要求 `pdfium_dart ^0.4.0`**，而 `flutter_ocr` 原来锁 `^0.3.1`（两者无交集，pub 会解析失败）。安卓侧已升到 `^0.4.0`；PC 端若直接依赖 `pdfium_dart` 也要同步升。
2. 0.4.0 起**原生构建需要 C 工具链**（新增 `PdfiumProcessGate`），安卓侧已用 NDK 28.2.13676358 验证可编译。
3. 全进程只能有一份 pdfium（`libpdfium.so` 裸名加载）；不要自己塞 jniLibs，也不要引入自带改名版 pdfium 的包。
4. 安卓四条硬约束：`largeHeap="true"`、前台服务 + `PARTIAL_WAKE_LOCK`、逐页 checkpoint + 进程外看门狗、R8 keep `ai.onnxruntime.**`。
5. 改了 OCR/渲染后，真机 10 页基线必须对得上：`0:6/62 1:6/52 2:42/758 3:24/728 4:33/939 5:32/951 6:16/363 7:59/381 8:87/455 9:95/547`。
