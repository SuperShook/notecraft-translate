/// 文件夹嵌套（parentId）。
///
/// 文件夹和摘录大纲是同一套做法：一张**扁平表 + parentId**，不是嵌套结构。
/// 这一层要守住四件事：老文件（没有 parentId 这个键）读回来就在根层、取子项
/// 只给直属且按 order、面包屑从根到它、以及**坏数据不能把界面转死**。
import 'package:notecraft_core/notecraft_core.dart';
import 'package:test/test.dart';

/// 一棵三层树。order 故意与创建顺序错开，好钉「按 order 排」而不是「按插入序」。
Library threeLevels() {
  final Library lib = Library();
  lib.folders.addAll(<BookFolder>[
    BookFolder(id: 'a', name: '甲', order: 1),
    BookFolder(id: 'b', name: '乙', order: 9),
    BookFolder(id: 'a2', name: '甲之二', order: 3, parentId: 'a'),
    BookFolder(id: 'a1', name: '甲之一', order: 2, parentId: 'a'),
    BookFolder(id: 'a1x', name: '甲之一的孩子', order: 1, parentId: 'a1'),
  ]);
  return lib;
}

List<String> idsOf(List<BookFolder> fs) => fs.map((BookFolder f) => f.id).toList();

List<String> nbIdsOf(List<Notebook> ns) => ns.map((Notebook n) => n.id).toList();

/// 整库快照：用来钉「拒绝的时候一个字都没改」。
Map<String, List<Object?>> snap(Library l) => <String, List<Object?>>{
  for (final BookFolder f in l.folders)
    f.id: <Object?>[f.name, f.parentId, f.order, f.system, f.pinned],
};

