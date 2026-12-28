# 阅读顺序 order-snap 修复：收紧不得榨干窄栏线

日期 2026-11-05 · 范围 `flutter_ocr/lib/ocr/onnx_ocr.dart`、`flutter_ocr/lib/ocr/reading_order.dart`、`flutter_ocr/test/ocr/order_snap_test.dart`
构建：`ocr_test`（与 flutter_ocr 的 8 个 OCR 源文件 md5 一致）· 全部数字来自真实二进制批量跑 `DSH_OCR_BATCH=1`

## 0. 结论

| 项 | 验收要求 | 实测（改后） | 判定 |
|---|---|---|---|
| 地狱书 20 页 ratio | ≥ 0.82，且不低于 0.98×0.8339 = 0.8172 | **0.8547**（改前 0.8520；snap-off 0.8339） | 通过，且超过目标 0.8339 |
| 地狱书 coljump | ≤ 66 | **38**（改前 38，snap-off 66） | 通过 |
| 地狱书 spans / bagF1 | 不退化 | 1231 / 0.9722（改前同值） | 通过 |
| 英文教材 20 页 ratio | ≥ 0.8140 或无回归 | **0.8097**（改前 0.8097，snap-off 0.8090） | 0.8140 无法复现（见 §5.1）；对改前、对 snap-off 均无回归 |
| 假书 87 页 spans/文本/顺序 | 0 变化 | **0 变化**（逐页逐 span 比对，含 bbox） | 通过 |
| 四本真书 TOC 页顺序 | 书签准确率不变 | 24 页 TOC 页 span（文本+bbox+顺序）**改前 = 改后** | 通过（按 §5.2 口径） |
| 门禁 | flutter_ocr ≥294/6；toc_app 70/4；两者 analyze 干净；sync 36/4 | 300 passed / 6 skipped；70 passed / 4 skipped；两处 No issues；all in sync 36 source / 4 assets | 通过 |

一句话机制：**收紧（把 det 框的空白页边裁到墨迹）可以只作用在排序器本来就信任的栏线上（宽度 ≥ trustedGapFrac × 内容宽 = 2%），
窄于 2% 的竖直空隙一律不收紧**——因为把一条窄缝榨成空白，等于凭空给 XY-Cut 造出一次页顶切分。

## 1. 旧 snap 为什么吃掉栏线

- 排序用的几何收紧 `orderSnapRect` 只改排序矩形、不改输出 bbox（`onnx_ocr.dart:63-98`；:69-80 记录了上一轮修掉的「封顶坐标系漏乘 ratioW/ratioH」）。
- 触发条件原来是「该框与任一 `PageGutters` 栏线相交就收紧」：旧代码 `if (snapOrder && gutters.overlapsAny(boxes[i].bbox[0], boxes[i].bbox[2]))`，即 `span_split.dart:206` 的 `overlapsAny`。
- `overlapsAny` 只问「相交」，不问「这条栏线够不够宽」。当栏线本身只有几个像素（det 框两侧各有一点空白），收紧后两侧墨迹正好接上，栏线区间内的框覆盖率变成 0 → XY-Cut 在页顶沿该 x 切一刀。
- 命中实例：地狱书 p7（三栏目录，75 span）。数字栏墨迹 x≈910-1015、菜名栏 1028-1245，中间只隔 **9.5px（封顶坐标 706.55-716.06）= 内容宽 596 的 1.60%**，33 个框压在上面。旧行为 ratio 0.8543，整页读成「21,22,23…全部数字 → 再全部菜名」；snap-off 是 0.9081（21、菜名1、22、菜名2…，与 Acrobat 一致）。
- 为什么别的页没炸：地狱书其余 19 页的栏线都在 2.15%-6.97% 内容宽，p7 是唯一低于 2% 的。英文教材里也有窄栏线（p0009 1.04%、p0034 1.45%、p0148 0.99%、p0175 1.51%/1.24%），但那些页的 det 框本来就不压线，收紧不起作用，所以 delta 一直是 0。

## 2. 现在靠什么挡住（file:line）

