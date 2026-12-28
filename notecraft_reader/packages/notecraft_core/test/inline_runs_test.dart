/// 段内样式（runs）与段落类型（heading / listItem）测试。
///
/// 这一层守两条命根子：
///   1) runs **绝不改 text 一个字** —— 搜索索引、涂黄锚点只认 text；
///   2) 越界的样式条目被丢掉，既不抛异常、也不去缩短别人的区间。
/// 另外守住：v3 及更早的老文件没有 runs 字段，读进来就是空列表。
import 'package:notecraft_core/notecraft_core.dart';
import 'package:test/test.dart';

/// 造一张卡片：一个笔记本、一本书、一条摘录 + 两个子块（文本够长好测区间）。
({Library lib, LibraryService svc, Notebook nb, Book book, Markup markup, List<MarkupBlock> blocks}) makeCard() {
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
  final b1 = svc.addBlock(nb.id, r.markup.id, text: '权力的合法性来自同意');
  final b2 = svc.addBlock(nb.id, r.markup.id, text: 'abcdef');
  return (lib: lib, svc: svc, nb: nb, book: book, markup: r.markup, blocks: <MarkupBlock>[b1, b2]);
}

MarkupBlock blockOf(Markup m, String id) => m.blocks.firstWhere((b) => b.id == id);

/// 整库 encode → decode，模拟「存盘 → 重启」。
Library roundTrip(Library lib) => LibraryCodec.decode(LibraryCodec.encode(lib));

InlineRun bold(int start, int length) => InlineRun(start: start, length: length, styles: <InlineStyle>{InlineStyle.bold});

