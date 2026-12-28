# 封存：遮罩式橡皮擦（erase-mask-v1）

**封存时间**：2026-10-30 · **代码来源**：commit e0907ad（分支 base/dualbook）

| 文件 | sha256 |
|---|---|
| paged_ink_layer.mask.dart.txt | 5ad936f4c75113ee9e5bd4ca6930b9a63bf23ab70cc2a61a248ec52354b6423d |
| ink_model.mask.dart.txt | 1153aed5e84c9599a8ffca822a118b691c9a0071c34c1dde416b79b73a44bd6d |

## 这套做法是什么

- 一条笔迹 = 原始点列 + **残余橡皮形状 erased**（不切几何）。
- 拖动期走「预览」：_dragHot / liveStrokes / volatile / _drawLiveErase（按形状分组做 evenOdd 裁剪，不跑布尔）。
- 抬笔后按形状做 clipper2 差集，结果进 Picture 缓存。

## 为什么封存（用户裁定 2026-10-30）

用户要求 **碎片必须独立**：擦断 = 数据层真的变成 2 条独立笔迹，取消 erased 这个概念，也就取消拖动预览路径。理由：

- 没有残余形状 ⟹ 不需要拖动期裁剪预览 ⟹ 不会斑点、不会连带别的笔迹消失；
- 几何本身就是绘制内容 ⟹ 移动笔迹天然正确（不会留下遮罩）；
- 存档只剩 points/pressures ⟹ 少一套 shape 语义。

## 已知实测（留着别重踩）

- 「按笔划擦」默认档曾走 eraseAlong = **命中就整条删**（用户看到「笔迹整条消失」）。
- 抬笔只补**最后一个点** ⟹ 一次 moveTo 到底时中间那段永远擦不到（实测 erased=[]）。
- 抬笔**重放整条路径**（遮罩版）可以补上中间段；但换成真切割后会把刚切出的碎片在切口处一次次削掉
  （<= radius 把边界点也算命中）⟹ 笔迹数会变成 3/1/0。

## 现在的替代实现

ink_layer.dart 的 InkController.eraseSplitAlong（本目录之外），测例：app/test/ink_fragment_split_test.dart
（5 条，全绿，单次切割 26µs）。