| 位置 | 内容 |
|---|---|
| `flutter_ocr/lib/ocr/reading_order.dart:55` | `const double trustedGapFrac = 0.02;`（原 `_trustedGapFrac`，改为公开 + 注释说明它是「排序器信任栏线的下限」，收紧侧复用同一门槛，不新造第二套栏线模型） |
| `flutter_ocr/lib/ocr/reading_order.dart:346` | `final narrow = gap.width < trustedGapFrac * contentW;`（原用法，行为不变） |
| `flutter_ocr/lib/ocr/onnx_ocr.dart:107-120` | `bool snapGutterOverlaps(PageGutters gutters, double x0, double x1, double minWidth)`：`overlapsAny` 的加宽版，宽度 < minWidth 的栏线直接跳过 |
| `flutter_ocr/lib/ocr/onnx_ocr.dart:123-131` | `double _contentWidth(List<List<double>> bboxes)`：内容宽 = det 框整体 x 跨度 |
| `flutter_ocr/lib/ocr/onnx_ocr.dart:654-655` | `final contentW = _contentWidth(...)` / `final minGutterW = contentW <= 0 ? 0.0 : trustedGapFrac * contentW;` |
| `flutter_ocr/lib/ocr/onnx_ocr.dart:670-671` | 新触发条件：`if (snapOrder && snapGutterOverlaps(gutters, bbox[0], bbox[2], minGutterW))` |
| `flutter_ocr/lib/ocr/onnx_ocr.dart:744-747` | `DSH_OCR_ORDER_DEBUG=1` 的 `[order-snap]` 行新增 `minW=`，便于现场判断某页是否被门槛挡住 |

- 仍然复用 `PageGutters`（`span_split.dart:144-199`，右边缘族 + 左边缘族、6px 容差、每侧 ≥3 框、宽度 8px-12% 内容宽），没有引入第二个栏线模型，也没有新增任何环境变量。
- `DSH_OCR_NO_ORDER_SNAP=1` 语义未变：`snapOrder` 仍一次性关掉整个收紧块，排序退回 det 原框（snap-off 基线 0.8339 / coljump 66 本轮重测一致）。
- 收紧仍然只写 `orderX[i]` → `orderBox` → `sortByReadingOrder(bbox: (b) => orderBox[b] ?? b.bbox)`；输出 bbox/文本路径未动。假书 87 页与四本真书 TOC 页的 span 全等即为证据。

## 3. 前后对照（真实二进制）

### 3.1 地狱书 20 页（seed/harness 同 `docs/地狱书-最新构建复测.md`）

总计：改前 snap-on **0.8520** / median 0.9008 / coljump 38 / spans 1231 / bagF1 0.9722
→ 改后 **0.8547** / median 0.9093 / coljump **38** / spans **1231** / bagF1 **0.9722**
（snap-off 对照：0.8339 / 0.8903 / coljump 66 / 1231 / 0.9722）

逐页（只列变化，其余 19 页 ratio 与 coljump 完全一致）：

| page | 改前 ratio | 改后 ratio | delta | 改前 cj | 改后 cj | snap-off cj |
|---|---|---|---|---|---|---|
| p7 | 0.8543 | **0.9081** | +0.0538 | 0 | 0 | 0 |

参照（未变）：p21 0.9104/cj1、p34 0.9123、p43 0.8913/cj3、p57 0.6159、p74 0.9290、p90 0.9560、p137 0.9507/cj1、p146 0.8894/cj9、p164 0.9314/cj0（snap-off cj4）、p168 0.8722、p191 0.9481/cj2、p226 0.9694、p232 0.9761/cj1（snap-off cj25）、p295 0.8177、p300 0.8435、p303 0.9239/cj3、p312 0.5649/cj9、p314 0.5678、p332 0.7160/cj4。

p7 的顺序证据：span 数 75→75，文本多重集完全相同（`Counter(spans)` 相等），改后的序列**逐项等于 snap-off 序列**；前 4 个 span 从 `['21','22','23','24']` 变回菜名列。整页 20 页里 19 页 span 逐项相同，唯一差异页是 p0006.json（p7）。

### 3.2 英文教材 20 页

