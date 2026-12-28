// The production/default (legacy) EpubBookSource.render path must carry native
// geometry motions; its static vector page draws without the rotating layers
// and paintSceneOverlay restores them at the elapsed angle.
import 'dart:convert';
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

const String _taijiCss = '''
@keyframes mymove { from {transform:rotateZ(360deg);} to {transform:rotateZ(0deg);} }
.animation { animation-name:mymove; animation-duration:5s; animation-timing-function:linear; animation-iteration-count:infinite; }
#one { width:200px; height:200px; background-color:#000; border-radius:50%; box-shadow:0 0 70px #e1e1e1; margin:1.5em auto; }
#two { background-color:#fff; width:200px; height:100px; border-top-left-radius:100px; border-top-right-radius:100px; }
#three { background-color:#fff; width:100px; height:100px; border-radius:50%; margin-top:-50px; position:relative; }
#four { background-color:#000; width:100px; height:100px; border-radius:50%; margin-top:-100px; margin-left:100px; position:relative; }
#five { background-color:#000; width:20px; height:20px; border-radius:50%; position:absolute; top:40px; left:40px; }
#six { background-color:#fff; width:20px; height:20px; border-radius:50%; position:absolute; top:40px; left:40px; }
''';
const String _taijiMarkup =
    '''<div class="animation" id="one"><div id="two">&#160;</div><div id="three"><div id="five">&#160;</div></div><div id="four"><div id="six">&#160;</div></div></div>''';

Uint8List _epub() {
  final Archive a = Archive();
  void add(String name, List<int> bytes) => a.addFile(ArchiveFile(name, bytes.length, bytes));
  add('mimetype', utf8.encode('application/epub+zip'));
  add('META-INF/container.xml', utf8.encode('''<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'''));
  add('OEBPS/content.opf', utf8.encode('''<?xml version="1.0" encoding="UTF-8"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Taiji Probe</dc:title><dc:language>en</dc:language><dc:identifier id="id">taiji-probe</dc:identifier></metadata><manifest><item id="ch1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/><item id="css" href="Styles/Stylesheet.css" media-type="text/css"/></manifest><spine><itemref idref="ch1"/></spine></package>'''));
  add('OEBPS/Styles/Stylesheet.css', utf8.encode(_taijiCss));
  add('OEBPS/Text/ch1.xhtml', utf8.encode('''<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>Taiji Probe</title><link rel="stylesheet" type="text/css" href="../Styles/Stylesheet.css"/></head><body><p>前文</p>$_taijiMarkup<p>后文</p></body></html>'''));
  return Uint8List.fromList(ZipEncoder().encode(a));
}

Future<Uint8List> _renderAt(EpubVectorPage page, int elapsed) async {
  final int w = page.size.width.round();
  final int h = page.size.height.round();
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(rec);
  canvas.drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), ui.Paint()..color = const ui.Color(0xFFFFFFFF));
  page.draw(canvas);
  page.paintSceneOverlay(canvas, elapsed);
  final ui.Picture pic = rec.endRecording();
  final ui.Image im = await pic.toImage(w, h);
  final ByteData raw = (await im.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  im.dispose();
  pic.dispose();
  return raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('legacy default render path carries taiji motion and overlay changes at elapsed time', () async {
    final EpubBookSource src = await EpubBookSource.openData(
      _epub(),
      colors: _colors,
      typo: const EbookTypo(bodySize: 16),
      fontFamily: null,
      fontFamilyFallback: const <String>[],
    );
    await src.layoutAll();
    int motionPage = -1;
    for (int i = 0; i < src.pageCount; i++) {
      final LaidOutPage? p = src.laidOutAt(i);
      if (p != null && nativeSceneMotionsFor(p).isNotEmpty) {
        motionPage = i;
        break;
      }
    }
    expect(motionPage, isNonNegative, reason: 'real guide-style CSS/markup must produce a native geometry scene');
    final PageContent content = await src.render(
      RenderRequest(
        page: motionPage,
        scale: 1.0,
        style: const PageStyle(background: ui.Color(0xFFFFFFFF)),
      ),
    );
    expect(content, isA<EpubVectorPage>());
    final EpubVectorPage page = content as EpubVectorPage;
    expect(page.motions, hasLength(1));
    expect(page.motions.single.durationMs, 5000);
    expect(page.motions.single.fromDegrees, 360);
    expect(page.motions.single.toDegrees, 0);
    expect(page.hasAnimatedOverlay, isTrue);

    final Uint8List f0 = await _renderAt(page, 0);
    final Uint8List f250 = await _renderAt(page, 250);
    int changed = 0;
    for (int i = 0; i < f0.length; i += 4) {
      if (f0[i] != f250[i] || f0[i + 1] != f250[i + 1] || f0[i + 2] != f250[i + 2]) changed++;
    }
    expect(changed, greaterThan(100), reason: 'overlay must visibly rotate between t=0 and t=250ms');
    // Frames are not identical to the static-only base either (the taiji comes
    // from the overlay, which the cached static picture intentionally skips).
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas c = ui.Canvas(rec);
    c.drawRect(const ui.Rect.fromLTWH(0, 0, 595, 842), ui.Paint()..color = const ui.Color(0xFFFFFFFF));
    page.draw(c);
    final ui.Picture pic = rec.endRecording();
    final ui.Image im = await pic.toImage(page.size.width.round(), page.size.height.round());
    final ByteData raw = (await im.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final Uint8List basePx = raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
    im.dispose();
    pic.dispose();
    int overlayAdded = 0;
    for (int i = 0; i < basePx.length; i += 4) {
      if (basePx[i] != f0[i] || basePx[i + 1] != f0[i + 1] || basePx[i + 2] != f0[i + 2]) overlayAdded++;
    }
    expect(overlayAdded, greaterThan(100), reason: 'static cached base omits rotating layers; overlay supplies them');
    src.dispose();
  });
}
