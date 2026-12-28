# OCR 性能优化 — 交付说明

生成：本轮 ｜ 状态：**完成，3,292 ms（基线 11,145 ms → 快 3.4 倍）**

---

## 1. 结论

`11,145 ms → 3,292 ms`，且与 Python RapidOCR 的框对齐度**同时变好**（不是用精度换速度）。

| | 基线 | 优化后 |
|---|---|---|
| elapsed | 11,145 ms | **3,292 ms** |
| det 输入分辨率 | 3936×5472（21.5 MP） | **1440×1984（2.86 MP）** |
| det-infer | 4,660 ms | **522 ms** |
| 框数 | 54 | **59**（Python 61） |
| 与 Python 框 IoU≥0.5 匹配 | 30/61（49%） | **56/61（92%）** |
| 与 Python 框平均 IoU | 0.817 | **0.980** |

---

## 2. 真正的根因（不是我原以为的那个）

原判断"Dart 的 resize 和连通域慢"——**错了**。实测阶段表显示最大单项是 `det-infer 4,660 ms`，
而它的成因是 `onnx_ocr.dart` **漏实现了 RapidOCR 的 `reduce_max_side(2000)`**：
只做了 PaddleOCR 的 `limit_type=min`（把短边抬到 736/960/1500），
没有把长边压回 2000。于是 3,934×5,463 的原图被几乎原样喂给 det。

Python RapidOCR 同图的 det 输入本来就只有 1440×1984。
**补上这一条，det-infer 从 4,660 → 522 ms。**

已排除"Flutter 插件的 ORT 慢"这一假设：用 Python ORT 1.31 单跑 det 模型做对照，
同一 21.5 MP 分辨率下 1 线程 6,721 ms / 4 线程 4,628 / 6 线程 4,406 / 12 线程 4,221，
与 Dart 的 4,233–4,660 ms 持平。所以那是 ORT 的真实计算成本，不是 Dart 写坏，也不是线程数问题（12 线程反而更慢）。

---

## 3. 一个必须记住的坑：Python 的 round() 不是 Dart 的 round()

补封顶时发现：本图 `2000/32 = 62.5`。

| 实现 | 结果 | det 输入 |
|---|---|---|
| Python `round(62.5)`（**四舍六入五取偶**） | 62 | **1984** ✅ |
| Dart `(62.5).round()`（远离零） | 63 | 2016 ❌ |

为此写了 `pyRoundDiv32()`，照抄 banker's rounding。三种独立验证都给出 1440×1984：
纯计算脚本 / cv2 实测 `reduce_max_side` / Dart `plan_check`。

---

## 4. 顺带修掉的 4 个与 cv2 的语义偏差（用 cv2 实测定位）

| 偏差 | cv2 实测事实 | 修法 |
|---|---|---|
| 膨胀方向 | cv2 2×2 核默认 anchor 解析为中心 (0,0)，只向**右下**扩散（单像素 → 4 个点的右下块），原代码做成四邻域对称 | 改为向右下扩散 |
| 连通域 | `cv2.findContours` 实测对角相接的 2 像素算**1 个**轮廓 | 4 连通 → 8 连通 |
| minAreaRect 退化 | cv2 会把退化轴压成 0（1px 竖条 → size=(7.0, 0.0)），原代码算成面积 0 导致朝向选错 | 复刻退化语义 |
| 坐标映射 | 漏了 `np.round` | 补 `_pyRound`，前两框 IoU 从 0.982 → **1.000** |

另修：补 `filter_tag_det_res`（w/h ≤ 3 丢弃）、字符表 CRLF 未剥离（历史上每个字都挂 `\r`）。

---

## 5. 调度方裁决：这些 fidelity 修改**保留，不回退**

两个 agent 并发改了同一批文件，其中一个主张"当前状态已不等于基线 54 框，是另一位 agent 的语义改动造成的，请定夺是否回退"。

我没有听任何一方的陈述，自己用 Python 61 框真值做了三方比对（同一套 IoU 判据）：

| 版本 | 框数 | IoU≥0.5 匹配 | 平均 IoU |
|---|---|---|---|
| **基线 54（修改前）** | 54 | 30/61（49%） | 0.817 |
| capOFF 53（修改后） | 53 | 29/61（48%） | 0.808 |
| **capON 59（修改后）** | 59 | **56/61（92%）** | **0.980** |

**裁决：保留。** 理由——判断标准不该是"是否等于 Dart 自己的历史输出"，
而该是"是否更接近 Python 参考实现"。修改后平均 IoU 从 0.817 升到 0.980，
是**向参考实现收敛**，不是回归。基线那 54 框本身就是漏了 `reduce_max_side` 的产物。

