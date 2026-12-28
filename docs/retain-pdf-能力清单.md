# retain-pdf（wxyhgk/retain-pdf, MIT, commit f358e60）能力清单

> 用途：能力对照与取用决策。全部结论均有 文件:行号 证据，路径相对于
> backend/pipeline/retainpdf_pipeline/ 或 backend/。
> 规模参考：OCR 层 21.7k 行；翻译 29k + 20.4k + 9k 行；渲染输出 11.8k 行。

## 0 与我们的三种方式的关系

| 我们的方式 | 这个库能提供什么 |
|---|---|
| 1 扫描件 → 隐形文字层 | 无。它反而把隐形文字层当噪声剥掉（render/source/preparation/hidden_text_strip.py:81-94，判据 Tr=3 或 /ca≤0） |
| 2 PDF → Markdown | 已完整实现：md/full.md + md/images/（ocr/document_schema/markdown_fallback.py:51-79）、ocr.zip、整库导出 Markdown 文件夹 |
| 3 扫描件 → 原生 PDF（+翻译） | 只出译文版 PDF。workflow=ocr 归一化完即收尾，不产 PDF（ocr/ocr_provider/provider_pipeline.py:443-454）。「原生 PDF 但不翻译」它没有 |

方式 3 要拆两半：不翻译的原生 PDF 它没有；原生 PDF + 译文它有。
但渲染器是文字无关的（render/layout/model/render_text.py:132-141 只认 render_protected_text 一个字符串），
零件够，产品没开这个口。

## 1 任务形态（4 种）

backend/packages/retainpdf-core/src/models/common.rs:35-40

| WorkflowKind | 流水线 | 产出 |
|---|---|---|
| book | OCR → 归一 → 翻译 → 渲染 | 译文 PDF、对照 PDF、Word、Markdown、打包 |
| translate | OCR → 归一 → 翻译，不渲染 | 译文条目 + 阅读页版面 + 按需 Word |
| render | 复用已有产物只重渲（须带 artifact_job_id） | 新译文 PDF |
| ocr | 只 OCR + 归一 | 原文 Markdown / 图片 zip / 页预览 / document.v1，无 PDF |

## 2 OCR 接入（6 种，ocr/ocr_provider/）

| 方式 | 本地/远端 | 关键参数 |
|---|---|---|
| mineru | 远端异步 | 600 页 / 200MB 上限，轮询任务，下 zip |
| paddle·official_http（默认） | 远端 | POST /api/v2/ocr/jobs 轮询；请求 120s、下载 300s |
| paddle·official_cli | 本地子进程（仍打云 API） | 双层超时，总上限 7200s |
| paddle 分片 | 远端 + 本地编排 | 10 页/片、4 并发、15s hedging、每片最多 3 次 |
| glm_ocr | 远端同步 layout_parsing | 10 页/片，并发 1–4，退避 5 次 |
| local / local_command | 本地任意命令 | 读 PDF 写 document.v1，超时 1800s |

统一重试：{408,429,500,502,503,504}、默认 3 次、退避 0.5s 起、认 Retry-After、429 累计等待上限 300s（ocr/retry.py:19-23,120-224）。

GPU：全仓无。唯一内置本地模型是 rapidocr 的 PP-OCRv6 ONNX，CPU 推理，只用于认公式编号（ocr/document_schema/formula_number_ocr.py:18-21）。

## 3 document.v1 契约 + 规范化增强（12 项）

字段：pages[].blocks[]；block 必填 block_id/page_index/order/geometry.bbox/content/layout_role/
semantic_role/structure_role/policy/provenance/metadata/source/continuation_hint；
lines[]（bbox_precision 四值）、segments[]（score 只在 segment 级，block 级无置信度）；
layout_role 11 值、semantic_role 8 值、block_class 10 值。

增强（不只是搬运）：

1. 坐标缩放对齐 PDF pt；页数/尺寸不匹配报错（pdf_geometry.py:39-129）
2. 估行：只给块不给行的 provider 按文字+框估行并收紧块框（estimated_lines.py）
3. OCR 乱码用原 PDF 文字层回填，只对含 U+FFFD 的块（pdf_text_recovery.py）
4. 行间公式编号四来源：几何配块 → LaTeX tag → 文字层 → 扫描件小模型 OCR（formula_numbers.py）
5. 目录页拆条目：整块目录拆成只框标题的小块 + 页码小块（toc_pages.py:1-30）
6. 符号表拆条目（symbol_pages.py:1-22）
7. 页边溢出 ≤1% 夹回页内（page_bounds.py:30-73）
8. 阅读顺序：主体沿用 provider；GLM 两栏误合按文字层竖缝真拆（glm_ocr_repair.py:87-94）
9. 角色收口：layout_role → semantic_role → structure_role → block_class → policy（contract_v1.py:77-150）
10. text_flow：按角色决定保持硬换行还是合并成段（text_flow.py:6-12）
11. 旧字段兼容层 + 语义视图（legacy_compat.py、canonical_semantics.py）
12. validator 强制一致性（validator.py:43-547）：bbox 四个有限数、line⊆block⊆page、
    geometry.bbox==bbox、type==content.kind、block_class 与角色推导一致、公式编号双向链接…

