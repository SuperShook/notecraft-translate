# 给 PC 端开发的同步需求（安卓侧约束）

生成：2026-10-22 ｜ 面向：PC 端继续加功能的开发/agent ｜ 目的：避免两边依赖打架、避免把安卓侧已修好的坑再踩回去

> 关联文档：`docs/安卓移植-实施报告.md`（怎么移植的）、`docs/安卓端-效率报告.md`（性能数字）、`docs/安卓-后续同步指南.md`（怎么同步与集成）

---

## 1. 依赖版本必须对齐（当前最重要的一条）

你的笔记软件用 **pdfrx 2.9.0**。它的依赖链是：

```
pdfrx 2.9.0 → pdfrx_engine → pdfium_dart ^0.4.0
pdfrx       → pdfium_flutter → pdfium_dart ^0.3.1（下界）
```

而 `flutter_ocr`（安卓侧 OCR 库）原来锁的是 `pdfium_dart: ^0.3.1`。**两者不能共存**：`^0.3.1` 的语义是 `>=0.3.1 <0.4.0`，与 `^0.4.0` 无交集，pub 会直接解析失败。

**已处理**：`flutter_ocr/pubspec.yaml` 与 `ocr_test/pubspec.yaml` 都已改成 `pdfium_dart: ^0.4.0`。

**你需要做的**：
- 如果你在 PC 端仓库里也直接依赖 `pdfium_dart`，同样改成 `^0.4.0`
- 如果你只依赖 pdfrx，则不需要额外动作（pub 会统一解析到 0.4.0）
- 改完跑一次 `flutter pub get`，确认 lock 里 `pdfium_dart` 是 0.4.0

### 0.4.0 带来的两个变化

1. **新增 `PdfiumProcessGate`**：跨 FlutterEngine / isolate 串行化 PDFium 访问、并保证 `FPDF_InitLibrary` 只调一次。我们的 `lib/pdf/pdfium_ffi.dart` 已有自己的「进程内只初始化一次」守卫，**不强制使用 gate**；但如果你在同一个进程里同时用 pdfrx 和我们的库，建议两边都走 gate（否则理论上有重复初始化风险）
2. **原生构建需要 C 工具链**（0.4.0 起，即使不开 gate 也要编译 gate 库）。Flutter 平台工具链自带；安卓侧已用 NDK `28.2.13676358` 验证可编译

---

## 2. 全进程只能有一份 pdfium

`pdfrx` / `pdfium_flutter` / `pdfium_dart` / `flutter_ocr` 用的都是 **同一个 `pdfium_dart` 的 native asset**，soname 都是 `libpdfium.so`。

- ✅ 正确做法：依赖它们，让构建期只下发一份 .so（我们实测 APK 里只有一份 `lib/arm64-v8a/libpdfium.so`，6,386,696 B，sha256 `ef8c440d…eb14`）
- ❌ 不要做：自己往 `jniLibs/` 塞 `.so`，或引入 `flutter_pdfview` 这类**自带改名版 pdfium**的包（它用 `libpdfium.cr.so`，等于两份完整 pdfium 同进程）

我们的 `pdfium_ffi.dart` 在 Android 上用**裸名** `DynamicLibrary.open('libpdfium.so')` 加载，所以它和 pdfrx 命中同一份映射、同一套 PDFium 状态。

---

## 3. 书签/目录写入：为什么会有 Syncfusion

PDFium **只能读书签、没有写 outline 的 C API**。所以「识别出目录并写回 PDF」必须靠别的库。当前 PC 端 agent 加的实现是：

- `flutter_ocr/lib/pdf/bookmark_writer.dart`（20 KB）
- `flutter_ocr/lib/pdf/syncfusion_bookmarks.dart`（7 KB）
- 依赖 `syncfusion_flutter_pdf: ^35.1.41`（纯 Dart，Android 可跑；商业许可，社区版有额度限制）

