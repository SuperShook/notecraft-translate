/// 段内链接（InlineRun.href）测试。
///
/// 链接是**属性**不是样式：判据统一为「href != null」，所以这里要守住
///   1) href 能存能读回、不影响 text 一个字；
///   2) trim 后为空串的 href 归一成 null，但**不丢整条 run**（样式要留住）；
///   3) 只有 href 变了也算「真的变过」—— 否则点一次加链接不落库；
///   4) 旧 v4 文件里没有 href 这个键，读进来就是 null，版本号不动。
import 'package:notecraft_core/notecraft_core.dart';
import 'package:test/test.dart';

/// 造一张卡片：一个笔记本、一本书、一条摘录 + 一个子块（文本 6 个字好切区间）。
({Library lib, LibraryService svc, Notebook nb, Book book, Markup markup, MarkupBlock block}) makeCard() {
  final Library lib = Library();
  final LibraryService svc = LibraryService(lib);
  final Book book = svc.importBook(fileName: 'leak.pdf', pageCount: 300);
  final Notebook nb = svc.addNotebook('政治学导论', bookIds: <String>[book.id]);
  final r = svc.addTextExcerpt(
    notebookId: nb.id,
    bookId: book.id,
    page: 30,
    text: '权力的合法性来自同意',
    rects: const <Rect4>[],
  );
  final MarkupBlock b = svc.addBlock(nb.id, r.markup.id, text: 'abcdef');
  return (lib: lib, svc: svc, nb: nb, book: book, markup: r.markup, block: b);
}

MarkupBlock blockOf(Markup m, String id) => m.blocks.firstWhere((b) => b.id == id);

Library roundTrip(Library lib) => LibraryCodec.decode(LibraryCodec.encode(lib));

InlineRun link(int start, int length, String? href, {bool bold = false, bool italic = false}) => InlineRun(
      start: start,
      length: length,
      styles: <InlineStyle>{
        if (bold) InlineStyle.bold,
        if (italic) InlineStyle.italic,
      },
      href: href,
    );