void main() {
  group('InlineRun / InlineStyle', () {
    test('inlineStyleFromName 认得出 bold / italic，认不出的返回 null', () {
      expect(inlineStyleFromName('bold'), InlineStyle.bold);
      expect(inlineStyleFromName('italic'), InlineStyle.italic);
      expect(inlineStyleFromName('underline'), isNull);
      expect(inlineStyleFromName(''), isNull);
    });

    test('toJson → fromJson 往返一模一样，认不出的样式名被跳过', () {
      final InlineRun r = InlineRun(start: 2, length: 3, styles: <InlineStyle>{InlineStyle.bold, InlineStyle.italic});
      final InlineRun back = InlineRun.fromJson(r.toJson());
      expect(back.start, 2);
      expect(back.length, 3);
      expect(back.styles, <InlineStyle>{InlineStyle.bold, InlineStyle.italic});
      expect(back, r);

      final InlineRun dirty = InlineRun.fromJson(<String, dynamic>{
        'start': 0,
        'length': 1,
        'styles': <dynamic>['bold', 'blink'],
      });
      expect(dirty.styles, <InlineStyle>{InlineStyle.bold}, reason: '认不出的样式名跳过，不炸');
    });

    test('end = start + length；相等性只看内容', () {
      expect(InlineRun(start: 3, length: 4).end, 7);
      expect(bold(1, 1), InlineRun(start: 1, length: 1, styles: <InlineStyle>{InlineStyle.bold}));
      expect(bold(1, 1), isNot(bold(1, 2)));
      expect(bold(1, 1).hashCode, bold(1, 1).hashCode);
    });
  });

  group('存盘往返', () {
    test('带 runs 与 heading 的库 encode → decode 后样式、段落类型、文本都还在', () {
      final t = makeCard();
      final MarkupBlock b2 = t.blocks[1];
      expect(
        t.svc.setBlockRuns(t.nb.id, t.markup.id, b2.id, <InlineRun>[
          bold(0, 3),
          InlineRun(start: 4, length: 2, styles: <InlineStyle>{InlineStyle.italic}),
        ]),
        isTrue,
      );
      expect(t.svc.setBlockKind(t.nb.id, t.markup.id, b2.id, MarkupBlockKind.heading), isTrue);
      expect(LibraryCodec.encode(t.lib)['version'], LibraryCodec.formatVersion);

      final MarkupBlock back = blockOf(roundTrip(t.lib).markups.first, b2.id);
      expect(back.text, 'abcdef');
      expect(back.kind, MarkupBlockKind.heading);
      expect(back.runs, <InlineRun>[
        bold(0, 3),
        InlineRun(start: 4, length: 2, styles: <InlineStyle>{InlineStyle.italic}),
      ]);
    });

    test('旧文件（version = 3、子块没有 runs 字段）读进来 runs 是空的，文本不变', () {
      final t = makeCard();
      final Map<String, dynamic> json = LibraryCodec.encode(t.lib);
      json['version'] = 3;
      // 摘录写在库顶层的 markups 上，要模拟老文件就改那一份。
      for (final dynamic m in json['markups'] as List<dynamic>) {
        for (final dynamic b in (m as Map<String, dynamic>)['blocks'] as List<dynamic>) {
          (b as Map<String, dynamic>).remove('runs');
        }
      }

      final Library old = LibraryCodec.decode(json);
      final MarkupBlock b1 = blockOf(old.markups.first, t.blocks[0].id);
      final MarkupBlock b2 = blockOf(old.markups.first, t.blocks[1].id);
      expect(b1.runs, isEmpty);
      expect(b2.runs, isEmpty);
      expect(b2.text, 'abcdef');
      expect(b2.kind, MarkupBlockKind.text);
      expect(old.markups.first.text, '权力的合法性来自同意');
    });

    test('heading / listItem 能存能读回，markupBlockKindFromName 认得出', () {
      expect(markupBlockKindFromName('heading'), MarkupBlockKind.heading);
      expect(markupBlockKindFromName('listItem'), MarkupBlockKind.listItem);
      expect(markupBlockKindFromName('没这个类型'), MarkupBlockKind.text);

      final t = makeCard();
      expect(t.svc.setBlockKind(t.nb.id, t.markup.id, t.blocks[0].id, MarkupBlockKind.listItem), isTrue);
      expect(t.svc.setBlockKind(t.nb.id, t.markup.id, t.blocks[1].id, MarkupBlockKind.heading), isTrue);
      final Markup back = roundTrip(t.lib).markups.first;
      expect(blockOf(back, t.blocks[0].id).kind, MarkupBlockKind.listItem);
      expect(blockOf(back, t.blocks[1].id).kind, MarkupBlockKind.heading);
    });
  });

  group('setBlockRuns 口径', () {
    test('越界与空样式的条目被丢弃，合法条目保留（并按 start 排好）', () {
      final t = makeCard();
      final String id = t.blocks[1].id; // 'abcdef'，长度 6
      expect(
        t.svc.setBlockRuns(t.nb.id, t.markup.id, id, <InlineRun>[
          InlineRun(start: 4, length: 2, styles: <InlineStyle>{InlineStyle.italic}), // 合法
          bold(0, 3), // 合法，应排到前面
          bold(-1, 2), // start < 0 → 丢
          bold(2, 0), // length <= 0 → 丢
          bold(5, 4), // end = 9 > 6 → 丢
          InlineRun(start: 5, length: 1), // 一条样式都没有 → 丢
        ]),
        isTrue,
      );
      expect(blockOf(t.markup, id).runs, <InlineRun>[
        bold(0, 3),
        InlineRun(start: 4, length: 2, styles: <InlineStyle>{InlineStyle.italic}),
      ]);
    });

    test('全部条目都越界时等于清空，不是什么都不做', () {
      final t = makeCard();
      final String id = t.blocks[1].id;
      expect(t.svc.setBlockRuns(t.nb.id, t.markup.id, id, <InlineRun>[bold(0, 3)]), isTrue);
      expect(t.svc.setBlockRuns(t.nb.id, t.markup.id, id, <InlineRun>[bold(9, 2)]), isTrue);
      expect(blockOf(t.markup, id).runs, isEmpty);
    });

    test('一个字都不许改：text 与 searchableTexts 都还是纯文本', () {
      final t = makeCard();
      final String id = t.blocks[1].id;
      final String before = blockOf(t.markup, id).text;
      t.svc.setBlockRuns(t.nb.id, t.markup.id, id, <InlineRun>[bold(0, 6)]);
      expect(blockOf(t.markup, id).text, before);
      expect(t.markup.searchableTexts, contains(before));
      expect(
        t.markup.searchableTexts.any((String s) => s.contains('**') || s.contains('<b>')),
        isFalse,
        reason: '样式不进搜索文本，否则涂黄与搜索全乱',
      );
    });

    test('没变化返回 false；真变了返回 true 且自己与父摘录的 updatedAt 都变新', () async {
      final t = makeCard();
      final String id = t.blocks[1].id;
      expect(t.svc.setBlockRuns(t.nb.id, t.markup.id, id, <InlineRun>[bold(0, 3)]), isTrue);
      expect(
        t.svc.setBlockRuns(t.nb.id, t.markup.id, id, <InlineRun>[bold(0, 3)]),
        isFalse,
        reason: '内容一样，一个字段都不许动',
      );

      final DateTime t0 = blockOf(t.markup, id).updated;
      final DateTime m0 = t.markup.updated;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(
        t.svc.setBlockRuns(t.nb.id, t.markup.id, id, <InlineRun>[
          InlineRun(start: 0, length: 3, styles: <InlineStyle>{InlineStyle.bold, InlineStyle.italic}),
        ]),
        isTrue,
      );
      expect(blockOf(t.markup, id).updated.isAfter(t0), isTrue);
      expect(t.markup.updated.isAfter(m0), isTrue, reason: '按修改时间排序看父摘录的 updatedAt');
    });

    test('未知 blockId 抛 StateError', () {
      final t = makeCard();
      expect(() => t.svc.setBlockRuns(t.nb.id, t.markup.id, 'bl_没有这块', <InlineRun>[]), throwsStateError);
    });
  });

  group('setBlockKind 口径', () {
    test('改段落类型生效、updatedAt 变新；重复设同一个值返回 false', () async {
      final t = makeCard();
      final String id = t.blocks[1].id;
      final DateTime t0 = blockOf(t.markup, id).updated;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(t.svc.setBlockKind(t.nb.id, t.markup.id, id, MarkupBlockKind.quote), isTrue);
      expect(blockOf(t.markup, id).kind, MarkupBlockKind.quote);
      expect(blockOf(t.markup, id).updated.isAfter(t0), isTrue);
      expect(t.svc.setBlockKind(t.nb.id, t.markup.id, id, MarkupBlockKind.quote), isFalse);
      expect(t.svc.setBlockKind(t.nb.id, t.markup.id, id, MarkupBlockKind.text), isTrue);
      expect(blockOf(t.markup, id).kind, MarkupBlockKind.text);
    });

    test('改段落类型同样不改 text', () {
      final t = makeCard();
      final String id = t.blocks[1].id;
      final String before = blockOf(t.markup, id).text;
      t.svc.setBlockKind(t.nb.id, t.markup.id, id, MarkupBlockKind.listItem);
      expect(blockOf(t.markup, id).text, before);
    });

    test('未知 blockId 抛 StateError', () {
      final t = makeCard();
      expect(
        () => t.svc.setBlockKind(t.nb.id, t.markup.id, 'bl_没有这块', MarkupBlockKind.heading),
        throwsStateError,
      );
    });
  });
}
