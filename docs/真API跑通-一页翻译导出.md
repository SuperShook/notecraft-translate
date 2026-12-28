# 真 API 跑通：一页中文 → 英文 → 导出 PDF

日期：2026-11-27 ｜ 状态：**可用，有 4 个已知残留**

## 一、API

```
endpoint  https://maas-api.unisound.com/v1/chat/completions
model     u2-flash（1M 上下文）
```

OpenAI 兼容，`/v1/models` 与 `/v1/chat/completions` 都通。单次翻译约 1.5 秒。
模型会在 `reasoning_content` 里给思考过程，`content` 里给译文 —— **取 `content`**。

## 二、实测结果

```
[translate] 翻译 23 块，失败 0 块          耗时 34 秒
[export]   导出 11.0 KB：1 页，涂白 23 块，译文 24 行，失败 0
```

**译文质量**（样例）：

```
The DNA damage checkpoint is a signal transduction pathway that monitors
DNA integrity and delays cell cycle progression when damage occurs.

When DNA is damaged, ATM and ATR kinase are recruited to damage sites,
and phosphorylates downstream Chk1 and Chk2.
```

**保住了**：图（圆 + 斜线 + 箭头）、表格线、页码、版式。

## 三、这一轮修掉的三个 bug（都会导致成品不可用）

### 3.1 `FPDFPageObj_CreateNewRect` 的参数是 `(x, y, w, h)`

我按 `(left, bottom, right, top)` 传，宽高变成「绝对坐标值」，白块涨成整页大小：

```
        期望 [60.6, 59.2, 80.1, 70.2]
        实际 [60.6, -712.6, 140.7, 70.2]   ← 高 782.8 = 整页
```

**后果**：图和表格线全被盖没。验算方式：`x + w = 60.63 + 80.06 = 140.69` 对上输出的 140.7。

### 3.2 白矩形必须调 `FPDFPath_SetDrawMode`

`CreateNewRect` 建的是**路径对象**，默认「不填充也不描边」。不调 `SetDrawMode` 的话
白块根本不画出来 —— 实测 `drawings` 带填充数为 **0**，原文完全没被盖住，译文直接叠在原文上。

### 3.3 同一行的相邻 span 没合并

`_sameColumn` 要求「x 重叠 ≥50%」，而**同一行的 span 是水平相邻、根本不重叠**。
结果每块只剩一个词，模型只能逐词翻：

```
修复前  p0_b19 -> DNA    p0_b20 -> damage    p0_b21 -> response    p0_b22 -> (DDR)
修复后  p0_b5  -> When DNA is damaged, ATM
        p0_b6  -> and ATR kinase are recruited to damage sites,
```

改法：`_continues` 加「同一行且 x 间隔 ≤ 2 倍行高」这条判据（分栏空隙远大于它，不会误并）。
块数从 41 降到 23。

## 四、4 个已知残留（按严重度）

| # | 现象 | 原因 |
|---|---|---|
| 1 | 字距被拉开（`checkpoi nt`、`moni tors`、`i ntegrity`）| 子集字体的 advance 正常（256/128 已验证），问题在 pdfium 写文字对象时的字距计算，待查 |
| 2 | 图注重叠（`Fi gure3-2`）| 原文「图 3-2」的白块没完全盖住，块框比实际文字窄 |
| 3 | 标题下残留一个 `.` | 同上，标点超出块框 |
| 4 | 右上有一处译文重影 | 原文档右侧另有一个图注块，位置与主图注重叠 |

**残留 1 最显眼**，也最可能是「写文字对象时的水平缩放/字距」问题，不是子集化的锅。

## 五、怎么跑

```bash
cd flutter_ocr
DSH_TRANSLATE_ENDPOINT="<endpoint>" \
DSH_TRANSLATE_KEY="<key>" \
DSH_TRANSLATE_MODEL="u2-flash" \
flutter test test/ocr/translate_real_api_test.dart
```

**key 走环境变量，不写进仓库。** 缺任一变量整组跳过。

## 六、全量

**503 测试全过**，`analyze lib` 零问题。

---

# 追加：2026-12-13 普通 OpenAI 兼容 API 全流程实跑

用户提供的是一个通用 OpenAI 兼容中转（非翻译专用 API）：/v1/models 只有 gpt-6.2-sol。
**结论：普通 chat completions API 完全能当翻译 API 用**（我们所有调用都是
/v1/chat/completions + system/user 两段 + JSON 输出协议，不依赖任何翻译专用端点）。

## 实跑配置（key 走环境变量，不写进仓库）

cd toc_app && DSH_TRANSLATE_ENDPOINT=https://<host>/v1/chat/completions DSH_TRANSLATE_KEY=... DSH_TRANSLATE_MODEL=gpt-6.2-sol flutter test test/real_api_flow_test.dart

- 样本：fixtures/realbooks/roskin50_orig.pdf 第 2 页（8 块、127 spans 的原生英文书页）
- 链路：runTranslateJob -> translatePdf -> 编排（术语→领域/风格→批量翻译→审校→QA）-> 导出
- 结果：**ok=true，8/8 译出，failed=0，耗时 220.2s**；输出 PDF 第 2 页读回 68 spans，
  原英文 Preface/Michael 已删，中文译文可读回
- QA：1 条（fit minor）（真实译文有一块略超框，不拦）
- **坑：单次 chat 可到 60s+（术语调用实测 61.2s）** -> OpenAiCompatProvider 默认
  timeout 60s 改 **180s**（否则第一通就超时）

## 这次同时补上的两项

1. **扫描页局部背景补丁**（26a5202）：扫描页涂白不再用单色矩形，改 4×4 采样网格
   （框外四边取通道中位数 -> 按格线性插值），export/preview 同口径。
2. **表格按单元格拆分翻译**（c938c9e）：table 版面框内 span 按行/列拆成
   kind=text 的单元格块（可翻译、可涂白重画），单格保持旧行为；删字阈值 0.5->0.25
   （一行文字元素横跨同排多格时 0.5 永远删不掉）。合并单元格/多行单元格会被拆开（启发式 v1）。

## 测试总账

- flutter_ocr：test/ocr + test/pdf = 431 个用例（11 skip）；并发全量跑时
  disk_space_ffi_test 的 <50ms 计时断言偶发超时（单跑 9ms 过，非功能问题）
- toc_app：translate_page + translate_preview + full_flow_mock_e2e + controls_fit 全过
