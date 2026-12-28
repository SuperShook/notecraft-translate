# flutter_readium 审计报告（对照我们的阅读器）

- 审计对象：`notalib/flutter_readium` @ `e8fcf43`（2026-12-05）
- 审计方式：只读源码，全部结论带 `文件:行号`
- 结论一句话：**架构与我们的 EPUB 同类（WebView）+ PDF 走原生（我们用 in-canvas），Windows 全无实现；真正值得抄的是「阅读偏好模型 + Locator + 媒体覆盖同步链路」**

## 1. 依赖清单

| 包 | 依赖 | 原生插件？ |
|---|---|---|
| flutter_readium | `flutter_readium_platform_interface ^0.10.2`、`wakelock_plus ^1.7.0`、`web ^1.1.1`、`collection ^1.19.1`、`http ^1.5.0` | **只有 `wakelock_plus`** 是原生插件；其余纯 Dart（pubspec.yaml:36-44） |
| platform_interface | `meta ^1.18.0`、`plugin_platform_interface ^2.1.8`、`dartx ^1.2.0`、`dfunc ^0.10.0`、`logging ^1.3.0`、`equatable`、`collection`、`crypto`、`path` | **零原生插件**（pubspec.yaml:24-32） |

**真正的重活都在原生构建文件里，不在 Dart 依赖里：**

| 平台 | 原生依赖 | 位置 |
|---|---|---|
| Android | Readium kotlin-toolkit `3.4.0` + `readium-adapter-pdfium` + `readium-adapter-exoplayer-audio` + `readium-navigator-media-tts` | android/build.gradle:3, :97-100 |
| iOS | `ReadiumShared/Streamer/Navigator/OPDS ~> 3.11.1` | ios/flutter_readium.podspec:19-22 |
| Web | `@readium/navigator ^2.15.0`、`navigator-html-injectables ^2.10.1`、`shared ^2.9.0`、`speech ^0.19.0` | package.json:12-15 |

**平台注册只有三个**：`android / ios / web`（pubspec.yaml:22-30）。**没有 windows / linux / macos。**

## 2. PDF 它怎么做 —— 比我们好吗

|  | flutter_readium | 我们 |
|---|---|---|
| Android | kotlin-toolkit `PdfNavigatorFragment` + **PDFium 适配器**（ReadiumReader.kt:317, android/build.gradle:100） | pdfrx（PDFium）在 Flutter 画布内绘制 |
| iOS | `PDFNavigatorViewController` + **PDFKit**（reader/PDFReaderView.swift:6,10,63-82） | 同上（都走 PDFium） |
| Web | **没有实现**（reader_pdf_preferences.dart:50,58,72 注明 “PDF rendering is not supported on web”） | 无 |
| **Windows** | **没有实现** | **有** |

**两条硬结论：**

1. **它 PDF 在全平台都不支持 Windows；我们支持。** 对我们没有替代价值。
2. **它是「原生平台视图」（Android PDFium 嵌原生、iOS PDFKit），我们是「Flutter 画布内 PDFium」。**
   这决定了：**原生视图无法被我们的 7 层 overlay 压上去**（和你们台账里 WebView2 那段的坑一模一样：Z 序由系统管）。我们现在的架构对「笔记/高亮/笔迹压在 PDF 上」是更优的，**不要换**。
3. 附带发现：它的 Android PDF navigator **不支持保存/恢复状态**（ReadiumReader.kt:443-447），我们的位置恢复比它强。

## 3. EPUB 它怎么做 —— 和我们同类

**是的，走 WebView。**

| 平台 | 承载 | 证据 |
|---|---|---|
| Android | `android.webkit.WebView`（由 kotlin-toolkit `EpubNavigatorFragment` 创建，插件注入资源与 JS） | EpubReaderFragment.kt:797,822；JS 注释 “navigator's WebView” :339-347 |
| iOS | `WKWebView`，通过 `WKUserScript` 注入 | reader/EPUBReaderView.swift:21,30,145；EPUBReaderView+JSBridge.swift:140,159 |
| Web | iframe | FlutterEpubNavigator.ts:8-12 |
| Windows | **无** | pubspec.yaml:22-30 |

**和我们的关系**：你们是 WebView2 + foliate-js，它是原生 WebView + Readium 的 navigator + **ReadiumCSS**。**同一类架构，不同实现**。

