// CSS 表格单元格底色：th/td 的 background[-color] 覆盖整格（含 padding、
// 整行高度、colspan/rowspan），空单元格也有底色；跨页重复表头同样带底色。
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';

const LayoutColors _light = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

const LayoutColors _dark = LayoutColors(
  text: ui.Color(0xFFEEEEEE),
  muted: ui.Color(0xFFAAAAAA),
  link: ui.Color(0xFF88AAFF),
  codeBackground: ui.Color(0xFF333333),
  rule: ui.Color(0xFF888888),
  quoteBar: ui.Color(0xFFAAAAAA),
  paper: ui.Color(0xFF151515),
);

ChapterContent _parse(String body, {String css = ''}) => parseChapterHtml(
  '<html><head><style>$css</style></head><body>$body</body></html>',
  basePath: 'OEBPS/tables.xhtml',
  resolveHref: resolveHref,
  skipSelfClosingSanitize: true,
);

Future<ChapterLayout> _layout(
  ChapterContent content, {
  LayoutColors colors = _light,
  EbookTypo? typo,
  PageSize? paper,
}) => layoutChapter(
  content: content,
  paper: paper ?? PageSize.ebook,
  typo: typo ?? EbookTypo.forLanguage('zh'),
  colors: colors,
  imageLoader: (String p) async => null,
);

List<TextRun> _runs(ChapterContent c) => c.blocks.first.table!.rows
    .expand((TableRow r) => r.cells)
    .expand((TableCell c) => c.runs)
    .toList();

