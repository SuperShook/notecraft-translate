// 拖拽归属（move / copy / clear）与拖文件导入 —— 界面最后两个动作落到库上的样子。
//
// 这一层有两条规矩要钉死：
//   1. 文件夹是**索引**，所以「移动」= 先把旧的摘干净再加一条，「复制」= 只加一条；
//   2. 同一份文件拖两次只该多出一个笔记本 —— 去重漏了，书架上就会出现两个
//      封面一模一样、进度各自算的卡片，用户根本分不清在读哪一本。
import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft_core/notecraft_core.dart';

/// 拖进来的一条文件元数据，和 importBooksAt 的入参逐字段对齐。
typedef DropFile = ({String path, String name, int sizeBytes, DateTime? fileTime});

void main() {
  setUp(resetDemoState);
  tearDown(resetDemoState);

  /// 造一条「被拖进来的文件」。大小未知给 0、时间未知给 null —— 真实那条
  /// 路径上，拿不到 stat 的调用方就是这么传的。
  DropFile drop(String name, {String dir = r'D:\拖进来的'}) =>
      (path: '$dir/$name', name: name, sizeBytes: 0, fileTime: null);

  test('moveNotebookToFolder：从两个归属挪走，只剩目标那一个', () {
    final NbFolder jia = createFolder('甲');
    final NbFolder yi = createFolder('乙');
    final Notebook nb = hub.svc.addNotebook('两处归属');
    expect(hub.svc.setMembership(nb.id, jia.id, true), isTrue);
    expect(hub.svc.setMembership(nb.id, yi.id, true), isTrue);

    expect(moveNotebookToFolder(nb.id, jia.id), isTrue);
    expect(nb.folderIds, <String>[jia.id]); // 乙被摘掉，甲没被摘掉再重加
    expect(hub.lib.notebooksIn(yi.id), isEmpty);
    expect(hub.lib.notebooksIn(jia.id).single.id, nb.id);
  });

  test('moveNotebookToFolder：目标已是唯一归属 -> false，一个字段都不动', () {
    final NbFolder jia = createFolder('甲');
    final Notebook nb = hub.svc.addNotebook('只属于甲');
    expect(hub.svc.setMembership(nb.id, jia.id, true), isTrue);

    expect(moveNotebookToFolder(nb.id, jia.id), isFalse);
    expect(nb.folderIds, <String>[jia.id]);
  });

  test('copyNotebookToFolder：保留原有归属并新增；已属于目标 -> false', () {
    final NbFolder jia = createFolder('甲');
    final NbFolder yi = createFolder('乙');
    final Notebook nb = hub.svc.addNotebook('复制归属');
    expect(hub.svc.setMembership(nb.id, jia.id, true), isTrue);

    expect(copyNotebookToFolder(nb.id, yi.id), isTrue);
    expect(nb.folderIds, <String>[jia.id, yi.id]); // 甲还在 —— 这才是「复制」
    expect(copyNotebookToFolder(nb.id, yi.id), isFalse); // 已经在乙里
    expect(copyNotebookToFolder(nb.id, jia.id), isFalse);
    expect(nb.folderIds.length, 2);
  });

  test('clearNotebookFolders：移空；本来就没归属 -> false，笔记本还在', () {
    final NbFolder jia = createFolder('甲');
    final NbFolder yi = createFolder('乙');
    final Notebook nb = hub.svc.addNotebook('清空归属');
    expect(hub.svc.setMembership(nb.id, jia.id, true), isTrue);
    expect(hub.svc.setMembership(nb.id, yi.id, true), isTrue);

    expect(clearNotebookFolders(nb.id), isTrue);
    expect(nb.folderIds, isEmpty);
    expect(hub.lib.notebooksIn(jia.id), isEmpty);
    expect(clearNotebookFolders(nb.id), isFalse); // 本来就已经是空的
    expect(kBooks.any((Nb b) => b.id == nb.id), isTrue); // 只摘归属，不删本子
  });

  test('move / copy / clear：不认识的 id 一律 false', () {
    final Notebook nb = hub.svc.addNotebook('无归属');
    expect(moveNotebookToFolder(nb.id, '不存在的文件夹'), isFalse);
    expect(copyNotebookToFolder(nb.id, '不存在的文件夹'), isFalse);
    expect(moveNotebookToFolder('不存在的笔记本', kAllFolderId), isFalse);
    expect(copyNotebookToFolder('不存在的笔记本', kAllFolderId), isFalse);
    expect(clearNotebookFolders('不存在的笔记本'), isFalse);
    expect(nb.folderIds, isEmpty);
  });

  test('importBooksAt：只认 .epub/.pdf（大小写不敏感），.txt/.md 跳过', () {
    final int books0 = hub.lib.books.length;
    final int nbs0 = hub.lib.notebooks.length;
    final List<Nb> got = importBooksAt(files: <DropFile>[
      drop('政府论.epub'),
      drop('灯塔史.PDF'),
      drop('随手记.txt'),
      drop('大纲.md'),
      drop('没有扩展名'),
    ]);

    expect(got.length, 2);
    expect(got.map((Nb b) => b.title).toList(), <String>['政府论', '灯塔史']);
    expect(hub.lib.books.length, books0 + 2); // 被跳过的三条没进书库
    expect(hub.lib.notebooks.length, nbs0 + 2);
    expect(hub.lib.books.any((Book b) => b.fileName == '随手记.txt'), isFalse);
    expect(hub.lib.books.any((Book b) => b.fileName == '没有扩展名'), isFalse);
  });

  test('importBooksAt：同一份文件拖两次只有一本 Book 一个笔记本，第二次还回同一个 Nb', () {
    final DropFile f = drop('同一份.epub');
    final int books0 = hub.lib.books.length;
    final int nbs0 = hub.lib.notebooks.length;

    final List<Nb> first = importBooksAt(files: <DropFile>[f]);
    final List<Nb> second = importBooksAt(files: <DropFile>[f]);

    expect(hub.lib.books.length, books0 + 1); // 书只多一本
    expect(hub.lib.notebooks.length, nbs0 + 1); // 笔记本也只多一个
    expect(second.single.id, first.single.id);
    expect(second.single.nb, same(first.single.nb)); // 真是同一个对象
    expect(first.single.primaryBookId, isNotNull); // 主力书已设
    expect(second.single.primaryBookId, first.single.primaryBookId);
  });

  test('importBooksAt：传 folderId 归属正确，不传则无归属', () {
    final NbFolder jia = createFolder('甲');
    final List<Nb> inFolder =
        importBooksAt(files: <DropFile>[drop('归属甲的.epub')], folderId: jia.id);
    final List<Nb> loose = importBooksAt(files: <DropFile>[drop('没归属的.pdf')]);

    expect(inFolder.single.folderIds, <String>[jia.id]);
    expect(hub.lib.notebooksIn(jia.id).single.id, inFolder.single.id);
    expect(loose.single.folderIds, isEmpty);
  });

  test('importBooksAt：已有主力书的笔记本被复用，并顺手补上归属', () {
    final NbFolder jia = createFolder('甲');
    final DropFile f = drop('复用.epub');
    final List<Nb> first = importBooksAt(files: <DropFile>[f]);
    expect(first.single.folderIds, isEmpty);
    final int nbs0 = hub.lib.notebooks.length;

    final List<Nb> again = importBooksAt(files: <DropFile>[f], folderId: jia.id);
    expect(again.single.id, first.single.id); // 没有新建
    expect(hub.lib.notebooks.length, nbs0);
    expect(first.single.folderIds, <String>[jia.id]); // 复用那次顺手归属
  });

  test('importBooksAt：笔记本名 = 去最后一个扩展名，顺序与输入一致；去空了给默认名', () {
    final List<Nb> got = importBooksAt(files: <DropFile>[
      drop('政府论·下.epub'),
      drop('a.b.pdf'),
      (path: r'D:\桌面\实打实的.EPUB', name: '实打实的.EPUB', sizeBytes: 7, fileTime: null),
      (path: r'D:\桌面\.epub', name: '.epub', sizeBytes: 0, fileTime: null),
    ]);

    expect(got.map((Nb b) => b.title).toList(), <String>['政府论·下', 'a.b', '实打实的', '未命名笔记本']);
    // 去重看的是**完整路径**，不是文件名：同名不同路径是两本书。
    expect(got.map((Nb b) => b.id).toSet().length, 4);
  });

  test('importBooksAt：空列表 = 空结果，什么都不动', () {
    final int books0 = hub.lib.books.length;
    final int nbs0 = hub.lib.notebooks.length;
    expect(importBooksAt(files: <DropFile>[]), isEmpty);
    expect(hub.lib.books.length, books0);
    expect(hub.lib.notebooks.length, nbs0);
  });
}
