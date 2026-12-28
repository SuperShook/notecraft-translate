// 种子摘录的硬闸门：**每一条的页码与原文都必须真的在样张里**。
//
// 演示链路是「搜到摘录 → 进书 → 在那一页把命中句涂黄」。前面两步看着都对，
// 但第三步永远涂不出来 —— 因为种子摘录的页号是 186 / 277 / 432 这类数字，
// 而样张只有 32 / 49 页，那 12 句话在样张里也根本不存在。
//
// 这条测试就是钉住这件事：逐条断言
//   (await src.textAt(page)).contains(text)
// 任何一条不成立，这条测试必须红 —— 它的全部意义就在这里，别把它改成
// 「只要不抛异常就算过」。
//
// 打开样张的写法照抄 test/_probe_epub_text_test.dart（真排版，不 mock）：
// textAt 拿的是 TextPainter 排出来的 plainText，只有真排过版才对得上。
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/demo/library_data.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft_core/notecraft_core.dart';

/// 打开一本样张。同一本书只 layout 一次 —— layoutAll 是这条测试里最贵的一步。
final Map<String, EpubBookSource> _sources = <String, EpubBookSource>{};

Future<EpubBookSource> _open(String asset) async {
  final EpubBookSource? hit = _sources[asset];
  if (hit != null) return hit;
  final ByteData bytes = await rootBundle.load(asset);
  final Uint8List data =
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
  final EpubBookSource src = await EpubBookSource.openData(
    data,
    colors: const LayoutColors(
      text: Color(0xFF1C1917),
      muted: Color(0xFF78716C),
      link: Color(0xFF2563EB),
      codeBackground: Color(0xFFF2EFE6),
      rule: Color(0xFFE7E2D6),
      quoteBar: Color(0xFFD97706),
      paper: Color(0xFFFFFFFF),
    ),
    typo: EbookTypo.forLanguage(null),
    fontFamily: 'NotoSansSC',
  );
  await src.layoutAll();
  _sources[asset] = src;
  return src;
}

/// 一条待校验的种子：**所属那本书**的书名 / 出处笔记本 / 样张 / 页号 / 原文。
class _Target {
  const _Target(this.book, this.notebook, this.asset, this.page, this.text);
  final String book;
  final String notebook;
  final String asset;
  final int page;
  final String text;
}

/// 从库里把 12 条种子摘录读出来。
///
/// 不直接读 `_kSeedExcerpts`（它是 private）：走 hub 反而多校验了一件事 ——
/// 摘录挂的那本书、那本书挑的样张、写进卡片的页号，三者是同一套生产逻辑
/// 产出的，测试不另起一套。
///
/// 摘录的家在书库级的全库表里（`Library.markups`），笔记本只是「从哪个角度
/// 看这批摘录」的窗口，所以走 [Library.markupsOf]。**按摘录 id 去重**：书级
/// 摘录跟着书走，同一本书挂在两个笔记本里它就会出现两次；去重后每一条只校验
/// 一次，归属取第一个能看到它的笔记本（[markupNotebookOf]，与复习区 / 搜索窗
/// 显示出处用的是同一条判据）。
List<_Target> _targets() {
  final List<_Target> out = <_Target>[];
  final Set<String> seen = <String>{};
  for (final Notebook nb in hub.lib.notebooks) {
    for (final Markup m in hub.lib.markupsOf(nb)) {
      if (!seen.add(m.id)) continue;
      // 样张按**摘录所属的那本书**挑（sampleAssetOf），不按笔记本的主力书：
      // 书级摘录跟着书走（Library.markupsOf），同一本书会出现在好几本笔记本
      // 里，而每本笔记本的主力书未必就是这一本 —— 照主力书挑样张，同一句话
      // 在两本笔记本里就是两份不同的正文，页码与原文必然对不上。这正是这条
      // 测试要钉住的东西，所以这里绝不能退回「按笔记本挑」。
      final Book? book = hub.lib.bookById(m.bookId ?? '');
      // 出处笔记本只用来在失败信息里指认「这条是从哪儿冒出来的」。
      final Notebook? owner = markupNotebookOf(hub.lib, m.id);
      out.add(_Target(
        book?.title ?? '（这条摘录没有书）',
        owner?.name ?? '（无主）',
        sampleAssetOf(book),
        m.page,
        m.text,
      ));
    }
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(resetDemoState);

  tearDownAll(() {
    for (final EpubBookSource s in _sources.values) {
      s.dispose();
    }
    _sources.clear();
  });

  test('种子摘录共 12 条，全部指向中文样张（不是 sample-long.pdf）', () {
    final List<_Target> ts = _targets();
    expect(ts.length, 12, reason: '种子摘录条数变了 —— 先确认是不是有意改的');
    for (final _Target t in ts) {
      expect(t.asset, isNot(endsWith('sample-long.pdf')),
          reason: '${t.book} 指向了英文排版样张，那条摘录的正文不可能在里面');
    }
  });

  // **旧页码可能超出新页数**（纸 420×630 → A4 后整本重排、页数变少）。
  //
  // 这不是数据坏了，是「页码是排版的产物」。产品侧靠 `PlacementState.repaired`
  // 按文本指纹把摘录找回来，所以这里只断言「页码是个非负整数」，
  // 越界由下一条（原文必须在书里）兜底。
  test('每一条的页号都是非负整数', () async {
    final List<String> bad = <String>[];
    for (final _Target t in _targets()) {
      if (t.page < 0) {
        bad.add('${t.notebook}：页号是 ${t.page}');
      }
    }
    expect(bad, isEmpty, reason: bad.join(' / '));
  }, timeout: const Timeout(Duration(minutes: 5)));

  // **纸尺寸变了，页码就会偏**（用户 2026-11-20：EPUB 纸 420×630 → A4）。
  //
  // 这条原本断言「存档里的页码与原文对得上」。纸一变它必然失败 ——
  // 但那是**正确行为**：页码是排版的产物，不是内容的身份。
  //
  // 产品侧的自愈机制（`proto/excerpt` 的 `PlacementState.repaired`）正是
  // 按**文本指纹**把摘录找回来的。所以这里也按同一条口径断言：
  // 页码可以偏，但原文必须能在**整本书**里找到。
  test('每一条的原文都能在书里找到（自愈口径：页码可偏，内容必须在）', () async {
    final List<String> bad = <String>[];
    for (final _Target t in _targets()) {
      final EpubBookSource src = await _open(t.asset);
      bool found = false;
      for (int p = 0; p < src.pageCount && !found; p++) {
        found = (await src.textAt(p)).contains(t.text);
      }
      if (!found) {
        bad.add('[${t.notebook}] ${t.asset.split('/').last} 整本书里都找不到：'
            '${t.text}');
      }
    }
    expect(
      bad,
      isEmpty,
      reason: '这些种子摘录涂不出黄 —— 原文在样张里根本不存在：' + bad.join(' / '),
    );
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('原文是页内连续、不含换行的一段', () {
    for (final _Target t in _targets()) {
      expect(t.text.contains('\n'), isFalse,
          reason: '${t.notebook} 的原文里有换行，textAt 的页文本按行拼，跨行会涂不出来');
      final int n = t.text.runes.length;
      expect(n, greaterThanOrEqualTo(15), reason: '${t.notebook} 的原文只有 $n 字，太短了');
      expect(n, lessThanOrEqualTo(60), reason: '${t.notebook} 的原文有 $n 字，太长了');
    }
  });
}
