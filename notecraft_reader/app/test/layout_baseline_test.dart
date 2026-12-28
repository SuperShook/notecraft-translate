// 排版回归安全网：把真书每页渲染成像素，记录 SHA256 基线；改动后重跑，
// 任何一页像素变化都会被点名。
//
// 目的不是断言「新样式对不对」（那是 css_accept_report_test 的事），而是回答
// 用户最担心的那句：「你这次改动有没有弄坏别的页」。
//
// 用法：
//   flutter test test/layout_baseline_test.dart            -> 比对基线
//   NC_REBASE=1 flutter test test/layout_baseline_test.dart -> 重建基线
//
// 基线存 test/layout_baseline/<书>/page-XX.png 与 manifest.json。
// 字体固定用自带 NotoSansSC，避免「换台机器字形不同」造成假红。
import 'dart:convert';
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

/// 每本书只排到前 [maxPages] 页：够覆盖正文、图、表、缩进、行内样式，
/// 又不把一次检查拖成几分钟。
const int kMaxPagesPerBook = 8;

const List<String> _books = <String>[
  'css-margin-right.epub',
  'css-lab.epub',
  'sample-epub3.epub',
  'real-fogg.epub',
];

const String _baselineDir = 'test/layout_baseline';

Future<String> _renderHashAndPng(
  LaidOutPage page,
  String pngPath,
) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(rec);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, page.size.width, page.size.height),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  paintLaidOutPage(canvas, page, colors: _colors);
  final ui.Image img = await rec.endRecording().toImage(
    page.size.width.round(),
    page.size.height.round(),
  );

  final ByteData? raw = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  final ByteData? png = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  if (raw == null || png == null) throw StateError('编码失败');

  File(pngPath)
    ..createSync(recursive: true)
    ..writeAsBytesSync(png.buffer.asUint8List());

  // 轻量哈希：把像素按 4 字节读成大整数做 FNV-1a，避免引第三方 crypto。
  final Uint8List bytes = raw.buffer.asUint8List();
  int h = 0x811c9dc5;
  for (final int b in bytes) {
    h ^= b;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h.toRadixString(16).padLeft(8, '0') +
      '-' +
      bytes.length.toString();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('真书逐页像素基线：改动前后必须一致', () async {
    final FontLoader fl = FontLoader('NotoSansSC');
    fl.addFont(rootBundle.load('assets/fonts/NotoSansSC-VF.ttf'));
    await fl.load();

    final bool rebase = Platform.environment['NC_REBASE'] == '1';
    final Map<String, dynamic> manifest = <String, dynamic>{};
    final List<String> failures = <String>[];
    int compared = 0;

    for (final String name in _books) {
      final File f = File('assets/books/' + name);
      if (!f.existsSync()) {
        failures.add('缺书 ' + name);
        continue;
      }
      final EpubBookSource src = await EpubBookSource.openPath(
        f.path,
        paper: PageSize.ebook,
        colors: _colors,
        typo: EbookTypo.forLanguage('zh'),
        fontFamily: 'NotoSansSC',
      );
      await src.layoutAll();

      final int pages = src.pageCount < kMaxPagesPerBook
          ? src.pageCount
          : kMaxPagesPerBook;
      final Map<String, String> pageHashes = <String, String>{};
      for (int i = 0; i < pages; i++) {
        final LaidOutPage? page = src.laidOutAt(i);
        if (page == null) continue;
        final String pngPath = _baselineDir +
            Platform.pathSeparator +
            name +
            Platform.pathSeparator +
            'page-' +
            (i + 1).toString().padLeft(2, '0') +
            '.png';
        pageHashes['p' + (i + 1).toString()] =
            await _renderHashAndPng(page, pngPath);
      }
      manifest[name] = <String, dynamic>{
        'totalPages': src.pageCount,
        'hashedPages': pages,
        'pageHashes': pageHashes,
      };
      // ignore: avoid_print
      print('LAYOUT| ' + name + ' pages=' + src.pageCount.toString());
    }

    final File mf = File(_baselineDir + Platform.pathSeparator + 'manifest.json');
    if (rebase || !mf.existsSync()) {
      mf
        ..createSync(recursive: true)
        ..writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert(manifest),
        );
      // ignore: avoid_print
      print('LAYOUT| 基线已写入 ' + mf.path);
      return;
    }

    final Map<String, dynamic> old =
        jsonDecode(mf.readAsStringSync()) as Map<String, dynamic>;
    for (final String name in manifest.keys) {
      final Map<String, dynamic> now = manifest[name] as Map<String, dynamic>;
      final Map<String, dynamic>? was = old[name] as Map<String, dynamic>?;
      if (was == null) {
        failures.add(name + '：基线里没有这本');
        continue;
      }
      if (was['totalPages'] != now['totalPages']) {
        failures.add(name +
            '：总页数变了 ' +
            was['totalPages'].toString() +
            ' -> ' +
            now['totalPages'].toString());
      }
      final Map<String, dynamic> hw =
          (was['pageHashes'] as Map<String, dynamic>?) ?? <String, dynamic>{};
      final Map<String, dynamic> hn =
          now['pageHashes'] as Map<String, dynamic>;
      for (final String key in hn.keys) {
        compared++;
        if (hw[key] != hn[key]) {
          failures.add(name + ' ' + key + '：像素变了');
        }
      }
    }

    // ignore: avoid_print
    print('LAYOUT| 比对 ' + compared.toString() + ' 页，差异 ' + failures.length.toString() + ' 处');
    for (final String msg in failures.take(20)) {
      // ignore: avoid_print
      print('LAYOUT| DIFF ' + msg);
    }
    expect(failures, isEmpty,
        reason: '排版像素与基线不一致。若确认是有意改动，用 NC_REBASE=1 重建基线并在提交说明里写明。');
  });
}
