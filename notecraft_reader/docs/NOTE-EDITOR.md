# 二级编辑入口（笔记编辑器）· 方案

> 状态：**只写方案，不动代码**。合并完成后再开工。
> 参考截图：标题栏「编辑」+ 一排工具（批注 / 画笔 / 图片 / 调色 / 标签 / 复制 / 链接 / 列表 / 录音）
> + 「跟随显示选中的笔记」勾选 + 标题框 + 摘录框 + 批注框。

## 1. 一条笔记的层次（用户裁定）

```
① 标题    默认空。非空时**显示标题**，不再显示摘录内容
② 摘录    来自书上的选区（只读，随标记走）
③ 批注    我们自己的"评论区"（像 Word 批注），目前还没做
④⑤⑥…    可手动添加的"栈"：文本、手写、图片、链接、录音……
```

要点：**①②③ 是固定槽位，④以后是列表**。不要让"标题"和"栈"混成一个概念。

## 2. 数据结构（目标）

```dart
class NotesNote {
  final String id;
  final NotesNoteKind kind;      // book / toc / user / folder
  final String? parentId;
  final int order;
  final NoteTarget target;       // 回到书里的位置（页码 / CFI / 矩形）

  // ① 标题：非空优先显示
  final String title;            // 新增（现在是 label 兼任）
  // ② 摘录：投影自标记，不存储（label 只是它的缓存）
  // ③ 批注：可多条，带作者与时间（先只有一条也行）
  final List<NoteComment> comments;
  // ④以后：栈
  final List<NoteBlock> blocks;
}

class NoteComment { final String id; final String text; final int atMs; }

sealed class NoteBlock { final String id; final int atMs; }
class TextBlock   extends NoteBlock { final String rich; }        // 富文本（先纯文本 + 粗斜体）
class InkBlock    extends NoteBlock { final List<Stroke> strokes; } // 复用墨层 model
class ImageBlock  extends NoteBlock { final String path; }
class LinkBlock   extends NoteBlock { final String url; }
class AudioBlock  extends NoteBlock { final String path; final int ms; }

## 3. 迁移（关键，不能丢老数据）

```
旧：label（摘录首行） / body（正文）
新：title=''        ⟹ label 继续作为摘录缓存（投影会覆盖它）
    comments=[{text: body}]   ⟹ 旧 body 变成第一条批注
    blocks=[]
```

存档：`NotesNote` 的 JSON 加 `title` / `comments` / `blocks` 三个可选键，
读到旧档案时按上面规则就地升级（一次写回，之后不再判空）。

## 4. 撤销粒度（按 AGENTS §8）

| 动作 | 入栈方式 |
|---|---|
| 打字（标题 / 批注 / 文本块） | 控件自己的栈；**离开该条时合成一步**（现有的 `_commitBodyEdit` 就是这个模式） |
| 改标题并使笔记栏显示变化 | 同一步（ValueStep），不额外入栈 |
| 插入/删除一个 block | 一步（CompositeStep 可批量） |
| 拖动手写/图片块排序 | 一步 |
| 录音 | 录音完成那一刻一步（不是每秒） |

硬规则：焦点在输入框里时 Ctrl+Z 归控件（见 AGENTS §8）；全局栈不判焦点，由键处理处返回 ignored。

## 5. UI 形状（按截图）

```
┌ 编辑 ────────────────────────── ✕ ┐
│ [批注][笔][图][调色][标签][复制][链][列表][🎤]  ☐ 跟随显示选中的笔记 │
│ 为这条笔记添加一个标题            │   ← title，单行，空则回落到摘录
│ 「摘录」只读框                      │   ← 来自标记，灰底，不可编辑
│ 输入批注：                          │   ← comments[0]，多行
│ ┌──────────────────────────────┐   │
│ │ ④⑤⑥… blocks 可滚动列表        │   │   ← 文本/手写/图片/链接/录音
│ └──────────────────────────────┘   │
└──────────────────────────────────┘
```

入口：笔记栏点击行的**双击**（或右键"编辑"）打开；单栏内嵌 / 独立浮窗两种停靠。
「跟随显示选中的笔记」= 编辑窗跟着主栏选中走；不勾则锁在当前这条。

## 6. 与笔记栏的显示关系

```
行文字 = title 非空 ? title : 摘录首行
行尾色条 = 标记颜色（目录笔记 = 专属灰）
有多条批注 / 有 block ⟹ 行尾加一个小徽标（数字）
```

## 7. 落地顺序

1. 存档升级：`title` / `comments` / `blocks` 三键 + 旧数据迁移（有单测）；
2. 编辑器骨架：标题 + 只读摘录 + 批注（先纯文本），**只有这三层**；
3. 接撤销（离开合成一步）；
4. 笔记栏显示改用 `title ?? 摘录`；
5. 再逐个加 block（文本 → 图片 → 手写 → 链接 → 录音），每个 block 自带入栈方式；
6. 「跟随显示选中的笔记」最后做（依赖多视图那套状态）。

## 8. 明确不做（本轮）

```
· 富文本的字体/字号面板（先粗体+斜体+颜色）
· 录音与手写（数据结构先留，UI 后做）
· 跨书移动批注
```
