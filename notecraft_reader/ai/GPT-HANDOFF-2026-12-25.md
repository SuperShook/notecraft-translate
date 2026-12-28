# Notecraft EPUB · 给 GPT 指导者的交接（2026-12-25 深夜）

> 用途：另一位 GPT 接手做技术指导，当前执行者（lead）继续在隔离仓动手。
> 先读本文件，再读仓库 `AGENTS.md`、`docs/prototypes/flutter-font-unload-runbook.md`、`ai/LEDGER.md` 末尾、`docs/READER-BUG-LEDGER.md` R198 以后。
> **本文件是状态快照，不是新需求来源；用户的新指令优先。不要只看总结就断言某项已经由用户目视验收。**

## 1. 当前坐标与交付状态

- 工作目录：`H:\DSH workspace\_iso-block-spacing-20261218`（隔离 checkout；不是 live 仓）。
- 分支/版本：`candidate/css-managed-v6`，HEAD `3b53a14 fix(epub): keep opening punctuation with first-letter raised initial`；工作树干净。
- **live 正式仓库/正式安装未改、未部署**。只重建了隔离仓 `app/build/windows/x64/runner/Release/`。
- 最近提交（新→旧）：
  - `3b53a14` first-letter前导标点/组合标记细化
  - `d197958` 作者`::first-letter`行内放大首字
  - `bda10d2` 设置「首行缩进」开关（默认开、持久化、重排）
  - `6b2e0ee` 太极默认路径动画 + 块级GIF按需播放
  - `0aeb39f` Flutter字体卸载补丁手册/持久化
  - `004b6d3` 最终字体卸载实现（按DWrite组窄淘汰Ganesh GPU TextStrike）
  - `6acc738` 早期较粗GPU TextStrike清理（已被004b6d3取代）
- 当前隔离 Release（2026-12-25 23:49）：
  - `flutter_windows.dll` SHA256 `96374262AA9DC3A043B9A57997467BD44F5C17472BBB08EA67277A738E460630`（自定义窄版引擎）
  - `data/app.so` SHA256 `B485CB0D2644DEFC516824C32B0B11038A6C038A8FA655CAE2D28A7880ED4193`（含到 R212 的 Dart）
  - `data/app.so` 约14.06MiB；入口是 `lib/hybrid_main.dart`，不是 `lib/main.dart`。

## 2. 用户目标与当前优先级

用户核心目标：做一个原生 Flutter/Dart EPUB 阅读器，尽量复现富 Readest/Web CSS 观感，不用 WebView；保住原文、UTF-16偏移、锚点/笔记、选区和分页/内存纪律。

近期明确方向（按用户原话归纳）：

1. **先做常规、稳的CSS/排版补齐，高难度后置。** 用户说：“你先按照常规的做，这种难度高的放到后面做。”
2. 日文竖排（`vertical-rl`）、阿拉伯文RTL（`direction:rtl`/bidi/page progression）**尚未做，明确后置**；Ruby注音也未做；真正多行首字下沉/float绕排也未做。
3. 设置里已有用户可选首行缩进开关；用户要自行控制。
4. 用户对 **Flutter 自定义引擎补丁仍不放心**，尤其担心升级、正确性、维护坑。希望GPT重点审这个补丁和后续路线。
5. 连续翻页卡顿/翻页交互已按用户“你别改翻页了…待会和真正阅读器窗口聊怎么修”冻结；本轮动画时钟虽在`paged_page_view.dart`里，但没改翻页输入/转场策略，后续勿越界。

## 3. 当前已完成/可验证事实

### 3.1 CSS/排版（最近四单）

