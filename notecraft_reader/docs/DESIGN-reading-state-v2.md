# 阅读状态记忆 v2（方案，未动代码）

> 立此文档的原因（用户 2026-11-12）：「别打补丁」。
> 现状是四次补丁叠出来的四条还原路径互相打架；本方案是**一次性重写**，
> 不是再加条件。执行前需要用户点头。

---

## 1. 一条记录：每本书只存这些

存档键仍是 `notecraft.viewstate.v1.<书>`，内容简化为：

```json
{
  "v": 2,
  "fit": "fitPage",              // fitPage / fitWidth / actual
  "page": 6,                     // 0 基页码
  "anchorKind": "epubPaperY",    // epubPaperY | pdfDoc | none
  "anchor": 400.0,               // EPUB：纸张 Y；PDF：[x, y] 文档坐标
  "zoomPercent": 0.9             // 相对"适合窗口"的百分比：0.9 = 90%
}
```

- **不再存**四槽数组（`scales/follows/epubPages/pdfPages/epubAnchors/pdfAnchors/last` 全部删掉）；
- `zoomPercent` 是唯一比例表示：单书 90% → 双书（半幅）也是 90%，与窗口尺寸无关；
- 老档（v1）读取时降级换算一次：`page=epubPages[0]`、`anchor=epubAnchors[0]`、
  `zoomPercent = scale（follows 时）或 displayScale/fit`；读完即按 v2 覆写。

**为什么只存一份**：双书是"两本书并排"，每本书各有一份记录，不需要按格存 ——
同一本书在两格同时打开时，共享同一份位置（本来就该如此）。

---

## 2. 一条还原路径

新增唯一入口（EPUB / PDF 共用，内部只按引擎取几何）：

```
Future<void> restoreReadingState({required int pane, required String bookKey})
```

流程固定三步，**只在"布局就绪"后执行一次**：

1. **布局就绪判定**
   - EPUB：`_rows > 0 && stage.viewSize.height >= 8`
   - PDF：`ctrl.isReady && ctrl.layout.pageLayouts.isNotEmpty`
   - 未就绪 → 排帧重试（有上限），**不做任何"先跳页再修正"**；
2. **一次设置**
   - 页：`page`；
   - 位置：EPUB 设 `stage.restoreAnchorPaperY = anchor`（纸张 Y，落视口顶）；
     PDF 设 `ctrl.goToPosition(documentOffset: anchor, duration: 0)`；
   - 比例：`_paneZoomMul[槽] = zoomPercent` 且 `_scaleFollowsFit[槽] = true`
     （即"相对档"，实际倍率 = 新布局 fit × 百分比）；
3. **上报**：还原完成后只接受这一次的 `onPage`/`onAnchor` 回报（一次性标志），
   其余"无用户输入"的回报一律丢弃。

调用点只有四处：
- 开书（boot）
- 换书（`_switchBook` / `_loadBookIntoPane`）
- 进双书（对两格各调一次）
- 退双书（对保留的那一格调一次）

---

## 3. 保存路径

- 用户滚动/缩放/翻页（`_userInputFresh` 2s 内）→ 更新内存记录 + 700ms 防抖写；
- 关书/换书/关窗 → 立即写（`_flushBookData`）；
- 写的是**当前这本书**的 v2 记录；双书时两本书各写各的。

---

## 4. 双书逻辑（重写后的定义）

**进入**：

1. 记录当前那本书的状态（内存即可，写盘照常防抖）；
2. 第二格装书（用户选择/自动另一本）；
3. 版面强制左右拆分；
4. 对两格分别执行 `restoreReadingState`。

**退出**：

1. 保留当前激活格那本书；
2. 版面回退到进双书之前的档位；
3. 对该格执行 `restoreReadingState`。

**明确删除的行为**（这些就是"乱跑页面"的来源）：

| 删除 | 原因 |
|---|---|
| `_setMode` 里 `for (s) _pagedJumpTokens[s]++` | 换版面不是"主动跳页"，不该把每格拽回页顶 |
| `pagedReplacePanes` 把两格页号收拢到同一页 | 双书是两本书，页号本来就该各自独立 |
| `_pendingAnchorRestore` / `_pendingPdfAnchorRestore` 四槽全量标记 | 只对"这一格这本书"标记，且只在 restoreReadingState 内 |
| `_pendingKeepZoom`（进/退双书临时采百分比） | 百分比是记录里的唯一表示，换版面直接用，不需要采保 |
| `_restoreToken` / `_restorePageAllow` / `_skipStructureJump` | 单一路径内用"一次性标志"完成，不需要全局令牌 |
| PDF `initialPageNumber` | 统一由 `goToPosition` 定位；viewer 永远从第 1 页建，还原一次到位（避免"先第 1 页再挪"） |
| `_lastStateOfBook` / `_last` 字段 | 合并进 v2 单记录 |

---

## 5. 与现有点击/跳转的关系（不混进来）

- 笔记跳转（文字/图片/目录）是**一次性动作**，不写阅读状态记录，也不读它；
- 它们仍走 `jumpPaperY`（EPUB）/ `goToRectInsidePage`（PDF）；
- 区别：**跳转结束后的位置，会作为用户当前位置被防抖写进记录**（这是"关掉重开回到那"的来源）。

---

## 6. 执行顺序（一次做完，不分四次）

1. 新增 v2 编解码 + 老档降级（含单测：编解码往返、v1→v2 换算）；
2. 新增 `restoreReadingState`（EPUB/PDF 各一个内部实现，共用入口）；
3. 改四处调用点；删第 4 节列出的所有旧机制；
4. `_setMode` / `_toggleDualBook` 里所有"跳页、清页号、归比例"的动作删除；
5. 全量测试 + 自动化三条主链验证（单书 EPUB、单书 PDF、双书两本），
   断言：重开后的 page / anchor / zoomPercent 与存档一致，且双书进退前后
   两格各自保持不变。

---

## 7. 验收标准（一条一条可勾）

- [ ] 单书 EPUB：读到第 N 页中间 → 重开：同页同位置同百分比；
- [ ] 单书 PDF：同上（文档坐标 + 百分比）；
- [ ] 单书 90% → 进双书：两格各自仍是 90%（相对各自窗格）；
- [ ] 进双书：两格**都不换页**（主格保持原页、第二格到它自己上次的页）；
- [ ] 退双书：保留格不换页、不回页顶；
- [ ] 双书 → 关程序 → 重开 → 再进双书：两格位置与比例与上次一致；
- [ ] 全过程日志中不再出现：`jumpToken` 换档触发、`ANCHOR-ZERO`、`PAGE-RESTORE-IGNORE`。
