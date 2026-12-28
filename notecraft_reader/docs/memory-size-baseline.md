# Notecraft · 构建产物与内存基线（2026-10-16 实测）

> 历史基线仅作对照。2026-12-19 最新隔离 Release 实测与优化报告见根目录 `_audit_memory_opt_20261219.md` 与台账 R101：fogg/字号36/KaiTi/1346页，原文实测冷开专用工作集约267MiB；段落池上限已校准至400，同二进制A/B翻完整本末值319.9→202.7MiB，详见新报告。下面的cap24/无LRU等描述只对应10月旧代码。

> 所有数字均由本机直接构建 / 采样得到，采样方式：`Win32_PerfFormattedData_PerfProc_Process`（= 任务管理器「内存」列，专用工作集）。
> 不再使用任何屏幕截图手段。

## 1. Release 产物体积

| 跑法 | 文件数 | 总大小 | app.so |
|---|---|---|---|
| 空 Flutter hello-world（`flutter create` 现编） | 12 | 24.92 MB | 3.34 MB |
| notecraft（旧 Release，2026-10-14 23:35） | 22 | 40.52 MB | 5.49 MB |
| **notecraft（当前工作树，10-16 22:47 重建）** | 34 | **83.37 MB** | 7.11 MB |

当前树 Release 明细（Top）：

| 文件 | MB |
|---|---|
| `flutter_windows.dll` | 20.29 |
| `assets/fonts/NotoSansSC-VF.ttf` | 16.95 |
| `assets/books/real-countries.pdf` | 15.38 |
| `assets/books/real-fogg.epub` | 8.39 |
| `data/app.so` | 7.11 |
| `pdfium.dll` | 6.84 |
| `packages/pdfrx/assets/pdfium.wasm` | 4.99 |
| `NOTICES` / `icudtl.dat` / 图标 / 插件 dll / 着色器 | ≈ 3.4 |

压缩比：整目录 zip = **48.26 MB**（≈ 原始 57.9%）。

拆分：
- Flutter 引擎地板（hello-world）= **24.9 MB**
- notecraft 自有增量 = 83.4 − 24.9 = **58.5 MB**
  - 其中自带样例书（`assets/books/`）= **23.94 MB**，纯开发自检用，发版应剔除
  - 其中自带字体 = **16.95 MB**
  - 剩下真正的代码 + pdfrx = **17.6 MB**

剔除样例书后的 Release 目录 ≈ **59.4 MB**，zip ≈ **30 MB**。

## 2. Release 内存（当前树，三次冷启动，无任何窗口操作）

| 时刻 | 专用工作集 | 工作集 | 提交 |
|---|---|---|---|
| t=0 | 33–37 MB | 68–72 MB | 77–81 MB |
| t=2s（启动尖峰） | 93.9–94.9 MB | 141–142 MB | 352–370 MB |
| t=8s 起平台期 | **89.7–90.9 MB** | 137–138 MB | 344–357 MB |

- 连续采样 150 秒，**零增长**（三次一致）。
- 对照组：hello-world Release 前台平台期 = **86.4 MB**。
- ⇒ notecraft 在 Flutter Release 地板之上的自有空闲开销 ≈ **+4.5 MB**。

对照架构文档 `笔记软件架构设计-v1.md:91` 的预算「内存（空闲）≤ 120 MB」：**90 MB，达标，余量 30 MB**。

## 3. 观测到的两个噪声源（会影响任何内存读数）

1. **前台/后台**：进程被切到后台，Windows 会 trim 工作集。用户实例 PID 41256（Debug）从 483 MB 掉到 263 MB，纯粹是被 trim，不是释放。
2. **对窗口做截图 / 抢前台**：两次实测出现 **+43 MB 的跳变**（91 → 134 MB）。⇒ 任何内存数字都必须在不碰窗口的前提下采样，否则读数虚高约 40 MB。

## 4. 上一轮 68.4 MB 的来源（已作废）

该数字取自 `build\windows\x64\runner\Release`，其全部文件时间为 **2026-10-14 23:35**，且**不含 `NotoSansSC-VF.ttf`**（暖纸色板的 `lib/demo/tokens.dart` 写于 10-16 07:52）。
⇒ 那份构建早于当前工作树两天，既没有自带字体，也没有暖白 + 棕黑主题。**68.4 MB 不代表当前代码。**

## 5. 补测（2026-10-17 01:34，归档第一版 + Material 修复之后）

构建：`flutter build windows --release`，产物 exe 时间 01:34:23，拷到 `C:\Users\THEST\notecraft-run` 后启动。
Release 目录 32 个文件 / 83.2 MB（与归档前 83.4 MB 持平 —— 归档删掉的都是没人 import 的死代码，
本来就不进产物）。

| 时刻 | 专用工作集 | 工作集 | 提交 |
|---|---|---|---|
| t=0 | 96 MB | 144 MB | 386 MB |
| t=2s | 96 MB | 144 MB | 378 MB |
| t=4s–36s 平台期 | **92 MB** | 140 MB | 374 MB |

