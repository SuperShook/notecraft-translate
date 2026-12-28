# 任务书：把老墨层迁进新架构（不产生第二套实现）

> 原则：**迁一段就删旧的一段**。同一语义永远只有一个实现，迁移完成后旧实现必须消失，
> 否则就是第二个屎山。每步：改 → flutter test → 构建 → 部署 hash → 报给用户。

## 已完成（base/dualbook @ 26fa61e）

- 双书基线（四套阅读位置、缩放、笔记、标记、存档、鼠标选字）
- 块擦不再变细（`9f06638`，压力表跟随加密点）
- 橡皮实时擦（`26fa61e`，拖动短扫掠，节流 0.4×半径）
- 笔/橡皮跑自己的引擎（`kUseWheelInk=false`，压感与遮罩模型保留）

## 任务 1：遮罩擦（模型层）

抄 `3832760` 与后续：
- `EraseCircle` 五元组：`[x, y, halfW, halfH, corner]`（旧档 3 元组按圆解码）
- `InkController.eraseMaskAlong(sweep, {tolerance, blotAt})`
- `eraserTargets` / `subtractSweep` 与 mask 语义对齐（不再切几何）
- **删除**旧的 `erasePartialAlong` 调用点（只保留一个擦除入口）

## 任务 2：渲染层（锐利边缘 + 光标洞 + 不闪）

抄 `3832760` + `14c4839`：
- 整页 `saveLayer` + `BlendMode.clear` 挖洞（**无条件存在**，否则光标进出会闪）
- 每笔 `ui.Picture` 缓存；缓存签名**不含擦除列表**（擦除不触发重录）
- **光标洞**：橡皮圈范围内也 clear，圈里不残留墨

## 任务 3：pane 参数化

抄 `68acb85`：`PagedInkLayer(pane:)`，painter 按 pane 过滤；所有 `pane: 1` 常量清掉（双书不串格）。

## 任务 4：烘焙

在遮罩擦之上：掉出撤销窗口的擦除形状合并进几何；退出前一次性；isolate 计算。

## 任务 5：双书验证

两格各画一笔、各擦一次、各撤销一次；翻页后互不影响；关掉重开书仍在。

## 任务 6：数位笔切换（完全照 Krita）

复用 `lib/reader/input/stylus_input_machine.dart`（15 条单测已验证）：
- 判据只看 `buttons` 位（本机实测：0x1 笔尖、0x5 内侧、0x7 外侧，公共位 0x4）
- 按住/切换两种模式；**只在按下沿翻一次**；up/cancel 必清
- **绝不写 tool**：用 `deviceEraser` 之外的单一开关（或恢复 deviceEraser 但只由它驱动）
- 面板可配：内侧键/外侧键各自绑定（橡皮/无）

## 任务 7：工具栏弹窗样式

按用户此前定的规范：浮动窗、单左轴、24px 图标热区、16px 色块、无边框无阴影、
图标用 `onSurfaceVariant`；位置与参数存 `notecraft.tools.v1.windows`。
