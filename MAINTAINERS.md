# MAINTAINERS · OCR / 翻译模块（G:/OCRPDF）

> 只写 OCR/翻译这一块。公共规则见 `H:/DSH workspace/notecraft/MAINTAINERS.md`，共享包见 `H:/DSH workspace/notecraft/packages/README.md`。本文件是模块维护卡；聊天记录不算，代码/测试/台账才是真相。

## 1. 工作区定位（隔离开发）

- **只模块化做翻译**：原生 PDF 文字层 → 块翻译 → 右栏译文画布（`对照`）。EPUB 暂不做；扫描页 OCR 走 `flutter_ocr`（本轮不碰）。
- **不与上游双树同步**：`G:/OCRPDF/notecraft_reader` 是从 notecraft-reader robocopy 出来的私有副本（整树复制、未收口），只在这里改；原库 `H:/DSH workspace/notecraft-reader` 只读。最终只把**翻译模块**（`translate_view/`、`flutter_ocr` 翻译子目录、hybrid_main 的 TRANSVIEW 接线）提回上游，不做长期双份合并。
- 交付纪律：先自动化（脚本启动 + 截屏 + 结构化断言），再把截图交给能读图的独立审查；**构建成功 / 日志能跑 ≠ 画面通过**。别让用户反复手点。

## 2. 主入口 / 关键文件 / 原生依赖

| 位置 | 作用 |
|---|---|
| `G:/OCRPDF/notecraft_reader/app/lib/hybrid_main.dart` | 阅读器主入口。TRANSVIEW 接线：顶栏 原文→对照→只看译文（`_transMode` 0/1/2）、`_transWrapped(stage)`、`_reloadTransStore()`、`_openTranslatedView(initialPages:)`、`NC_SCRIPT` 动作 `trans/gopage/translate`；`main()` 里 `Pdfrx.useProcessWidePdfiumGate = true` |
| `app/lib/translate_view/translated_doc_column.dart` | 右栏译文页：pdfrx 底图(LRU) → 采样色 → `buildRenderPlan(measureWidth: textPainterMeasurer(_readingFont…))` → `TranslatedPagePainter`；未译/失败块保留原文（不涂白不占位） |
| `app/lib/translate_view/translated_view_page.dart` | 翻译执行页（`writePdf:false, orchestrate:false`）；`initialPages` 非空自动开跑（自动验收用） |
| `app/lib/translate_view/translation_store.dart` | `TranslationStore`（`translate.store.v2`，exe 同级 `translations/<safeBookKey>.<lang>.json`，存本页全部块含未译源块；`mergePageScope` 按页替换且保留旧译文） |
| `G:/OCRPDF/flutter_ocr/lib/ocr/translate/` | 翻译引擎：`translate_pipeline.dart`、`translate_runner`/编排、`page_render_plan.dart`、`translated_layout.dart`、`translated_page_view.dart`、`visual_profile.dart`、`pdf_export.dart` |
| `G:/OCRPDF/flutter_ocr/lib/pdf/` | `text_spans.dart`（`_pageVisibleBounds` CropBox 口径）、`native_font_size.dart`（反解补 crop 偏移）、`render.dart`、`pdfium_gate.dart`（`withPdfiumGate`） |
| `G:/OCRPDF/flutter_ocr/lib/ocr/translate_block.dart` | spans→块：`maxGap=1.2×medH`、`addingWouldMaskNextColumn`（并集框会盖邻列就拒绝合并） |
| `G:/OCRPDF/toc_app/` | 桌面工具壳（TOC/批量/翻译预览；`translate_ui/translate_preview.dart`） |
| `app/lib/reader/lookup/{ai_presets.dart,translate_settings_panel.dart}` | 翻译设置与预设（`custom` OpenAI 兼容预设） |

原生依赖：
- **PDFium**：`G:/OCRPDF/notecraft_reader/app/build/windows/x64/runner/Release/pdfium.dll`（与 toc_app Release 的同一份 7,586,816 B，PDFium 149.0.7811.0）；`flutter_ocr` 用 `pdfium_dart` 绑定，`pdfrx` 用 vendored `app/vendor/pdfrx{,_engine}` + worker isolate。两者靠 `PdfiumProcessGate`（`pdfrx_pdfium_gate.dll`）跨 isolate 互斥。
- **ONNX**：`flutter_onnxruntime`（`pubspec` overrides → `G:/OCRPDF/third_party/flutter_onnxruntime`）+ `onnxruntime.dll`/`DirectML.dll`（reader `windows/CMakeLists.txt` 安装）；OCR 模型可选（翻译文字层不依赖）。
- 字体：译文 painter/measurer 用阅读器正文字体 `_readingFont` + `NFonts.readingFallback`；**不要写死 NotoSansSC**。

