# 当前交接状态（只写这一份，别在别处重复）

> 接手先读 `notecraft/AGENTS.md`（硬约束）。本文件只讲「现在做到哪、下一步做什么」。

## 启动（唯一正确）

```powershell
cd 'H:\DSH workspace\demo\notecraft-demo'; $env:NC_LOG='1'; & '.\notecraft.exe'
```

`Notecraft.lnk` 是**另一个应用**，禁止使用。入口是 `lib/hybrid_main.dart`。

## 已完成（PDF 与 EPUB 对齐）

- pdfrx **2.9.0**（engine 0.7.4），vendor 副本仅把选中回调防抖 300ms → 60ms
- 文本选中/跨页/双击选词：**归 pdfrx**（它的空白判定是对的）
- 高亮 / 下划线 / 波浪：复用 `PagedMarkPainter`，三种样式都在
- 点已有标记 → 浮窗编辑态（锚点走 `calcRectForRectInsidePage` + `documentToGlobal`）
- 默认视图 = 单页连续（EPUB + PDF 共用 `_mode`）
- 滚动条：点弹窗、拖标签翻页、命中区 16px
- `flutter test` 993 全过

## 唯一未完成：PDF 抓手拖动

现象：悬停有光标、按下有日志，但**拖动只有 1 条 move**。

根因：`_onGlobalPointer` / `_pointer` 挂在 `_PdfHandleDotState` 上；
`_pdfFakeSelect` → `setState` → pdfrx 重建 overlay → State 销毁 → `dispose()` 摘掉全局路由。

修法（只改这一处）：把这两个成员搬到 `_HybridScreenState`，
控件 `_PdfHandleDot` 只上报 `pointer id` + 当前坐标，不持有拖动生命周期。

**不要重写**：`_pdfFakeSelect`、`_pdfIndexAt`、`_pdfHandleWidgets`、`_pdfPageTexts` 都已可用。

两个待验证假设：
1. `k = pageRect.width / psize.width` 倍率是否算对（还从没机会看到 `at` 变化）
2. `_pdfIndexAt` 行高容差对边缘落点偏严（出现过 `at=null`）

## 关键日志判据

```
[handle] widgets page=? h=? seg=?    控件是否生成
[handle] HOVER IN / DOWN              命中与按下是否通
[handle] move ... at=?                拖动是否连续（at 必须随拖动变化）
```

探针要打数值（`.dx`/`.dy`），不要打对象（`Instance of 'Offset'` 等于没打）。
