# 图片 OCR 钩子（无 GUI）

给外部项目（如笔记软件）调用的最小接口：**图片路径进，纯文字出**。
零 API 成本、零新增依赖（模型已在包内）。

## 接口

```dart
import 'package:flutter_ocr/ocr/image_ocr_hook.dart';

// 单张
final r = await recognizeImageToText(
  '/path/to/shot.png',
  modelsDir: '/path/to/assets/models',   // 或 null 走 Flutter assets
);
print(r.text);        // 纯文字，行间 \n
print(r.lines);       // 逐行，便于结构化
print('${r.width}x${r.height} scaled=${r.scaled} ${r.elapsedMs}ms');

// 批量（一次加载模型，多图复用会话）
final rs = await recognizeImagesToText(<String>[a, b, c], modelsDir: dir);
// 顺序一致；单张失败为 null，不中断其余
```

### 参数

| 参数 | 默认 | 说明 |
|---|---|---|
| `modelsDir` | null | 模型目录；null 时走 Flutter assets |
| `recModel` | `RecModel.v6Small` | rec 档位（v6 优于 v4） |
| `textScore` | 0.5 | 置信度门槛 |
| `maxSide` | **1000** | 长边上限，超了等比缩小；传 0 关闭 |
| `ortIntraThreads` | null | ORT 线程数 |

### 返回

```dart
class ImageOcrResult {
  String text;         // 纯文字，行间 \n
  List<String> lines;  // 逐行
  int width, height;   // 原图尺寸
  bool scaled;         // 是否缩放
  int elapsedMs;       // 耗时
}
```

### 异常

- 文件不存在 → `ArgumentError`
- 无法解码 → `FormatException`
- 模型加载失败 → `StateError`

## 为什么内建自适应缩放

实测（PP-OCRv6_small，笔记图片场景）：

| 尺寸 | 结果 |
|---|---|
| 1400×300（**不缩放**）| ❌ det 把一行切成两段且顺序颠倒，字符正确率 **56%** |
| 1400×300（**缩到 1000**）| ✅ 顺序正确，字符正确率 **100%** |
| 840×180 | ✅ 100% |
| 489×105（缩图+JPEG75）| ✅ 100% |

**结论**：大图反而更差，缩放是纯收益。`kAutoDownscaleMaxSide = 1000` 由此而来。

## 命令行入口（无 GUI，可用作外部进程调用）

```bash
TOC_APP_AUTO=imageocr \
TOC_APP_IMAGE_OCR=/path/to/shot.png \
TOC_APP_MODELS=<模型目录> \
./toc_app.exe
```

**stdout 只有纯文字**，诊断信息走 stderr：

```
$ ... ./toc_app.exe
机器学习模型的泛化能力取决于训练数据分布      ← stdout

$ ... 2>diag.txt
[imageocr] 1400x300 scaled=true lines=1 elapsed=1285ms   ← stderr
```

其他环境变量：
- `TOC_APP_OUT_TEXT=<path>`：把文字写文件而不是 stdout
- `TOC_APP_MAX_SIDE=<n>`：覆盖缩放阈值

退出码：0 成功，1 失败（stderr 有原因）。

## 实测数字（2026-11-14，PP-OCRv6_small）

| 场景 | 尺寸 | 缩放 | 字符正确率 | 耗时 |
|---|---|---|---|---|
| 中文正文 | 1400×300 | 是 | **100%** | 1285 ms |
| 中文缩图+JPEG75 | 489×105 | 否 | **100%** | 1391 ms |
| 英文正文 | 1400×300 | 是 | **100%** | 1602 ms |
| 中英混排+数字 | 840×180 | 否 | **100%** | 1293 ms |

## 与手写的关系

本钩子只做**印刷体**。手写内容：
- 矢量笔迹（笔记软件内实时书写）→ 用 `flutter_ocr/lib/handwriting/`（Windows Ink）
- 纸上的手写稿（扫描/拍照）→ 本钩子可用，实测字符正确率 96.8%（见 `fixtures/handwriting/`）

## 注意事项

1. **`flutter test` 里跑不了**：没有插件宿主，`createSession` 会抛 `MissingPluginException`。
   端到端验证必须用 exe（本文件上面的命令行方式）。
2. **必须先初始化 binding**：如果自己在 `main()` 里调，要先
   `WidgetsFlutterBinding.ensureInitialized()`，否则 MethodChannel 拿不到 messenger。
3. **模型体积 20.2MB**（v6_small rec）+ 4.5MB det + 0.6MB cls，随包分发。
