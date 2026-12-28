# 设计：ReadingState 统一（治双书互串 / 位置记忆 / 缩放 / 书签跳歪）

> 用户 2026-11-15 裁定「做 A」：**只统一状态层，不换引擎、不引依赖。**
> 这是 B（回 WebView）和 C（Rito）的**前置** —— 不管走哪条路，位置模型都要统一。

## 1. 现状：五套平行数组 = 五个写者

```dart
_pdfPages[4]      // PDF 页号
_epubPages[4]     // EPUB 页号
_paneZoomMul[4]   // 缩放
_scaleFollowsFit[4]
_pdfDocAnchor[4]  // PDF 页内锚点
_epubAnchorY[4]   // EPUB 页内锚点
```

**引用次数（实测）**：`_epubPages` 61、`_pdfPages` 48、`_paneZoomMul` 42、
`_scaleFollowsFit` 30、`_pdfDocAnchor` 15、`_epubAnchorY` 9 = **205 处**。

**后果**（GPT 报告 Q01–Q14 那 14 条「必须修」的共同根因）：
- 双书互串页号（A 的记录里混着 B 的数字）；
- 副格丢页内 Y（`_applyStoredStateToPane` 只解 pdfDoc，没解 epubAnchorY）；
- 保存写整张四槽表而不是本书快照；
- 书签跳歪（只存页号，不存页内偏移）。

## 2. 目标模型

```dart
class ReadingState {          // 一本书在一个槽上的位置（不可变）
  final int page;
  final double? anchorY;      // EPUB 页内锚点（纸张 y）
  final Offset? docAnchor;    // PDF 页内锚点（文档坐标）
  final double zoom;
  final bool followsFit;
}

class BookReadingState {      // 一本书的全部槽（双书/拆分最多 4 条）
  final Map<int, ReadingState> slots;
}
```

**关键设计**：
- **PDF 与 EPUB 共用同一个类型**，差别只在锚点用哪个字段；
- **粒度是 (书, 槽)**，不是"一本书一条" —— 同一本书可以同时出现在两格
  （左第 2 页、右第 40 页），这是 PdfCraft `panes.rs` 的做法；
- **`sanitized()` 收在解码处**：坏存档只在这里被修正，不会在很多地方各炸一次。

## 3. 三步迁移（每步可回滚、都要真机验）

| 步 | 做什么 | 验证 | 风险 |
|---|---|---|---|
| **1 双写** | 旧数组每次写 → 同时写 `ReadingState`；读仍走旧数组；`stateMismatch()` 打日志 | 真机跑 4 种档位，日志无 mismatch | 低 |
| **2 切读** | 按批把读点改成读 `ReadingState`（每批 20–30 处） | 每批真机验：开书/翻页/双书/拆分/关窗重开 | 中 |
| **3 删旧** | 旧数组只作投影，最后删除 | 全量真机回归 | 中（可回滚到步 2） |

**为什么必须双写**：205 处里必然有我没看全的分支。双写 + 断言让**错误在日志里暴露**，
而不是在用户眼里暴露。

## 4. 已落地（2026-11-15）

| 文件 | 内容 | 测试 |
|---|---|---|
| `app/lib/reader/state/reading_state.dart` | `ReadingState` + `BookReadingState` + 容错编解码 + `sanitized()` | **12 条** |
| `app/lib/reader/state/reading_state_bridge.dart` | 五套数组 ↔ `ReadingState` 双向桥 + `stateMismatch()` | **6 条** |

**测试覆盖**：默认值、EPUB/PDF 锚点互不干扰、JSON 往返（两种格式）、
坏存档不抛、越界夹取、copyWith 清锚点、相等性、多槽独立、越界槽丢弃、
只写目标槽、mismatch 能报出漏改。

## 5. 下一步（步 1：双写接线）

1. 在 `_loadViewState` / `_writePaneStateToStore` / `_applyStoredStateToPane` 三处接桥；
2. 每次写旧数组后调 `applyStateToArrays`，并在 debug 下 `stateMismatch` 打日志；
3. 真机跑：单书翻页、双书开关 5 次、拆分换档、关窗重开 —— 看日志有无 mismatch。

## 6. 还没做（明确记着）

- **EPUB 排版质量**（CSS 支持面）—— 这是另一条线，等状态层稳了再谈；
- **回 WebView**（方案 B）—— 依赖本设计完成；
- **Rito**（方案 C）—— 先解决 AGPL 问题。
