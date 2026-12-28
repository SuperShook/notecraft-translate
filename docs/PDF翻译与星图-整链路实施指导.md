# PDF 双栏翻译 + 星图知识库：整链路实施指导

> 目标：把 PaperDuet 验证过的四条机制（版面保真 / 实时画布 / 真 PDF 导出 / 语义星图）
> 落到 G:\OCRPDF 现有组件上。本文只写"怎么做"，事实与推断分开标注。

## 0. 先分清哪些是事实、哪些是推断

**已从安装包坐实的事实**（paperduet.exe 资源清单 + THIRD_PARTY_NOTICES.txt）：

| 事实 | 证据 |
|---|---|
| 桌面壳是 Tauri 2 + React 19，不是 Electron | `tauri 2.12.5` crate、`@tauri-apps/api 2.12.4` |
| 阅读视图是 PDF.js 渲染的 canvas，不是 PDF 控件 | `/assets/pdf-BQ7uUfjx.js`、`pdf.worker.min-*.mjs`、`@napi-rs/canvas` |
| 版面模型是 Docling Heron + ONNX Runtime | notices 第 6–9 行、5694 行 |
| 语义模型是 EmbeddingGemma-300M（GGUF Q8_0） | notices 6470 行："AI search, sorting papers" |
| 星图**没有任何图形库** | notices 中 three/d3/pixi/cytoscape/sigma 全部为 0 |
| 导出用 pdf-lib + @cantoo/pdf-lib | notices 42 行、pdf-lib 1.17.1 |
| 前端有独立 worker：layout / text / translate / segment | `/assets/layout.worker-*.js` 等 |

**合理推断（未验证，实施时先做小样验证）**：阅读态 = 原页渲染底图 + 遮挡原文 + 原位叠译文；
导出态 = pdf-lib 把底图做 XObject、盖白框、drawText 写译文；星图坐标 = 层级确定性分配 + 语义相似度连边。

---

## 1. OCRPDF 现状盘点（起点比想象的高）

| 环节 | 已有组件 | 状态 |
|---|---|---|
| 扫描 OCR | `flutter_ocr/lib/ocr/onnx_ocr.dart`：det(DB)+cls+rec(CTC) 全 ONNX | ✅ 直接可用 |
| 版面检测 | `layout_detect.dart`：PP-DocLayout-S（可选） | ✅ 可替代 Heron |
| 阅读顺序 | `reading_order.dart`：XY-Cut | ✅ 可用 |
| 跨栏/空格 | `span_split.dart` | ✅ 可用 |
| 数据契约 | `ocrpdf.spans/1`：`(text, bbox_px, conf)` | ✅ 是天然的输入边界 |
| 真 PDF 写入 | `inject.dart` / `text_layer.dart` / `layout.dart` / `ttf_builder.dart` / `pdfium_ffi.dart` | ✅ 已能写隐形文字层 |
| **分段/翻译编排** | 无 | ❌ 需新建 |
| **实时画布渲染层** | 无（现有是"注入后可搜索 PDF"，不是"双语对照阅读态"） | ❌ 需新建 |
| **embedding / 聚类 / 星图** | 无 | ❌ 需新建 |

**结论**：OCR 和写回这两头都已经有了，缺的是中间"翻译编排"和上层"阅读态 + 星图"。
最难的两块（逐字符定位、阅读顺序）不用重做。

---

## 2. 数据契约：一个 Block 打通全链路

现有 SpanList 是行级 `(text, bbox_px, conf)`。翻译需要块级语义，加一层轻量结构即可，
**不要改 SpanList 本身**（它经过大量 golden 对账，改动风险极高）。

```dart
class TranslateBlock {
  final String id;            // 页内稳定 ID：p{page}_b{index}
  final int page;
  final Rect bboxPx;          // 直接沿用 span 的 bbox_px 口径（位图像素）
  final BlockKind kind;       // title/text/figure/table/formula/caption/footnote
  final String sourceText;    // 由若干相邻 span 拼接，保留原顺序
  final List<String> spanIds; // 反查原 span，导出时按它对齐
  String? translatedText;
}
```

生成流程：`spans → layout_detect（补 kind）→ reading_order 重排 → 按 kind + 间距合并成块`。
合并原则是"同栏、同类型、纵向间距小于 1.5 倍行高"，宁可块小一点也别把图注并进正文。

**为什么必须加这层**：PaperDuet 能"双击先译某段""指向一段两边同时亮"，
靠的就是块级 ID 映射；行级 span 太碎，做不了这个交互。

---

## 3. 输入层：原生 PDF 与扫描 PDF 归一到同一条路

这是用户最关心的"两种都能翻译"，做法不是两套管线，而是**在 Block 层汇合**：

- **原生 PDF**：`pdf_document/pdf_cos`（已有依赖）取文本 + 字符框 → 直接构造 SpanList → Block。
  不需要 OCR，也不需要版面模型的文字检测部分——只借它分类。
- **扫描 PDF**：走现有 `onnx_ocr.dart` → `span_split.dart` → `reading_order.dart` → SpanList → Block。