改前 0.8097 / median 0.8945 / coljump 51 / spans 1377 / bagF1 0.9792
改后 **0.8097 / 0.8945 / 51 / 1377 / 0.9792**，20 页逐页 ratio 与 coljump 完全一致（0 页变化）。
snap-off 对照：0.8090 / 0.8945 / coljump 52。

### 3.3 假书 87 页（`.tmp/fakebooks`，22 个书目录：F1-F8c、P30_46、P36_62、S1-S8、VAR）

逐页比较 `{text, bbox_px} 序列`（顺序即阅读顺序）：**pages compared 87 · identical 87 · changed 0**。
快照：改前 = `bin_before`（改动前构建的私有副本），改后 = `bin_after`，同一 manifest、同一 seed、同一机器。

### 3.4 四本真书（TOC 页，书签准确率的输入页）

| 书 | 页数 | TOC 页（0-based） | 参与比对页 | span 差异 |
|---|---|---|---|---|
| book3（465p） | 465 | 11,12（report.json） | 9-14（6 页） | 0 |
| book1（496p） | 496 | 17-21 | 16-23（8 页） | 0 |
| B1（193p） | 193 | 7,8 | 6-10（5 页） | 0 |
| B2（603p） | 603 | 17,18 | 16-20（5 页） | 0 |

book3 的样本（0-based 9-14）还与归档生产快照 `.tmp/e2e_book3/spans.json` 做了对照：**0-based 9、10 两页逐 span 完全一致**；0-based 11-14 与归档不同（当前模型/构建与归档快照的年代差异，与本次改动无关——同一页改前=改后）。

## 4. 代码改动（只此三处文件）

```diff
# flutter_ocr/lib/ocr/reading_order.dart
-const double _trustedGapFrac = 0.02;
+/// 公开给排序用的几何收紧（onnx_ocr.dart 的 orderSnapRect）：收紧只能把排序器
+/// **本来就信任**的栏线变干净，不能把一条窄缝榨成空白（那样等于凭空制造一次切分）。
+const double trustedGapFrac = 0.02;
-    final narrow = gap.width < _trustedGapFrac * contentW;
+    final narrow = gap.width < trustedGapFrac * contentW;

# flutter_ocr/lib/ocr/onnx_ocr.dart  (+ 34 行 helper)
+bool snapGutterOverlaps(PageGutters gutters, double x0, double x1, double minWidth) { ... }   // :107
+double _contentWidth(List<List<double>> bboxes) { ... }                                        // :123
+final contentW = _contentWidth(<List<double>>[for (final b in boxes) b.bbox]);                 // :654
+final minGutterW = contentW <= 0 ? 0.0 : trustedGapFrac * contentW;                           // :655
-        if (snapOrder && gutters.overlapsAny(boxes[i].bbox[0], boxes[i].bbox[2])) {
+        if (snapOrder &&
+            snapGutterOverlaps(gutters, boxes[i].bbox[0], boxes[i].bbox[2], minGutterW)) {    // :670
+      ' minW=' + dbgMinW.toStringAsFixed(1) +                                                // :747 debug
```

新增单测 `flutter_ocr/test/ocr/order_snap_test.dart`（6 条，接在原有 4 条后面，共 10 条全绿）：
窄栏线不解锁（p7 实测几何 9.5px vs 门槛 11.92px）、门槛为 0 时完全复现旧的 `overlapsAny` 行为、宽栏线照旧解锁、窄宽共存时只有宽的解锁、相切不算压住、无栏线页从不收紧。

## 5. 门禁输出（tail）

```
flutter_ocr$ flutter test --no-pub
01:17 +300 ~6: All tests passed!

toc_app$ flutter test --no-pub
07:55 +70 ~4: All tests passed!

flutter_ocr$ flutter analyze --no-pub
No issues found! (ran in 14.3s)

toc_app$ flutter analyze --no-pub
No issues found! (ran in 12.3s)

$ powershell -File scripts/gen_sync_manifest.ps1
manifest written: G:\OCRPDF\docs\android-sync-hashes.txt
entries: 36
$ powershell -File scripts/check_sync.ps1
  OK        assets/models/ch_ppocr_mobile_v2.0_cls_infer.onnx
  OK        assets/models/ppocrv4_dict.txt
RESULT: all in sync
  files checked: 36 source, 4 assets
```

