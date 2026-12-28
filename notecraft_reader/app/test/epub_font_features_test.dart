// CSS per-run font-kerning and font-variant-ligatures map to native OpenType
// font features without changing text, character offsets, or image runs.
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_css.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

Future<ChapterLayout> _layout(String body, String css) async => layoutChapter(
  content: parseChapterHtml(
    '<html><head><style>$css</style></head><body>$body</body></html>',
    basePath: 'OEBPS/text/features.xhtml',
    resolveHref: resolveHref,
  ),
  paper: PageSize.a4,
  typo: EbookTypo.forLanguage('en'),
  colors: _colors,
  imageLoader: (String p) async => null,
);

List<TextItem> _items(ChapterLayout l) => <TextItem>[
  for (final LaidOutPage p in l.pages)
    for (final PageItem it in p.items)
      if (it is TextItem) it,
];

TextSpan? _spanWith(TextSpan root, String needle) {
  if ((root.text ?? '').contains(needle)) return root;
  for (final InlineSpan child in root.children ?? const <InlineSpan>[]) {
    if (child is TextSpan) {
      final TextSpan? found = _spanWith(child, needle);
      if (found != null) return found;
    }
  }
  return null;
}

int? _value(List<ui.FontFeature>? fs, String tag) {
  if (fs == null) return null;
  for (final ui.FontFeature f in fs) {
    if (f.feature == tag) return f.value;
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('解析 font-kerning / font-variant-ligatures，并经过层叠与 isEmpty', () {
    for (final String v in <String>['auto', 'normal', 'none']) {
      expect(CssSheet.parseInline('font-kerning:$v').fontKerning, v);
    }
    expect(CssSheet.parseInline('font-kerning:on').fontKerning, isNull);
    expect(
      CssSheet.parseInline('font-variant-ligatures:none').fontVariantLigatures,
      'none',
    );
    expect(
      CssSheet.parseInline(
        'font-variant-ligatures:no-common-ligatures no-contextual',
      ).fontVariantLigatures,
      'no-common-ligatures no-contextual',
    );
    expect(
      CssSheet.parseInline('font-variant-ligatures:no-common-ligatures bogus')
          .fontVariantLigatures,
      isNull,
    );
    expect(
      CssSheet.parseInline('font-variant-ligatures:none normal')
          .fontVariantLigatures,
      isNull,
    );
    const CssDecl none = CssDecl(
      fontKerning: 'none',
      fontVariantLigatures: 'none',
    );
    expect(none.isEmpty, isFalse);
    const CssDecl auto = CssDecl(
      fontKerning: 'auto',
      fontVariantLigatures: 'normal',
    );
    expect(auto.overriddenBy(none).fontKerning, 'none');
    expect(none.overriddenBy(auto).fontVariantLigatures, 'normal');
  });

  test(
    '原生 TextStyle.fontFeatures：关kerning/连字只影响对应span，恢复normal/auto清掉',
    () async {
      final ChapterLayout l = await _layout(
        '<p>AVATAR <span class="tight">AVATAR</span> '
            '<span class="auto">AVATAR</span> <span class="ctx">office</span></p>',
        'p{font-kerning:normal;font-variant-ligatures:no-common-ligatures}'
            '.tight{font-kerning:none;font-variant-ligatures:none}'
            '.auto{font-kerning:auto;font-variant-ligatures:normal}'
            '.ctx{font-variant-ligatures:no-contextual}',
      );
      final TextItem it = _items(l).single;
      expect(it.text, 'AVATAR AVATAR AVATAR office');
      expect(it.text.length, 'AVATAR AVATAR AVATAR office'.length);
      expect(it.runs.length, greaterThanOrEqualTo(6), reason: '不同特性不能合并成同一run');
      final TextSpan root = it.painter.text! as TextSpan;
      final TextStyle inherited =
          _spanWith(root, 'AVATAR ')!.style ??
          _spanWith(root, 'AVATAR')!.style!;
      expect(_value(inherited.fontFeatures, 'kern'), 1);
      expect(_value(inherited.fontFeatures, 'liga'), 0);
      expect(_value(inherited.fontFeatures, 'clig'), 0);

      // Three AVATAR runs: pick by traversal order in TextSpan children.
      final List<TextStyle> avatarStyles = <TextStyle>[];
      void visit(TextSpan s) {
        if ((s.text ?? '').contains('AVATAR')) {
          if (s.style != null) avatarStyles.add(s.style!);
        }
        for (final InlineSpan c in s.children ?? const <InlineSpan>[]) {
          if (c is TextSpan) visit(c);
        }
      }

      visit(root);
      expect(avatarStyles.length, 3);
      expect(_value(avatarStyles[0].fontFeatures, 'kern'), 1);
      expect(_value(avatarStyles[0].fontFeatures, 'liga'), 0);
      expect(_value(avatarStyles[1].fontFeatures, 'kern'), 0);
      for (final String tag in <String>[
        'liga',
        'clig',
        'dlig',
        'hlig',
        'calt',
      ]) {
        expect(
          _value(avatarStyles[1].fontFeatures, tag),
          0,
          reason: 'none关掉$tag',
        );
      }
      expect(
        _value(avatarStyles[2].fontFeatures, 'kern'),
        isNull,
        reason: 'auto回退引擎自动字偶距',
      );
      expect(_value(avatarStyles[2].fontFeatures, 'liga'), isNull);
      for (final String tag in <String>[
        'liga',
        'clig',
        'dlig',
        'hlig',
        'calt',
      ]) {
        expect(
          _value(avatarStyles[2].fontFeatures, tag),
          isNull,
          reason: 'normal复位不继承父none',
        );
      }
      final TextStyle ctxStyle = _spanWith(root, 'office')!.style!;
      expect(_value(ctxStyle.fontFeatures, 'calt'), 0);
      expect(
        _value(ctxStyle.fontFeatures, 'liga'),
        isNull,
        reason: '子属性声明no-contextual覆盖父的整个连字列表，不是逐tag相加',
      );
    },
  );

  test(
    'font-feature-settings：任意四字符OpenType标签/数值到达原生样式，覆盖高层同名tag且normal复位',
    () async {
      expect(
        CssSheet.parseInline(
          'font-feature-settings:"smcp" on, \'dlig\' 0, "kern" 1',
        ).fontFeatureSettings,
        'smcp 1, dlig 0, kern 1',
      );
      expect(
        CssSheet.parseInline('font-feature-settings:"ss01"')
            .fontFeatureSettings,
        'ss01 1',
      );
      expect(
        CssSheet.parseInline('font-feature-settings:normal')
            .fontFeatureSettings,
        'normal',
      );
      for (final String bad in <String>[
        '"abc" 1',
        '"toolong" 0',
        '"ss01" nope',
        '"ss01" 1,',
        'ss01 1',
        '"ss01" 1 off',
      ]) {
        expect(
          CssSheet.parseInline('font-feature-settings:$bad')
              .fontFeatureSettings,
          isNull,
          reason: bad,
        );
      }
      const CssDecl declLow = CssDecl(fontFeatureSettings: 'smcp 1');
      expect(declLow.isEmpty, isFalse);
      expect(
        const CssDecl(fontKerning: 'none')
            .overriddenBy(declLow)
            .fontFeatureSettings,
        'smcp 1',
      );
      final ChapterLayout l = await _layout(
        '<p>root <span class="low">custom</span> <span class="reset">plain</span></p>',
        'p{font-feature-settings:"smcp" on;font-kerning:none;font-variant-ligatures:none}'
            '.low{font-feature-settings:"liga" 1,"dlig" 2,"smcp" 3}'
            '.reset{font-feature-settings:normal}',
      );
      final TextItem it = _items(l).single;
      final TextSpan root = it.painter.text! as TextSpan;
      final TextStyle inherited = _spanWith(root, 'root')!.style!;
      expect(_value(inherited.fontFeatures, 'smcp'), 1);
      expect(_value(inherited.fontFeatures, 'liga'), 0);
      final TextStyle lowStyle = _spanWith(root, 'custom')!.style!;
      expect(
        _value(lowStyle.fontFeatures, 'liga'),
        1,
        reason: '低层font-feature-settings覆盖高层no-ligatures',
      );
      expect(_value(lowStyle.fontFeatures, 'dlig'), 2);
      expect(_value(lowStyle.fontFeatures, 'smcp'), 3);
      expect(
        _value(lowStyle.fontFeatures, 'kern'),
        0,
        reason: '未在低层重写的kern保持高层none',
      );
      expect(
        lowStyle.fontFeatures!
            .where((ui.FontFeature f) => f.feature == 'liga')
            .length,
        1,
      );
      final TextStyle reset = _spanWith(root, 'plain')!.style!;
      expect(
        _value(reset.fontFeatures, 'smcp'),
        isNull,
        reason: 'normal清掉font-feature-settings继承的smcp',
      );
      for (final String tag in <String>['liga', 'dlig']) {
        expect(
          _value(reset.fontFeatures, tag),
          0,
          reason: '独立的高层font-variant-ligatures:none仍继承并禁用$tag',
        );
      }
      expect(
        _value(reset.fontFeatures, 'kern'),
        0,
        reason: '独立属性font-kerning仍继承',
      );
      final TextRun run = it.runs.firstWhere((TextRun r) => r.text == 'custom');
      final TextRun sliced = run.slice(1, 4);
      expect(sliced.text, 'ust');
      expect(sliced.fontFeatureSettings, contains('liga 1'));
    },
  );

  test('copyWith / slice 保留 kerning 与连字声明；未声明时fontFeatures保持null', () async {
    const TextRun r = TextRun(
      'office',
      fontKerning: 'none',
      fontVariantLigatures: 'no-common-ligatures no-contextual',
    );
    final TextRun slice = r.slice(1, 4);
    expect(slice.text, 'ffi');
    expect(slice.fontKerning, 'none');
    expect(slice.fontVariantLigatures, 'no-common-ligatures no-contextual');
    final TextItem plain = _items(
      await _layout('<p>ordinary office text</p>', ''),
    ).single;
    final TextSpan plainRoot = plain.painter.text! as TextSpan;
    expect(plainRoot.children!.single, isA<TextSpan>());
    expect(
      (plainRoot.children!.single as TextSpan).style?.fontFeatures,
      isNull,
    );
  });
}