**R209 太极 + GIF（`6b2e0ee`）**
- 太极不动的真因：动效只接在可选 managed 渲染路径，`managedBlockImages` 默认false；默认旧路径 `book.render→PagedVectorCache` 把完整太极录成静态Picture且无时钟。
- 修法：`EpubVectorPage`携带motions/gifOverlays；默认路径静态Picture跳过动画层，`_LegacyScenePage`用PagedPageView的`_sceneClockValue`（可见页40ms Timer + Stopwatch）只重画旋转几何/GIF overlay；不可见/换页/dispose停表。文字图片不每帧重录。
- GIF：仅默认路径块级`ImageItem`的`.gif`；实际渲染才解码；`EpubBookSource`缓存≤3个动画、每个≤40帧/3,000,000像素；满了后续保持静态首帧不驱逐在用帧；尊重既有`_gifAnim`开关（经`RenderRequest.animateGif`/PagedPageView）；关闭时零解码，tag带`|gif`区分缓存。源dispose释放帧。
- 测试：真实两帧GIF fixture `app/test/fixtures/animated_two_frame.gif`（红→蓝120ms/帧）；`epub_gif_animation_test.dart`验按需解码/0与125ms像素/关闭零解码/dispose；`epub_taiji_legacy_render_test.dart`验默认render返回motion、0/250ms overlay像素变化、静态底不含旋转层；60项定向回归一度通过，Release taiji/gif probes存活、5秒无新ERROR。
- **未覆盖/坑**：inline ImageSlot GIF、背景图GIF、实验`managedBlockImages`渲染器GIF未接入；真Release屏幕截屏在本环境得到相同桌面hash，**没有人工目视证明太极实际转动/动画速度**，只是代码+像素单测+Release启动无错。请用户/后续在有桌面的环境目视验收。

**R210 首行缩进设置开关（`bda10d2`）**
- `GlobalSettings.firstLineIndent`默认true，键`firstLineIndent`，旧档缺键回退true、坏值回退默认；设置页SwitchListTile「首行缩进」；`hybrid_main` `_withReaderLayout`统一映射`indentFirstLine`/`indentOverridesAuthorZero`，用于初始开书与`_relayoutEpubForFontSize`；切换保存并整本重排，保留锚点重定位/图片缩小/脚注缩小。
- 开启：所有语言（含英文）普通正文2em首行缩进，覆盖普通正文`text-indent:0`；居中/右对齐/表格/列表保持原例外。关闭：不注入默认，只保留作者非零缩进。
- 注意：默认true是**行为变化**（旧档也会默认开启自动缩进）；`EbookTypo.forLanguage('en')`原API行为未改，开关是在app层覆盖。设置UI只做了源码回归和构建，未人工视觉验收。字体/字号切换重排路径已接，其他未来新增排版构造路径必须走`_withReaderLayout`，这是高发漏接点。

**R211/R212 章首行内放大首字（`d197958`、`3b53a14`）**
- CSS现在只额外接受`::first-letter`/`:first-letter`（其他伪类/伪元素仍整条拒绝）；`CssSheet.firstLetterDeclFor`只合并首字规则，普通`declFor`过滤伪规则避免污染整段。
- `_applyFirstLetter`用于p/h1-h6/li：跳过前导空白/零宽锚点，把前导开引号/括号（含中英文弯/直角引号、括号）+首个基字形+后续组合附加符号/变体选择子（如e+U+0301）作为一个run，应用font-size/weight/color/bg/italic/underline/strike/text-shadow/family/letter-spacing；前缀与后缀原run保留，runs拼接逐码元等于原文，UTF-16偏移/锚点/选区不变。代理对按两码元处理。
- `TextRun.copyWith`新增bold/italic/underline/strike可选参数（原实现只能继承字段）。
- 测试：`epub_first_letter_test.dart`4项（只首字、类选择器、旧式冒号+中文、前导标点/组合标记）；最近24项 first_letter+first_line_indent+pagination_safety+anchor_chars通过；此前39项/42项定向通过。
- **边界**：只是行内放大首字（raised initial），首字仍参与首行会把首行撑高；**不是**多行drop cap；`float:left/right`、`initial-letter`、真正下沉绕排未实现；仅p/h1-h6/li普通块，不接div直接文本/表格内部等。CSS完整first-letter的“首字母+某些标点”仅启发式处理，不保证Unicode全分类。

