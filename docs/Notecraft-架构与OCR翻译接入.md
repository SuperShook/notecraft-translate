# Notecraft 阅读器：我看到的架构，以及 OCR/翻译怎么作为子功能进来

日期 2026-12-11。目标：H:\DSH workspace\notecraft-reader（快捷方式指向 app\build\windows\x64\runner\Release\notecraft.exe）。

## 1 它是什么（实测）

| 项 | 值 |
|---|---|
| 名称 | notecraft 0.4.0，描述「对标 BookxNote Pro / MarginNote 的本地优先笔记软件」|
| 框架 | Flutter / Dart SDK ^3.13.5 |
| Dart 总量 | 519,975 行（排除 build 与 .dart_tool）|
| app/lib/reader | 47,534 行 |
| 顶层模块 | app（外壳）、data、engines、reader、legacy、proto、platform、win |

## 2 两条阅读引擎，一条原生一条 Web

### PDF：全原生

- 引擎 pdfrx ^2.9.0（vendor 了 pdfrx 与 pdfrx_engine，只为加 withPageHandle 与 pdfPageImageObjects 两个口子）。
- 只用了它的文档层（PdfDocument / PdfPage / render），不用 PdfViewer 控件 —— 注释原话是「当前阅读器自己排版、自己画」。
- 底层仍是 pdfium（pdfrx_engine 绑定的）。

### EPUB：两代

- legacy/epub_engine（原生）：epub_parser / epub_css / epub_layout / epub_table / svg_raster。
  这是一套 Dart 写的 HTML+CSS 排版引擎：TextItem 持有 List of TextRun、availW、lineIndent、align、字体族，用 Flutter 的 Paragraph 排版，带 LRU 池（786 页的书不会每页常驻字形缓冲）。
- reader/hybrid（Web）：webview_flutter_windows 加 WebView2，CompositionController 离屏渲染合成成 Flutter Texture，跑 reader.html（foliate-js）。代码注释称这是「整个架构的支点」——因为它不是原生子窗口，Flutter 才能画在它上面。

所以：PDF 走原生，EPUB 新引擎走 WebView2。你不想加 webview 的诉求，PDF 侧本来就是原生；EPUB 侧已经在用它。

## 3 已有的、我们直接能复用的三块

| 模块 | 干什么 | 对我们的价值 |
|---|---|---|
| engines/page_highlights.dart | 把一段文字映射成页内坐标矩形（原点页面左上，与绘制一致，需补 contentOrigin）| 翻译块的命中/高亮/选词，天然同一个坐标系 |
| legacy/epub_engine/epub_layout.dart | TextItem：按宽度折行、对齐、字族、行缩进、背景色，Paragraph LRU 池 | 「HTML 重绘」的原生实现已经有了，翻译文字可以直接用它排 |
| reader/hybrid/web_surface.dart | WebView2 与 iframe 双实现，同一协议 | 若翻译视图要走 HTML，直接复用这块表面 |

## 4 翻译视图该怎么接（我的建议）

### 4.1 关键判断：输出「格式中立的块模型」，不是 PDF span

你说后面还有 EPUB 和别的文档进来。所以翻译器不能只吃 PDF 的 span，要吃一份统一模型：

    PageBlocks {
      page: int
      size: [w, h]                 页内坐标
      covers: [Rect]               要盖掉的原文字区域
      blocks: [{ rect, text, font, fontSize, leading, align, color }]
    }

- PDF 来源：我们的 OCR span 或文字层 span，合并成块（已有 translate_block.dart 的 BlockKind）。
- EPUB 来源：它的 LaidOutPage 里 TextItem 本身就是块，直接转。
- 视图只认这份模型，不关心来源。

这也是 retain-pdf 的做法（它的 reader-layout 就是 covers 加 blocks 的 JSON），能直接互参。

### 4.2 视图两条实现，成本差很多

| | 原生（复用 TextItem） | WebView2（复用 web_surface） |
|---|---|---|
| 折行与对齐 | 已有 TextItem，给 availW 与 align 即可 | 写 HTML 与 CSS，浏览器排版 |
| 与 PDF 叠加 | 原生绘制，和现有高亮、笔迹同层 | 靠 WebView2 合成层，位置要对齐页坐标 |
| 中文排版 | 需要确认 TextItem 的中英混排质量 | CSS 天然更好 |
| 代价 | 中（要接进页面绘制管线） | 小（但等于给 PDF 视图也引入 webview）|
| 风险 | 折行结果可能与 PDF 原位对不齐 | 叠加坐标、缩放、翻页同步都要调 |

我倾向原生：PDF 侧已经是原生，你也在避免 webview；而 TextItem 证明原生排版这条路他们已经走通过。

### 4.3 需要统一的重复件

1. pdfium 绑定有两套：我们 flutter_ocr/lib/pdf/* 用 pdfium_dart，它用 pdfrx_engine。同一个 DLL，两套 FFI。合并方向：把文字层写入搬到 withPageHandle 的句柄上，去掉 pdfium_dart 依赖。
2. 文字排版有两套：我们的 layout.dart（一行一对象、按 k 拉伸，为写 PDF 而生）与它的 TextItem（折行、对齐，为屏幕而生）。翻译视图用后者，写 PDF 用前者，不要合并 —— 职责不同，但翻译块模型要能同时喂两边。

## 5 最终形态

    OCR/翻译 = 一个视图，与 PDF 视图、EPUB 视图并列
      - 扫描件：GPU OCR -> 隐形文字层（写回 PDF，已完成验收）
      - 翻译：块模型（可导出 Markdown 或双语对照）
      - 阅读器翻译视图：covers 加 blocks -> 原生绘制（或 HTML）

## 6 我还不确定的

1. reader/hybrid/reader_view.dart 里 PDF 页与叠加层的确切分层方式（约半小时可查完）。
2. TextItem 是否支持「绝对定位、定宽折行」的单块排版（EPUB 是流式，翻译是定框）；它接受 x、y、availW，看起来支持，但我没验证。
3. 翻译视图的翻页与缩放，和 PDF 页渲染的同步点在哪。
