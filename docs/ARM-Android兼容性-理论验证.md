# ARM / Android 平台兼容性 · 理论验证

日期：2026-10-21 ｜ 方式：**读代码 + 平台假设核对 + 内存定量计算**（无 Android 设备，纯理论）
｜ 结论：**不会因为 ARM 架构本身崩溃；但有三处会在 Android 上直接失败，其中一处是 OOM**

---

## 0. 一句话结论

| 维度 | 判断 |
|---|---|
| **ARM 架构本身**（字节序 / 位宽 / FFI / 对齐） | ✅ **不会崩** —— 代码里没有任何架构相关假设 |
| **OCR 引擎在 Android 上跑** | ⚠️ **极可能 OOM** —— 单个 rec 输出张量瞬时占 **455–758 MB** |
| **PDF 隐形文字层在 Android 上跑** | ❌ **直接失败** —— 库名硬编码 `pdfium.dll`，且版本解析走 Windows PE 头 |
| **手写识别在 Android 上跑** | ✅ **安全降级** —— 有 `Platform.isWindows` 守卫，直接返回"不支持" |

---

## 1. 为什么"架构本身"不会崩（逐项核对）

| 风险点 | 代码实际情况 | 结论 |
|---|---|---|
| **字节序** | OCR 路径全程走 `flutter_onnxruntime` 的 method-channel（`List` / `Float32List`），**没有任何裸字节重解释**。grep `ByteData` / `Endian` / `asUint16` / `asInt32` 在 `lib/ocr/` 下 **0 命中** | ✅ ARM 与 x86 同为小端，且代码不依赖端序 |
| **FFI / 指针** | `lib/ocr/` 下 `Pointer<` **0 命中**，不自己调 native | ✅ 无 ABI 问题 |
| **位宽溢出** | Dart 的 `int` 在 ARMv7/ARM64 上**都是 64 位**（不是 C 的 int） | ✅ 无 32 位溢出 |
| **并发模型** | `Isolate` **0 命中**，纯单 isolate 顺序执行 | ✅ 无 isolate 通信/线程问题 |
| **平台分支缺失** | `lib/ocr/` 下 `isWindows/isAndroid` **0 命中** —— 说明 OCR 代码本身是平台无关的 | ✅ 这是当初"不依赖 OpenCV、纯 Dart"的直接回报 |
| **图像解码** | `image` 包纯 Dart 实现 | ✅ 跨平台 |

**唯一与架构有关的理论差异**：ORT 在 ARM 上走 NEON kernel，浮点累加顺序可能与 x86 SSE 不同。
这不会崩溃，但**理论上可能导致 CTC 在"两个候选概率极接近"时 argmax 不同**，即识别结果可能与 x86 有极微小差异。
（这是推测，无 ARM 设备无法实测。）

---

## 2. 三处会在 Android 上失败的地方

### 2.1 【最严重】OCR 的 rec 输出张量会 OOM

**成因**（读代码确认，`onnx_ocr.dart`）：

```dart
final data = _asFloat32(await v.asFlattenedList());   // ← 先拿 List<dynamic>，再转 Float32List
```

`asFlattenedList()` 返回的是 **`List<dynamic>`（每个 float 一个装箱对象）**，
而 `_asFloat32` 又建了一个 `Float32List`，**两者同时存在**。

**定量计算**（rec 输出 shape `[n, T, V]` = `[6, 500, 6625]`）：

| 形态 | 内存 |
|---|---|
| `Float32List` 裸数据（76 MB） | 75.8 MB |
| `List<dynamic>` 装箱（24 B/元素） | **454.9 MB** |
| `List<dynamic>` 装箱（32 B/元素） | **606.5 MB** |
| `List<dynamic>` 装箱（40 B/元素） | **758.2 MB** |
| **瞬时峰值（装箱 + Float32 并存）** | **约 531 MB（24 B 口径）** |

对照：det 输出 `1984×1440` 装箱约 **65 MB**；单页输入图 RGB **61.5 MB**、RGBA 解码副本 **82 MB**。

**这就是 Windows 上 RSS 1.5 GB 的来源**（实测斜率 −0.164 MB/页，不是泄漏，是常态水位）。

**Android 的堆上限**：

| 设备/ABI | 单应用堆上限（经验值） |
|---|---|
| 32 位（armeabi-v7a） | 约 256–512 MB |
| 64 位（arm64-v8a）常规 | 约 512 MB – 1 GB |
| 64 位 + `largeHeap` | 约 1.5–2 GB（低端机仍可能被杀） |

**判断：中低端 Android 设备上，这张 531 MB 的峰值极可能触发 OOM 被系统杀掉。**
这不是"架构崩"，是**内存模型不适配移动端**。