## 4 页面分析与路由

- 5 类：editable_text / scan_image / pseudo_editable_scan / vector_heavy / mixed_complex
  （render/analysis/profile/models.py:13-19；大背景图覆盖 ≥0.75 阈值 image_background.py:23）
- redaction_route：可编辑→text_layer_only；伪可编辑→visual_cover_and_remove_text；其余→visual_cover
  （render/analysis/route/redaction_route.py:7-12）
- background_route：扫描→image_background；伪可编辑→hidden_text_stripped_source；
  矢量重/混合→cleaned_background；否则→source_pdf_page
- compose_route：可编辑→typst_overlay；其余→typst_background
- 另有两套独立画像：pdf_structure_profile（PDF 自带文字/路径/图框）、visual_profile（每块底色/字色）

## 5 翻译（20+ 项）

| 项 | 做法 |
|---|---|
| 单位 | OCR 块；跨栏/跨页续接合并成组；组上限 1600 字符 / 3 成员 / 12 公式段，超限降级拆单块（core/payload/parts/units.py:21-24,173-185） |
| 上下文 | 邻 2 块 × 360 字符（services/context/windows.py:11-12）；开翻前一次全书 domain/summary |
| 提示词 | 两段 system（稳定规则 / 本批文档指导）+ 纯文本 user 带起止标记（llm/shared/prompt_protocols.py:352-379） |
| 术语 | preserve/canonical 级在送模型前把原词换成 <t1-9e7/> 占位符；preferred 才写提示行（core/payload/term_protection.py:33-63） |
| 术语预扫 | 单独一次调用，600 token 批，多批投票定译法，冲突留档 |
| 风格指南 | 一次调用产 ≤12 条本书规则 |
| 校验 | 16 类 issue → 每类映射固定动作（llm/validation/quality.py:118-159、llm/result_validator.py:96-151） |
| 截断判据 | 源 ≥200 字且译文 <15%（quality.py:62-65） |
| 未翻判据 | 英文词 ≥12 且 ≥ 汉字数/2（llm/validation/english_residue.py:243-255） |
| 重试 | 同条 2 次 → 换 tagged 格式 → raw 兜底 → 保留原文/死信；退避 min(8, 2×attempt) |
| 收尾补译 | 扫阻断性未翻，独立请求，上限 64 块 / 32 并发（services/finalization/untranslated.py:24-26） |
| 校验器 | 数字（科学计数/量级/百分比/年代）、引用（图/表/式/章节号）、漏译、标点、首现括注 |
| 精修 | 挑错 30 条/批 + 定点修改（replace/insert_after，长度预算 1.10，MAX_FIX_ROUNDS=1） |
| 编辑部 | 主编 25 条/批，四选一 patch/rewrite/keep/escalate |
| agent 层 | 通读定术语 → 逐块 → 校验 → 审校 → 改稿，断点续跑 |
| 断点 | 按页 page_hash + item_fingerprints；变回待办直接报 regressed |
| 记账 | translation-manifest.json、revisions.v1.jsonl（乐观锁）、translation-qa.v1.json（9 类） |

## 6 源清理（3 策略）

- pikepdf_text_strip（默认）：物理删内容流文字算子；typst_fill 才是纯盖白
- 命中：文字算子原点在框内 或（重叠面积比 ≥0.15 且高度比 ≥0.2 且 ≥1.0pt²）
  （render/source_cleanup/pdf/hit_test.py:9-11,77-93,151-162）
- 路径：只删像文字的小实心填充（高 ≤32pt 且面积 ≤3500pt²），描边一律不删；图片永不删
  （pdf/path_removal.py:15-17,76-81；pdf/xobject_ops.py:106）
- 保护：公式区外扩 1pt、policy_translate=False 的块、数学字体 span
- 门禁：只有 editable_text 页允许物理删字，其余整页跳过（planning/planner.py:86-89）
- 只擦会渲出译文覆盖层的块（render/policy/cleanup_policy.py:181-184）
- 兜底：跳过页/块强制 use_cover_fill=True 盖采样底色（render/workflow/cover_fallback.py:83-108）

## 7 排版（10 条硬规则）

