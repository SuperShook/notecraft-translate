// CSS font-variant-caps / font-variant-numeric: parsing, cascade, per-run
// inheritance (including explicit normal resets) and native OpenType tags in
// real TextStyle.fontFeatures. Low-level font-feature-settings overrides
// matching high-level tags on the same run and remains independent otherwise.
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
    basePath: 'OEBPS/text/variants.xhtml',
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

int _countTag(List<ui.FontFeature>? fs, String tag) =>
    fs == null ? 0 : fs.where((ui.FontFeature f) => f.feature == tag).length;

Set<String> _enabledTags(List<ui.FontFeature>? fs) => <String>{
  if (fs != null)
    for (final ui.FontFeature f in fs)
      if (f.value == 1) f.feature,
};

TextStyle _style(TextItem it, String token) =>
    _spanWith(it.painter.text! as TextSpan, token)!.style!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('font-variant-caps: all standard keywords parse, none canonicalizes to normal reset, invalid lists rejected', () {
    for (final String v in <String>[
      'normal',
      'small-caps',
      'all-small-caps',
      'petite-caps',
      'all-petite-caps',
      'unicase',
      'titling-caps',
    ]) {
      final CssDecl d = CssSheet.parseInline('font-variant-caps:$v');
      expect(d.fontVariantCaps, v, reason: v);
      expect(d.fontVariantNumeric, isNull);
      expect(d.isEmpty, isFalse);
      expect(d.affectsBlock, isTrue);
    }
    expect(CssSheet.parseInline('font-variant-caps:none').fontVariantCaps, 'normal');
    expect(CssSheet.parseInline('font-variant-caps:NORMAL').fontVariantCaps, 'normal');
    for (final String bad in <String>[
      'small-caps petite-caps',
      'normal small-caps',
      'all-small-caps normal',
      'tabular-nums',
      'bogus',
      'small-caps, petite-caps',
    ]) {
      expect(
        CssSheet.parseInline('font-variant-caps:$bad').fontVariantCaps,
        isNull,
        reason: bad,
      );
    }
  });

  test('font-variant-numeric: all keywords/combinations, last-wins exclusive axes, dedupe, normal/none reset, invalid rejected', () {
    const Map<String, String> single = <String, String>{
      'lining-nums': 'lining-nums',
      'oldstyle-nums': 'oldstyle-nums',
      'proportional-nums': 'proportional-nums',
      'tabular-nums': 'tabular-nums',
      'diagonal-fractions': 'diagonal-fractions',
      'stacked-fractions': 'stacked-fractions',
      'ordinal': 'ordinal',
      'slashed-zero': 'slashed-zero',
    };
    for (final MapEntry<String, String> e in single.entries) {
      final CssDecl d = CssSheet.parseInline('font-variant-numeric:${e.key}');
      expect(d.fontVariantNumeric, e.value);
      expect(d.fontVariantCaps, isNull);
      expect(d.isEmpty, isFalse);
      expect(d.affectsBlock, isTrue);
    }
    expect(CssSheet.parseInline('font-variant-numeric:normal').fontVariantNumeric, 'normal');
    expect(CssSheet.parseInline('font-variant-numeric:none').fontVariantNumeric, 'normal');
    expect(CssSheet.parseInline('font-variant-numeric:NONE').fontVariantNumeric, 'normal');
    // Independent axes combine; scoped class combinations are not special.
    expect(
      CssSheet.parseInline('font-variant-numeric:oldstyle-nums proportional-nums slashed-zero').fontVariantNumeric,
      'oldstyle-nums proportional-nums slashed-zero',
    );
    expect(
      CssSheet.parseInline('font-variant-numeric:ordinal tabular-nums diagonal-fractions').fontVariantNumeric,
      'ordinal tabular-nums diagonal-fractions',
    );
    // Mutually-exclusive axes: later declaration wins, earlier conflict drops.
    const Map<String, String> conflicts = <String, String>{
      'lining-nums oldstyle-nums': 'oldstyle-nums',
      'oldstyle-nums lining-nums': 'lining-nums',
      'proportional-nums tabular-nums': 'tabular-nums',
      'tabular-nums proportional-nums': 'proportional-nums',
      'diagonal-fractions stacked-fractions': 'stacked-fractions',
      'stacked-fractions diagonal-fractions': 'diagonal-fractions',
      'ordinal tabular-nums diagonal-fractions stacked-fractions': 'ordinal tabular-nums stacked-fractions',
      'ordinal ordinal tabular-nums ordinal': 'ordinal tabular-nums',
    };
    for (final MapEntry<String, String> e in conflicts.entries) {
      expect(
        CssSheet.parseInline('font-variant-numeric:${e.key}').fontVariantNumeric,
        e.value,
        reason: e.key,
      );
    }
    for (final String bad in <String>[
      'normal ordinal',
      'ordinal normal',
      'none oldstyle-nums',
      'normal none',
      'ordinal bogus',
      'lining-nums, tabular-nums',
      'small-caps',
      'oldstyle-nums lining-nums bogus',
    ]) {
      expect(
        CssSheet.parseInline('font-variant-numeric:$bad').fontVariantNumeric,
        isNull,
        reason: bad,
      );
    }
  });

  test('font-variant shorthand basic: single supported caps resets omitted axes to normal sentinels; unsupported/conflicting shorthand rejected whole', () {
    final CssDecl small = CssSheet.parseInline('font-variant:small-caps');
    expect(small.fontVariantCaps, 'small-caps');
    expect(small.fontVariantNumeric, 'normal',
        reason: 'shorthand resets omitted supported subproperties to initial normal');
    expect(small.fontVariantLigatures, 'normal');
    expect(CssSheet.parseInline('font-variant:all-petite-caps').fontVariantCaps, 'all-petite-caps');
    for (final String unsupported in <String>[
      'bogus',
      'normal small-caps',
      'none small-caps',
      'small-caps small-caps',
      'small-caps petite-caps',
      'common-ligatures no-common-ligatures',
      'historical-forms',
      'swash small-caps',
      'small-caps styleset(ss01)',
      'sub',
    ]) {
      final CssDecl d = CssSheet.parseInline('font-variant:$unsupported');
      expect(d.fontVariantCaps, isNull, reason: unsupported);
      expect(d.fontVariantNumeric, isNull, reason: unsupported);
      expect(d.fontVariantLigatures, isNull, reason: unsupported);
      expect(d.isEmpty, isTrue, reason: unsupported);
    }
  });

  test('CssDecl caps/numeric participate in isEmpty, affectsBlock and cascade overriddenBy including normal sentinel', () {
    const CssDecl caps = CssDecl(fontVariantCaps: 'small-caps');
    const CssDecl numeric = CssDecl(fontVariantNumeric: 'tabular-nums ordinal');
    const CssDecl nothing = CssDecl(fontVariantLigatures: 'none');
    expect(caps.isEmpty, isFalse);
    expect(caps.affectsBlock, isTrue);
    expect(numeric.isEmpty, isFalse);
    expect(numeric.affectsBlock, isTrue);
    expect(caps.overriddenBy(nothing).fontVariantCaps, 'small-caps');
    expect(caps.overriddenBy(nothing).fontVariantNumeric, isNull);
    expect(nothing.overriddenBy(numeric).fontVariantLigatures, 'none');
    expect(nothing.overriddenBy(numeric).fontVariantNumeric, 'tabular-nums ordinal');
    expect(caps.overriddenBy(numeric).fontVariantCaps, 'small-caps');
    expect(caps.overriddenBy(numeric).fontVariantNumeric, 'tabular-nums ordinal');
    const CssDecl capsReset = CssDecl(fontVariantCaps: 'normal');
    const CssDecl numericReset = CssDecl(fontVariantNumeric: 'normal');
    final CssDecl afterCapsReset = numeric.overriddenBy(capsReset);
    expect(afterCapsReset.fontVariantCaps, 'normal');
    expect(afterCapsReset.fontVariantCaps, isNotNull, reason: 'normal is an explicit sentinel, not absent');
    expect(afterCapsReset.fontVariantNumeric, 'tabular-nums ordinal');
    final CssDecl afterNumericReset = caps.overriddenBy(numericReset);
    expect(afterNumericReset.fontVariantNumeric, 'normal');
    expect(afterNumericReset.fontVariantCaps, 'small-caps');
  });

  test('real TextStyle.fontFeatures: every caps keyword maps to native OpenType tags with value 1', () async {
    final ChapterLayout l = await _layout(
      '<p>root '
      '<span class="sc">smallcaps</span> '
      '<span class="asc">allsmallcaps</span> '
      '<span class="pc">petitecaps</span> '
      '<span class="apc">allpetitecaps</span> '
      '<span class="uni">unicase</span> '
      '<span class="tit">titlingcaps</span> '
      '<span class="nor">normalcaps</span></p>',
      'p{font-variant-caps:small-caps}'
          '.sc{font-variant-caps:small-caps}'
          '.asc{font-variant-caps:all-small-caps}'
          '.pc{font-variant-caps:petite-caps}'
          '.apc{font-variant-caps:all-petite-caps}'
          '.uni{font-variant-caps:unicase}'
          '.tit{font-variant-caps:titling-caps}'
          '.nor{font-variant-caps:normal}',
    );
    final TextItem it = _items(l).single;
    expect(it.text, 'root smallcaps allsmallcaps petitecaps allpetitecaps unicase titlingcaps normalcaps');
    expect(_enabledTags(_style(it, 'root ').fontFeatures), <String>{'smcp'});
    expect(_enabledTags(_style(it, 'smallcaps').fontFeatures), <String>{'smcp'});
    // Explicit expected sets (spaces separate tokens so spans cannot collide).
    expect(_value(_style(it, 'allsmallcaps').fontFeatures, 'smcp'), 1);
    expect(_value(_style(it, 'allsmallcaps').fontFeatures, 'c2sc'), 1);
    expect(_enabledTags(_style(it, 'allsmallcaps').fontFeatures), <String>{'smcp', 'c2sc'});
    expect(_enabledTags(_style(it, 'petitecaps').fontFeatures), <String>{'pcap'});
    expect(_value(_style(it, 'allpetitecaps').fontFeatures, 'pcap'), 1);
    expect(_value(_style(it, 'allpetitecaps').fontFeatures, 'c2pc'), 1);
    expect(_enabledTags(_style(it, 'allpetitecaps').fontFeatures), <String>{'pcap', 'c2pc'});
    expect(_enabledTags(_style(it, 'unicase').fontFeatures), <String>{'unic'});
    expect(_enabledTags(_style(it, 'titlingcaps').fontFeatures), <String>{'titl'});
    expect(_style(it, 'normalcaps').fontFeatures, isNull, reason: 'normal clears inherited caps entirely');
  });

  test('real TextStyle.fontFeatures: numeric keywords/combinations/conflict normalization map to native OpenType tags value 1', () async {
    final ChapterLayout l = await _layout(
      '<p>root '
      '<span class="ln">lining</span> '
      '<span class="on">oldstyle</span> '
      '<span class="pn">proportional</span> '
      '<span class="tn">tabular</span> '
      '<span class="df">diagfrac</span> '
      '<span class="sf">stackfrac</span> '
      '<span class="ord">ordinals</span> '
      '<span class="z">slashedzero</span> '
      '<span class="combo">combined</span> '
      '<span class="conflict">conflicted</span> '
      '<span class="nor">normalnum</span></p>',
      'p{font-variant-numeric:oldstyle-nums}'
          '.ln{font-variant-numeric:lining-nums}'
          '.on{font-variant-numeric:oldstyle-nums}'
          '.pn{font-variant-numeric:proportional-nums}'
          '.tn{font-variant-numeric:tabular-nums}'
          '.df{font-variant-numeric:diagonal-fractions}'
          '.sf{font-variant-numeric:stacked-fractions}'
          '.ord{font-variant-numeric:ordinal}'
          '.z{font-variant-numeric:slashed-zero}'
          '.combo{font-variant-numeric:oldstyle-nums proportional-nums slashed-zero ordinal}'
          '.conflict{font-variant-numeric:lining-nums oldstyle-nums proportional-nums tabular-nums diagonal-fractions stacked-fractions}'
          '.nor{font-variant-numeric:normal}',
    );
    final TextItem it = _items(l).single;
    expect(_enabledTags(_style(it, 'root ').fontFeatures), <String>{'onum'});
    expect(_enabledTags(_style(it, 'lining').fontFeatures), <String>{'lnum'});
    expect(_enabledTags(_style(it, 'oldstyle').fontFeatures), <String>{'onum'});
    expect(_enabledTags(_style(it, 'proportional').fontFeatures), <String>{'pnum'});
    expect(_enabledTags(_style(it, 'tabular').fontFeatures), <String>{'tnum'});
    expect(_enabledTags(_style(it, 'diagfrac').fontFeatures), <String>{'frac'});
    expect(_enabledTags(_style(it, 'stackfrac').fontFeatures), <String>{'afrc'});
    expect(_enabledTags(_style(it, 'ordinals').fontFeatures), <String>{'ordn'});
    expect(_enabledTags(_style(it, 'slashedzero').fontFeatures), <String>{'zero'});
    expect(
      _enabledTags(_style(it, 'combined').fontFeatures),
      <String>{'onum', 'pnum', 'zero', 'ordn'},
    );
    // Last-wins for each exclusive axis: oldstyle + tabular + stacked-fractions.
    expect(
      _enabledTags(_style(it, 'conflicted').fontFeatures),
      <String>{'onum', 'tnum', 'afrc'},
    );
    final TextStyle conflictStyle = _style(it, 'conflicted');
    for (final String absent in <String>['lnum', 'pnum', 'frac']) {
      expect(_value(conflictStyle.fontFeatures, absent), isNull, reason: absent);
    }
    expect(_style(it, 'normalnum').fontFeatures, isNull);
  });

  test('per-run inheritance, scoped caps+numeric combinations, explicit normal resets only own property, inline style and links', () async {
    final ChapterLayout l = await _layout(
      '<p>root '
      '<span class="caps">capsall '
      '<span class="capnormal">capreset</span> '
      '<span class="numchange">numchanged</span></span> '
      '<span class="num2">numlining <span class="numnormal">numreset</span></span> '
      '<span class="both">bothprops</span> '
      '<span style="font-variant-caps:unicase;font-variant-numeric:slashed-zero">inlinestyle</span> '
      '<a href="#dest" style="font-variant-caps:all-small-caps;font-variant-numeric:ordinal">linktext</a></p>',
      'p{font-variant-caps:small-caps;font-variant-numeric:oldstyle-nums ordinal;font-variant-ligatures:none}'
          '.caps{font-variant-caps:all-small-caps}'
          '.capnormal{font-variant-caps:normal}'
          '.numchange{font-variant-numeric:tabular-nums slashed-zero}'
          '.num2{font-variant-numeric:lining-nums}'
          '.numnormal{font-variant-numeric:normal}'
          '.both{font-variant-caps:petite-caps;font-variant-numeric:diagonal-fractions}',
    );
    final TextItem it = _items(l).single;
    // Text content/offsets are untouched by high-level variants.
    expect(it.text, contains('root capsall capreset numchanged numlining numreset bothprops inlinestyle linktext'));
    Set<String> tags(String token) => _enabledTags(_style(it, token).fontFeatures ?? <ui.FontFeature>[]);

    // Root: caps smcp + numeric oldstyle/ordinal + inherited ligature none.
    expect(tags('root '), <String>{'smcp', 'onum', 'ordn'});
    expect(_value(_style(it, 'root ').fontFeatures, 'liga'), 0);

    // .caps changes caps only to all-small-caps; numeric inherited from p.
    final Set<String> capsAll = tags('capsall');
    expect(capsAll, containsAll(<String>['smcp', 'c2sc', 'onum', 'ordn']));
    expect(_value(_style(it, 'capsall').fontFeatures, 'c2sc'), 1);
    expect(_value(_style(it, 'capsall').fontFeatures, 'pcap'), isNull);
    expect(_value(_style(it, 'capsall').fontFeatures, 'liga'), 0);

    // Explicit caps normal clears inherited caps tags, numeric + ligatures stay.
    final TextStyle capReset = _style(it, 'capreset');
    expect(_value(capReset.fontFeatures, 'smcp'), isNull);
    expect(_value(capReset.fontFeatures, 'c2sc'), isNull);
    expect(_value(capReset.fontFeatures, 'pcap'), isNull);
    expect(_value(capReset.fontFeatures, 'onum'), 1);
    expect(_value(capReset.fontFeatures, 'ordn'), 1);
    expect(_value(capReset.fontFeatures, 'liga'), 0);

    // .numchange inside .caps overrides entire numeric field; caps inherited.
    final TextStyle numChange = _style(it, 'numchanged');
    expect(_value(numChange.fontFeatures, 'tnum'), 1);
    expect(_value(numChange.fontFeatures, 'zero'), 1);
    expect(_value(numChange.fontFeatures, 'onum'), isNull);
    expect(_value(numChange.fontFeatures, 'ordn'), isNull);
    expect(_value(numChange.fontFeatures, 'smcp'), 1);
    expect(_value(numChange.fontFeatures, 'c2sc'), 1);
    expect(_value(numChange.fontFeatures, 'zero'), 1);

    // .num2 numeric lining overrides parent numeric; caps still inherited from p (small-caps).
    final TextStyle num2 = _style(it, 'numlining');
    expect(_value(num2.fontFeatures, 'lnum'), 1);
    expect(_value(num2.fontFeatures, 'onum'), isNull);
    expect(_value(num2.fontFeatures, 'ordn'), isNull);
    expect(_value(num2.fontFeatures, 'smcp'), 1);
    expect(_value(num2.fontFeatures, 'c2sc'), isNull);
    expect(_value(num2.fontFeatures, 'liga'), 0);

    // Explicit numeric normal inside .num2 clears lnum only; caps/ligatures remain.
    final TextStyle numReset = _style(it, 'numreset');
    expect(_value(numReset.fontFeatures, 'lnum'), isNull);
    expect(_value(numReset.fontFeatures, 'onum'), isNull);
    expect(_value(numReset.fontFeatures, 'ordn'), isNull);
    expect(_value(numReset.fontFeatures, 'tnum'), isNull);
    expect(_value(numReset.fontFeatures, 'smcp'), 1);
    expect(_value(numReset.fontFeatures, 'liga'), 0);

    // Both fields set together override both inherited high-level properties independently.
    expect(tags('bothprops'), <String>{'pcap', 'frac'});
    expect(_value(_style(it, 'bothprops').fontFeatures, 'liga'), 0);
    expect(_value(_style(it, 'bothprops').fontFeatures, 'smcp'), isNull);
    expect(_value(_style(it, 'bothprops').fontFeatures, 'ordn'), isNull);

    // Inline `style=` and link run propagate caps/numeric as well.
    expect(tags('inlinestyle'), <String>{'unic', 'zero'});
    expect(_value(_style(it, 'inlinestyle').fontFeatures, 'liga'), 0);
    expect(tags('linktext'), <String>{'smcp', 'c2sc', 'ordn'});
    expect(_value(_style(it, 'linktext').fontFeatures, 'onum'), isNull);
  });

  test('low-level font-feature-settings overrides same-tag high-level caps/numeric; caps/numeric normal resets independent; unrelated low-level tags preserved; low normal resets low only', () async {
    final ChapterLayout l = await _layout(
      '<p>root '
      '<span class="lowtnum">lowoverride</span> '
      '<span class="capreset">capresetlow</span> '
      '<span class="numreset">numresetlow</span> '
      '<span class="numresetlow">numresetthenlow</span> '
      '<span class="lownormal">lownormal</span></p>',
      'p{font-variant-caps:small-caps;font-variant-numeric:tabular-nums;font-feature-settings:"dlig" 1;font-kerning:none}'
          '.lowtnum{font-feature-settings:"tnum" 0,"smcp" 2,"dlig" 1}'
          '.capreset{font-variant-caps:normal}'
          '.numreset{font-variant-numeric:normal}'
          '.numresetlow{font-variant-numeric:normal;font-feature-settings:"tnum" 0}'
          '.lownormal{font-feature-settings:normal}',
    );
    final TextItem it = _items(l).single;
    TextStyle style(String token) => _style(it, token);

    // Root: high caps smcp=1, high numeric tnum=1, low unrelated dlig=1, kern high none=0.
    final TextStyle root = style('root ');
    expect(_value(root.fontFeatures, 'smcp'), 1);
    expect(_value(root.fontFeatures, 'tnum'), 1);
    expect(_value(root.fontFeatures, 'dlig'), 1);
    expect(_value(root.fontFeatures, 'kern'), 0);

    // Low-level settings on same run override matching high-level tags, once,
    // with low numeric values, and leave other high-level tags intact.
    final TextStyle low = style('lowoverride');
    expect(_value(low.fontFeatures, 'tnum'), 0);
    expect(_value(low.fontFeatures, 'smcp'), 2);
    expect(_countTag(low.fontFeatures, 'tnum'), 1, reason: 'low tnum replaces high tnum, no duplicate');
    expect(_countTag(low.fontFeatures, 'smcp'), 1, reason: 'low smcp replaces high cap smcp, no duplicate');
    expect(_value(low.fontFeatures, 'dlig'), 1);
    expect(_value(low.fontFeatures, 'kern'), 0);

    // Caps normal clears only inherited HIGH caps tag. Numeric high tnum and
    // unrelated low dlig/kern are still inherited untouched.
    final TextStyle capReset = style('capresetlow');
    expect(_value(capReset.fontFeatures, 'smcp'), isNull);
    expect(_countTag(capReset.fontFeatures, 'smcp'), 0);
    expect(_value(capReset.fontFeatures, 'tnum'), 1, reason: 'independent numeric high tnum remains');
    expect(_countTag(capReset.fontFeatures, 'tnum'), 1);
    expect(_value(capReset.fontFeatures, 'dlig'), 1);
    expect(_value(capReset.fontFeatures, 'kern'), 0);

    // Numeric normal clears inherited HIGH numeric tag. The independent low
    // field (dlig=1, inherited) remains; inherited high caps smcp=1 remains.
    // Since parent low has no tnum, tnum must vanish entirely (proving high reset).
    final TextStyle numReset = style('numresetlow');
    expect(_value(numReset.fontFeatures, 'tnum'), isNull);
    expect(_countTag(numReset.fontFeatures, 'tnum'), 0);
    expect(_value(numReset.fontFeatures, 'smcp'), 1);
    expect(_value(numReset.fontFeatures, 'dlig'), 1);
    expect(_value(numReset.fontFeatures, 'kern'), 0);

    // High numeric normal + low tnum0: high reset clears high tnum but the
    // independently inherited low-level setting still applies (value0, once).
    final TextStyle both = style('numresetthenlow');
    expect(_value(both.fontFeatures, 'tnum'), 0);
    expect(_countTag(both.fontFeatures, 'tnum'), 1);
    expect(_value(both.fontFeatures, 'smcp'), 1);
    expect(_value(both.fontFeatures, 'kern'), 0);

    // Low-level `normal` resets only the low-level field (dlig disappears);
    // high-level caps/numeric and kerning still produce their tags.
    final TextStyle lowNormal = style('lownormal');
    expect(_value(lowNormal.fontFeatures, 'dlig'), isNull);
    expect(_value(lowNormal.fontFeatures, 'smcp'), 1);
    expect(_value(lowNormal.fontFeatures, 'tnum'), 1);
    expect(_value(lowNormal.fontFeatures, 'kern'), 0);
  });

  test('copyWith / slice preserve caps+numeric; adjacent runs differing only by variants do not merge; undeclared and explicit normal yield null fontFeatures', () async {
    const TextRun r = TextRun(
      'office',
      fontVariantCaps: 'all-small-caps',
      fontVariantNumeric: 'oldstyle-nums tabular-nums',
    );
    final TextRun sliced = r.slice(1, 4);
    expect(sliced.text, 'ffi');
    expect(sliced.fontVariantCaps, 'all-small-caps');
    expect(sliced.fontVariantNumeric, 'oldstyle-nums tabular-nums');
    final TextRun copied = r.copyWith(text: 'x');
    expect(copied.fontVariantCaps, 'all-small-caps');
    expect(copied.fontVariantNumeric, 'oldstyle-nums tabular-nums');
    final TextRun reset = r.copyWith(fontVariantCaps: 'normal', fontVariantNumeric: 'normal');
    expect(reset.fontVariantCaps, 'normal');
    expect(reset.fontVariantNumeric, 'normal');
    expect(reset.slice(1, 3).fontVariantCaps, 'normal');
    expect(reset.slice(1, 3).fontVariantNumeric, 'normal');

    final ChapterLayout adjacent = await _layout(
      '<p>base <span class="a">capsone</span><span class="b">capstwo</span></p>',
      'p{font-variant-caps:normal;font-variant-numeric:normal}'
          '.a{font-variant-caps:small-caps}'
          '.b{font-variant-caps:petite-caps}',
    );
    final TextItem it = _items(adjacent).single;
    expect(it.text, 'base capsonecapstwo');
    expect(_value(_style(it, 'base ').fontFeatures, 'smcp'), isNull);
    final TextRun runA = it.runs.firstWhere((TextRun r) => r.text.contains('capsone'));
    final TextRun runB = it.runs.firstWhere((TextRun r) => r.text.contains('capstwo'));
    expect(runA.text, 'capsone');
    expect(runB.text, 'capstwo');
    expect(runA.fontVariantCaps, 'small-caps');
    expect(runB.fontVariantCaps, 'petite-caps');
    expect(runA.fontVariantNumeric, 'normal');
    expect(runB.fontVariantNumeric, 'normal');

    final TextItem plain = _items(await _layout('<p>ordinary office text</p>', '')).single;
    final TextSpan plainRoot = plain.painter.text! as TextSpan;
    expect((plainRoot.children!.single as TextSpan).style?.fontFeatures, isNull);
    final TextItem plainExplicit = _items(
      await _layout('<p>ordinary office text</p>', 'p{font-variant-caps:normal;font-variant-numeric:normal}'),
    ).single;
    final TextSpan explicitRoot = plainExplicit.painter.text! as TextSpan;
    expect((explicitRoot.children!.single as TextSpan).style?.fontFeatures, isNull,
        reason: 'explicit normal caps/numeric emit no OpenType tags; baseline TextStyle unchanged');
    expect(plainExplicit.text, plain.text);
    expect(plainExplicit.painter.height, plain.painter.height);
    expect(plainExplicit.painter.width, plain.painter.width);
  });
}