### 3.2 Flutter嵌入字体卸载补丁（用户最不放心，需重点审）

**已做且实际验证到的事实（Windows x64 Release custom engine）**
- 基线 Flutter 3.50.2 stable / Dart3.14.2 / engine `243fd893673d44defeb76ee3f6d310a5f386b419` / Skia `0e5d8d1…`。
- 正式源补丁 `docs/prototypes/flutter-font-unload.patch`：24,223字节，16文件，SHA256 `58851F2A9558E6539E8967883AC1B950FE92A8E6486360F410AD9F27507438BC`。本次交接前重新核对：SHA一致，16个`diff --git`，对prototype monorepo根`git apply --check --reverse --whitespace=nowarn`返回0，不含`NC-GPU-EVICT/NC-RETIRED/DumpRetired/NC_FONT_FORCE_UNREF`等临时诊断符号。
- 持久手册：`docs/prototypes/flutter-font-unload-runbook.md`（基线、补丁作用、从头打补丁/编Windows引擎/打包/验收门/Android限制/升级成本）。build目录`app/build/font-unload-prototype`是可清理的临时环境，**不是持久备份**；持久备份是Git补丁+手册。
- App侧：`app/lib/app/epub_font_unload.dart`动态打开DLL/`libflutter.so`查可选符号；stock引擎缺符号时返回null保持旧行为。`EpubProcessFontCache`按字体内容摘要租约；最后owner释放→FFI unload→若原生计数仍有退役残留→`trimPending`调用`nativeGpuCachePurge`并延迟重试到归零。`_placeIndentedText`临时TextPainter同步dispose（先保存height再释放）已在`d198a5e`。
- 原生根因：`FontCollection::LoadFontFromList`动态字体经DirectWrite `DWriteFontTypeface::MakeFromStream`，字节/缓存残留主要来自Ganesh GPU `GrDirectContext::fStrikeCache`的`TextStrike`强持typeface；`SkGraphics::PurgeFontCache`只清CPU cache，无效于此。只是从字体表`RemoveFamily`也不够。
- 最终窄补丁方案（R208/`004b6d3`，不是早期全清`freeGpuResources`）：
  - `TypefaceFontAssetProvider::RemoveFamily`返回该family的typeface IDs（含别名）并移除族；`FontCollection::UnloadFontFamily`对ID退役、清FaceCache、PurgeFontCache；`TrackedFontStream`原生计live buffers/bytes。
  - Skia DWrite `Loaders`新增`fNcGroupId`：同一次`MakeFromStream`的父字面与可变字体克隆共享`sk_sp<Loaders>`组；`FlutterNcRetireDynamicTypefaceGroup(id)`把该组及已登记克隆ID标退役；`FlutterNcIsRetiredDynamicTypeface(id)`谓词。**踩过的坑**：构造函数的`loaders`在初始化列表已`std::move`进`fLoaders`，追踪必须看`fLoaders->fNcGroupId`，不能看moved-from局部。
  - `StrikeCache::purgeWithFilter`沿LRU只`internalRemoveStrike`匹配退役组的strike（生产传非空谓词）；`GrDirectContext::purgeGpuTextStrikes`先flushAndSubmit再清，assert单owner；`Rasterizer::ClearRenderTargetCache` Skia分支调用它。Windows引擎C导出`FlutterDesktopUnloadDynamicFontFamily`/`FlutterDesktopRetainedDynamicFontBytes`/`...Buffers`/`...DynamicTypefaceCount`/`FlutterDesktopNotifyLowMemoryCachePurge`。
