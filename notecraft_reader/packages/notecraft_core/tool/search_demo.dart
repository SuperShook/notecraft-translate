// 一个能直接看结果的演示：不跑测试框架，把「搜索到底怎么工作」打印成人能读的样子。
//
//   dart run tool/search_demo.dart
//
// 分三段：① 6 条摘录切出来的完整词典（可逐行核对）
//         ② 一次查询到底翻了哪几行
//         ③ 10 万条规模的真机毫秒数，以及删掉之后旧字是否真的搜不到了。
import 'package:notecraft_core/notecraft_core.dart';

void main() {
  _partOne();
  _partTwo();
  _partThree();
}

void _hr(String t) {
  print('');
  print('-' * 72);
  print(t);
  print('-' * 72);
}

const List<String> _six = <String>[
  '权力的合法性来自同意',
  '制度变迁的路径依赖',
  '国家能力与财政汲取',
  '历史逻辑与制度选择',
  '监督的成本与收益',
  '集体行动的困境',
];

InMemorySearchIndex _buildSix() {
  final InMemorySearchIndex idx = InMemorySearchIndex();
  for (int i = 0; i < _six.length; i++) {
    idx.upsert(SearchDoc(
      id: 'a$i',
      ownerId: 'a$i',
      kind: SearchKind.annotation,
      text: normalizeForSearch(_six[i]),
      updatedAt: DateTime(2026, 1, 1).add(Duration(minutes: i)),
    ));
  }
  return idx;
}

void _partOne() {
  _hr('① 建词典：6 条摘录切出来的每一个三字片段');
  int n = 0;
  for (int i = 0; i < _six.length; i++) {
    final List<String> keys = trigramsOf(normalizeForSearch(_six[i])).toList();
    n += keys.length;
    print('  a$i  ${_six[i]}');
    print('      ${keys.length} 个片段：${keys.join('  ')}');
  }
  print('');
  print('  合计 $n 行。这就是「词典」的全部内容：只有片段和编号，没有原文。');
  print('  原文留在摘录自己身上；搜索时靠片段找到编号，再按编号打开那一条。');
}

void _partTwo() {
  _hr('② 一次查询翻了哪几行');
  final InMemorySearchIndex idx = _buildSix();

  const String q = '合法性';
  print('  搜「$q」：切成 ${trigramsOf(q).length} 个片段 → 翻这 ${trigramsOf(q).length} 行 → 得到');
  for (final SearchHit h in idx.search(q).hits) {
    print('     ${h.ownerId}  ${_six[int.parse(h.ownerId.substring(1))]}');
  }
  print('     其余 5 条一次都没有被读过。库里有 100 万条时也一样 ——');
  print('     翻的永远是「这个片段有哪几条」，不是「一条一条读过来」。');
  print('');

  print('  对照一：搜「的合法」（不是词，但确实是连续的三个字）');
  print('     命中 ${idx.search('的合法').total} 条 —— 切片不认词边界，跨词也能搜到。');
  print('  对照二：搜「合性来」（把上面那句隔一个字拼起来）');
  print('     命中 ${idx.search('合性来').total} 条 —— 片段必须是连续三字，隔字就切不出来。');
  print('  对照三：搜「合法」（只有 2 个字，切不出三字片段）');
  print('     命中 ${idx.search('合法').total} 条 —— 2 字走的是逐条过滤，不是查词典。');
}

void _partThree() {
  _hr('③ 10 万条规模：真机毫秒数（不是估算）');
  final Library lib = Library();
  final LibraryService svc = LibraryService(lib);
  final Book book = svc.importBook(fileName: 'demo.pdf', pageCount: 500);
  svc.addNotebook('压力测试', bookIds: <String>[book.id]);

  const List<String> tails = <String>[
    '这一段讲的是路径依赖',
    '作者在这里引了卢梭',
    '与上一章的结论互相印证',
    '读到这里我想到另一个问题',
    '这段需要再读一遍',
    '关键词是汲取能力',
  ];
  final DateTime t0 = DateTime(2026, 1, 1);
  int charCount = 0;
  for (int i = 0; i < 100000; i++) {
    final String text = '${_six[i % _six.length]}（第$i条）。${tails[i % tails.length]}';
    charCount += text.length;
    lib.markups.add(Markup(
      id: 'm$i',
      bookId: book.id,
      page: i % 500,
      kind: MarkupKind.highlight,
      text: text,
      updatedAt: t0.add(Duration(seconds: i)),
    ));
  }

  final InMemorySearchIndex idx = InMemorySearchIndex();
  final Stopwatch sw = Stopwatch()..start();
  rebuildIndex(idx, lib);
  sw.stop();
  print('  10 万条 / $charCount 字：建索引 ${sw.elapsedMilliseconds} ms（只做一次）');
  print('');

  const List<String> queries = <String>[
    '制度变迁',
    '（第12345条）',
    '卢梭',
    '不存在的话',
  ];
  for (final String q in queries) {
    final Stopwatch s = Stopwatch()..start();
    final SearchResult r = idx.search(q);
    s.stop();
    final String ms = (s.elapsedMicroseconds / 1000).toStringAsFixed(3);
    print('  搜「$q」：命中 ${r.total} 条，本页 ${r.hits.length} 条，hasMore=${r.hasMore}，耗时 $ms ms');
  }

  print('');
  print('  删一条之后，它的字还搜得到吗？');
  const String probe = '（第12345条）';
  print('     删之前搜「$probe」：${idx.search(probe).total} 条');
  unindexMarkup(idx, 'm12345');
  print('     删之后搜「$probe」：${idx.search(probe).total} 条');

  print('');
  print('  单字「制」（原文里出现了一万多次）：');
  print('     走窄域（书名/标签/文件夹名）→ ${idx.search('制').total} 条');
  print('     单字查询不碰全文，界面会提示「单字只查书名与标签」。');
  print('  单字「压」（笔记本名「压力测试」里有）：');
  final SearchResult nbHit = idx.search('压');
  print('     走窄域 → ${nbHit.total} 条，命中「${nbHit.hits.map((SearchHit h) => h.text).join('、')}」');
}