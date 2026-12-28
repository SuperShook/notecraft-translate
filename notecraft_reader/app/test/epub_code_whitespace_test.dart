import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';

void main() {
  test('SourceCodePro-styled tree preserves semantic ideographic spaces without inline-code styling', () {
    final ChapterContent c = parseChapterHtml(
      '<html><head><style>div.code p { font-family: "DK-CODE","SourceCodePro-Regular","黑体"; }</style></head><body>'
      '<div class="code"><p>└─OEBPS</p><p>　　│　content.opf</p><p>　　├─Text</p></div>'
      '</body></html>',
      basePath: 'OEBPS/Text/tree.xhtml',
      resolveHref: resolveHref,
    );
    expect(c.blocks, hasLength(3));
    expect(c.blocks[0].runs.single.code, isFalse);
    expect(c.blocks[1].runs.single.code, isFalse);
    expect(c.blocks[1].plainText, '　　│　content.opf');
    expect(c.blocks[2].plainText, '　　├─Text');
    expect(
      c.blocks[1].plainText.codeUnits.where((int c) => c == 0x3000),
      hasLength(3),
    );
  });
}
