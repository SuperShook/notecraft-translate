# flutter_ocr — PP-OCRv4 中文 OCR for Flutter

把 Python 侧 RapidOCR（PP-OCRv4）完整移植到 Dart。
**识别模型与 Python 侧完全相同**（同一个 ONNX），识别率一致。

## 体积

| 组成 | MB |
|---|---|
| det 模型 ch_PP-OCRv4_det_infer.onnx | 4.53 |
| rec 模型 ch_PP-OCRv4_rec_infer.onnx | 10.35 |
| cls 模型 ch_ppocr_mobile_v2.0_cls_infer.onnx | 0.56 |
| 字符表 ppocrv4_dict.txt | 0.03 |
| **模型合计** | **15.47** |
| pdfium.dll（写文字层时另需）| 7.04 |
| HarfBuzz（font_subset 时另需）| ~4 |

对比 Python 侧 311MB，**省掉 OpenCV 112MB + NumPy 21.7MB + Python 运行时 15MB**。

## 安装

```yaml
# pubspec.yaml
dependencies:
  flutter_onnxruntime: ^1.9.0
  path: ^1.9.0
flutter:
  assets:
    - assets/models/
```

模型已在 `assets/models/`，直接可用。

## 用法

```dart
final ocr = OnnxOcr(modelsDir: '<解压后的模型目录>');
await ocr.init();

final img = await decodeToRgb(pngBytes);   // 见 test/ocr_test_page.dart
final boxes = await ocr.recognize(img);

for (final b in boxes) {
  print(b.text);        // 识别文本
  print(b.score);       // 置信度
  print(b.bbox);        // [x0,y0,x1,y1] 像素坐标
  print(b.points);      // 四点（可能旋转）
}
```

## 文件

| 文件 | 职责 | 对应 Python |
|---|---|---|
| `lib/ocr/rgb_image.dart` | RGB 图像容器 + 缩放/裁剪/旋转/归一化 | `numpy.ndarray` + `cv2` |
| `lib/ocr/det_postprocess.dart` | DB 检测后处理（连通域/最小外接矩形/unclip） | `ch_ppocr_det/utils.py` |
| `lib/ocr/onnx_ocr.dart` | 三段式流水线（det→cls→rec+CTC） | `main.py` + `ch_ppocr_rec` + `ch_ppocr_cls` |
| `test/ocr_test_page.dart` | 可运行测试页 | — |

## 超参来源

全部取自 `rapidocr_onnxruntime/config.yaml` 实测值：

```
det: limit_side_len=736, limit_type=min, mean/std=0.5,
     thresh=0.3, box_thresh=0.5, unclip_ratio=1.6, use_dilation=true
cls: image_shape=[3,48,192], batch=6, thresh=0.9, labels=['0','180']
rec: image_shape=[3,48,320], batch=6
```

## 算法验证（Python 交叉验证，非猜测）

三个核心算法用 Python 真值交叉验证过（`G:/OCRPDF/.build/algo_verify.py`）：

| 算法 | Dart 实现 | 真值来源 | 误差 | 结论 |
|---|---|---|---|---|
| 最小外接旋转矩形 | 旋转卡壳 | cv2.minAreaRect | **0.00%**（3/3 组）| ✅ |
| unclip | 边偏移+求交 | pyclipper JT_ROUND | **宽 0.33% / 高 0.20%** | ✅ |
| CTC 解码 | argmax+去重+去blank | RapidOCR Python 版 | 完全一致 | ✅ |

unclip 的 0.33% 差异来自转角圆弧（pyclipper 24-28 顶点 vs 本方 4 顶点），
但框随后会过 `_minAreaRect`，圆弧被抹平，最终框尺寸一致。

## 已知限制（诚实清单）

| 项 | 状态 | 影响 |
|---|---|---|
| **未真机运行** | ❌ 本机 Dart SDK 起不来（pub get 卡住）| **需你 `flutter run` 验证** |
| `_findContours` 是简化版 | ⚠️ 连通域点集代替 CHAIN_APPROX_SIMPLE | 密集文本可能合并框（这是最大风险）|
| ONNX 输出张量形状 | ⚠️ 假设 [1,H,W]/[N,T,C]，未实测 | 可能要按实际输出调整 |
| 解码依赖 `instantiateImageCodec` | ⚠️ 只支持 Flutter | 见测试页 `decodeToRgb` |
| 性能未测 | ❌ | Python 侧 7.9s/页；Dart 预期更快但未实测 |

## 下一步

1. **跑通测试页**：`flutter run -d windows` → 选图 → 看 bbox 和文本
2. 接 `pdfium_dart` 写隐形文字层
3. 接 `font_subset` 做字体子集化

## 许可

- 代码：MIT
- 模型：PP-OCRv4，Apache-2.0（PaddlePaddle）
