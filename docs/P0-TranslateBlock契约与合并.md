# P0 完成：TranslateBlock 契约与合并

日期：2026-11-27 ｜ 依据：`docs/PDF翻译与星图-整链路实施指导.md` §2 / §3 / §8

## 一、做了什么

新增 `flutter_ocr/lib/ocr/translate_block.dart`：

| 项 | 内容 |
|---|---|
| `BlockKind` | title / text / caption / footnote / header / aside / formula / table / other |
| `blockKindOfLabel` | PP-DocLayout 标签 -> BlockKind |
| `TranslateBlock` | id / page / kind / bboxPx / bboxPt / sourceText / spanIds / translatedText |
| `blocksFromSpans` | 行级 span -> 块级 block |

**合并原则**（文档 §2）：同栏 + 同 kind + 纵向间距 < 1.5 倍行高。
「同栏」判据：与组内任一 span 的 x 重叠 >= 较窄者的 50%。

**两个口径**都留在 block 上（文档 §3 的警告）：`bboxPx` 是位图像素（与 span 同口径），
`bboxPt` 由 `px * 72 / dpi` 算出。下游写 PDF 用 `bboxPt`，避免各自再换算一次。

**没有改 SpanList**（文档 §10 风险 4）：本层只消费 `ocrpdf.spans/1`。

## 二、输入层现状（文档 §3 说两条路在 Block 层汇合）

| 来源 | 实现 | 状态 |
|---|---|---|
| 原生 PDF | `text_spans.dart` 的 `spansFromTextLayer`（pdfium `FPDFText_GetCharBox`）| **已有** |
| 扫描 PDF | `onnx_ocr.dart` -> `span_split` -> `reading_order` | **已有** |

两条路都产出 `List<Map>`（`text` / `bbox_px` / `conf`），口径一致。
**所以 P0 不需要新写输入层**。

## 三、验证

- **9 个单元测试**（`test/ocr/translate_block_test.dart`）：合并、断段、不同栏、kind 覆盖、
  bboxPt 换算、空输入、toJson
- **1 个端到端测试**（`test/ocr/translate_block_e2e_test.dart`）：真实 PDF
  （`mixed_page.pdf`，原生文字层）-> spans -> blocks，断言「span 恰好被块引用一次」
  且「每个 span 文本都出现在块文本里」
- **全量 469 测试全过**（原 459 + 新增 10）
- `flutter analyze lib` 零问题

## 四、下一步（文档 §8 的 P1）

P1 = 翻译编排（API）：

1. 队列优先级：标题 -> 摘要 -> 引言 -> 正文按阅读顺序 -> 图注/表格 -> 参考文献
2. 每块请求带：源语言、目标语言、块类型、术语表、前后各一块上下文
3. 三项校验（不过自动重试一次）：数字/公式原样、句子数对应、未混入源语言
4. 双击插队

**需要先定：翻译 API 用哪家**（文档 §4.3 方案 A：OpenAI 兼容接口）。

## 五、附注：一个走不通的路

`ocr_test/bin/translate_blocks_e2e.dart` 用 `dart run` 跑不起来 —— `pdfium_dart` 需要
native build hook（CBuilder 要 Visual Studio），`dart run` 环境没有。
**端点验证要通过 `flutter test` 跑**（现有测试都是这么做的）。脚本保留作参考。
