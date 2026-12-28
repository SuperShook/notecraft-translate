# 笔记栏多视图（克隆一个辅助大纲栏）· 方案

> 状态：**只写方案，不动代码**。合并完成后再开工（它会大面积触碰 hybrid_main 的笔记栏部分）。

## 1. 要解决的问题

用户要一个「辅助大纲」栏：与主笔记栏并存，显示同一份笔记树的不同视角，像拆分视图。
典型用法：主栏看整本书的笔记，辅栏只看当前章；或主栏全部、辅栏只看黄色高亮。

## 2. 原则：克隆视图，不克隆数据

```
数据：一份 _notes（树的真相）+ 一份标记表
视图：N 个 NotesPaneState，各自持有"怎么看"
写入：任何视图里的改动都走 _applyNotes ⟹ 所有视图同帧刷新，撤销仍是一步
```

禁止：给第二个栏单独存一份 NotesTree（两份数据必然分叉，同步 bug 无穷无尽）。

## 3. 需要从 State 里拆出来的东西（现状全是单值）

| 当前字段 | 归属 | 拆成 |
|---|---|---|
| `_notesSelId` / `_notesMultiSel` / `_notesAnchorId` | 视图 | `NotesPaneState.selection` |
| `_notesDock` / `_lastDock` | 视图 | `NotesPaneState.dock` |
| `_notesColorFilter` / 关键字 | 视图 | `NotesPaneState.filter` |
| 展开状态（**目前在 NotesNote.expanded**） | 视图 | `NotesPaneState.collapsed: Set<String>` |
| 滚动位置 | 视图 | ScrollController（每栏一个） |
| `_notes` / `_pagedMarks*` / `_tocNodes` | 数据 | 留在宿主（唯一） |
| `_notes.pinnedId` | 全局 | 留在数据（pin 是全局单值，用户已确认） |

**关键一条**：`expanded` 现在存在 `NotesNote` 里 ⟹ 两个视图会互相折叠。
要拆成视图态 `collapsed` 集合（默认全展开），`NotesNote.expanded` 退役或保留为"初始值"。

## 4. 目标形状

```dart
class NotesPaneState {
  String? rootId;              // null = 全部；否则只看这棵子树（辅助大纲用它）
  Set<String> collapsed;       // 视图自己的折叠
  String? selId; Set<String> multiSel; String? anchorId;
  NotesDock dock;              // left / right / bottom / floating
  Color? colorFilter; Set<Color>? colors; String keyword;
}

// 宿主持有
List<NotesPaneState> _panes = [NotesPaneState(main: true)];
Widget _notesPanel(NotesPaneState p);   // 现在不带参数，将来带一个
```

## 5. 落地顺序（每步可单独验）

1. 抽 `NotesPaneState`，**只放 dock + 选中 + 过滤**（不含 collapsed），行为零变化；
2. 把 `expanded` 迁进视图态（这一步会改 notes_model / 投影，需单测）；
3. `_notesPanel(p)` 全量参数化，仍然只创建 1 个实例 ⟹ 回归测试必须全绿；
4. 工具条加一个「辅助大纲」按钮，创建第 2 个实例（默认根 = 当前章节点）；
5. 两个实例的选中不同步，但"跳转"都对同一份数据生效。

## 6. 验收点

- 两个栏同时存在时，拖一条笔记进另一个栏的节点 ⟹ 两边立刻一致、撤销一步；
- 一栏折叠不影响另一栏；
- 一栏按颜色筛，不影响另一栏；
- 关掉辅助栏不影响主栏状态（存进 `_panes` 里，下次打开还原）。
