# FLUTTER 嵌入字体卸载补丁手册（升级/重编必读）

> 这是 Notecraft 自有定制引擎补丁，不是 Flutter 上游功能。只跟随 Flutter 升级不会自动获得；每次换 SDK 都要重新应用并复测。不要把 `app/build/font-unload-prototype` 当长期备份（那是可清理的 build 目录），长期备份是 Git 里的补丁文件和本手册。

## 1. 基线、交付物与边界

- 基线 SDK：Flutter `3.50.2 stable`，Dart `3.14.2`，安装位置 `H:\dev\flutter350`。
- 基线引擎：`243fd893673d44defeb76ee3f6d310a5f386b419`；配套 Skia `0e5d8d1...`；引擎 pinned Dart hash `00891b1a...`。
- 生产引擎补丁：`docs/prototypes/flutter-font-unload.patch`，24,223 字节，SHA-256 `58851F2A9558E6539E8967883AC1B950FE92A8E6486360F410AD9F27507438BC`。
- 已验证工作树：隔离仓 `_iso-block-spacing-20261218` 的 `app/build/font-unload-prototype/flutter`；引擎 HEAD `243fd893673`，Skia嵌套仓 HEAD `0e5d8d1`。对当前工作树执行 `git apply --check --reverse --whitespace=nowarn <patch>` 返回0。
- 已验证平台：**Windows x64 / Skia Ganesh（软件OpenGL路径）**。Android 的定制引擎尚未产出或验证；不要把本手册 Windows 步骤当成 Android 已验证流程。
- 版本记录：`docs/READER-BUG-LEDGER.md` R198–R208；`ai/LEDGER.md` L210–L220。正式实现提交 `004b6d3`（此前的全清版本 `6acc738` 已被精确淘汰取代）。
- 原始 live 仓库未动；临时 Android 脚手架已删除；手机上临时测试包已卸载。不要为升级方便去改 `H:\dev\flutter350` 原件，复制同 revision 的完整 Flutter 引擎树在隔离位置编。

## 2. 补丁到底做了什么

问题是两层，不是简单的 `FontLoader` 参数：

1. **注册/引用层**：`EpubProcessFontCache` 按内容摘要租约；最后 owner 释放时，应用 FFI桥调用定制引擎 `FlutterDesktopUnloadDynamicFontFamily`。`TypefaceFontAssetProvider::RemoveFamily` 从字体表摘掉动态族，释放 StyleSet；`TypefaceFontStyleSet`/`FontCollection` 提供已注册 typeface ID 列表和清除 FaceCache。`TrackedFontStream` 原生计数证明字节/缓冲真被释放；已退役但未归零时应用延迟重试。`_placeIndentedText` 等排版临时 `TextPainter` 同步 dispose，避免推迟释放（含先保存height再 dispose）。
2. **GPU缓存层**：仅移除字体表不够，Ganesh `GrDirectContext::fStrikeCache` 的 `TextStrike` 持有 `SkStrikeSpec::fTypeface`。窄修法记录 DirectWrite 字体流组：`DWriteFontTypeface::Loaders::fNcGroupId`，父字面与可变字面克隆归同组；注销时 `FlutterNcRetireDynamicTypefaceGroup` 标整组退役；`GrDirectContext::purgeGpuTextStrikes(&FlutterNcIsRetiredDynamicTypeface)` 先提交GPU工作，再只删除匹配退役组的GPU TextStrike。保留其他GPU纹理/图集/其他字体。`SkGraphics::PurgeFontCache` 只清CPU缓存，不能替代这一步。

关键文件（16个）：

- Flutter/Dart UI：`lib/ui/dart_ui.cc`、`lib/ui/text.dart`、`lib/ui/text/font_collection.cc/.h`。
- 提供器：`txt/src/txt/typeface_font_asset_provider.cc/.h`。
- 引擎触发：`shell/common/rasterizer.cc`、`shell/platform/windows/flutter_windows_engine.cc/.h`。
- Skia：`include/gpu/ganesh/GrDirectContext.h`、`src/gpu/ganesh/GrDirectContext.cpp`、`src/text/gpu/StrikeCache.cpp/.h`、`src/ports/SkTypeface_win_dw.cpp/.h`、`src/core/SkTypeface.cpp`（非Windows空桩）。