`ocr_test/lib/ocr` 已同步为与本仓库同内容（`check_sync.ps1` 会把镜像一起校验，本轮通过）。`docs/android-sync-hashes.txt` 因源文件改动由 `gen_sync_manifest.ps1` 重写（这是脚本自身的产物，非人工改动）。

## 6. 残余风险 / 未测面

1. **英文教材 0.8140 无法复现**。`.tmp/eng20/run/metrics.json`（归档）用同一 `gate.norm` 算得 0.7977，本次改动前构建实测 0.8097；`docs/OCR文字层与阅读顺序-阶段交付.md:54` 的 0.8140 在现有产物里找不到出处。本轮只能给出「相对改前与相对 snap-off 均无回归」。要达标需另开一轮（p35 0.3544、p60 0.4696、p470 0.5620 三页是主要缺口，属排序器对多块页面的处理，与本次收紧无关）。
2. **四本真书只测了 TOC 页（24 页）**，没跑全书（1757 页 ≈ 4 小时）。理由是书签准确率的输入只来自 TOC 页；但「非 TOC 页顺序变了导致正文阅读顺序变化」这一类风险本轮未覆盖（对书签指标无影响，对阅读体验可能有影响）。
3. **未测的页面类**：单栏 + 2% 以上栏线（表格列线）被收紧的页；旋转/180° 页里墨迹镜像未修正的那一类（`onnx_ocr.dart:77-80` 明确不在本轮范围）；det 框整体内容宽异常（<100px）的极小图。
4. **假书基线的进程切分**：87 页单进程跑会在第 41 页静默退出（RSS ≈1.5GB，未打印错误），因此改前快照页 0-40 来自一个进程、41-86 来自分块进程；改后全部为 15 页分块。逐页比较结果 0 变化说明该切分未引入差异，但严格意义上两次运行的进程拓扑不同。
5. **假书目录的实际规模与任务书不一致**：任务书说「19 本 / 65 页」，`.tmp/fakebooks` 实际是 22 个书目录 / 87 页（F1 5、F2 4、F3 4、F3b 3、F4 4、F5 4、F6 4、F7 3、F8 4、F8b 3、F8c 3、P30_46 3、P36_62 3、S1-S8 各 3、VAR 16）。本轮把存在页全跑了（87 页），结论是 0 变化，比任务书要求的覆盖面更大。
6. 本仓库无 VCS；改动前的原文备份在 `.tmp/ro_snap2/bak/{onnx_ocr.dart,reading_order.dart}.bak`。

## 7. 复现

```bash
# 构建（ocr_test 镜像 flutter_ocr 的 OCR 源文件）
cd G:/OCRPDF/ocr_test && H:/dev/flutter/bin/flutter.bat build windows --release

# 批量跑（任选 manifest：hell20 / eng20 / m_fb_0..5 / m_*_toc）
cd G:/OCRPDF/ocr_test/build/windows/x64/runner/Release
export DSH_OCR_BATCH=1 DSH_OCR_STAGES=1 DSH_OCR_TIMEOUT_MS=600000
export DSH_OCR_MANIFEST=G:/OCRPDF/.tmp/hell_re/run/manifest.json
export DSH_OCR_OUTDIR=G:/OCRPDF/.tmp/ro_snap2/run_x
./ocr_test.exe

# 评分 / 逐页比对
python .tmp/ro_snap2/eval.py hell20_x run_x .tmp/hell_re/run/acrobat.json      # ratio/median/coljump/spans/bagF1
python .tmp/ro_snap2/ident.py run_def run_new                                  # 逐页 span 全等检查
python .tmp/ro_snap2/fbdiff.py fb_before fb_after .tmp/ro_snap2/fb_map.json     # 假书 87 页
```

产物目录：`.tmp/ro_snap2/{run_def,run_nosnap,run_new,engdef,eng_nosnap,eng_new,fb_before,fb_after,bk3_*,book1_*,b1_*,b2_*,bin_before,bin_after,eval json}`。
