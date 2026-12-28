# 待续：碎片独立开关与 8 条用例迁移（2026-10-30 挂起）

白板：HEAD `60f8837`（1139 全绿）。本目录的 `pending-switch.patch` 是**已经写好但未提交**的
一半工作，`support-helper/ink_raster.dart` 是共享光栅器（拷回 `app/test/support/`）。

## 恢复办法

```bash
cd /h/DSH\ workspace/notecraft
git apply docs/archive/erase-mask-v1/pending-switch.patch
mkdir -p app/test/support && cp docs/archive/erase-mask-v1/support-helper/ink_raster.dart app/test/support/
```

## patch 里已经做完的

1. `kPagedEraseSplit` 一行开关（paged_ink_layer.dart，默认 true）。
2. `_feedEraser` 里 `if (kPagedEraseSplit) c.eraseSplitAlong(...) else <旧遮罩>`。
3. `_onPanStart` 落笔点喂一次（`_feedEraser(paper)`）。
4. `_settle` **不再重放整条路径**（讲清了自噬机制）。
5. brush 用例 14 的迁移样板（夹具原地加密 + 三条断言 + 打印）。

## 还要做的（必须同一次提交）

| 文件 | 用例 | 改法 |
|---|---|---|
| paged_ink_brush_test | 15 16 17 18 | 同 14 的样板（15 用 page=1 光栅；16/17 用「有没有墨」判半径；18 期望 3 条碎片） |
| paged_ink_layer_test | 8 | page1 点数减少 + 切口 alpha=0；page2 identical + 点数不变 |
| paged_ink_mount_test | 25 | 同上 |
| paged_ink_pane_isolation_test | 橡皮：只擦本格 | 本格点数减少；另一格 identical + 点数不变 |
| paged_ink_erase_isolation_test | 3 | 拖动中逐帧 alpha=0（第 1/5/10 帧）+ 松手前后像素一致 |
| paged_ink_erase_undo_test | 1 3 4 | `_dragErase` 改 `eraseSplitAlong`；条数→碎片数；undo 后点数/压力/像素一次到位 |
| paged_ink_pdf_page_pan_test | 2（三指针） | `masks` → 碎片数/点数 |
| paged_ink_pdf_pointer_claim_test | 3 | 同上 |

## 还要报的数字（分开，别合并）

- 切分（无布尔）：best 22~26µs / median 23~34µs
- 布尔（clipper2 整条轮廓，绘制路径）：best 690µs / median 844µs
- **待测**：一次拖动 10 帧总耗时；同屏 3 条同时被擦的布尔耗时

## 已知坑

- `_settle` 重放整条路径 + `<= radius` ⟹ 碎片被一刀刀削：条数 3/1/0（已改严格 `<`，
  `ink_fragment_split_test` 第 6 条钉住 pts1==pts2、pixelDiff==0）。
- 2 点直线被切开后两段各 2 点 ⟹ 「总点数减少」在旧夹具下不可能成立，必须先加密夹具。
- `app/fut.txt` 是探针残留，`rm` 报 busy（残留进程占着），提交前先删。
