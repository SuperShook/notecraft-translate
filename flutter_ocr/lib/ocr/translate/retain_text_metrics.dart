// retain_text_metrics.dart —— 移植上游 src/text/metrics.js（createMetrics / FontMetrics / shape）。
library;

import 'dart:convert';

const int _pairLimit = 0x2E80;

class _RetainPair {
  const _RetainPair({this.kern, this.lig});
  final double? kern;
  final double? lig;
}

class _RetainMode {
  _RetainMode(this.advances, this.pairs, this.triples);
  final Map<int, double> advances;
  final Map<String, _RetainPair> pairs;
  final Map<String, double> triples;
}

class RetainFontMetrics {
  RetainFontMetrics({
    required this.font,
    required this.unitsPerEm,
    required double ascender,
    required double descender,
    required double capHeight,
    required double xHeight,
    required this.defaultAdvance,
    required this.modes,
    required this.kernAs,
    required this.aliases,
  }) : ascender = ascender / unitsPerEm,
       descender = -descender / unitsPerEm,
       capHeight = capHeight.isFinite
           ? capHeight / unitsPerEm
           : ascender / unitsPerEm,
       xHeight = xHeight.isFinite
           ? xHeight / unitsPerEm
           : ascender / unitsPerEm / 2;

  final String font;
  final double unitsPerEm;
  final double ascender;
  final double descender;
  final double capHeight;
  final double xHeight;
  final double defaultAdvance;
  final Map<String, _RetainMode> modes;
  final Map<int, int> kernAs;
  final Map<int, int> aliases;

  /// 原库 STRONG_SCRIPT 的精确码点区间（Node 对上游正则扫描 0..0x10FFFF 生成，120 段）。
  static const List<int> _strongRanges = <int>[
    65,
    90,
    97,
    122,
    170,
    170,
    186,
    186,
    192,
    214,
    216,
    246,
    248,
    696,
    736,
    740,
    880,
    883,
    885,
    887,
    890,
    893,
    895,
    895,
    900,
    900,
    902,
    902,
    904,
    906,
    908,
    908,
    910,
    929,
    931,
    993,
    1008,
    1156,
    1159,
    1327,
    4352,
    4607,
    7296,
    7306,
    7424,
    7615,
    7680,
    7957,
    7960,
    7965,
    7968,
    8005,
    8008,
    8013,
    8016,
    8023,
    8025,
    8025,
    8027,
    8027,
    8029,
    8029,
    8031,
    8061,
    8064,
    8116,
    8118,
    8132,
    8134,
    8147,
    8150,
    8155,
    8157,
    8175,
    8178,
    8180,
    8182,
    8190,
    8305,
    8305,
    8319,
    8319,
    8336,
    8348,
    8486,
    8486,
    8490,
    8491,
    8498,
    8498,
    8526,
    8526,
    8544,
    8584,
    11360,
    11391,
    11744,
    11775,
    11904,
    11929,
    11931,
    12019,
    12032,
    12245,
    12293,
    12293,
    12295,
    12295,
    12321,
    12329,
    12334,
    12335,
    12344,
    12347,
    12353,
    12438,
    12445,
    12447,
    12449,
    12538,
    12541,
    12543,
    12593,
    12686,
    12784,
    12830,
    12896,
    12926,
    13008,
    13054,
    13056,
    13143,
    13312,
    19903,
    19968,
    40959,
    42560,
    42655,
    42786,
    42887,
    42891,
    42972,
    42993,
    43007,
    43360,
    43388,
    43824,
    43866,
    43868,
    43881,
    44032,
    55203,
    55216,
    55238,
    55243,
    55291,
    63744,
    64109,
    64112,
    64217,
    64256,
    64262,
    65070,
    65071,
    65313,
    65338,
    65345,
    65370,
    65382,
    65391,
    65393,
    65437,
    65440,
    65470,
    65474,
    65479,
    65482,
    65487,
    65490,
    65495,
    65498,
    65500,
    65856,
    65934,
    65952,
    65952,
    67456,
    67461,
    67463,
    67504,
    67506,
    67514,
    94178,
    94179,
    94192,
    94198,
    110576,
    110579,
    110581,
    110587,
    110589,
    110590,
    110592,
    110882,
    110898,
    110898,
    110928,
    110930,
    110933,
    110933,
    110948,
    110951,
    119296,
    119365,
    122624,
    122654,
    122661,
    122666,
    122928,
    122989,
    123023,
    123023,
    127488,
    127488,
    131072,
    173791,
    173824,
    178205,
    178208,
    183981,
    183984,
    191456,
    191472,
    192093,
    194560,
    195101,
    196608,
    201546,
    201552,
    210041,
  ];