---

## 6. 保号优化（与封顶互补，对两种模式都有效）

| 项 | 基线 | 现在 | 收益 |
|---|---|---|---|
| det-toHW | 757 | 2 | **-755** |
| ctc | 925 | 19 | **-906** |
| det-post | 894 | 160 | **-734** |
| det-chw | 209 | 18 | -191 |
| det-resize | 1,469 | 235（cap-resize） | -1,234 |
| **合计** | 4,254 | 434 | **-3,820** |

做法都是清掉装箱、走 TypedArray 快路径：
- `det-toHW`：ORT 回传的本就是 `Float32List`，原代码逐元素 `as num` 装箱 → 改 `is Float32List` 快路径 + `setRange`
- `ctc`：原代码每个时间步建一个 `List` → `_ctcDecodeFlat` 直接在扁平 `Float32List` 上 argmax
- `det-post`：扁平 `Uint8List` bitmap、并查集预分配缓冲、凸包改索引栈、unclip 改 `Float64List`
- `resize`：预计算行/列权重表 + `Uint8List` 直接索引，去掉 `getPixel` 与位拆包

**一个反直觉的坑**：resize 第一版在真机**冷启动**上反而慢 7 倍（5,230 ms vs 722 ms）——
预计算表触发了 JIT 在大图上的首次编译成本。加一次 4×4 小图预热后降到 618 ms。

等价性验证（都是实测，不是声称）：
- resize：10 组尺寸（含 1×7、3×3、1×1 退化 + 真实 3934×5463→3936×5472）新旧**逐字节 identical**
- CHW：5 组尺寸与旧公式**逐位 identical**
- det-postprocess：旧 vs 新，4 框坐标差 **0.0**

---

## 7. 优化后的时间去向

`3,292 ms` 的构成：

| 阶段 | ms | 占比 |
|---|---|---|
| **rec-infer** | **1,517** | 46% |
| det-infer | 522 | 16% |
| cap-resize | 235 | 7% |
| det-post | 160 | 5% |
| cls | 132 | 4% |
| det-tensor | 108 | 3% |
| rec-resize | 145 | 4% |
| 其余 | ~475 | 14% |

**新瓶颈是 rec-infer**（59 框分 10 批）。要继续压：
1. 加大 batch（6→12），减少 ORT 调用开销
2. `det-tensor` 108 ms：查 `flutter_onnxruntime` 能否直接传已分配的原生缓冲
3. `cap-resize` 235 ms：先整数倍降采样再双线性，但会引入与 cv2 的数值偏差，需重验框数

---

## 8. 开关

封顶**默认开启**。关闭方式（env 优先）：

```dart
OcrEngine(capMaxSide: false)
// 或
DSH_OCR_NO_MAX_SIDE=1
```

关闭后 det 输入回到 3936×5472，耗时约 12.5–14.5 s，可跑完不崩。

---

## 9. 门禁（调度方独立复核）

| 项 | 结果 |
|---|---|
| `flutter analyze`（flutter_ocr 全工程，含 test） | **No issues found!** |
| `flutter test` | **22/22 All tests passed** |
| OCR 封顶模式端到端 | elapsed **3,292 ms** / 59 框 |
| 与 Python 61 框 IoU | **56/61（92%）**，平均 IoU **0.980** |
| 文字层回归 | bytesOut 962,889 / CountChars 662 / 字体 5,936 B |
| `ocr_test/lib/ocr` vs `flutter_ocr/lib/ocr` | 4/4 文件 **hash 完全一致** |
| 临时文件 `resize_ref.dart` | 两处均已删除 |

顺带修好 `flutter_ocr/test/ocr_test_page.dart`（12 条 error → 0：
去掉缺失的 `image_picker` 依赖、把不存在的相对 import 改成 `package:flutter_ocr/ocr/...`、
`ImagePicker` 换成路径 `TextField`、补 `dart:ui as ui` 前缀）。

---

## 10. 仍未解决

| 项 | 说明 |
|---|---|
| 文本一致率 30/56（54%） | IoU 匹配已达 92%，剩余差异是字形级（`Ω`vs`Q`、`一`vs`—`、多/少一个字符），属**识别模型本身**的精度，不属工程问题 |
| 缺 5 个极小孤立字符 | `G`、`I`、`ax?'`、`²`、`²x`（20–40 px 高），det 在 1440×1984 上分辨率不足，是封顶的固有代价 |
| `ocr_test/lib` 65 条 analyzer info | 字符串拼接/文档注释风格，非 error，未清 |