分页/滚动不靠自研排版，靠偏好模型：`scroll`（默认 false = 横向分页）、`columnCount`（reader_epub_preferences.dart:45-46,91-92）。样式由上游 readium-css 注入（`ReadiumCSS-before.css` / `-after.css`，assets/_helper_scripts/public/books/text-book/index.html:18,20）。

## 4. 支持格式矩阵（按代码里的真实可用性）

| 格式 | Android | iOS | Web | Windows |
|---|---|---|---|---|
| EPUB 2/3 | ✓ | ✓ | ✓ | ✗ |
| WebPub | ✓ | ✓ | ✓（仅滚动，FlutterWebPubNavigator.ts:57） | ✗ |
| PDF | ✓（PDFium） | ✓（PDFKit） | ✗ | ✗ |
| CBZ / DiViNa | ✓（ImageNavigatorFragment） | ✓（折进 EPUB navigator，ComicNavigator.kt:49） | ✓（自绘 img） | ✗ |
| 有声书 | ✓（ExoPlayer） | ✓（AVPlayer） | ✓（HTML audio） | ✗ |
| TTS | ✓（AndroidTtsEngine） | ✓（AVSpeechSynthesizer） | Limited（Web Speech） | ✗ |
| 媒体覆盖 | ✓ | ✓ | ✓ | ✗ |
| 内容搜索 | ✓ | ✓ | ✗ | ✗ |

不支持处是显式桩：平台接口默认抛 `UnimplementedError`（flutter_readium_platform_interface.dart:84,90），桌面落到 `reader_widget_unsupported.dart:49`。

## 5. 自定义样式 —— 这块**值得抄**

**入口**：`FlutterReadium.setEPUBPreferences(EPUBPreferences)`（lib/flutter_readium.dart:156-157）、`setDefaultPreferences`（:65-67）。

**字段清单**（reader_epub_preferences.dart:11-40，行号见括号）：

`fontFamily`(49) `fontSize`(53, 比例值 clamp 0.1–5.0 于 :151-167) `fontWeight`(56) `lineHeight`(74) `letterSpacing`(68) `wordSpacing`(115) `paragraphIndent`(80) `paragraphSpacing`(83) `pageMargins`(77) `hyphens`(59) `ligatures`(71) `textAlign`(98) `textColor`(101) `backgroundColor`(43) `columnCount`(46) `scroll`(92) `spread`(95) `typeScale`(107) `textNormalization`(104) `verticalText`(112) `readingProgression`(89) `imageFilter`(62) `blackAndWhiteComicMode`(120) `firstElementTopMargin`(136) `preventMOColumnBreaks`(141)

**关键设计：没有 theme 字段，改由 `publisherStyles` 开关承担**

- `bool? publisherStyles`（:26,:86）——“是否遵守出版社原始样式；很多设置在它关闭时才生效”
- Android 侧显式 `theme = null`（FlutterEpubPreferences.kt:110），`publisherStyles` 直接透传（:38,:103）

**这条很值得学**：它不发明 "dark theme"，而是把「出版社样式开/关」当成唯一总闸，其余 25 个字段都是在这个闸下面的增量。我们的 EPUB 样式设置如果能收敛成「publisherStyles 总闸 + 增量字段」，就不会出现"某个字号在某些书里不生效"这类问题。

**CSS 注入也是资产式**：`InjectionAsset{assetPath, package}`（lib/src/shared/injection_asset.dart:11-20），入口 `setCssInjections` / `setJavaScriptInjections`（lib/flutter_readium.dart:75-86）。Android 落到 `extraInjections`（ReadiumReader.kt:573-576,776），iOS 落 `WKUserScript`。

## 6. 媒体覆盖 / TTS / 有声书 —— 你最需要的一块

**它不用 flutter_tts，也不用 just_audio。** 三端全是系统原生：

| 能力 | Android | iOS | Web |
|---|---|---|---|
| TTS | kotlin-toolkit `TtsNavigator` + `AndroidTtsEngine`（TTSNavigator.kt:27-32） | `PublicationSpeechSynthesizer` + `AVTTSEngineDelegate`（FlutterTTSNavigator.swift:57-59） | `SpeechSynthesis` + `SpeechSynthesisUtterance`（FlutterTTSNavigator.ts:2,557,566） |
| 有声书 | `ExoPlayerNavigatorFactory`（AudiobookNavigator.kt:41-43,214） | Readium `AudioNavigator`（AVPlayer，FlutterAudioNavigator.swift:83-87） | `AudioNavigator` + media element（FlutterAudioNavigator.ts:2-3,306） |

