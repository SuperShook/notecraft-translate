import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' hide TableRow, TableCell;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/reader/ink/ink_display_color.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart';
import 'package:notecraft/reader/shell/shell_chrome.dart';
import 'package:notecraft/reader/table_standalone.dart';

const LayoutColors _dark = LayoutColors(
  text: ui.Color(0xFFE8E5DE),
  muted: ui.Color(0xFF99948D),
  link: ui.Color(0xFF78A9FF),
  codeBackground: ui.Color(0xFF272522),
  rule: ui.Color(0xFF504C45),
  quoteBar: ui.Color(0xFF8A8378),
  paper: ui.Color(0xFF201E1A),
);

const LayoutColors _darkBeforeCssRemap = LayoutColors(
  text: ui.Color(0xFFE8E5DE),
  muted: ui.Color(0xFF99948D),
  link: ui.Color(0xFF78A9FF),
  codeBackground: ui.Color(0xFF272522),
  rule: ui.Color(0xFF504C45),
  quoteBar: ui.Color(0xFF8A8378),
  paper: ui.Color(0xFFFFFFFF),
);

Future<ChapterLayout> _source(LayoutColors colors) => layoutChapter(
  content: parseChapterHtml(
    '<html><body><p>Before the table.</p>'
    '<table><tr><th>Year</th><th>Budget</th><th>Funds</th></tr>'
    '<tr><td>1980</td>'
    '<td><span style="color:#111111">557</span></td>'
    '<td><span style="color:#CC2222">442</span></td></tr>'
    '<tr><td><span style="color:#111111">1981</span></td>'
    '<td>601</td><td>475</td></tr>'
    '<tr><td>1982</td><td>1,151</td><td>652</td></tr></table>'
    '<p>After the table.</p></body></html>',
    basePath: 'OEBPS/evidence.xhtml',
    resolveHref: resolveHref,
  ),
  paper: PageSize.ebook,
  typo: const EbookTypo(),
  colors: colors,
  imageLoader: (String path) async => null,
);

