// 目录页码的回归测试。
//
// 要钉住的是「同一章文件下面的小节必须各自落到自己的页」，两条路都要走通：
//   1. 目录条目带 `#锚点`  → 用锚点（准）
//   2. 目录条目不带锚点    → 只能按标题文字回查（很多中文书就是这样，
//      实测某本 51 条目录里 0 条带 `#`，改之前所有小节都指向章首页）
// 只要有一条退化，这里的断言就会红。
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:notecraft/engines/book_model.dart' show TocEntry;
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF1C1917),
  muted: ui.Color(0xFF57534E),
  link: ui.Color(0xFF1D4ED8),
  codeBackground: ui.Color(0xFFEDE9E0),
  rule: ui.Color(0xFFD8D2C2),
  quoteBar: ui.Color(0xFFF59E0B),
  paper: ui.Color(0xFFF5F0E8),
);

/// 一节正文。要撑到几页，否则两个标题会落在同一页上，测试就白测了。
String _filler(int n) =>
    List.generate(n, (i) => '<p>第 $i 段：填充用的中文正文，目的是把这一章撑到好几页。</p>').join();

String _chapter(String aId, String aText, String bId, String bText) =>
    '''
<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>t</title></head><body>
<h1 id="$aId">$aText</h1>
${_filler(60)}
<h2 id="$bId">$bText</h2>
${_filler(60)}
</body></html>''';

/// 造一本两章的小书。ch1 的目录条目带锚点，ch2 的不带 —— 两条路一次测全。
Uint8List _buildBook() {
  const container = '''
<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>''';

  const opf = '''
<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bid">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>目录测试书</dc:title><dc:identifier id="bid">toc-test</dc:identifier><dc:language>zh</dc:language>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="c2" href="ch2.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="c1"/><itemref idref="c2"/></spine>
</package>''';

  const nav = '''
<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<head><title>目录</title></head><body>
<nav epub:type="toc"><ol>
  <li><a href="ch1.xhtml#h1a">甲目</a>
    <ol><li><a href="ch1.xhtml#h1b">乙目</a></li></ol>
  </li>
  <li><a href="ch2.xhtml">丙目</a>
    <ol><li><a href="ch2.xhtml">丁目</a></li></ol>
  </li>
</ol></nav>
</body></html>''';

  // 注意 size 必须是**字节数**：中文是多字节，用 String.length 当 size 会让
  // zip 目录里记的长度偏小，解压时抛「decoded data is larger than N bytes allowed」。
  ArchiveFile f(String name, String text) {
    final b = Uint8List.fromList(utf8.encode(text));
    return ArchiveFile(name, b.length, b);
  }

  final archive = Archive()
    ..addFile(f('mimetype', 'application/epub+zip'))
    ..addFile(f('META-INF/container.xml', container))
    ..addFile(f('OEBPS/content.opf', opf))
    ..addFile(f('OEBPS/nav.xhtml', nav));

  archive
    ..addFile(f('OEBPS/ch1.xhtml', _chapter('h1a', '甲目', 'h1b', '乙目')))
    ..addFile(f('OEBPS/ch2.xhtml', _chapter('h2a', '丙目', 'h2b', '丁目')));

  return Uint8List.fromList(ZipEncoder().encode(archive));
}

