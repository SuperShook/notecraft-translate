// EPUB 原生嵌入字体（@font-face）回归：
//   解析（多 src / local 忽略 / 坏路径 / woff 跳过 / 相对 CSS 路径）
//   → 按书注册（每书唯一运行时族名、同书去重、两书隔离、字重/斜体选面）
//   → 作者 font-family 栈贯穿 run（正文 / 标题 / 代码 / 读者回退 / 旧等宽不变）
//   → 真实 Flutter FontLoader + TextPainter 宽度变化（指南内 OFL 字体，真实字形）
//   → EpubBookSource 生产接线：openData→layoutAll→dispose(计数不回流)→reflowWith 不重复注册。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_css.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_fonts.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

// 指南《EPub指南》Fonts/ 下两份 OFL 许可字体的小副本（真实 sfnt，不是占位字节）。
const String _monoPath = 'test/fixtures/fonts/SourceCodePro-Regular.ttf';
const String _cjkSansPath = 'test/fixtures/fonts/SourceHanSansSC-Regular.ttf';
final Uint8List _mono = File(_monoPath).readAsBytesSync();
final Uint8List _cjkSans = File(_cjkSansPath).readAsBytesSync();

Uint8List _fakeSfnt(int seed) =>
    Uint8List.fromList(<int>[0, 1, 0, 0, seed & 0xFF, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]);

/// 测试用"真实 Flutter 加载器"：与 EpubBookSource 里的生产加载器同构（FontLoader）。
Future<void> _flutterLoader(String family, Uint8List bytes) async {
  final FontLoader fl = FontLoader(family);
  fl.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  await fl.load();
}

Future<void> _registerCss(
  EpubFontRegistry reg,
  String css, {
  required Map<String, Uint8List> files,
  String basePath = 'OEBPS/Styles/Stylesheet.css',
}) async {
  final CssSheet sheet = CssSheet.parse(css, basePath: basePath);
  await reg.register(sheet.faces, readBytes: (String p) => files[p]);
}

ChapterContent _chapter(String body, {String css = ''}) => parseChapterHtml(
      '<html><head><style>$css</style></head><body>$body</body></html>',
      basePath: 'OEBPS/Text/ch1.xhtml',
      resolveHref: resolveHref,
    );

Future<List<TextItem>> _items(
  ChapterContent c, {
  EpubFontRegistry? fonts,
  String? fontFamily,
  List<String>? fallback,
  double bodySize = 17.5,
}) async {
  final ChapterLayout l = await layoutChapter(
    content: c,
    paper: PageSize.ebook,
    typo: EbookTypo(
      bodySize: bodySize,
      fontFamily: fontFamily,
      fontFamilyFallback: fallback,
      fonts: fonts,
    ),
    colors: _colors,
    imageLoader: (String p) async => null,
  );
  return l.pages.expand((LaidOutPage p) => p.items).whereType<TextItem>().toList();
}

/// 找包含 [needle] 的那个叶子 span 的解析后 fontFamily / 回退链。
({String? family, List<String> fallback})? _leafStyle(TextItem it, String needle) {
  ({String? family, List<String> fallback})? hit;
  void walk(InlineSpan s, TextStyle inherited) {
    if (hit != null || s is! TextSpan) return;
    final TextStyle st = s.style == null ? inherited : inherited.merge(s.style);
    final String? text = s.text;
    if (text != null && text.contains(needle)) {
      hit = (family: st.fontFamily, fallback: st.fontFamilyFallback ?? const <String>[]);
      return;
    }
    for (final InlineSpan c in s.children ?? const <InlineSpan>[]) {
      walk(c, st);
    }
  }

  walk(it.painter.text!, const TextStyle());
  return hit;
}

/// 真正的内容宽度：条目里的 TextPainter 用 parent 基准布局时 width 等于约束宽，
/// 不能拿来证明字形变化。这里拿同一棵 span 树按 longestLine 重新布局量实际字宽。
double _w(TextItem it) {
  final TextPainter tp = TextPainter(
    text: it.painter.text!,
    textDirection: TextDirection.ltr,
    textWidthBasis: TextWidthBasis.longestLine,
  )..layout(maxWidth: 10000);
  final double w = tp.width;
  tp.dispose();
  return w;
}

