// 三个系统文件夹：所有笔记本 / 未被收录的笔记本 / 最近使用的笔记本。
//
// 这里钉两件事，都是用户看得见、错了又最容易事后才发现的地方：
//
//   1) 排序 —— 这三个**默认靠前**，排在所有置顶文件夹之前（哪怕置顶的是别的
//      文件夹）。用户原话：「因为前面元素是置顶的，所以放到这里，如果没有，
//      那么这两条和最近使用笔记本这三个默认靠前排列」。
//   2) 迁移 —— 用户机器上的 library.json 是在这两个文件夹存在之前落盘的，
//      里面只有 7 个文件夹；启动补种之后要变成 9 个，且原有那 7 个**一个字段
//      都不许被改**。删库重来不是可接受的答案。
import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft_core/notecraft_core.dart';

/// 老库里那 7 个文件夹的**原始**状态（照抄 2026 年的种子，也照抄用户盘上那份
/// library.json）。故意不读 kSeedFolders：这份 fixture 要钉的是「历史上真的
/// 长这样」，跟着种子一起漂就失去意义了。
typedef LegacyFolder = ({String id, String name, String icon, int color, bool system, bool pinned});

const List<LegacyFolder> kLegacyFolders = <LegacyFolder>[
  (id: 'recent', name: '最近使用的笔记本', icon: 'clock', color: 0xFF78716C, system: true, pinned: false),
  (id: 'key', name: '重点书目', icon: 'star', color: 0xFFD97706, system: false, pinned: true),
  (id: 'pol', name: '政治 / 历史', icon: 'flag', color: 0xFFE11D48, system: false, pinned: false),
  (id: 'phys', name: '物理教材', icon: 'fire', color: 0xFF0D9488, system: false, pinned: false),
  (id: 'cs', name: '计算机', icon: 'brain', color: 0xFF7C3AED, system: false, pinned: false),
  (id: 'econ', name: '经济 · 金融', icon: 'chart', color: 0xFF2563EB, system: false, pinned: false),
  (id: 'phil', name: '哲学 · 思想', icon: 'layer', color: 0xFFB45309, system: false, pinned: false),
];

/// 造一份「老库」：只有那 7 个文件夹，没有任何笔记本（文件夹是索引，空库也成立）。
Library legacyLibrary() {
  final Library l = Library();
  for (int i = 0; i < kLegacyFolders.length; i++) {
    final LegacyFolder s = kLegacyFolders[i];
    l.folders.add(BookFolder(
      id: s.id,
      name: s.name,
      icon: s.icon,
      color: s.color,
      system: s.system,
      pinned: s.pinned,
      order: i.toDouble(),
    ));
  }
  return l;
}

/// 文件夹 id → 六个字段的快照，用来逐条比对「补种有没有动过它们」。
Map<String, List<Object?>> snapshotFolders(Library l) => <String, List<Object?>>{
  for (final BookFolder f in l.folders)
    f.id: <Object?>[f.name, f.icon, f.color, f.order, f.system, f.pinned],
};

