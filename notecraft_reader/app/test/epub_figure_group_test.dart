// figure 分组 id 的规格测试。
//
// 用户 2026-11-21：「图/表格依旧空白。你到底能不能跑通一次啊？自己推演一次到底
// 问题出在哪里啊……自己单元推演测试不就得了」。
//
// 直接验证：`<figure>` 里的图片块和图注块是否带同一个 `figureGroupId`。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';

void main() {
  test('figure 里的块都带同一个 figureGroupId', () {
    const String xhtml = '''
<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><body>
  <p>正文一段。</p>
  <figure>
    <img src="images/f1.png" alt="图一"/>
    <figcaption><p><a id="fig-0001">Figure 1.1</a> 图注文字。</p></figcaption>
  </figure>
  <p>正文二段。</p>
</body></html>''';

    final ChapterContent content = parseChapterHtml(
      xhtml,
      basePath: 'OPS/c01.xhtml',
      resolveHref: (String base, String rel) => rel,
      readText: (String p) => null,
    );

    for (int i = 0; i < content.blocks.length; i++) {
      final Block b = content.blocks[i];
      // ignore: avoid_print
      print('block[$i] kind=${b.kind} gid=${b.figureGroupId} '
          'img=${b.imageSrc} textLen=${b.plainText.length}');
    }

    final List<Block> withGid =
        content.blocks.where((Block b) => b.figureGroupId != null).toList();
    expect(withGid, isNotEmpty,
        reason: 'figure 里的块必须带 figureGroupId，否则浮窗找不到图片');

    final Block imgBlock =
        content.blocks.firstWhere((Block b) => b.imageSrc != null);
    expect(imgBlock.figureGroupId, isNotNull, reason: '图片块要带 gid');

    final int? anchorBlock = content.anchors['fig-0001'];
    expect(anchorBlock, isNotNull, reason: '图注锚点要能查到块下标');
    expect(content.blocks[anchorBlock!].figureGroupId, imgBlock.figureGroupId,
        reason: '图注块与图片块必须同组');
  });
}