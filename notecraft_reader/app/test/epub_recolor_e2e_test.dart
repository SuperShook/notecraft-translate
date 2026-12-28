import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_model.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';

const LayoutColors _light = LayoutColors(
  text: Color(0xFF1C1917),
  muted: Color(0xFF78716C),
  link: Color(0xFF2563EB),
  codeBackground: Color(0xFFF2EFE6),
  rule: Color(0xFFE7E2D6),
  quoteBar: Color(0xFFD97706),
  paper: Color(0xFFFFFFFF),
);
const LayoutColors _dark = LayoutColors(
  text: Color(0xFFF5F0E8),
  muted: Color(0xFFA8A096),
  link: Color(0xFF60A5FA),
  codeBackground: Color(0xFF26211C),
  rule: Color(0xFF332C25),
  quoteBar: Color(0xFFF59E0B),
  paper: Color(0xFF241F17),
);

/// 端到端验 `recolorOnly`：**真书**、真排版，换色后每一页每个 TextItem 的
/// 颜色必须变成新主题的。用户报「切主题快了但字体不反色」，这条能定位到
/// 底是哪一层没生效。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('recolorOnly 之后每一页的文字颜色都变成新主题', () async {
    final ByteData raw = await rootBundle.load('assets/books/sample-epub2.epub');
    final Uint8List bytes = raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
    final EpubBookSource src = await EpubBookSource.openData(
      bytes,
      colors: _light,
      typo: EbookTypo.forLanguage(null),
      paper: PageSize.ebook,
      fontFamily: 'NotoSansSC',
    );
    // 只排前几章，够验颜色了（整本要几秒，测试不必等）。
    await src.layoutPrefix(count: 3);
    expect(src.pageCount, greaterThan(0));

    final EpubBookSource recolored = src.recolorOnly(_dark);
    expect(recolored.pageCount, src.pageCount, reason: '页数必须不变');

    int checked = 0;
    for (int p = 0; p < recolored.pageCount; p++) {
      final LaidOutPage? page = recolored.laidOutAt(p);
      if (page == null) continue;
      for (final PageItem item in page.items) {
        if (item is! TextItem) continue;
        final TextSpan root = item.painter.text! as TextSpan;
        final Color? c = root.style?.color;
        expect(c, _dark.text,
            reason: '第 $p 页的文字颜色没换成深色主题（实际 $c）');
        checked++;
      }
    }
    expect(checked, greaterThan(0), reason: '至少要检查到一个 TextItem，否则这条测试是空跑');
    src.dispose();
    recolored.dispose();
  });
}