/// 一小段带锚点的文字，紧跟一个**强制另起一页**的标题。
///
/// 这个形状专门用来钉住一个真 bug：锚点曾经记的是「翻页那一刻推算出来的页号」，
/// 于是锚点那段明明还在这一页上，跳转却指到了下一页。
Uint8List _buildAnchorBreakBook() {
  const container = '''
<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>''';

  const opf = '''
<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bid">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>锚点测试书</dc:title><dc:identifier id="bid">anchor-test</dc:identifier><dc:language>zh</dc:language>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="c1"/></spine>
</package>''';

  const nav = '''
<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<head><title>目录</title></head><body>
<nav epub:type="toc"><ol>
  <li><a href="ch1.xhtml#tail">锚点段</a></li>
  <li><a href="ch1.xhtml#h2">乙目</a></li>
</ol></nav>
</body></html>''';

  final ch1 =
      '''
<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>t</title></head><body>
${_filler(6)}
<p id="tail">锚点段</p>
<h2 id="h2" style="page-break-before: always">乙目</h2>
${_filler(10)}
</body></html>''';

  ArchiveFile f(String name, String text) {
    final b = Uint8List.fromList(utf8.encode(text));
    return ArchiveFile(name, b.length, b);
  }

  final archive = Archive()
    ..addFile(f('mimetype', 'application/epub+zip'))
    ..addFile(f('META-INF/container.xml', container))
    ..addFile(f('OEBPS/content.opf', opf))
    ..addFile(f('OEBPS/nav.xhtml', nav))
    ..addFile(f('OEBPS/ch1.xhtml', ch1));

  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('解析目录时必须留住 #锚点', () {
    final book = parseEpub(_buildBook());
    expect(book.toc.length, 2);
    expect(book.toc.first.href, 'OEBPS/ch1.xhtml');
    expect(book.toc.first.anchor, 'h1a');
    expect(book.toc.first.children.first.anchor, 'h1b');
    // 第二章的条目本来就没锚点，不能凭空造一个。
    expect(book.toc[1].href, 'OEBPS/ch2.xhtml');
    expect(book.toc[1].anchor, isNull);
  });

  test('目录里的小节各落各页（带锚点与不带锚点两条路）', () async {
    final bytes = _buildBook();
    final src = await EpubBookSource.openData(bytes, colors: _colors);
    await src.layoutAll();
    final toc = await src.outline();

    expect(toc.map((e) => e.title).toList(), ['甲目', '乙目', '丙目', '丁目']);
    expect(src.pageCount, greaterThan(4));

    final a = toc[0].page;
    final b = toc[1].page;
    final c = toc[2].page;
    final d = toc[3].page;

    // 带锚点：乙目在甲目之后，且不能再等于章首页。
    expect(b, greaterThan(a), reason: '带 #锚点的小节没有落到自己的页');
    // 换章：丙目在乙目之后。
    expect(c, greaterThan(b));
    // 不带锚点：丁目和丙目共用一个 href，只能靠标题文字回查 —— 这里必须分开。
    expect(d, greaterThan(c), reason: '没有锚点的小节退化成了章首页');
    final resolved = src.resolveTocTarget(toc[3]);
    expect(resolved?.page, d);
    expect(resolved?.paperY, isNotNull,
        reason: 'NCX没有fragment时仍按标题行落点，不只跳页顶');
  });

  test('重排后目录保留原href并解析为当前页', () async {
    final src = await EpubBookSource.openData(
      _buildAnchorBreakBook(),
      colors: _colors,
    );
    await src.layoutAll();
    final TocEntry original = (await src.outline()).first;
    expect(original.targetHref, 'OEBPS/ch1.xhtml');
    expect(original.targetFragment, 'tail');
    final int oldPage = original.page;

    await src.relayout(
      typo: EbookTypo.forLanguage(null).copyWith(bodySize: 32),
    );
    final resolved = src.resolveTocTarget(original);
    final TocEntry current = (await src.outline()).first;
    expect(resolved, isNotNull);
    expect(
      current.page,
      resolved!.page,
      reason: '重排后的目录显示页必须来自新排版的href/fragment',
    );
    expect(current.page, isNot(oldPage), reason: '夹具字号变化必须改变锚点页，证明没有复用旧page');
    expect(resolved.paperY, isNotNull, reason: '目录fragment应保留页内落点');
  });

  test('锚点指向它那段文字真正落在的页，不是翻页那一刻的页号', () async {
    final src = await EpubBookSource.openData(
      _buildAnchorBreakBook(),
      colors: _colors,
    );
    await src.layoutAll();
    final toc = await src.outline();

    // 「锚点段」只在那一小段里出现，先在排好的正文里找出它真正落在第几页。
    final truth = <int>[];
    for (var p = 0; p < src.pageCount; p++) {
      final t = (await src.textAt(p)).replaceAll(RegExp(r'\s+'), '');
      if (t.contains('锚点段')) truth.add(p);
    }
    expect(truth, isNotEmpty, reason: '样张没排出来，是测试本身的问题');

    expect(toc.first.page, truth.first, reason: '锚点记成了「翻页那一刻」的页号，比它真正在的页晚了一页');
    // 强制另起一页的标题必须排在锚点那段之后。
    expect(toc[1].page, greaterThan(toc.first.page));
  });
}
