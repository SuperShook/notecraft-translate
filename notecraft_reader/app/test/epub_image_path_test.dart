// EPUB 图片链路回归测试。
//
// 这里盯的都是「图静静地消失」这一类 bug —— 它们不抛异常、不白屏，
// 只是那一页少了一张图，测试不写就永远发现不了。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';

const List<String> _samples = [
  'sample-epub3.epub',
  'sample-epub2.epub',
  'sample-epub-mixed.epub',
];

void main() {
  test('resolveHref：basePath 是文件也要正确解析（曾经整片插图消失）', () {
    // 根因：_join 只把 base 与 rel 直接串起来，于是章节里的
    // `../images/a.png` 被拼成 `OEBPS/text/ch1.xhtml../images/a.png`。
    expect(resolveHref('OEBPS/text/ch1.xhtml', '../images/a.png'), 'OEBPS/images/a.png');
    expect(resolveHref('OEBPS/text/ch1.xhtml', 'images/a.png'), 'OEBPS/text/images/a.png');
    expect(resolveHref('OEBPS/text/ch1.xhtml', './a.png'), 'OEBPS/text/a.png');
    // 目录（带尾斜杠）与根目录的文件两种都要成立 —— 内部调用点传的是目录。
    expect(resolveHref('OEBPS/text/', 'images/a.png'), 'OEBPS/text/images/a.png');
    expect(resolveHref('ch1.xhtml', 'a.png'), 'a.png');
    expect(resolveHref('', 'a.png'), 'a.png');
    // 绝对路径不走拼接。
    expect(resolveHref('OEBPS/text/', '/images/a.png'), 'images/a.png');
  });

  test('findFile：路径大小写不一致也要找得到', () {
    final book = parseEpub(File('assets/books/sample-epub3.epub').readAsBytesSync());
    // 挑一个真实存在的条目，构造一个大小写不同的写法。
    final real = book.archive.files.firstWhere((f) => f.name.contains('/')).name;
    expect(book.findFile(real), isNotNull);
    expect(book.findFile(real.toUpperCase()), isNotNull);
    expect(book.findFile(Uri.encodeComponent(real)), isNotNull);
  });

  test('每一张正文插图都能在 zip 里找到', () {
    for (final name in _samples) {
      final book = parseEpub(File('assets/books/$name').readAsBytesSync());
      var images = 0;
      for (final spine in book.linearSpine) {
        final item = spine.item;
        if (item == null || !item.isXhtml) continue;
        final raw = book.readFile(item.fullPath);
        if (raw == null) continue;
        final content = parseChapterHtml(
          String.fromCharCodes(raw),
          basePath: item.fullPath,
          resolveHref: resolveHref,
        );
        for (final b in content.blocks) {
          if (b.kind != BlockKind.image) continue;
          final src = b.imageSrc;
          if (src == null || src.startsWith('data:')) continue;
          images++;
          expect(
            book.findFile(src),
            isNotNull,
            reason: '$name / ${item.fullPath}: 图片路径 "$src" 在 zip 里找不到',
          );
        }
      }
      // 样书里确实有插图，否则这条测试会「因为没图而通过」。
      expect(images, greaterThan(0), reason: '$name 里一张插图都没解析出来');
    }
  });

  test('display:none 的内容不进正文', () {
    const html = '''
      <html><head><style>
        .hidden { display: none; }
        .b { font-weight: bold; }
      </style></head>
      <body>
        <p class="hidden">不该出现</p>
        <p class="b">该出现的粗体</p>
      </body></html>''';
    final content = parseChapterHtml(
      html,
      basePath: 'ch1.xhtml',
      resolveHref: resolveHref,
    );
    final all = content.blocks.map((b) => b.plainText).join('|');
    expect(all.contains('不该出现'), isFalse, reason: 'display:none 的内容漏出来了');
    expect(all.contains('该出现的粗体'), isTrue);
    final bold = content.blocks.last.runs.first.bold;
    expect(bold, isTrue, reason: 'class 驱动的粗体丢了');
  });

  test('SVG 里包着的光栅图要剥出来，不能整块丢掉', () {
    const html = '''
      <html><body>
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 600 800">
          <image xlink:href="cover.png" width="600" height="800"/>
        </svg>
      </body></html>''';
    final content = parseChapterHtml(
      html,
      basePath: 'text/cover.xhtml',
      resolveHref: resolveHref,
    );
    final imgs = content.blocks.where((b) => b.kind == BlockKind.image).toList();
    expect(imgs.length, 1, reason: '内联 SVG 的封面图没被剥出来');
    expect(imgs.first.imageSrc, 'text/cover.png');
  });

  test('绝对找不到的 SVG 会留下警告，而不是静默消失', () {
    const html = '<html><body><img src="images/deco.svg"/></body></html>';
    final content = parseChapterHtml(
      html,
      basePath: 'text/ch1.xhtml',
      resolveHref: resolveHref,
      readText: (path) => null, // 书里根本没有这个文件
    );
    expect(content.warnings, isNotEmpty);
  });
}
