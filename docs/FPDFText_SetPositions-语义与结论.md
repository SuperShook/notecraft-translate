# FPDFText_SetPositions：完整语义与实测结论

日期：2026-11-27 ｜ 状态：**API 已完全打通，但目标数据不够，未接入产品**

## 一、为什么研究它

我们写文字层靠 Tm（整行矩阵）+ 字体 advance 累加推位置，所以字宽和字距是「均分」的，
真实排版里的不等字距无法表达。实测剩下的 7% 偏差（>1pt）里，主要就是「整行均分的中间误差」——
两端准、中间偏（同一行偏差 2.04 / 2.11 / **6.92** / 3.58，中间最大）。

`FPDFText_SetPositions` 是 pdfium 的实验 API，能逐字设定位置，理论上可以绕开 advance。

## 二、签名（反汇编确认，不是猜的）

```c
FPDF_BOOL FPDFText_SetPositions(
    FPDF_PAGEOBJECT text_object,   // 注意：不是 FPDF_TEXTPAGE
    const float*   abs_x,
    size_t         count);         // 必须 == 该 text object 的字符数 - 1
```

来源：`fpdfsdk/fpdf_edittext.cpp` 里有同族的 `FPDFText_SetCharcodes(FPDF_PAGEOBJECT, const uint32_t*, size_t)`；
`SetPositions` 的声明不在开源 pdfium 的公开头文件里，但导出符号存在。

**两个必踩的坑：**

| 我试的 | 错在哪 | 现象 |
|---|---|---|
| `(FPDF_TEXTPAGE, ...)` 5 个参数 | 第一个参数应是 PAGEOBJECT | access violation writing（指向自己的 buffer）|
| `count = 字符数` | 必须 `字符数 - 1` | 返回 0（静默失败）|

反汇编给出的校验：

```asm
mov rax, [rcx + 0x90]      ; rax = text object 的字符数
cmp rax, 2 / jb  fail       ; 少于 2 个字符直接失败
dec rax                     ; -1
cmp [rdx + 8], rax / jne fail   ; count 必须等于 字符数-1
```

## 三、语义（循环体反汇编，已完全读懂）

```asm
笔位置 = 0
for i in 0..count-1:
    笔位置 += 第 i+1 个字符的宽度     ; call 0x18005dd00
    笔位置 += 空格宽(非空格为 0)      ; 判断 [chars+i] == 0x20
    笔位置 += charSpace              ; font[+0x24]
    笔位置 -= abs_x[i]               ; 减去目标位置
    tj[i]  = 笔位置 / (FontSize/1000) ; 常量确认是 1000.0
    笔位置 = abs_x[i]                ; 累加器重置为目标
```

**所以 `abs_x[i]` 是「第 i+2 个字符的目标绝对 x」**（第 1 个由 text object 的 origin 决定，
这就是 `count = n-1` 的原因），内部自动换算成 TJ 位移数组。

`FontSize` 来自 `font[+0x20]`，`charSpace` 来自 `font[+0x24]`，`wordSpace` 来自 `font[+0x28]`。

## 四、我们的文字层结构（意外的好消息）

```
Tj  0
TJ  47        ← 已经是 TJ 形式
BT/ET/Tm/Tf/Tr 各 47

BT 1.1149 0 0 1 58.68 777.679 Tm /FXF1 11.534 Tf 3 Tr [<0001000200030001>] TJ ET
```

**结构前提满足**：我们的 TJ 数组是「单个字符串元素」，`SetPositions` 会往里插位移值。

## 五、实测：打通了，但变差

离线实验（Python + ctypes 直接调 DLL，改完 `FPDFPage_GenerateContent` + `FPDF_SaveAsCopy`）：

| 方案 | 中位 | p90 | >1pt | >3pt | max | 文本 |
|---|---|---|---|---|---|---|
| **现状（均匀 advance）** | **0.160** | **0.52** | **7.1%** | **1.09%** | 6.92 | 2363 |
| 用 frame_count 归一化 | 0.188 | 0.77 | 8.0% | 1.33% | 7.19 | 2463 |
| **用帧跨度归一化** | 0.181 | 0.68 | 7.5% | 1.42% | 6.92 | **2514** |

**文本从 2363 涨到 2514（+151）——字符重叠，PDFium 重复读取。**

顺带修了一个自己的 bug：度量函数返回 `(left, right, bottom, top)`，
我取 `[2]` 当右缘（实际是 bottom / y 坐标），目标位置一度算到 721 这种荒谬值。

## 六、为什么打通了还是不行：frames 有三个硬伤

目标 x 来自 CTC 帧号 `frames`（`recognition_geometry.frames`）。实测：

| 硬伤 | 实测 |
|---|---|
| **只覆盖总帧数的 58–95%** | 两侧有空白帧，`frames[0]` 通常不是 0 |
| **帧间隔不反映真实字宽** | 间隔 1–10，而真实字宽基本一致 |
| **和字形起点差一个 lsb** | 传「charbox.left + 3pt」只得到 +2.53pt 位移，敏感度 0.843 |

**所以：拿 frames 当目标，等于用「噪声」替换「均匀假设」，结果更差。**

## 七、结论

**根本瓶颈不是「有没有能力逐字定位」，而是「OCR 给不出每个字的真实 x」。**

三条路都验证过了：

| 路 | 结论 |
|---|---|
| `FPDFText_SetPositions` | API 完全打通，但目标数据不够 |
| TJ 逐字位移 | 试过，四本全部劣化 |
| 换能出字级框的 OCR | 没有可用的（Tesseract 中文会在字间插空格）|

**行级框 + 均匀分配，就是当前的天花板。**

## 八、以后想用这个 API 的话

```c
FPDF_PAGEOBJECT obj = FPDFText_GetTextObject(textpage, charIndex);
// abs_x[i] 是第 i+2 个字符的绝对 x（页面坐标），长度 = 该 object 字符数 - 1
FPDFText_SetPositions(obj, abs_x, count);
FPDFPage_GenerateContent(page);
```

**前提：目标 x 必须真的准确。** 没有准确数据时不要用——它会比均分更差。

## 九、复现脚本

- 签名试探：`.tmp/try_n.py`（`count=27` 返回 1）
- 语义反汇编：`.tmp/dis_full.py`、`.tmp/loop_src.py`
- 离线应用：`.tmp/span_norm.py`
- 判卷对比：`.tmp/score_set2.py`
