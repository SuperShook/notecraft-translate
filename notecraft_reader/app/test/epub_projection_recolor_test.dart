import 'dart:io';
import 'dart:ui' as ui;

import 'package:notecraft/reader/paged/paged_selection.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart';
import 'package:notecraft/reader/paged/paged_mark_projection.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('theme preserves mark projection after reflow', () async {
    await (FontLoader(
      'NotoSansSC',
    )..addFont(rootBundle.load('assets/fonts/NotoSansSC-VF.ttf'))).load();
    final typo = EbookTypo.forLanguage('zh').copyWith(bodySize: 24);
    final src = await EpubBookSource.openData(
      File('assets/books/css-accept.epub').readAsBytesSync(),
      colors: _light,
      typo: typo,
      paper: PageSize.ebook,
      fontFamily: 'NotoSansSC',
    );
    await src.layoutPrefix(count: 1);
    final map = src.chapterSlotOf(0)!.layout.blockFragments;
    print('first chapter $map');
    final errors = <String>[];
    final marks = <PagedMark>[];
    for (final p in [0, 1]) {
      final entry = map.entries.firstWhere(
        (e) => e.value.any((f) => f.page == p),
      );
      final f = entry.value.firstWhere((f) => f.page == p);
      PagedTextHit hit(int i) => PagedTextHit(
        page: p,
        itemIndex: f.itemIndex,
        charOffset: i,
        chapterIndex: 0,
        blockIndex: entry.key,
        blockCharOffset: f.start + i,
      );
      final sel = pagedSelect(src.laidOutAt(p)!, p, hit(0), hit(5))!;
      marks.add(
        PagedMark(
          segments: [
            PagedMarkSegment(
              page: p,
              rects: sel.rects,
              text: sel.text,
              from: hit(0),
              to: hit(sel.text.length),
            ),
          ],
          text: sel.text,
          style: PagedMarkStyle.highlighter,
          color: Colors.yellow,
        ),
      );
    }
    final cross = PagedMark(
      segments: marks.expand((m) => m.segments).toList(),
      text: marks.map((m) => m.text).join(),
      style: PagedMarkStyle.highlighter,
      color: Colors.yellow,
    );
    final tinted = pagedMarkWithColor(cross, const Color(0x8855bbff));
    Future<List<String>> check(
      String tag,
      EpubBookSource book,
      PagedMark mark,
    ) async {
      final table = book.chapterSlotOf(0)!.layout.blockFragments;
      final projected = projectMark(mark, book);
      final result = <String>[];
      for (final s in mark.segments) {
        final a = resolveHit(s.from!, book), b = resolveHit(s.to!, book);
        final text = a == null || b == null
            ? null
            : pagedCrossPageFragments(
                book,
                PagedTextHit(
                  page: a.page,
                  itemIndex: a.itemIndex,
                  charOffset: a.charOffset,
                ),
                PagedTextHit(
                  page: b.page,
                  itemIndex: b.itemIndex,
                  charOffset: b.charOffset,
                ),
              ).map((f) => f.text).join();
        result.add('$a $b $text');
        print(
          '$tag fragments=${table.values.expand((f) => f).length} saved=${s.text} resolved=$a $b text=$text',
        );
        if (text != s.text) errors.add('$tag: $text != ${s.text}');
      }
      for (final s in projected) {
        print('$tag page=${s.page} rects=${s.rects}');
        result.add('${s.page} ${s.rects}');
        if (const bool.fromEnvironment('CAPTURE')) {
          final rec = ui.PictureRecorder();
          final canvas = Canvas(rec);
          final colors = tag == 'theme' || tag == '36' ? _dark : _light;
          canvas.drawColor(colors.paper!, BlendMode.src);
          paintLaidOutPage(canvas, book.laidOutAt(s.page)!, colors: colors);
          for (final r in s.rects) {
            canvas.drawRect(r, Paint()..color = mark.color);
          }
          final image = await rec.endRecording().toImage(640, 900);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File('../$tag-${s.page}.png')
              .writeAsBytesSync(bytes!.buffer.asUint8List());
          image.dispose();
        }
      }
      return result;
    }

    final original = await check('create', src, cross);
    expect(await check('color', src, tinted), original);
    await src.relayout(typo: typo.copyWith(bodySize: 36));
    final large = await check('large', src, tinted);
    final dark = src.recolorOnly(_dark);
    final theme = await check('theme', dark, tinted);
    await dark.relayout(typo: typo.copyWith(bodySize: 36));
    expect(await check('36', dark, tinted), large);
    expect(errors, isEmpty);
    expect(theme, large);
  });
}
