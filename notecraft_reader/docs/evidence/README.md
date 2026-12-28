# 数据层验证证据（可直接看）

> 这些不是示意图，是**真实跑出来的输出**渲染成的报告。
> 生成于 2026-10-20，数据层会话（`session-190c0482`）。

## 先看这个

| 文件 | 是什么 |
|---|---|
| `data-layer-report.png` | **一张图看完**：两个 demo 的完整输出（9 幕 + 3 组对照）|
| `data-layer-report.html` | 同一份报告的可交互版本（浏览器打开）|
| `note_demo.dart.txt` | demo 1 源码：大纲归属 / 失落笔记 / 引用图 / 搬书 / 往返 |
| `multi_select_demo.dart.txt` | demo 2 源码：多段跨页高亮的结构差距 |

## 自己跑一遍

```
cd H:\DSH workspace\notecraft\packages\notecraft_core
H:\dev\flutter\bin\cache\dart-sdk\bin\dart.exe run tool\note_demo.dart
H:\dev\flutter\bin\cache\dart-sdk\bin\dart.exe run tool\multi_select_demo.dart
```

两个都是 `EXIT=0`。`dart analyze` 无问题。`dart test` **304 全过**。

## 报告里能看到什么

**demo 1（9 幕，剧本是用户最初提的场景）**
1. 一个笔记本、两本书、两棵互相嫁接的树（层级真按树打印）
2. 挖走一棵树 → 另一棵树形状一字不变，摘录零丢失
3. 加回来 → 逐字复原
4. 「这条笔记被哪些地方引用过」→ 跨笔记本收全，带路径
5. 删书前看影响 → 纯查询，跑完库一个字没变
6. 真删书 → 笔记不丢、变失落、仍报原书名；A/B 两本失落时标识可区分
7. 重新导入同一文件 → 复活
8. 带一份过去 → 源本子不变、摘录不复制
9. 阅读副本导出 + 识别（含垃圾输入不崩）+ 存盘往返逐字一致

**demo 2（结构差距对照）**
- 用现有 `Markup`（page + rects + start/length）表达「按住 Ctrl 多选跨页」→ **表达不了**
- 用多段结构（原型库 `ExcerptRun` 那样）→ 每段各自有归属、无假区间、带指纹可自愈
- 结论：**多段结构是对的**；将来合并是核心库要长出 runs，不是把原型改成单段
- **但现在不动** —— 按用户裁定，等两条战线落地后再对接

## 边界

- 本轮**从未修改 `app/` 任何文件**。改动只在 `packages/notecraft_core` 与 `design/`、`docs/`。
- demo 只调用现有公开 API，**没有**修改任何库结构。