Future<ui.Color> _pixel(
  LaidOutPage page,
  double Function(CellBackgroundItem) px,
  double Function(CellBackgroundItem) py, {
  required LayoutColors colors,
}) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(rec);
  final double w = page.size.width.ceilToDouble();
  final double h = page.size.height.ceilToDouble();
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, w, h),
    ui.Paint()..color = colors.paper,
  );
  paintLaidOutPage(canvas, page, colors: colors);
  final ui.Picture pic = rec.endRecording();
  final ui.Image img = await pic.toImage(w.toInt(), h.toInt());
  final ByteData data = (await img.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  ))!;
  final CellBackgroundItem bg = page.items
      .whereType<CellBackgroundItem>()
      .first;
  final int x = (page.contentOrigin.dx + px(bg)).round().clamp(
    0,
    w.toInt() - 1,
  );
  final int y = (page.contentOrigin.dy + py(bg)).round().clamp(
    0,
    h.toInt() - 1,
  );
  final int at = (y * w.toInt() + x) * 4;
  final ui.Color color = ui.Color.fromARGB(
    data.getUint8(at + 3),
    data.getUint8(at),
    data.getUint8(at + 1),
    data.getUint8(at + 2),
  );
  img.dispose();
  pic.dispose();
  return color;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('解析', () {
    test('th td 的 class 规则与行内 background 简写写入各自 TableCell', () {
      final c = _parse(
        '<table><tr><th>表头</th><td class="note">备注</td><td>普通</td></tr></table>',
        css: 'th{background-color:#e8e8e8}.note{background:#aabbcc no-repeat}',
      );
      final TableRow row = c.blocks.single.table!.rows.single;
      expect(row.cells[0].bgArgb, 0xFFE8E8E8);
      expect(row.cells[1].bgArgb, 0xFFAABBCC);
      expect(row.cells[2].bgArgb, isNull);
      expect(row.cells.map((TableCell x) => x.plainText).toList(), <String>[
        '表头',
        '备注',
        '普通',
      ]);
      // 单元格底色不是整表 Block 背景，也没有误刷进文字 span。
      expect(c.blocks.single.bgArgb, isNull);
      expect(_runs(c).every((TextRun r) => r.bgArgb == null), isTrue);
    });

    test('单元格颜色声明传给文字 run；cell 背景不混入行内底色', () {
      final c = _parse(
        '<table><tr><td style="color:#cc0000;background:#ffeeaa">红字</td></tr></table>',
      );
      final TextRun r = _runs(c)
          .firstWhere((TextRun r) => r.text.contains('红字'));
      expect(r.colorArgb, 0xFFCC0000);
      expect(r.bgArgb, isNull);
    });
  });

  group('几何与空单元格', () {
    test('作者底色覆盖整格：含 padding、取整行高度，不只围住文字', () async {
      final ChapterLayout l = await _layout(
        _parse(
          '<table><tr>'
          '<td style="background:#ff0000">短</td>'
          '<td style="background:#0000ff">这一段很长很长很长很长很长很长很长很长很长很长很长很长很长需要折行</td>'
          '</tr></table>',
        ),
      );
      final LaidOutPage page = l.pages.first;
      final List<CellBackgroundItem> bgs =
          page.items.whereType<CellBackgroundItem>().toList()..sort(
            (CellBackgroundItem a, CellBackgroundItem b) => a.x.compareTo(b.x),
          );
      final List<TextItem> texts =
          page.items
              .whereType<TextItem>()
              .where((TextItem t) => t.isTableCell)
              .toList()
            ..sort((TextItem a, TextItem b) => a.x.compareTo(b.x));
      final TableItem table = page.items.whereType<TableItem>().single;
      expect(bgs.length, 2);
      expect(texts.length, 2);
      expect(bgs[0].argb, 0xFFFF0000);
      expect(bgs[1].argb, 0xFF0000FF);
      expect(
        bgs[0].height,
        closeTo(bgs[1].height, 0.05),
        reason: '同一行两格底色必须等高，跟随最高的折行格',
      );
      expect(
        bgs[0].height,
        greaterThan(texts[0].height + 1),
        reason: '高度包含上下 padding，不是仅文字高度',
      );
      expect(
        bgs[0].width,
        greaterThan(texts[0].availW + 1),
        reason: '宽度包含左右 padding',
      );
      // 表格整体缩放进正文列时逐格缩比有零点几 pt 的累计舍入；关键是两格恰好铺满。
      expect(bgs[0].width + bgs[1].width, closeTo(table.width, 1.0));
      expect(bgs[0].y, closeTo(bgs[1].y, 0.01));
    });

    test('空 td 没有文字也画作者底色', () async {
      final ChapterLayout l = await _layout(
        _parse(
          '<table><tr><td style="background:#ff0000"></td><td>有字</td></tr></table>',
        ),
      );
      final LaidOutPage page = l.pages.first;
      final List<CellBackgroundItem> bgs = page.items
          .whereType<CellBackgroundItem>()
          .toList();
      expect(bgs.length, 1);
      expect(bgs.single.argb, 0xFFFF0000);
      expect(bgs.single.width, greaterThan(0));
      expect(bgs.single.height, greaterThan(0));
      final List<TextItem> texts = page.items
          .whereType<TextItem>()
          .where((TextItem t) => t.isTableCell)
          .toList();
      expect(texts.length, 1, reason: '只给有文字的格生成 TextItem');
      expect(texts.single.text, '有字');
      expect(
        bgs.single.x,
        lessThan(texts.single.x),
        reason: '空的第一列在左边仍有完整底色矩形',
      );
    });

    test('colspan 底色横向覆盖合并后的整块宽度', () async {
      final ChapterLayout l = await _layout(
        _parse(
          '<table><tr><td colspan="2" style="background:#ff0000">横跨两列</td><td>窄</td></tr>'
          '<tr><td>甲</td><td>乙</td><td>丙</td></tr></table>',
        ),
      );
      final LaidOutPage page = l.pages.first;
      final TableItem table = page.items.whereType<TableItem>().single;
      final CellBackgroundItem bg = page.items
          .whereType<CellBackgroundItem>()
          .single;
      expect(bg.width, greaterThan(table.width * 0.45));
      expect(bg.argb, 0xFFFF0000);
    });

    test('rowspan 底色纵向覆盖所跨的各行总高度', () async {
      final ChapterLayout l = await _layout(
        _parse(
          '<table>'
          '<tr><td rowspan="2" style="background:#ff0000">跨两行</td>'
          '<td style="background:#0000ff">右上</td></tr>'
          '<tr><td style="background:#00ff00">右下</td></tr>'
          '</table>',
        ),
      );
      final List<CellBackgroundItem> bgs = l.pages.first.items
          .whereType<CellBackgroundItem>()
          .toList();
      final CellBackgroundItem red = bgs.singleWhere(
        (CellBackgroundItem b) => b.argb == 0xFFFF0000,
      );
      final CellBackgroundItem blue = bgs.singleWhere(
        (CellBackgroundItem b) => b.argb == 0xFF0000FF,
      );
      final CellBackgroundItem green = bgs.singleWhere(
        (CellBackgroundItem b) => b.argb == 0xFF00FF00,
      );
      expect(red.y, closeTo(blue.y, 0.05));
      expect(
        red.height,
        closeTo(blue.height + green.height, 0.15),
        reason: '跨行底色高度应为各行高度之和，不留中间断层',
      );
      expect(green.y, closeTo(blue.y + blue.height, 0.15));
    });
  });

  group('绘制、跨页与主题', () {
    test('实际绘制半透明作者底色只铺一层：白纸上 rgba(0,0,0,0.5) ≈ 中灰', () async {
      final ChapterLayout l = await _layout(
        _parse(
          '<table><tr><th style="background:rgba(0,0,0,0.5)">半透明</th></tr></table>',
        ),
      );
      final ui.Color px = await _pixel(
        l.pages.first,
        (CellBackgroundItem b) => b.x + b.width * 0.8,
        (CellBackgroundItem b) => b.y + b.height - 2,
        colors: _light,
      );
      // 只允许 CellBackgroundItem 绘制一次；若 TextItem 再画一层会暗到约64。
      expect(px.r * 255, closeTo(127.5, 3));
      expect(px.g * 255, closeTo(127.5, 3));
      expect(px.b * 255, closeTo(127.5, 3));
    });

    test('深色纸亮底压暗为可读的暗色块；原表头默认灰底不被作者色重复叠加', () async {
      final ChapterLayout l = await _layout(
        _parse(
          '<table><tr><th style="background:#ffff00">标题</th></tr></table>',
        ),
        colors: _dark,
      );
      final CellBackgroundItem bg = l.pages.first.items
          .whereType<CellBackgroundItem>()
          .single;
      expect(bg.argb, 0xFFFFFF00, reason: '模型保留作者原色，绘制时按主题派生');
      final ui.Color px = await _pixel(
        l.pages.first,
        (CellBackgroundItem b) => b.x + b.width * 0.8,
        (CellBackgroundItem b) => b.y + b.height - 2,
        colors: _dark,
      );
      expect(px.computeLuminance(), lessThan(0.35));
      expect(px.toARGB32(), isNot(0xFFFFFF00));
      final LaidOutPage recolored = recolorLaidOutPage(l.pages.first, _dark);
      expect(
        recolored.items.whereType<CellBackgroundItem>().single.argb,
        0xFFFFFF00,
      );
    });

    test('长表整表缩小到一页时，作者表头底与正文格底一起缩放仍准确落位', () async {
      final StringBuffer body = StringBuffer('<table><thead><tr>');
      for (int i = 0; i < 4; i++) {
        body.write('<th style="background:#ff0000">H$i</th>');
      }
      body.write('</tr></thead><tbody>');
      for (int i = 0; i < 24; i++) {
        body.write('<tr>');
        for (int j = 0; j < 4; j++) {
          body.write(
            '<td${j == 0 ? ' style="background:#00ff00"' : ''}>r${i}c$j</td>',
          );
        }
        body.write('</tr>');
      }
      body.write('</tbody></table>');
      final ChapterLayout l = await _layout(
        _parse(body.toString()),
        typo: const EbookTypo(bodySize: 12, lineHeight: 1.2, paragraphGap: 0.1),
        paper: const PageSize(300, 230),
      );
      final List<LaidOutPage> withCells = l.pages
          .where(
            (LaidOutPage p) =>
                p.items.any((PageItem i) => i is CellBackgroundItem),
          )
          .toList();
      expect(withCells.length, 1, reason: '正文长表策略是整表缩小到一页');
      final LaidOutPage page = withCells.single;
      final List<CellBackgroundItem> reds = page.items
          .whereType<CellBackgroundItem>()
          .where((CellBackgroundItem x) => x.argb == 0xFFFF0000)
          .toList();
      final List<CellBackgroundItem> greens = page.items
          .whereType<CellBackgroundItem>()
          .where((CellBackgroundItem x) => x.argb == 0xFF00FF00)
          .toList();
      expect(reds.length, 4, reason: '四个作者着色的 th 都保留');
      expect(greens.length, 24, reason: '24 个正文首列格都保留底色');
      final double minRedY = reds
          .map((CellBackgroundItem b) => b.y)
          .reduce((double a, double b) => a < b ? a : b);
      for (final CellBackgroundItem bg in reds) {
        expect(bg.y, closeTo(minRedY, 0.02));
        expect(bg.height, greaterThan(0));
        expect(bg.width, greaterThan(0));
      }
      final double minGreenY = greens
          .map((CellBackgroundItem b) => b.y)
          .reduce((double a, double b) => a < b ? a : b);
      expect(minGreenY, greaterThan(minRedY));
      expect(
        reds.every((CellBackgroundItem b) => b.height == reds.first.height),
        isTrue,
      );
      final TableItem table = page.items.whereType<TableItem>().single;
      for (final CellBackgroundItem bg in <CellBackgroundItem>[
        ...reds,
        ...greens,
      ]) {
        expect(bg.x, greaterThanOrEqualTo(table.x - 0.5));
        expect(bg.x + bg.width, lessThanOrEqualTo(table.x + table.width + 0.5));
        expect(bg.y, greaterThanOrEqualTo(table.y - 0.5));
      }
    });
  });
}