void main() {
  group('文件夹嵌套', () {
    test('整库往返后 parentId 还在', () {
      final Library back =
          LibraryCodec.decode(LibraryCodec.encode(threeLevels()));
      expect(back.folderById('a')!.parentId, isNull);
      expect(back.folderById('a1')!.parentId, 'a');
      expect(back.folderById('a1x')!.parentId, 'a1');
      expect(idsOf(back.childFoldersOf('a')), <String>['a1', 'a2']);
    });

    test('根层不写 parentId 键：老文件读回来就是根层，不用迁移', () {
      final Map<String, dynamic> json = LibraryCodec.encode(threeLevels());
      final List<dynamic> folders = json['folders'] as List<dynamic>;
      Map<String, dynamic> at(String id) => folders
          .cast<Map<String, dynamic>>()
          .firstWhere((Map<String, dynamic> f) => f['id'] == id);
      expect(at('a').containsKey('parentId'), isFalse);
      expect(at('a1')['parentId'], 'a');
      // 手写一张「老文件」：没有这个键，也没有 version 之外的新东西。
      final Library old = LibraryCodec.decode(<String, dynamic>{
        'version': 5,
        'folders': <dynamic>[
          <String, dynamic>{'id': 'o1', 'name': '老文件夹', 'order': 1.0},
        ],
      });
      expect(old.folders.single.parentId, isNull);
      expect(idsOf(old.childFoldersOf(null)), <String>['o1']);
      expect(old.folderAncestors('o1').single.id, 'o1');
    });

    test('childFoldersOf 只给直属，且按 order 升序', () {
      final Library lib = threeLevels();
      expect(idsOf(lib.childFoldersOf(null)), <String>['a', 'b']);
      // a2 的 order(3) 比 a1(2) 大，虽然它先被写进表里
      expect(idsOf(lib.childFoldersOf('a')), <String>['a1', 'a2']);
      // 孙辈不平铺进爷爷层
      expect(idsOf(lib.childFoldersOf('a1')), <String>['a1x']);
      expect(lib.childFoldersOf('a1x'), isEmpty);
      expect(lib.childFoldersOf('没这个文件夹'), isEmpty);
    });

    test('folderAncestors：从根到它自己（含它）', () {
      final Library lib = threeLevels();
      expect(idsOf(lib.folderAncestors('a1x')), <String>['a', 'a1', 'a1x']);
      expect(idsOf(lib.folderAncestors('a1')), <String>['a', 'a1']);
      expect(idsOf(lib.folderAncestors('a')), <String>['a']);
      expect(lib.folderAncestors('没这个文件夹'), isEmpty);
    });

    test('isDescendantFolder：子孙为真、自己和旁支为假', () {
      final Library lib = threeLevels();
      expect(lib.isDescendantFolder('a1x', 'a'), isTrue);
      expect(lib.isDescendantFolder('a1', 'a'), isTrue);
      expect(lib.isDescendantFolder('a', 'a'), isFalse);
      expect(lib.isDescendantFolder('b', 'a'), isFalse);
      expect(lib.isDescendantFolder('a', 'a1'), isFalse);
      expect(lib.isDescendantFolder('没这个文件夹', 'a'), isFalse);
    });

    test('环形数据不死循环：A→B→A 与自己指自己都能活着返回', () {
      final Library lib = Library();
      lib.folders.addAll(<BookFolder>[
        BookFolder(id: 'x', name: 'x', order: 1, parentId: 'y'),
        BookFolder(id: 'y', name: 'y', order: 2, parentId: 'x'),
        BookFolder(id: 'z', name: 'z', order: 3, parentId: 'z'),
      ]);
      expect(idsOf(lib.folderAncestors('x')), <String>['y', 'x']);
      expect(idsOf(lib.folderAncestors('z')), <String>['z']);
      expect(lib.isDescendantFolder('x', 'y'), isTrue);
      expect(lib.isDescendantFolder('y', 'x'), isTrue);
      // 自己指自己：不停在死循环里，也不再往上前进
      expect(lib.folderAncestors('z').length, 1);
    });

    test('setFolderParent 成功：只改 parentId，order 一个都没动', () {
      final Library lib = threeLevels();
      final LibraryService svc = LibraryService(lib);
      final Map<String, List<Object?>> before = snap(lib);
      expect(svc.setFolderParent('b', 'a'), isTrue);
      expect(lib.folderById('b')!.parentId, 'a');
      expect(lib.folderById('b')!.order, before['b']![2]);
      expect(idsOf(lib.childFoldersOf('a')), <String>['a1', 'a2', 'b']);
      expect(idsOf(lib.folderAncestors('b')), <String>['a', 'b']);
      expect(lib.folders.length, 5);
    });

    test('setFolderParent 的六条拒绝路径：全部返回 false 且一个字没改', () {
      final Library lib = threeLevels();
      final LibraryService svc = LibraryService(lib);
      lib.folders.add(BookFolder(id: 'sys', name: '未被收录', order: 5, system: true));
      final Map<String, List<Object?>> before = snap(lib);

      expect(svc.setFolderParent('没这个文件夹', 'a'), isFalse, reason: '自己不存在');
      expect(svc.setFolderParent('b', '没这个文件夹'), isFalse, reason: '目标不存在');
      expect(svc.setFolderParent('b', 'sys'), isFalse, reason: '目标是系统文件夹');
      expect(svc.setFolderParent('sys', 'a'), isFalse, reason: '自己是系统文件夹');
      expect(svc.setFolderParent('a', 'a'), isFalse, reason: '移到自己');
      expect(svc.setFolderParent('a', 'a1x'), isFalse, reason: '移进自己的子孙');
      expect(svc.setFolderParent('a1', 'a'), isFalse, reason: '父级没变（等于没移）');

      expect(snap(lib), before);
      expect(idsOf(lib.folderAncestors('a1x')), <String>['a', 'a1', 'a1x']);
      expect(svc.setFolderParent('a1', null), isTrue, reason: '移回根层');
      expect(idsOf(lib.folderAncestors('a1x')), <String>['a1', 'a1x']);
    });

    test('删文件夹把子文件夹提升到根层，笔记本一个不丢', () {
      final Library lib = threeLevels();
      final LibraryService svc = LibraryService(lib);
      final Notebook nb = svc.addNotebook('甲之一里的本子');
      svc.setMembership(nb.id, 'a1', true);
      expect(nbIdsOf(lib.notebooksIn('a1')), <String>[nb.id]);

      expect(svc.removeFolder('a'), isTrue);

      expect(lib.folderById('a'), isNull, reason: '被删的那个真的走了');
      expect(lib.folderById('a1')!.parentId, isNull, reason: '子文件夹升到根层，不是跟着消失');
      expect(lib.folderById('a2')!.parentId, isNull);
      expect(idsOf(lib.childFoldersOf(null)), <String>['a1', 'a2', 'b'],
          reason: '根层看得见它们（order：a1=2 < a2=3 < b=9）');
      expect(idsOf(lib.folderAncestors('a1')), <String>['a1'], reason: '面包屑只剩它自己');
      expect(nbIdsOf(lib.notebooksIn('a1')), <String>[nb.id], reason: '笔记本还在，没被连坐');
      expect(nb.folderIds, <String>['a1'], reason: '归属也没动');
    });

    test('删掉上层：甲之一升到根层，更下面的孩子仍挂在甲之一下', () {
      final Library lib = threeLevels();
      final LibraryService svc = LibraryService(lib);
      final Notebook nb = svc.addNotebook('最底下的本子');
      svc.setMembership(nb.id, 'a1x', true);

      // 甲 › 甲之一 › 甲之一的孩子：删掉甲。
      expect(svc.removeFolder('a'), isTrue);

      expect(idsOf(lib.folderAncestors('a1x')), <String>['a1', 'a1x'],
          reason: '甲之一升到根层，甲之一的孩子一个没动');
      expect(lib.folderById('a1')!.parentId, isNull);
      expect(lib.folderById('a1x')!.parentId, 'a1');
      expect(nbIdsOf(lib.notebooksIn('a1x')), <String>[nb.id]);

      // 真·中间层：只提升**直属**一层，不是递归把整棵子树拍平到根层。
      expect(svc.removeFolder('a1'), isTrue);
      expect(lib.folderById('a1x')!.parentId, isNull, reason: 'a1 的直属子项升到根层');
      expect(nbIdsOf(lib.notebooksIn('a1x')), <String>[nb.id], reason: '升层不影响笔记本归属');
      expect(nb.folderIds, <String>['a1x']);
    });
  });
}
