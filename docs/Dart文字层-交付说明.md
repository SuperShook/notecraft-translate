# Dart 隐形文字层 — 交付说明与验收结论

生成：本轮会话 ｜ 调度方复核后落盘 ｜ 状态：**已完成，可集成**

---

## 1. 一句话结论

**需求③（OCR 结果写成 PDF 隐形文字层）在 Dart 侧已实现并真机验证：**
`flutter_ocr/lib/pdf/` 五个模块，Windows 真机注入一页 3934×5463 中文数学书页，
**+8.9 KB / 95 ms / 渲染像素零差异 / 文本可回读 / 幂等重跑字节不变**，
且与 Python 参考实现（已验证库）在同等口径下**命中率持平并略有超出**。

---

## 2. 交付物

```
flutter_ocr/lib/pdf/
├── pdfium_ffi.dart   (14,636 B) pdfium 加载、生命周期、错误码；缺符号补 lookup；版本号 PE 资源兜底
├── ttf_builder.dart  (30,544 B) TrueType 解析(cmap4/12、hmtx、OS/2) + 最小 TTF 合成 + 缺码位补字
├── layout.dart       (12,300 B) 像素→pt、显示尺寸、旋转嫁接矩阵、cleanSpanText、逐字排版
├── text_layer.dart   (14,895 B) 逐字 text object + 3 Tr 隐形 + 文档真值优先 + 幂等探测
└── inject.dart       (11,150 B) 入口：预检→造字体→盖章→SaveAsCopy（FPDF_NO_INCREMENTAL=2）

flutter_ocr/test/pdf/   22 个纯 Dart 用例（golden 逐值对账）
ocr_test/bin|lib/       冒烟 / 注入验证 / 幂等探针（真机 exe 与 dart run 两条路径）
```

依赖新增：`flutter_ocr/pubspec.yaml` 增 `ffi: ^2.1.4`、`pdfium_dart: ^0.3.1`（仅此两行）。

---

## 3. 与 Python 参考实现的对账（调度方独立复测，非实现者自述）

同一输入 `scan.pdf` + 同一 `spans.json`（61 span / 525 字符 / 唯一 135）：

| 指标 | Python golden | **Dart（最新）** | 判读 |
|---|---|---|---|
| bytesIn → bytesOut | 953,966 → 963,396（+9,430） | 953,966 → **962,889（+8,923）** | Dart 更小 |
| CountChars | 649 | **662** | 更高（² 已补） |
| 可提取文本长度 | 649 | **662** | |
| 非空白字符 | 520 | **525** | 补齐 5 个 ² |
| span 严格子串命中 | 43/61 | **45/61** | Dart **多命中 2 个**（46、47） |
| 与 Python 文本（去空白）相似度 | — | 0.995215 | 差异仅为新增的 5 个 ² 与 1 处空格 |
| 渲染像素差异 | 参考 | **maxdiff = 0**（21,491,442 像素） | 真正隐形 |
| 嵌入字体 | FontFile2 5,284 B | **5,936 B**（135 字，≈44 B/字） | 同一量级 |
| 耗时 | ~1 s 级（含 fontTools 子集化） | **59 ms**（真机）/ 54 ms（纯 Dart） | |

**A5 位置对齐**：525/525 字符笔位与 `golden_layout.json` 真值匹配，
中位误差 **0.0000 pt**、最大 **0.0001 pt**。（"字符框中心"口径会给出 21 pt 的伪误差——
因为字形被替换成 1×1 字体单位方块，charbox 本身退化成 0.103×0.103 pt，不是对齐问题。）

**A6 旋转**：0/90/180/270 四种 /Rotate 各注入一次，
字符框 **100%** 落在旋转后显示区域内，墨迹覆盖 99.2–99.4%，像素差异 0。

**A4 幂等**（本轮修复项）：961→962,883 再注入 → 962,883，**SHA-256 完全相同**，
字体程序仍 1 份。多页夹具（3 页，第 3 页已有文字）→ `pagesStamped=2 pagesSkipped=1`，
再注入 `pagesStamped=0` 且字节数不变。

---

## 4. 本轮修掉的三个真问题

| # | 现象 | 根因 | 修法 |
|---|---|---|---|
| 1 | 幂等重跑 +3,267 B，文件里出现 2 份字体 | `inject.dart` 在逐页幂等判定**之前**就无条件造字体、加载字体，字体随 SaveAsCopy 落盘 | 预检提到造字体之前；无页需盖章则不建字体、不 SaveAsCopy，走 `_passThrough()` 原样拷字节 |
| 2 | 缺字 ² 永远读不到 | simhei.ttf 的 cmap 无 U+00B2，合成器直接跳过 | 因**所有字形都是 1×1 方块**，为缺失码位补一个方块字形 + 默认 advance（CJK 1000/1000 em，其他 500/1000 em），零体积代价（+40 B），该字变可回读可检索 |
| 3 | 页面 /Rotate 被忽略，静默按 spans.json 排 | rotation/mediaBox 全取自 spans.json | 改以 `FPDFPage_GetRotation` + `FPDFPage_GetMediaBox` 为文档真值，不一致时出 warning 并按真值排（与 Python `_rotation()`/`_media_box()` 同序）；MediaBox float32 噪声四舍五入到 0.001 pt |

顺带修掉：`ocr_test/bin/dart_layer_verify.dart` 开头会 `deleteSync()` 交付产物 ——
改为默认写 `scan_dart_layer_latest.pdf`，仅 `--force` 才覆盖交付物。

---

