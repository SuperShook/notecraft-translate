/// 探针 v2：多指针 + 引用计数语义（纠正 v1 的两处错误叙述）
///
/// 跑法（packages/notecraft_core 下）：  dart run tool/multipointer_probe.dart
library;

import 'package:notecraft_core/notecraft_core.dart';

void title(String s) {
  print('');
  print('=' * 74);
  print(s);
  print('=' * 74);
}

void say(String s) => print('  ' + s);

int pointersOf(Library lib, String markupId) {
  int n = 0;
  for (final Notebook nb in lib.notebooks) {
    n += nb.outline.where((OutlineNode x) => x.markupId == markupId).length;
  }
  return n;
}

void main() {
  final Library lib = Library();
  final LibraryService svc = LibraryService(lib);
  final Book a = svc.importBook(fileName: 'A.pdf', pageCount: 300, sizeBytes: 1);
  final Book b = svc.importBook(fileName: 'B.pdf', pageCount: 200, sizeBytes: 2);
  svc.addNotebook('只有 A', bookIds: <String>[a.id]);
  final wb = svc.addNotebook('只有 B', bookIds: <String>[b.id]);
  final wab = svc.addNotebook('A 和 B', bookIds: <String>[a.id, b.id]);

  title('① 一条笔记，两个指针：一个挂 A 树下，一个挂 B 树下');
  // 老家是 A
  final Markup note = Markup(
    id: 'mk_shared', bookId: a.id, page: 5, kind: MarkupKind.highlight,
    text: '跨书引用的笔记', rects: <Rect4>[Rect4(10, 20, 80, 12)],
  );
  lib.markups.add(note);
  // 指针1：挂在「A 和 B」本子的 A 树下
  wab.outline.add(OutlineNode(id: 'nd_inA', title: '挂在 A 树下', markupId: note.id));
  // 指针2：挂在「只有 B」本子的树里（这是关键场景：老家 A，但这里没有 A）
  wb.outline.add(OutlineNode(id: 'nd_inB', title: '挂在 B 树下', markupId: note.id));

  say('笔记老家书：' + (note.bookId ?? '无'));
  say('全库指针数：' + pointersOf(lib, note.id).toString());
  print('');
  say('逐个笔记本看：');
  for (final Notebook nb in lib.notebooks) {
    final List<OutlineNode> nodes = nb.outline.where((OutlineNode n) => n.markupId == note.id).toList();
    final bool visible = lib.markupsOf(nb).any((Markup m) => m.id == note.id);
    if (nodes.isEmpty) {
      say('  《' + nb.name + '》：树上没挂；笔记列表里' + (visible ? '看得见' : '看不见'));
    } else {
      for (final OutlineNode n in nodes) {
        say('  《' + nb.name + '》：节点「' + n.title + '」状态 = ' + lib.noteStateOf(nb, n).name +
            '；笔记列表里' + (visible ? '看得见' : '看不见'));
      }
    }
  }
  print('');
  say('→ 真正的结论（v1 我写错了，这里纠正）：');
  say('  · 老家是 A。「只有 B」本子里那个指针 → externalRef（灰）；');
  say('    但**笔记列表里也看不见它**（markupsOf 按书过滤，B 本子没有 A）。');
  say('  · 「A 和 B」本子里那个指针 → live（两本书都在，看得见）。');
  say('  · 所以「挂到 B 树下」在 B 独占本子里**是灰的、且列表里看不到** —— 这就是跨书挂载的真实代价。');

  title('② ★ 关键纠正：删光所有指针，笔记会消失吗？');
  say('删之前：全库指针 ' + pointersOf(lib, note.id).toString() + ' 个');
  svc.removeOutlineNode(wab.id, 'nd_inA');
  svc.removeOutlineNode(wb.id, 'nd_inB');
  say('删光之后：全库指针 ' + pointersOf(lib, note.id).toString() + ' 个');
  say('笔记还在库里吗？' + (lib.markupById(note.id) != null ? '在' : '没了'));
  print('');
  say('它还被谁看得见？逐个本子查：');
  bool anyVisible = false;
  for (final Notebook nb in lib.notebooks) {
    final bool visible = lib.markupsOf(nb).any((Markup m) => m.id == note.id);
    if (visible) anyVisible = true;
    say('  《' + nb.name + '》：' + (visible ? '看得见（在笔记列表里）' : '看不见'));
  }
  print('');
  say('→ **v1 我在这里写错了，必须纠正**：');
  say('  书级笔记（bookId 有值）是按**书**可见的，不是按指针可见的。');
  say('  删光指针后，凡是含这本书的笔记本，**笔记列表里仍然看得见它** —— 只是树上没有位置了。');
  say('  所以它**不是幽灵**（' + (anyVisible ? '确实仍可见 ✔' : '不可见') + '）。');
  print('');
  say('真正的幽灵只出现在另一种情况：');
  say('  · 这条笔记的 bookId 指向的书**不在任何笔记本里**，且没有指针 → 才真的谁也看不见。');
  NotebooK_placeholder();

  title('③ 引用计数方案的影响（基于上面的真实语义）');
  say('如果按「最后一条指针删掉就真删笔记」来实现：');
  say('  · 对**书级笔记**：删指针会顺手删掉一条**仍在笔记列表里可见**的笔记 → 用户会认为笔记莫名消失。');
  say('  · 对**笔记本级笔记**（notebookId 有值）：指针删光后它确实只在本子列表里可见，删掉影响小一些。');
  print('');
  say('→ 所以引用计数**不能无条件套用**，必须分两类：');
  say('    书级笔记：删除指针 ≠ 删除笔记（笔记按书存活）');
  say('    笔记本级/无主笔记：可以考虑引用计数');

  title('④ 结论');
  say('1. 一条笔记挂多处：现有模型**允许**（无唯一性约束），已实测 2 个指针并存。');
  say('2. 跨书挂载的真实代价：在老家书不存在于该笔记本时，指针是 externalRef（灰），且笔记列表看不见。');
  say('3. 删光指针**不会**让书级笔记消失（它按书可见）—— v1 说法错误，已纠正。');
  say('4. 引用计数只对「笔记本级/无主笔记」有意义；对书级笔记会造成「莫名删除」。');
  print('');
}

void NotebooK_placeholder() {}