// 真实管线验收：assets/books/css-margin-right.epub 走 openPath → layoutAll，
// 量每段的可用宽度与右边界，确认 margin-right 真的把它收窄了。
//
// 为什么用真书而不是合成 ChapterContent：合成用例绕过了 EPUB 解析、样式表
// 合并与整章分页；真书证明这条属性在用户实际打开的路径上生效。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

TextItem _para(EpubBookSource src, String label) {
  for (int i = 0; i < src.pageCount; i++) {
    final LaidOutPage? page = src.laidOutAt(i);
    if (page == null) continue;
    for (final PageItem it in page.items) {
      if (it is TextItem && it.text.startsWith(label)) return it;
    }
  }
  fail('找不到段落 ' + label);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('css-margin-right.epub：右边距把文字与底色一起收窄', () async {
    final File f = File('assets/books/css-margin-right.epub');
    expect(f.existsSync(), true, reason: '验收书不存在');

    final EbookTypo typo = EbookTypo.forLanguage('zh');
    final EpubBookSource src = await EpubBookSource.openPath(
      f.path,
      paper: PageSize.ebook,
      colors: _colors,
      typo: typo,
    );
    await src.layoutAll();

    final double em = typo.bodySize;
    final TextItem p1 = _para(src, '第1段');
    final TextItem p2 = _para(src, '第2段');
    final TextItem p3 = _para(src, '第3段');
    final TextItem p4 = _para(src, '第4段');
    final TextItem p5 = _para(src, '第5段');
    final TextItem p7 = _para(src, '第7段');

    void dump(String tag, TextItem t) {
      // ignore: avoid_print
      print('MR ' +
          tag +
          ' x=' +
          t.x.toStringAsFixed(1) +
          ' availW=' +
          t.availW.toStringAsFixed(1) +
          ' right=' +
          (t.x + t.availW).toStringAsFixed(1) +
          ' lines=' +
          t.painter.computeLineMetrics().length.toString());
    }

    dump('p1', p1);
    dump('p2', p2);
    dump('p3', p3);
    dump('p4', p4);
    dump('p5', p5);
    dump('p7', p7);
    // ignore: avoid_print
    print('MR pages=' + src.pageCount.toString() + ' em=' + em.toStringAsFixed(1));

    expect(p2.availW, closeTo(p1.availW - 2 * em, 0.6));
    expect(p3.availW, closeTo(p1.availW - 6 * em, 0.6));
    expect(p4.availW, closeTo(p1.availW, 0.01));
    expect(p7.availW, closeTo(p1.availW, 0.01));
    // 左边距走首行缩进（x），右边距走可用宽度（availW）：两者互不覆盖。
    expect(p5.x, greaterThan(p1.x + 2.5 * em));
    expect(p5.availW, closeTo(p1.availW - 3 * em, 0.6));
    // 行数不做跨段比较：每段文字长度不同，行数差不能归因于 CSS。
    // 同一段文字在有无 margin-right 下的折行差异由 epub_box_css_test 钉住。
  });
}
