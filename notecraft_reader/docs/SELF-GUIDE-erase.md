# 自我约束书：擦除重做（只由主 agent 执行，不交接、不开子智能体）

> 这份文档是给"下一个我"看的。开工前必须先读它，并且**逐条遵守**。违反任何一条 = 停下来报告，不许继续。

## 0. 当前事实（开工前核对，不许凭记忆）

```
分支      base/dualbook
部署的二进制：回退版（b333188 墨层：一条笔迹 + 擦除形状，渲染时轮廓布尔）
已知缺陷 ：擦除略卡；撤销不撤擦除动作（只撤笔迹）
模型真相 ：擦除**不产生独立碎片**（.erased 列表），所以套索拖半截做不了
```

## 1. 目标（只有这一个，不许扩大）

**碎片独立 + 端部橡皮轨迹 + 渲染时布尔**：

```
擦断一条笔迹
  → 切成 2 条独立碎片（各自 points/pressures 等长）
  → 断口处挂"这一刀净形状"（1~2 个 EraseCircle，存在碎片局部坐标）
  → 渲染：outline(points) − trim，用 clipper2；结果缓存成 ui.Picture
  → 一次拖动 = 一步撤销
```

必须同时满足：**碎片可选/可移**（套索的基础）、**断口锐利**（布尔真实交线）、**流畅**（每条碎片自己的 Picture 缓存）。

## 2. 禁止事项（违反即停）

1. **禁止**"拖动期不跑布尔、改用裁剪预览"——这是上一轮灾难的唯一源头。
2. **禁止**整页 saveLayer / BlendMode.clear / dstOut / 任何混合模式。
3. **禁止**为了性能改动擦除语义（语义先定，性能后面单独做）。
4. **禁止**一次提交里同时改模型 + 渲染 + 测试迁移。
5. **禁止**在没有失败测试的情况下改实现。
6. **禁止**把开关翻了却不把老用例迁移在同一次提交里（红树）。
7. **禁止**开子智能体、禁止交接；全部自己做。
7.1 **禁止**一次跑超过 3 条命令就下结论；先看数字再动手。
7.2 **禁止**读/贴大段日志，一律 `grep -c` / `tail -3` / 只取关键数字。

## 3. 执行顺序（一步一提交，每步自己可验证）

### 步骤 1：模型（只碰 ink_model.dart）

- `FreehandStroke` 增加 `List<EraseCircle> trim`（局部坐标，默认空），JSON 编解码 + 老档兼容（无 trim = 空）。
- 新增 `List<FreehandStroke> cutAt(FreehandStroke s, EraseCircle blot)`：把 s 切成 1~2 条碎片，
  碎片带走对应区间的 points/pressures，trim = 旧 trim + 新 blot 的净结果。
- 断言（纯模型，不渲染）：
  1. 一条 100 点笔迹被中间切 → 2 条碎片，`points.len == pressures.len`；两段点数之和 + 被切区间 ≈ 100；
  2. 同一刀重复应用 → 结果不变（幂等）；
  3. trim 随碎片带走（切完每条碎片的 trim 非空、且坐标是局部坐标）。

### 步骤 2：渲染（只碰 paged_ink_layer.dart）

- 绘制碎片：`outline(points) − trim` → 填多边形（evenOdd 组织外环+孔）；无 trim 走原快路径。
- Picture 缓存键 = 几何摘要 + trim 摘要。
- 断言：切口 alpha=0、未命中处 alpha>0、误差 ≤1px；闭合笔迹圈内 alpha=0。

### 步骤 3：接入（只碰 ink_layer.dart + 一处调用点）

- 擦除调用从 `withErasedMerged` 改成 `cutAt`，一次拖动 = 一步（组内合并）。
- 断言：`strokes.length` 1→2（多刀 → 更多）；undo 一次全恢复（点/压力/像素 diffBytes=0）；再 undo 整条消失。

### 步骤 4：清理

- 删除 `erased` 字段与所有派生（`withErasedMerged` / `bakeErased` / `_dragHot` / `liveStrokes` / `_drawLiveErase` / `pagedCutClips` 的预览用法）。
- grep 证明：运行路径 0 引用。

## 4. 每步的验收门槛（缺一不可）

```
flutter test           全绿，条数不降（当前 1141 是有碎片模型用例的，清理后按实际基数报）
flutter analyze lib     0 error
构建                    cd app && CMAKE_INSTALL_PREFIX=... flutter build windows --release -t lib/hybrid_main.dart（后台跑、重定向日志）
部署                    cp -rf Release/. demo/notecraft-demo/ ；两边 data/app.so sha256 必须一致
commit                  消息含：改了哪个文件哪些函数、断言实测数字、hash
```

## 5. 停止条件（必须停下来报告，不许硬撑）

1. 同一步骤连续失败 **2 次** → 停，写清楚"卡在哪条断言、实测数字"，交回用户决策。
2. 任何一次构建/部署 hash 不一致 → 停。
3. 发现自己要写"预览/裁剪/混合模式" → 停（说明又走回老路）。
4. 单步超过 **6 次工具调用**仍未出数字 → 停，缩减范围。

## 6. 报告格式（每次交付都必须是这样）

```
步骤 N 完成
  改了：<文件:函数>
  断言：<用例名> = <实测数字>
  测试/analyze/构建/部署：<条数> / <0 error> / <EXIT> / <两边 hash 前 20 位>
  commit：<hash>
  未验证的风险：<一句话>
```

## 7. 回退丢失的修复 —— **必须重做，不许再丢**

我回退墨层到 `b333188` 时把下面这些一起退掉了（已核对：grep 计数为 0）。
重做新模型时，这些必须**逐条补回**，并在对应步骤的断言里钉住：

| # | 修复 | 原 commit | 现状 | 归属步骤 |
|---|---|---|---|---|
| 1 | 布尔结果按「外环 + 孔」组织、`evenOdd` 填充（否则闭合笔迹内部被填实） | a8e2343 | **已丢失**（evenOdd 仅剩 2 处不相关） | 步骤 2（渲染） |
| 2 | 一次拖动 = 一步撤销（`beginEraseGroup`/`endEraseGroup`） | d0c4013 | **已丢失**（grep=0） | 步骤 3（接入） |
| 3 | PDF：开笔/橡皮时**只在页面矩形内**禁用拖拽、页外可拖 | af30d47 + 2daac31 | **references 丢失**（`pagedPagePanEnabled` 在 hybrid_main 里为 0 处） | 步骤 3 之后，单独一次提交 |
| 4 | 旧存档迁移：备份 `.bak` → 清空该书 → `INK-MIGRATE` 日志 | b333188 之后的 ink_store | 需核对（ink_store.dart 未回退，可能仍在） | 步骤 4（清理） |
| 5 | 双书：退出还原视图档 + 适配方式 + 比例 | 187ecd3 + 32ded67 | `DualBookModeMemo` 还在（2 处），但**比例还原需复核** | 擦除做完后单独一次提交 |

规矩：每补回一条，都要有**它自己的失败测试**；不许"顺手带上"。