App侧：`app/lib/app/epub_font_unload.dart` 尝试加载DLL/`libflutter.so`；stock引擎缺符号时返回null退回旧行为。`EpubProcessFontCache.trimPending()` 发现原生残留时调用 `nativeGpuCachePurge` 并退避重试至归零。`epub_font_unload.dart` 的Android `libflutter.so`查找只是桥准备，不等于Android引擎已支持。

**排除过、不要再走的弯路**：`PurgeFontCache/PurgeAllCaches/SkTypefaceCache`、改isolated DirectWrite factory、关闭Impeller无效于真正持有者、GC压力/临时大分配、强制 `unref`、只按注册父typeface ID筛（会漏可变字体克隆）。`freeGpuResources()`全清有效但偏粗，已被精确组淘汰替代；需要保底才可作为对照模式，不应重新变成默认。

## 3. Windows 重新打补丁/构建步骤

### 3.1 取同 revision 的引擎源码

1. 确认安装SDK仍是3.50.2（或升级后重新记录新版本，不要照抄旧hash硬配新SDK）。
2. 复制一份 Flutter monorepo / engine 源码到隔离目录；保留 `engine/src/flutter` 及同 revision 的 ninja/gn/CIPD 依赖（原型用 `app/build/font-unload-prototype/flutter`）。
3. 在**monorepo根**（原型里的 `...\font-unload-prototype\flutter`，不是 `engine/src/flutter`）试补丁：

```powershell
$Repo = 'H:\DSH workspace\_iso-block-spacing-20261218'
$Monorepo = "$Repo\app\build\font-unload-prototype\flutter"
$Patch = "$Repo\docs\prototypes\flutter-font-unload.patch"
git -C $Monorepo apply --check --whitespace=nowarn $Patch
git -C $Monorepo apply --whitespace=nowarn $Patch
```

补丁里的 Skia 文件在 `third_party/skia` 嵌套仓内，路径已包含完整 `engine/src/flutter/third_party/skia/...`；本机单patch应用已验证可用。升级冲突时用 `git apply --3way` 或手工移植，**不要覆盖文件**。升级后先复查 `StrikeCache`、`GrDirectContext`、DWrite `Loaders/MakeFromStream/拷贝构造`、Windows `NotifyLowMemoryWarning` 链有没有变签名或结构。

### 3.2 编译Windows定制引擎

- Windows工具：完整VS2022带MSVC/ATL、Windows SDK、depot_tools、ninja、Python venv。此机用 `H:\VS2022`、`H:\dev\android-sdk`（仅Android）等；引擎bootstrap及工具路径沿用原型记录。
- 路径很长时用短路径/目录联接并让 `ninja -C` 用短路径，避免 gclient/CIPD/SwiftShader脚本长路径失败。
- 编译目标：

```powershell
$out = '<prototype>\flutter\engine\src\out\host_release'
<prototype>\flutter\third_party\ninja\ninja.exe -C $out -j 8 flutter_windows.dll *> <log>
```

- 首次/改头文件会重编很多对象；增量只改少量cpp时约数分钟链接。成功产物 `out/host_release/flutter_windows.dll`；引擎公开headers、`cpp_client_wrapper`、`gen_snapshot`（无扩展名别名）、`font-subset`按本地引擎需要 staged 在 out根，首次新环境要备齐。
- 真实Release重新打App包（先停占用隔离Release的Notecraft进程；**绝不运行 `flutter clean`/`flutter run`/`start-desktop.bat`，入口必须 `hybrid_main.dart`**）：

```powershell
& 'H:\dev\flutter350\bin\flutter.bat' build windows --release --no-pub `
  --local-engine=host_release --local-engine-host=host_release `
  --local-engine-src-path '<prototype>\flutter\engine\src' `
  -t lib/hybrid_main.dart *> <log>