void main() {
  setUp(resetDemoState);
  tearDown(resetDemoState);

  test('新库里三个系统文件夹都在，都是 system、都不靠置顶', () {
    final List<NbFolder> all = kFolders;
    expect(all.length, 9); // 种子里那 7 个 + 补种补上的 2 个
    for (final String id in kSystemFolderOrder) {
      final NbFolder f = all.firstWhere((NbFolder x) => x.id == id);
      expect(f.isSystem, isTrue, reason: id);
      expect(f.pinned, isFalse, reason: id); // 靠固定序靠前，不靠置顶
      expect(f.editable, isFalse, reason: id); // 不许改名 / 删除 / 换图标
    }
    // 界面哨兵 'all' 不是一张真实的文件夹卡
    expect(all.any((NbFolder f) => f.id == 'all'), isFalse);
  });

  test('sortedFolders(0)：前三项正好是 allbooks/inbox/recent，置顶的 key 在后面', () {
    final List<String> ids = sortedFolders(0).map((NbFolder f) => f.id).toList();
    expect(ids.take(3).toList(), <String>[kAllFolderId, kInboxFolderId, kRecentFolderId]);
    expect(ids.length, 9);
    // 'key' 是种子里的 pinned:true —— 置顶也挤不进系统组前面
    expect(folderPinned(kFolders.firstWhere((NbFolder f) => f.id == 'key')), isTrue);
    expect(ids.indexOf('key'), greaterThan(2));
  });

  test('sortedFolders(1)（按名字）也不许把这三个排到中间', () {
    final List<NbFolder> shown = sortedFolders(1);
    expect(shown.take(3).map((NbFolder f) => f.id).toList(),
        <String>[kAllFolderId, kInboxFolderId, kRecentFolderId]);

    // 三段式里的第二段是置顶、第三段是其余，名字排序只在**每一段内部**生效：
    // 于是 'key'（pinned）排在最前，但仍在三个系统文件夹之后。
    final List<NbFolder> rest = shown.skip(3).toList();
    final int firstPlain = rest.indexWhere((NbFolder f) => !f.pinned);
    expect(firstPlain, greaterThan(0)); // 置顶那段非空，且整段在前
    expect(rest.take(firstPlain).every((NbFolder f) => f.pinned), isTrue);
    expect(rest.skip(firstPlain).any((NbFolder f) => f.pinned), isFalse);

    List<String> names(List<NbFolder> g) => g.map((NbFolder f) => f.name).toList();
    for (final List<NbFolder> g in <List<NbFolder>>[
      rest.take(firstPlain).toList(),
      rest.skip(firstPlain).toList(),
    ]) {
      expect(names(g), List<String>.of(names(g))..sort());
    }
  });

  test('老库补种：7 个文件夹启动后变 9 个，原有 7 个一个字段都没改', () {
    final Library old = legacyLibrary();
    final Map<String, List<Object?>> before = snapshotFolders(old);
    final LibraryHub h = LibraryHub()..adopt(old);

    expect(h.lib.folders.length, 9);
    expect(h.lib.folders.take(3).map((BookFolder f) => f.id).toList(), kSystemFolderOrder);
    for (final MapEntry<String, List<Object?>> e in before.entries) {
      final BookFolder now = h.lib.folders.firstWhere((BookFolder f) => f.id == e.key);
      expect(<Object?>[now.name, now.icon, now.color, now.order, now.system, now.pinned],
          e.value, reason: e.key);
    }
    // 原有 7 个的相对顺序不变（「最近」本来就在最前，仍在最前那一组里）
    expect(h.lib.folders.skip(3).map((BookFolder f) => f.id).toList(),
        <String>['key', 'pol', 'phys', 'cs', 'econ', 'phil']);
  });

  test('补种幂等，且绝不覆盖已经存在的文件夹', () {
    final LibraryHub h = LibraryHub()..adopt(legacyLibrary());
    h.adopt(h.lib); // 第二次「启动」
    expect(h.lib.folders.length, 9);

    // 用户改过的名字必须原样留着（补种只看有没有，不看叫什么）
    h.lib.folders.firstWhere((BookFolder f) => f.id == kAllFolderId).name = '我自己的书架名';
    h.adopt(h.lib);
    expect(h.lib.folders.length, 9);
    expect(h.lib.folders.firstWhere((BookFolder f) => f.id == kAllFolderId).name, '我自己的书架名');
  });

  test('notebooksIn 三条口径：全库含空笔记本、未被收录=没有归属、最近按打开时间', () {
    expect(hub.lib.notebooksIn(kAllFolderId).length, hub.lib.notebooks.length);
    expect(kFolders.firstWhere((NbFolder f) => f.id == kAllFolderId).count,
        hub.lib.notebooks.length);

    expect(hub.lib.notebooksIn(kInboxFolderId).every((Notebook n) => n.folderIds.isEmpty),
        isTrue);

    // 新造一个没归属的笔记本：进「未被收录」，也进「所有笔记本」
    final Notebook orphan = hub.svc.addNotebook('没归属的新笔记本');
    expect(hub.lib.notebooksIn(kInboxFolderId).any((Notebook n) => n.id == orphan.id), isTrue);
    expect(hub.lib.notebooksIn(kAllFolderId).any((Notebook n) => n.id == orphan.id), isTrue);

    // 挂上文件夹就离开「未被收录」，但仍在「所有笔记本」里
    final BookFolder tmp = hub.svc.addFolder('临时');
    expect(hub.svc.setMembership(orphan.id, tmp.id, true), isTrue);
    expect(hub.lib.notebooksIn(kInboxFolderId).any((Notebook n) => n.id == orphan.id), isFalse);
    expect(hub.lib.notebooksIn(kAllFolderId).any((Notebook n) => n.id == orphan.id), isTrue);

    // 种子笔记本都有打开时间且都不是空笔记本 —— 「最近」不该是空的
    expect(hub.lib.notebooksIn(kRecentFolderId), isNotEmpty);
  });
}