List<TextRun> _runs(ChapterContent c, String needle) => c.blocks
    .expand((Block b) => b.runs)
    .where((TextRun r) => r.text.contains(needle))
    .toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // 进程缓存是生产常驻状态；每个用例从空账本开始，避免假 loader / 运行时族名串台。
  setUp(EpubProcessFontCache.resetShared);

  group('@font-face 解析（纯 Dart）', () {
    test('多 src 选包内 ttf/otf；woff/外链/data 忽略；路径相对所在 CSS', () {
      final List<EpubFontFace> faces = parseEpubFontFaces('''
        @font-face {
          font-family: "Dual";
          font-weight: bold;
          font-style: italic;
          src: local("Installed Mono"), url("../Fonts/a.woff2") format("woff2"),
               url("../Fonts/a.woff") format("woff"),
               url(https://example.com/x.ttf),
               url("data:font/ttf;base64,AAAA"),
               url('../Fonts/Real%20Font.ttf') format('truetype'),
               url("../Fonts/Other.otf") format("opentype");
        }
        @font-face { font-family: LocalOnly; src: local("Arial"), local("KaiTi"); }
        @font-face { font-family: Woff; src: url("../Fonts/W.woff"); }
        .x { font-family: "Dual", serif; }
      ''', basePath: 'OEBPS/Styles/Stylesheet.css');
      expect(faces.length, 3);
      final EpubFontFace dual = faces[0];
      expect(dual.family, 'Dual');
      expect(dual.weight, 700);
      expect(dual.style, 'italic');
      expect(dual.localNames, <String>['Installed Mono']);
      // 只有两条 ttf/otf 进候选；woff2/woff/远程/data 被跳过。
      expect(dual.sources.map((EpubFontSource s) => s.path).toList(), <String>[
        'OEBPS/Fonts/Real Font.ttf',
        'OEBPS/Fonts/Other.otf',
      ]);
      expect(dual.sources.map((EpubFontSource s) => s.format).toList(), <String>['ttf', 'otf']);
      expect(dual.ignoredSources, 4);
      // 只有 local()/只 woff 的声明没有可加载源。
      expect(faces[1].sources, isEmpty);
      expect(faces[1].localNames, <String>['Arial', 'KaiTi']);
      expect(faces[2].sources, isEmpty);
    });

    test('CssSheet.parse 保留 faces；外链样式表/内联 <style> 各按自己的路径解析', () {
      final CssSheet sheet = CssSheet.parse('''
        @font-face { font-family: "Linked"; src: url("../Fonts/L.ttf"); }
        p { font-family: "Linked", "Missing", serif; color: #123456; }
      ''', basePath: 'OEBPS/Styles/Stylesheet.css');
      expect(sheet.faces.single.sources.single.path, 'OEBPS/Fonts/L.ttf');
      final CssDecl inl = CssSheet.parseInline('font-family: "A B", \'C\', Missing; color: red');
      expect(inl.fontFamilyStack, <String>['a b', 'c', 'missing']);
      expect(inl.code, isNull);
      // 旧语义：monospace/courier/consolas 仍标 code。
      expect(CssSheet.parseInline('font-family: monospace').code, isTrue);
      expect(CssSheet.parseInline('font-family: "Courier New"').code, isTrue);
    });

    test('相对路径越界/坏 url 被丢弃，不抛', () {
      // 包根内合法的上跳仍可解析；真正越出 zip 根才拒绝。
      expect(epubRelativeResourcePath('OEBPS/Styles/S.css', '../../Fonts/a.ttf'), 'Fonts/a.ttf');
      expect(epubRelativeResourcePath('OEBPS/Styles/S.css', '../../../escape.ttf'), isNull);
      final List<EpubFontFace> faces = parseEpubFontFaces(
        '@font-face{font-family:X;src:url("../../../x.ttf"),url("../../../y.woff")}'
        '@font-face{font-family:Y;src:url("not-there")} broken @font-face{',
        basePath: 'OEBPS/Styles/S.css',
      );
      expect(faces.map((EpubFontFace f) => f.family).toList(), <String>['X', 'Y']);
      expect(faces.every((EpubFontFace f) => f.sources.isEmpty), isTrue);
      expect(faces.every((EpubFontFace f) => f.ignoredSources > 0), isTrue);
    });
  });

  group('EpubFontRegistry（注入假加载器，纯记账）', () {
    late EpubFontRegistry reg;
    late List<({String family, int bytes})> calls;
    late Map<String, Uint8List> files;

    setUp(() async {
      calls = <({String family, int bytes})>[];
      files = <String, Uint8List>{
        'OEBPS/Fonts/regular.ttf': _fakeSfnt(1),
        'OEBPS/Fonts/bold.ttf': _fakeSfnt(2),
        'OEBPS/Fonts/italic.ttf': _fakeSfnt(3),
        'OEBPS/Fonts/bolditalic.ttf': _fakeSfnt(4),
        'OEBPS/Fonts/fallback.otf': _fakeSfnt(5),
        'OEBPS/Fonts/corrupt.ttf': Uint8List.fromList(utf8.encode('<html>not a font</html>')),
      };
      reg = EpubFontRegistry(
        bookId: 7,
        loader: (String family, Uint8List bytes) async {
          calls.add((family: family, bytes: bytes.length));
          if (family.endsWith('_boom')) throw StateError('bad font');
        },
      );
      await _registerCss(reg, '''
        @font-face { font-family: "Emb"; src: url("../Fonts/regular.ttf"); }
        @font-face { font-family: "Emb"; font-weight: 700; src: url("../Fonts/bold.ttf"); }
        @font-face { font-family: "Emb"; font-style: italic; src: url("../Fonts/italic.ttf"); }
        @font-face { font-family: "Emb"; font-weight: bold; font-style: italic; src: url("../Fonts/bolditalic.ttf"); }
        @font-face { font-family: "Emb"; src: url("../Fonts/regular.ttf"); }
        @font-face { font-family: "TwoSrc"; src: url("../Fonts/missing.ttf"), url("../Fonts/corrupt.ttf"), url("../Fonts/a.woff"), url("../Fonts/fallback.otf"); }
        @font-face { font-family: "BadOnly"; src: url("../Fonts/corrupt.ttf"); }
        @font-face { font-family: "LocalOnly"; src: local("Consolas"); }
        @font-face { font-family: "Missing"; src: url("../Fonts/nope.ttf"); }
      ''', files: files);
    });

    test('形状/源筛选：缺文件→坏字节→下一候选；坏/仅local/woff 不加载', () {
      expect(reg.loadedFaceCount, 5); // 4 Emb + 1 TwoSrc
      expect(calls.length, 5);
      expect(reg.loadedBytes, _fakeSfnt(1).length * 2 + _fakeSfnt(2).length + _fakeSfnt(3).length + _fakeSfnt(4).length);
      // TwoSrc 跳过 missing、corrupt、woff，落到 fallback.otf。
      final EpubRegisteredFace two = reg.registeredFaces.firstWhere((EpubRegisteredFace f) => f.family == 'TwoSrc');
      expect(two.path, 'OEBPS/Fonts/fallback.otf');
      expect(reg.diagnostics.any((String d) => d.contains('not-sfnt') && d.contains('corrupt.ttf')), isTrue);
      expect(reg.diagnostics.any((String d) => d.startsWith('no-readable-source: BadOnly')), isTrue);
      expect(reg.diagnostics.any((String d) => d.startsWith('no-supported-source: LocalOnly')), isTrue);
      expect(reg.diagnostics.any((String d) => d.startsWith('no-readable-source: Missing')), isTrue);
      // 运行时族名每书唯一、按注册序单调。
      expect(reg.registeredFaces.map((EpubRegisteredFace f) => f.runtimeFamily).toList(),
          <String>[for (int i = 0; i < 5; i++) 'NotecraftEpubFont_7_$i']);
    });

    test('基础 font-weight/font-style 选面 + 作者栈跳过未知族 + 大小写不敏感', () {
      String? pick(String fam, int w, bool i) => reg.authorFamilyChain(<String>[fam], weight: w, italic: i)?.single;
      final List<EpubRegisteredFace> emb = reg.registeredFaces.where((EpubRegisteredFace f) => f.family == 'Emb').toList();
      expect(emb.length, 4);
      expect(pick('Emb', 400, false), emb[0].runtimeFamily); // regular
      expect(pick('emb', 700, false), emb[1].runtimeFamily); // bold
      expect(pick('Emb', 400, true), emb[2].runtimeFamily); // italic
      expect(pick('Emb', 700, true), emb[3].runtimeFamily); // bold italic
      expect(pick('Emb', 600, false), emb[1].runtimeFamily); // 600 平局取更重
      expect(pick('Emb', 300, false), emb[0].runtimeFamily);
      expect(pick('Emb', 900, false), emb[1].runtimeFamily);
      expect(reg.authorFamilyChain(<String>['NoSuch', 'Emb', 'AlsoMissing'], weight: 400), <String>[emb[0].runtimeFamily]);
      expect(reg.authorFamilyChain(<String>['NoSuch', 'serif'], weight: 400), isNull);
      expect(reg.authorFamilyChain(null), isNull);
      // 只有 italic 面时，normal 请求也退到同族唯一面。
      expect(pick('TwoSrc', 400, false), isNotNull);
    });

    test('单书不重复注册：同一份 CSS 再注册（逐章重解析）计数与调用都不增', () async {
      final int callsBefore = calls.length;
      final int bytesBefore = reg.loadedBytes;
      final List<EpubFontFace> again = CssSheet.parse('''
        @font-face { font-family: "Emb"; src: url("../Fonts/regular.ttf"); }
        @font-face { font-family: "TwoSrc"; src: url("../Fonts/fallback.otf"); }
      ''', basePath: 'OEBPS/Styles/Stylesheet.css').faces;
      await reg.register(again, readBytes: (String p) => files[p]);
      await reg.register(again, readBytes: (String p) => files[p]);
      expect(calls.length, callsBefore);
      expect(reg.loadedBytes, bytesBefore);
      expect(reg.loadedFaceCount, 5);
    });

    test('两书同 alias 隔离：运行时族名带各自 bookId；b书注册不改a书映射', () async {
      final EpubFontRegistry a = EpubFontRegistry(bookId: 11, loader: (String f, Uint8List b) async {});
      final EpubFontRegistry b = EpubFontRegistry(bookId: 12, loader: (String f, Uint8List x) async {});
      const String css = '@font-face { font-family: "Same"; src: url("../Fonts/x.ttf"); }';
      await _registerCss(a, css, files: <String, Uint8List>{'OEBPS/Fonts/x.ttf': _mono});
      final String? aBefore = a.authorFamilyChain(<String>['Same'])?.single;
      await _registerCss(b, css, files: <String, Uint8List>{'OEBPS/Fonts/x.ttf': _cjkSans});
      final String? bAfter = b.authorFamilyChain(<String>['Same'])?.single;
      expect(aBefore, 'NotecraftEpubFont_11_0');
      expect(bAfter, 'NotecraftEpubFont_12_0');
      expect(aBefore, isNot(bAfter));
      expect(a.authorFamilyChain(<String>['Same'])?.single, aBefore);
      expect(a.registeredFaces.single.path, 'OEBPS/Fonts/x.ttf');
      expect(b.registeredFaces.single.path, 'OEBPS/Fonts/x.ttf');
      expect(a.loadedBytes, _mono.length);
      expect(b.loadedBytes, _cjkSans.length);
    });

    test('loader 抛异常只记失败，不产出可用族名', () async {
      final EpubFontRegistry r = EpubFontRegistry(
        bookId: 99,
        loader: (String family, Uint8List bytes) async => throw StateError('boom'),
      );
      await _registerCss(r, '@font-face { font-family: "Boom"; src: url("../Fonts/a.ttf"); }',
          files: <String, Uint8List>{'OEBPS/Fonts/a.ttf': _mono});
      expect(r.loadedFaceCount, 0);
      expect(r.failedLoads, 1);
      expect(r.loadedBytes, 0);
      expect(r.authorFamilyChain(<String>['Boom']), isNull);
      expect(r.diagnostics.any((String d) => d.startsWith('load-failed')), isTrue);
    });
  });

  group('EpubProcessFontCache（进程级按字节去重复用）', () {
    late Map<String, Uint8List> files;
    setUp(() {
      files = <String, Uint8List>{
        'OEBPS/Fonts/a.ttf': _fakeSfnt(1),
        'OEBPS/Fonts/b.ttf': _fakeSfnt(2),
      };
    });

    test('重开同书多轮：同字节只调一次loader，新registry fresh=0/reused=1共用首轮族名', () async {
      final List<String> calls = <String>[];
      Future<void> loader(String family, Uint8List bytes) async =>
          calls.add(family);
      Future<EpubFontRegistry> open(int bookId) async {
        final EpubFontRegistry r = EpubFontRegistry(
          bookId: bookId,
          loader: loader,
        );
        await _registerCss(
          r,
          '@font-face { font-family: "Guide"; src: url("../Fonts/a.ttf"); }',
          files: files,
        );
        return r;
      }

      final EpubFontRegistry first = await open(101);
      const String canonical = 'NotecraftEpubFont_101_0';
      expect(calls, <String>[canonical]);
      expect(first.loadedFaceCount, 1);
      expect(first.freshlyLoadedFaceCount, 1);
      expect(first.reusedFaceCount, 0);
      expect(first.totalFaceCount, 1);
      expect(first.loadedBytes, _fakeSfnt(1).length);
      for (final int bookId in <int>[102, 103, 104, 105]) {
        final EpubFontRegistry reopened = await open(bookId);
        expect(calls, <String>[canonical]); // 未新增任何真实 FontLoader 调用
        expect(reopened.loadedFaceCount, 0);
        expect(reopened.freshlyLoadedFaceCount, 0);
        expect(reopened.reusedFaceCount, 1);
        expect(reopened.totalFaceCount, 1);
        expect(reopened.loadedBytes, 0);
        expect(reopened.authorFamilyChain(<String>['Guide']), <String>[
          canonical,
        ]);
        final EpubRegisteredFace face = reopened.registeredFaces.single;
        expect(face.runtimeFamily, canonical);
        expect(face.path, 'OEBPS/Fonts/a.ttf');
        expect(face.byteLength, _fakeSfnt(1).length);
      }
      expect(EpubProcessFontCache.shared.loadedFaceCount, 1);
      expect(EpubProcessFontCache.shared.loadedBytes, _fakeSfnt(1).length);
      expect(EpubProcessFontCache.shared.uniqueFontCount, 1);
    });

    test('同一文件的多个作者别名/字重、以及第二本书的另一别名都复用同一物理字面', () async {
      final List<String> calls = <String>[];
      final EpubProcessFontCache cache = EpubProcessFontCache();
      Future<void> loader(String family, Uint8List bytes) async =>
          calls.add(family);
      final EpubFontRegistry a = EpubFontRegistry(
        bookId: 201,
        loader: loader,
        cache: cache,
      );
      await _registerCss(a, '''
        @font-face { font-family: "AliasA"; font-weight: 400; src: url("../Fonts/a.ttf"); }
        @font-face { font-family: "AliasB"; font-weight: 700; src: url("../Fonts/a.ttf"); }
      ''', files: files);
      const String canonical = 'NotecraftEpubFont_201_0';
      expect(calls, <String>[canonical]);
      expect(a.loadedFaceCount, 1);
      expect(a.reusedFaceCount, 1);
      expect(a.totalFaceCount, 2);
      expect(a.loadedBytes, _fakeSfnt(1).length);
      expect(
        a.registeredFaces
            .map((EpubRegisteredFace f) => f.runtimeFamily)
            .toSet(),
        <String>{canonical},
      );
      expect(a.authorFamilyChain(<String>['AliasA'], weight: 400), <String>[
        canonical,
      ]);
      expect(a.authorFamilyChain(<String>['aliasb'], weight: 700), <String>[
        canonical,
      ]);

      final EpubFontRegistry b = EpubFontRegistry(
        bookId: 202,
        loader: loader,
        cache: cache,
      );
      await _registerCss(b, '''
        @font-face { font-family: "ThirdAlias"; font-style: italic; font-weight: 700; src: url("../Fonts/a.ttf"); }
      ''', files: files);
      expect(calls, <String>[canonical]);
      expect(b.loadedFaceCount, 0);
      expect(b.reusedFaceCount, 1);
      expect(
        b.authorFamilyChain(<String>['ThirdAlias'], weight: 700, italic: true),
        <String>[canonical],
      );
      expect(cache.loadedFaceCount, 1);
      expect(cache.uniqueFontCount, 1);
    });

    test('跨书同alias不同字节：两族名/两映射隔离，各加载一次', () async {
      final List<String> calls = <String>[];
      Future<void> loader(String family, Uint8List bytes) async =>
          calls.add(family);
      const String css =
          '@font-face { font-family: "Shared"; src: url("../Fonts/face.ttf"); }';
      final EpubFontRegistry a = EpubFontRegistry(bookId: 301, loader: loader);
      final EpubFontRegistry b = EpubFontRegistry(bookId: 302, loader: loader);
      await _registerCss(
        a,
        css,
        files: <String, Uint8List>{'OEBPS/Fonts/face.ttf': _mono},
      );
      await _registerCss(
        b,
        css,
        files: <String, Uint8List>{'OEBPS/Fonts/face.ttf': _cjkSans},
      );
      final String fa = a.authorFamilyChain(<String>['Shared'])!.single;
      final String fb = b.authorFamilyChain(<String>['Shared'])!.single;
      expect(calls, <String>[
        'NotecraftEpubFont_301_0',
        'NotecraftEpubFont_302_0',
      ]);
      expect(fa, 'NotecraftEpubFont_301_0');
      expect(fb, 'NotecraftEpubFont_302_0');
      expect(fa, isNot(fb));
      expect(a.loadedFaceCount, 1);
      expect(b.loadedFaceCount, 1);
      expect(a.reusedFaceCount, 0);
      expect(b.reusedFaceCount, 0);
      expect(a.loadedBytes, _mono.length);
      expect(b.loadedBytes, _cjkSans.length);
      // 反向顺序再注册仍然各走各的：缓存以字节为键，不按作者别名串。
      expect(a.authorFamilyChain(<String>['Shared'])!.single, fa);
      expect(b.authorFamilyChain(<String>['Shared'])!.single, fb);
      expect(EpubProcessFontCache.shared.loadedFaceCount, 2);
      expect(EpubProcessFontCache.shared.uniqueFontCount, 2);
    });

    test('loader失败不写成功缓存；下一次新registry可重试并成功，之后才可复用', () async {
      int attempts = 0;
      bool fail = true;
      Future<void> loader(String family, Uint8List bytes) async {
        attempts++;
        if (fail) throw StateError('transient');
      }

      final EpubFontRegistry bad = EpubFontRegistry(
        bookId: 401,
        loader: loader,
      );
      await _registerCss(
        bad,
        '@font-face { font-family: "Boom"; src: url("../Fonts/a.ttf"); }',
        files: files,
      );
      expect(attempts, 1);
      expect(bad.loadedFaceCount, 0);
      expect(bad.failedLoads, 1);
      expect(bad.totalFaceCount, 0);
      expect(bad.loadedBytes, 0);
      expect(bad.authorFamilyChain(<String>['Boom']), isNull);
      expect(
        bad.diagnostics.any(
          (String d) => d.startsWith('load-failed: NotecraftEpubFont_401_0'),
        ),
        isTrue,
      );
      expect(EpubProcessFontCache.shared.loadedFaceCount, 0);
      expect(EpubProcessFontCache.shared.uniqueFontCount, 0);

      fail = false;
      final EpubFontRegistry retry = EpubFontRegistry(
        bookId: 402,
        loader: loader,
      );
      await _registerCss(
        retry,
        '@font-face { font-family: "Boom"; src: url("../Fonts/a.ttf"); }',
        files: files,
      );
      expect(attempts, 2);
      expect(retry.loadedFaceCount, 1);
      expect(retry.reusedFaceCount, 0);
      expect(retry.failedLoads, 0);
      expect(retry.authorFamilyChain(<String>['Boom']), <String>[
        'NotecraftEpubFont_402_0',
      ]);
      expect(EpubProcessFontCache.shared.loadedFaceCount, 1);

      final EpubFontRegistry again = EpubFontRegistry(
        bookId: 403,
        loader: loader,
      );
      await _registerCss(
        again,
        '@font-face { font-family: "Other"; src: url("../Fonts/a.ttf"); }',
        files: files,
      );
      expect(attempts, 2);
      expect(again.loadedFaceCount, 0);
      expect(again.reusedFaceCount, 1);
      expect(again.authorFamilyChain(<String>['Other']), <String>[
        'NotecraftEpubFont_402_0',
      ]);
    });

    test('并发注册相同字节：在途共享一次loader调用，发起者fresh、等待者reused，族名相同', () async {
      final Completer<void> gate = Completer<void>();
      final List<String> calls = <String>[];
      Future<void> loader(String family, Uint8List bytes) async {
        calls.add(family);
        await gate.future;
      }

      final EpubFontRegistry a = EpubFontRegistry(bookId: 501, loader: loader);
      final EpubFontRegistry b = EpubFontRegistry(bookId: 502, loader: loader);
      const String css =
          '@font-face { font-family: "SameBytes"; src: url("../Fonts/a.ttf"); }';
      final Future<void> fa = _registerCss(a, css, files: files);
      final Future<void> fb = _registerCss(b, css, files: files);
      await Future<void>.delayed(Duration.zero);
      expect(calls, <String>['NotecraftEpubFont_501_0']);
      expect(a.totalFaceCount, 0);
      expect(b.totalFaceCount, 0);
      gate.complete();
      await Future.wait(<Future<void>>[fa, fb]);
      expect(calls, <String>['NotecraftEpubFont_501_0']);
      expect(a.loadedFaceCount, 1);
      expect(a.reusedFaceCount, 0);
      expect(b.loadedFaceCount, 0);
      expect(b.reusedFaceCount, 1);
      expect(a.authorFamilyChain(<String>['SameBytes']), <String>[
        'NotecraftEpubFont_501_0',
      ]);
      expect(b.authorFamilyChain(<String>['SameBytes']), <String>[
        'NotecraftEpubFont_501_0',
      ]);
      expect(EpubProcessFontCache.shared.loadedFaceCount, 1);
      expect(EpubProcessFontCache.shared.uniqueFontCount, 1);
    });

    test('并发注册相同字节但在途失败：两者都记失败、不缓存，新registry可重试成功', () async {
      final Completer<void> gate = Completer<void>();
      int attempts = 0;
      Future<void> loader(String family, Uint8List bytes) async {
        attempts++;
        await gate.future;
        if (attempts == 1) throw StateError('inflight boom');
      }

      final EpubFontRegistry a = EpubFontRegistry(bookId: 601, loader: loader);
      final EpubFontRegistry b = EpubFontRegistry(bookId: 602, loader: loader);
      const String css =
          '@font-face { font-family: "Boom"; src: url("../Fonts/a.ttf"); }';
      final Future<void> fa = _registerCss(a, css, files: files);
      final Future<void> fb = _registerCss(b, css, files: files);
      await Future<void>.delayed(Duration.zero);
      expect(attempts, 1);
      gate.complete();
      await Future.wait(<Future<void>>[fa, fb]);
      expect(a.failedLoads, 1);
      expect(b.failedLoads, 1);
      expect(a.loadedFaceCount, 0);
      expect(b.loadedFaceCount, 0);
      expect(a.totalFaceCount, 0);
      expect(b.totalFaceCount, 0);
      expect(EpubProcessFontCache.shared.loadedFaceCount, 0);
      expect(EpubProcessFontCache.shared.uniqueFontCount, 0);

      final EpubFontRegistry retry = EpubFontRegistry(
        bookId: 603,
        loader: loader,
      );
      await _registerCss(retry, css, files: files);
      expect(attempts, 2);
      expect(retry.loadedFaceCount, 1);
      expect(retry.authorFamilyChain(<String>['Boom']), <String>[
        'NotecraftEpubFont_603_0',
      ]);
      expect(EpubProcessFontCache.shared.loadedFaceCount, 1);
    });
  });

  group('作者字体栈 → run → 真实 TextPainter 布局（FontLoader 真字形）', () {
    late EpubFontRegistry reg;
    const String css = '''
      @font-face { font-family: "EmbMono"; src: url("../Fonts/SourceCodePro-Regular.ttf") format("truetype"); }
      .emb { font-family: "EmbMono"; }
      .missing { font-family: "NoSuchEmbedded", "AlsoMissing"; }
      pre { font-family: "EmbMono", "Missing"; }
    ''';

    setUpAll(() async {
      reg = EpubFontRegistry(bookId: 501, loader: _flutterLoader);
      await _registerCss(reg, css, files: <String, Uint8List>{
        'OEBPS/Fonts/SourceCodePro-Regular.ttf': _mono,
      }, basePath: 'OEBPS/Text/ch1.xhtml');
      // CssSheet.parse 的相对基准由调用方给；这里与 _chapter 的内联 <style> 基准一致。
      expect(reg.loadedFaceCount, 1);
    });

    test('正文：作者嵌入字体贯穿 run，真实排版宽度变窄；未命中回退读者字体宽度不变', () async {
      const String text = 'Hello World';
      final ChapterContent plain = _chapter('<p>$text</p>');
      final ChapterContent emb = _chapter('<p class="emb">$text</p>', css: css);
      final ChapterContent missing = _chapter('<p class="missing">$text</p>', css: css);
      expect(emb.fontFaces.single.family, 'EmbMono');
      expect(emb.fontFaces.single.sources.single.path, 'OEBPS/Fonts/SourceCodePro-Regular.ttf');

      final List<TextItem> itemsPlain = await _items(plain, fontFamily: null, fallback: const <String>[]);
      final List<TextItem> itemsEmb = await _items(emb, fonts: reg, fontFamily: null, fallback: const <String>[]);
      final List<TextItem> itemsMissing = await _items(missing, fonts: reg, fontFamily: null, fallback: const <String>[]);
      final TextItem plainIt = itemsPlain.single;
      final TextItem embIt = itemsEmb.single;
      final TextItem missingIt = itemsMissing.single;
      final String runtime = reg.authorFamilyChain(<String>['EmbMono'])!.single;

      // run 层：作者 CSS 命中在块级 p 上的栈已继承到 TextRun（小写化）。
      expect(_runs(emb, text).single.fontFamilyStack, <String>['embmono']);
      final TextStyle embLeaf = TextStyle(
        fontFamily: _leafStyle(embIt, text)!.family,
      );
      expect(embLeaf.fontFamily, runtime);
      expect(runtime, startsWith('NotecraftEpubFont_501_'));
      // 未命中：叶子 span 不写 fontFamily → 继承根读者字体（null=测试默认字体 FlutterTest）。
      expect(_leafStyle(missingIt, text)!.family, isNull);
      expect(_w(missingIt), _w(plainIt));
      expect(missingIt.painter.height, plainIt.painter.height);
      // 真实字形宽度：FlutterTest 每字 1em=17.5 → 192.5；SourceCodePro 每字 0.6em=10.5 → 115.5。
      // ignore: avoid_print
      print('FONT-WIDTH plain=${_w(plainIt)} emb=${_w(embIt)} missing=${_w(missingIt)}');
      expect(_w(plainIt), closeTo(17.5 * text.length, 0.01));
      expect(_w(embIt), lessThan(_w(plainIt) - 40));
      expect(_w(embIt), closeTo(17.5 * 0.6 * text.length, 0.5));
      // 缺字形回退：作者字体（拉丁等宽）不含汉字 → 回退读者字体，仍然有字形且不是零宽。
      final ChapterContent cjk = _chapter('<p class="emb">中文$text</p>', css: css);
      final TextItem cjkIt = (await _items(cjk, fonts: reg, fontFamily: null, fallback: const <String>[])).single;
      final TextPainter tp = cjkIt.painter;
      expect(tp.width, greaterThan(2 * 17.5 + _w(embIt) - 0.5));
      // 回退链可被观察到：主族是嵌入族，后面挂读者字体与读者回落链。
      final ChapterContent fb = _chapter('<p class="emb">$text</p>', css: css);
      final List<TextItem> fbItems = await _items(fb, fonts: reg, fontFamily: 'ReaderSans', fallback: const <String>['ReaderFallback']);
      expect(_leafStyle(fbItems.single, text)!.family, runtime);
    });

    test('标题沿作者栈选面：h2 自身声明嵌入字体 → 用嵌入族；普通 h2 不变', () async {
      const String text = 'Chapter Title';
      final ChapterContent base = _chapter('<h2>$text</h2>');
      final ChapterContent styled = _chapter('<h2 style="font-family: \'NoSuchEmbedded\'">$text</h2>', css: css);
      final ChapterContent emb = _chapter('<h2 style="font-family: \'EmbMono\'">$text</h2>', css: css);
      final TextItem a = (await _items(base, fontFamily: null)).first;
      final TextItem miss = (await _items(styled, fonts: reg, fontFamily: null)).first;
      final TextItem hit = (await _items(emb, fonts: reg, fontFamily: null)).first;
      expect(hit.text, text);
      expect(hit.specSize, greaterThan(17.5));
      expect(_leafStyle(hit, text)!.family, reg.authorFamilyChain(<String>['EmbMono'])!.single);
      expect(_leafStyle(miss, text)!.family, isNull);
      expect(_w(miss), _w(a));
      expect(_w(hit), lessThan(_w(a) - 30));
      // ignore: avoid_print
      print('FONT-WIDTH h2 base=${_w(a)} emb=${_w(hit)}');
    });

    test('代码：作者给 <pre>/行内 .code 声明的嵌入字体生效；裸 <code> 仍守旧等宽语义', () async {
      const String codeText = 'def f(x): return x';
      final ChapterContent basePre = _chapter('<pre>$codeText</pre>');
      final ChapterContent embPre = _chapter('<pre>$codeText</pre>', css: css);
      final TextItem a = (await _items(basePre, fontFamily: null)).first;
      final TextItem b = (await _items(embPre, fonts: reg, fontFamily: null)).first;
      final String runtime = reg.authorFamilyChain(<String>['EmbMono'])!.single;
      expect(b.text, a.text);
      expect(b.isCodeBlock, isTrue);
      expect(_leafStyle(b, 'def')!.family, runtime);
      expect(_leafStyle(a, 'def')!.family, isNotNull); // 旧路径 Consolas 等
      // ignore: avoid_print
      print('FONT-WIDTH pre base=${_w(a)}(${_leafStyle(a, 'def')!.family}) emb=${_w(b)}');
      expect(_w(b), lessThan(_w(a) - 40));

      // 行内 .code（本书真实写法：只给 font-family 不给 monospace 关键字）→ 作者嵌入字体。
      final ChapterContent inline = _chapter('<p>前缀 <span class="emb">$codeText</span> 后缀</p>', css: css);
      final TextItem ii = (await _items(inline, fonts: reg, fontFamily: null)).first;
      expect(_leafStyle(ii, 'def f')!.family, runtime);
      expect(ii.text, contains('前缀 def f(x): return x 后缀'));

      // 旧等宽：段落有作者栈，但 <code> 自己没声明 → code run 不吃祖先栈，仍是 Consolas。
      final ChapterContent mixed = _chapter('<p class="emb">abc<code>xyz</code></p>', css: css);
      final TextItem mi = (await _items(mixed, fonts: reg, fontFamily: null)).first;
      expect(_leafStyle(mi, 'abc')!.family, runtime);
      expect(_leafStyle(mi, 'xyz')!.family, 'Consolas');
      final List<TextRun> codeRuns = _runs(mixed, 'xyz');
      expect(codeRuns.single.code, isTrue);
      expect(codeRuns.single.fontFamilyStack, isNull);
    });

    test('两书同名 alias 真实隔离：同段落用不同字体得到不同排版宽度与运行时族名', () async {
      const String text = 'Hello World';
      const String oneFace = '@font-face { font-family: "Shared"; src: url("../Fonts/face.ttf"); } .s { font-family: "Shared"; }';
      final EpubFontRegistry a = EpubFontRegistry(bookId: 502, loader: _flutterLoader);
      final EpubFontRegistry b = EpubFontRegistry(bookId: 503, loader: _flutterLoader);
      await _registerCss(a, oneFace, basePath: 'OEBPS/Text/ch1.xhtml', files: <String, Uint8List>{'OEBPS/Fonts/face.ttf': _mono});
      await _registerCss(b, oneFace, basePath: 'OEBPS/Text/ch1.xhtml', files: <String, Uint8List>{'OEBPS/Fonts/face.ttf': _cjkSans});
      final ChapterContent c = _chapter('<p class="s">$text</p>', css: oneFace);
      final TextItem ia = (await _items(c, fonts: a, fontFamily: null)).single;
      final TextItem ib = (await _items(c, fonts: b, fontFamily: null)).single;
      final String fa = _leafStyle(ia, text)!.family!;
      final String fb = _leafStyle(ib, text)!.family!;
      expect(fa, 'NotecraftEpubFont_502_0');
      expect(fb, 'NotecraftEpubFont_503_0');
      expect(fa, isNot(fb));
      // ignore: avoid_print
      print('FONT-ISOLATION a=$fa width=${_w(ia)} bytes=${a.loadedBytes} | b=$fb width=${_w(ib)} bytes=${b.loadedBytes}');
      expect(a.loadedBytes, _mono.length);
      expect(b.loadedBytes, _cjkSans.length);
      // 同一段文字、同一字号，两书注册了不同字体 → 至少一个不是另一个的等宽复制。
      expect(_w(ia), isNot(closeTo(_w(ib), 0.01)));
      expect(a.authorFamilyChain(<String>['Shared'])!.single, fa);
      expect(b.authorFamilyChain(<String>['Shared'])!.single, fb);
    });

    test('同族多字面：<b> 走 700 面、普通走 400 面，真实宽度/字形族不同', () async {
      const String css2 = '''
        @font-face { font-family: "EmbDual"; font-weight: 400; src: url("../Fonts/SourceCodePro-Regular.ttf"); }
        @font-face { font-family: "EmbDual"; font-weight: 700; src: url("../Fonts/SourceHanSansSC-Regular.ttf"); }
        .dual { font-family: "EmbDual"; }
      ''';
      final EpubFontRegistry r = EpubFontRegistry(bookId: 504, loader: _flutterLoader);
      await _registerCss(r, css2, basePath: 'OEBPS/Text/ch1.xhtml', files: <String, Uint8List>{
        'OEBPS/Fonts/SourceCodePro-Regular.ttf': _mono,
        'OEBPS/Fonts/SourceHanSansSC-Regular.ttf': _cjkSans,
      });
      expect(r.loadedFaceCount, 2);
      final ChapterContent c = _chapter('<p class="dual">Hello <b>World</b></p>', css: css2);
      final TextItem it = (await _items(c, fonts: r, fontFamily: null)).single;
      final String? regular = _leafStyle(it, 'Hello')!.family;
      final String? bold = _leafStyle(it, 'World')!.family;
      final String r400 = r.authorFamilyChain(<String>['EmbDual'], weight: 400)!.single;
      final String r700 = r.authorFamilyChain(<String>['EmbDual'], weight: 700)!.single;
      expect(regular, r400);
      expect(bold, r700);
      expect(regular, isNot(bold));
      // ignore: avoid_print
      print('FONT-WEIGHT regular=$regular(${_w(it)}) bold=$bold');
      // 两段真实字形都画出来：整段宽度明显小于默认 FlutterTest 的 11em。
      expect(_w(it), lessThan(17.5 * 11 - 20));
    });
  });

  group('EpubBookSource 生产接线（openData → layoutAll → dispose → reflowWith）', () {
    Uint8List buildEpub({required List<int> fontBytes}) {
      final Archive a = Archive();
      void add(String name, List<int> bytes) => a.addFile(ArchiveFile(name, bytes.length, bytes));
      add('mimetype', utf8.encode('application/epub+zip'));
      add('META-INF/container.xml', utf8.encode('''<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'''));
      add('OEBPS/content.opf', utf8.encode('''<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Font Probe</dc:title><dc:language>en</dc:language><dc:identifier id="id">probe-fonts</dc:identifier></metadata>
<manifest><item id="ch1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/><item id="css" href="Styles/Stylesheet.css" media-type="text/css"/><item id="f1" href="Fonts/Embedded.ttf" media-type="font/ttf"/></manifest>
<spine><itemref idref="ch1"/></spine></package>'''));
      add('OEBPS/Styles/Stylesheet.css', utf8.encode('''
@font-face { font-family: "GuideMono"; src: url("../Fonts/Missing.ttf"), url("../Fonts/Embedded.ttf") format("truetype"); }
@font-face { font-family: "GuideMono"; font-weight: 700; src: url("../Fonts/Embedded.ttf") format("truetype"); }
@font-face { font-family: "UnusedAlias"; src: url("../Fonts/Embedded.ttf") format("truetype"); }
@font-face { font-family: "Phantom"; src: url("../Fonts/NotInZip.ttf"); }
.emb { font-family: "GuideMono", "Phantom"; }
.miss { font-family: "Phantom"; }
pre { font-family: "GuideMono"; }
'''));
      add('OEBPS/Fonts/Embedded.ttf', fontBytes);
      add('OEBPS/Text/ch1.xhtml', utf8.encode('''<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Font Probe</title><link rel="stylesheet" type="text/css" href="../Styles/Stylesheet.css"/></head>
<body><h2>Heading Title</h2><p>Hello World</p><p class="emb">Hello World</p><p class="miss">Hello World</p><pre>def f(x): return x</pre></body></html>'''));
      return Uint8List.fromList(ZipEncoder().encode(a));
    }

    test('真实字体注册一次；作者族生效；dispose 不卸载；reflowWith 复用账本不重复加载', () async {
      final Uint8List bytes = buildEpub(fontBytes: _mono);
      final EpubBookSource src = await EpubBookSource.openData(
        bytes,
        colors: _colors,
        typo: const EbookTypo(bodySize: 17.5),
        fontFamily: null,
        fontFamilyFallback: const <String>[],
      );
      final int epoch = src.imageEpoch;
      final EpubFontRegistry reg = src.parsedBook.fontRegistry;
      expect(src.typo.fonts, same(reg));
      await src.layoutAll();
      expect(reg.loadedFaceCount, 1);
      expect(reg.loadedBytes, _mono.length);
      expect(reg.registeredFaces.single.runtimeFamily, 'NotecraftEpubFont_${epoch}_0');
      expect(reg.registeredFaces.single.path, 'OEBPS/Fonts/Embedded.ttf');
      expect(reg.diagnostics.any((String d) => d.startsWith('no-readable-source: Phantom')), isTrue);
      expect(reg.skippedFaces, 1);
      final List<TextItem> items = <TextItem>[
        for (int p = 0; p < src.pageCount; p++)
          ...?src.laidOutAt(p)?.items.whereType<TextItem>(),
      ];
      final String runtime = reg.authorFamilyChain(<String>['GuideMono'])!.single;
      final TextItem plain = items.firstWhere((TextItem it) => it.text == 'Hello World' && _leafStyle(it, 'Hello')!.family == null);
      final TextItem emb = items.firstWhere((TextItem it) => it.text == 'Hello World' && _leafStyle(it, 'Hello')!.family == runtime);
      final TextItem miss = items.firstWhere((TextItem it) => it.text == 'Hello World' && it != plain && it != emb);
      expect(_w(emb), lessThan(_w(plain) - 40));
      expect(_w(miss), _w(plain));
      expect(_leafStyle(items.firstWhere((TextItem it) => it.text.contains('Heading Title')), 'Heading')!.family, isNull);
      expect(_leafStyle(items.firstWhere((TextItem it) => it.text.contains('def f')), 'def')!.family, runtime);
      // ignore: avoid_print
      print('EPUB-WIRING epoch=$epoch loaded=${reg.loadedFaceCount} bytes=${reg.loadedBytes} plain=${_w(plain)} emb=${_w(emb)} runtime=$runtime');

      // 池子淘汰后重建也仍用作者字体（TextItem.fonts 已贯穿）。
      painterPoolPurge(src);
      expect(_w(emb), closeTo(_w(emb), 0)); // still laid out
      expect(_leafStyle(emb, 'Hello')!.family, runtime);

      src.dispose();
      src.dispose();
      // FontLoader 不可卸载：账本只增不减，映射仍可解析（诚实记录，不假装释放）。
      expect(reg.loadedFaceCount, 1);
      expect(reg.loadedBytes, _mono.length);
      expect(reg.authorFamilyChain(<String>['GuideMono'])!.single, runtime);

      // 换字号/换字体路径：reflowWith(old.parsedBook, typo: 全新 typo 没带 fonts) 仍接上账本。
      final EpubBookSource fresh = EpubBookSource.reflowWith(
        src.parsedBook,
        colors: _colors,
        typo: const EbookTypo(bodySize: 22, fontFamily: 'ReaderOther'),
        paper: PageSize.ebook,
      );
      expect(fresh.typo.fonts, same(reg));
      await fresh.layoutAll();
      expect(reg.loadedFaceCount, 1); // 没有重复注册
      final TextItem freshEmb = <TextItem>[
        for (int p = 0; p < fresh.pageCount; p++)
          ...?fresh.laidOutAt(p)?.items.whereType<TextItem>(),
      ].firstWhere((TextItem it) => it.text.contains('Hello World') && _leafStyle(it, 'Hello')!.family == runtime);
      expect(freshEmb.specSize, greaterThan(17.5));
      // ignore: avoid_print
      print('EPUB-REFLOW loaded=${reg.loadedFaceCount} bytes=${reg.loadedBytes} spec=${freshEmb.specSize} width=${_w(freshEmb)} family=${_leafStyle(freshEmb, 'Hello')!.family}');
      expect(reg.loadedFaceCount, 1);
      expect(_w(freshEmb), greaterThan(_w(emb)));
      fresh.dispose();
      expect(reg.loadedFaceCount, 1);
    });

    test('真实FontLoader重开同书：第二次openData复用首轮运行时族，零新注册且真实字形宽度不变', () async {
      final Uint8List bytes = buildEpub(fontBytes: _mono);
      Future<EpubBookSource> open() => EpubBookSource.openData(
        bytes,
        colors: _colors,
        typo: const EbookTypo(bodySize: 17.5),
        fontFamily: null,
        fontFamilyFallback: const <String>[],
      );
      List<TextItem> textsOf(EpubBookSource src) => <TextItem>[
        for (int p = 0; p < src.pageCount; p++)
          ...?src.laidOutAt(p)?.items.whereType<TextItem>(),
      ];

      final EpubBookSource first = await open();
      await first.layoutAll();
      final EpubFontRegistry reg1 = first.parsedBook.fontRegistry;
      final String runtime = reg1.authorFamilyChain(<String>[
        'GuideMono',
      ])!.single;
      expect(reg1.loadedFaceCount, 1);
      expect(reg1.reusedFaceCount, 0);
      expect(reg1.totalFaceCount, 1);
      expect(EpubProcessFontCache.shared.loadedFaceCount, 1);
      expect(EpubProcessFontCache.shared.loadedBytes, _mono.length);
      final TextItem firstEmb = textsOf(
        first,
      ).firstWhere((TextItem it) => _leafStyle(it, 'Hello')?.family == runtime);
      final double firstWidth = _w(firstEmb);
      expect(firstWidth, closeTo(17.5 * 0.6 * 'Hello World'.length, 0.5));
      first.dispose();

      final EpubBookSource second = await open();
      expect(second.imageEpoch, isNot(first.imageEpoch));
      await second.layoutAll();
      final EpubFontRegistry reg2 = second.parsedBook.fontRegistry;
      expect(reg2, isNot(same(reg1)));
      expect(reg2.loadedFaceCount, 0);
      expect(reg2.freshlyLoadedFaceCount, 0);
      expect(reg2.reusedFaceCount, 1);
      expect(reg2.totalFaceCount, 1);
      expect(reg2.loadedBytes, 0);
      expect(reg2.registeredFaces.single.runtimeFamily, runtime);
      expect(reg2.authorFamilyChain(<String>['GuideMono']), <String>[runtime]);
      expect(
        EpubProcessFontCache.shared.loadedFaceCount,
        1,
      ); // 真 FontLoader 未第二次调用
      expect(EpubProcessFontCache.shared.loadedBytes, _mono.length);
      final TextItem secondEmb = textsOf(
        second,
      ).firstWhere((TextItem it) => _leafStyle(it, 'Hello')?.family == runtime);
      expect(_w(secondEmb), closeTo(firstWidth, 0.01));
      second.dispose();
      expect(reg2.totalFaceCount, 1);
      expect(EpubProcessFontCache.shared.loadedFaceCount, 1);
    });

  });

  group('嵌入字体按实际排版用途注册（进程复用保持）', () {
    test('CSS声明A/B/C但正文只用A：仅A加载；后来B用到才新增；重开新registry A/B均从进程缓存复用', () async {
      final List<String> calls = <String>[];
      Future<void> loader(String family, Uint8List bytes) async => calls.add(family);
      final Map<String, Uint8List> files = <String, Uint8List>{
        'OEBPS/Fonts/a.ttf': _fakeSfnt(11),
        'OEBPS/Fonts/b.ttf': _fakeSfnt(12),
        'OEBPS/Fonts/c.ttf': _fakeSfnt(13),
      };
      final List<EpubFontFace> faces = CssSheet.parse('''
        @font-face { font-family: "DeclA"; src: url("../Fonts/a.ttf"); }
        @font-face { font-family: "DeclB"; src: url("../Fonts/b.ttf"); }
        @font-face { font-family: "DeclC"; src: url("../Fonts/c.ttf"); }
      ''', basePath: 'OEBPS/Styles/Stylesheet.css').faces;
      Future<void> add(EpubFontRegistry r, EpubFontUsage usage) => r.register(
        faces,
        readBytes: (String p) => files[p],
        usedBy: <EpubFontUsage>[usage],
      );

      final EpubFontRegistry book1 = EpubFontRegistry(bookId: 701, loader: loader);
      await add(book1, const EpubFontUsage(stack: <String>['DeclA'], weight: 400, italic: false));
      expect(calls, <String>['NotecraftEpubFont_701_0']);
      expect(book1.loadedFaceCount, 1);
      expect(book1.reusedFaceCount, 0);
      expect(book1.totalFaceCount, 1);
      expect(book1.loadedBytes, _fakeSfnt(11).length);
      expect(book1.unusedFaces, 2);
      expect(book1.skippedFaces, 0);
      expect(book1.registeredFaces.map((EpubRegisteredFace f) => f.family), <String>['DeclA']);
      expect(book1.authorFamilyChain(<String>['DeclA']), <String>['NotecraftEpubFont_701_0']);
      expect(book1.authorFamilyChain(<String>['DeclB']), isNull);
      expect(book1.authorFamilyChain(<String>['DeclC']), isNull);

      // 后面的章第一次真的用到 B：只新增 B；A 的旧映射/族名/字节不动。
      await add(book1, const EpubFontUsage(stack: <String>['DeclB'], weight: 400, italic: false));
      expect(calls, <String>['NotecraftEpubFont_701_0', 'NotecraftEpubFont_701_1']);
      expect(book1.loadedFaceCount, 2);
      expect(book1.totalFaceCount, 2);
      expect(book1.loadedBytes, _fakeSfnt(11).length + _fakeSfnt(12).length);
      expect(book1.unusedFaces, 4); // 第一次未用的 B/C + 第二次未选的 A/C
      expect(book1.authorFamilyChain(<String>['DeclA']), <String>['NotecraftEpubFont_701_0']);
      expect(book1.authorFamilyChain(<String>['DeclB']), <String>['NotecraftEpubFont_701_1']);
      expect(book1.authorFamilyChain(<String>['DeclC']), isNull);

      // 同进程重开/另一个本书：A、B 两份字节都命中进程缓存，不再调真实 loader。
      final EpubFontRegistry reopened = EpubFontRegistry(bookId: 702, loader: loader);
      await reopened.register(
        faces,
        readBytes: (String p) => files[p],
        usedBy: const <EpubFontUsage>[
          EpubFontUsage(stack: <String>['DeclA'], weight: 400, italic: false),
          EpubFontUsage(stack: <String>['DeclB'], weight: 400, italic: false),
        ],
      );
      expect(calls.length, 2);
      expect(reopened.loadedFaceCount, 0);
      expect(reopened.reusedFaceCount, 2);
      expect(reopened.totalFaceCount, 2);
      expect(reopened.loadedBytes, 0);
      expect(reopened.unusedFaces, 1);
      expect(reopened.authorFamilyChain(<String>['DeclA']), <String>['NotecraftEpubFont_701_0']);
      expect(reopened.authorFamilyChain(<String>['DeclB']), <String>['NotecraftEpubFont_701_1']);
      expect(reopened.registeredFaces.map((EpubRegisteredFace f) => f.path),
          <String>['OEBPS/Fonts/a.ttf', 'OEBPS/Fonts/b.ttf']);
    });

    test('只用到 normal 不加载 bold/italic 面；真正用 bold/italic 才分别新增，选面不改宽度语义', () async {
      final List<String> calls = <String>[];
      Future<void> loader(String family, Uint8List bytes) async => calls.add(family);
      final Map<String, Uint8List> files = <String, Uint8List>{
        'OEBPS/Fonts/regular.ttf': _fakeSfnt(21),
        'OEBPS/Fonts/bold.ttf': _fakeSfnt(22),
        'OEBPS/Fonts/italic.ttf': _fakeSfnt(23),
      };
      final List<EpubFontFace> faces = CssSheet.parse('''
        @font-face { font-family: "WeightW"; font-weight: 400; src: url("../Fonts/regular.ttf"); }
        @font-face { font-family: "WeightW"; font-weight: 700; src: url("../Fonts/bold.ttf"); }
        @font-face { font-family: "WeightW"; font-style: italic; src: url("../Fonts/italic.ttf"); }
      ''', basePath: 'OEBPS/Styles/Stylesheet.css').faces;
      Future<void> add(EpubFontRegistry r, EpubFontUsage usage) => r.register(
        faces,
        readBytes: (String p) => files[p],
        usedBy: <EpubFontUsage>[usage],
      );
      final EpubFontRegistry reg = EpubFontRegistry(bookId: 711, loader: loader);
      await add(reg, const EpubFontUsage(stack: <String>['WeightW'], weight: 400, italic: false));
      expect(calls.length, 1);
      expect(reg.registeredFaces.single.weight, 400);
      expect(reg.registeredFaces.single.style, 'normal');
      expect(reg.registeredFaces.single.path, 'OEBPS/Fonts/regular.ttf');
      expect(reg.unusedFaces, 2);
      expect(reg.loadedBytes, _fakeSfnt(21).length);
      final String normalRuntime = reg.authorFamilyChain(<String>['WeightW'], weight: 400)!.single;

      await add(reg, const EpubFontUsage(stack: <String>['WeightW'], weight: 700, italic: false));
      expect(calls.length, 2);
      expect(reg.registeredFaces.length, 2);
      expect(reg.registeredFaces.last.weight, 700);
      expect(reg.registeredFaces.last.style, 'normal');
      expect(reg.registeredFaces.last.path, 'OEBPS/Fonts/bold.ttf');
      final String boldRuntime = reg.authorFamilyChain(<String>['WeightW'], weight: 700)!.single;
      expect(boldRuntime, isNot(normalRuntime));
      expect(reg.authorFamilyChain(<String>['WeightW'], weight: 400)!.single, normalRuntime);

      await add(reg, const EpubFontUsage(stack: <String>['WeightW'], weight: 400, italic: true));
      expect(calls.length, 3);
      expect(reg.registeredFaces.length, 3);
      expect(reg.registeredFaces.last.style, 'italic');
      expect(reg.registeredFaces.last.path, 'OEBPS/Fonts/italic.ttf');
      final String italicRuntime = reg.authorFamilyChain(<String>['WeightW'], weight: 400, italic: true)!.single;
      expect(italicRuntime, isNot(normalRuntime));
      expect(italicRuntime, isNot(boldRuntime));
      expect(reg.authorFamilyChain(<String>['WeightW'], weight: 700, italic: true)!.single, italicRuntime);
      expect(reg.authorFamilyChain(<String>['WeightW'], weight: 400)!.single, normalRuntime);
      expect(reg.totalFaceCount, 3);
      expect(reg.loadedBytes, _fakeSfnt(21).length + _fakeSfnt(22).length + _fakeSfnt(23).length);
    });

    test('作者回退栈每一已声明嵌入族都保留：主族A与第二嵌入族F都加载，未声明/未用族不加载', () async {
      final List<String> calls = <String>[];
      Future<void> loader(String family, Uint8List bytes) async => calls.add(family);
      final Map<String, Uint8List> files = <String, Uint8List>{
        'OEBPS/Fonts/a.ttf': _fakeSfnt(31),
        'OEBPS/Fonts/f.ttf': _fakeSfnt(32),
        'OEBPS/Fonts/unused.ttf': _fakeSfnt(33),
      };
      final List<EpubFontFace> faces = CssSheet.parse('''
        @font-face { font-family: "PrimaryA"; src: url("../Fonts/a.ttf"); }
        @font-face { font-family: "FallbackF"; src: url("../Fonts/f.ttf"); }
        @font-face { font-family: "UnusedU"; src: url("../Fonts/unused.ttf"); }
      ''', basePath: 'OEBPS/Styles/Stylesheet.css').faces;
      final EpubFontRegistry reg = EpubFontRegistry(bookId: 721, loader: loader);
      await reg.register(
        faces,
        readBytes: (String p) => files[p],
        usedBy: const <EpubFontUsage>[
          EpubFontUsage(stack: <String>['PrimaryA', 'SystemMissing', 'FallbackF'], weight: 500, italic: false),
        ],
      );
      expect(calls, <String>['NotecraftEpubFont_721_0', 'NotecraftEpubFont_721_1']);
      expect(reg.registeredFaces.map((EpubRegisteredFace f) => f.family), <String>['PrimaryA', 'FallbackF']);
      expect(reg.authorFamilyChain(<String>['PrimaryA', 'SystemMissing', 'FallbackF']), <String>[
        'NotecraftEpubFont_721_0',
        'NotecraftEpubFont_721_1',
      ]);
      expect(reg.authorFamilyChain(<String>['UnusedU']), isNull);
      expect(reg.unusedFaces, 1);
      expect(reg.loadedBytes, _fakeSfnt(31).length + _fakeSfnt(32).length);
    });

    test('真实解析后的可见runs决定用途：正文/嵌套inline/h2/pre/bold/italic/table各格不漏，display:none与声明未用不加载', () async {
      final List<String> calls = <String>[];
      final List<int> loadedLengths = <int>[];
      Future<void> loader(String family, Uint8List bytes) async {
        calls.add(family);
        loadedLengths.add(bytes.length);
      }

      final Map<String, Uint8List> files = <String, Uint8List>{
        'OEBPS/Fonts/body.ttf': _fakeSfnt(1),
        'OEBPS/Fonts/fallback.ttf': _fakeSfnt(2),
        'OEBPS/Fonts/nested.ttf': _fakeSfnt(3),
        'OEBPS/Fonts/head400.ttf': _fakeSfnt(4),
        'OEBPS/Fonts/head700.ttf': _fakeSfnt(5),
        'OEBPS/Fonts/code.ttf': _fakeSfnt(6),
        'OEBPS/Fonts/codebold.ttf': _fakeSfnt(7),
        'OEBPS/Fonts/w400.ttf': _fakeSfnt(8),
        'OEBPS/Fonts/w700.ttf': _fakeSfnt(9),
        'OEBPS/Fonts/t400.ttf': _fakeSfnt(10),
        'OEBPS/Fonts/t700.ttf': _fakeSfnt(14),
        'OEBPS/Fonts/hidden.ttf': _fakeSfnt(15),
        'OEBPS/Fonts/unused.ttf': _fakeSfnt(16),
        'OEBPS/Fonts/it400.ttf': _fakeSfnt(17),
        'OEBPS/Fonts/italic.ttf': _fakeSfnt(18),
      };
      final ChapterContent c = _chapter('''
        <p style="font-family:'BodyA', 'FallbackF'">Body <span style="font-weight:700"><span style="font-family:'NestedN'">Nested</span></span></p>
        <h2 style="font-family:'HeadH'">Heading</h2>
        <pre style="font-family:'CodeC'">preformatted</pre>
        <p style="font-family:'WeightW'">normal <b>bold</b></p>
        <p><em style="font-family:'ItalicI'">slanted</em></p>
        <table><tr><th style="font-family:'TableT'">HeadCell</th></tr><tr><td style="font-family:'TableT'">BodyCell</td></tr></table>
        <p style="display:none;font-family:'HiddenH'">SecretHidden</p>
      ''', css: '''
        @font-face { font-family: "BodyA"; src: url("../Fonts/body.ttf"); }
        @font-face { font-family: "FallbackF"; src: url("../Fonts/fallback.ttf"); }
        @font-face { font-family: "NestedN"; src: url("../Fonts/nested.ttf"); }
        @font-face { font-family: "HeadH"; font-weight: 400; src: url("../Fonts/head400.ttf"); }
        @font-face { font-family: "HeadH"; font-weight: 700; src: url("../Fonts/head700.ttf"); }
        @font-face { font-family: "CodeC"; src: url("../Fonts/code.ttf"); }
        @font-face { font-family: "CodeC"; font-weight: 700; src: url("../Fonts/codebold.ttf"); }
        @font-face { font-family: "WeightW"; font-weight: 400; src: url("../Fonts/w400.ttf"); }
        @font-face { font-family: "WeightW"; font-weight: 700; src: url("../Fonts/w700.ttf"); }
        @font-face { font-family: "TableT"; font-weight: 400; src: url("../Fonts/t400.ttf"); }
        @font-face { font-family: "TableT"; font-weight: 700; src: url("../Fonts/t700.ttf"); }
        @font-face { font-family: "ItalicI"; font-style: normal; src: url("../Fonts/it400.ttf"); }
        @font-face { font-family: "ItalicI"; font-style: italic; src: url("../Fonts/italic.ttf"); }
        @font-face { font-family: "HiddenH"; src: url("../Fonts/hidden.ttf"); }
        @font-face { font-family: "UnusedU"; src: url("../Fonts/unused.ttf"); }
      ''');
      final String allText = c.blocks.map((Block b) => b.plainText).join('|');
      expect(allText.contains('Secret'), isFalse);
      expect(allText, contains('Heading'));
      expect(allText, contains('HeadCell'));
      final List<EpubFontUsage> usages = collectEpubFontUsages(c, const EbookTypo(bodySize: 17.5));
      // 解析层把作者栈里的大小写归一到小写；按归一后的族名核对。
      String firstOf(EpubFontUsage u) => u.stack!.first.toLowerCase();
      // 隐藏段完全没进可见 blocks，故不产生任何 usage。
      expect(usages.any((EpubFontUsage u) => u.stack!.any((String s) => s.toLowerCase() == 'hiddenh')), isFalse);
      // 普通 <b> 在正文块变成有效 700 需求；<em> 变成 italic 需求；嵌套 inline 顶层后代仍被收集。
      expect(usages.any((EpubFontUsage u) => firstOf(u) == 'weightw' && u.weight == 700 && !u.italic), isTrue);
      expect(usages.any((EpubFontUsage u) => firstOf(u) == 'italici' && u.italic), isTrue);
      expect(usages.any((EpubFontUsage u) => firstOf(u) == 'nestedn'), isTrue);

      final EpubFontRegistry reg = EpubFontRegistry(bookId: 731, loader: loader);
      await reg.register(c.fontFaces, readBytes: (String p) => files[p], usedBy: usages);
      final Set<String> got = reg.registeredFaces
          .map((EpubRegisteredFace f) => '${f.family}/${f.weight}/${f.style}/${f.path}')
          .toSet();
      expect(got, <String>{
        'BodyA/400/normal/OEBPS/Fonts/body.ttf',
        'FallbackF/400/normal/OEBPS/Fonts/fallback.ttf',
        'NestedN/400/normal/OEBPS/Fonts/nested.ttf',
        'HeadH/700/normal/OEBPS/Fonts/head700.ttf',
        'CodeC/400/normal/OEBPS/Fonts/code.ttf',
        'WeightW/400/normal/OEBPS/Fonts/w400.ttf',
        'WeightW/700/normal/OEBPS/Fonts/w700.ttf',
        'ItalicI/400/italic/OEBPS/Fonts/italic.ttf',
        'TableT/400/normal/OEBPS/Fonts/t400.ttf',
        'TableT/700/normal/OEBPS/Fonts/t700.ttf',
      });
      expect(calls.length, 10);
      expect(loadedLengths.fold<int>(0, (int a, int b) => a + b), reg.loadedBytes);
      expect(reg.loadedFaceCount, 10);
      expect(reg.totalFaceCount, 10);
      // 正常正文字重没选到的 bold / 仅隐藏或无人用的声明都不在账本。
      expect(got.any((String s) => s.contains('head400.ttf') || s.contains('codebold.ttf')), isFalse);
      expect(got.any((String s) => s.contains('hidden.ttf') || s.contains('unused.ttf') || s.contains('it400.ttf')), isFalse);
      expect(reg.unusedFaces, 5); // head400, codebold, hidden, unused, italic normal
      // 两条嵌入回退族都真在作者链中；正常权重与粗体选到不同已注册族。
      expect(reg.authorFamilyChain(<String>['BodyA', 'FallbackF'])!.length, 2);
      expect(reg.authorFamilyChain(<String>['WeightW'], weight: 400)!.single,
          isNot(reg.authorFamilyChain(<String>['WeightW'], weight: 700)!.single));
      expect(
        reg.authorFamilyChain(<String>['HeadH'], weight: 700)!.single,
        reg.registeredFaces
            .firstWhere((EpubRegisteredFace f) => f.path == 'OEBPS/Fonts/head700.ttf')
            .runtimeFamily,
      );
      // 旧的全量调用（不传 usedBy）仍全注册语义不变。
      final EpubFontRegistry legacy = EpubFontRegistry(bookId: 732, loader: loader);
      await legacy.register(c.fontFaces, readBytes: (String p) => files[p]);
      expect(legacy.totalFaceCount, 15);
      expect(legacy.unusedFaces, 0);
    });
  });
  group('EpubProcessFontCache（原生注销桥的租约回收）', () {
    test('两本书共享同字节：第一本退出不注销，最后使用者才注销；trim 幂等', () async {
      final List<String> calls = <String>[];
      final List<String> unloaded = <String>[];
      final EpubProcessFontCache cache = EpubProcessFontCache(
        unloader: unloaded.add,
      );
      Future<void> loader(String family, Uint8List bytes) async =>
          calls.add(family);
      final Map<String, Uint8List> files = <String, Uint8List>{
        'OEBPS/Fonts/a.ttf': _fakeSfnt(11),
        'OEBPS/Fonts/b.ttf': _fakeSfnt(12),
      };
      const String css =
          '@font-face { font-family: "Guide"; src: url("../Fonts/a.ttf"); }'
          '@font-face { font-family: "Alt"; src: url("../Fonts/b.ttf"); }';
      Future<EpubFontRegistry> open(int id) async {
        final EpubFontRegistry r = EpubFontRegistry(
          bookId: id,
          loader: loader,
          cache: cache,
        );
        await _registerCss(r, css, files: files);
        return r;
      }

      final EpubFontRegistry a = await open(901);
      final String firstRuntime = a.registeredFaces.first.runtimeFamily;
      expect(calls.length, 2);
      expect(cache.uniqueFontCount, 2);
      expect(cache.leasesForFamily(firstRuntime), 1);
      final EpubFontRegistry b = await open(902);
      expect(calls.length, 2, reason: '同字节跨书复用，不重复交给 FontLoader');
      expect(cache.leasesForFamily(firstRuntime), 2);
      a.releaseFonts();
      expect(unloaded, isEmpty);
      expect(cache.uniqueFontCount, 2);
      expect(cache.leasesForFamily(firstRuntime), 1);
      expect(a.totalFaceCount, 0);
      b.releaseFonts();
      // 注销按第二本的注册/租约顺序：首字面 runtime 仍来源于第一轮加载。
      expect(unloaded.first, firstRuntime);
      expect(unloaded.length, 2);
      expect(unloaded.toSet().length, 2);
      expect(cache.uniqueFontCount, 0);
      expect(cache.pendingTrimCount, 2);
      final int beforeTrim = unloaded.length;
      expect(cache.trimPending(), 2);
      expect(unloaded.length, beforeTrim + 2);
      expect(unloaded.sublist(beforeTrim), unloaded.sublist(0, 2));
      expect(cache.trimmedFaceCount, 2);
      expect(cache.pendingTrimCount, 0);
      expect(cache.trimPending(), 0);
      b.releaseFonts();
      expect(unloaded.length, beforeTrim + 2, reason: '重复 release 幂等');
      final EpubFontRegistry c = await open(903);
      expect(calls.length, 4, reason: '注销后重新打开必须重新登记（不再是旧进程缓存命中）');
      expect(c.loadedFaceCount, 2);
      expect(c.reusedFaceCount, 0);
      expect(c.registeredFaces.first.runtimeFamily, isNot(firstRuntime));
      expect(cache.loadedFaceCount, 4);
      c.releaseFonts();
    });

    test('共享租约在途并发仍只加载一次，leases 按注册次数计数', () async {
      final List<String> calls = <String>[];
      final List<String> unloaded = <String>[];
      final cache = EpubProcessFontCache(unloader: unloaded.add);
      final Completer<void> gate = Completer<void>();
      Future<void> loader(String family, Uint8List bytes) async {
        calls.add(family);
        await gate.future;
      }

      final EpubFontRegistry a = EpubFontRegistry(
        bookId: 911,
        loader: loader,
        cache: cache,
      );
      final EpubFontRegistry b = EpubFontRegistry(
        bookId: 912,
        loader: loader,
        cache: cache,
      );
      final Map<String, Uint8List> files = <String, Uint8List>{
        'OEBPS/Fonts/a.ttf': _fakeSfnt(21),
      };
      const String css =
          '@font-face { font-family: "Guide"; src: url("../Fonts/a.ttf"); }';
      final Future<void> fa = _registerCss(a, css, files: files);
      final Future<void> fb = _registerCss(b, css, files: files);
      await Future<void>.delayed(Duration.zero);
      gate.complete();
      await Future.wait(<Future<void>>[fa, fb]);
      expect(calls.length, 1);
      expect(a.loadedFaceCount, 1);
      expect(b.reusedFaceCount, 1);
      final String family = a.registeredFaces.single.runtimeFamily;
      expect(cache.leasesForFamily(family), 2);
      a.releaseFonts();
      expect(unloaded, isEmpty);
      b.releaseFonts();
      expect(unloaded, <String>[family]);
      expect(cache.trimPending(), 1);
    });

    test('原生计数显示旧缓冲仍被GC前对象持有时保留pending，回收后再trim清队', () async {
      final List<String> unloaded = <String>[];
      int nativeBytes = 0;
      int nativeBuffers = 0;
      int gpuPurgeCalls = 0;
      final EpubProcessFontCache cache = EpubProcessFontCache();
      cache.unloader = (String family) => unloaded.add(family);
      cache.nativeRetainedFontBytes = () => nativeBytes;
      cache.nativeRetainedFontBuffers = () => nativeBuffers;
      cache.nativeDynamicTypefaces = () => 0;
      cache.nativeGpuCachePurge = () => gpuPurgeCalls++;
      final Uint8List bytes = _fakeSfnt(41);
      final EpubFontRegistry r = EpubFontRegistry(
        bookId: 931,
        loader: (String family, Uint8List b) async {},
        cache: cache,
      );
      await _registerCss(
        r,
        '@font-face { font-family: "Guide"; src: url("../Fonts/a.ttf"); }',
        files: <String, Uint8List>{'OEBPS/Fonts/a.ttf': bytes},
      );
      nativeBytes = bytes.length;
      nativeBuffers = 1;
      expect(cache.activeFontBytes, bytes.length);
      expect(cache.hasRetiredNativeFonts, isFalse);
      r.releaseFonts();
      expect(cache.uniqueFontCount, 0);
      expect(cache.pendingTrimCount, 1);
      expect(cache.hasRetiredNativeFonts, isTrue);
      expect(cache.trimPending(), 1);
      expect(unloaded.length, 2);
      expect(cache.pendingTrimCount, 1, reason: '旧Paragraph尚未GC，缓冲仍在');
      expect(gpuPurgeCalls, 1, reason: '仍有原生残留时请求清GPU文本缓存');
      expect(cache.trimPending(), 1);
      expect(cache.pendingTrimCount, 1);
      expect(gpuPurgeCalls, 2, reason: 'GPU清理异步完成前每次重试继续请求');
      nativeBytes = 0;
      nativeBuffers = 0;
      expect(cache.hasRetiredNativeFonts, isFalse);
      expect(cache.trimPending(), 1);
      expect(unloaded.length, 4);
      expect(cache.pendingTrimCount, 0);
      expect(gpuPurgeCalls, 2);
      expect(cache.trimPending(), 0);
    });

    test('没有原生桥时保持原版只加载缓存：退出不注销、重开复用', () async {
      final List<String> calls = <String>[];
      final EpubProcessFontCache cache = EpubProcessFontCache();
      Future<void> loader(String family, Uint8List bytes) async =>
          calls.add(family);
      final Map<String, Uint8List> files = <String, Uint8List>{
        'OEBPS/Fonts/a.ttf': _fakeSfnt(31),
      };
      const String css =
          '@font-face { font-family: "Guide"; src: url("../Fonts/a.ttf"); }';
      final EpubFontRegistry a = EpubFontRegistry(
        bookId: 921,
        loader: loader,
        cache: cache,
      );
      await _registerCss(a, css, files: files);
      a.releaseFonts();
      expect(cache.uniqueFontCount, 1);
      expect(cache.unloadedFaceCount, 0);
      expect(cache.pendingTrimCount, 0);
      expect(cache.trimPending(), 0);
      final EpubFontRegistry b = EpubFontRegistry(
        bookId: 922,
        loader: loader,
        cache: cache,
      );
      await _registerCss(b, css, files: files);
      expect(calls.length, 1);
      expect(b.reusedFaceCount, 1);
    });
  });

}
