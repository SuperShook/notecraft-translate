# 设计 · 笔记栏拖拽排序 + 多选 + 快捷键（v2）

> v1（三段拖拽）基础上并入：Ctrl 多选、Tab/Shift+Tab 层级调整、F4 pin、
> 快捷键注册表（留给未来设置页自定义）。

## 一、排序稳定性（先答用户的问题）

**能稳定，但要把 (order, id) 兜底改成 (order, seq)。**

现状：order 相同时按 id 字符串排。目录导入的 id 是结构摘要（tocIdFor），
与插入时间无关 → 两组 order 相同的目录会"随机"相对排列。

改法：NotesNote 加不可变的 `seq: int`（创建时全局递增，fromJson 缺省 0）。
排序 (order, seq)：
- order 是「用户手动排的位置」，seq 只在 order **恰好相等**时兜底——
  即「同一次导入/同一批落账的兄弟」按创建顺序，稳定可复现。
- 手动落位（拖拽 before/after）永远写中值 order，不碰 seq。

**自动落位 = 排队尾**：into/新增/pin 落点全部走 orderForAppend（该层
max+1000）——与你说的"自动落入排队尾"一致，无隐式按名称排。

## 二、多选（Ctrl）

- `Set<String> _notesMultiSel`（宿主状态）；Ctrl+点击行 → 加入/移出
  （toggle）；无 Ctrl 点击 → 单选（清空多选）。Shift+点击 → 从锚点到该行
  的**可见行**区间（锚点 = 上次单选行）。
- 多选集存在时：拖拽任一选中行 = **整组移动**（组内相对 order 保持，
  落点 before/after 依次贴落；into 全部挂入目标）。右键/删除/样式操作
  未来作用于整组（本期只做移动 + 删除，其余留接口）。
- 视觉：选中行底色；锚点行加边框区分。

## 三、快捷键（树视图聚焦时）

| 键 | 动作 | 备注 |
|---|---|---|
| Tab | 选中行成为**前一可见兄弟**的子节点（降级） | 光标键已有上下移动则复用；无则 ↑↓ 先做 |
| Shift+Tab | 选中行提升一级（与父同级，插到父之后） | 根节点无效 |
| F4 | pin 开关（与 F 等价，F 保留） | |
| ↑/↓ | 树内移动选中（跨展开层，可见行序） | 已有翻页键不冲突（焦点在树时优先） |
| Ctrl+↑/↓ | 选中行同层上移/下移一位 | |
| Delete | 删除选中（多选时整组，带确认或 Ctrl 无确认） | 已有 delete 键位，扩展到树 |

**焦点判定**：树视图自身包 Focus（autofocus: false），点击树内任意行
requestFocus。键盘事件先判焦点在树 → 树消费；焦点在正文输入框 →
打字守卫先行（已有 _shouldIgnoreKeyForTyping，Tab 有 \t character 会被
挡住 ✓，编辑框内 Tab 仍是默认缩进/焦点移动，不劫持）。

## 四、快捷键注册表（自定义的接口）

```dart
/// 一个可自定义快捷键的动 作。id 稳定（设置页存它），title 供 UI 列出。
class NoteAction {
  final String id;        // 'notes.indent' / 'notes.outdent' / 'notes.pin' …
  final String title;
  final VoidCallback run;
}

class Keymap {
  /// (物理键, 修饰符集) → action id。默认值在此；设置页只改这张表。
  final Map<(LogicalKeyboardKey, Set<KeyModifier>), String> bindings;
}
```

- 宿主持一份 `Keymap`（默认 = 上表），_onKey 判焦点在树 → 查表分发。
  查不到 → 放行（现在的行为）。
- **动作与键分离**：改键只动 bindings；动作注册表（id→run）不动。
  设置页（未来）读写这张表并持久化（SharedPreferences 一个 key）。
- 阅读器既有键位（P/F/Esc/方向键翻页）不在表内——它们属于阅读区，
  焦点在树时不响应（这正是"树优先"想要的）。

## 五、不做的（出界）

- Ctrl+拖拽复制（多选移动已覆盖主场景，复制等需要时再加）
- 拖拽时的多选框（纯键盘/点击多选已够）
- 跨设备同步键位（设置页持久化即可）

## 六、测试口径（追加）

6. 多选：Ctrl 点三行 → 拖中段 → 三条都挂入目标且组内序不变。
7. Tab：行 A 在行 B 之前 → Tab 后 A.parent == B.id，order 排 B 子层尾。
8. Shift+Tab：A.parent == B.id → 提升后 A.parent == B.parent，order 紧跟 B。
9. 键表：改 'notes.pin' 绑定为 F9 → F4 无效、F9 生效（注册表单测）。
10. seq 兜底：两组 order 相同的节点，重排另一层后这两组相对序不变。