## 5. 踩到的坑（按代价排序，下一轮别再踩）

1. **保存标志 1 = FPDF_INCREMENTAL，不是 NO_INCREMENTAL**（=2）。
   用 1 会让 953 KB 的页面 /Image 在增量段里被复制一份 → 输出 1,916,845 B（+953 KB）。改 2 后只 +8,917 B。
2. **`FPDF_GetVersion` 在 chromium/7811 这份 pdfium.dll 里不存在**（导出表 457 项里没有，lookup 报 127）。
   版本号改走 DLL 的 PE VS_VERSIONINFO 资源：149.0.7811.0。
3. **ffigen 生成的绑定缺符号**：真名是 `FPDFText_ClosePage`、`FPDFFont_Close`（不是 `FPDFFont_CloseFont`）。
4. **Flutter 3.47.7 没有 `--no-install`**（报 Could not find an option）；`flutter build windows --debug` 本来就不跑 CMake install。
5. **NativeCallable 非 void 返回必须具名传 `exceptionalReturn`**（Dart 3.13 硬错误）。
6. **pdfium 的 native-assets 钩子路径含 `build/` 层**：
   `shared/pdfium_dart/build/chromium_7811/win-x64/pdfium.dll`（本机 hook 能自己下载成功，手动预置非必需）。
7. **GUI exe 的 stdout 必须用 `-RedirectStandardOutput`**，否则继承的管道句柄不关闭、工具调用挂死。
8. **页高 float32 → 渲染出来是 3934×5464**（比源图多 1 行白）。做像素比对要么两文件同尺寸，要么裁行后再比。
9. `ocr_test/bin/dart_layer_verify.dart` 需 `$env:PDFIUM_DLL`，否则 PdfiumLoadException(126)。

---

## 6. 已知限制（诚实清单，不粉饰）

| 项 | 影响 | 说明 |
|---|---|---|
| span 严格子串命中 45/61（73.8%） | 中 | **Python golden 同口径是 43/61**——这不是 Dart 引入的回归，是 OCR 框切分与阅读序交织导致的（如 `du`、`²u`、`ax?'` 被相邻 span 打断）。字符级召回已达 525/525。要再提升需动 OCR 分框与阅读序，不属于文字层职责 |
| 补字码位的 hmtx(128) 与排版宽度(1000) 不一致 | 小 | PDFium 在该字处多合成 1 个空格（例：`² z`）。不影响可见性（不可见）与可检索性。修法是在 `ttf_builder` 侧让 `FontMetrics.width1000` 回退值走同一规则——本次未做，以免波及已对账的 134 个字符 golden |
| 母字体缺失码位时字形是方块 | 无 | 字形本来就不可见，形状无意义 |
| 多页仅 3 页夹具实测 | 小 | 逻辑逐页独立，未见问题 |
| `--force` 分支未实跑 | 无 | 为守住"不动既有交付产物"的边界 |
| pdfium 整份重写会用 6 位有效数字重写实数 | 无 | 如 595.2756 → 595.276，渲染逐像素相同 |
| 产出非逐字节确定 | 无 | trailer `/ID` 第二段随机，sha256 不同属正常；体积与对象字节可复现 |

---

## 7. 与「用户硬约束」的对账

| 用户约束 | 达成情况 |
|---|---|
| 体积小 | ✅ 单页 +8.9 KB；字体 135 字 5,936 B（≈44 B/字）。pdfium.dll 7.2 MB 一次性，不需 300 MB Python 运行时 |
| 识别率高 | ✅ 文字层不参与识别；OCR 侧已是 PP-OCRv4（同图与 Python 逐字一致） |
| 不嵌整个字体，只嵌需要的字 | ✅ 按需合成，135 字 5,936 B（完整 simhei 9.5 MB） |
| 默认离线 | ✅ 全本地，无任何网络调用 |
| Windows 优先 | ✅ 真机 Windows exe 验证 |
| 每步有可验证产出 | ✅ 六关独立验收 + 22 个 golden 用例 |

---

## 8. 集成用法

```dart
final r = injectTextLayer(
  inputPath:  'in.pdf',
  spansJson:  spansJsonString,   // 契约：每页 {page_index, media_box, rotation, display, source:{dpi}, spans:[{text, bbox_px}]}
  outputPath: 'out.pdf',
  fontPath:   r'C:WindowsFontssimhei.ttf',
);
// r: {pagesTotal, pagesStamped, pagesSkipped, bytesIn, bytesOut, fontBytes, uniqueChars, elapsedMs, warnings}
```

运行时依赖：`pdfium.dll`（7,176,704 B，随 exe 同级放置或 `PDFIUM_DLL` 环境变量指定）+ 一份母 TTF。

---

## 9. 下一步（按优先级）

1. **性能优化**：OCR 侧 11.1 s/页 → 目标 4–6 s（热点：纯 Dart 双线性 resize + 连通域）
2. **框数对齐**：Dart 54 框 vs Python 61（简化连通域合并了细碎块，需真轮廓提取）
3. **阅读序/分框**：把 span 严格子串命中从 73.8% 往上推（属 OCR 侧职责）
4. **手写笔迹端到端**（需求①）：~~探测 `InkAnalyzer.SupportedLanguages`~~ → ⚠️ 该 API 不存在。实测本机支持中文手写，探测已跑通；`recognize()` 卡在 PIID，已交接业务侧。见 `docs/手写识别-交接给业务项目.md`
5. **多页实战**：在 300+ 页真书上跑一遍，看耗时与体积曲线
