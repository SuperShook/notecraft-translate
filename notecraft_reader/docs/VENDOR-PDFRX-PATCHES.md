# vendor/pdfrx 补丁索引（**唯一权威清单**）

> 位置：`app/vendor/pdfrx`（pdfrx **3.7.0**）、`app/vendor/pdfrx_engine`（pdfrx_engine **0.10.7**，**无补丁**）。
> 规矩：**任何一处改动被确认正常后，必须当天补进本索引**（编号 + 文件 + 函数 + 为什么 + 怎么验）。
> 索引缺项 = 下次升级 pdfrx 时必然丢失。改补丁不改本文件，视为未完成。
> 工具链：pdfrx 3.7.0 要求 Dart ^3.14 / Flutter >=3.50。本机用 `H:\dev\flutter350\bin\flutter`（3.50.2 / Dart 3.14.2）。
> 升级记录：2.9.0 fork → 3.7.0，2026-12-15，见 `docs/READER-BUG-LEDGER.md` 的 **R76**。

## 为什么要有这份索引

pdfrx 是上游包，我们的修补活在 vendor 目录里。`flutter pub upgrade`、重新 `pub get`、
或换机器重建，都可能把 vendor 覆盖回上游版本 —— 表现是「桌面突然不能选字」「光标形状怪」
这类功能**悄悄消失**，而且没有任何编译错误。

所以：① 改动必须记档；② 升级 pdfrx 后按本表逐条核对。

## 当前清单（pdfrx 3.7.0，共 15 条）

| # | 文件 | 位置（3.7.0 行号） | 做了什么 | 为什么需要 |
|---|---|---|---|---|
| ① | `src/widgets/pdf_viewer.dart` | `:1047-1049`、`:1054` | `onPanStart/Update/End` **恒接**（上游是 `enableSelectionHandles ? null : …`）；`supportedDevices` 恒含 touch | 上游开了手柄就把 pan 全置 null ⟹ 桌面鼠标拖选彻底失效（AGENTS.md §5 第 1 条） |
| ② | 同文件 | `:3190` `_hitTestForTextSelection` | 手柄模式下只在**触摸设备**返回 false | 与 ① 配套；桌面（鼠标）必须能拖选 |
| ④ | 同文件 | `:3212-3219` | 命中门从段落 `fragments` 包络改成**逐字符 `text.charRects.inflate(1.0)`** | 段落包络把行间空白也算成文字 ⟹ 空白处能选字、行首行尾选不准 |
| ③⑤ | 同文件 + `pdf_viewer_params.dart` | `:1020-1036`；params `:608` | 新增 `cursorOverrideAt`：留痕矩形上箭头；`MouseRegion` 三态 | 截图留痕框是可拖动对象，指针形状要告诉用户「这里能抓」 |
| ⑧ | 同文件 + params | `:1020`；params `:614` | 新增 `grabCursorAt`：蓝框角点/边框 → `SystemMouseCursors.move` | Windows 没有 grab 映射（`grab` 退化成箭头），显式给 move |
| ⑦ | 同文件 + params | `:976-978`、`:382`、`:4279`；params `:617` | 新增 `panAllowedAt(global, kind)`：纸内鼠标/笔不平移、纸外可、手指全放行；`_pointerGlobal` 由 `_handlePointerEvent` 记 `event.position` | 桌面纸内左键要留给选字/画框，否则一拖整页跑 |
| ⑨ | `src/widgets/pdf_viewer.dart` + params | `:2475`（scale 计算）；params `:611` | 新增 `renderScaleCap`：`scale = zoom × min(dpr, cap)`（只钳 dpr、不钳 zoom） | 低清渲染开关：100% 时省内存，放大随 zoom 升清 |
| ⑩ | `src/widgets/pdf_viewer.dart` `PdfViewerController` | `:7065-7085` 附近 | 新增 `beginFreeTextSelection / updateFreeTextSelection / endFreeTextSelection(global)`：把指针喂给 pdfrx 自己的 `_onTextPanStart/Update/End` | 宿主自绘层命中后 pdfrx 页层 pan 进不了手势竞技场；「没上膛时拖拽要能选字」只能由宿主把指针转交 |
| ⑪ | `src/widgets/pdf_viewer.dart` | `:2465` | 选区回调防抖 300ms → **60ms** | EPUB 那条没有防抖，同一动作 PDF 凭空慢 0.3 秒 |
| ⑫ | `src/pdfrx_flutter.dart` + `pdf_viewer.dart` | flutter `:62-66`、`:69`、`:125`、`:162`、`:186`、`:210`；viewer `:4264`、`:4491` 等 | 像素后处理钩子 `pdfImagePixelFilter(bgra,w,h,protect)` + 代次 `pdfImagePixelEpoch` + `pdfImageObjectRects()` + `createImage(protectRects:)` + `renderForDisplay(protectRects:)`；`_syncPixelEpoch()` 在 `didUpdateWidget` 把两套缓存**标脏**（不 dispose） | 深色主题「只反中性色 / 图片保持原色」的唯一关口；换主题不能重建 PdfViewer（会丢倍率与当前页），也不能 dispose 位图（会闪白） |
| ⑬ | `src/widgets/pdf_viewer.dart` + params | params `:620`、`:819`、`:895`；viewer `:2769`（GPU 路保护区重画）、partial/full `protect` 计算 | `pageImageProtectRects`：GPU `ColorFilter` 路拿同一张位图不带 filter 按保护矩形重画 | `ColorFilter` 是整层变换没有「按矩形排除」；默认路是 CPU（钩子 ⑫），此条只服务 `NC_PDF_GPU_THEME=1` |
| ⑭ | `src/widgets/pdf_viewer.dart` | `:4955`、`:4985`（两个手柄）、`:5331-5405` | 手柄 `GestureDetector` → **`Listener`**（`onPointerDown/Move/Up/Cancel`），拆出 `_startSelectionHandleDrag` 共用 | `GestureDetector` 要和 `InteractiveViewer` 抢手势竞技场，必输；`Listener` 不进竞技场 |
| ⑮ | 同文件 | `:4491` `_scheduleHandleRetry`、`:4578-4580` | 退化帧守卫 `_sane(rect)`：坐标超视口 8 倍视为这一帧不可用，不画、下一帧重试 | 页切换动画里矩阵未稳，`_documentToRenderBox` 会算出天文数字，手柄画到屏外且卡住 |
| ㉑ | `lib/pdfrx.dart` | `:21` | 新增一行 `export 'src/widgets/interactive_viewer.dart';` | EPUB 要「手感看齐 PDF」：两边原本不是同一份 InteractiveViewer（fork 1833 行 vs SDK 1318 行） |

