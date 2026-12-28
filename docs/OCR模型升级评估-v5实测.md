# PP-OCRv5 升级评估 · 实测结果：**不要换**

日期：2026-10-21 ｜ 结论：**v5（第三方 ONNX 转换版）在本书上比 v4 差，已回退**

---

## 0. 一句话

按官方论文，PP-OCRv5 加权平均准确率从 53.0% 升到 80.1%，且 **v5 mobile 只比 v4 mobile 大 5.5 MB**。
实测换上去后：**速度略快，但系统性丢字，识别质量反而下降**。已回退 v4。

---

## 1. 当前基线（勿改）

| 项 | 值 |
|---|---|
| OCR 引擎 | RapidOCR 1.4.4（Python 参考）/ 自写 Dart 实现 |
| 模型档位 | **PP-OCRv4 mobile** |
| det | `ch_PP-OCRv4_det_infer.onnx` 4.53 MB |
| rec | `ch_PP-OCRv4_rec_infer.onnx` 10.35 MB |
| cls | `ch_ppocr_mobile_v2.0_cls_infer.onnx` 0.56 MB |
| 字典 | `ppocrv4_dict.txt` 6,623 行 / 32,873 B |
| rec 输出 | `[n, T, 6625]` |
| 执行设备 | **CPU only**（providers = [Azure, CPU]，use_cuda=false、use_dml=false） |

⚠️ **Android 侧必须与上面完全一致。** 模型文件、字典、词表维度三者绑定，改一个不改另一个会静默出错。

---

## 2. v5 实测数据

下载源：`huggingface.co/ilaylow/PP_OCRv5_mobile_onnx`（第三方转换）+ 官方 `ppocrv5_dict.txt`

| 项 | v4 | v5 | 差 |
|---|---|---|---|
| det 体积 | 4.53 MB | 4.60 MB | +0.07 |
| rec 体积 | 10.35 MB | 15.80 MB | **+5.45** |
| 字典 | 6,623 行 | **18,383 行** | ×2.78 |
| rec 输出维度 | 6,625 | **18,385** | ×2.78 |
| rec 张量元素（T=320） | 12.7 M（49 MB） | **35.3 M（135 MB）** | ×2.78 |

**接口完全兼容**（不需要改代码）：v5 det `IN [N,3,H,W] → OUT [N,1,H',W']`；
v5 rec `IN [N,3,48,W] → OUT [N,T,18385]`。我们的代码动态读 `shape[2]` 与字典长度。

### 2.1 速度（同一批页面，Windows CPU）

| 页面 | v4 | v5 | 差 |
|---|---|---|---|
| p0（稀疏） | 1,639 ms | 1,576 ms | −63 |
| **p5（密集）** | 6,386 ms | **5,672 ms** | **−714** |
| p150（中等） | 2,929 ms | 3,045 ms | +116 |

密集页更快，因为 `rec_infer` 从 4,362 → 2,900 ms。
但 `rec-transfer`（平台通道编组）从 ~394 → **1,328 ms**，印证 2.78 倍张量的代价。

### 2.2 识别质量（决定性）—— v5 更差

同一页 p5 逐行对比：

| v4 | v5 | v5 丢了什么 |
|---|---|---|
| 每个**学生**来说也是难得的…就是**一次**实践过程，让**学生**体会 | 每个**学**来说…就是**次**实践过程，让**学**体会 | 生、一、生 |
| 如何建**立一门**科学…**那些乍一**看似 | 如何建**门**科学…**那些**看似 | 立、一、门、乍一 |
| 可以培养**学生**创新的**能力** | 可以培养**学**创新的**能** | 生、力 |
| 他们会**在各自**的**工作**中提出**自己**的理论 | 他们会**在各**的**作**中提出**的**理论 | 在、自、工、自、己 |

**量化**：v4 每行与 v5 最相似行的相似度 **mean 0.953 / median 0.957**，**10% 的行 < 0.9**。
是系统性丢字，不是偶发。

---

## 3. 判断：不换

1. **质量回退** —— 丢字会让文字层检索直接失效（搜「学生」搜不到）
2. **速度收益不稳定** —— 密集页快 714 ms，中等页慢 116 ms
3. **内存代价** —— rec 张量 2.78 倍（49→135 MB 裸数据），Android 风险更高
4. **来源存疑** —— 该 ONNX 是第三方转换，未与官方权重对齐验证

---

## 4. 将来若要重试 v5，必须按此流程

1. 从 PaddlePaddle 官方下载 `PP-OCRv5_mobile_det/rec` 的 **Paddle 权重**
2. 用官方 `paddle2onnx` **自己转换**（不要用第三方 ONNX）
3. 核对：rec 输出维度必须 = 字典行数 + 2
4. 用 p5 做 A/B：**逐行相似度必须 > 0.99** 才算合格（当前 v5 是 0.953）
5. 同时测 `rec-transfer` 是否可接受（v5 实测 1,328 ms）
6. 通过后再改 `flutter_ocr/assets/models/` 与 `ocr_test` 镜像，**并同步 Android**

---

## 5. GPU 结论（一并记录）

`onnxruntime` 只有 `AzureExecutionProvider` + `CPUExecutionProvider`，**没有 CUDA / DirectML / TensorRT**。
用户要求保持适配性 → **CPU 是正确选择**，不改。

若将来要 GPU：`onnxruntime-directml`（任何 DX12 卡）或 `onnxruntime-gpu`（NVIDIA），
并需改 `flutter_onnxruntime` 的原生库打包，属独立工程。

---

## 6. 产物与回退

- v5 模型与字典：`G:\OCRPDF\.tmp\v5\`（det 4.60 MB / rec 15.80 MB / dict 18,383 行）
- v4 备份：`G:\OCRPDF\.tmp\v5\v4_models_backup\`
- 对比文本：`G:\OCRPDF\.tmp\v5\cmp\v4.txt` / `v5.txt`
- **运行目录已恢复 v4**（`ocr_test/build/windows/x64/runner/Debug/models/` 大小已核对）
- `flutter_ocr/assets/models/` **全程未改动**