**注意两点**：
1. 这是**独立于 pdfrx** 的能力，职责不重叠（pdfrx 负责显示/渲染，Syncfusion 负责写书签），共存没问题
2. 它会进包体积；算 APK 大小时要算进去

如果你决定改用别的方案（或不写回、只输出目录 JSON），告诉我，我把这两个文件与依赖一起摘掉。

---

## 4. 安卓侧四条硬约束（改功能时别破坏）

| 约束 | 为什么（都是真机实测） |
|---|---|
| `AndroidManifest` 必须 `android:largeHeap="true"` | Java 堆默认上限 256 MB；某一页要一次性分配 94 MB → `OutOfMemoryError` 打在 `flutter-worker-` 线程 → Dart 侧**永久卡死**（进程活着、CPU 0%、看门狗不触发） |
| 长任务必须**前台服务 + `PARTIAL_WAKE_LOCK`** | 熄屏 30 s → `Dozing` → Flutter 引擎 `onDetachedFromEngine` → isolate 静默消失。`FLAG_KEEP_SCREEN_ON` 在带 PIN 锁屏的 ROM 上实测无效 |
| **逐页 checkpoint + 进程外看门狗** | `Future.timeout` 在 OOM / 原生阻塞时都不会触发（定时器就住在被打死的 worker 里） |
| R8 必须 keep `ai.onnxruntime.**` | 否则 `ai.onnxruntime.TensorInfo` 被改名，JNI `FindClass` 返回 null → `SIGABRT`（release 崩溃） |

---

## 5. 内存开关（可选，但嵌进笔记软件建议开）

```dart
final ocr = OnnxOcr(useArena: false);   // 关掉 ORT 的 arena 预分配
await ocr.init();
// ... 识别 ...
await ocr.dispose();                    // 真正把原生内存还给系统
```

实测（一加 13，10 页，每组 2 轮）：

| | arena 开（默认） | `useArena:false` |
|---|---|---|
| 跑完 10 页 TOTAL PSS | 1,346–1,442 MB | **411–416 MB** |
| `dispose()` 后 Native Heap | 1,036–1,043 MB（不还） | **42–63 MB** |
| 峰值 RSS | 1,719 MB | **859 MB** |
| 每页耗时 | 3,656 ms | 3,794 ms（**+3.8%**） |

默认值没改（不传 = 历史行为），所以你现在不传就完全不受影响。

---

## 6. 改了 OCR / 渲染之后必须对的基线

真机 10 页 boxes/chars（逐页必须相同，差一个字即失败）：

```
0:6/62   1:6/52   2:42/758  3:24/728  4:33/939
5:32/951 6:16/363 7:59/381  8:87/455  9:95/547
```

全量 348 页：**14.2 页/分钟、24 分 37 秒、0 失败**；与 PC 基线框数 **328/328 一致**、字符数 **327/328 一致**。

> ⚠️ 页号映射坑：`.tmp/stress/png` 那 328 张基线**不等于书页 0..327** —— `png k ↔ 书页 k`（k ≤ 98）、`png k ↔ 书页 k+20`（k ≥ 99），即**书页 99–118 不在压测集里**。按同名页号直接比会得到「227/328 不同」的假结论。

---

## 7. 同步流程（PC 端改完 → 安卓侧）

1. 合并后先跑：`flutter analyze`、`flutter test`
2. `powershell -File scripts/check_sync.ps1` 必须 `all in sync`（若改了清单内文件，先跑 `gen_sync_manifest.ps1`）
3. `ocr_test/lib/ocr/` 是 `flutter_ocr/lib/ocr/` 的**逐字节镜像**，改了一边必须 `Copy-Item` 同步另一边
4. 真机回归：`flutter build apk --release --target=lib/pipe_entry.dart --target-platform android-arm64` → `adb install -r` → 跑 10 页对基线

详细步骤见 `docs/安卓-后续同步指南.md`。