**没搬的（3.7.0 没有了/宿主不引用）：**
- 探针出口 `pdfViewerDebugLog` / `pdfViewerHandlesState`（纯诊断，宿主不引用）。
- `textSelectionAllowedAt` 参数（宿主从未传）。

**被上游取代、已删掉的补丁：**
- 引擎 `withPageHandle` / `pdfPageImageObjects` / `pdf_page_handle*.dart` / `pdf_page_image_object*.dart`：
  上游 3.2 起自带 `PdfPage.loadImages()` + `PdfPageImageObject(bounds, width, height, loadImage())`。
  宿主 `reader/pdf_image_probe.dart` 改用 `loadImages()`；`sourceBytes` 用 `loadImage()` 解出的位图转 PNG 补回（整张图作 `protectRects`，不走反色）。
- 引擎选字越界防护 / `getRangeFromAB` 夹取（2.6.x 时代的两个补丁）：上游已修。

## 每条验收方法（升级 pdfrx 后逐条跑）

```
① ②  桌面鼠标在正文上拖 → 出现蓝色选区
③     鼠标移到截图留痕框上 → 指针变箭头（不是工形）
④     鼠标停在行间空白 → 不能起选区；停在字符上 → 能选
⑤     文字与空白之间移动 → 工形/箭头随字符切换，不滞留
⑦     纸内左键拖 = 不整页平移；纸外拖 = 平移；触屏拖 = 平移
⑧     蓝框角点/边框上 → 指针变 move
⑨     设置开「低清渲染」→ 100% 内存降；放大后字变清；关 → 与旧版一致
⑩     PDF 空白处按下后直接拖 → 出现蓝色选区（不是蓝框）
⑪     选中松手到浮窗出现：与 EPUB 同速（不明显迟）
⑫     深色主题：字/纸变暗、图片保持原色或变暗（按开关）；换主题不闪白
⑬     仅 NC_PDF_GPU_THEME=1：同上
⑭     拖选区两端手柄 → 端点跟手；拖手柄时页面不跟着平移
⑮     翻页动画瞬间：手柄不会跑到屏幕外卡住
㉑    EPUB 能滚、能选
```

## 变更记录

```
2026-11-04  建档：①~⑤、⑦、⑧ 七条；⑥ 记为已撤销
2026-11-04  ⑨ renderScaleCap 落地
2026-11-05  ⑩ begin/update/endFreeTextSelection 落地
2026-12-14  ㉑ 公开 fork 的 InteractiveViewer；缺项声明（索引只列 9 条、实测 21 类）
2026-12-15  **升级 pdfrx 2.9.0 → 3.7.0**：本文件按 3.7.0 重写；15 条全部重新落位；
            ㉑ 保留；引擎补丁全部删除（上游 loadImages 取代）；
            23 条编译错误 → 0；全量测试 +2312 −7（7 条为升级前老失败）；
            check-css 18/18；check-layout 27 页 0 差异；Release app.so 13,976,536。
```

> 以后每次新增/撤销，都在上面这个块里加一行：日期 + 编号 + 一句话。