两条路的产物都是 `List<TranslateBlock>`，且 `bboxPx` 口径一致（喂给引擎的位图像素）。
下游翻译、渲染、导出完全不区分来源。

⚠️ 口径陷阱：原生 PDF 的文本坐标是 pt，扫描是 px。在归一处统一乘 `72/dpi`，
并在 Block 上同时保留 `bboxPt` 和 `bboxPx`。项目里 `layout.dart` 已有
`px_to_pt` 的成熟实现，直接复用，别另写。

---

## 4. 翻译编排层（新建，纯 Dart 业务逻辑）

这是 PaperDuet 的 `translate / segment / runner` 三个 worker 干的事，也是唯一需要
从头写的核心。它不碰模型、不碰 PDF，只调度。

### 4.1 队列与优先级

```
标题(title) → 摘要 → 引言 → 正文按阅读顺序 → 图注/表格 → 参考文献
双击某块 → 提到队首（PaperDuet 的"插队"就是这么做的）
```
标题先译是为了让侧栏大纲立刻变成译文——这个体验价值极高，成本却几乎为零。

### 4.2 提示词与质量闭环

每个块的请求要带：源语言、目标语言、块类型、该论文的术语表（glossary）、
前后各一块作为上下文（防断句）。返回后做三项校验，不通过自动重试一次：

1. 数字/公式是否原样保留（正则抽 `\d+` 和公式片段比对）
2. 句子数量是否大致对应（防漏译）
3. 是否混入源语言字符

术语表：论文级 KV，用户可改；改完只重译受影响的块（PaperDuet 0.8.11 的行为）。

### 4.3 模型通道（双通道，按体积约束设计）

这里是**最大约束冲突点**，必须先决策：项目硬约束是"Release 约 66MB、不引新原生库"，
而本地翻译模型（Q4 量化 2B）约 1.5–2GB，llama.cpp 是新原生库。

三条路，按推荐顺序：

| 方案 | 做法 | 体积影响 | 代价 |
|---|---|---|---|
| **A（推荐先做）** | 翻译走 API（OpenAI 兼容），模型不在包内 | 0 | 需网络/密钥 |
| **B（推荐后做）** | 翻译模型做成**按需下载的独立组件**，像 PaperDuet 一样；
不进主包，放应用数据目录，做成独立进程通过 localhost HTTP 通信 | 主包 0 | 需集成一个推理运行时
（可用 llama.cpp 也可复用 onnxruntime 跑小翻译模型） |
| **C（不推荐）** | 把翻译模型塞进主包 | +1.5GB | 直接违反硬约束 |

**先 A 后 B**：A 让你两三天内就能验证整条编排链路是否正确；B 只在确实需要离线时再做，
并且模型按需下载、用完释放（PaperDuet 0.8.15 专门加了这点，说明内存驻留是真痛点）。

方案 B 若复用现有 `flutter_onnxruntime`，可以不引新原生库，代价是可选模型少、
速度慢于 llama.cpp。这是"体积 vs 质量"的权衡，建议做成一个开关让用户选。

---

## 5. 阅读态：画布覆盖层（新建，别做真 PDF 预览）

PaperDuet 的关键取舍：**看的时候是 canvas，存的时候才是 PDF**。

### 5.1 渲染结构（三层）

```
底层：原页整页渲染成图像（pdfium 渲染，已有能力）
      → 图、表格线、公式、水印、页眉全部原样，一个不丢
中层：原文文字位置的遮挡（用底图同色或白色矩形，按 bboxPt 盖住）
顶层：译文文字，按 bboxPt 绘制，字号按框宽自适应
      → 复用 layout.dart 的 k = boxW / natural 思路，改成按译文宽度算
```

**为什么装饰元素不丢**：因为它们根本没进入"处理"流程，而是躺在底层渲染图里。
这比"重建 PDF 再排版"可靠一个数量级——也是 PaperDuet 换语言版面不变的原因。

### 5.2 块级联动（体验的核心）

维护 `blockId → (原文矩形, 译文矩形)` 一张表：

- 悬停原文块 → 高亮译文块（反之亦然）：直接查表画框，不需要文本匹配
- 双击未译块 → 通知 4.1 的队列插队
- 同步滚动/缩放：两边页面尺寸一致，同步 scroll/zoom 即可，无需坐标换算

### 5.3 技术选型

用 Flutter 的 `CustomPainter` + 现有 pdfium 渲染结果即可，不需要引入任何 Web/Canvas 库。
这符合"不引新原生库"的约束，也比 PaperDuet 的 React+PDF.js 栈更轻。

⚠️ 遮挡原文要小心：如果原文压在背景图案上，白块会破坏底图。
PaperDuet 用左右并排（左边保留完整原文）缓解了这点——你可以照抄这个布局决策。

---

## 6. 导出态：真 PDF（复用现有能力，改动最小）

现有 `inject.dart` 已经能把文字按 bbox 写进 PDF 并保存。导出译文 PDF 时：