**修法（理论上的必要改动，本机无法验证）**：
1. 让 `flutter_onnxruntime` 直接返回 `Float32List`（查它的 API 是否支持二进制通道）
2. 或缩小 rec 输出：减小 `_recBatch`（6 → 2/1），T 随批内最大 aspect 下降
3. 或改成分块解码：拿到张量后分批转 Float32，避免同时持有两份
4. 输入侧先降采样：21.5 MP 图在移动端直接解码就要 61.5 + 82 MB

### 2.2 【直接失败】PDF 隐形文字层是 Windows 专用

`flutter_ocr/lib/pdf/pdfium_ffi.dart`：

```dart
const String kPdfiumLibraryFileName = 'pdfium.dll';       // ← 硬编码 .dll
...
final bd = ByteData.sublistView(bytes);
final pe = bd.getUint32(0x3C, Endian.little);              // ← 解析 PE 头取版本号
```

- Android 上动态库名是 **`libpdfium.so`**，`DynamicLibrary.open('pdfium.dll')` 必然失败
- 版本号解析走 **PE（Windows 可执行）头**，Android 是 ELF，这段逻辑没有意义

**行为**：抛 `PdfiumLoadException`（带完整尝试日志）。**是异常，不是崩溃**，
但如果调用方没有 catch（比如在 async gap 里），会表现为未捕获错误。

**结论：文字层模块在 Android 上不可用，必须换实现（pdfium 的 Android 版或别的 PDF 库）。**
这与 `docs/Android-OCR方案调研.md` 的结论一致——那里已标为「⚠️ 需换」。

### 2.3 【安全降级】手写识别

`flutter_ocr/lib/handwriting/ink_probe.dart`：

```dart
if (!Platform.isWindows) {
  return ...;   // 返回不支持
}
```

**有守卫，Android 上安全返回"不支持"**，不会崩。
但功能上等于没有——Android 侧应改用 ML Kit Digital Ink（见 `docs/手写识别-交接给业务项目.md`）。

---

## 3. 还有两个"不崩但会让你踩坑"的点

### 3.1 `Platform.environment` 在 Android 上是空的

`onnx_ocr.dart` 里所有调参开关都读环境变量：

```dart
final v = int.tryParse(Platform.environment['DSH_CLS_BATCH'] ?? '');
capMaxSide && Platform.environment['DSH_OCR_NO_MAX_SIDE'] != '1';
```

Android 上 `Platform.environment` 基本为空 map，所以**所有 `DSH_*` 开关全部失效，静默走默认值**。

好消息是默认值恰好是对的：
- `DSH_OCR_NO_MAX_SIDE != '1'` → `null != '1'` → **true** → 封顶保持开启 ✅
- `DSH_CLS_BATCH` 解析失败 → 默认 32 ✅

**但你要调参时会发现怎么设都没用**——这是隐性的困惑来源，建议改成构造参数而非环境变量。

### 3.2 构造函数默认值在 Android 上不可用

```dart
OnnxOcr({ required this.modelsDir, this.loadFromAsset = false, ... })
```

默认 `loadFromAsset = false` → 走 `_rt.createSession(modelsDir + '/xxx.onnx')` 文件路径。
**Android 上模型在 APK assets 里，没有可写的 `modelsDir`**，这个默认值必然失败。

**集成时必须显式传 `loadFromAsset: true`。** 建议把默认值改成 `true`，或按平台自动判断。

---

## 4. 结论汇总与建议

| 模块 | Android ARM 上的表现 | 需要的改动 |
|---|---|---|
| OCR 引擎（算法） | ✅ 架构无关，不会崩 | 无 |
| OCR 引擎（内存） | ⚠️ **峰值 531 MB，中低端机极可能 OOM** | **必须**降峰值：分块解码 / 减小 rec batch / 输入降采样 |
| OCR 初始化 | ⚠️ 默认 `loadFromAsset=false` 会失败 | 显式传 `true` 或改默认值 |
| OCR 调参 | ⚠️ 环境变量失效，静默走默认 | 改成构造参数 |
| PDF 文字层 | ❌ `pdfium.dll` 硬编码，必然抛异常 | **必须**换 Android 版 pdfium 或别的 PDF 库 |
| 手写识别 | ✅ 有守卫，安全返回不支持 | 改用 ML Kit Digital Ink |

**最该先做的一件事：把 rec 输出张量的内存峰值降下来。**
Windows 上 1.5 GB 是"能用但占得多"，Android 上同样代码是"直接被系统杀"。
这是同一份代码在桌面/移动之间最本质的差异。

---

## 5. 这次验证的边界（诚实说明）

- **没有 Android 设备/模拟器**，以上全部是读代码 + 平台假设核对 + 内存定量计算
- 内存上限的数字取自 Android 平台的**通用经验值**，具体机型差异很大
- 「ARM 上 ORT 浮点差异导致 CTC 结果不同」是**推测**，无法在本机验证
- 未验证：`flutter_onnxruntime` 的 Android 原生库在 arm64 上是否与 x86 行为一致（需真机）
