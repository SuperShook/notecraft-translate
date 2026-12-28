
import 'dart:convert';
import 'package:notecraft_core/notecraft_core.dart';
import 'package:notecraft/demo/library_seed.dart';

int bytes(Object o) => utf8.encode(jsonEncode(o)).length;

void main() {
  final lib = Library();
  final List<Book> books = <Book>[];
  for (int i = 0; i < kSeedBooks.length; i++) {
    final BookSeed b = kSeedBooks[i];
    final Book bk = Book(
      id: 'bk_$i',
      fileName: '${b.title}.${b.format.name}',
      format: b.format,
      author: b.author,
      sizeBytes: 1200000 + i * 137000,
      path: 'E:/书/${b.title}.${b.format.name}',
      pageCount: b.pages,
      fileTime: DateTime(2025, 6, 1),
      addedAt: DateTime(2026, 1, 1).add(Duration(days: i * 7)),
      thumbPath: 'blobs/ab/${'a' * 40}.webp',
      color: b.color,
    );
    books.add(bk);
    lib.books.add(bk);
  }
  for (final NotebookSeed s in kSeedNotebooks) {
    final DateTime created = DateTime.tryParse(s.created) ?? DateTime(2026, 1, 1);
    final DateTime? opened = DateTime.tryParse(s.lastOpened);
    for (int k = 0; k < s.bookIndexes.length; k++) {
      final Notebook nb0 = Notebook(
        id: 'nb_probe',
        name: s.name,
        bookIds: <String>['bk_${s.bookIndexes[k]}'],
        page: s.page,
        rating: s.rating,
        tags: <String>[...s.tags],
        remark: s.remark,
        folderIds: <String>[...s.folderIds],
        pinned: s.pinned,
        created: created,
        lastOpenedAt: opened,
        color: kSeedBooks[s.bookIndexes.first].color,
      );
      if (k == 0) lib.notebooks.add(nb0);
    }
    // 让第一本带满批注，用来量「读透一本」的体积
    if (s.name == '政治学导论') {
      final Notebook nb = lib.notebooks.last;
      for (int i = 0; i < 800; i++) {
        nb.markups.add(Markup(
          id: 'mu_$i',
          bookId: 'bk_0',
          page: i * 0.35.floor(),
          kind: MarkupKind.highlight,
          text: '制度是一个社会的博弈规则，或者更规范地说，是一些人为设计的约束条件。',
          rects: <Rect4>[Rect4(0.123456, 0.234567, 0.345678, 0.045678), Rect4(0.1, 0.3, 0.8, 0.046)],
          color: '#FBE9A8',
          start: i * 90,
          length: 60,
          created: DateTime(2026, 9, 12),
        ));
      }
      for (int i = 0; i < 40; i++) {
        nb.outline.add(OutlineNode(id: 'ol_$i', title: '第 ${i + 1} 章 制度的起源与变迁', order: i.toDouble()));
      }
    }
  }
  for (final FolderSeed f in kSeedFolders) {
    lib.folders.add(BookFolder(id: f.id, name: f.name, icon: f.icon, color: f.color));
  }
  for (final MapEntry<String, int> e in kSeedTagColors.entries) {
    lib.tags.add(Tag(name: e.key, color: e.value));
  }

  final int all = bytes(LibraryCodec.encode(lib));
  final int booksB = bytes(lib.books.map((Book b) => b.toJson()).toList());
  final int foldersB = bytes(lib.folders.map((BookFolder f) => f.toJson()).toList());
  final int tagsB = bytes(lib.tags.map((Tag t) => t.toJson()).toList());
  int nbB = 0;
  for (final Notebook n in lib.notebooks) { nbB += bytes(n.toJson()); }
  print('TOTAL $all B  (books $booksB / notebooks $nbB / folders $foldersB / tags $tagsB)');
  final int perBook = booksB ~/ lib.books.length;
  final int perNb = nbB ~/ lib.notebooks.length;
  print('per book $perBook B, per notebook avg $perNb B');
  final Notebook rich = lib.notebooks.firstWhere((Notebook n) => n.name == '政治学导论');
  final int richB = bytes(rich.toJson());
  final int perMarkup = richB ~/ 840;
  print('annotated notebook: 800 markups + 40 outline = $richB B  (per item $perMarkup B)');
}