  /// modeOf：命中 STRONG_SCRIPT 区间 → 'zh'，否则 'dflt'（二分查找）。
  static String modeOf(String text) {
    for (final int cp in text.runes) {
      var lo = 0;
      var hi = (_strongRanges.length >> 1) - 1;
      while (lo <= hi) {
        final int mid = (lo + hi) >> 1;
        if (cp < _strongRanges[mid * 2]) {
          hi = mid - 1;
        } else if (cp > _strongRanges[mid * 2 + 1]) {
          lo = mid + 1;
        } else {
          return 'zh';
        }
      }
    }
    return 'dflt';
  }

  double advanceUnits(int cp, String mode) =>
      modes[mode]!.advances[cp] ?? defaultAdvance;

  _RetainPair? pair(int a, int b, String mode) =>
      modes[mode]!.pairs[a.toString() + ',' + b.toString()];

  double? triple(int a, int b, int c, String mode) =>
      modes[mode]!.triples[a.toString() +
          ',' +
          b.toString() +
          ',' +
          c.toString()];

  int _codePointAt(String s, int i) {
    final int first = s.codeUnitAt(i);
    if (first >= 0xD800 && first <= 0xDBFF && i + 1 < s.length) {
      final int second = s.codeUnitAt(i + 1);
      if (second >= 0xDC00 && second <= 0xDFFF) {
        return 0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00);
      }
    }
    return first;
  }

  /// shape：返回 UTF-16 code units 的 advance（em）。低代理 0；ligature 宽度放首 unit。
  List<double> shape(String text, {String? mode, List<double>? kernOut}) {
    final String m = mode ?? modeOf(text);
    final List<double> out = List<double>.filled(text.length, 0);
    final double unit = unitsPerEm;
    void applyPair(int left, int leftIndex, int right) {
      left = aliases[left] ?? left;
      right = aliases[right] ?? right;
      if (kernAs.containsKey(left)) return;
      right = kernAs[right] ?? right;
      if (left >= _pairLimit || right >= _pairLimit) return;
      final _RetainPair? p = pair(left, right, m);
      if (p != null && p.kern != null) {
        out[leftIndex] += p.kern! / unit;
        if (kernOut != null) kernOut[leftIndex] = p.kern! / unit;
      }
    }

    var previous = -1;
    var previousIndex = -1;
    var i = 0;
    while (i < text.length) {
      final int cp = _codePointAt(text, i);
      final int length = cp > 0xFFFF ? 2 : 1;
      if (cp < _pairLimit && i + length < text.length) {
        final int next = _codePointAt(text, i + length);
        if (next < _pairLimit) {
          final _RetainPair? p = pair(cp, next, m);
          if (p != null && p.lig != null) {
            var span = length + (next > 0xFFFF ? 2 : 1);
            var units = p.lig!;
            var last = next;
            if (i + span < text.length) {
              final int third = _codePointAt(text, i + span);
              final double? t = third < _pairLimit
                  ? triple(cp, next, third, m)
                  : null;
              if (t != null) {
                units = t;
                span += third > 0xFFFF ? 2 : 1;
                last = third;
              }
            }
            if (previous >= 0) applyPair(previous, previousIndex, cp);
            out[i] = units / unit;
            for (var k = 1; k < span; k++) {
              out[i + k] = 0;
            }
            previous = last;
            previousIndex = i;
            i += span;
            continue;
          }
        }
      }
      out[i] = advanceUnits(cp, m) / unit;
      if (length == 2) out[i + 1] = 0;
      if (previous >= 0) applyPair(previous, previousIndex, cp);
      previous = cp;
      previousIndex = i;
      i += length;
    }
    return out;
  }
}

