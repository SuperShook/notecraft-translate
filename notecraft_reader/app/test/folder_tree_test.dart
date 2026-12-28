// 文件夹嵌套（parentId）在界面视角这一侧：分层取数、直属计数、同层换位。
//
// 这一层要钉的是「父文件夹里显示直属笔记本 + 子文件夹卡片」这条语义——
// 计数与取子项都不许递归，否则卡片上的「N 本」会把子孙的笔记本一起算进去。
import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft_core/notecraft_core.dart';

void main() {
  setUp(resetDemoState);
  tearDown(resetDemoState);

  /// 造「甲 → 甲之一」，返回两个视图对象。
  ({NbFolder a, NbFolder a1}) nest() {
    final NbFolder a = createFolder('甲');
    final NbFolder a1 = createFolder('甲之一');
    expect(moveFolderInto(a1.id, a.id), isTrue);
    return (a: a, a1: a1);
  }

  test('sortedFolders(parentId) 只给直属子文件夹，系统文件夹不在子层', () {
    final NbFolder a = createFolder('甲');
    final NbFolder a1 = createFolder('甲之一');
    final NbFolder a2 = createFolder('甲之二');
    final NbFolder deep = createFolder('甲之一的儿子');
    expect(moveFolderInto(a1.id, a.id), isTrue);
    expect(moveFolderInto(a2.id, a.id), isTrue);
    expect(moveFolderInto(deep.id, a1.id), isTrue);

    final List<String> kids =
        sortedFolders(0, parentId: a.id).map((NbFolder f) => f.id).toList();
    expect(kids, <String>[a1.id, a2.id]); // 孙辈不平铺上来
    expect(kids.any(kSystemFolderOrder.contains), isFalse);

    final List<String> root = sortedFolders(0).map((NbFolder f) => f.id).toList();
    expect(root.take(3).toList(), kSystemFolderOrder); // 三段序没被破坏
    expect(root.contains(a1.id), isFalse); // 子文件夹不出现在根层
    expect(root.contains(a.id), isTrue);
    expect(root.length, 10); // 9 个系统/种子 + 我建的「甲」
  });

  test('NbFolder.children 与 childFoldersOf 一致，且不含孙辈', () {
    final ({NbFolder a, NbFolder a1}) t = nest();
    final NbFolder deep = createFolder('更下一层');
    expect(moveFolderInto(deep.id, t.a1.id), isTrue);

    expect(t.a.children.map((NbFolder f) => f.id).toList(),
        hub.lib.childFoldersOf(t.a.id).map((BookFolder f) => f.id).toList());
    expect(t.a.children.map((NbFolder f) => f.id).toList(), <String>[t.a1.id]);
    expect(t.a1.children.map((NbFolder f) => f.id).toList(), <String>[deep.id]);
    expect(createFolder('空文件夹').children, isEmpty);
    expect(t.a.parentId, isNull);
    expect(t.a1.parentId, t.a.id);
    expect(t.a1.path.map((NbFolder f) => f.id).toList(), <String>[t.a.id, t.a1.id]);
  });

  test('NbFolder.count 只算直属：子文件夹里的笔记本不算进父文件夹', () {
    final ({NbFolder a, NbFolder a1}) t = nest();
    final Notebook nb = hub.svc.addNotebook('只归属子文件夹的笔记本');
    expect(hub.svc.setMembership(nb.id, t.a1.id, true), isTrue);

    expect(t.a1.count, 1);
    expect(t.a.count, 0); // 递归算的话这里会是 1
    expect(hub.lib.notebooksIn(t.a.id).length, 0);
    // 但它确实在全库、也确实只在那一个文件夹里
    expect(nb.folderIds, <String>[t.a1.id]);
  });

  test('moveFolderTo 跨层返回 false，同层换位成功', () {
    final ({NbFolder a, NbFolder a1}) t = nest();
    final NbFolder a2 = createFolder('甲之二');
    expect(moveFolderInto(a2.id, t.a.id), isTrue);
    final NbFolder root = createFolder('根层孤儿');

    // 跨层：子 → 根目标，根 → 子目标，两个方向都拒
    expect(moveFolderTo(t.a1.id, root.id), isFalse);
    expect(moveFolderTo(root.id, t.a1.id), isFalse);
    expect(t.a1.parentId, t.a.id);
    expect(root.parentId, isNull);
    // 系统文件夹仍然不给拖
    expect(moveFolderTo(kAllFolderId, 'key'), isFalse);

    // 同层换位：把后建的 a2 挪到 a1 前面
    expect(moveFolderTo(a2.id, t.a1.id, before: true), isTrue);
    expect(sortedFolders(0, parentId: t.a.id).map((NbFolder f) => f.id).toList(),
        <String>[a2.id, t.a1.id]);
    expect(moveFolderTo(a2.id, t.a1.id, before: false), isTrue);
    expect(sortedFolders(0, parentId: t.a.id).map((NbFolder f) => f.id).toList(),
        <String>[t.a1.id, a2.id]);
    expect(t.a1.parentId, t.a.id); // 换位不动 parentId
  });

  test('moveFolderInto 换父级：拒绝环，path 面包屑跟着变', () {
    final ({NbFolder a, NbFolder a1}) t = nest();
    final NbFolder deep = createFolder('更下一层');
    expect(moveFolderInto(deep.id, t.a1.id), isTrue);

    expect(moveFolderInto(t.a.id, deep.id), isFalse); // 父进子孙 = 环
    expect(moveFolderInto(t.a.id, t.a.id), isFalse); // 自己进自己
    expect(moveFolderInto(t.a.id, kAllFolderId), isFalse); // 系统文件夹不接子项
    expect(moveFolderInto(kInboxFolderId, t.a.id), isFalse); // 系统文件夹不给移
    expect(t.a.parentId, isNull);

    expect(deep.path.map((NbFolder f) => f.id).toList(),
        <String>[t.a.id, t.a1.id, deep.id]);
    expect(moveFolderInto(t.a1.id, null), isTrue);
    expect(t.a1.parentId, isNull);
    expect(deep.path.map((NbFolder f) => f.id).toList(), <String>[t.a1.id, deep.id]);
    expect(sortedFolders(0).any((NbFolder f) => f.id == t.a1.id), isTrue);
  });
}