## 3. 构建 / 测试 / 验证命令

工具：`H:/dev/flutter350/bin/flutter`（3.50.2）。禁止 `flutter clean`、`flutter run`；改 lib 后先 touch mtime；release 构建后台跑并轮询日志。窗口探针脚本在 `.tmp/`（不是产品代码）：`kill_copy_reader.ps1`、`launch_reader_autotest.ps1`、`screencap.ps1`。

```powershell
# flutter_ocr 回归（PDFium 用阅读器 Release 那份）
cd G:/OCRPDF/flutter_ocr
$env:PDFIUM_DLL='G:/OCRPDF/notecraft_reader/app/build/windows/x64/runner/Release/pdfium.dll'
flutter test test/ocr test/pdf test/toc
flutter test test/ocr/translate_block_test.dart test/pdf/native_font_size_test.dart test/pdf/text_spans_stream_test.dart

# toc_app
cd G:/OCRPDF/toc_app; flutter test

# 阅读器副本：测试 → 分析 → 构建
cd G:/OCRPDF/notecraft_reader/app
flutter test test/translation_store_test.dart test/translate_view_page_test.dart test/transview_presets_test.dart
flutter analyze lib/translate_view lib/hybrid_main.dart   # 只看 error；历史 warning 一堆
flutter build windows --release -t lib/hybrid_main.dart   # 输出到 build/.../Release/；app.so 约 14.6MB

# 无人值守真实流程（需本机已存 API 设置；NC_BOOK=countries，translate:5 = 1 基第 5 页）
powershell -File G:/OCRPDF/.tmp/launch_reader_autotest.ps1
# 读日志：Release/logs/notecraft.log → 找 [transview] STEP/RUN/DONE/CLOSED out=saved:4、STORE load blocks=N
powershell -File G:/OCRPDF/.tmp/screencap.ps1   # → .tmp/shot_selftest1.png；交给有视觉的审查读图
```

- 译文记录：`<exe>/translations/countries_92e99ecd.zh.json`（v2）。临时夹具/探针在 `G:/OCRPDF/.tmp/zxwork/`（`probe_page_blocks.dart`、`probe_crop_coords.dart`、`crop-origin-repro.pdf`）。
- 日志关键串：`[transview] OPEN / RUN / DONE translated= failed= store= / CLOSED out=saved:N / STORE load blocks=`、`[script] STEP`、`[pdf] VIEWER build … page=`。

## 4. 不可破坏的契约（踩了就是整页错/闪退）