void main() {
  group('InlineRun.href 模型', () {
    test('cleanHref：前后空白去掉，空串 / 全空白 / null 都归一成 null', () {
      expect(cleanHref('  https://a.example/x  '), 'https://a.example/x');
      expect(cleanHref('https://a.example/x'), 'https://a.example/x');
      expect(cleanHref('   '), isNull);
      expect(cleanHref(''), isNull);
      expect(cleanHref(null), isNull);
    });

    test('构造时 href 就归一（空串链接流不出去）', () {
      expect(InlineRun(start: 0, length: 1, href: '   ').href, isNull);
      expect(InlineRun(start: 0, length: 1, href: ' https://a ').href, 'https://a');
    });

    test('toJson 只在有链接时写 href 键；fromJson 缺字段即 null', () {
      final Map<String, dynamic> plain = InlineRun(start: 0, length: 2).toJson();
      expect(plain.containsKey('href'), isFalse);

      final Map<String, dynamic> linked = link(0, 2, 'https://a.example').toJson();
      expect(linked['href'], 'https://a.example');
      expect(InlineRun.fromJson(linked).href, 'https://a.example');
      expect(InlineRun.fromJson(plain).href, isNull);
      // 手改过的文件里留了个空串：读进来也是 null
      expect(
        InlineRun.fromJson(<String, dynamic>{'start': 0, 'length': 1, 'styles': <dynamic>[], 'href': '  '}).href,
        isNull,
      );
    });

    test('== / hashCode / copyWith 都带上 href', () {
      final InlineRun a = link(0, 2, 'https://a.example');
      expect(a, link(0, 2, 'https://a.example'));
      expect(a.hashCode, link(0, 2, 'https://a.example').hashCode);
      expect(a, isNot(link(0, 2, 'https://b.example')));
      expect(a, isNot(link(0, 2, null)));

      expect(a.copyWith(start: 1).href, 'https://a.example');
      expect(a.copyWith(href: 'https://c.example').href, 'https://c.example');
      expect(a.copyWith(clearHref: true).href, isNull, reason: 'href 可空，清链要显式开关');
    });
  });

  group('存盘往返', () {
    test('带链接与加粗的库 encode → decode 后 href / 样式 / 文本都在', () {
      final t = makeCard();
      expect(
        t.svc.setBlockRuns(t.nb.id, t.markup.id, t.block.id, <InlineRun>[
          link(0, 3, 'https://a.example/1', bold: true),
          link(3, 3, null, italic: true),
        ]),
        isTrue,
      );
      expect(LibraryCodec.encode(t.lib)['version'], 6, reason: 'v6：摘录按书归档，搬到库顶层的 markups');

      final MarkupBlock back = blockOf(roundTrip(t.lib).markups.first, t.block.id);
      expect(back.text, 'abcdef');
      expect(back.runs, <InlineRun>[
        link(0, 3, 'https://a.example/1', bold: true),
        link(3, 3, null, italic: true),
      ]);
    });

    test('旧 v4 文件（run 里没有 href 键）读进来 href 是 null，样式不受影响', () {
      final t = makeCard();
      t.svc.setBlockRuns(t.nb.id, t.markup.id, t.block.id, <InlineRun>[link(0, 3, 'https://a.example', bold: true)]);

      final Map<String, dynamic> json = LibraryCodec.encode(t.lib);
      expect(json['version'], 6);
      // 摘录写在库顶层的 markups 上，要模拟老文件就改那一份。
      for (final dynamic m in json['markups'] as List<dynamic>) {
        for (final dynamic b in (m as Map<String, dynamic>)['blocks'] as List<dynamic>) {
          for (final dynamic r in (b as Map<String, dynamic>)['runs'] as List<dynamic>) {
            (r as Map<String, dynamic>).remove('href');
          }
        }
      }

      final MarkupBlock back = blockOf(LibraryCodec.decode(json).markups.first, t.block.id);
      expect(back.runs.single.href, isNull);
      expect(back.runs.single.styles, <InlineStyle>{InlineStyle.bold});
      expect(back.text, 'abcdef');
    });
  });

  group('setBlockRuns 的链接口径', () {
    test('href 前后空白被归一：空链接不丢整条，样式留住', () {
      final t = makeCard();
      expect(
        t.svc.setBlockRuns(t.nb.id, t.markup.id, t.block.id, <InlineRun>[
          link(0, 3, '  https://a.example/x  ', bold: true),
          link(3, 3, '   '), // 既没样式也没链接 → 这一条等于什么都没有
        ]),
        isTrue,
      );
      expect(blockOf(t.markup, t.block.id).runs, <InlineRun>[
        link(0, 3, 'https://a.example/x', bold: true),
      ]);
    });

    test('有链接没样式的条目不会被丢掉（链接是属性不是样式）', () {
      final t = makeCard();
      expect(t.svc.setBlockRuns(t.nb.id, t.markup.id, t.block.id, <InlineRun>[link(1, 2, 'https://a.example')]), isTrue);
      expect(blockOf(t.markup, t.block.id).runs, <InlineRun>[link(1, 2, 'https://a.example')]);
    });

    test('只有 href 变了也算真的变过（返回 true、updatedAt 变新）', () async {
      final t = makeCard();
      final String id = t.block.id;
      expect(t.svc.setBlockRuns(t.nb.id, t.markup.id, id, <InlineRun>[link(0, 3, null, bold: true)]), isTrue);
      expect(
        t.svc.setBlockRuns(t.nb.id, t.markup.id, id, <InlineRun>[link(0, 3, null, bold: true)]),
        isFalse,
        reason: '一模一样，一个字段都不许动',
      );

      final DateTime t0 = blockOf(t.markup, id).updated;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(t.svc.setBlockRuns(t.nb.id, t.markup.id, id, <InlineRun>[link(0, 3, 'https://a.example', bold: true)]), isTrue);
      expect(blockOf(t.markup, id).updated.isAfter(t0), isTrue);
      expect(blockOf(t.markup, id).runs.single.href, 'https://a.example');
    });

    test('加链接一个字都不改文本，搜索文本里也没有地址', () {
      final t = makeCard();
      final String before = blockOf(t.markup, t.block.id).text;
      t.svc.setBlockRuns(t.nb.id, t.markup.id, t.block.id, <InlineRun>[link(0, 6, 'https://a.example/长地址')]);
      expect(blockOf(t.markup, t.block.id).text, before);
      // 摘录自己的原文也在里面，所以只断言「子块那一段还是纯文本」+「没有地址」
      expect(t.markup.searchableTexts, contains(before));
      expect(t.markup.searchableTexts.any((String s) => s.contains('https')), isFalse);
    });
  });
}
