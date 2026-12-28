# GPU 识别（DirectML）：做好了，怎么用，实测多少

日期：2026-12-05 ｜ 状态：**可用**

## 一、以前为什么「GPU 从来没成功过」

不是做不到，是**没人请求过**。

`onnx_ocr.dart` 建会话时只设了线程数和 arena，**一个 execution provider 都没传**。
插件里有 `DIRECT_ML` 分支（`flutter_onnxruntime_plugin.cpp:554`），但只有 Dart 侧
明确请求 `OrtProvider.DIRECT_ML` 时才会挂上。所以每次跑的都是 CPU。

## 二、怎么用

```dart
// 构造时给，或设环境变量 DSH_OCR_GPU=1
final ocr = OnnxOcr(useGpu: true);
await ocr.init();
ocr.availableProviders;  // 本机实际有哪些 provider
ocr.usingGpu;            // 本轮是不是真用上了 GPU
```

**只加速 det / cls / rec 三个模型。版面模型 `pp_doclayout_s` 恒走 CPU** ——
实测它在 DirectML 上结果不一致（同一输入：CPU 5 个框 vs DML 6 个框，坐标最大差 770）。

**不做「建失败再退回 CPU」的重试**：`createSessionFromAsset` 会先把 asset 拷到
临时目录，重试会撞同一个路径（实测 `PathAccessException` errno 5）。改成先用
`getAvailableProviders()` 探测，provider 列表 `[DIRECT_ML, CPU]` 由 ORT 自己按序回退。

## 三、实测（真实应用，imageocr 入口，两页，各取两次最快值）

| 页 | CPU | GPU | 加速 | 文字 |
|---|---|---|---|---|
| F1（中文单栏）| 4804 ms | **3717 ms** | 1.29× | **完全相同** |
| S1（中文双栏）| 5178 ms | **4291 ms** | 1.21× | **完全相同** |

**关于「冷启动」：我先前说「DirectML 首次要编译管线，会很慢」—— 那个结论不成立。**

唯一一次 35926 ms 不可复现。连续跑 5 次同一页（GPU 开）：

```
第1次 5535 ms   第2次 4418 ms   第3次 4585 ms   第4次 4189 ms   第5次 4285 ms
```

**第一次和后面没有差别。** 那次 35.9s 是机器上有别的负载（当时在并行构建），
不是着色器编译。DirectML 确实会为首见的算子编译管线状态，但**没有可复现的惩罚**，
也不需要我们做任何持久化 —— 进程外没有我们要管的缓存。

## 四、独立基准（onnxruntime C API，绕开 Flutter，各 5 次平均）

| 模型 | CPU | DirectML | 加速 | 输出与 CPU 差异 |
|---|---|---|---|---|
| det（PP-OCRv6_det_small）| 110.8 ms | **8.2 ms** | 13.5× | 最大 1e-5（等价）|
| rec（ppocrv6_small_rec）| 20.0 ms | **14.2 ms** | 1.4× | 最大 2e-5（等价）|
| cls（mobile v2.0）| 13.8 ms | **5.0 ms** | 2.8× | 最大 1.2e-4（等价）|
| layout（pp_doclayout_s）| 25.1 ms | 21.5 ms | 0.86× | **不一致，禁用** |

测试程序在 `.tmp/dmltest/`（C++ + MSVC，未提交）。

## 五、已知问题（本次未修，超出 GPU 范围）

`_loadCharsFromAsset` 硬编码了 `ppocrv4_dict.txt`，而 `kRecModelFiles[v6Small].dict`
是 `ppocrv6_small_dict.txt`。所以 **assets 模式（不给 modelsDir）加载字典必然失败**，
报「OCR 模型资源找不到：ppocrv4_dict.txt」。桌面默认走文件模式所以没暴露；
`TOC_APP_AUTO=imageocr` 不给 `TOC_APP_MODELS` 时会踩到。

## 三补. 为什么离线基准 13.5×，应用里只有 1.2-1.3×

真实分阶段耗时（F1 页，同一台机器，`TOC_OCR_STAGES=1`）：

```
            CPU                    GPU
det-infer    363 ms                158 ms     2.3x
rec-infer   2408 ms                623 ms     3.9x
rec-transfer 1019 ms               965 ms     基本不变（数据搬运）
ctc          243 ms                171 ms
cls           46 ms                102 ms     反而更慢（小张量过 GPU 有固定开销）
---
阶段合计     4257 ms               2181 ms
总耗时       6659 ms               4156 ms
```

**关键在于「阶段合计」和「总耗时」差了大约 2000-2400 ms，这部分 GPU 碰不到**：
图片解码、RGB 转换、span 组装等都在推理之外。它占了整页时间的三成多，
所以推理再快 4 倍，整体也只能快 1.6 倍。

**这才是「为什么基准很快、实际没那么快」的答案**：基准只量推理，应用量的是整页。

要继续压缩，下一步不是换 provider，是**减少 rec-transfer 和推理之外的开销**。

## 七、原生 argmax：把 530 MB 传输干掉

### 问题

字典 `ppocrv6_small_dict.txt` 有 **18,708 行**，所以 rec 模型每个时间步输出
**18,710 类**概率。一次 `6x180x18710` 的输出是 **77 MB**。

```
[rec] shape=6x180x18710  elems=20206800  MB=77.1
[rec] shape=6x174x18710  elems=19533240  MB=74.5
...
一页 7 次调用，累计 530 MB，传输合计 1186 ms
```

**为了拿 6x180 个答案，搬了 77 MB。**

### 做法

在原生侧（`tensor_manager.cc`）加两个方法：

| 方法 | 作用 | 数据量 |
|---|---|---|
| `getTensorReduced` | 沿最后一维 argmax，返回最优类索引 / 最优值 / 空格类概率 | 3 × n×t 个标量 |
| `getTensorGather` | 按元素下标批量取值（evidence 的「全角候选」概率）| 几十个 |

Dart 侧 `OrtValue.asReduced()` / `gather()` 调用它们；**平台没实现就抛
`UnimplementedError`，调用方回退到全量张量，结果逐位一致** —— 只有速度不同。
所以 Android/iOS/macOS/Linux 不受影响，可移植性由这个 fallback 保证。

### 实测（F1/S1 两页，文字逐字节相同）

| | 改之前 | 改之后 |
|---|---|---|
| CPU OCR | 3719 ms | **2378 ms** |
| GPU OCR | 2140 ms | **1057 ms** |
| GPU / CPU | 1.74× | **2.25×** |
| rec-transfer | 928-985 ms | **0**（换成 rec-reduce 114 ms）|

**rec-reduce 的 114 ms 是原生遍历 2000 万个 float 的代价**（77 MB 内存带宽），
比搬 77 MB 到 Dart 便宜一个数量级。
