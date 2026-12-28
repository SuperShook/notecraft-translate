import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';

// 真开样张，不 mock：字框是 TextPainter 算出来的，mock 掉就等于没测。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const String asset = 'assets/books/sample-epub2.epub';
  const String needle = '提手采要求拇指与食指夹住芽叶';

  late EpubBookSource src;

  setUpAll(() async {
    final ByteData bytes = await rootBundle.load(asset);
    final Uint8List data = bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
    src = await EpubBookSource.openData(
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
  });

  tearDownAll(() => src.dispose());

  // **不硬编码页码**：纸尺寸一变（420×630 → A4）分页就变，那句话会跑到
  // 别的页。先找它在哪一页，再查那一页 —— 纸再变也不坏。
  Future<int> pageOfNeedle() async {
    for (int p = 0; p < src.pageCount; p++) {
      if ((await src.textAt(p)).contains(needle)) return p;
    }
    return -1;
  }

  test('那句话在某一页的纯文本里', () async {
    final int p = await pageOfNeedle();
    expect(p, greaterThanOrEqualTo(0), reason: '整本书里都找不到「$needle」');
  });

  test('那句话能翻译成页内矩形，且都落在纸内', () async {
    final int p = await pageOfNeedle();
    expect(p, greaterThanOrEqualTo(0));
    final List<ui.Rect> rects = await src.rectsForTextOn(p, needle);
    expect(rects, isNotEmpty);

    final PageSize page = src.pageSizeAt(p);
    for (final ui.Rect r in rects) {
      expect(r.left, greaterThanOrEqualTo(0));
      expect(r.top, greaterThanOrEqualTo(0));
      expect(r.right, lessThanOrEqualTo(page.width));
      expect(r.bottom, lessThanOrEqualTo(page.height));
      expect(r.width, greaterThan(0));
      expect(r.height, greaterThan(0));
    }
  });

  test('页面上没有的句子返回空列表', () async {
    final List<ui.Rect> rects = await src.rectsForTextOn(6, '这句话在这页里绝对不存在');
    expect(rects, isEmpty);
  });

  test('越界页码拿不到排版结果', () {
    expect(src.laidOutAt(9999), isNull);
    expect(src.laidOutAt(-1), isNull);
  });
}
