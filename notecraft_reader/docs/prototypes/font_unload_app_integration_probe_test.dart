import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:notecraft/engines/book_model.dart' show PageSize, RenderRequest, PageStyle;
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/app/epub_font_unload.dart';
import 'package:notecraft/legacy/epub_engine/epub_fonts.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/reader/paged/paged_picture_cache.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000), muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF), codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC), quoteBar: ui.Color(0xFF999999),
);

Uint8List buildEpub(List<int> font) {
  final Archive a = Archive();
  void add(String name, List<int> bytes) => a.addFile(ArchiveFile(name, bytes.length, bytes));
  add('mimetype', utf8.encode('application/epub+zip'));
  add('META-INF/container.xml', utf8.encode('<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'));
  add('OEBPS/content.opf', utf8.encode('<?xml version="1.0" encoding="UTF-8"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Font Probe</dc:title><dc:language>en</dc:language><dc:identifier id="id">probe-fonts</dc:identifier></metadata><manifest><item id="ch1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/><item id="css" href="Styles/Stylesheet.css" media-type="text/css"/><item id="f1" href="Fonts/Embedded.ttf" media-type="font/ttf"/></manifest><spine><itemref idref="ch1"/></spine></package>'));
  add('OEBPS/Styles/Stylesheet.css', utf8.encode('@font-face { font-family: "GuideMono"; src: url("../Fonts/Embedded.ttf") format("truetype"); } .emb { font-family: "GuideMono"; } pre { font-family: "GuideMono"; }'));
  add('OEBPS/Fonts/Embedded.ttf', font);
  add('OEBPS/Text/ch1.xhtml', utf8.encode('<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>Font Probe</title><link rel="stylesheet" type="text/css" href="../Styles/Stylesheet.css"/></head><body><h2>Heading Title</h2><p>Hello World</p><p class="emb">Hello World</p><pre>def f(x): return x</pre></body></html>'));
  return Uint8List.fromList(ZipEncoder().encode(a));
}

