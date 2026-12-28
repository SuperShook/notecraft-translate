// Real animated GIF (two solid-color frames, 120ms each) through the default
// EPUB vector renderer: decoded on demand, overlay frame changes with elapsed
// time, frames are released with the book source.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_model.dart';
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

Uint8List _buildGifEpub(Uint8List gif) {
  final Archive a = Archive();
  void add(String name, List<int> bytes) =>
      a.addFile(ArchiveFile(name, bytes.length, bytes));
  add('mimetype', utf8.encode('application/epub+zip'));
  add(
    'META-INF/container.xml',
    utf8.encode('''<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'''),
  );
  add(
    'OEBPS/content.opf',
    utf8.encode('''<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>GIF Probe</dc:title><dc:language>en</dc:language><dc:identifier id="id">gif-probe</dc:identifier></metadata>
<manifest><item id="ch1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/><item id="css" href="Styles/Stylesheet.css" media-type="text/css"/><item id="g" href="Images/anim.gif" media-type="image/gif"/></manifest>
<spine><itemref idref="ch1"/></spine></package>'''),
  );
  add(
    'OEBPS/Styles/Stylesheet.css',
    utf8.encode('p { margin: 0 0 8pt 0; } img { width: 80px; height: 80px; }'),
  );
  add('OEBPS/Images/anim.gif', gif);
  add(
    'OEBPS/Text/ch1.xhtml',
    utf8.encode('''<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>GIF Probe</title><link rel="stylesheet" type="text/css" href="../Styles/Stylesheet.css"/></head>
<body><p>Before the animation.</p><p><img src="../Images/anim.gif" alt="anim"/></p><p>After the animation.</p></body></html>'''),
  );
  return Uint8List.fromList(ZipEncoder().encode(a));
}

Future<Uint8List> _raster(ui.Picture picture, int w, int h) async {
  final ui.Image im = await picture.toImage(w, h);
  final ByteData raw =
      (await im.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  im.dispose();
  return raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
}

Future<Uint8List> _frameAt(
  EpubVectorPage page,
  int elapsedMs,
  int width,
  int height,
) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas c = ui.Canvas(rec);
  c.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  paintGifOverlays(
    c,
    page.gifOverlays,
    page.sceneOrigin,
    page.sceneColors,
    elapsedMs,
  );
  final ui.Picture picture = rec.endRecording();
  final Uint8List pixels = await _raster(picture, width, height);
  picture.dispose();
  return pixels;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('default EPUB renderer decodes real animated GIF only on demand and overlay advances frames', () async {
    final Uint8List gif = File(
      'test/fixtures/animated_two_frame.gif',
    ).readAsBytesSync();
    expect(gif.sublist(0, 6), <int>[0x47, 0x49, 0x46, 0x38, 0x39, 0x61]);

    final EpubBookSource src = await EpubBookSource.openData(
      _buildGifEpub(gif),
      colors: _colors,
      typo: const EbookTypo(bodySize: 16),
      fontFamily: null,
      fontFamilyFallback: const <String>[],
    );
    await src.layoutAll();
    expect(src.debugAnimatingGifCount, 0,
        reason: 'layout alone must not decode GIF frames');

    int gifPage = -1;
    for (int p = 0; p < src.pageCount; p++) {
      final LaidOutPage? page = src.laidOutAt(p);
      if (page!
          .items
          .whereType<ImageItem>()
          .any((ImageItem i) => i.path.endsWith('anim.gif'))) {
        gifPage = p;
        break;
      }
    }
    expect(gifPage, isNonNegative, reason: 'fixture page must place the GIF as an ImageItem');

    final PageContent content = await src.render(
      RenderRequest(
        page: gifPage,
        scale: 1.0,
        style: const PageStyle(background: ui.Color(0xFFFFFFFF)),
      ),
    );
    expect(content, isA<EpubVectorPage>());
    final EpubVectorPage page = content as EpubVectorPage;
    expect(page.gifOverlays, hasLength(1));
    expect(src.debugAnimatingGifCount, 1);
    expect(src.debugAnimatingGifFrameBytes, greaterThan(0));
    final GifOverlaySpec spec = GifOverlaySpec(page.gifOverlays.single);
    expect(spec.animation.frames.length, greaterThanOrEqualTo(2));

    final int w = page.size.width.round();
    final int h = page.size.height.round();
    final Uint8List f0 = await _frameAt(page, 0, w, h);
    final Uint8List f1 = await _frameAt(page, 125, w, h);
    final int sx = (page.sceneOrigin.dx + spec.x + spec.width / 2).round();
    final int sy = (page.sceneOrigin.dy + spec.y + spec.height / 2).round();
    final int i = (sy * w + sx) * 4;
    expect(f0[i], greaterThan(150), reason: 't=0 shows first red frame');
    expect(f0[i + 2], lessThan(100));
    expect(f1[i + 2], greaterThan(130), reason: 't=125ms shows second blue frame');
    expect(f1[i], lessThan(150));
    expect(
      List<int>.generate(f0.length, (int j) => f0[j] ^ f1[j]).any((int x) => x != 0),
      isTrue,
      reason: 'elapsed time must change visible overlay pixels',
    );

    final List<ui.Image> frames = spec.animation.frames;
    src.dispose();
    expect(frames.every((ui.Image f) => f.debugDisposed), isTrue,
        reason: 'GIF frame images are released with the source');
  });

  test('GIF animation setting off keeps static first-frame path and decodes no frames', () async {
    final Uint8List gif = File('test/fixtures/animated_two_frame.gif').readAsBytesSync();
    final EpubBookSource src = await EpubBookSource.openData(
      _buildGifEpub(gif),
      colors: _colors,
      typo: const EbookTypo(bodySize: 16),
      fontFamily: null,
      fontFamilyFallback: const <String>[],
    );
    await src.layoutAll();
    final PageContent content = await src.render(
      RenderRequest(
        page: 0,
        scale: 1.0,
        style: const PageStyle(background: ui.Color(0xFFFFFFFF)),
        animateGif: false,
      ),
    );
    expect(content, isA<EpubVectorPage>());
    expect((content as EpubVectorPage).gifOverlays, isEmpty);
    expect(src.debugAnimatingGifCount, 0);
    src.dispose();
  });
}

class GifOverlaySpec {
  GifOverlaySpec(this.o);
  final dynamic o;
  dynamic get animation => o.animation;
  double get x => (o.x as num).toDouble();
  double get y => (o.y as num).toDouble();
  double get width => (o.width as num).toDouble();
  double get height => (o.height as num).toDouble();
}
