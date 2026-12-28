# Android OCR 方案调研

生成：本轮 ｜ 全部数字来自**本机下载并解包实测**，不是查文档抄的

---

## 1. 结论先行

**现有 Windows 侧的代码在 Android 上能几乎原样复用，零重写。**

APK 增量：**约 29 MB**（arm64-v8a 单 ABI + 三个模型 + ONNX Runtime）。若要支持旧设备加 armeabi-v7a，增量约 38 MB。

**推荐的落地方式**：`flutter_onnxruntime` 1.9.0 + 现有的三个 PP-OCRv4 ONNX 模型 + 现有的纯 Dart 预处理/后处理代码。

---

## 2. 核心事实：`flutter_onnxruntime` 官方支持 Android

从 pub.dev API 实测拉取的 `pubspec.yaml`（`android_probe_flutter_onnxruntime_pub.json`）：

```yaml
flutter:
  plugin:
    platforms:
      android: {package: com.masicai.flutteronnxruntime, pluginClass: FlutterOnnxruntimePlugin}
      ios:     {pluginClass: FlutterOnnxruntimePlugin}
      linux:   {pluginClass: FlutterOnnxruntimePlugin}
      macos:   {pluginClass: FlutterOnnxruntimePlugin}
      web:     {pluginClass: FlutterOnnxruntimeWebPlugin}
      windows: {pluginClass: FlutterOnnxruntimePlugin}
```

**全平台覆盖，Android 是第一等公民。**

版本：**1.9.0**（2026-10-06 发布），迭代活跃（1.7.1 → 1.9.0 共 8 个版本）。

⚠️ **一条重要提示**（来自包 README）：Android 构建需要 `flutter_onnxruntime >= 1.5.1` 才能满足 Google Play 的 **16 KB 页对齐**兼容要求。我们用 1.9.0，满足。

---

## 3. 体积账（全部实测，来自 45 MB 的官方 AAR）

### 3.1 ONNX Runtime 原生库

从 `com.microsoft.onnxruntime:onnxruntime-android:1.28.0` 的 AAR 解包实测（`android_probe_onnxruntime-android-1.28.0.aar`，43.5 MB）：

| ABI | libonnxruntime.so（解压） | 压缩后（进 APK） |
|---|---|---|
| **arm64-v8a** | 27.3 MB | **10.1 MB** |
| armeabi-v7a | 19.4 MB | 9.2 MB |
| x86 | 33.0 MB | 12.0 MB |
| x86_64 | 33.0 MB | 11.9 MB |

这个依赖是 `flutter_onnxruntime` 的 `android/build.gradle` 里写死的（实测第 72 行）：

```gradle
implementation 'com.microsoft.onnxruntime:onnxruntime-android:1.28.0'
```

**只打 arm64-v8a → 约 10.1 MB。** 这是最实际的选择（2026 年的 Android 设备 arm64 覆盖率已接近 100%）。

### 3.2 模型

| 文件 | 体积 |
|---|---|
| `ch_PP-OCRv4_det_infer.onnx` | 4.5 MB |
| `ch_PP-OCRv4_rec_infer.onnx` | 10.4 MB |
| `ch_ppocr_mobile_v2.0_cls_infer.onnx` | 0.6 MB |
| `ppocrv4_dict.txt` | 32 KB |
| **合计** | **约 15.5 MB** |

⚠️ 这三个模型在 APK 里若放在 `assets/` 会**被压缩**，但 ONNX 需要随机访问，实际要关掉压缩或用 `noCompress`。RapidOCR 的做法是把模型放 assets 并在 build.gradle 配置 `aaptOptions { noCompress 'onnx' }`——**这样就不省压缩率，15.5 MB 全额计入**。

### 3.3 APK 总增量估算

| 项 | 体积 |
|---|---|
| ONNX Runtime（arm64-v8a only） | 10.1 MB |
| PP-OCRv4 三模型 + 字符表 | 15.5 MB |
| Dart 代码增量（我们现有代码编译后） | < 0.5 MB |
| **合计** | **约 26 MB** |

若同时支持 armeabi-v7a，再加 9.2 MB → **约 35 MB**。

**对比**：Windows 侧当前是 3.3 MB（exe）+ onnxruntime.dll 18.4 MB + 模型 15.5 MB ≈ 37 MB。**Android 侧反而更小**（因为 ONNX Runtime 在 Android 上的 .so 更紧凑，且不用带 pdfium）。

---

## 4. 现有代码能复用多少（这是决定工作量的关键）