Future<void> _capturePage(
  LaidOutPage page,
  Rect crop,
  int pageIndex,
  List<PagedMark> marks,
  String filename,
) async {
  const Size viewport = Size(640, 520);
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  final Canvas canvas = Canvas(recorder);
  canvas.drawRect(Offset.zero & viewport, Paint()..color = _dark.paper);
  final double scale = <double>[
    viewport.width / crop.width,
    viewport.height / crop.height,
    1,
  ].reduce((double a, double b) => math.min(a, b).toDouble());
  canvas
    ..save()
    ..translate(
      (viewport.width - crop.width * scale) / 2,
      (viewport.height - crop.height * scale) / 2,
    )
    ..scale(scale)
    ..translate(-crop.left, -crop.top)
    ..clipRect(crop);
  paintLaidOutPage(canvas, page, colors: _dark);
  PagedMarkPainter(
    marks: marks,
    page: pageIndex,
    scale: 1,
    fallbackColor: const Color(0xFFFFD54F),
  ).paint(canvas, Size(page.size.width, page.size.height));
  final Color ink = invertBlackWhiteColor(const Color(0xFF111111));
  final Path stroke = Path()
    ..moveTo(crop.left + crop.width * 0.25, crop.top + crop.height * 0.72)
    ..lineTo(crop.left + crop.width * 0.48, crop.top + crop.height * 0.76);
  canvas.drawPath(
    stroke,
    Paint()
      ..color = ink
      ..strokeWidth = 5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round,
  );
  canvas.restore();
  final ui.Image image = await recorder.endRecording().toImage(
    viewport.width.toInt(),
    viewport.height.toInt(),
  );
  final ByteData? bytes = await image.toByteData(
    format: ui.ImageByteFormat.png,
  );
  image.dispose();
  final File output = File('.tmp-testlogs/$filename');
  await output.parent.create(recursive: true);
  await output.writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('actual modal crop viewport contains only source table', (
    tester,
  ) async {
    final ChapterLayout source = await _source(_dark);
    final int pageIndex = source.pages.indexWhere(
      (LaidOutPage p) => p.items.any((PageItem i) => i is TableItem),
    );
    final LaidOutPage page = source.pages[pageIndex];
    final TableItem table = page.items.whereType<TableItem>().first;
    final Rect crop = Rect.fromLTWH(
      table.x + page.contentOrigin.dx,
      table.y + page.contentOrigin.dy,
      table.width,
      table.height,
    );
    late BuildContext popupContext;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
          builder: (BuildContext context) {
            popupContext = context;
            return Scaffold(
              body: TextButton(
                onPressed: () => showTableStandalone(
                  popupContext,
                  table: table.table,
                  realPage: page,
                  cropRect: crop,
                  background: _dark.paper,
                  colors: _dark,
                  barrierDim: 0,
                  ink: _dark.text,
                  invertBW: true,
                  pageIndex: pageIndex,
                ),
                child: const Text('open table crop'),
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('open table crop'));
    await tester.pump(const Duration(milliseconds: 300));
    for (int i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final Finder viewport = find.byKey(const Key('table-source-crop-viewport'));
    expect(viewport, findsOneWidget);
    final RenderRepaintBoundary boundary =
        tester.renderObject(viewport) as RenderRepaintBoundary;
    final int pngLength = (await tester.runAsync<int>(() async {
      final ui.Image image = await boundary.toImage(pixelRatio: 1);
      final ByteData png = (await image.toByteData(
        format: ui.ImageByteFormat.png,
      ))!;
      image.dispose();
      final File file = File('.tmp-testlogs/table-modal-actual-dark.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(png.buffer.asUint8List(), flush: true);
      return png.lengthInBytes;
    }))!;
    expect(pngLength, greaterThan(0));
    expect(find.text('Before the table.'), findsNothing);
    expect(find.text('After the table.'), findsNothing);
    await tester.tap(find.byKey(const Key('table-standalone-close')));
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('magnifier exits when clicking outside', (tester) async {
    final ChapterLayout source = await _source(_dark);
    final int pageIndex = source.pages.indexWhere(
      (LaidOutPage p) => p.items.any((PageItem i) => i is TableItem),
    );
    final LaidOutPage page = source.pages[pageIndex];
    final TableItem table = page.items.whereType<TableItem>().first;
    final Rect crop = Rect.fromLTWH(
      table.x + page.contentOrigin.dx,
      table.y + page.contentOrigin.dy,
      table.width,
      table.height,
    );
    late BuildContext popupContext;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
          builder: (BuildContext context) {
            popupContext = context;
            return Scaffold(
              body: TextButton(
                onPressed: () => showTableStandalone(
                  popupContext,
                  table: table.table,
                  realPage: page,
                  cropRect: crop,
                  background: _dark.paper,
                  colors: _dark,
                  barrierDim: 0,
                  ink: _dark.text,
                  pageIndex: pageIndex,
                ),
                child: const Text('open table crop'),
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('open table crop'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byKey(const Key('table-source-crop-viewport')), findsOneWidget);

    // 点弹窗外面（左上角远离弹窗本体）应当退出。
    await tester.tapAt(const Offset(2, 2));
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 32));
    }
    expect(find.byKey(const Key('table-source-crop-viewport')), findsNothing);
  });

  test('capture same-fixture dark table before/after source crop', () async {
    final ChapterLayout source = await _source(_dark);
    final ChapterLayout beforeTextLayout = await _source(_darkBeforeCssRemap);
    final int pageIndex = source.pages.indexWhere(
      (LaidOutPage page) =>
          page.items.any((PageItem item) => item is TableItem),
    );
    final LaidOutPage page = source.pages[pageIndex];
    final TableItem table = page.items.whereType<TableItem>().first;
    final Rect crop = Rect.fromLTWH(
      table.x + page.contentOrigin.dx,
      table.y + page.contentOrigin.dy,
      table.width,
      table.height,
    );
    for (final item in page.items.whereType<TextItem>()) {
      final bounds = Rect.fromLTWH(
        item.x + page.contentOrigin.dx,
        item.y + page.contentOrigin.dy,
        item.availW,
        item.height,
      );
      if (item.isTableCell) {
        expect(crop.inflate(0.01).contains(bounds.topLeft), isTrue);
        expect(crop.inflate(0.01).contains(bounds.bottomRight), isTrue);
      } else if (item.text.contains('Before the table.') ||
          item.text.contains('After the table.')) {
        expect(crop.overlaps(bounds), isFalse);
      }
    }
    final TextItem cell = page.items.whereType<TextItem>().firstWhere(
      (TextItem item) => item.isTableCell && item.text == '557',
    );
    final Rect textRect = Rect.fromLTWH(
      cell.x + page.contentOrigin.dx,
      cell.y + page.contentOrigin.dy,
      cell.availW,
      cell.height,
    );
    final PagedMark mark = PagedMark(
      uid: 'visual-evidence',
      bookKey: 'fixture',
      text: '557',
      style: PagedMarkStyle.highlighter,
      color: const Color(0xFFFFD54F),
      segments: <PagedMarkSegment>[
        PagedMarkSegment(page: pageIndex, rects: <Rect>[textRect], text: '557'),
      ],
    );
    final LaidOutPage oldStandalone = layoutTableStandalone(
      table: table.table,
      typo: const EbookTypo(),
      colors: _dark,
    );
    await _capturePage(
      oldStandalone,
      Rect.fromLTWH(0, 0, oldStandalone.size.width, oldStandalone.size.height),
      pageIndex,
      <PagedMark>[mark],
      'table-source-before-dark.png',
    );
    await _capturePage(page, crop, pageIndex, <PagedMark>[
      mark,
    ], 'table-source-after-dark.png');
    final LaidOutPage beforeTextPage = beforeTextLayout.pages[pageIndex];
    await _capturePage(beforeTextPage, crop, pageIndex, <PagedMark>[
      mark,
    ], 'table-text-before-dark.png');
    await _capturePage(page, crop, pageIndex, <PagedMark>[
      mark,
    ], 'table-text-after-dark.png');
    expect(
      await File('.tmp-testlogs/table-text-before-dark.png').length(),
      greaterThan(0),
    );
    expect(
      await File('.tmp-testlogs/table-text-after-dark.png').length(),
      greaterThan(0),
    );
    expect(
      await File('.tmp-testlogs/table-source-before-dark.png').length(),
      greaterThan(0),
    );
    expect(
      await File('.tmp-testlogs/table-source-after-dark.png').length(),
      greaterThan(0),
    );
  });

  testWidgets('capture same-image note popup before and after', (tester) async {
    const key = Key('note-popup-evidence');
    final Uint8List imageBytes = (await tester.runAsync<Uint8List>(() async {
      final ui.PictureRecorder recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(
        const Rect.fromLTWH(0, 0, 32, 24),
        Paint()..color = const Color(0xFFB85C4A),
      );
      final ui.Picture picture = recorder.endRecording();
      final ui.Image image = picture.toImageSync(32, 24);
      picture.dispose();
      final ByteData data = (await image.toByteData(
        format: ui.ImageByteFormat.png,
      ))!;
      image.dispose();
      return data.buffer.asUint8List();
    }))!;
    const String noteText =
        'A shared note text fixture appears in both states.\n\n'
        'It is long enough to require scrolling while the image bytes remain identical.';
    final double readingFont = const EbookTypo().bodySize;

    Widget noteContent(double fontSize) => SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Image.memory(
            imageBytes,
            width: 280,
            height: 112,
            fit: BoxFit.contain,
            gaplessPlayback: true,
          ),
          Text(
            noteText,
            style: TextStyle(
              color: _dark.text,
              fontSize: fontSize,
              height: 1.55,
            ),
          ),
          for (int i = 0; i < 20; i++)
            Text(
              'Note continuation $i',
              style: TextStyle(
                color: _dark.text,
                fontSize: fontSize,
                height: 1.45,
              ),
            ),
        ],
      ),
    );

    Future<void> capture(String filename) async {
      await tester.runAsync(() async {
        final RenderRepaintBoundary boundary =
            tester.renderObject(find.byKey(key)) as RenderRepaintBoundary;
        final ui.Image image = await boundary.toImage(pixelRatio: 1);
        final ByteData? data = await image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        image.dispose();
        final File file = File('.tmp-testlogs/$filename');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(data!.buffer.asUint8List(), flush: true);
        expect(await file.length(), greaterThan(0));
      });
    }

    final InkController beforeInk = InkController();
    addTearDown(beforeInk.dispose);
    Future<Widget> shell({required bool before}) async => PinnedPageWindow(
      paper: const Size(360, 720),
      scrollable: true,
      title: '注释',
      icon: Icons.sticky_note_2_outlined,
      content: noteContent(before ? readingFont : 13.5),
      background: _dark.paper,
      ink: _dark.text,
      palette: const ReaderPalette(true),
      pageIndex: 0,
      marks: const <PagedMark>[],
      selectedColor: Colors.amber,
      handleColor: Colors.amber,
      handlePaper: null,
      inkCtl: before ? beforeInk : null,
      // 这张对照图里 before = 旧版「注释浮窗也带笔」，现在要靠开关显式打开才会复现。
      showInkTools: before,
      inkPane: 1,
      inkBookKey: before ? 'note-before' : '',
      inkColor: _dark.text,
      inkWidth: 2,
      inkEraserRadius: 12,
      onMove: (_) {},
      onClose: () {},
      onPinToggle: () {},
      notePopupFontSize: before ? null : 13.5,
      onNotePopupFontStep: before ? null : (_) {},
    );

    Future<void> pumpState(bool before) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Center(
              child: RepaintBoundary(
                key: key,
                child: SizedBox(
                  width: 640,
                  height: 520,
                  child: Center(child: await shell(before: before)),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final BuildContext imageContext = tester.element(
        find.byType(Image).first,
      );
      await tester.runAsync(
        () => precacheImage(MemoryImage(imageBytes), imageContext),
      );
      await tester.pump();
    }

    await pumpState(true);
    expect(find.byKey(const Key('pinned-table-ink-pen')), findsOneWidget);
    await capture('note-popup-before-dark.png');

    await pumpState(false);
    expect(find.byKey(const Key('pinned-table-ink-pen')), findsNothing);
    expect(find.byKey(const Key('note-popup-font-larger')), findsOneWidget);
    await capture('note-popup-after-dark.png');
  });
}
