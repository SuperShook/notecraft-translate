/// 超链接对象模型（[BookLink] / [LinkAnchor]）的测试。
///
/// 链接和摘录一样挂在**书**上（[BookLink.bookId]）：它讲的是「这本书的第 12 页
/// 和这本书的第 30 页有关系」，所以家在库上、跟着书走，含这本书的每个笔记本
/// 看到的是同一条。锚点坐标是 0..1 归一化的 —— 窗口尺寸、页面缩放变了，
/// 链接还落在同一处。
import 'dart:convert';

import 'package:notecraft_core/notecraft_core.dart';
import 'package:test/test.dart';

LinkAnchor pageAnchor(String bookId, int page, double x, double y) => LinkAnchor(
      kind: LinkTargetKind.bookPage,
      bookId: bookId,
      page: page,
      x: x,
      y: y,
    );

Map<String, dynamic> copyOf(Map<String, dynamic> j) =>
    jsonDecode(jsonEncode(j)) as Map<String, dynamic>;

({LibraryService svc, Book book, Book other}) makeLib() {
  final LibraryService svc = LibraryService(Library());
  final Book book = svc.importBook(fileName: 'a.pdf', pageCount: 100);
  final Book other = svc.importBook(fileName: 'b.pdf', pageCount: 50);
  svc.addNotebook('A', bookIds: <String>[book.id]);
  return (svc: svc, book: book, other: other);
}