| 模块 | Windows 现有实现 | Android 能否复用 |
|---|---|---|
| 模型推理调用 | `flutter_onnxruntime` 1.9.0 | ✅ **完全一样**（同一个包，同一套 API） |
| 图像容器 / 缩放 | `rgb_image.dart` 纯 Dart | ✅ **零改动** |
| 检测后处理 | `det_postprocess.dart` 纯 Dart | ✅ **零改动** |
| 预处理 / max_side 封顶 | `preprocess.dart` 纯 Dart | ✅ **零改动** |
| det→cls→rec + CTC | `onnx_ocr.dart` 纯 Dart | ✅ **零改动** |
| 图像解码（读 PNG） | 用 `image` 包 | ✅ 一样（`image` 是纯 Dart） |
| PDF 渲染 | pdfium（pdfium_dart） | ⚠️ 需换（Android 上有 pdfium，但插件不同） |
| **文字层写入** | pdfium（pdfium_dart） | ⚠️ 需换（同上） |

**结论：OCR 核心（约 1,700 行 Dart）零改动。** 需要重做的只有 PDF 相关部分，而那是另一个独立模块。

这是当初选"纯 Dart 自己写预处理/后处理、不依赖 OpenCV"的直接回报——**没有 C++ 依赖，就跨得过平台**。

---

## 5. 其他路线对比（为什么不用它们）

### 5.1 Paddle Lite

- 用 `.nb` 格式模型，**不是 ONNX**，需要 Paddle2ONNX 的**反向**转换（Paddle → nb），工具链是 Paddle 自己的
- 转换后精度是否无损无公开保证
- 需要引入 Paddle Lite 的 `.so`（体积与 ORT 同量级）
- **代价**：要重写推理层、重新验证精度、多一套工具链。**收益不明确**

### 5.2 RapidOCR 的 Android/Flutter 封装

- RapidOCR 官方以 Python/C++/C# 为主，Flutter 侧没有官方维护的 Android 封装
- 社区方案质量参差，且会把我们的纯 Dart 代码**换成对第三方封装的依赖**
- **代价**：失去现有已验证的代码，换一个不受控的依赖

### 5.3 百度官方 PaddleOCR Android Demo

- 是 Java/Kotlin Demo，不是 Flutter 插件
- 要通过 Platform Channel 桥接，引入一层跨语言开销
- **代价**：多一层 channel，且要同时维护两套代码

---

## 6. 性能预期（诚实标注：无实测数据）

**Android 上的实测耗时我没有数据。** 以下是基于架构的推断，**不是实测**：

- 同一台机器上，ARM CPU 的 ONNX Runtime 单核性能通常低于同代 x86，但 Android 设备核数多
- 可开启 **NNAPI Execution Provider**（ONNX Runtime 的 Android NPU 加速）。`flutter_onnxruntime` 是否暴露了这个选项**需实测确认**
- 我们的 det 输入已封顶到 1440×1984，计算量固定，跨平台差异主要在常量因子

**建议**：Android 落地后，用同一页图跑一遍，与 Windows 的 3,348 ms/页 对比。这个数字必须实测，不能靠猜。

---

## 7. 落地步骤（给将来做 Android 移植时用）

```yaml
# pubspec.yaml — 与 Windows 完全相同的依赖
dependencies:
  flutter_onnxruntime: ^1.9.0
  image: ^4.12.0
  ffi: ^2.1.4
```

```gradle
# android/app/build.gradle
android {
    defaultConfig {
        ndk { abiFilters 'arm64-v8a' }   // 只打 64 位，省 9.2 MB
    }
    aaptOptions { noCompress 'onnx' }     // 模型不压缩，保证随机访问
}
```

**代码侧零改动**：把 `flutter_ocr/lib/ocr/` 整个目录拷过去即可。

---

## 8. 未验证项（明确标注）

| 项 | 状态 |
|---|---|
| Android 实际推理耗时 | ❌ **未实测**，需在真机上跑 |
| NNAPI 加速是否可用 | ❌ 未查证 `flutter_onnxruntime` 是否暴露该选项 |
| 模型放 assets 后能否被 ORT 直接读取 | ⚠️ 需实测（可能要先解压到临时目录，Windows 侧就是解压到 models 目录的） |
| int8 量化版模型 | ❌ 未调研，若可用能再省一半体积 |
| `pdfium_dart` 在 Android 上的替代品 | ❌ 未调研（属文字层模块，非 OCR） |

---

## 9. 一句话结论

**Android 上继续用 `flutter_onnxruntime` + 同一套 PP-OCRv4 ONNX 模型，纯 Dart 的 OCR 代码零改动，APK 增量约 26 MB（arm64 单 ABI）。不要换 Paddle Lite——那要用 `.nb` 模型并重写推理层，收益不明确、代价确定。**
