# 目录书签（toc_app）

独立桌面应用：打开一份 PDF，扫描它的目录页，写出**层级书签**和**可点击的目录页内链**。
界面只做交互与展示；识别、映射、写盘全部来自 `../flutter_ocr` 的
`lib/toc/toc_add.dart`（`previewTocAdd` / `applyTocAdd`），本工程不含任何
PDF 逻辑。

## 界面

单页两类区域：

* 左列：选择 PDF（原生文件对话框，只列 `*.pdf`）、OCR 策略（A 总是 OCR /
  B 有文字层就跳过 / C 有文字层先询问）、已有目录策略（A 只加内链 /
  B 不改动 / C 询问后覆盖）、「分析」「写入书签」、输出路径。
* 右列：分析摘要（页数、原书签、带文字层页数、目录页位置、条目数、映射段数、
  页码偏移、坐标来源）、警告列表、可滚动的条目预览（层级 / 标题 / 目标页）。

`pendingQuestion` 非空时弹框确认，取消即中止（覆盖确认被取消时「写入书签」
保持禁用）。OCR 可能几十分钟，因此运行期间有转圈 + 状态文字 + 已用时间。
写完后显示书签数、内链数、耗时、输出路径，并提供「打开所在文件夹」。

输出默认写到源文件同目录的 `<原名>_bookmarked.pdf`。

## 构建

```bat
flutter build windows --release
```

