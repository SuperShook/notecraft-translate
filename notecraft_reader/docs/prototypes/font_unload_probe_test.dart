import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('native font unload releases registration and last reference memory', () async {
    final Uint8List data = File(r'H:\DSH workspace\_iso-block-spacing-20261218\app\build\font-unload-prototype\flutter\engine\src\flutter\testing\resources\RobotoSlab-VariableFont_wght.ttf').readAsBytesSync();
    final int baseCount = ui.dynamicTypefaceCount;
    final int baseBytes = ui.retainedDynamicFontBytes;
    final int baseBuffers = ui.retainedDynamicFontBuffers;
    ui.Paragraph make() {
      final ui.ParagraphBuilder b = ui.ParagraphBuilder(ui.ParagraphStyle(fontFamily: 'NcUnloadProbe', fontSize: 32, fontWeight: ui.FontWeight.w700));
      b.addText('iiiiiiWWWW 0123456789 AVATAR');
      return b.build()..layout(const ui.ParagraphConstraints(width: 900));
    }
    await ui.loadFontFromList(data, fontFamily: 'NcUnloadProbe');
    expect(ui.dynamicTypefaceCount, baseCount + 1);
    expect(ui.retainedDynamicFontBytes, baseBytes + data.length);
    expect(ui.retainedDynamicFontBuffers, baseBuffers + 1);
    final ui.Paragraph old = make();
    final double embeddedWidth = old.longestLine;

    ui.unloadFontFamily('NcUnloadProbe');
    expect(ui.dynamicTypefaceCount, baseCount);
    expect(ui.retainedDynamicFontBytes, baseBytes + data.length, reason: 'old paragraph still holds the typeface until disposed');
    // Existing paragraph stays intact and can still lay out and paint.
    old.layout(const ui.ParagraphConstraints(width: 900));
    expect(old.longestLine, embeddedWidth);
    final ui.PictureRecorder rec = ui.PictureRecorder();
    ui.Canvas(rec).drawParagraph(old, const ui.Offset(8, 8));
    final ui.Picture pic = rec.endRecording();
    final ui.Image im = await pic.toImage(920, 72);
    final ByteData rgba = (await im.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    expect(rgba.lengthInBytes, 920 * 72 * 4);
    im.dispose();
    pic.dispose();
    expect(ui.retainedDynamicFontBytes, baseBytes + data.length, reason: 'native raster still may own glyph/typeface data before paragraph disposed');
    old.dispose();
    // Provide a chance for any async raster release to settle.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    // ignore: avoid_print
    print('NC-UNLOAD afterOldDispose count=${ui.dynamicTypefaceCount} bytes=${ui.retainedDynamicFontBytes - baseBytes} buffers=${ui.retainedDynamicFontBuffers - baseBuffers}');
    // Last-consumer trim: invalidating strikes after the old owner is gone.
    ui.unloadFontFamily('NcUnloadProbe');
    // ignore: avoid_print
    print('NC-UNLOAD afterTrim count=${ui.dynamicTypefaceCount} bytes=${ui.retainedDynamicFontBytes - baseBytes} buffers=${ui.retainedDynamicFontBuffers - baseBuffers}');
    expect(ui.dynamicTypefaceCount, baseCount);
    expect(ui.retainedDynamicFontBytes, baseBytes, reason: 'last trim after disposing old owner should free the copied font bytes');
    expect(ui.retainedDynamicFontBuffers, baseBuffers);
    final ui.Paragraph after = make();
    final double fallbackWidth = after.longestLine;
    // ignore: avoid_print
    print('NC-UNLOAD widths embedded=$embeddedWidth fallback=$fallbackWidth afterUnload=$fallbackWidth');
    expect(fallbackWidth, isNot(embeddedWidth));
    after.dispose();
    expect(ui.retainedDynamicFontBytes, baseBytes, reason: 'all paragraph references released, engine bytes must be zero');
    expect(ui.retainedDynamicFontBuffers, baseBuffers);

    // Re-open/reload the same font and compare prepared paragraph output.
    await ui.loadFontFromList(data, fontFamily: 'NcUnloadProbe');
    final ui.Paragraph again = make();
    expect(again.longestLine, embeddedWidth);
    again.dispose();
    ui.unloadFontFamily('NcUnloadProbe');
    expect(ui.dynamicTypefaceCount, baseCount);
    expect(ui.retainedDynamicFontBytes, baseBytes);

    for (int i = 0; i < 20; i++) {
      await ui.loadFontFromList(data, fontFamily: 'NcUnloadProbe');
      expect(ui.dynamicTypefaceCount, baseCount + 1);
      expect(ui.retainedDynamicFontBytes, baseBytes + data.length);
      expect(ui.retainedDynamicFontBuffers, baseBuffers + 1);
      ui.unloadFontFamily('NcUnloadProbe');
      expect(ui.dynamicTypefaceCount, baseCount);
      expect(ui.retainedDynamicFontBytes, baseBytes);
      expect(ui.retainedDynamicFontBuffers, baseBuffers);
    }
    // ignore: avoid_print
    print('NC-UNLOAD PASS cycles=20 finalCount=${ui.dynamicTypefaceCount} finalBytes=${ui.retainedDynamicFontBytes - baseBytes} finalBuffers=${ui.retainedDynamicFontBuffers - baseBuffers}');
  });

  test('distinct system fonts do not accumulate after unloading each family', () async {
    const List<String> fonts = <String>['arial.ttf', 'arialbd.ttf', 'ariali.ttf', 'bahnschrift.ttf', 'Candara.ttf', 'Candarab.ttf', 'Candarai.ttf', 'CandaraI.ttf', 'CascadiaCode.ttf', 'CascadiaMono.ttf', 'consola.ttf', 'consolab.ttf', 'consolai.ttf', 'framd.ttf', 'GOTHIC.TTF', 'GOTHICB.TTF', 'GOTHICI.TTF', 'comic.ttf', 'comicbd.ttf', 'BRADHITC.TTF', 'BKANT.TTF', 'CENTURY.TTF', 'PRISTINA.TTF'];
    final int baseCount = ui.dynamicTypefaceCount;
    final int baseBytes = ui.retainedDynamicFontBytes;
    final int baseBuffers = ui.retainedDynamicFontBuffers;
    final int rss0 = ProcessInfo.currentRss;
    for (int i = 0; i < fonts.length; i++) {
      final String path = 'C:/Windows/Fonts/${fonts[i]}';
      if (!File(path).existsSync()) continue;
      final Uint8List bytes = File(path).readAsBytesSync();
      final String family = 'NcDistinctProbe$i';
      await ui.loadFontFromList(bytes, fontFamily: family);
      expect(ui.dynamicTypefaceCount, baseCount + 1);
      expect(ui.retainedDynamicFontBytes, baseBytes + bytes.length);
      final ui.ParagraphBuilder b = ui.ParagraphBuilder(ui.ParagraphStyle(fontFamily: family, fontSize: 28));
      b.addText('iiiiiiWWWW 0123456789 AVATAR');
      final ui.Paragraph p = b.build()..layout(const ui.ParagraphConstraints(width: 700));
      final ui.PictureRecorder rec = ui.PictureRecorder();
      ui.Canvas(rec).drawParagraph(p, const ui.Offset(8, 8));
      final ui.Picture pic = rec.endRecording();
      final ui.Image im = await pic.toImage(760, 72);
      await im.toByteData(format: ui.ImageByteFormat.rawRgba);
      im.dispose();
      pic.dispose();
      p.dispose();
      ui.unloadFontFamily(family);
      expect(ui.dynamicTypefaceCount, baseCount, reason: fonts[i]);
      expect(ui.retainedDynamicFontBytes, baseBytes, reason: 'native font buffer retained after ${fonts[i]}');
      expect(ui.retainedDynamicFontBuffers, baseBuffers, reason: fonts[i]);
    }
    // ignore: avoid_print
    print('NC-DISTINCT PASS fonts=${fonts.length} finalCount=${ui.dynamicTypefaceCount - baseCount} finalBytes=${ui.retainedDynamicFontBytes - baseBytes} finalBuffers=${ui.retainedDynamicFontBuffers - baseBuffers} rssStartMiB=${rss0 ~/ (1024*1024)} rssEndMiB=${ProcessInfo.currentRss ~/ (1024*1024)}');
  });
}
