# OCRPDF

> **接手本仓库的 AI：先读这里。** 按顺序：
> 1. **GitHub Issue #1 正文**（唯一交接信：问题、事实、边界、开放问题 T3）
> 2. `scripts/gpt_eval/README.md`（判卷工具箱，克隆 + pip 即可跑）
> 3. `docs/给GPT的实话-更正.md`（历史误报作废清单）
> 4. `ai/TASKS.md` T3/T4/T5/T6/T7/T8/T9/T10 → 动手。
>
> **你机器上没有的东西（正常，别找）**：`.tmp/` 下的一切都是前一 agent 的本机工作区，
> 从未入库；其中需要的东西都已搬进仓库——逐字真值在 `fixtures/*_chartruth.json`，
> 判卷在 `scripts/gpt_eval/score.py`，中英假书在 `fixtures/` 与 `fixtures/padtest/`。
> 文档里残留的 `.tmp/...` 路径是历史记录，一律按上表对应到仓库内文件。
> 两本 50 页真书样本已入库：`fixtures/realbooks/`（英文扫描版 + 原生层参照 + 中文扫描版，
> 约 33 MB）——grid/english 真书判卷在远程也能闭环，见该目录 README。

给扫描版 PDF 叠加**隐形文字层**（可搜索 / 可选中 / 可复制），并支持目录书签与内链写入。
OCR 引擎是 PaddleOCR 系（rapidocr_onnxruntime）的**纯 Dart 移植**，不依赖 Python 运行时。

## 项目组成

| 目录 | 说明 |
|---|---|
| `flutter_ocr/` | 核心库：OCR 引擎（det/cls/rec/layout）、文字层注入、字体合成 |
| `toc_app/` | Windows/macOS/Linux 桌面应用（Flutter） |
| `src/ocrpdf/` | 原始 Python 实现（**参考基准**，Dart 是从它逐行移植的） |
| `docs/` | 设计文档、已验证事实、交付说明 |
| `archive/` | 已封存的技术路线（含死因分析） |
| `scripts/` | PowerShell 门禁、跨平台文字层几何验证脚本 |
| `third_party/` | vendored 依赖 |

## 构建（macOS ARM：插件支持，但工程脚手架未入库）

```bash
cd flutter_ocr && flutter pub get
cd ../toc_app  && flutter pub get
# 仓库里 toc_app 只提交了 windows/ 平台目录。macOS/Linux 上先补脚手架：
flutter create --platforms=macos,linux .   # 只生成缺失的平台目录
flutter run -d macos                        # 或 flutter build macos --release
```

依赖侧已核实支持 macOS arm64：`pdfium_dart 0.4.2` 有 `mac + arm64` 分支
（自动下载 `libpdfium.dylib`），`flutter_onnxruntime 1.9.0` 声明 macos 平台。
注意 `toc_app/third_party/onnxruntime/`（Windows 二进制）未入库，macOS 走插件自带。

**平台依赖情况**（核查过，macOS arm64 无需额外操作）：

- `pdfium_dart 0.4.2`：`hook/build.dart` 显式支持 `OS.macOS` + `Architecture.arm64`，构建时自动下载 `lib/libpdfium.dylib`
- `flutter_onnxruntime 1.9.0`：`pubspec.yaml` 声明了 `macos` 平台，仓库含 `macos/` 插件目录
- 模型文件（`flutter_ocr/assets/models/*.onnx`，共 40.4 MB）走 Git LFS

## 技术栈要点

- **OCR**：det（DB）+ cls（方向）+ rec（CTC），全部 ONNX，通过 `flutter_onnxruntime` 跑
- **文字层**：pdfium FFI —— `FPDFPageObj_CreateTextObj` → `FPDFText_SetText` → `SetMatrix` → `3 Tr` 隐形 → `FPDF_SaveAsCopy`
- **字体**：自建极简 CID TrueType（`ttf_builder.dart`），cmap/hmtx 正确 + ToUnicode 保证回读，不嵌母字体
- **体积约束**：Release 约 66MB，不引新原生库

## 已知问题（重要）

### 1. 文字层逐字定位偏差（长中文行已修复，其他情况仍有限制）

**现象**：文字层的字与可见印刷字有轻微横向偏移，导致框选某些行时要多拖一点。
**量化**（假书真值 + 50 页真书）：
- 逐字 x 误差中位 **2.38–2.47pt**，行首 +0.52pt → 行尾 −6.19pt（线性累积）
- 行框右缘比真值窄：英文 0.39pt / 中文 1.07pt（unclip 调到 2.0 后）

**已试过并证伪的路**（详见 `docs/文字层-已验证事实.md`）：
1. 全局校准系数 —— 跨版式矛盾（F1 最优 1.013，F2 最优 0.999，套错降 60%）
2. 手写 TJ 位移 / Tz+Td / 每字 Tm —— 全部让阅读器把一行切成多段
3. `FPDFText_SetPositions`（pdfium 158+ 实验性 API）—— 位置能精确，但 pdfium 会按字符独立成 run，**每字变成一行**（传全 0 也如此），违反"整行可选中"硬约束

**当前策略**：长中文行从原始图像测量字距，保持「一行一个文字对象」。F1 假书逐字 x 误差中位从 2.596pt 降至 0.027pt，四种版式的实际 PDF 文本、行结构和画面验证通过。英文、短行和不可靠网格仍使用原布局。验证用真值文本隔离几何，尚未运行完整 Flutter 应用测试。详见 [修复说明与复跑方法](docs/修复-中文文字层字距.md)。

### ⚠️ 判卷铁律：不要相信 Adobe DC 文字层

