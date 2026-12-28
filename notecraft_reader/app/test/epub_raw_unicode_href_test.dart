// Real-world EPUB path edge: raw CJK filenames in manifest/nav/NCX hrefs must
// not abort Uri.decodeComponent. Percent escapes in the same href still decode,
// and malformed percent sequences from dirty books stay literal.
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';

Uint8List _bookBytes() {
  const String container = '''
<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
 <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>''';
  const String opf = '''
<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bid">
 <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
  <dc:title>中文路径测试</dc:title><dc:identifier id="bid">unicode-href</dc:identifier><dc:language>zh</dc:language>
 </metadata>
 <manifest>
  <item id="nav" href="目录 导航.xhtml" media-type="application/xhtml+xml" properties="nav"/>
  <item id="c1" href="正文/第一%20章.xhtml" media-type="application/xhtml+xml"/>
  <item id="img" href="图/封%20面.png" media-type="image/png"/>
  <item id="badimg" href="图/坏%ZZ名.png" media-type="image/png"/>
 </manifest>
 <spine><itemref idref="c1"/></spine>
</package>''';
  const String nav = '''
<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<head><title>目录</title></head><body><nav epub:type="toc"><ol>
 <li><a href="正文/第一%20章.xhtml#第一节">原始中文目录</a></li>
</ol></nav></body></html>''';
  const String ch = '''
<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>章</title></head><body><p>正文可见</p></body></html>''';
  ArchiveFile f(String name, List<int> bytes) =>
      ArchiveFile(name, bytes.length, bytes);
  ArchiveFile text(String name, String value) => f(name, utf8.encode(value));
  final Archive archive = Archive()
    ..addFile(text('mimetype', 'application/epub+zip'))
    ..addFile(text('META-INF/container.xml', container))
    ..addFile(text('OEBPS/content.opf', opf))
    ..addFile(text('OEBPS/目录 导航.xhtml', nav))
    ..addFile(text('OEBPS/正文/第一 章.xhtml', ch))
    ..addFile(f('OEBPS/图/封 面.png', const <int>[1, 2, 3]))
    ..addFile(f('OEBPS/图/坏%ZZ名.png', const <int>[4, 5, 6]));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  test('raw CJK hrefs + percent escapes + malformed percent resolve without aborting', () {
    final EpubBook book = parseEpub(_bookBytes());
    expect(book.metadata.title, '中文路径测试');
    expect(book.manifest['c1']!.fullPath, 'OEBPS/正文/第一 章.xhtml');
    expect(book.manifest['img']!.fullPath, 'OEBPS/图/封 面.png');
    expect(book.manifest['badimg']!.fullPath, 'OEBPS/图/坏%ZZ名.png');
    expect(book.manifest['nav']!.fullPath, 'OEBPS/目录 导航.xhtml');
    expect(book.spine.single.idref, 'c1');
    expect(
      utf8.decode(book.readFile('OEBPS/正文/第一 章.xhtml')!),
      contains('正文可见'),
    );
    expect(book.readFile('OEBPS/图/封 面.png'), <int>[1, 2, 3]);
    expect(book.readFile('OEBPS/图/坏%ZZ名.png'), <int>[4, 5, 6]);
    final EpubTocNode toc = book.toc.single;
    expect(toc.title, '原始中文目录');
    expect(toc.href, 'OEBPS/正文/第一 章.xhtml');
    expect(toc.anchor, '第一节');
    expect(
      book.warnings.where((String w) => w.contains('文件在 zip 中不存在')),
      isEmpty,
    );
  });
}
