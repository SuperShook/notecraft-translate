/// 系统文件夹的取数口径。
///
/// 三个系统文件夹里有两个是后加的（「所有笔记本」「未被收录的笔记本」），第三个
/// 是早就有的「最近使用的笔记本」。它们与普通文件夹的区别是**都不看
/// Notebook.folderIds**：各自现算。界面的文件格、卡片计数、详情窗左侧预览都读
/// Library.notebooksIn，口径错一条三处一起错 —— 这里逐条钉死。
import 'package:notecraft_core/notecraft_core.dart';
import 'package:test/test.dart';

/// 三个笔记本：一个挂了文件夹、一个没挂、一个空笔记本（一本都没选）。
({Library lib, LibraryService svc, Notebook filed, Notebook loose, Notebook blank})
    fixture() {
  final Library lib = Library();
  final LibraryService svc = LibraryService(lib);
  final BookFolder pol = svc.addFolder('政治 / 历史');
  // 「最近」不收空笔记本（isEmpty = 一本都没选），所以前两个得真的挂一本书；
  // 「空笔记本」故意一本都不挂 —— 它是「所有笔记本收、最近不收」的那条边。
  final Book bk = svc.importBook(fileName: 'x.pdf', pageCount: 100, sizeBytes: 1024);
  final Notebook filed =
      svc.addNotebook('有归属的', bookIds: <String>[bk.id], folderIds: <String>[pol.id]);
  final Notebook loose = svc.addNotebook('没归属的', bookIds: <String>[bk.id]);
  final Notebook blank = svc.addNotebook('空笔记本');
  return (lib: lib, svc: svc, filed: filed, loose: loose, blank: blank);
}

void main() {
  group('三个系统文件夹的取数', () {
    test('所有笔记本：全库都在，空笔记本也算', () {
      final f = fixture();
      expect(
        f.lib.notebooksIn(kAllFolderId).map((Notebook n) => n.id).toList(),
        <String>[f.filed.id, f.loose.id, f.blank.id],
      );
    });

    test('所有笔记本返回的是副本：改它不影响库', () {
      final f = fixture();
      f.lib.notebooksIn(kAllFolderId).clear();
      expect(f.lib.notebooks.length, 3);
    });

    test('未被收录的笔记本：只收 folderIds 为空的那些', () {
      final f = fixture();
      expect(
        f.lib.notebooksIn(kInboxFolderId).map((Notebook n) => n.id).toList(),
        <String>[f.loose.id, f.blank.id],
      );
    });

    test('挂上文件夹就离开未被收录，摘掉又回来', () {
      final f = fixture();
      final String fid = f.lib.folders.single.id;
      expect(f.svc.setMembership(f.loose.id, fid, true), isTrue);
      expect(
        f.lib.notebooksIn(kInboxFolderId).map((Notebook n) => n.id).toList(),
        <String>[f.blank.id],
      );
      expect(f.svc.setMembership(f.loose.id, fid, false), isTrue);
      expect(
        f.lib.notebooksIn(kInboxFolderId).map((Notebook n) => n.id).toList(),
        <String>[f.loose.id, f.blank.id],
      );
    });

    test('最近使用的笔记本：按上次打开时间倒序，空笔记本与没开过的不收', () {
      final f = fixture();
      f.filed.lastOpenedAt = DateTime(2026, 10, 2);
      f.loose.lastOpenedAt = DateTime(2026, 10, 1);
      f.blank.lastOpenedAt = DateTime(2026, 10, 3); // 开过，但它是空笔记本
      expect(
        f.lib.notebooksIn(kRecentFolderId).map((Notebook n) => n.id).toList(),
        <String>[f.filed.id, f.loose.id],
      );
    });

    test('三个 id 互不相同，也都不等于界面哨兵 all', () {
      expect(<String>{kAllFolderId, kInboxFolderId, kRecentFolderId, 'all'}.length, 4);
      expect(kAllFolderId, 'allbooks');
      expect(kInboxFolderId, 'inbox');
    });
  });
}