```

产物在隔离仓 `app/build/windows/x64/runner/Release/`。只允许把最终精简引擎DLL和匹配的App包放到隔离目录；未经用户授权不要覆盖 live 仓库或正式安装。旧格式调试器/旧诊断DLL不是交付物；生产源不得含 `NC-GPU-EVICT`、`NC-RETIRED`、`FlutterNcDump...`、`NC_FONT_FORCE_UNREF` 等临时开关。

## 4. 必跑验收（不能只看日志说成功）

1. **原生计数归零**：用隔离生成的 `font-probe.epub`（212880B SourceCodePro）与 `font-probe-multi.epub`（+42804B SourceHanSans +17773244B NotoSansSC-VF，总18028928B）。真实Release `NC_OPEN=<epub>` `NC_PATH_MODE=1`，渲染后切Fogg；日志须由active计数归零，末次 `EPUB-FONTS-TRIM` 出现 `nativeTypes=0 nativeBytes=0 nativeBuffers=0`。当前窄版证据：单字体和0.5秒内归零、三字体归零；临时探针不是产品代码。
2. **生命周期/交互**：进程活着；切书后继续page:5/page:9；连续打开不同嵌入字体（含可变VF克隆）多轮不崩，末态归零，工作集不大幅阶梯增长（实测六轮峰238MiB、末222.6MiB）。
3. **不误触发**：仅改字号、切主题、翻页时无GPU淘汰调用；最后一个租约释放/源退休才触发。
4. **正确性与回归**：`flutter analyze` 0 errors；`flutter test --no-pub -j1` 至少跑 `epub_embedded_fonts_test.dart`、`epub_pagination_safety_test.dart`、`epub_managed_painter_pool_test.dart`、`epub_managed_page_renderer_test.dart`、`managed_paged_picture_cache_test.dart`、`epub_managed_hd_eager_release_test.dart`、`epub_managed_preview_eager_release_test.dart`（最近一次62通过；最后两项加GPU回调断言35通过）。全量当前约2713通过/11失败，并非全绿；其中有缺外部 `H:\DSH workspace\css-lab\css-lab.epub` 的环境失败和其它未触及模块基线失败，升级后重新记录不能盲称“全通过”。`flutter analyze` 可能有大量既有info/warning，看error数。

## 5. Android 目前到哪一步/下一步

- 真机：LG LM-G820N，Android12，arm64-v8a，adb序列 `LMG820NQMe3a00eb1`；`su -c id` 返回Magisk root。手机root仅方便安装/清数据/`dumpsys meminfo`/拉日志，不是生产构建主机；手机storage/CPU/热限制不适合完整Flutter引擎生产构建，也无官方Android-on-Android引擎host支持。
- 已实测是**stock APK**：隔离副本临时生成android脚手架（测试后删）、stock `flutter build apk --release -t lib/hybrid_main.dart`，临时给root机安装；用临时Intent/Channel推EPUB和切书。日志 `NATIVE-FONT-UNLOAD off`，三字体仍被加载、切Fogg无原生卸载；PSS约274→331MiB、NativeHeap约68.5→107MiB（stock基线，不作修复效果）。不要把这些临时hook留在生产代码。
- 未完成原因：Windows主机上Flutter engine GN/源码明确只跨编Dart `gen_snapshot`，不产Android `libflutter.so`；强试arm64缺VS ARM64 CRT/lib，arm32撞Vulkan/Impeller/ANGLE主机x86编译问题，实验源码已撤销。**手机 root不能生成缺失的ARM ELF。**
- 下一步：用Linux x64构建机/受管CI（不是root手机）配Android NDK，按同revision编arm64-v8a Android engine；给核心卸载API加Android可见性/JNI或FFI入口；确认设备实际用Impeller还是Ganesh，若Impeller则实现其`TypefaceSkia/GlyphAtlas`按退役组清理（不要直接套DWrite/Ganesh代码）；重新打定制APK安装到root机，同标准采集原生计数/内存/压力。未通过前不得称“Android已修”。

## 6. 升级 Flutter 的成本与维护建议

- 补丁本身约24KB/16文件；初版耗时主要花在“定位最后持有者是GPU TextStrike/可变克隆”及编译环境，不是日常每次都要重查。
- **每次升级不会自动跟随**。即使小版本，升级后也要重编定制引擎、替换App包、跑上述验收；若上游改了DirectWrite/Skia/Text APIs，需人工适配，时间从几十分钟到更久（取决于冲突）。首次环境bootstrap也要下依赖、长路径处理，比较费时。
- 降低维护成本：固定记录SDK/engine/Skia revision；每次升级在独立分支/新副本先试补丁；把引擎bootstrap、apply、build、Release打包、两条测试写成脚本/CI；保存旧可回滚SDK+DLL+APK；优先考虑把设计整理成更小上游补丁/Linux CI双端构建。不要把build目录或本机临时shim当唯一的“记忆”，它们可丢、可重建。
