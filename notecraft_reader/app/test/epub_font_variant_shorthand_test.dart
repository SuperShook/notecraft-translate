// CSS standard `font-variant` shorthand over already-supported axes:
// caps + numeric + ligatures combine in any order; any unsupported/invalid
// token rejects the whole declaration without partial application. A valid
// shorthand sets all supported fields (omitted axes -> normal sentinels).
// `normal` resets all three; `none` = ligatures none + caps/numeric normal.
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
    basePath: 'OEBPS/text/short.xhtml',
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

int? _v(List<ui.FontFeature>? fs, String tag) {
  if (fs == null) return null;
  for (final ui.FontFeature f in fs) {
    if (f.feature == tag) return f.value;
  }
  return null;
}

int _count(List<ui.FontFeature>? fs, String tag) =>
    fs == null ? 0 : fs.where((ui.FontFeature f) => f.feature == tag).length;

TextStyle _style(TextItem it, String token) =>
    _spanWith(it.painter.text! as TextSpan, token)!.style!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('font-variant shorthand: every supported caps keyword alone sets caps + numeric normal + ligatures normal', () {
    const List<String> caps = <String>[
      'small-caps',
      'all-small-caps',
      'petite-caps',
      'all-petite-caps',
      'unicase',
      'titling-caps',
    ];
    for (final String c in caps) {
      final CssDecl d = CssSheet.parseInline('font-variant:$c');
      expect(d.fontVariantCaps, c, reason: c);
      expect(d.fontVariantNumeric, 'normal', reason: c);
      expect(d.fontVariantLigatures, 'normal', reason: c);
      expect(d.isEmpty, isFalse);
    }
  });

  test('font-variant shorthand: every supported ligatures token alone maps canonically and resets other axes', () {
    const List<String> ligs = <String>[
      'common-ligatures',
      'no-common-ligatures',
      'discretionary-ligatures',
      'no-discretionary-ligatures',
      'historical-ligatures',
      'no-historical-ligatures',
      'contextual',
      'no-contextual',
    ];
    for (final String l in ligs) {
      final CssDecl d = CssSheet.parseInline('font-variant:$l');
      expect(d.fontVariantLigatures, l, reason: l);
      expect(d.fontVariantCaps, 'normal', reason: l);
      expect(d.fontVariantNumeric, 'normal', reason: l);
      expect(d.isEmpty, isFalse);
    }
    // Different ligature axes combine in any order; canonical preserves order.
    final CssDecl combo = CssSheet.parseInline(
        'font-variant:contextual no-discretionary-ligatures common-ligatures no-historical-ligatures');
    expect(combo.fontVariantLigatures,
        'contextual no-discretionary-ligatures common-ligatures no-historical-ligatures');
    expect(combo.fontVariantCaps, 'normal');
    expect(combo.fontVariantNumeric, 'normal');
    expect(CssSheet.parseInline('font-variant:no-common-ligatures no-contextual')
        .fontVariantLigatures, 'no-common-ligatures no-contextual');
  });

  test('font-variant shorthand: numeric tokens alone/multi any order reuse last-wins normalization + dedupe and reset other axes', () {
    const List<String> nums = <String>[
      'lining-nums',
      'oldstyle-nums',
      'proportional-nums',
      'tabular-nums',
      'diagonal-fractions',
      'stacked-fractions',
      'ordinal',
      'slashed-zero',
    ];
    for (final String n in nums) {
      final CssDecl d = CssSheet.parseInline('font-variant:$n');
      expect(d.fontVariantNumeric, n, reason: n);
      expect(d.fontVariantCaps, 'normal', reason: n);
      expect(d.fontVariantLigatures, 'normal', reason: n);
    }
    expect(CssSheet.parseInline('font-variant:ordinal tabular-nums slashed-zero')
            .fontVariantNumeric,
        'ordinal tabular-nums slashed-zero');
    // Numeric exclusive axes use existing last-value-wins normalization.
    expect(
        CssSheet.parseInline(
                'font-variant:lining-nums oldstyle-nums proportional-nums tabular-nums diagonal-fractions stacked-fractions ordinal')
            .fontVariantNumeric,
        'oldstyle-nums tabular-nums stacked-fractions ordinal');
    expect(CssSheet.parseInline('font-variant:ordinal ordinal slashed-zero ordinal')
            .fontVariantNumeric,
        'ordinal slashed-zero');
  });

  test('font-variant shorthand combines caps + numeric + ligatures in any order; canonical strings store each axis', () {
    final CssDecl a = CssSheet.parseInline(
        'font-variant:contextual oldstyle-nums no-common-ligatures small-caps ordinal');
    expect(a.fontVariantCaps, 'small-caps');
    expect(a.fontVariantNumeric, 'oldstyle-nums ordinal');
    expect(a.fontVariantLigatures, 'contextual no-common-ligatures');
    final CssDecl b = CssSheet.parseInline(
        'font-variant:ordinal small-caps contextual oldstyle-nums no-common-ligatures');
    expect(b.fontVariantCaps, 'small-caps');
    expect(b.fontVariantNumeric, 'ordinal oldstyle-nums',
        reason: 'independent numeric axes preserve surviving authored order as canonical string; same effective tags');
    expect(b.fontVariantLigatures, 'contextual no-common-ligatures');
    final CssDecl all = CssSheet.parseInline(
        'font-variant:NO-CONTEXTUAL ordinal small-caps no-discretionary-ligatures lining-nums oldstyle-nums no-historical-ligatures common-ligatures slashed-zero');
    expect(all.fontVariantCaps, 'small-caps');
    expect(all.fontVariantNumeric, 'ordinal oldstyle-nums slashed-zero');
    expect(all.fontVariantLigatures,
        'no-contextual no-discretionary-ligatures no-historical-ligatures common-ligatures');
    // Case-insensitive canonical keywords (parseInline lowercases).
    final CssDecl upper = CssSheet.parseInline(
        'font-variant:ALL-PETITE-CAPS TABULAR-NUMS CONTEXTUAL');
    expect(upper.fontVariantCaps, 'all-petite-caps');
    expect(upper.fontVariantNumeric, 'tabular-nums');
    expect(upper.fontVariantLigatures, 'contextual');
  });

  test('font-variant normal and none: sole reset shorthands set all supported fields; mixed with anything rejected', () {
    final CssDecl normal = CssSheet.parseInline('font-variant:normal');
    expect(normal.fontVariantCaps, 'normal');
    expect(normal.fontVariantNumeric, 'normal');
    expect(normal.fontVariantLigatures, 'normal');
    expect(normal.fontVariantCaps, isNotNull);
    expect(normal.fontVariantNumeric, isNotNull);
    expect(normal.fontVariantLigatures, isNotNull);
    final CssDecl none = CssSheet.parseInline('font-variant:none');
    expect(none.fontVariantCaps, 'normal');
    expect(none.fontVariantNumeric, 'normal');
    expect(none.fontVariantLigatures, 'none');
    expect(none.isEmpty, isFalse);
    for (final String bad in <String>[
      'normal small-caps',
      'small-caps normal',
      'normal ordinal',
      'none small-caps',
      'small-caps none',
      'none contextual',
      'normal none',
      'none normal',
    ]) {
      final CssDecl d = CssSheet.parseInline('font-variant:$bad');
      expect(d.fontVariantCaps, isNull, reason: bad);
      expect(d.fontVariantNumeric, isNull, reason: bad);
      expect(d.fontVariantLigatures, isNull, reason: bad);
      expect(d.isEmpty, isTrue, reason: bad);
    }
  });

  test('unsupported axes/tokens reject entire font-variant shorthand without partial caps/numeric/ligatures application', () {
    const List<String> unsupported = <String>[
      'historical-forms',
      'swash',
      'ornaments',
      'annotation',
      'stylistic',
      'styleset',
      'styleset(ss01)',
      'character-variant',
      'character-variant(cv01)',
      'east-asian-widths',
      'east-asian-variant',
      'east-asian-width',
      'ruby',
      'position',
      'super',
      'sub',
      'small-caps historical-forms',
      'ordinal swash',
      'no-common-ligatures ornaments',
      'small-caps tabular-nums annotation',
      'small-caps styleset(ss01) contextual ordinal',
      'petite-caps bogus contextual',
      'all-petite-caps historical-forms oldstyle-nums no-common-ligatures',
      'unicase ruby',
      'titling-caps east-asian-variant',
      'small-caps character-variant(cv02) ordinal discretionary-ligatures',
    ];
    for (final String s in unsupported) {
      final CssDecl d = CssSheet.parseInline('font-variant:$s');
      expect(d.fontVariantCaps, isNull, reason: s);
      expect(d.fontVariantNumeric, isNull, reason: s);
      expect(d.fontVariantLigatures, isNull, reason: s);
      expect(d.isEmpty, isTrue, reason: s);
    }
    // An invalid shorthand is ignored as a whole even beside valid fields:
    // prior longhands remain, unrelated properties still parse normally.
    final CssDecl kept = CssSheet.parseInline(
        'font-variant-caps:small-caps;font-variant-ligatures:no-common-ligatures;font-variant:oldstyle-nums historical-forms;color:red;font-weight:700');
    expect(kept.fontVariantCaps, 'small-caps');
    expect(kept.fontVariantLigatures, 'no-common-ligatures');
    expect(kept.fontVariantNumeric, isNull);
    expect(kept.colorArgb, 0xFFFF0000);
    expect(kept.fontWeight, 700);
    // Invalid shorthand first, later valid longhand still works.
    final CssDecl later = CssSheet.parseInline(
        'font-variant:swash small-caps;font-variant-numeric:tabular-nums');
    expect(later.fontVariantCaps, isNull);
    expect(later.fontVariantLigatures, isNull);
    expect(later.fontVariantNumeric, 'tabular-nums');
  });

  test('font-variant conflicts/duplicates invalid whole: caps at most one; ligature duplicate or opposing pair rejected; numeric conflicts last-wins', () {
    for (final String bad in <String>[
      'small-caps small-caps',
      'small-caps petite-caps',
      'all-small-caps unicase',
      'common-ligatures common-ligatures',
      'contextual contextual',
      'common-ligatures no-common-ligatures',
      'no-common-ligatures common-ligatures',
      'discretionary-ligatures no-discretionary-ligatures',
      'no-historical-ligatures historical-ligatures',
      'contextual no-contextual',
      'no-contextual contextual',
      'small-caps common-ligatures no-common-ligatures ordinal',
      'ordinary small-caps',
      'small-caps, ordinal',
    ]) {
      final CssDecl d = CssSheet.parseInline('font-variant:$bad');
      expect(d.fontVariantCaps, isNull, reason: bad);
      expect(d.fontVariantNumeric, isNull, reason: bad);
      expect(d.fontVariantLigatures, isNull, reason: bad);
      expect(d.isEmpty, isTrue, reason: bad);
    }
    // Numeric conflicts are not errors: existing last-wins applies per axis.
    final CssDecl numericConflict = CssSheet.parseInline(
        'font-variant:small-caps lining-nums oldstyle-nums proportional-nums tabular-nums stacked-fractions diagonal-fractions contextual ordinal');
    expect(numericConflict.fontVariantCaps, 'small-caps');
    expect(numericConflict.fontVariantLigatures, 'contextual');
    expect(numericConflict.fontVariantNumeric,
        'oldstyle-nums tabular-nums diagonal-fractions ordinal');
    // Invalid duplicate numeric token dedupes as longhand normalization.
    expect(CssSheet.parseInline('font-variant:ordinal ordinal slashed-zero ordinal')
            .fontVariantNumeric,
        'ordinal slashed-zero');
  });

  test('longhands stay independent; shorthand then later longhand overrides only that axis; later shorthand resets axes and wins earlier longhands; overriddenBy cascade sentinels', () {
    final CssDecl capsOnly = CssSheet.parseInline('font-variant-caps:small-caps');
    expect(capsOnly.fontVariantCaps, 'small-caps');
    expect(capsOnly.fontVariantNumeric, isNull);
    expect(capsOnly.fontVariantLigatures, isNull);
    final CssDecl numOnly = CssSheet.parseInline('font-variant-numeric:ordinal oldstyle-nums');
    expect(numOnly.fontVariantCaps, isNull);
    expect(numOnly.fontVariantNumeric, 'ordinal oldstyle-nums');
    expect(numOnly.fontVariantLigatures, isNull);
    final CssDecl ligOnly = CssSheet.parseInline('font-variant-ligatures:no-contextual common-ligatures');
    expect(ligOnly.fontVariantLigatures, 'no-contextual common-ligatures');
    expect(ligOnly.fontVariantCaps, isNull);
    expect(ligOnly.fontVariantNumeric, isNull);

    // Shorthand first then later longhand overrides only its axis.
    final CssDecl lateNum = CssSheet.parseInline(
        'font-variant:small-caps oldstyle-nums common-ligatures;font-variant-numeric:tabular-nums');
    expect(lateNum.fontVariantCaps, 'small-caps');
    expect(lateNum.fontVariantNumeric, 'tabular-nums');
    expect(lateNum.fontVariantLigatures, 'common-ligatures');
    final CssDecl lateLig = CssSheet.parseInline(
        'font-variant:small-caps oldstyle-nums common-ligatures;font-variant-ligatures:none');
    expect(lateLig.fontVariantLigatures, 'none');
    expect(lateLig.fontVariantCaps, 'small-caps');
    expect(lateLig.fontVariantNumeric, 'oldstyle-nums');
    final CssDecl lateCaps = CssSheet.parseInline(
        'font-variant:small-caps oldstyle-nums common-ligatures;font-variant-caps:normal');
    expect(lateCaps.fontVariantCaps, 'normal');
    expect(lateCaps.fontVariantNumeric, 'oldstyle-nums');
    expect(lateCaps.fontVariantLigatures, 'common-ligatures');

    // Longhands first, later shorthand wins all supported axes and resets
    // omitted ones to normal (standard shorthand behavior, not partial merge).
    final CssDecl lateShorthand = CssSheet.parseInline(
        'font-variant-numeric:ordinal;font-variant-caps:all-small-caps;font-variant-ligatures:no-contextual;font-variant:petite-caps common-ligatures');
    expect(lateShorthand.fontVariantCaps, 'petite-caps');
    expect(lateShorthand.fontVariantNumeric, 'normal');
    expect(lateShorthand.fontVariantLigatures, 'common-ligatures');

    // A later invalid shorthand ignores whole and leaves earlier longhands.
    final CssDecl invalidLate = CssSheet.parseInline(
        'font-variant-caps:small-caps;font-variant-numeric:ordinal;font-variant-ligatures:contextual;font-variant:petite-caps swash');
    expect(invalidLate.fontVariantCaps, 'small-caps');
    expect(invalidLate.fontVariantNumeric, 'ordinal');
    expect(invalidLate.fontVariantLigatures, 'contextual');

    // Cross-rule cascade via CssDecl.overriddenBy: higher rule only overrides
    // fields it actually declares; a shorthand rule carries all three fields.
    const CssDecl parent = CssDecl(
      fontVariantCaps: 'small-caps',
      fontVariantNumeric: 'oldstyle-nums ordinal',
      fontVariantLigatures: 'no-common-ligatures contextual',
    );
    const CssDecl childNum = CssDecl(fontVariantNumeric: 'normal');
    final CssDecl merged = parent.overriddenBy(childNum);
    expect(merged.fontVariantCaps, 'small-caps');
    expect(merged.fontVariantNumeric, 'normal');
    expect(merged.fontVariantLigatures, 'no-common-ligatures contextual');
    final CssDecl parentOverridden = parent.overriddenBy(
        CssSheet.parseInline('font-variant:petite-caps tabular-nums historical-ligatures'));
    expect(parentOverridden.fontVariantCaps, 'petite-caps');
    expect(parentOverridden.fontVariantNumeric, 'tabular-nums');
    expect(parentOverridden.fontVariantLigatures, 'historical-ligatures');
    final CssDecl resetAll = parent.overriddenBy(CssSheet.parseInline('font-variant:normal'));
    expect(resetAll.fontVariantCaps, 'normal');
    expect(resetAll.fontVariantNumeric, 'normal');
    expect(resetAll.fontVariantLigatures, 'normal');
    final CssDecl resetNone = parent.overriddenBy(CssSheet.parseInline('font-variant:none'));
    expect(resetNone.fontVariantCaps, 'normal');
    expect(resetNone.fontVariantNumeric, 'normal');
    expect(resetNone.fontVariantLigatures, 'none');
  });

  test('real TextStyle.fontFeatures: shorthand combined axes emit native OpenType tags; normal clears inherited all supported axes; none resets caps/numeric and emits ligature disables', () async {
    final ChapterLayout l = await _layout(
      '<p>root '
      '<span class="onlyCaps">onlycaps</span> '
      '<span class="combined">combinedaxes '
      '<span class="resetNormal">resetnormal</span> '
      '<span class="resetNone">resetnone</span></span> '
      '<span class="numericConflict">numericconflict</span></p>',
      'p{font-size:16pt;font-variant-caps:all-small-caps;font-variant-numeric:oldstyle-nums ordinal;font-variant-ligatures:no-common-ligatures no-contextual}'
          '.onlyCaps{font-variant:all-small-caps}'
          '.combined{font-variant:small-caps tabular-nums contextual}'
          '.resetNormal{font-variant:normal}'
          '.resetNone{font-variant:none}'
          '.numericConflict{font-variant:petite-caps lining-nums oldstyle-nums slashed-zero discretionary-ligatures no-contextual}',
    );
    final TextItem it = _items(l).single;
    // Parent inherits its longhands: all-small-caps smcp+c2sc, oldstyle/ordinal
    // onum+ordn, no-common/no-contextual disables liga/clig/calt.
    final TextStyle root = _style(it, 'root ');
    expect(_v(root.fontFeatures, 'smcp'), 1);
    expect(_v(root.fontFeatures, 'c2sc'), 1);
    expect(_v(root.fontFeatures, 'onum'), 1);
    expect(_v(root.fontFeatures, 'ordn'), 1);
    expect(_v(root.fontFeatures, 'liga'), 0);
    expect(_v(root.fontFeatures, 'clig'), 0);
    expect(_v(root.fontFeatures, 'calt'), 0);

    // Shorthand with only caps resets inherited numeric + ligatures to normal.
    final TextStyle onlyCaps = _style(it, 'onlycaps');
    expect(_v(onlyCaps.fontFeatures, 'smcp'), 1);
    expect(_v(onlyCaps.fontFeatures, 'c2sc'), 1);
    expect(_v(onlyCaps.fontFeatures, 'onum'), isNull);
    expect(_v(onlyCaps.fontFeatures, 'ordn'), isNull);
    expect(_v(onlyCaps.fontFeatures, 'liga'), isNull);
    expect(_v(onlyCaps.fontFeatures, 'calt'), isNull);
    expect(_count(onlyCaps.fontFeatures, 'smcp'), 1);

    // Combined shorthand caps+numeric+ligatures overrides all axes together.
    final TextStyle combined = _style(it, 'combinedaxes');
    expect(_v(combined.fontFeatures, 'smcp'), 1);
    expect(_v(combined.fontFeatures, 'c2sc'), isNull);
    expect(_v(combined.fontFeatures, 'tnum'), 1);
    expect(_v(combined.fontFeatures, 'onum'), isNull);
    expect(_v(combined.fontFeatures, 'ordn'), isNull);
    expect(_v(combined.fontFeatures, 'calt'), 1);
    expect(_v(combined.fontFeatures, 'liga'), isNull);
    expect(_v(combined.fontFeatures, 'clig'), isNull);
    expect(_count(combined.fontFeatures, 'smcp'), 1);

    // Nested normal inside combined shorthand clears all inherited supported
    // high-level caps/numeric/ligature tags -> native fontFeatures null.
    final TextStyle resetNormal = _style(it, 'resetnormal');
    expect(resetNormal.fontFeatures, isNull);

    // Nested none clears caps/numeric tags but disables ALL native ligatures.
    final TextStyle resetNone = _style(it, 'resetnone');
    expect(_v(resetNone.fontFeatures, 'smcp'), isNull);
    expect(_v(resetNone.fontFeatures, 'tnum'), isNull);
    for (final String tag in <String>['liga', 'clig', 'dlig', 'hlig', 'calt']) {
      expect(_v(resetNone.fontFeatures, tag), 0, reason: tag);
      expect(_count(resetNone.fontFeatures, tag), 1, reason: tag);
    }

    // Shorthand numeric conflicts normalize last-wins inside combined axes:
    // oldstyle wins over lining; slashed-zero + ordinal independent.
    final TextStyle conflict = _style(it, 'numericconflict');
    expect(_v(conflict.fontFeatures, 'pcap'), 1);
    expect(_v(conflict.fontFeatures, 'smcp'), isNull);
    expect(_v(conflict.fontFeatures, 'c2sc'), isNull);
    expect(_v(conflict.fontFeatures, 'onum'), 1);
    expect(_v(conflict.fontFeatures, 'lnum'), isNull);
    expect(_v(conflict.fontFeatures, 'zero'), 1);
    expect(_v(conflict.fontFeatures, 'dlig'), 1);
    expect(_v(conflict.fontFeatures, 'calt'), 0);
  });
}
