import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';

void main() {
  test('两个 figure 拿到不同 gid', () {
    const String xhtml = '''
<html xmlns="http://www.w3.org/1999/xhtml"><body>
  <figure><img src="a.png"/><figcaption><p><a id="f1">F1</a></p></figcaption></figure>
  <figure><img src="b.png"/><figcaption><p><a id="f2">F2</a></p></figcaption></figure>
</body></html>''';
    final ChapterContent c = parseChapterHtml(
      xhtml,
      basePath: 'OPS/c.xhtml',
      resolveHref: (String b, String h) => h,
      readText: (String p) => null,
    );
    for (int i = 0; i < c.blocks.length; i++) {
      // ignore: avoid_print
      print('block[$i] kind=${c.blocks[i].kind} gid=${c.blocks[i].figureGroupId} img=${c.blocks[i].imageSrc}');
    }
    final List<int?> gids = c.blocks
        .where((Block b) => b.imageSrc != null)
        .map((Block b) => b.figureGroupId)
        .toList();
    // ignore: avoid_print
    print('imageGids=$gids');
    expect(gids.length, 2);
    expect(gids[0], isNot(gids[1]), reason: '两个 figure 必须不同组');
  });
}