1. **坐标系＝CropBox 可见页**（pt、左上原点、y 向下）。PDFium 字形框带 media 原点：`text_spans._spansOfPage` 用 `_pageVisibleBounds`（`FPDF_GetPageBoundingBox`）做 `ux-crop.left`、`crop.top-uy`；旋转页用 crop 宽高。反向：`pageUserSpaceRectOfDisplayBox(..., cropLeftPt, cropBottomPt)`、`attachNativeFontSizes(..., cropLeftPt, cropBottomPt)`、`pdf_export._displayBoxesInUserSpace` 三处必须同口径（实测 Countries p5 原偏移 49.98/25.50pt）。
2. **块框不许互相盖**：段间距 `maxGap=1.2×medH`；同行邻列 gap>0.75medH 且并入会让并集框压到同高邻列 span → `addingWouldMaskNextColumn` 拒绝。实页 5：45 spans→11 块两两不相交。
3. **未译/失败块保留原文**：不涂白、不盖灰（实心灰占位已删，S14 `4acd7b7`）。`translation_store` 必须保存本页**所有** source blocks（否则没 bbox 可判断）；`mergePageScope` 按页替换但保留旧译文（原文变才不沿用）。
4. **颜色独立于 UI 主题**：涂白 `fillRgb`/`4×4 gridRgb`、文字 `textRgb` 来自底图采样（`visual_profile.sampleBlockColors`）；OCR 框/置信度色固定语义；不得跟随换肤或 ReaderPalette。深色仅通过 painter `invert`/`ink` 单独处理。
5. **pdfium 版本与 gate**：必须用同一份 `pdfium.dll`；`flutter_ocr` 的 pdfium 入口包在 `withPdfiumGate`（`pdfium_gate.dart`，重入计数 + `PdfiumProcessGate`）里：`renderPdfPageToRgb`、`text_spans` 5 入口、`exportTranslatedPdf`；阅读器 `main()` 最前面 `Pdfrx.useProcessWidePdfiumGate = true`。绕过 gate 直调 FPDF = 2026-12-18 那类 0xC0000409 闪退。新增 pdfium 调用点必须同样包门。
6. **原书不改**：只读用户原件 / 资产；导出另写文件；`writePdf:false` 时不写 PDF。Store 属于「模块自有用户内容」，`pdfcache/`、`transcache`、`transview/<ts>/` 才是可删缓存。
7. **字体**：fit 测量与 painter 同一 `TextStyle`（`textPainterMeasurer(fontFamily:_readingFont, fontFamilyFallback: NFonts.readingFallback)`、`TextScaler.noScaling`、maxLines 1 不限宽）；fitter 默认 null 走静态表 = 导出/QA 旧行为，不动。

## 5. 与入口共享层的接法（先协议、后迁移；等双栏收尾再迁）

- **现状**：书身份还是 `book.key`（asset 名如 `countries` 或本地路径 hash）；落盘都在 exe 同级（`translations/`、`logs/`、`pdfcache/`、`transview/`）。私有副本整树复制未收口。
- **要迁的**：`TranslationStore` 的 key 换 `AssetRef`/`assetId` + 页/语言；读写走 foundation 的模块命名空间 + 原子写 + 文件选择/重定位；日志换 foundation 后端；UI 令牌/控件换 `notecraft_ui`（ReaderPalette/NFonts 归它）；剪贴板/拖放用 platform。缓存 key：`assetId + 页/范围 + 方法/模型/提示词版本`。
- **共享包先查再写**：`notecraft_foundation`（资产/原子写/路径/日志）、`notecraft_platform`（文件选择/剪贴板）、`notecraft_ui`（令牌/控件）。OCR/翻译管线、`TranslationStore` 格式、采样/覆盖颜色、渲染 painter 是**模块自有**，不进共享包。
- 不同字体/平台不共享 plan 缓存（fit 现算）；缓存失效只重建缓存不删资产。

## 6. 修 bug 先看哪里

- 台账：`G:/OCRPDF/notecraft_reader/ai/LEDGER.md` 末尾（L96–L101 + S8–S14 快照；SNAPSHOTS.md）、`docs/READER-BUG-LEDGER.md`（R100）、`ai/TASKS.md`。
- 坐标错位 → `flutter_ocr/test/pdf/native_font_size_test.dart`（CropBox 回归）、`text_spans.dart`、`.tmp/zxwork/probe_crop_coords.dart`、`crop-origin-repro.pdf`。
- 块框重叠/跨栏 → `flutter_ocr/test/ocr/translate_block_test.dart`（跨栏长行/段间距/双栏用例）、`.tmp/zxwork/probe_page_blocks.dart`。
- 译文记录丢块/覆盖 → `notecraft_reader/app/test/translation_store_test.dart`。
- 渲染/折叠/溢出 → `flutter_ocr/lib/ocr/translate/{page_render_plan,translated_layout,translated_page_view}.dart` + `test/ocr/translated_*_test.dart`、`page_render_plan_fit_test.dart`。
- 闪退（pdfium 并发） → `flutter_ocr/lib/pdf/pdfium_gate.dart` + `test/pdf/pdfium_gate_test.dart`、reader `main()` 的 gate 标志。
- 慢 → `translate_pipeline.dart` 的 `orchestrate`（false=只跑 `TranslateRunner` 批量/校验；true=`translateDocument` 全套多轮编排）与 `batchSize`。
- 翻译设置 → `app/lib/reader/lookup/{ai_presets.dart,translate_settings_panel.dart,translate_cache.dart}`、`test/transview_presets_test.dart`、`test/translate_view_page_test.dart`。
