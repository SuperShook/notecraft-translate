# retain-pdf 架构分析与复刻方案

日期 2026-12-11。仓库：G:/OCRPDF/retain-pdf（MIT，commit f358e60）。所有数字为本机实测（find | xargs cat | wc -l，排除 node_modules/target/dist）。

## 1 规模：五种语言，约 70 万行

| 语言 | 文件 | 行数 | 干什么 |
|---|---|---|---|
| Python | 1595 | **267,207** | 全部算法流水线：OCR 归一、翻译编排、版面/排版、渲染调度、各种 agent |
| Rust | 892 | **191,969** | 服务层：HTTP API、任务队列、数据库、文件、账号、模型 provider、CLI |
| TypeScript | 1313 | **148,178** | 前端（React）与 Node 侧工具 |
| JavaScript | 99 | 23,112 | 其中 **17,614 行是自研渲染引擎 rpr** |
| CSS | 225 | 35,007 | 前端样式 |
| Markdown | 825 | 80,033 | 文档 |

结论：这不是一个"库"，是一个完整产品。我们不可能整体复刻，只能挑。

## 2 五个运行时的分工

    前端 React/TS  ──HTTP──▶  Rust 服务（api/cli/jobs/relay + 15 个包 + SQLite）
                                    │
                                    │ spawn 子进程：retainpdf-pipeline <命令>
                                    ▼
                             Python 流水线（pipeline / translation / *-agent）
                                    │
                                    ├─ 产物写到 job 目录（document.v1.json、译文、PDF）
                                    └─ 可选：调 Rust 的 retainpdf-proc（LLM 执行器，默认未启用）
                                    │
                                    ▼
                             Node 渲染引擎 rpr（17.6k 行 JS）或外置 typst 二进制

进程边界：Rust 是唯一对外接口；Python 是被拉起的 worker（配置项 pipeline_command 默认 retainpdf-pipeline）；渲染引擎是 Node 子进程或外部二进制。

## 3 Python 各包规模（我们要抄的就是这块）

| 包 | 行数 | 内容 |
|---|---|---|
| backend/pipeline | **38,006** | ocr（OCR 归一、document.v1、目录页/符号表/公式编号）、render（版面、排版、擦除、引擎调度） |
| backend/translation | **29,012** | 编排层：单位切分、占位符、校验→动作、断点、QA |
| backend/translation-classic | **20,379** | 提示词与请求组装、术语预扫、精修、编辑部 |
| backend/translation-agent | 9,047 | agent 式翻译（通读定术语→逐块→审校） |
| backend/ask-agent | 6,317 | 阅读页提问 agent |
| backend/api (py) | 3,460 | Python 侧胶水 |
| backend/toc-agent | 3,313 | 目录翻译 |
| backend/base | 2,566 | 零依赖底座（断点、上游标签、路径） |
| backend/math | 1,637 | 公式处理 |
| backend/table-agent | 2,261 | 表格翻译 |

## 4 能直接搬的（MIT，纯 Python，零第三方依赖）

| 包 | 行数 | 依赖 | 能不能搬进 Flutter 产品 |
|---|---|---|---|
| retainpdf-base | 2,566 | **无** | 能（但要 CPython 运行时）|
| retainpdf-math | 1,637 | **无** | 同上 |
| retainpdf-translation | 29,012 | PyMuPDF、requests | 去掉 PyMuPDF 那一处（domain_context.py:13）后可搬 |
| retainpdf-translation-classic | 20,379 | 上面三个 | 同上 |
| retainpdf-translation-agent | 9,047 | 标准库 + 上面 | 同上 |
| toc-agent / table-agent | 5,574 | 标准库 | 同上 |

**搬的前提只有一个：产品里要有 CPython。** 体积代价实测约 +30~36 MB（stdlib 19.5 + python312.dll 7 + 需要的 DLLs + 源码 2.2 + requests 1.5）。

## 5 搬不动的

| 部分 | 为什么 |
|---|---|
| Rust 服务层 192k 行 | 桌面单机不需要 HTTP API/队列/多用户/SQLite 后台 |
| React 前端 148k 行 | 我们是 Flutter |
| Node 渲染引擎 17.6k 行 | 需要 Node ≥22.8；我们已有 pdfium 写层 |
| 外置 typst 二进制 | 桌面分发不可控 |
| document.v1 + checkpoint + manifest 全套 | 为长文档/断点设计，我们页数少 |

## 6 复刻方案（目标形态：Flutter + Dart 单进程，可选 CPython 插件）

### 6.1 我们已经有、不需要抄

PDF 读写（pdfium）、GPU OCR（det/rec/cls）、版面检测（DocLayout-S）、隐形文字层（一行一对象、Tr 3、合成字体子集）、出厂自检（verify.dart）、判卷工具链（pdfium 口径）。

### 6.2 要抄的，按收益排

| 顺序 | 功能 | 它的实现 | 我们的做法 | 工作量 |
|---|---|---|---|---|
| 1 | **术语硬约束** | 送模型前把 preserve/canonical 术语换成占位符（term_protection.py:33-63）| Dart 纯逻辑，改 translate_block + provider 提示词 | 1 天 |
| 2 | **未翻检测** | 英文词 ≥12 且 ≥ 汉字数/2（english_residue.py:243-255）| Dart，替换现有写反的条件 | 半天 |
| 3 | **校验→动作表** | 16 类 issue 每类固定动作（quality.py:118-159）| Dart，扩展现有 3 条校验 | 2 天 |
| 4 | **收尾补译** | 扫未翻块，单条请求，≤64 块（untranslated.py:24-26）| Dart，加一轮补译 | 1 天 |
| 5 | **QA 报告** | 九类检查，产物落盘（qa/report.py:71-81）| Dart，产出 json | 2 天 |
| 6 | **施工模板：涂白+排版** | cover_bbox/inner_bbox 分离、三段降级、密度求解 | 已有规格（S1–S8），未实施 | 3–5 天 |
| 7 | 整书 context | 邻 2 块×360 字符 + domain 一次（windows.py:11-12、domain_context.py:102-124）| Dart | 1 天 |
| 8 | Markdown 导出 | document.v1 → md（markdown_fallback.py）| Dart | 2 天 |
| 9 | 目录页拆条目 / 符号表 | toc_pages.py、symbol_pages.py | Dart，依赖版面模型 | 3 天 |
| 10 | 表格转 HTML（可选）| 表格产线另一遍排版 | 需要表格结构模型，体积大，暂缓 | — |

### 6.3 不建议复刻

Rust 服务层、React 前端、Node 渲染引擎、typst、多用户/账号/配额、断点 checkpoint、manifest、阅读页 HTML 重绘。

## 7 一句话结论

它 70 万行里，**和我们真正相关的是 Python 的 26.7 万行**，其中**翻译编排 5.9 万行**是唯一我们完全没有的整块能力；其余（版面、擦除、排版）我们已经有一半以上，缺的是规则不是代码。

要么把 CPython 塞进产品直接跑那 5.9 万行（+30~36 MB），要么按第 6.2 节的 1–5 条用 Dart 重写（约 6.5 天）。**这是一个成本/体积的取舍，不是技术难题。**