Map<int, int> _intMap(Object? raw) {
  final Map<int, int> out = <int, int>{};
  if (raw is Map) {
    for (final MapEntry e in raw.entries) {
      out[int.parse(e.key.toString())] = (e.value as num).toInt();
    }
  } else if (raw is List) {
    // fallback.decompose / fallback.alias 是 [[key, value], ...] 数组（JS new Map 吃 pair 数组）。
    for (final dynamic e in raw) {
      final List<dynamic> pair = e as List<dynamic>;
      out[(pair[0] as num).toInt()] = (pair[1] as num).toInt();
    }
  }
  return out;
}

/// createMetrics(table)：ranges → base；fallback.ranges 只补缺；zh/dflt 各 copy base +
/// advances overrides + kern 拆 pair + ligatures（2 段→pair、3 段→triple）。
RetainFontMetrics retainCreateMetrics(Map<String, dynamic> table) {
  final Map<int, double> base = <int, double>{};
  for (final dynamic r0 in (table['ranges'] as List<dynamic>)) {
    final List<dynamic> r = r0 as List<dynamic>;
    final int first = (r[0] as num).toInt();
    final int count = (r[1] as num).toInt();
    final double adv = (r[2] as num).toDouble();
    for (var i = 0; i < count; i++) {
      base[first + i] = adv;
    }
  }
  final Map<String, dynamic>? fallback =
      table['fallback'] as Map<String, dynamic>?;
  if (fallback != null) {
    for (final dynamic r0
        in ((fallback['ranges'] as List<dynamic>?) ?? const <dynamic>[])) {
      final List<dynamic> r = r0 as List<dynamic>;
      final int first = (r[0] as num).toInt();
      final int count = (r[1] as num).toInt();
      final double adv = (r[2] as num).toDouble();
      for (var i = 0; i < count; i++) {
        base.putIfAbsent(first + i, () => adv);
      }
    }
  }
  final Map<String, _RetainMode> modes = <String, _RetainMode>{};
  for (final String name in const <String>['zh', 'dflt']) {
    final Map<String, dynamic> source =
        (((table['modes'] as Map<String, dynamic>?)?[name])
            as Map<String, dynamic>?) ??
        <String, dynamic>{};
    final Map<int, double> advances = Map<int, double>.of(base);
    final Map<String, dynamic> adv =
        (source['advances'] as Map<String, dynamic>?) ?? <String, dynamic>{};
    for (final MapEntry<String, dynamic> e in adv.entries) {
      advances[int.parse(e.key)] = (e.value as num).toDouble();
    }
    final Map<String, _RetainPair> pairs = <String, _RetainPair>{};
    final Map<String, double> triples = <String, double>{};
    final Map<String, dynamic> kern =
        (source['kern'] as Map<String, dynamic>?) ?? <String, dynamic>{};
    for (final MapEntry<String, dynamic> e in kern.entries) {
      final List<dynamic> entries = e.value as List<dynamic>;
      for (var i = 0; i + 1 < entries.length; i += 2) {
        pairs[e.key + ',' + entries[i].toString()] = _RetainPair(
          kern: (entries[i + 1] as num).toDouble(),
        );
      }
    }
    final Map<String, dynamic> ligs =
        (source['ligatures'] as Map<String, dynamic>?) ?? <String, dynamic>{};
    for (final MapEntry<String, dynamic> e in ligs.entries) {
      final List<String> parts = e.key.split(',');
      if (parts.length == 2) {
        pairs[e.key] = _RetainPair(lig: (e.value as num).toDouble());
      } else {
        triples[e.key] = (e.value as num).toDouble();
      }
    }
    modes[name] = _RetainMode(advances, pairs, triples);
  }
  return RetainFontMetrics(
    font: (table['font'] as String?) ?? '',
    unitsPerEm: (table['unitsPerEm'] as num).toDouble(),
    ascender: (table['ascender'] as num).toDouble(),
    descender: (table['descender'] as num).toDouble(),
    capHeight: (table['capHeight'] as num).toDouble(),
    xHeight: (table['xHeight'] as num).toDouble(),
    defaultAdvance: (table['defaultAdvance'] as num).toDouble(),
    modes: modes,
    kernAs: _intMap(fallback?['decompose']),
    aliases: _intMap(fallback?['alias']),
  );
}

RetainFontMetrics retainFontMetricsFromJson(String jsonText) =>
    retainCreateMetrics(jsonDecode(jsonText) as Map<String, dynamic>);
