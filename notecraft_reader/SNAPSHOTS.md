# 快照记录（notecraft_reader 工作副本）

> 目的：给阅读器加「译文视图」时，不动原库 `H:\DSH workspace\notecraft-reader`；
> 本目录是从原库复制出来的独立工作副本，自己管 git，每个里程碑打一条快照。

## 快照表

| # | 提交 | 内容 | 源状态 |
|---|---|---|---|
| S0 | `ae3f757` | 原样导入 notecraft-reader 工作副本（不含 .git/build/.dart_tool/测试日志 1.4GB/打包日志） | 源 `aa5bb445` + 源工作区未提交改动 |
| S0.1 | `b89d03a` | 新增本文件 SNAPSHOTS.md | — |
| S1 | `158e7b2` | **译文视图模块 v1（原生 PDF）**：`app/lib/translate_view/translated_view_page.dart`（新模块）+ 顶栏「译文视图」按钮（仅 PDF，`hybrid_main.dart` 仅 3 处接线：import / 按钮 / `_openTranslatedView`）+ pubspec 加 `flutter_ocr` path 依赖 + `windows/CMakeLists.txt` 的 DirectML onnxruntime 设置 + widget 测例 + L89 台账 | 验证：`analyze lib/translate_view lib/hybrid_main.dart` 0 error；`test/translate_view_page_test.dart` 1 过；`flutter build windows --release -t lib/hybrid_main.dart` → Built `notecraft.exe`（`data/app.so` 14,877,656 B） |
| S1.1 | `8f56596` | 本快照表更新（S1 记录） | — |
| S2 | `226ef9e` | **修「exe 打不开」**：`windows/CMakeLists.txt` 加 install 规则，把 `onnxruntime.dll` + `DirectML.dll`（`../../../third_party/onnxruntime_dml/lib`）装到 exe 旁（USE_SYSTEM_ONNXRUNTIME 时插件不 bundle 它们）→ 启动时插件加载失败的原因消除；台账 L90 | 重新 build 成功（14.6s）；Start-Process 启动后 6 秒进程仍在运行 |
| S3 | `748542a` | **修「点开始翻译没反应」**：不用 systemTemp（本机 Temp 被拒 errno 5），工作目录改 exe 同级 `transview/<毫秒时间戳>/`；`_run` 全函数 try/catch 兜底；加 transview 探针日志（OPEN/RUN/CLOSED/OPEN-FAIL）；台账 L91 | analyze 0 error；widget 测试过；release 构建成功（app.so 13:08） |
| S4 | `ba05ef8` | **改用阅读器翻译基座** + 补回右侧 AssistantPanel：TranslatedViewPage 删自建 接口/Key/模型 表单与自建 HttpClient → 走 `settingsOf()`（TranslateSettings→toAiConfig()）+ 宿主 `postJson`（_httpPostJson 带代理/超时）+「翻译设置…」按钮（_openTranslateSettings）；flutter_ocr OpenAiCompatProvider 加 `chatOverride` 通道（e08319b）；hybrid_main `_readerBody` 补 `if (_assistantOpen) AssistantPanel(...)`（原库同款修复，来源 session-0502c08a）；台账 L92 | analyze 0 error；widget 测试过（显示 引擎:ai·模型 m1；未填 Key 提示 API Key）；release 构建成功（79.7s，app.so 14,894,040 B @13:18） |
| S5 | `ab77736` | **译文视图页改用阅读器设计语言**：TranslatedViewPage 加 `palette`（宿主 `_palette`=ReaderPalette），自绘 42 高顶栏、panel 卡片、panel2 输入框+line 边+accent 聚焦、accent 主按钮、NFonts.ui 字体（控件字 12.5 / 提示 11），预览套 accent 主题；服务区改「服务：AI 翻译 / 模型 / 端点」，providerId≠ai 时红字提示；Host 传 palette；台账 L93 | analyze 0 error；widget 测试过；关掉占用 Release 的副本 exe（锁 WebView2Loader.dll）后 rebuild 成功（12.6s，app.so 14,844,888 B @13:31） |
| S6 | `569d3eb` | **修「测试连通」两处实锤**（用户日志）：①密钥带 `\r\r` → Authorization 头非法（`toAiConfig()` 去所有空白）；②模型没填 → 403 免费 key 只许 `gpt-6.2-sol`（新增「自定义（OpenAI 兼容）」预设，空默认自己填）；测试连通失败显示 `r.error` 原文；密钥区加填法提示；台账 L94 | `transview_presets_test` 3 过 + ai_presets/lookup_providers/translate_cache/translate_view_page = 29 过；analyze 0 error；rebuild 成功（74.6s，app.so 14,844,888 B @13:51） |
| S7 | 依赖更新（OCRPDF `e60e95a`） | **原生 PDF 版面分组/阅读顺序修复**（flutter_ocr path 依赖，reader 无需改代码）：text_spans 行聚类改竖直重叠 + 行内切段用本行字高；reading_order XY-Cut 加参差护栏/侧栏竖列与侵入判定/_byRow 按行聚类；blocksFromSpans._continues 只接「本组最后一行」（双栏页不再并成一块）；台账 L95 | flutter_ocr test/ocr+pdf+toc 612 过 / 24 跳过；toc_app 9 过；reader 副本 rebuild 成功（90.9s，app.so 14,844,888 B @13:27） |
| S8 | e068b40 | **修「翻译没成功」根因**: _httpPostJson/_httpPostForm 用 dart:io req.write(String)，Content-Type 无 charset → latin1 → 中文 JSON 抛 Invalid argument (string)（日志 14:11 连续 POST 失败）。改 charset=utf-8 + req.add(utf8.encode(...))。**译文视图改双书**: TranslatedViewPage 变翻译执行页（成功 pop(outPath)）；_openTranslatedView → _openTranslatedBook 进双书 + pane1 装译文 PDF（左原文/右译文）；translated==0 显示第一处错误不再当成功；_loadBookIntoPane 补 localPath。台账 L96 | 复现脚本（write 抛错 / utf8 200）；analyze 0 error；translate_view_page_test + transview_presets_test 过；rebuild 55.6s 成功（app.so 14,762,968 B @14:32） |
| S9 | d3f1d93 | pdfium 并发门：main() 最前面设 Pdfrx.useProcessWidePdfiumGate=true（配 OCRPDF 5e55bff flutter_ocr withPdfiumGate：render/text_spans/exportTranslatedPdf） | flutter gate_test + test/pdf 过（disk_space 计时偶发 59ms>50ms，单跑 16ms）；reader analyze 0 error |
| S10 | 3888c62 | **译文画布层（不写 PDF）**：TranslationStore（书×语言 JSON → exe/translations）；TranslatedViewPage writePdf:false → save → pop('saved')；hybrid_main _reloadTransStore/_transPlanFor/_transLayerFor + pageOverlaysBuilder 末层 TranslatedPagePainter（透明背景、_readingFont）+ 顶栏 看译文/看原文 | analyze 0 error；translate_view_page_test+transview_presets_test 4 pass；rebuild 60.9s 成功（app.so 14,664,664 B @20:06）；真机点击未验 |
| S11 | 84d2958 | **双栏对照**（左原文 / 右译文页）：新 TranslatedDocColumn（pdfrx 底图 LRU + buildRenderPlan(colors, measureWidth) + 未译块灰占位 + 页同步）；hybrid_main `_transMode` 0原文/1对照/2只看译文 + `_transWrapped(stage)`；删 S10 单页 overlay | analyze 0 error；测试 4 pass；rebuild 82.1s 成功（app.so 14,730,200 B @23:11）；真机对照/同步滚动/流式重载/提速 未验未做 |
| S12 | c94215d | 修 store 整份覆盖（改按页合并；36→7 事故）+ 单页翻译 orchestrate:false（跳全套编排，7 块 3m53s）+ 成功 pop(saved:first) 宿主跳结果页 + NC_SCRIPT trans/gopage 自测钩子 | analyze 0 error；重建 63.2s；自测脚本 trans:1;gopage:4 日志 VIEWER page=4、STORE blocks=7；截屏 .tmp/shot_selftest1.png |

## 规矩

- 新功能一律加在独立模块目录（`app/lib/translate_view/`），对既有 reader 代码只做最小接线改动（带 `// TRANSVIEW:` 注释）。
- 每完成一步：`git commit` + 在本表追加一行（改了什么、怎么验的）。
- 构建/验证统一用 `H:/dev/flutter350/bin/flutter`（3.50.2）；入口 `lib/hybrid_main.dart`，不用 `flutter run`、不 `flutter clean`。