1. 两级框：cover_bbox 按角色外扩 min(cap, max(1.0pt, 尺寸×ratio))：正文 0.01/3pt、
   图注 0.006/2pt、标题 0.004/1.5pt，公式压力 ×0.75/×0.35；inner_bbox 默认不内缩
   （render/layout/typography/cover_geometry.py:10-41；geometry.py:21-36）
2. 字号：字高中位 ×0.98；正文 ×0.9215；脚注 ×0.78 夹[6.6,14.2]；图注 ×0.86 夹[8.4,10.0]
   （typography/line_metrics.py:46-60；font_size_fit.py:32-43）
3. 页字号锚：0.46 分位，统一容差 0.08pt（block_seed_metrics.py:68-70）
4. 密度求解行距：0.35×OCR反推 + 0.65×zh_target，目标密度 0.72/0.68/0.80，
   6 次迭代容差 0.002（render/layout/leading_fit.py:13-34；payload/body_leading_solver.py:122-184）
5. 装不满放大：density<0.60 时缓升，上限 1.15pt
6. 装不下三段降级：压行距 → 缩字号到 max(4.2, min×0.65) → 仍不行放弃
   （output/typst/fit_helpers.py:192-215）
7. 实测二分：字号 eps 0.08pt，行距 eps 0.01em（output/typst/block_config.py:20-21）
8. 标题：先量原文真实字号，再在 ≤原文内二分（18 次，eps 0.03pt，宽安全 0.92、高 0.94）
   （render/layout/title_binary_fit.py:16-20,92-168）
9. 碰撞：水平重叠 ≥ min宽×0.6 且间距 ∈[0,3pt] → 只压行距，不动文本和框
   （payload/collision.py:26-50）
10. 首行缩进：文字层/墨迹实测，门槛 max(3.0, fs×0.5)，上限 max(8, fs×2.2)
    （payload/first_line_indent.py:112-190）

## 8 渲染引擎与特殊内容

| 项 | 做法 |
|---|---|
| 引擎 | rpr_fit（默认，需 Node ≥22.8，引擎自己写 PDF）与 typst（需外置二进制，600s 超时）；任何失败回退 Typst 且任务不失败（render/workflow/engine_dispatch.py:4-14,124-183） |
| 公式 | Typst 走 mitex；rpr 走 MathJax 3 → SVG；formula_check 查看得见的 LaTeX，命中就改回原文并把原件那块盖回去（output/rpr_fit/formula_check.py:1-13,105-126） |
| 表格 | 另一遍排版：只取 status=translated 且 source_kind=text_layer；原表字符匹配率 <0.5 整张不动；字号 ≤正文×0.9、往下缩到 0.7；线按三线表或全框重画（output/tables/overlay.py:40-60,160-186,242-287） |
| 目录 | 两模式：reflow（当普通块整体重排）/ replace（默认，原位替换：只擦标题字，章号/点线/页码留原图，最多 3 轮，坏了整页退回 reflow）（output/toc_replace/plan.py:1-23,574） |
| 书签 | 抄原文 outline 逐条 remap，标题不翻译（render/document/metadata.py:24-107） |
| 颜色 | 底色亮度 ≤0.42 → 白字；需要时从底图局部采主色（output/typst/color_adapt.py:101-109） |
| 链接 | 渲染后把原 PDF 链接点击区搬移（render/document/link_relocation.py） |
| 图片 | 不重新嵌入，全靠底图；只有整页大背景图（扫描件）用补丁方式擦掉原文区域再写回（render/source/background/image_route.py:19-30） |

## 9 产物清单（12 种）

translated.pdf、side-by-side.pdf（dual 模式或独立工具）、translated.docx（Node 包 retainpdf2doc，
绝对定位文本框 + MathJax→OMML）、ocr.md、ocr.zip、ocr/images/、all.zip、
reader-layout/（manifest + 按页 json.gz + background.pdf + woff2 字体子集 + MathJax SVG）、
fit_report.v1.json、translation-qa.v1.json、toc-upgrade.v1.json、
internal/translation-requests.jsonl（完整提示词与返回，仅管理员）。

## 10 阅读页与 AI

三种模式（原文/对照/译文）、HTML 页照版面色块重绘、侧栏搜索/书签/去过/待改、目录卡、页码映射、
段落就地改译后重新排版、Markdown 双语面板、画笔截图、Ctrl+F 同时搜原文+译文。
AI：翻译 agent、目录 agent、表格 agent（结构不可信先定结构）、阅读页提问 agent（ACP 桥）、OpenUI 互动块。

## 11 书库与运维

