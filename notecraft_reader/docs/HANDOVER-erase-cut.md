# 擦除重构交接（clipper2 局部布尔切除，方案 B）

状态：**未实现**，只有勘察与基线测试。HEAD=dd98502，工作树干净。
接手请从"①模型 ②渲染 ③删遮罩 ④存储 ⑤验证"开始，不要重复勘察。

## 基线实测（当前整页遮罩方案）

| # | 用例 | 实测 | 结论 |
|---|---|---|---|
| 1 | 画得出来 | inkPixels=2040，alphaMid=255 | ✅ |
| 2 | 切口贴橡皮边界 | holeEdge=111 / 期望 112（delta=1px）；首次擦 4.49ms | ✅ |
| 3 | 擦过处新写一笔 | **atHole=0（应为 >0）** | ❌ 整页遮罩会把新墨一起擦掉 —— 这是必须改切分的硬证据 |
| 4 | 两帧逐字节相同 | same=true | ✅（静态合成图本身确定） |
| 5 | 同端擦 3 次 | `withErased` 只 append，形状累加 | ❌ 需要残余合并 |
| 6 | 撤销一步 | `eraseWithReplacement` 已是单步 | ✅ |

测试文件：`docs/handover/paged_ink_clipper_cut_test.dart.handover`（拷到 `app/test/paged_ink_clipper_cut_test.dart` 即可跑；其中 3、5 当前必红）。

## 已确认的性能与 API

- `Clipper.difference(subject: <Path64>[p], clip: <Path64>[q], fillRule: FillRule.nonZero)`
- `Path64 = List<Point64>`；`Point64(int,int)`；坐标 ×100 取整（0.01 纸张点）
- 整条轮廓布尔：200/1000/2000 点 = 9.1 / 11.3 / 23.0 ms
- **局部窗口（橡皮附近 ~79 点）= 0.75 ~ 1.6 ms** ⟹ 只切窗口

## 轮廓的唯一来源

`paintPagedSmoothStroke`（paged_ink_layer.dart L614-644）里的 `getStroke(..., StrokeOptions(...))`。
必须先抽成 `pagedStrokeOptionsFor(nominalWidth, {complete})` 与 `pagedStrokeOutline(FreehandStroke, ...)`，
供**绘制与布尔切除共用**；否则就是第二套轮廓（必然分叉）。

## 要改/要删

改：
- `FreehandStroke.withErasedMerged`（被新形状完全覆盖的旧形状丢弃，同端只留最后一次）
- `_PagedStrokeSig` 增加 masks 摘要（否则擦了不重录）
- `_drawStrokeGeometry` 分流：有残余形状 → clipper2 局部差集 → 填多边形

删（dd98502 引入的整页遮罩一整套）：
`_pagedPageByPage` / `_PagedPageEntry` / `_PagedPageSig` / `_kPagePictureCap` /
`pagedPageRecordCount` / `pagedPagePicture` / `_paintPageDirect` / `_recordMaskPicture` /
`_pagedMaskSigOf` / `_blotUsable` / `_cursorHoleBlot`，以及 `_paintInner` 里的 saveLayer/dstOut 段。

## 存储（用户裁定）

- 只保留：剩余点 + 压力（等长）+ **残余橡皮形状**（复用 `erased` 字段，不新增字段）
- 旧格式（带 erased 的旧存档）→ 备份为 `<key>.bak` → 清空该书墨迹 → 日志 `INK-MIGRATE cleared book=<key> strokes=<n> backup=<key>.bak`
- 不写旧格式转换代码

## 验收（缺一不可）

1 画得出来（非空白 >0）；2 切口贴边界 ≤1px；3 擦过处新写字完整；4 两帧像素逐字节相同；
5 同端擦 3 次只剩 1 个残余形状；6 撤销一步全恢复；7 旧格式加载后清空且有 .bak；
8 单次切割 ≤2ms；9 整仓 test ≥1087 全绿；10 analyze 0 error；11 构建部署后两边 app.so sha256 一致。

## 待修（2026-10-30，HEAD=32ded67 之后的用户实测）

### A. 擦除时**其他笔迹整条消失**

现象：擦 A 时，B/C 会整条闪没或消失；抬笔后才恢复。

已知实现点（`app/lib/reader/paged/paged_ink_layer.dart`）：

- `:2589 liveEraseSource: () => _lastEraseAt != null` —— 拖动期走预览，不跑布尔
- `:2591 liveStrokes: _dragHot` —— 只有"本次拖动改过的"笔迹走实时裁剪
- `:2820 volatile = live && s is FreehandStroke && s.erased.isNotEmpty && (liveStrokes?.contains(s) ?? true)`
- `:1904 final Set<Stroke> _dragHot = Set<Stroke>.identity()`；来源是 `InkController.eraseMaskAlong` 的返回值

待办方向（用户口径）：
1. 预览阶段只做"橡皮碰到哪条笔迹，就让它被碰到的墨消失"，**每条笔迹单独判定/单独裁剪**；
2. **任何笔迹都不许被跳过**：裁剪不可用时退回它自己的缓存 Picture；
3. 真正切割只在**抬笔**时做一次。

必须的断言：擦 A 全过程 B 的像素逐帧不变；抬笔后 B 仍在；A 的已擦区每帧透明。

### B. PDF 拖拽：应"只在页面矩形内禁用"

上一轮用了 pdfrx 全局 `panEnabled: pagedPagePanEnabled(...)`（`:11682`）——**错**：连页外空白也不能拖。
用户要求：开笔/橡皮模式时**只禁用显示页面矩形内的拖拽**，空白区照常拖。
断言要两条：页内拖动 `pan=(0,0)`；**页外拖动 `pan≠0`**。