窗口标题 `Notecraft`、responding=True ⇒ 应用起来了、没有崩、也没有红屏断言。
峰值 96 MB 出现在启动最初两秒，之后立刻落到 92 MB 平台期。

对照 §2：这一版比归档前还低 1 MB（92 vs 89.7–90.9 区间下沿，误差内持平）。
「空闲 ≤ 120 MB」的预算余量仍在 28 MB 以上。

**本轮同时修掉一个真 bug**：`reader_chrome.dart:266/300/332/380` 四个 `PopupMenuButton`
的菜单挂在根 Overlay 上，而 Overlay 之上没有 Material 祖先，debug 构建会整页抛
`No Material widget found.`。修法是在两处 `MaterialApp` 的 `home` 外包一层
`Material(type: MaterialType.transparency)`（`app_shell.dart:94` 与 `reader_main.dart:175`）。
transparency 不画底色、不吃命中，只是给墨水层补一个祖先。

### 5.1 摘掉 spike 依赖之后（2026-10-17 01:41）

- `spike_main.dart`（epub_pro + flutter_html 那条废弃路线）移进 `_archive\spike-epubpro\`。
- `pubspec.yaml` 删掉 `epub_pro` 与 `flutter_html`；`html` 重新加回来并钉死
  `0.15.6` —— `lib/engines/epub_document.dart:16-17` 直接 import
  `package:html/dom.dart` 与 `package:html/parser.dart`，删依赖时误伤了它。
- `flutter analyze` → `No issues found!`；Release 重建成功。
- 冷启动实测与 §5 完全一致：峰值 96 MB，平台期 **92 MB**（专用工作集）。
⇒ 摘掉两个没用的依赖**没有**改变运行时内存，改变的是依赖树干净了。


## 6. 补测（2026-10-31，当前工作树，notecraft-demo 目录）

> ⚠️ 修正一条旧口径错误：§2/§5 标的「冷启动（无书）」在本 demo 上**并不存在**。
> `DemoBook.byKey('')` 兜底给 `all.first` = **fogg（EPUB）**，所以那批 89–96 MB
> 的「无书」读数对应的构建（10-17）当时可能真的停在书架；现在的代码永远开书。

### 6.1 实测（Private Working Set，前台静置平台期）

| 场景 | PrivateWS | WS | 备注 |
|---|---|---|---|
| 默认启动（自动开 **fogg EPUB**） | **293–330 MB** | 359–397 MB | 四种测法互相印证（13:56=294 / 14:02=305 / 14:1x=330）；时长越久越靠上限 |
| 显式开 **countries PDF**（237 页） | **166 MB** | 234 MB | 第三次静默跑的有效样本 |
| 两实例各开 countries | 228.8 + 289.3 | — | 多开≈线性叠加，互不摊薄 |
| 引擎地板（无书状态，参考） | ~90 MB | 140 MB | §2/§5 的旧数；现在 byKey 兜底开书，测不到此态 |

### 6.2 大头定位（与代码互证）

EPUB 比 PDF 多 **~150–170 MB**，主体是 `EpubBookSource.layoutAll`：

- 每页 `LaidOutPage` 的每个 `TextItem` 常驻一个**排好版的 TextPainter**
  （Paragraph 在引擎 native heap，Dart 侧看不到，但 Windows 计 PrivateWS）；
  外加 `plainText` 每页缓存一份。
- `layoutAll` **没有淘汰机制** —— 整本书排完就全量驻留，直到换书 dispose。
- 对照 PDF：pdfium 句柄常驻 + 8 页位图 LRU（kRasterCacheSize=8），
  用哪页光栅哪页 —— 这就是 166 vs 300+ 的结构性差。
- 次要项：图片缓存 cap 24 张（1600px 降采样上限，画册类会顶到几百 MB）；
  Picture 缓存 96 页 / 32 MB（有界，健康）；fogg 存档墨迹单页可达 2393 点（偏肥）。

### 6.3 多开形态的量化含义

- 多进程：N 开 ≈ N × 300 MB（EPUB）/ N × 170 MB（PDF）。
- 单进程多窗口：排版引擎可共享，但每本 EpubBookSource 的排版驻留是独立的 ——
  省的是地板，省不掉每本的 150 MB 级开销。
- 要压 EPUB 常驻，刀口按收益排序：① layoutAll 改窗口化排版+远章淘汰
  ② TextItem.painter 的 Paragraph 落 LRU ③ 图片 cap 改按字节封顶。

### 6.4 测量教训（给后来者）

- 本机 SmartScreen「未知发布者」弹窗会拦 `Start-Process`，弹窗被取消即
  「进程不存在」→ 读数空。测量被弹窗打断时，先确认 n>0 再取数。
- `Win32_PerfFormattedData_PerfProc_Process` 的 WorkingSet/PrivateBytes 单位是
  **bytes**（不是 KB）—— 第一次读数除错 1024 倍，差点得出 30 万 MB 的鬼数。
- 「冷启动」标签必须同时记录 NC_BOOK 实际落到哪本书，否则数字不可比。