产物在 `build\windows\x64\runner\Release\`（`toc_app.exe` + 依赖 DLL + `data\`）。

## 构建期两个必须自动化的依赖

1. **pdfium.dll**（`windows/copy_pdfium.cmake` + `windows/runner/CMakeLists.txt`
   的 POST_BUILD）：`flutter_ocr` 通过 FFI 打开 exe 同目录的 `pdfium.dll`。
   构建后脚本按顺序找源（`%PDFIUM_DLL%` → 本工程 `.dart_tool/lib/**` →
   `build/**/native_assets/**` → `../ocr_test/.dart_tool/lib/pdfium.dll`），
   找到就拷到 exe 旁边；一个都找不到就**让构建失败**，而不是留一个打开 PDF
   才崩的 exe。相同文件不重复拷（`cmake -E compare_files`）。

2. **ONNX Runtime**（`windows/CMakeLists.txt` 顶部）：
   `flutter_onnxruntime` 的 CMake 会在配置阶段去 GitHub 下载 ORT 压缩包，离线
   机器上直接让整个 Windows 构建报 "extraction directory doesn't exist"。
   工程把官方 OCR 运行库的**最小子集**（头文件 + `onnxruntime.lib` +
   `onnxruntime.dll`，约 17 MB，去掉 400 MB 的 pdb）放在
   `third_party/onnxruntime/onnxruntime-win-x64-1.28.3/`，配置时预置到插件自己的
   download 目录，下载分支因此跳过。`flutter clean` 之后重建仍然可用。

另外 `windows/CMakeLists.txt` 的 `APPLY_STANDARD_SETTINGS` 加了 `/utf-8 /wd4819`：
MSVC 默认按系统代码页（936）读 UTF-8 源文件，而 ORT 的头文件不是纯 ASCII，
`/WX` 下 `C4819` 会变成硬错误。

## 桌面快捷方式

```bat
powershell -ExecutionPolicy Bypass -File tool\make_shortcut.ps1
```

指向 `build\windows\x64\runner\Release\toc_app.exe`，`WindowStyle = 1`（正常窗口，
用 7=最小化会看起来像"双击没反应"），不经过 `cmd /c start`，无参数。
**脚本本身是纯 ASCII**：PowerShell 5.1 会把无 BOM 的 UTF-8 `.ps1` 当 ANSI 读，
中文快捷方式名从 `tool/shortcut_name.txt`（UTF-8）读取。

## 取证用的自动化入口（环境变量）

普通使用不会碰；用于在没有肉眼的情况下验证真书：

| 变量 | 作用 |
| --- | --- |
| `TOC_APP_PDF` | 预填 PDF 路径 |
| `TOC_APP_OCR` | `A`/`B`/`C` → OCR 策略 |
| `TOC_APP_OUTLINE` | `A`/`B`/`C` → 已有目录策略 |
| `TOC_APP_AUTO` | `analyze` / `write` / `quick` / `complete` / `pipeline`：启动后自动执行 |
| `TOC_APP_LOG` | 关键步骤与结果追加到该文件 |
| `TOC_APP_NONINTERACTIVE` | `1` = 非交互（跑批）模式：不弹任何对话框，见下节 |
| `TOC_APP_EXIT` | `1` = 跑完就退出；非交互模式下**不需**设置，它自己会退出并带上结束码 |

### 非交互（跑批）模式

`TOC_APP_NONINTERACTIVE=1` 打开；`TOC_APP_AUTO` 非空时**隐含打开**（自动化本来就不该
等人点弹框），要关掉就显式写 `TOC_APP_NONINTERACTIVE=0`。开启后：

* **一个模态对话框都不弹。** 需要人拍板的地方按安全默认继续：
  * 「文件已存在，是否覆盖？」→ 不问，**绝不覆盖**，改用唯一输出名
    `<原名词干>-<pid>.pdf`；同一进程里连续跑还会撞名就继续加 `-2`、`-3`……
  * C 策略（有文字层先询问）→ 自动选 A（跳过 OCR，最少破坏性）并重新分析。
* **日志里能读到的自动化接口**（`TOC_APP_LOG` 指定的文件）：
  * `non-interactive: overwriteConfirm=skipped reason=output-exists requested=<原定> out=<实际>`
  * `non-interactive: 实际输出路径 = <实际>`（中文同义行，给人看）
  * `non-interactive: autoPick=A reason=no-human-responder question=<问题原文>`
  * `progress: …` 全阶段/页级进度；`<stage> done: out=…` 结果行
  * `exit code: 0|1|2 (0=成功 1=失败 2=取消)`，进程退出码与它一致。
* 跑完自动退出（等于隐含 `TOC_APP_EXIT=1`），不会再留一个等谁来关的窗口。

**已知限制（自动化会闪窗口）**：Flutter 的 Windows 外壳在 `runApp` 之前就已创建并
显示窗口，Dart 侧没有 API 能禁止它显示或抢焦点（本工程也没有引入 `window_manager`，
且在 `lib/` 里改 `windows/runner/main.cpp` 之外做不到）。非交互模式因此只保证：不请求
焦点、不改窗口尺寸、不弹任何对话框、跑完立即退出——但**窗口仍会闪一下**。要彻底隐藏，
需要在 `windows/runner/main.cpp` 里读同一个环境变量，把 `window.Show()` 换成
`ShowWindow(hwnd, SW_SHOWMINNOACTIVE)` 或干脆不 Show。

验收脚本：`tool/noninteractive_e2e.ps1`（真进程；对照「非交互 87 秒自己退出」与
「交互模式 45 秒仍卡在确认框上」）。

配套脚本：`tool/run_gui_check.ps1`（启动 + 等日志 + 探窗 + 截图）、
`tool/probe_window.ps1`（窗口标题码点与尺寸）、`tool/screenshot.ps1`、
`tool/image_stats.ps1`（截图像素统计）、`tool/verify_bookmarks.py`
（用 pypdf / pypdfium2 独立核对书签数、内链数与文字层）。

## 已知限制

* **OCR 模式 A/B 需要 `%TEMP%` 可写**：`flutter_onnxruntime` 会先把 assets 里的
  ONNX 模型解压到 `%TEMP%` 再加载。若 `%TEMP%` 被安全软件或沙箱禁止写入，分析会
  失败并报 `PathAccessException: ...\ch_PP-OCRv4_det_infer.onnx.tmp`；把
  `TMP`/`TEMP` 指到可写目录即可（本机验证时就是这么做的）。纯文字层（B 且命中）
  不经过这条路，不受影响。
* 快捷方式指向 `build\...\Release\toc_app.exe`，因此 `flutter clean` 之后需要
  重新构建再点一次 `make_shortcut.ps1`（或删掉旧快捷方式）才不会指空。

* 目录页里像 "2 ／叙事的虚构性…" 这样页码粘连的行，识别出的页码可能是
  `19572019` 这种越界值；写入层会跳过该条并在警告里列出（465 页样书：条目 28
  条、实际写入 27 条书签 + 27 条内链）。这属于 `flutter_ocr` 的解析行为，本工程
  没有改动它。
* OCR 模式 A 在 465 页的书上约需半小时（`flutter_ocr` 的实测数据），界面只提供
  进度文字与已用时间（关闭窗口即中止）。
