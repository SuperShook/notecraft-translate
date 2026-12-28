// 一本书只有一份正文：样张按**书**挑，不按笔记本挑。
//
// 摘录的家在书库级的全库表上（Library.markupsOf），书级摘录跟着书走 ——
// 同一本书会出现在含它的每一本笔记本里。样张以前按**笔记本名**钉死，于是
// 「政治学导论」和「洛克：政府与理解论」共享的那本书（政府论（上篇））从两本
// 笔记本打开是两套不同的正文：洛克那条摘要（第 15 页，灯塔史原文）挂在它身上，
// 点进去打开的却是茶事样张，页码和原文对不上。
//
// 这条测试钉住四件事：
//   ① 同一本共享书，从两本笔记本看过去是同一份样张；
//   ② 11 本笔记本各自的样张与改前**逐一相同**（不能顺手换掉谁）；
//   ③ 从摘录进书时用的是**摘录所属那本书**的样张，不是笔记本的主力书；
//   ④ 涂黄只收当前显示那本书的摘录，别的书的摘录不上这一页。
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/app_shell.dart';
import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft/reader/reader_highlights.dart';
import 'package:notecraft_core/notecraft_core.dart';

const String _tea = 'assets/books/sample-epub2.epub'; // 茶事，32 页
const String _light = 'assets/books/sample-epub3.epub'; // 灯塔史，49 页

/// 改前那 11 本笔记本各自指向的样张（旧 kNotebookSampleAssets 的内容）。
///
/// 换成按书挑之后这 11 行必须一行不差：某一本换了样张，就是「打开这个笔记本
/// 换了一本正文」，正是这次改动要避免的事故。值写在测试里而不是引生产常量，
/// 否则生产改错、测试跟着错，等于没测。
const Map<String, String> _notebookAssetBefore = <String, String>{
  '政治学导论': _tea,
  '制度与治理': _tea,
  '量子力学': _light,
  '编程基本功': _tea,
  '尼采研究': _light,
  '投资与周期': _tea,
  '经济学入门': _light,
  '注意力与学习': _tea,
  '阿甘本': _light,
  '数学物理方法': _tea,
  '洛克：政府与理解论': _light,
};

Notebook _nb(String name) =>
    hub.lib.notebooks.firstWhere((Notebook n) => n.name == name);

Book _book(String title) =>
    hub.lib.books.firstWhere((Book b) => b.title == title);

/// 一组涂黄各自属于哪本书 —— 用来证明「这一页上不会有别的书的摘录」。
Set<String> _booksOf(Map<int, List<ReaderHighlight>> hl) {
  final Set<String> out = <String>{};
  for (final List<ReaderHighlight> group in hl.values) {
    for (final ReaderHighlight h in group) {
      final Markup? m = hub.lib.markupById(h.markupId);
      if (m != null) out.add(m.bookId ?? '');
    }
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(resetDemoState);

  test('共享书（政府论（上篇））从两本笔记本看过去是同一份样张', () {
    final Book shared = _book('政府论（上篇）');
    expect(hub.lib.books.indexOf(shared), 1,
        reason: '种子书的书写顺序变了 —— 先确认是不是有意改的');

    expect(sampleAssetOf(shared), _light);
    // 两个入口都要落到同一份上：直接按书，以及「笔记本 + 摘录所属的书」。
    expect(readingAsset(hub.lib, _nb('政治学导论'), shared.id), _light);
    expect(readingAsset(hub.lib, _nb('洛克：政府与理解论'), shared.id), _light);

    // 关键证据：从「政治学导论」看过去，这本书的样张与它自己的主力书不同 ——
    // 改前正是这一点做不到，所以同一本书会有两套正文。
    final Nb pol = Nb(_nb('政治学导论'));
    expect(pol.sampleAsset, _tea);
    expect(readingAsset(hub.lib, pol.nb, shared.id), isNot(pol.sampleAsset));
  });

  test('11 本笔记本各自的样张与改前逐一相同', () {
    expect(_notebookAssetBefore.length, 11);
    for (final MapEntry<String, String> e in _notebookAssetBefore.entries) {
      final Notebook nb = _nb(e.key);
      expect(Nb(nb).sampleAsset, e.value, reason: '${e.key} 打开换了一本正文');
      expect(sampleAssetOf(hub.lib.primaryBookOf(nb)), e.value,
          reason: '${e.key} 的主力书换了样张');
    }
  });

  test('点洛克那条摘录：打开的是它所属那本书的样张，不是笔记本的主力书', () {
    final Markup m = hub.lib.allMarkups
        .firstWhere((Markup x) => x.text.contains('通告用最简短的句子'));
    expect(m.page, 15, reason: '那条摘要写在第 15 页');
    expect(m.notebookId, isNull, reason: '种子摘录都是书级摘录');
    expect(m.bookId, isNotNull);

    final Book book = hub.lib.bookById(m.bookId!)!;
    // 搜索窗显示的那本笔记本（第一个能看到它的）也得真的看得见这条。
    final Notebook shown = markupNotebookOf(hub.lib, m.id)!;
    expect(hub.lib.markupsOf(shown).any((Markup x) => x.id == m.id), isTrue);

    final String asset = readingAsset(hub.lib, shown, m.bookId);
    expect(asset, sampleAssetOf(book));
    expect(asset, _light);

    // 它所属的那本书不是「政治学导论」的主力书 —— 两个值不同才是本条的证据：
    // 改前从这条摘录进去，打开的是主力书那份茶事样张。
    final Nb pol = Nb(_nb('政治学导论'));
    expect(bookInReading(hub.lib, pol.nb, m.bookId)!.id, book.id);
    expect(book.id, isNot(pol.primaryBookId));
    expect(asset, isNot(pol.sampleAsset));
  });

  test('涂黄只收当前显示那本书的摘录', () {
    final Notebook pol = _nb('政治学导论');
    final Book own = hub.lib.primaryBookOf(pol)!;
    final Book shared = _book('政府论（上篇）');
    expect(own.title, '政治学通识');

    // 读共享书（从洛克那条摘要进来）：只有第 15 页那一条是它的。
    final Map<int, List<ReaderHighlight>> onShared =
        highlightsOfBook(hub.lib, pol, shared.id);
    expect(onShared.keys.toSet(), <int>{15});
    expect(_booksOf(onShared), <String>{shared.id});

    // 读笔记本自己的主力书：只有第 10 / 21 页那两条是它的。
    final Map<int, List<ReaderHighlight>> onOwn =
        highlightsOfBook(hub.lib, pol, own.id);
    expect(onOwn.keys.toSet(), <int>{10, 21});
    expect(_booksOf(onOwn), <String>{own.id});
  });

  test('摘录那张书票查不到时回落到笔记本的主力书（不空屏）', () {
    final Notebook pol = _nb('政治学导论');
    final String? primary = hub.lib.primaryBookOf(pol)?.id;
    expect(bookInReading(hub.lib, pol, null)?.id, primary);
    expect(bookInReading(hub.lib, pol, 'b-不存在')?.id, primary);
  });
}
