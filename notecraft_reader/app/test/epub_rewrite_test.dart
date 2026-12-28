import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/translate_view/epub_rewrite.dart';
import 'package:notecraft/translate_view/epub_translate.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('rewriteXhtmlText：纯文字块换译文保 class；链接/图片/受保护块不动', () {
    const String html =
        '<html><body>'
        '<p class="lead">Hello <b>world</b></p>'
        '<p><a href="x.html">Link</a></p>'
        '<p>Before <img src="i.png"/> After</p>'
        '<figure><img src="i.png"/></figure>'
        '<table><tr><td>Cell</td></tr></table>'
        '</body></html>';
    final EpubXhtmlRewrite rw = rewriteXhtmlText(html, <String, String>{
      'Hello world': '你好世界',
      'Link': '链接',
      'Before After': '前后',
      'Cell': '单元格',
    });
    expect(rw.changed, isTrue);
    expect(rw.matched, 4);
    expect(rw.html, contains('class="lead"'));
    // 行内标签保留：b 仍在，译文按比例分配（p 直接文本 2 字 + b 内 2 字）
    expect(rw.html, contains('<b>世界</b>'));
    expect(rw.html, contains('你好'));
    expect(rw.html, isNot(contains('Hello')));
    expect(rw.html, isNot(contains('world')));
    // 链接文字跟随翻译，href 保留（不再整块跳过）
    expect(rw.html, contains('href="x.html"'));
    expect(rw.html, contains('>链接</a>'));
    expect(rw.html, isNot(contains('>Link<')));
    expect(rw.html, contains('src="i.png"'));
    // 含行内图的段落：文字换译文、img 原样保留在块内
    expect(rw.html, contains('前'));
    expect(rw.html, contains('后'));
    expect(RegExp('<img').allMatches(rw.html).length, 2);
    expect(rw.html, contains('单元格'));
    // 无命中/空译文表：原样返回
    final EpubXhtmlRewrite none = rewriteXhtmlText(
      html,
      const <String, String>{},
    );
    expect(none.changed, isFalse);
    expect(identical(none.html, html), isTrue);
  });

  test('真实 EPUB 回写：译文写入后可被引擎重新打开并排出译文文本，CSS/mimetype 保留', () async {
    final File f = File('assets/books/sample-epub3.epub');
    expect(f.existsSync(), isTrue);
    final Uint8List bytes = f.readAsBytesSync();
    final EpubBookSource src = await EpubBookSource.openPath(
      f.path,
      paper: PageSize.ebook,
      colors: _colors,
    );
    await src.layoutAll();
    final List<EpubBlock> blocks = epubBlocksForPage(src, 0);
    expect(blocks, isNotEmpty);
    final EpubBlock b0 = blocks.firstWhere(
      (EpubBlock b) => b.text.trim().length > 2,
    );
    const String tr = '【译文验证段】';
    final EpubRewriteResult res = rewriteEpubWithTranslations(
      bytes,
      <String, String>{b0.text: tr},
    );
    expect(res.matchedBlocks, greaterThan(0));
    expect(res.changedFiles, greaterThan(0));
    expect(res.bytes.length, greaterThan(1000));
    src.dispose();

    final Directory dir = Directory.systemTemp.createTempSync('nc_epub_rw_');
    try {
      final String outPath = dir.path + Platform.pathSeparator + 'out.epub';
      File(outPath).writeAsBytesSync(res.bytes);
      final EpubBookSource out = await EpubBookSource.openPath(
        outPath,
        paper: PageSize.ebook,
        colors: _colors,
      );
      await out.layoutAll();
      bool found = false;
      for (int p = 0; p < out.pageCount && !found; p++) {
        final LaidOutPage? laid = out.laidOutAt(p);
        if (laid == null) continue;
        for (final PageItem it in laid.items) {
          if (it is TextItem && it.text.contains(tr)) found = true;
        }
      }
      expect(found, isTrue, reason: '重新打开回写 EPUB 应能看到译文文本');
      out.dispose();
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('回写输出路径：transview/epub_trans_<book>_<lang>_trans.epub', () {
    final String p = epubTranslatedEpubPath(
      exeBaseDir: 'C:/app',
      bookKey: 'a/b',
      lang: 'zh',
    );
    expect(p, endsWith('_trans.epub'));
    expect(p, contains('transview'));
  });

  test('内存 EPUB 回写：nav.xhtml 目录链接文字翻译且 href/ol 结构保留，mimetype 原样', () {
    const String nav =
        '<html><body><nav epub:type="toc"><ol>'
        '<li><a href="c1.xhtml">Chapter 1</a></li>'
        '<li><a href="c2.xhtml">Chapter 2</a></li>'
        '</ol></nav></body></html>';
    const String c1 =
        '<html><body><h1>Chapter 1</h1><p>Hello world</p></body></html>';
    final Archive a = Archive();
    a.addFile(
      ArchiveFile.bytes('mimetype', utf8.encode('application/epub+zip')),
    );
    a.addFile(ArchiveFile.bytes('OEBPS/nav.xhtml', utf8.encode(nav)));
    a.addFile(ArchiveFile.bytes('OEBPS/c1.xhtml', utf8.encode(c1)));
    final Uint8List bytes = Uint8List.fromList(ZipEncoder().encodeBytes(a));
    final EpubRewriteResult res = rewriteEpubWithTranslations(
      bytes,
      <String, String>{
        'Chapter 1': '第一章',
        'Chapter 2': '第二章',
        'Hello world': '你好世界',
      },
    );
    // nav: li Chapter1, li Chapter2；c1: h1 Chapter1 + p Hello world = 4 处
    expect(res.matchedBlocks, 4);
    expect(res.changedFiles, 2);
    final Archive out = ZipDecoder().decodeBytes(res.bytes);
    expect(out.files.first.name, 'mimetype');
    expect(
      utf8.decode(out.find('mimetype')!.readBytes()!),
      'application/epub+zip',
    );
    final String navOut = utf8.decode(
      out.find('OEBPS/nav.xhtml')!.readBytes()!,
    );
    expect(navOut, contains('第一章'));
    expect(navOut, contains('第二章'));
    expect(navOut, contains('href="c1.xhtml"'));
    expect(navOut, contains('href="c2.xhtml"'));
    expect(navOut, contains('<ol>'));
    final String c1Out = utf8.decode(out.find('OEBPS/c1.xhtml')!.readBytes()!);
    expect(c1Out, contains('你好世界'));
    expect(c1Out, contains('第一章'));
  });
}