书库按 sha256 建档、状态筛选（全部/仅收藏/仅 OCR/已翻译/处理中/失败）、合集、标签、笔记、
译文多版本、同书多次分段翻译合并、SQLite FTS5 trigram 全文搜索（原文+译文同一索引，命中到页/块）、
页配额、每日备份留 7 日 + 4 周、WebDAV/网盘同步、
桌面版（mac/Win/Linux）+ Docker + 局域网共享 + 多用户（已停）。

## 12 图/表识别错会不会损害原文：8 道防护 + 1 个洞

| # | 防护 | 证据 |
|---|---|---|
| 1 | 页面分类门禁：scan_image / vector_heavy / mixed_complex 整页不物理删字 | analysis/route/redaction_route.py:7-12 |
| 2 | 只有会渲出译文覆盖层的块才擦 | policy/cleanup_policy.py:181-184 |
| 3 | 按框命中擦 + 公式 guard 外扩 1pt | source_cleanup/pdf/hit_test.py:77-93 |
| 4 | 图片 XObject 永不删；描边路径永不删 | pdf/xobject_ops.py:106、pdf/path_removal.py:76-81 |
| 5 | 表格专有核对：原表字符匹配率 <0.5 整张不动 | output/tables/overlay.py:59-60 |
| 6 | OCR 误合并大块（≥1000 字 / 字符密度 ≥15 / 与下块重叠 ≥0.6）整块不渲染 | layout/payload/suspicious_ocr.py:14-21 |
| 7 | 翻译失败/公式查不过 → 保留原文、不重排 | layout/model/render_text.py:182-186（481 页事故后加的） |
| 8 | 清理失败/超时/页太大 → 强制盖白兜底 | workflow/cover_fallback.py:83-108 |

洞（专门核过，结论是未找到）：图框内的文字（坐标轴、标注）没有任何排除或保护规则。
图片块自身文字被清空（provider_adapters/glm_ocr/adapter.py:12），
但如果 provider 把轴标签 OCR 成独立文字块，它就和普通正文一样被擦、被重排。
validator 只查 line⊆block⊆page，没有以 image bbox 为参照筛文字块的代码。

## 13 取用建议

| 层 | 从它拿什么 | 理由 |
|---|---|---|
| 方式 1 隐形层 | 不拿 | 它把这一层当噪声剥掉；我们领先 |
| 方式 2 PDF→Markdown | 整体对标：block 语义三件套 + 拆条目 + 估行 + md/images | 这层它最扎实，我们几乎空白 |
| 方式 3 原生 PDF | 拿 6 条：页面分类门禁、按框擦除+公式 guard、可疑块跳过、失败保留原文、表格匹配率门禁、两级框+三段降级装框；自补第 9 道：图内文字保护 | 它踩坑换来的，成本低、防损害 |
| 不拿 | Typst/rpr 双引擎、Node≥22.8 依赖、checkpoint/manifest/revisions、书库/多用户/agent 层 | 工程成本远超收益 |
| 翻译编排 | 可直接复用其 Python 包（见 14） | 依赖极干净 |

## 14 翻译编排能否直接复用（不移植到 Dart）

依赖事实：

- retainpdf-translation（1.21 MB 源码）：仅 PyMuPDF==1.26.5、requests==2.32.5、urllib3==2.5.0，
  外加零依赖的自家 retainpdf-base、retainpdf-math（backend/translation/pyproject.toml）
- retainpdf-translation-classic（0.80 MB）：只依赖上面三个 + 自家包
- retainpdf-base 0.07 MB、retainpdf-math 0.08 MB，dependencies = []（无第三方）
- import fitz 只出现在一处：translation/retainpdf_translation/llm/domain_context.py:13
  （读源 PDF 前 2 页文字做全书 domain 判断），可换成我们已有的 pdfium 取文字
- requests 只出现在 llm/providers/deepseek/、llm/shared/{output_limits,provider_protocol,rust_executor}.py
- llm/shared/rust_executor.py 文件头写明 staged, not the default route → 主线不需要 Rust 执行器

体积口径（本机实测）：

| 项 | 大小 |
|---|---|
| CPython stdlib 本体（Lib 去掉 site-packages） | 19.5 MB |
| python3xx.dll | 7.0 MB |
| DLLs（含 _ssl 等，实际只需子集） | 17.5 MB 全部 |
| 翻译四包源码合计 | 2.16 MB |
| requests + urllib3 + certifi | ≈1.5 MB |
| 我们当前 Release 目录 | 117.9 MB |

结论：去掉 PyMuPDF（换成 pdfium 取文字）后，嵌入 CPython 3.11 + 四个自家包 + requests 的增量约 30–36 MB；
若保留 PyMuPDF 再加约 30 MB 以上。可行路径是嵌入 CPython 只做编排决策、HTTP 由 Dart 侧代理，
或整包嵌入（体积换工作量）。注意 requires-python = >=3.11,<3.12。
