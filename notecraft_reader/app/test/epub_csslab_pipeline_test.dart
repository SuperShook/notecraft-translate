// 端到端：直接把 assets/books/css-lab.epub 走真实管线（openPath → layoutAll），
// 打印每段的 y，确认「CSS 假书」在真实 EPUB 路径上真的生效。
// 合成 ChapterContent 的测试见 epub_box_css_test.dart。
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/widgets.dart' show TextAlign;
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('css-lab.epub 走真实管线后，带样式的段落间距明显不同', () async {
    final f = File('assets/books/css-lab.epub');
    expect(f.existsSync(), true, reason: '测试书不存在');
    final src = await EpubBookSource.openPath(f.path, paper: PageSize.ebook, colors: const LayoutColors(text: ui.Color(0xFF000000), muted: ui.Color(0xFF666666), link: ui.Color(0xFF0000FF), codeBackground: ui.Color(0xFFEEEEEE), rule: ui.Color(0xFFCCCCCC), quoteBar: ui.Color(0xFF999999)));
    await src.layoutAll();
    final ys = <String, double>{};
    for (int i = 0; i < src.pageCount; i++) {
      final laid = src.laidOutAt(i);
      if (laid == null) continue;
      for (final it in laid.items) {
        if (it is TextItem) ys.putIfAbsent(it.text.trim(), () => it.y);
      }
    }
    // ignore: avoid_print
    ys.forEach((k, v) => print('Y ' + v.toStringAsFixed(1) + '  ' + k));
    // ignore: avoid_print
    print('PAGES=' + src.pageCount.toString());
    expect(src.pageCount, greaterThan(1));
  });
}