**Adobe DC / 出版社留下的文字层不是真值。** 它本身是早期 OCR 产物（实测 `α亚基→a亚基`、
`β亚基→B亚基`、`γ亚基→丫亚基`、`顺铂→顺粕`），而且**框顺序是随便画的**。
拿它当参照做逐字比对会得出完全反向的结论——修复越准、分数越差。

判卷只能用**自制假书**（`*_truth.json` + PNG，内容与坐标都由我们自己生成）。
详见 `docs/求助-逐字定位偏差.md` §0.1。

### 2. 硬编码 Windows 路径（仅测试）

`flutter_ocr/test/` 与 `toc_app/test/` 中约 13 个文件用了 `C:/Windows/Fonts/...`、`G:/OCRPDF/...` 等路径。
在 macOS 上这些测试会跳过或失败，**不影响 `lib/` 编译与产品功能**。

### 3. 门禁脚本是 PowerShell

`scripts/check_sync.ps1`（46 源文件 + 7 资产指纹校验）、`scripts/gen_sync_manifest.ps1`。
macOS 上需改用等价 bash 或手动对比哈希。

### 4. 英文选区重叠、空格难以选中（2026-11-22 字体修复）

已修正占位字形的 TrueType 坐标编码，并让选区宽度匹配原有 advance。
英文选区宽度减半，原有字符起点不变；空格和标点保留完整矩形及行字号高度。
六本假书和两页英文扫描复现通过两个解析器的原样全文、结构、搜索、起点与像素回归。
760 个有面积空格的内部测试点全部正确命中。桌面拖选手感尚未人工确认。
详见 [修复与复跑说明](docs/修复-文字层选区与字形轮廓.md)。

### 5. 中英混排、全角宽度和提前选中（2026-11-24）

已实现混排联合字距估计、按出现位置的全角宽度、独立墨迹轮廓，以及阅读器鼠标端点修复。公开扫描混排起点中位降至 0.145–0.169pt，规则中文仍为 0.067pt；全角行 18.407→0.064pt。文本、行结构、对象数和扫描像素保持，字体程序满足 ≤100 字形/10KB。

五页分步骤原生验证、英文 50 页回归和阅读器 13 项选区测试通过。阅读器配套代码在 R47 分支；中文完整真书下载中断，原私有样本与 Windows Release 人工拖选未验收。详见 [四步实现与验收边界](docs/修复-中英混排四步.md)、[完整结果](docs/中英混排四步验证.json)。

### 6. 混排局部错位与通用性审查（2026-11-24）

增加有可靠扫描证据的局部区间校准，避免整行字距比例和错误分隔关联拉偏中文。真实中文页已核对的 148 汉字平均紧框左缘误差 0.435→0.085pt；独立长短等宽混排行也改善，另四种衬线/无衬线样本保留原结果。全文、结构、画面、每字体预算和英文 50 页回归通过。结果不代表整页准确率；多本真实中文书及 Windows 人工拖选仍未验收。详见 [修复、Q1–Q4 与剩余误差](docs/修复-混排残余误差与通用性.md)、[完整数据](docs/混排残余误差验证.json)。

## 历史门禁记录（本次结果见混排残余误差修复说明）

```
flutter analyze          # No issues
flutter test             # flutter_ocr: +402 ~14 / toc_app: +155 ~2
```

## 当前配置

| 项 | 值 |
|---|---|
| rec 模型 | **PP-OCRv6_small**（唯一档位；v4_mobile 及其权重已删除） |
| det unclipRatio | **2.0**（PaddleOCR 官方默认；原为 1.6） |
| 版面模型 | PP-DocLayout-S（可选，`DSH_OCR_LAYOUT=1` 开启） |
| pdfium | 0.4.2（chromium/8125） |

## 实测收益（50 页真书，相对原始基线）

| | 英文 Roskin | 中文 cancer p50-100 |
|---|---|---|
| 精确一致率 | 81.5% → **83.8%** | 43.4% → **47.1%** |
| 右缘差 | 0.49 → **0.39pt** | 1.28 → **1.07pt** |
| 结构变化 | 行 2773→2770 | 行 2830→2849 |

## 环境变量（调试/取证）

| 变量 | 作用 |
|---|---|
| `TOC_APP_PDF` / `TOC_APP_OUT` | 无头跑批：输入/输出路径 |
| `TOC_APP_AUTO=ocr` / `TOC_APP_EXIT=1` | 自动执行 OCR 后退出 |
| `TOC_APP_MODELS` | 模型目录（缺省走 assets） |
| `TOC_APP_REC_MODEL` / `TOC_APP_REC_DICT` | 自备 rec 模型+字典（成对） |
| `DSH_OCR_LAYOUT=1` | 启用版面模型（图表框内行重排） |
| `DSH_OCR_SPACE_DUMP` | 落盘逐字帧号/空格概率（JSONL） |
| `DSH_OCR_ORDER_DEBUG=1` | 阅读顺序重排诊断 |

## 许可

见各目录 LICENSE。第三方依赖：pdfium_dart（Apache-2.0）、flutter_onnxruntime、pdf_document/pdf_cos（Apache-2.0）。

### 英文比例字距修复（2026-11-23）

扫描图词间空白决定是否使用比例 advance，保留一行一个对象及原有字号/基线。
50 页英文实际 OCR 逐字中位 2.53→1.44pt；等宽与原有中文假书不退步。
同时修正多字体资源同名导致的 cmap 冲突和判卷脚本空格坐标索引。
详见 [修复与范围说明](docs/修复-英文比例字距与字体资源.md)；
混排自动字距、原私有中文指标和真机拖选仍未验收。