### C. 退出双书比例还原更差

现在 `DualBookModeMemo` 记「档 + 适配方式 + 比例」三项并在退出时 `_restoreView` + `_applyPdfZoom(refit: true)`。
用户要求：**只记一个显示比例**，退出直接写回，不要再 refit（refit 会把写回的值再算一遍）。
断言：150% → 进双书 → 退出 → 屏幕百分比仍是 150%（只断言这一个数）。

## 决定（用户 2026-10-30 明确）：碎片必须**独立**

参考 Notability 的做法：擦断 = 数据层真的变成两条笔迹。

```
擦断一条笔迹
  → 变成 2 条独立笔迹（各自只带自己的 points / pressures / bookKey / page / pane）
  → 旧的那条进撤销栈（一次拖动 = 一步）
  → 两条各自能被选中、移动、删除、再擦
  → 取消「残余形状 erased」这个概念，也就取消拖动预览路径
```

为什么这样能一次消掉现存的三个 bug：
- 没有残余形状 ⟹ 不需要拖动期裁剪预览 ⟹ 不会斑点、不会连带别的笔迹消失
- 几何本身就是绘制内容 ⟹ 移动笔迹天然正确（不会留下遮罩）
- 存档只剩 points/pressures ⟹ 少一套 shape 语义

先写三条断言，再改模型：
1. 擦断后 strokes.length 从 1 → 2，两条的 points 与 pressures 都等长；
2. 擦 A 时 B 的像素逐帧不变、抬笔后 B 仍在；
3. 两条碎片能各自被独立擦除/移动，互不影响。

性能仍按 Notability 那套：局部窗口布尔（0.75~1.6ms）+ 一帧一次 + 包围盒预筛 + 大批量分批。

## 待办总表（截至 HEAD=e76376d，接手请按优先级取）

### P0 · 墨迹擦除（正在做，未完成）

1. **模型改成"碎片独立"**（用户已定，见上一节）：擦断 → 2 条独立笔迹，取消残余形状与拖动预览。
   断言：strokes 1→2 且 points/pressures 等长；擦 A 时 B 逐帧不变、抬笔后仍在；两碎片可独立擦/移。
2. **擦除时其他笔迹消失**（现役 bug，代码点见上）：预览路径 `liveStrokes`/`volatile` 跳过笔迹；改成任何笔迹都不许被跳过。
3. **PDF 拖拽范围**：现在全局 `panEnabled`（hybrid_main.dart:11682）连页外空白也不能拖；
   应改成**只在显示页面矩形内禁用**，空白区照常拖。断言：页内 pan=(0,0)、**页外 pan≠0**。
4. **退出双书比例**：只记**一个显示比例**，退出直接写回，**不要 refit**；断言 150% 往返仍是 150%。

### P1 · 墨迹质量与性能

5. **局部窗口布尔**：只对橡皮附近的点段做 clipper2（0.75~1.6ms），整条约 9~23ms，现在用的是整条。
6. **一帧一次切割 + 包围盒预筛 + 大批量分批**（Google Ink 的 kCuttingBatchSize=50 思路）。
7. **逐点压感**已具备（perfect_freehand），但需复核：切割后 pieces 的压力表是否完整（已有用例，保持）。
8. 荧光笔/套索走的是画布裁剪路径（paintInkStroke），重叠形状的并集正确性缺像素用例。

### P2 · 工具栏与交互

9. **工具栏弹窗样式**（任务书里定过）：浮动窗、单左轴、24px 图标热区、16px 色块、无边框无阴影、图标用 onSurfaceVariant；
   位置与参数存 `notecraft.tools.v1.windows`。
10. **数位笔侧键**：目前按 invertedStylus 判定（日志实测这支笔橡皮走 inverted，buttons 恒 0x0）；
    侧键=工具切换的老需求未完成（要求：只切工具栏工具，全程只有一个笔一个橡皮，不许第二套状态）。
11. **笔记本面板拖拽落点**（hit zone）未做。
12. **套索**只有占位（"即将支持"）：碎片独立之后才可能真正实现移动/删除半截。

### P3 · freespace（无限画布）

13. **相机**：抄 vendored fluera `InfiniteCanvasController`（setScale/setOffset/updateTransform/stopAnimation）。
14. **视口剔除**：抄 fluera 的 `RTree<CanvasStroke>`，只渲染视口内笔迹。
15. 单页阅读器用不到 RTree（屏幕只有一页），**只在 freespace 需要**。

### P4 · 存档（用户已确认顺序：压缩 → 分桶 → 再谈省字段）

16. **压缩存档**：gzip，数字型 JSON 约 1/5~1/10（5MB → 0.6~1MB），只改存取两处，必须有"压缩前后内容等价"测试。
17. **分页分桶**：每 50 页一个 key，写入只重写当前桶（顺带解决"改一笔重写全书"）。
18. **省 bookKey**：必须与分桶一起做；风险是归属变成"由桶推断"，写错桶就静默错位。

## 硬规矩（每次接手都要遵守）

- 每步：先写**失败测试** → 改 → `flutter test` 全绿（不降条数）→ `flutter analyze lib` 0 error → 构建 → `cp -rf` 部署 → 两边 `data/app.so` sha256 一致 → commit（消息写清根因/改动/数字）。
- 一条语义只写一处判据；迁移必须删掉被替换的实现；不许留第二套。
- 部署时若 `notecraft.exe` 在跑，先确认它锁没锁文件；不要用 /MIR；不许 flutter clean。
- **全部由主 agent 自己做，不派子任务**（用户明确要求）。