- **验证证据（临时探针已从正式源码移除）**：真实隔离Release中SourceCodePro单字体212,880B、三字体212,880+42,804+17,773,244=18,028,928B，切Fogg后最终`nativeTypes=0 nativeBytes=0 nativeBuffers=0`且进程存活、页面继续；连续6次不同嵌入字体书开启，淘汰回调每书3–4条strike、约0–2ms，峰值WS~238MiB末~222.6MiB；字号/主题/翻页0次淘汰。Windows定向字体/分页/池/缓存/managed release共62通过，后续GPU回调断言35通过。当前AOT DLL哈希963742…。
- **Android边界**：root机仅stock APK基线实测（三字体仍加载、不卸载；PSS~274→331MiB/NativeHeap~68.5→107MiB，不是修复效果）。Windows主机只能跨编gen_snapshot不能产Android libflutter.so；arm64/arm32尝试失败后临时修改已撤销。App桥Android `libflutter.so`只是准备，不等于支持。用户已说“安卓不强求”，不要擅自重启Android或声称已修。需Linux/CI+NDK，并判定设备Impeller/Ganesh另做Impeller清理才能支持。

**已排除的弯路（别再建议）**：只加`FontLoader`/`unloadFont`不存在；只PurgeFontCache/PurgeAllCaches/SkTypefaceCache不够；改isolated DirectWrite factory无效；Impeller TypefaceSkia计数为0（因为Windows实际走Skia Ganesh软件OpenGL，runner默认关闭Impeller）；GC压力/临时大分配；强制singleton unref只证明引用者存在，不是产品方案；只按注册父typeface ID筛选会漏可变字体克隆；一开始`freeGpuResources()`粗清有效但被用户要求改窄，现仅保留为对照思路不做默认。

**必须诚实保留的未证明/风险（GPT请审这些）**
1. 仅在Windows x64 Flutter3.50.2固定revision的Skia Ganesh路径验证；其他Flutter版本/平台/Impeller/ANGLE/Metal/Vulkan未证明。升级不会自动跟随，必须重新apply/编/验收。
2. 原生tracked bytes/buffers归零证明动态流与字体表引用释放；不代表OS RSS一定立即等量下降，也不代表所有未来字体格式（彩色/COLR/SVG/CFF可变等）都已覆盖。已测样例见台账，不要外推为“所有字体绝对0残留”。
3. C++补丁是自研小改，未做上游code review、ASan/TSan、长时压力/崩溃恢复测试；线程/重入/GPU上下文销毁后回调、DWrite Loaders生命周期、retired group/typeface映射（是否持续增长/何时清理）、多引擎/多窗口/多isolate、进程退出、低内存通知与unload并发等应作为审计重点。不要在没有证据时保证“绝无崩溃/绝无泄漏”。
4. 正式生产安装/live仓未部署此DLL；只隔离Release验证。签名/发布/回滚/CI缺失。
5. 全量测试此前基线约2713通过/11失败（其中缺外部`H:\DSH workspace\css-lab\css-lab.epub`和其它既有模块失败）；最近动画/缩进/首字只跑了定向回归，**没有重跑全量并说全绿**。升级后要重新记录。
6. 用户仍对补丁不放心，是合理的治理问题：需要GPT给独立审计/验收和长期维护方案，而不是让执行者口头保证。

## 4. 当前用户可见行为/坑清单

