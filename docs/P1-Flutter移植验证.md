# P1 验证报告：Flutter/Dart 能否原生实现文字层注入

验证日期：2026-11 ｜ 环境：本机 Flutter SDK（H:\dev\flutter）｜ 素材：`.tmp/pk/` 下 pub.dev 源码快照

## 结论（一句话）

**能。Dart 侧可以完整实现隐形文字层注入，不需要 Python sidecar。**
但有一个必须接受的代价：**字体子集化要自己做**（PDFium 不提供），
实践上应改为「随包预子集化字库」而非运行时子集化。

## 决定性证据：pdfium_dart 绑定了完整 PDFium C API

`pdfium_dart` 0.3.1（pdfrx 生态）用 ffigen 生成了 **455 个 PDFium 函数绑定**，
写文字层所需的每一个函数都在：

| 需求 | PDFium API | 绑定状态 |
|---|---|---|
| 创建文字对象 | `FPDFPageObj_NewTextObj` | ✅ |
| 设置文本 | `FPDFText_SetText` | ✅ |
| **加载自定义 TTF** | `FPDFText_LoadFont(document, data, size, font_type, cid)` | ✅ |
| **设隐形渲染模式** | `FPDFTextObj_SetTextRenderMode(obj, FPDF_TEXTRENDERMODE_INVISIBLE)` | ✅ |
| 逐字定位 | `FPDFPageObj_SetMatrix` / `FPDFPageObj_Transform` | ✅ |
| 插入页面 | `FPDFPage_InsertObject` | ✅ |
| 生成内容流 | `FPDFPage_GenerateContent` | ✅ |
| 保存 | `FPDF_SaveAsCopy` | ✅ |
| 打开已有 PDF | `FPDF_LoadDocument` | ✅ |
| 新建文档 | `FPDF_CreateNewDocument` | ✅ |

渲染模式常量完整：`FPDF_TEXTRENDERMODE_INVISIBLE` 在位（值 3）。

## 关键约束：PDFium 不做字体子集化

`FPDFFont_*` 全部函数里**没有任何 Subset/Embed 相关 API**：
```
FPDFFont_Close / GetBaseFontName / GetFamilyName / GetFontData /
GetIsEmbedded / GetFlags / GetWeight / GetItalicAngle / GetAscent /
GetDescent / GetGlyphWidth / GetGlyphPath
```

`FPDFText_LoadFont` 的文档说「ToUnicode 等结构会自动生成」，
但它**不会裁剪字体**——传入完整 TTF 就嵌完整 TTF。

实测参考（Python 侧数据）：SimHei 完整嵌入单文档 +5MB；子集化后仅 +2.5KB。
**这个 2000 倍的差距决定了必须预子集化。**

## 推荐架构（三条路，按推荐度）

### 方案 A：随包预子集化字库（推荐）

```
构建期（一次性，用 fontTools）：
  常用 3500 汉字 + ASCII + 标点 -> 子集化 -> 产出 1-2 个 .ttf（合计约 1.5-3 MB）
运行期（Dart）：
  FPDFText_LoadFont(子集字体) -> 直接嵌，体积已经很小
```

**优点**：运行期零子集化代码，体积可控（+1.5~3MB 安装包），纯 Dart 无原生依赖。
**缺点**：生僻字（超出 3500 常用字）无法写入文字层。

**缓解**：准备两档字库
- 基础档 3500 常用字（~1.5MB）：覆盖 99.5% 日常文档
- 扩展档 7000 字（~3MB）：可选下载或随大包分发
- 超纲字：跳过写入（该字不可搜），或在 warning 里报告

### 方案 B：运行期调用原生子集器

保留一个极小的 C++/Rust 子集化模块（基于 harfbuzz-subset 或 fontTools 移植）。
**优点**：支持任意字符。**缺点**：破坏「纯 Flutter」假设，需要维护多平台原生构建。

### 方案 C：不做文字层，只做 OCR 展示

放弃可搜索 PDF，只把 OCR 结果作为侧边栏文本。**不推荐**——这正是你要的噱头。

## 建议：A + B 的组合

- **默认走 A**（预子集字库），覆盖绝大多数场景，零原生依赖
- **保留 B 的接口**：`FontProvider` 抽象，将来需要全字符覆盖时插原生实现

## 与现有 Python P0 的关系

P0 的 Python 实现**不是废品**，它是：
1. **参考实现**：Dart 移植时逐行对照的基准
2. **验收基准**：同一批夹具跑 Python 和 Dart，比对输出
3. **桌面端可选后端**：Windows 上若想要极致质量可调 Python（但会增加分发体积）

## 尚未验证的事项（诚实标注）

| 项 | 状态 | 影响 |
|---|---|---|
| Dart 实际编译运行 | ⚠️ 未跑通（`dart --version` 超时，疑似 SDK 首次初始化） | 不影响源码级结论，但落地前必须实跑 |
| pdfium 动态库分发 | ⚠️ `pdfium_dart` 不自带 dll | 需确认 pdfrx 打包时如何提供 pdfium 二进制 |
| CJK 逐字定位精度 | ⚠️ 未实测 | Python 侧是 4.19pt，Dart 侧应一致（同一套矩阵） |
| 隐形层像素差 | ⚠️ 未实测 | Python 侧是 0，Dart 侧需验证 `FPDF_TEXTRENDERMODE_INVISIBLE` 行为一致 |

## 下一步建议

1. **先跑通 `dart --version`**（可能需要 `flutter precache` 或网络）
2. **做一个最小 Dart PoC**：加载一张扫描 PDF → `FPDFText_LoadFont` 加载预子集字体 →
   写一个隐形文字对象 → `FPDF_SaveAsCopy` → 用四个解析器验证
3. PoC 通过后再谈 UI 集成

**PoC 的工作量估计：1-2 天**（含 pdfium 二进制配置）。
风险点不在 API（已验证齐全），而在**构建配置**（ffi 动态库加载）。