void main() {
  group('锚点：四种指向都能往返', () {
    test('bookPage：书 + 页 + 归一化坐标', () {
      final LinkAnchor a = LinkAnchor(
        kind: LinkTargetKind.bookPage,
        bookId: 'bk_1',
        page: 12,
        x: 0.25,
        y: 0.75,
      );
      final LinkAnchor back = LinkAnchor.fromJson(copyOf(a.toJson()));

      expect(back.kind, LinkTargetKind.bookPage);
      expect(back.bookId, 'bk_1');
      expect(back.page, 12);
      expect(back.x, 0.25);
      expect(back.y, 0.75);
      expect(back, a, reason: '值相等');
    });

    test('notebookElement：笔记本 + 元素 id（没有页码的东西也能连）', () {
      final LinkAnchor a = LinkAnchor(
        kind: LinkTargetKind.notebookElement,
        notebookId: 'nb_3',
        elementId: 'el_9',
      );
      final LinkAnchor back = LinkAnchor.fromJson(copyOf(a.toJson()));

      expect(back.kind, LinkTargetKind.notebookElement);
      expect(back.notebookId, 'nb_3');
      expect(back.elementId, 'el_9');
      expect(back.bookId, isNull);
      expect(back, a);
    });

    test('externalUrl：网址原样往返', () {
      final LinkAnchor a = LinkAnchor(
        kind: LinkTargetKind.externalUrl,
        url: 'https://example.com/a?b=1&c=2',
      );
      final LinkAnchor back = LinkAnchor.fromJson(copyOf(a.toJson()));

      expect(back.kind, LinkTargetKind.externalUrl);
      expect(back.url, 'https://example.com/a?b=1&c=2');
      expect(back, a);
    });

    test('filePath：本机路径原样往返', () {
      final LinkAnchor a = LinkAnchor(
        kind: LinkTargetKind.filePath,
        url: r'D:\books\政府论\notes.md',
      );
      final LinkAnchor back = LinkAnchor.fromJson(copyOf(a.toJson()));

      expect(back.kind, LinkTargetKind.filePath);
      expect(back.url, r'D:\books\政府论\notes.md');
      expect(back, a);
    });

    test('未知 kind 名字退回 bookPage，不崩', () {
      expect(linkTargetKindFromName('没这个类型'), LinkTargetKind.bookPage);
      expect(linkTargetKindFromName(null), LinkTargetKind.bookPage);
      final LinkAnchor back = LinkAnchor.fromJson(<String, dynamic>{
        'kind': 'futureKind',
        'page': 3,
      });
      expect(back.kind, LinkTargetKind.bookPage);
      expect(back.page, 3);
      expect(back.x, 0);
      expect(back.y, 0);
    });

    test('坐标是 0..1 归一化：页面尺寸变了还落在同一处', () {
      final LinkAnchor a = pageAnchor('bk_1', 3, 0.25, 0.5);

      expect(800 * a.x, 200);
      expect(1200 * a.x, 300, reason: '换宽度后比例不变，仍在横向 1/4 处');
      expect(600 * a.y, 300);
      expect(900 * a.y, 450);
    });

    test('值相等：字段一样就相等，任一字段不同就不等', () {
      final LinkAnchor a = pageAnchor('bk_1', 3, 0.25, 0.5);
      final LinkAnchor same = pageAnchor('bk_1', 3, 0.25, 0.5);
      expect(a, same);
      expect(a.hashCode, same.hashCode);
      expect(a == pageAnchor('bk_1', 4, 0.25, 0.5), isFalse);
      expect(a == pageAnchor('bk_1', 3, 0.3, 0.5), isFalse);
      expect(a == pageAnchor('bk_2', 3, 0.25, 0.5), isFalse);
      expect(a == LinkAnchor(kind: LinkTargetKind.bookPage, bookId: 'bk_1', page: 3, x: 0.25, y: 0.5),
          isTrue);
    });

    test('BookLink 的 created / updatedAt 默认为非空，updated 读得到', () {
      final BookLink l = BookLink(
        id: 'lk_1',
        bookId: 'bk_1',
        from: pageAnchor('bk_1', 1, 0.1, 0.1),
        to: pageAnchor('bk_1', 2, 0.2, 0.2),
      );
      expect(l.created, isNotNull);
      expect(l.updatedAt, isNotNull);
      expect(l.updated, l.updatedAt);
    });
  });

  group('链接的增删改', () {
    test('addLink 落在库上，id 用 lk 前缀', () {
      final t = makeLib();
      final BookLink l = t.svc.addLink(
        bookId: t.book.id,
        from: pageAnchor(t.book.id, 1, 0.1, 0.1),
        to: pageAnchor(t.book.id, 2, 0.2, 0.2),
      );

      expect(l.id.startsWith('lk'), isTrue, reason: 'id 前缀是 lk');
      expect(t.svc.library.links.single.id, l.id);
      expect(l.bookId, t.book.id);
    });

    test('linksOf 只回这本书的，顺序 = 添加顺序', () {
      final t = makeLib();
      final BookLink mine = t.svc.addLink(
        bookId: t.book.id,
        from: pageAnchor(t.book.id, 1, 0.1, 0.1),
        to: pageAnchor(t.book.id, 2, 0.2, 0.2),
      );
      t.svc.addLink(
        bookId: t.other.id,
        from: pageAnchor(t.other.id, 1, 0.5, 0.5),
        to: pageAnchor(t.other.id, 2, 0.6, 0.6),
      );
      final BookLink third = t.svc.addLink(
        bookId: t.book.id,
        from: pageAnchor(t.book.id, 9, 0.3, 0.3),
        to: pageAnchor(t.book.id, 10, 0.4, 0.4),
      );

      final List<String> ids = t.svc.library.linksOf(t.book.id).map((l) => l.id).toList();
      expect(ids, <String>[mine.id, third.id]);
      expect(t.svc.library.linksOf('bk_不存在'), isEmpty);
    });

    test('linkById 找得到，找不到给 null', () {
      final t = makeLib();
      final BookLink l = t.svc.addLink(
        bookId: t.book.id,
        from: pageAnchor(t.book.id, 1, 0.1, 0.1),
        to: pageAnchor(t.book.id, 2, 0.2, 0.2),
      );

      expect(t.svc.library.linkById(l.id)!.id, l.id);
      expect(t.svc.library.linkById('lk_不存在'), isNull);
    });

    test('removeLink：删掉返回 true，再删返回 false', () {
      final t = makeLib();
      final BookLink l = t.svc.addLink(
        bookId: t.book.id,
        from: pageAnchor(t.book.id, 1, 0.1, 0.1),
        to: pageAnchor(t.book.id, 2, 0.2, 0.2),
      );

      expect(t.svc.removeLink(l.id), isTrue);
      expect(t.svc.library.links, isEmpty);
      expect(t.svc.removeLink(l.id), isFalse, reason: '删两次不炸');
    });

    test('updateLink：真改了返回 true，并刷新 updatedAt', () {
      final t = makeLib();
      final BookLink l = t.svc.addLink(
        bookId: t.book.id,
        from: pageAnchor(t.book.id, 1, 0.1, 0.1),
        to: pageAnchor(t.book.id, 2, 0.2, 0.2),
      );
      l.updatedAt = DateTime(2000);

      final LinkAnchor moved = pageAnchor(t.book.id, 5, 0.5, 0.5);
      expect(t.svc.updateLink(l.id, to: moved), isTrue);
      expect(l.to, moved);
      expect(l.from, pageAnchor(t.book.id, 1, 0.1, 0.1), reason: '没传的那端不动');
      expect(l.updatedAt.isAfter(DateTime(2000)), isTrue, reason: '刷新了 updatedAt');
    });

    test('updateLink：值没变返回 false，也不动 updatedAt', () {
      final t = makeLib();
      final BookLink l = t.svc.addLink(
        bookId: t.book.id,
        from: pageAnchor(t.book.id, 1, 0.1, 0.1),
        to: pageAnchor(t.book.id, 2, 0.2, 0.2),
      );
      l.updatedAt = DateTime(2000);

      expect(t.svc.updateLink(l.id, from: pageAnchor(t.book.id, 1, 0.1, 0.1)), isFalse);
      expect(l.updatedAt, DateTime(2000), reason: '没变就不该刷时间戳');
      expect(t.svc.updateLink(l.id), isFalse, reason: '什么都没传 = 没变');
    });

    test('updateLink：只给 from 时 to 原样保留；未知 id 返回 false', () {
      final t = makeLib();
      final BookLink l = t.svc.addLink(
        bookId: t.book.id,
        from: pageAnchor(t.book.id, 1, 0.1, 0.1),
        to: pageAnchor(t.book.id, 2, 0.2, 0.2),
      );
      final LinkAnchor kept = l.to;

      expect(t.svc.updateLink(l.id, from: pageAnchor(t.book.id, 8, 0.8, 0.8)), isTrue);
      expect(l.to, kept);
      expect(t.svc.updateLink('lk_不存在', from: pageAnchor(t.book.id, 1, 0, 0)), isFalse);
    });
  });

  group('存盘与 id', () {
    test('往返：version 是 6，链接写在顶层 links，锚点字段都在', () {
      final t = makeLib();
      final LinkAnchor from = pageAnchor(t.book.id, 12, 0.25, 0.5);
      final LinkAnchor to = LinkAnchor(
        kind: LinkTargetKind.externalUrl,
        url: 'https://example.com/x',
      );
      t.svc.addLink(bookId: t.book.id, from: from, to: to);

      final Map<String, dynamic> json = LibraryCodec.encode(t.svc.library);
      expect(json['version'], 6);
      expect(json['version'], LibraryCodec.formatVersion);
      expect(LibraryCodec.formatVersion, kLibraryFormatVersion);
      expect(json['links'], hasLength(1));

      final Library back = LibraryCodec.decode(copyOf(json));
      expect(back.links.single.bookId, t.book.id);
      expect(back.links.single.from, from);
      expect(back.links.single.to, to);
      expect(back.linksOf(t.book.id).single.from.page, 12);
    });

    test('v5 老文件没有 links 键 → 读成空表（不抛）', () {
      final t = makeLib();
      t.svc.addLink(
        bookId: t.book.id,
        from: pageAnchor(t.book.id, 1, 0.1, 0.1),
        to: pageAnchor(t.book.id, 2, 0.2, 0.2),
      );
      final Map<String, dynamic> v5 = copyOf(LibraryCodec.encode(t.svc.library));
      v5.remove('links');
      v5['version'] = 5;

      final Library back = LibraryCodec.decode(copyOf(v5));
      expect(back.links, isEmpty);
      expect(back.linksOf(t.book.id), isEmpty);
    });

    test('allIds 含链接 id：重开再加链接不撞 id', () {
      final t = makeLib();
      // 手工塞一条 id 为 lk_1 的链接（模拟「老库里已经有一条」）。
      t.svc.library.links.add(BookLink(
        id: 'lk_1',
        bookId: t.book.id,
        from: pageAnchor(t.book.id, 1, 0.1, 0.1),
        to: pageAnchor(t.book.id, 2, 0.2, 0.2),
      ));
      expect(t.svc.library.allIds().contains('lk_1'), isTrue, reason: '链接 id 必须进 allIds');

      final LibraryService reopened = LibraryService(t.svc.library);
      final BookLink made = reopened.addLink(
        bookId: t.book.id,
        from: pageAnchor(t.book.id, 3, 0.3, 0.3),
        to: pageAnchor(t.book.id, 4, 0.4, 0.4),
      );

      expect(made.id, isNot('lk_1'), reason: '重开撞了 id');
      expect(reopened.library.links.map((l) => l.id).toSet().length, 2);
    });

    test('BookLink.fromJson 容错：from/to 缺了不崩，缺 bookId 给空串', () {
      final BookLink l = BookLink.fromJson(<String, dynamic>{'id': 'lk_9'});
      expect(l.id, 'lk_9');
      expect(l.bookId, '');
      expect(l.from.kind, LinkTargetKind.bookPage);
      expect(l.to.kind, LinkTargetKind.bookPage);
      expect(l.created, isNotNull);
      expect(l.updatedAt, isNotNull);
    });
  });
}