**同步机制（这才是可抄的部分）：**

```
SMIL → FlutterMediaOverlay（ReadiumExtensions.kt:356,273-302）
     → 播放位置（音频侧）
     → 文本 Locator
     → Decoration 高亮（Android：按 utterance/token 应用 Decoration，TTSNavigator.kt:479-507）
```

- 同步朗读走 `SyncAudiobookNavigator`（TTSNavigator.kt:43,230-238）
- iOS `FlutterMediaOverlayNavigator` 继承 audio navigator 并刷新 decoration（FlutterMediaOverlayNavigator.swift:158-164）
- Web 把音频 cue 映射回文本 locator（syncNarration.ts:1-16）

**对我们的可行路线（Windows 桌面）**：这套原生引擎我们用不了，但**链路可以照搬**：
1. SMIL 解析成 cue 列表（`t=` 时间片段 + 文本 Locator）
2. Windows TTS：`flutter_tts`（Windows 后端走 SAPI）/ 或 WinRT `SpeechSynthesizer`
3. 有声书：`just_audio` / `media_kit`（都有 Windows 支持）
4. 回填高亮：播放位置 → Locator → 我们已有的 `PagedMarkPainter` 画装饰

## 7. 锚点 / Locator —— 顺便回答你「锚点怎么修好的」

**它的位置模型是 Readium Locator**（不是单一 CFI）：

`class Locator`（locator.dart:62）字段：`href`(73) `type`(76) `title`(79) `locations`(82) `text`(85)；序列化 `toJson`(156-161) / `fromJson`(123-152)。

子模型 `Locations`（:256）：`fragments`(307) `position`(310) `progression`(313) `totalProgression`(316) **`cssSelector`(319)** `domRange`(322) `partialCfi`(325)。

**关键：CFI 只是可选字段 `partialCfi`；EPUB 主要靠 `cssSelector` + `progression`，PDF 靠 `position`（页码），音频靠 `fragments` 里的 `t=` 时间（timestamp getter :352-361）。**

### 你们的锚点 bug 是怎么修的（我查了你们的 git log）

```
da2754e 2026-11-16  feat(epub): 笔记/书签跳转改用「文字锚点」重新定位——治「总差一页半页」
ee6e9ad 2026-11-17  fix(notes): 锚点加章内块下标，让 EPUB 重排后笔记不再错乱
```

配套台账：**R42**（页内位置换算只许一处 `EpubViewport`）、**R40**（程序性落位不算"用户滚到哪"）、**R41**（页号必须在 build 之前读完）。

**这就是它 Locator 思路的等价物**：`da2754e` 把「页号+纸内矩形」换成「文字锚点（itemIndex+charOffset）」，等于自己实现了 `Locations.text/domRange` 那一层；`ee6e9ad` 加块下标，等于补上 `progression` 粒度。

## 8. 结论：能借什么 / 不能借什么

**不能借（会退步）：**

| 项 | 原因 |
|---|---|
| 用它的 PDF 阅读 | 无 Windows；且原生平台视图无法叠我们的 7 层 overlay |
| 用它的 EPUB 阅读替换 foliate-js | 同类架构，替换=重写；且 Windows 无实现 |
| 引入整个插件 | 只支持三平台，桌面直接 `MissingPluginException` |

**值得抄（零风险，读代码即可）：**

| 项 | 抄什么 |
|---|---|
| 样式模型 | `publisherStyles` 总闸 + 25 个增量字段的组织方式 |
| CSS 注入 | 资产式 `InjectionAsset{assetPath, package}`，不是字符串拼接 |
| 位置 | `Locations.cssSelector/partialCfi/position/progression` 的多级退化顺序 |
| 媒体覆盖 | SMIL → cue → 播放器 → Locator → 高亮 的同步链路 |
| TTS 参数面 | speed / pitch / voiceIdentifier / languageOverride（reader_tts_preferences.dart:107-122） |