ui.Paragraph holdFont(String family) => (ui.ParagraphBuilder(ui.ParagraphStyle(fontFamily: family, fontSize: 28))..addText('iiiiiiWWWW 0123456789 AVATAR')).build()..layout(const ui.ParagraphConstraints(width: 720));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('REAL APP EpubBookSource leases unregister on last source and trim frees native buffers', () async {
    final Uint8List font = File('test/fixtures/fonts/SourceCodePro-Regular.ttf').readAsBytesSync();
    final Uint8List bookBytes = buildEpub(font);
    final EpubProcessFontCache cache = EpubProcessFontCache.shared;
    final NativeFontUnloadProbe? probe =
        NativeFontUnloadProbe.open(libraryPath: Platform.resolvedExecutable);
    expect(probe, isNotNull, reason: 'custom tester must export the native unload bridge');
    expect(probe!.dynamicTypefaces, ui.dynamicTypefaceCount);
    expect(probe.retainedBytes, ui.retainedDynamicFontBytes);
    expect(probe.retainedBuffers, ui.retainedDynamicFontBuffers);
    cache.unloader = probe.unload;
    cache.nativeRetainedFontBytes = () => probe.retainedBytes;
    cache.nativeRetainedFontBuffers = () => probe.retainedBuffers;
    cache.nativeDynamicTypefaces = () => probe.dynamicTypefaces;
    EpubProcessFontCache.resetShared();
    final int baseTypes = ui.dynamicTypefaceCount;
    final int baseBytes = ui.retainedDynamicFontBytes;
    final int baseBuffers = ui.retainedDynamicFontBuffers;
    Future<EpubBookSource> open() async {
      final EpubBookSource s = await EpubBookSource.openData(bookBytes, colors: _colors, typo: const EbookTypo(bodySize: 17.5), fontFamily: null, fontFamilyFallback: const <String>[]);
      await s.layoutAll();
      return s;
    }
    Future<void> collect() async {
      for (int round = 0; round < 3; round++) {
        final List<Uint8List> pressure = <Uint8List>[];
        for (int j = 0; j < 12; j++) {
          final Uint8List junk = Uint8List(4 * 1024 * 1024);
          junk[0] = j;
          junk[junk.length - 1] = round;
          pressure.add(junk);
        }
        await Future<void>.delayed(const Duration(milliseconds: 80));
        pressure.clear();
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    // Book A: two sources share the parsed book (font relayout), then retire both.
    final EpubBookSource a = await open();
    final EpubBookSource aFresh = EpubBookSource.reflowWith(a.parsedBook, colors: _colors, typo: const EbookTypo(bodySize: 21), paper: PageSize.ebook);
    await aFresh.layoutAll();
    expect(cache.loadedFaceCount, 1);
    expect(cache.uniqueFontCount, 1);
    expect(cache.leasesForFamily(a.parsedBook.fontRegistry.registeredFaces.single.runtimeFamily), 1);
    expect(ui.dynamicTypefaceCount, baseTypes + 1);
    expect(ui.retainedDynamicFontBytes, baseBytes + font.length);
    // ignore: avoid_print
    print('APP-INTEG open+reflow types=${ui.dynamicTypefaceCount-baseTypes} bytes=${ui.retainedDynamicFontBytes-baseBytes} loaded=${cache.loadedFaceCount}');
    a.dispose();
    expect(cache.uniqueFontCount, 1);
    expect(cache.unloadedFaceCount, 0);
    expect(ui.dynamicTypefaceCount, baseTypes + 1);
    final String runtime = aFresh.parsedBook.fontRegistry.registeredFaces.single.runtimeFamily;
    final ui.Paragraph oldPage = holdFont(runtime);
    aFresh.dispose();
    expect(cache.uniqueFontCount, 0);
    expect(cache.unloadedFaceCount, 1);
    expect(cache.pendingTrimCount, 1);
    expect(ui.dynamicTypefaceCount, baseTypes);
    // ignore: avoid_print
    print('APP-INTEG afterLastDispose types=${ui.dynamicTypefaceCount-baseTypes} bytes=${ui.retainedDynamicFontBytes-baseBytes} pendingTrim=${cache.pendingTrimCount}');
    expect(ui.retainedDynamicFontBytes, greaterThan(baseBytes), reason: 'old paragraph still owns native typeface');
    oldPage.dispose();
    // EpubBookSource.dispose dropped page/text owners, but unreachable Dart
    // TextItem/TextPainter objects need a GC before native typefaces are freed.
    for (int round = 0; round < 3; round++) {
      final List<Uint8List> pressure = <Uint8List>[];
      for (int j = 0; j < 12; j++) {
        final Uint8List junk = Uint8List(4 * 1024 * 1024);
        junk[0] = j;
        junk[junk.length - 1] = round;
        pressure.add(junk);
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
      pressure.clear();
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    // ignore: avoid_print
    print('APP-INTEG afterGCPressure types=${ui.dynamicTypefaceCount-baseTypes} bytes=${ui.retainedDynamicFontBytes-baseBytes} buffers=${ui.retainedDynamicFontBuffers-baseBuffers}');
    final int trimmed = cache.trimPending();
    expect(trimmed, 1);
    expect(cache.pendingTrimCount, 0);
    expect(ui.retainedDynamicFontBytes, baseBytes);
    expect(ui.retainedDynamicFontBuffers, baseBuffers);
    // ignore: avoid_print
    print('APP-INTEG afterTrim trimmed=$trimmed types=${ui.dynamicTypefaceCount-baseTypes} bytes=${ui.retainedDynamicFontBytes-baseBytes} buffers=${ui.retainedDynamicFontBuffers-baseBuffers}');

    // Reopen same bytes: must acquire/register again after actual unload.
    final EpubBookSource again = await open();
    expect(cache.loadedFaceCount, 2);
    expect(cache.unloadedFaceCount, 1);
    expect(ui.dynamicTypefaceCount, baseTypes + 1);
    expect(ui.retainedDynamicFontBytes, baseBytes + font.length);
    final String runtime2 = again.parsedBook.fontRegistry.registeredFaces.single.runtimeFamily;
    expect(runtime2, isNot(runtime));
    final ui.Paragraph old2 = holdFont(runtime2);
    again.dispose();
    expect(ui.dynamicTypefaceCount, baseTypes);
    old2.dispose();
    final int trim2 = cache.trimPending();
    expect(trim2, 1);
    expect(cache.pendingTrimCount, 0);
    expect(ui.retainedDynamicFontBytes, baseBytes);
    expect(ui.retainedDynamicFontBuffers, baseBuffers);

    // Two independent books using identical bytes share one native registration.
    final EpubBookSource b1 = await open();
    final EpubBookSource b2 = await open();
    final String shared = b1.parsedBook.fontRegistry.registeredFaces.single.runtimeFamily;
    expect(b2.parsedBook.fontRegistry.registeredFaces.single.runtimeFamily, shared);
    expect(cache.loadedFaceCount, 3, reason: 'only first of the two independent books loads');
    expect(cache.leasesForFamily(shared), 2);
    expect(ui.dynamicTypefaceCount, baseTypes + 1);
    final ui.Paragraph p1 = holdFont(shared);
    final ui.Paragraph p2 = holdFont(shared);
    b1.dispose();
    expect(cache.uniqueFontCount, 1, reason: 'second book still owns shared face');
    expect(ui.dynamicTypefaceCount, baseTypes + 1);
    p1.dispose();
    expect(cache.trimPending(), 0, reason: 'do not trim while still in use');
    b2.dispose();
    expect(cache.uniqueFontCount, 0);
    expect(cache.unloadedFaceCount, 3);
    expect(ui.dynamicTypefaceCount, baseTypes);
    p2.dispose();
    expect(cache.trimPending(), 1);
    expect(cache.pendingTrimCount, 0);
    expect(ui.retainedDynamicFontBytes, baseBytes);
    expect(ui.retainedDynamicFontBuffers, baseBuffers);
    final int finalCount = ui.dynamicTypefaceCount - baseTypes;
    final int finalBytes = ui.retainedDynamicFontBytes - baseBytes;
    final int finalBuffers = ui.retainedDynamicFontBuffers - baseBuffers;
    expect(probe.dynamicTypefaces, ui.dynamicTypefaceCount);
    expect(probe.retainedBytes, ui.retainedDynamicFontBytes);
    expect(probe.retainedBuffers, ui.retainedDynamicFontBuffers);
    final int finalSelectors = probe.dynamicTypefaces - baseTypes;
    final int finalLoads = cache.loadedFaceCount;
    final int finalUnloads = cache.unloadedFaceCount;
    final int finalUnique = cache.uniqueFontCount;
    EpubProcessFontCache.resetShared();
    cache.unloader = null;
    cache.nativeRetainedFontBytes = null;
    cache.nativeRetainedFontBuffers = null;
    cache.nativeDynamicTypefaces = null;
    // ignore: avoid_print
    print('APP-INTEG PASS ffiSelectors=$finalSelectors loads=$finalLoads unregisters=$finalUnloads active=$finalUnique types=$finalCount bytes=$finalBytes buffers=$finalBuffers');
  });
  test('isolation: actual render Picture/Painter retirement native counters', () async {
    final Uint8List font = File('test/fixtures/fonts/SourceCodePro-Regular.ttf').readAsBytesSync();
    final Uint8List bytes = File('build/font-unload-prototype/font-probe.epub').readAsBytesSync();
    final EpubProcessFontCache cache = EpubProcessFontCache.shared;
    final NativeFontUnloadProbe? probe = NativeFontUnloadProbe.open(libraryPath: Platform.resolvedExecutable);
    expect(probe, isNotNull);
    cache.unloader = probe!.unload;
    cache.nativeRetainedFontBytes = () => probe.retainedBytes;
    cache.nativeRetainedFontBuffers = () => probe.retainedBuffers;
    cache.nativeDynamicTypefaces = () => probe.dynamicTypefaces;
    EpubProcessFontCache.resetShared();
    final int baseBytes = ui.retainedDynamicFontBytes;
    final int baseBuffers = ui.retainedDynamicFontBuffers;
    final DynamicLibrary nativeLib = DynamicLibrary.open(Platform.resolvedExecutable);
    final int Function() liveP = nativeLib.lookupFunction<Int64 Function(), int Function()>('FlutterDesktopLiveParagraphs');
    final int Function() livePC = nativeLib.lookupFunction<Int64 Function(), int Function()>('FlutterDesktopLiveParagraphContents');
    final int Function() livePic = nativeLib.lookupFunction<Int64 Function(), int Function()>('FlutterDesktopLivePictures');
    final int Function() livePicC = nativeLib.lookupFunction<Int64 Function(), int Function()>('FlutterDesktopLivePictureContents');
    final int Function() paraDisposals = nativeLib.lookupFunction<Int64 Function(), int Function()>('FlutterDesktopParagraphDisposals');
    final int basePD = paraDisposals();
    final int baseP = liveP(), basePC = livePC(), basePic = livePic(), basePicC = livePicC();
    // ignore: avoid_print
    print('RENDER-ISO base objects paragraphs=${liveP()-baseP}/${livePC()-basePC} pictures=${livePic()-basePic}/${livePicC()-basePicC} (live/withNativeContent)');
    final EpubBookSource src = await EpubBookSource.openData(bytes, colors: _colors, typo: const EbookTypo(bodySize: 17.5), fontFamily: null, fontFamilyFallback: const <String>[]);
    await src.layoutAll();
    // ignore: avoid_print
    print('RENDER-ISO afterLayout objects paragraphs=${liveP()-baseP}/${livePC()-basePC} disposals=${paraDisposals()-basePD} pool=${painterPoolFragmentCount}');
    final int pages = src.pageCount;
    final List<CachedVectorPage> recorded = <CachedVectorPage>[];
    for (int p = 0; p < pages; p++) {
      final ui.Color paper = const ui.Color(0xFFFFFFFF);
      final RenderRequest req = RenderRequest(page: p, scale: 1.0, style: PageStyle(background: paper));
      final EpubVectorPage raw = (await src.render(req)) as EpubVectorPage;
      // ignore: avoid_print
      print('RENDER-ISO afterRender p=$p paragraphs=${liveP()-baseP}/${livePC()-basePC} disposals=${paraDisposals()-basePD} pool=${painterPoolFragmentCount}');
      final CachedVectorPage c = PagedVectorCache.of(book: src, page: p, paper: paper, content: raw);
      recorded.add(c);
      // ignore: avoid_print
      print('RENDER-ISO afterOf p=$p paragraphs=${liveP()-baseP}/${livePC()-basePC} disposals=${paraDisposals()-basePD} pool=${painterPoolFragmentCount}');
    }
    // ignore: avoid_print
    print('RENDER-ISO afterRecord pages=$pages poolPainters=${painterPoolFragmentCount} nativeBytes=${ui.retainedDynamicFontBytes-baseBytes} buffers=${ui.retainedDynamicFontBuffers-baseBuffers}');
    if (Platform.environment['NC_PROBE_RASTER'] != '0') {
      for (final CachedVectorPage c in recorded) {
        final ui.Image im = await c.picture.toImage(840, 1188);
        im.dispose();
      }
    }
    // ignore: avoid_print
    print('RENDER-ISO afterRaster bytes=${ui.retainedDynamicFontBytes-baseBytes} buffers=${ui.retainedDynamicFontBuffers-baseBuffers}');
    final int removed = PagedVectorCache.removeBook(src);
    recorded.clear();
    src.dispose();
    expect(cache.pendingTrimCount, 1);
    final int retiredPics = PagedVectorCache.disposeRetiredPictures();
    final int painters = disposeRetiredPainters();
    final int trim1 = cache.trimPending();
    // ignore: avoid_print
    print('RENDER-ISO afterRetire removed=$removed disposedPics=$retiredPics painters=$painters trim=$trim1 pending=${cache.pendingTrimCount} nativeBytes=${ui.retainedDynamicFontBytes-baseBytes} buffers=${ui.retainedDynamicFontBuffers-baseBuffers} objects paragraphs=${liveP()-baseP}/${livePC()-basePC} pictures=${livePic()-basePic}/${livePicC()-basePicC} paragraphDisposals=${paraDisposals()-basePD}');
    await Future<void>.delayed(const Duration(milliseconds: 250));
    int trim2 = cache.trimPending();
    await Future<void>.delayed(const Duration(milliseconds: 750));
    trim2 += cache.trimPending();
    // ignore: avoid_print
    print('RENDER-ISO afterWait trimRetries=$trim2 pending=${cache.pendingTrimCount} nativeBytes=${ui.retainedDynamicFontBytes-baseBytes} buffers=${ui.retainedDynamicFontBuffers-baseBuffers} bytesExpectedBase=$baseBytes baseBuffers=$baseBuffers');
    // Drop our local recorded list too before checking.
    // Distinguish native strong refs from Dart wrappers kept alive by test locals.
    for (int round = 0; round < 3; round++) {
      final List<Uint8List> pressure = <Uint8List>[];
      for (int j = 0; j < 12; j++) {
        final Uint8List junk = Uint8List(4 * 1024 * 1024);
        junk[0] = j;
        pressure.add(junk);
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
      pressure.clear();
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final int trim3 = cache.trimPending();
    // ignore: avoid_print
    print('RENDER-ISO afterPressure trim=$trim3 pending=${cache.pendingTrimCount} nativeBytes=${ui.retainedDynamicFontBytes-baseBytes} buffers=${ui.retainedDynamicFontBuffers-baseBuffers} objects paragraphs=${liveP()-baseP}/${livePC()-basePC} pictures=${livePic()-basePic}/${livePicC()-basePicC}');
    recorded.clear();
    PagedVectorCache.clear();
    EpubProcessFontCache.resetShared();
    cache.unloader = null;
    cache.nativeRetainedFontBytes = null;
    cache.nativeRetainedFontBuffers = null;
    cache.nativeDynamicTypefaces = null;
  });
}