1. 以原 PDF 页为底（pdfium 已有 `FPDF_SaveAsCopy` 能力）
2. 用 `3 Tr` 隐形模式把原文文字层"消掉"，或按框覆盖
3. 用 `text_layer.dart` / `ttf_builder.dart` 把译文按 bboxPt 写成**可见**文字对象

这样导出的译文 PDF：文字可选中、可搜索、体积极小（复用原页图像资源）。

**硬约束照旧**：
- 一行一个文字对象（否则选区碎裂）
- 文本与译文逐字相同（别为了排版改字符）
- 字体程序 ≤100 字形 / 10KB

三个导出物按 PaperDuet 的做法给：译文 PDF、Markdown、双语对照 PDF。
带批注原文用现有 `pdf_incremental.dart` 的增量写能力。

---

## 7. 星图知识库（新建，数据链比画图难）

### 7.1 边的来源：语义相似度

PaperDuet 用 EmbeddingGemma-300M 给每篇论文编码，余弦相似度超阈值连边。
你的项目已有 `flutter_onnxruntime`，可以直接跑一个中文 embedding 模型
（如 bge-small-zh / gte-small，ONNX 量化后约 30–60MB，**按需下载，不进主包**）。

流程：`论文入库 → 取摘要+标题（或正文前 N 字）→ embedding → 存向量 → 定期批量算相似度`。
⚠️ 不要打开星图时现算，几百篇两两比对会卡死；入库时后台算好存本地。

### 7.2 从向量到图：层级结构

PaperDuet 的星图不是力导向图（没有 d3-force），是**层级 + 确定性坐标**：

```
领域（大星） → 子类（中星） → 论文（小星）
聚类：相似度阈值做连通分量 / 简单 kmeans，不用复杂算法
坐标：每层在同心环上按角度均分，稳定可复现
大小/亮度：论文数 + 阅读时长；读够了变黑洞（纯视觉，无功能意义）
连线：只在 hover/聚焦时渲染，避免几百条边糊成一片
```

### 7.3 渲染

`CustomPainter` 手写 Canvas 2D 足够：星星是径向渐变圆，连线是半透明直线，
"伪 3D"靠缩放 + 视差 + 光晕。双击下钻 = 以该节点为新中心的缩放平移动画
（PaperDuet 的 `trail.js` 就是干这个的，几十行缓动代码）。

**不要引入 three.js / d3**，既违背体积约束也没必要。

---

## 8. 分阶段落地（每阶段有可验证产出）

| 阶段 | 做什么 | 验证方式 |
|---|---|---|
| **P0 契约** | 实现 `TranslateBlock` 生成，打通原生/扫描两条输入 | 同一本书两种来源产出的 Block 序列一致 |
| **P1 翻译编排（API）** | 队列、优先级、术语表、质量校验、双击插队 | 人工读译文，公式/数字不错；术语全文一致 |
| **P2 阅读态** | 三层渲染 + 块联动 + 同步滚动 | 装饰元素零丢失；悬停对应块准确 |
| **P3 导出** | 译文 PDF / Markdown / 双语对照 | 导出 PDF 文字可选中，批注可被 Zotero 读 |
| **P4 星图** | embedding 入库 + 聚类 + Canvas 渲染 + 下钻 | 相似论文聚在一起；换库后坐标稳定 |
| **P5 离线模型** | 按需下载翻译/embedding 模型，本地推理 | 断网可翻译；用完内存释放 |

P0–P2 是最小可用闭环，先做到这里就能验证"格式不变 + 实时翻译"的核心体验。

---

## 9. 开销估算（回答"贵不贵"）

| 组件 | 体量 | 说明 |
|---|---|---|
| 版面 PP-DocLayout-S | 几十 MB | 已有，随包 |
| OCR 三个模型 | 40.4 MB | 已有，Git LFS |
| embedding（按需） | 30–60 MB | 仅 P4 后，不进主包 |
| 翻译模型（按需） | 0.8–2 GB（GGUF Q4） | 大头；0.6B 能跑，2B 是甜点 |
| 主包增量 | **0**（模型全部按需下载） | 守住 66MB 底线 |

运行时：OCR + 版面每页亚秒级；翻译 LLM 每秒几十 token，15 页论文约 1–3 分钟
（PaperDuet 官方数据，M5 Pro）。瓶颈永远是翻译生成，不是版面/OCR。

---

## 10. 风险清单

1. **模型体积 vs 硬约束**：必须按需下载，别塞主包。这是唯一可能推翻架构的点。
2. **遮挡破坏底图**：原文压在图案上时白块难看；用左右并排布局规避。
3. **原生 PDF 坐标口径**：pt/px 混用是 bug 高发区，归一处只做一次。
4. **文字层 golden 不能动**：SpanList / layout.dart 已大量对账，翻译链路只消费不修改。
5. **embedding 冷启动**：入库时后台算，别在 UI 线程现算。
6. **一行一个文字对象**：导出译文时同样适用，否则选区碎裂（README 已知问题）。