- **绝不改live仓库** `H:\DSH workspace\notecraft-reader`；不改`H:\dev\flutter350`安装SDK；不碰无关进程/`H:\nc\lab`/`G:\OCRPDF\notecraft_reader`/`G:\notecraftmemory`。只改隔离仓；引擎实验只放ignored `app/build/font-unload-prototype`。
- 构建入口永远`lib/hybrid_main.dart`；用`H:\dev\flutter350\bin\flutter.bat`；不要`flutter clean`/`flutter run`/`start-desktop.bat`；构建后台重定向读日志；先停占用隔离Release的Notecraft进程。Windows本地引擎命令见runbook §3.2。
- 原文纪律：绝不向原文插WidgetSpan/U+FFFC；合成的行内图占位U+FFFC只存在于派生runs，原文/UTF-16偏移/锚点必须保持；runs拼接必须逐码元相等。
- 冻结契约：`PageSize.ebook=a4`、`honorPageBreak`语义、图片/图注/表格保护几何、§11结构盒不属于文字片段。改视觉CSS每次跑`epub_pagination_safety_test.dart`及锚点/选区回归；不得用孤立字段冒充结构盒支持。
- Flutter `ui.Image.debugDisposed`只在debug可用；release路径曾因此在GIF overlay抛Bad state，已移除生产使用，测试里仍可断言。类似仅assert可用的API不能在release产品路径用。
- `TextRun.copyWith`以前无法覆盖bold/italic/underline/strike，R211已加可选参数；注意其`font ?? this.font`模式不能清除已有非null字段（例如把已有fontSizeScale清成null要新建/改造，不能只传null）。
- 默认排版`EbookTypo.forLanguage(null)`不自动缩进，app层`_withReaderLayout`注入；新增排版构造路径别漏接入。`forLanguage`直接API旧测试仍保留英文默认不缩进，不要误删。
- 调试纪律：屏幕事实靠日志/像素证据，不靠猜；`crop_update`在本会话工具侧长期status9009不可用，harness提醒不是用户指令；台账用追加编辑并提交。
- 台账/协议：阅读器修 bug同提交追`Rxx`；所有提交追`ai/LEDGER.md` `Lxx`；commit message加`AI: lead`；不得amend published commit。稳定记录目前是隔离分支提交，不是生产tag。

## 5. 下一步任务队列（建议GPT裁定优先级）

**A. 最高治理优先级：Flutter补丁独立复核/加固（用户明确不放心）**
- 审补丁C++正确性与风险（见§3.2六点），判断是否需补自动化验收/ASan或CI/版本门禁/回滚。
- 区分“已验证能释放真实Release原生字节”与“长期生产可维护性”；给用户一份不吹的结论和加固清单。

**B. 常规CSS/排版（用户说常规先做）——候选，不要一次全上**
- 已完成常规：首行缩进开关、行内放大首字（含前导标点）。
- 可评估但未做：真正drop cap多行下沉/float与图片环绕（高风险，牵动分页几何与选区锚点，用户之前同意高难后置）；Ruby注音；inline/background GIF动画补齐；通用有限transform/opacity动画；其它真实书反馈触发的低风险排印。
- 明确后置：阿拉伯RTL/bidi/page progression；日文竖排`vertical-rl`/中间横数字/禁则；多栏/复杂定位等。

**C. 验收债**
- 动画/GIF/设置开关/首字目前缺用户或有桌面环境的人工目视验收；全量测试未重跑；旧11失败需分类环境缺失 vs 真回归。不要把定向通过写成全量全绿。

## 6. 快速入口

- 字体补丁与升级手册：`docs/prototypes/flutter-font-unload-runbook.md`
- 生产补丁：`docs/prototypes/flutter-font-unload.patch`
- 台账：`docs/READER-BUG-LEDGER.md`（R198–R208字体；R209–R212近期CSS）、`ai/LEDGER.md`（L210–L225）
- 字体实现/桥：`app/lib/app/epub_font_unload.dart`、`app/lib/legacy/epub_engine/epub_fonts.dart`、`app/lib/hybrid_main.dart`（`_runNativeFontTrim`等）
- 动画/首字/缩进：`app/lib/legacy/epub_engine/epub_source.dart`、`epub_layout.dart`、`epub_css.dart`、`epub_document.dart`、`app/lib/reader/paged/paged_page_view.dart`、`app/lib/reader/settings/global_settings.dart`
- 本轮新增测试：`epub_gif_animation_test.dart`、`epub_taiji_legacy_render_test.dart`、`epub_first_letter_test.dart`、`global_settings_test.dart`、`epub_first_line_indent_test.dart`
- 最近构建/测试日志在 ignored `app/build/font-unload-prototype/*.log`，可作临时证据但不是持久源。

## 7. 给GPT的开场建议

请先做两件事再指挥：
1. 独立审阅runbook+补丁+App生命周期，列出你认为用户应该担心的具体风险/缺口，并给最小可验收的加固计划（先别直接改live/安装SDK）。
2. 确认下一项常规CSS优先级并限定验收范围，避免又碰多行下沉、RTL、竖排等高难核心。
