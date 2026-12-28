// 渲染快照：把一本 EPUB 的每一页渲成 PNG，人眼直接看。
//
// 用户 2026-11-27：「你重新检查一下你的 epub 测试渲染，都哪里错了，我看别的窗口
// 都用什么 golden 测试」—— golden 基准图在不同机器/字体上不稳定，所以这里
// 不存基准，只**导出 PNG**：跑一次测试就得到一堆图，比断言更直接。
//
// 用法：
//   flutter test test/epub_render_snapshot_test.dart
//   图在 H:\DSH workspace\css-lab\render\page-XX.png
//
// 想换书：设置环境变量 "NC_SNAP_BOOK":
//   set NC_SNAP_BOOK=H:\DSH workspace\css-lab\css-lab.epub
import 'dart:io';
import 'dart:typed_data' show ByteData, Uint8List;
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show FontLoader, rootBundle;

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

void main() {
  // `rootBundle.load` 需要先初始化 binding（加载自带字体用）。
  TestWidgetsFlutterBinding.ensureInitialized();

  test('把每页渲成 PNG（人眼看，不做基准比对）', () async {
    final String path = Platform.environment['NC_SNAP_BOOK'] ??
        r'H:\DSH workspace\css-lab\css-lab.epub';
    final File f = File(path);
    if (!f.existsSync()) {
      // ignore: avoid_print
      print('SNAP-SKIP 找不到书: ' + path);
      return;
    }
    // **必须先把自带 CJK 字体灌进测试环境**：`flutter test` 只带 Ahem/Roboto，
    // 中文一律渲染成豆腐块（第一版快照就是这样，字形完全不可信）。
    final FontLoader fl = FontLoader('NotoSansSC');
    fl.addFont(rootBundle.load('assets/fonts/NotoSansSC-VF.ttf'));
    await fl.load();

    final EpubBookSource book = await EpubBookSource.openData(
      f.readAsBytesSync(),
      colors: _colors,
      typo: EbookTypo.forLanguage('zh'),
      paper: PageSize.ebook,
      fontFamily: 'NotoSansSC',
    );
    await book.layoutAll();
    // 图片：先扫所有页收集 `ImageItem.path`，全部解码成 ui.Image，再同步交给
    // 绘制层（`ImageResolver` 是同步签名，拿不到 async frame）。
    final Set<String> paths = <String>{};
    int missing = 0;
    String? missingLabel;
    for (int p = 0; p < book.pageCount; p++) {
      final LaidOutPage? pg = book.laidOutAt(p);
      if (pg == null) continue;
      for (final PageItem it in pg.items) {
        if (it is ImageItem) paths.add(it.path);
        if (it is MissingImageItem) {
          missing++;
          missingLabel ??= it.label;
        }
      }
    }
    // ignore: avoid_print
    print('SNAP-MISS n=' +
        missing.toString() +
        ' label=' +
        (missingLabel ?? '-'));
    final Map<String, ui.Image> decoded = <String, ui.Image>{};
    for (final String p in paths) {
      final Uint8List? bytes = book.imageBytes(p);
      if (bytes == null) continue;
      try {
        final ui.Codec codec = await ui.instantiateImageCodec(bytes);
        final ui.FrameInfo fi = await codec.getNextFrame();
        decoded[p] = fi.image;
      } catch (_) {
        // 坏图跳过：快照里会画成缺图占位，不影响其它页。
      }
    }
    final Directory out = Directory(
        f.parent.path + Platform.pathSeparator + 'render');
    if (!out.existsSync()) out.createSync(recursive: true);
    final int n = book.pageCount;
    for (int p = 0; p < n; p++) {
      final LaidOutPage? page = book.laidOutAt(p);
      if (page == null) continue;
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final ui.Canvas canvas = ui.Canvas(rec);
      canvas.drawRect(
        ui.Rect.fromLTWH(0, 0, page.size.width, page.size.height),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
      // 图片也从缓存里给（第一版没传 resolveImage ⟹ 快照里插图全是空的）。
      paintLaidOutPage(
        canvas,
        page,
        colors: _colors,
        resolveImage: (String p) => decoded[p],
      );
      final ui.Image img = await rec.endRecording().toImage(
        page.size.width.round(),
        page.size.height.round(),
      );
      final ByteData? bd =
          await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      if (bd == null) continue;
      File(out.path +
              Platform.pathSeparator +
              'page-' +
              (p + 1).toString().padLeft(2, '0') +
              '.png')
          .writeAsBytesSync(bd.buffer.asUint8List());
    }
    // ignore: avoid_print
    print('SNAP-IMG paths=' +
        paths.length.toString() +
        ' decoded=' +
        decoded.length.toString() +
        ' sample=' +
        (paths.isEmpty ? '-' : paths.first));
    // ignore: avoid_print
    print('SNAP-OK pages=' + n.toString() + ' dir=' + out.path);
    expect(n, greaterThan(0));
  });
}