// 最小 TrueType 合成器 + 字体度量读取（纯 Dart，无 Flutter 依赖）。
//
// 为什么要合成而不是子集化：隐形文字层不绘制真实字形，但阅读器会使用轮廓
// bbox 计算选区与命中区域。占位轮廓必须非空，宽度匹配 advance、高度匹配行高。
// 实测结论（见 docs/文字层-已验证事实.md）：
//   * 轮廓留空（numberOfContours = 0）体积最小，但 PDFium 会把该字形整个丢弃，
//     count_chars() 直接返回 0，Chrome / Edge / pdfrx 全都读不到文字；
//   * 保留真实轮廓能被认，但 1000 个唯一字 ≈ 240 KB；
//   * 1x1 单位方块虽然可提取，选区会退化成点；满 em 方块又会使半宽字的选区
//     覆盖下一个字符。使用 advance 宽、一 em 高的矩形，保留原始排版度量。
// 子集化因此可以退化成矩形合成，运行时完全不用 fontTools。
//
// 合成结果的定位：只保证 cmap / hmtx 正确（cmap 决定码位能否反查到字形，
// hmtx 决定排版宽度），其余表都是能过校验的最简内容。

import 'dart:typed_data';

import 'layout.dart';

/// TrueType / OpenType 表目录项。
class TtfTableRecord {
  const TtfTableRecord(this.tag, this.offset, this.length);

  final String tag;
  final int offset;
  final int length;

  @override
  String toString() =>
      tag + '(' + offset.toString() + '+' + length.toString() + ')';
}

/// 从字体里读出来的度量，同时也是排版用的 [GlyphMeter]。
class FontMetrics implements GlyphMeter {
  FontMetrics({
    required this.unitsPerEm,
    required this.ascender,
    required this.descender,
    required this.numberOfHMetrics,
    required this.cmap,
    required this.advancesByGid,
    required this.ascent1000,
    required this.descent1000,
    required this.capHeight1000,
    this.unitsPerEmSource = 'head',
  });

  /// head.unitsPerEm（simhei 为 256）。
  final int unitsPerEm;

  /// hhea.ascender（原始字体单位）。
  final int ascender;

  /// hhea.descender（原始字体单位，通常为负）。
  final int descender;

  /// hhea.numberOfHMetrics。
  final int numberOfHMetrics;

  /// cmap：码位 -> 字形号。
  final Map<int, int> cmap;

  /// hmtx：按字形号的 advance（原始字体单位）。gid >= numberOfHMetrics 的
  /// 字形复用最后一档 advance，这里已经展开成等长数组。
  final List<int> advancesByGid;

  /// 1/1000 em 的上伸（Python 端 ascent1000）。
  final int ascent1000;

  /// 1/1000 em 的下伸（负值，Python 端 descent1000）。
  @override
  final int descent1000;

  /// 1/1000 em 的 cap height（Python 端 cap_height1000）。
  final int capHeight1000;

  /// 记录单位换算是否可用（诊断用）。
  final String unitsPerEmSource;

  int get numGlyphs => advancesByGid.length;

  bool hasCodePoint(int cp) => cmap.containsKey(cp);

  /// 码位对应的字形号，字体里没有则为 null。
  int? glyphIdOf(int cp) => cmap[cp];

  /// 码位对应的原始 advance（字体单位），字体里没有则为 null。
  int? advanceOf(int cp) {
    final gid = cmap[cp];
    if (gid == null || gid < 0 || gid >= advancesByGid.length) return null;
    return advancesByGid[gid];
  }

  /// 码位对应的 1/1000 em 宽度；字体里没有时为 1000（与 Python 端 width1000 默认值一致）。
  int width1000Of(int cp) {
    final adv = advanceOf(cp);
    if (adv == null) return 1000;
    return pyRound(adv * 1000.0 / unitsPerEm);
  }

  @override
  int width1000(String ch) {
    if (ch.isEmpty) return 1000;
    return width1000Of(ch.runes.first);
  }
}

const int _kDefaultAscent1000 = 800;
const int _kDefaultDescent1000 = -200;

/// 解析 TrueType/OpenType 的度量：head.unitsPerEm、hhea、OS/2、cmap、hmtx。
///
/// cmap 支持 format 4（BMP）与 format 12（BMP + 非 BMP），并兼容 format 6。
/// OS/2 缺失时按 Python 端 _font.py 的顺序回退：OS/2.sTypoAscender ->
/// OS/2.usWinAscent -> hhea.ascent -> 800（descent 同理，缺省 -200）。
FontMetrics readMetrics(Uint8List ttf) {
  if (ttf.length < 12) {
    throw FormatException(
      'not a font file: only ' + ttf.length.toString() + ' bytes',
    );
  }
  final bd = ByteData.sublistView(ttf);
  final numTables = bd.getUint16(4);
  final tables = <String, TtfTableRecord>{};
  for (var i = 0; i < numTables; i++) {
    final rec = 12 + i * 16;
    if (rec + 16 > ttf.length) {
      throw FormatException(
        'truncated table directory at record ' + i.toString(),
      );
    }
    final tag = String.fromCharCodes(ttf, rec, rec + 4);
    tables[tag] = TtfTableRecord(
      tag,
      bd.getUint32(rec + 8),
      bd.getUint32(rec + 12),
    );
  }

  final head = tables['head'];
  if (head == null) throw const FormatException('missing head table');
  final unitsPerEm = bd.getUint16(head.offset + 18);
  if (unitsPerEm == 0) throw const FormatException('head.unitsPerEm is zero');

  final hhea = tables['hhea'];
  if (hhea == null) throw const FormatException('missing hhea table');
  final ascender = bd.getInt16(hhea.offset + 4);
  final descender = bd.getInt16(hhea.offset + 6);
  final numberOfHMetrics = bd.getUint16(hhea.offset + 34);

  final maxp = tables['maxp'];
  if (maxp == null) throw const FormatException('missing maxp table');
  final numGlyphs = bd.getUint16(maxp.offset + 4);

  final os2 = tables['OS/2'];
  int? typoAscender;
  int? typoDescender;
  int? winAscent;
  int? winDescent;
  int? capHeight;
  if (os2 != null) {
    final o = os2.offset;
    final version = bd.getUint16(o);
    typoAscender = bd.getInt16(o + 68);
    typoDescender = bd.getInt16(o + 70);
    winAscent = bd.getUint16(o + 74);
    winDescent = bd.getUint16(o + 76);
    // sCapHeight 从 OS/2 version 2 起存在（version 0/1 的 OS/2 表长 78/86 字节）。
    if (version >= 2 && os2.length >= 92) {
      capHeight = bd.getInt16(o + 88);
    }
  }

  final ascentRaw = _firstNonZero(<int?>[typoAscender, winAscent, ascender]);
  final descentRaw = _firstNonZero(<int?>[
    typoDescender,
    winDescent,
    descender,
  ]);
  final ascent1000 = ascentRaw == null
      ? _kDefaultAscent1000
      : pyRound(ascentRaw * 1000.0 / unitsPerEm);
  final descent1000 = descentRaw == null
      ? _kDefaultDescent1000
      : pyRound(descentRaw * 1000.0 / unitsPerEm);
  final capHeight1000 = (capHeight != null && capHeight != 0)
      ? pyRound(capHeight * 1000.0 / unitsPerEm)
      : (ascent1000 * 0.8).truncate();

  final cmapRecord = tables['cmap'];
  if (cmapRecord == null) throw const FormatException('missing cmap table');
  final cmap = _readCmap(bd, ttf.length, cmapRecord.offset, cmapRecord.length);

  final hmtx = tables['hmtx'];
  if (hmtx == null) throw const FormatException('missing hmtx table');
  final advances = List<int>.filled(numGlyphs, unitsPerEm ~/ 2);
  var lastAdvance = unitsPerEm ~/ 2;
  final metrics = numberOfHMetrics == 0 ? 1 : numberOfHMetrics;
  for (var gid = 0; gid < numGlyphs; gid++) {
    if (gid < metrics) {
      lastAdvance = bd.getUint16(hmtx.offset + gid * 4);
    }
    advances[gid] = lastAdvance;
  }

  return FontMetrics(
    unitsPerEm: unitsPerEm,
    ascender: ascender,
    descender: descender,
    numberOfHMetrics: numberOfHMetrics,
    cmap: cmap,
    advancesByGid: advances,
    ascent1000: ascent1000,
    descent1000: descent1000,
    capHeight1000: capHeight1000,
  );
}

int? _firstNonZero(List<int?> values) {
  for (final v in values) {
    if (v != null && v != 0) return v;
  }
  return null;
}

/// cmap 子表挑选：与 fontTools getBestCmap 的偏好顺序对齐，
/// 优先 UCS-4（platform 3 / encoding 10），其次 Unicode BMP（3/1），再其次其余。
Map<int, int> _readCmap(ByteData bd, int fileLength, int offset, int length) {
  final numSubtables = bd.getUint16(offset + 2);
  final candidates = <_CmapCandidate>[];
  for (var i = 0; i < numSubtables; i++) {
    final rec = offset + 4 + i * 8;
    if (rec + 8 > fileLength) break;
    final platformId = bd.getUint16(rec);
    final encodingId = bd.getUint16(rec + 2);
    final subOffset = offset + bd.getUint32(rec + 4);
    if (subOffset + 4 > fileLength) continue;
    final format = bd.getUint16(subOffset);
    candidates.add(_CmapCandidate(platformId, encodingId, format, subOffset));
  }
  if (candidates.isEmpty)
    throw const FormatException('cmap has no usable subtable');
  candidates.sort((a, b) => a.rank.compareTo(b.rank));
  for (final c in candidates) {
    switch (c.format) {
      case 4:
        return _parseCmapFormat4(bd, fileLength, c.offset);
      case 12:
        return _parseCmapFormat12(bd, fileLength, c.offset);
      case 6:
        return _parseCmapFormat6(bd, fileLength, c.offset);
    }
  }
  throw FormatException(
    'unsupported cmap format ' + candidates.first.format.toString(),
  );
}

class _CmapCandidate {
  _CmapCandidate(this.platformId, this.encodingId, this.format, this.offset);

  final int platformId;
  final int encodingId;
  final int format;
  final int offset;

  int get rank {
    if (format == 12) {
      if (platformId == 3 && encodingId == 10) return 0;
      if (platformId == 0 && (encodingId == 4 || encodingId == 6)) return 1;
      return 10;
    }
    if (format == 4) {
      if (platformId == 3 && encodingId == 1) return 2;
      if (platformId == 0 && encodingId == 3) return 3;
      if (platformId == 0 && encodingId == 2) return 4;
      if (platformId == 0 && encodingId == 1) return 5;
      return 11;
    }
    if (format == 6) return 20;
    return 30;
  }
}

Map<int, int> _parseCmapFormat4(ByteData bd, int fileLength, int offset) {
  final segCountX2 = bd.getUint16(offset + 6);
  final segCount = segCountX2 ~/ 2;
  final endBase = offset + 14;
  final startBase = endBase + segCountX2 + 2;
  final deltaBase = startBase + segCountX2;
  final rangeBase = deltaBase + segCountX2;
  if (rangeBase + segCountX2 > fileLength) {
    throw const FormatException('cmap format 4 subtable is truncated');
  }
  final out = <int, int>{};
  for (var i = 0; i < segCount; i++) {
    final end = bd.getUint16(endBase + i * 2);
    final start = bd.getUint16(startBase + i * 2);
    final delta = bd.getInt16(deltaBase + i * 2);
    final rangeOffset = bd.getUint16(rangeBase + i * 2);
    if (start > end) continue;
    for (var cp = start; cp <= end; cp++) {
      int gid;
      if (rangeOffset == 0) {
        gid = (cp + delta) & 0xFFFF;
      } else {
        final at = rangeBase + i * 2 + rangeOffset + (cp - start) * 2;
        if (at + 2 > fileLength) continue;
        gid = bd.getUint16(at);
        if (gid != 0) gid = (gid + delta) & 0xFFFF;
      }
      if (gid == 0) continue; // .notdef 不算可用字形
      out[cp] = gid;
      if (cp == 0xFFFF) break;
    }
  }
  return out;
}

Map<int, int> _parseCmapFormat12(ByteData bd, int fileLength, int offset) {
  final nGroups = bd.getUint32(offset + 12);
  final out = <int, int>{};
  for (var i = 0; i < nGroups; i++) {
    final rec = offset + 16 + i * 12;
    if (rec + 12 > fileLength) break;
    final startChar = bd.getUint32(rec);
    final endChar = bd.getUint32(rec + 4);
    final startGid = bd.getUint32(rec + 8);
    for (var cp = startChar; cp <= endChar; cp++) {
      final gid = startGid + (cp - startChar);
      if (gid != 0) out[cp] = gid;
    }
  }
  return out;
}

Map<int, int> _parseCmapFormat6(ByteData bd, int fileLength, int offset) {
  final firstCode = bd.getUint16(offset + 6);
  final entryCount = bd.getUint16(offset + 8);
  final out = <int, int>{};
  for (var i = 0; i < entryCount; i++) {
    final at = offset + 10 + i * 2;
    if (at + 2 > fileLength) break;
    final gid = bd.getUint16(at);
    if (gid != 0) out[firstCode + i] = gid;
  }
  return out;
}

// ---------------------------------------------------------------------------
// 合成
// ---------------------------------------------------------------------------

/// 非空占位矩形：宽度独立于字体 em，垂直范围沿用原有基线到基线 + 一 em。
/// 半宽字和空格因此有自己的选区，标点保持整行高度；advance 和字符起点不变。
///
/// TrueType 简单轮廓必须先写全部 x 增量，再写全部 y 增量，不能交错写 x/y。
/// 0x01 表示 on-curve，x/y 均使用 int16；不设置 SAME 位，否则解析器不消费
/// 对应的坐标。旧编码混用了 SAME 位和交错坐标，实际解码成退化的对角线。
///
/// 34 字节定长：坐标为 int16 增量（一 em 可能超过短向量格式的上限 255）。
/// 34 * 字形数 <= 131070 时 loca 仍可用 short 格式。
Uint8List _boxGlyph(int width, int upem, int yMin, {int left = 0}) {
  const flags = <int>[0x01, 0x01, 0x01, 0x01];
  final b = Uint8List(34);
  final bd = ByteData.sublistView(b);
  bd.setInt16(0, 1); // numberOfContours
  bd.setInt16(2, left); // xMin
  bd.setInt16(4, yMin);
  bd.setInt16(6, left + width); // xMax
  bd.setInt16(8, yMin + upem); // yMax
  bd.setUint16(10, 3); // endPtsOfContours[0]
  bd.setUint16(12, 0); // instructionLength
  b.setRange(14, 18, flags);
  // (0,yMin) -> (width,yMin) -> (width,yMin+upem) -> (0,yMin+upem)
  const xOffset = 18;
  const yOffset = 26;
  final dx = <int>[left, width, 0, -width];
  final dy = <int>[yMin, 0, upem, 0];
  for (var i = 0; i < 4; i++) {
    bd.setInt16(xOffset + i * 2, dx[i]);
    bd.setInt16(yOffset + i * 2, dy[i]);
  }
  return b;
}

/// 补字（源字体 cmap 里没有的码位）用的 1/1000 em advance：CJK 区按 1000，
/// 其他按 500。这两个数决定补字的 hmtx 和占位矩形宽度；非空轮廓与 cmap 保证
/// 可以回读，固定度量保证跨平台可复现。
const int kSynthesizedCjkWidth1000 = 1000;
const int kSynthesizedOtherWidth1000 = 500;

/// 是否属于 CJK 区（决定补字时用 1000 还是 500 的 advance）。
///
/// 覆盖：部首/标点 + 假名 + 统一表意文字（U+2E80–U+9FFF）、CJK 兼容表意文字
/// （U+F900–U+FAFF）、CJK 兼容形式（U+FE30–U+FE4F）、全角形式（U+FF00–U+FFEF）、
/// 扩展 B 及以后（U+20000–U+3FFFF）。
bool isCjkCodePoint(int cp) =>
    (cp >= 0x2E80 && cp <= 0x9FFF) ||
    (cp >= 0xF900 && cp <= 0xFAFF) ||
    (cp >= 0xFE30 && cp <= 0xFE4F) ||
    (cp >= 0xFF00 && cp <= 0xFFEF) ||
    (cp >= 0x20000 && cp <= 0x3FFFF);

/// [buildMinimalTtfResult] 的返回值：字节 + 这次到底补了哪些字、用了多宽。
class MinimalTtfResult {
  const MinimalTtfResult({
    required this.bytes,
    required this.codepoints,
    required this.synthesizedCodepoints,
    required this.unmappedCodepoints,
    required this.synthesizedWidth1000,
  });

  /// 合成出来的 TrueType 字节（可直接嵌进 PDF）。
  final Uint8List bytes;

  /// 真正写进 cmap 的码位，字形号 = 首次出现位置 + 1。
  final List<int> codepoints;

  /// 源字体 cmap 缺失、靠补方块字形才进得去 cmap 的码位（includeMissingCodepoints
  /// 为 false 时恒为空）。
  final List<int> synthesizedCodepoints;

  /// 仍然没能进 cmap 的码位（只有 includeMissingCodepoints 为 false 时才可能非空）。
  final List<int> unmappedCodepoints;

  /// 补字码位 -> 本次实际使用的 1/1000 em 宽度（[kSynthesizedCjkWidth1000] 或
  /// [kSynthesizedOtherWidth1000]）。
  final Map<int, int> synthesizedWidth1000;
}

/// 合成一份最小 TrueType，并返回补字明细。
///
/// * 字形 0（.notdef）与每个码位各一个方块字形，字形号 = 码位在 [codepoints] 中的
///   首次出现位置 + 1。
/// * [includeMissingCodepoints] 为 false（默认）时，源字体 cmap 里没有的码位被跳过
///   （与 Python 端子集化的行为一致）；为 true 时，这些码位照样补一个方块字形和一个
///   按 [isCjkCodePoint] 决定的默认 advance（CJK 1000/1000 em，其余 500/1000 em），
///   于是它们也能被回读/检索。字形按对应 advance 合成非空矩形；3 Tr 隐形渲染
///   不改变页面画面。
/// * hmtx 用**源字体真实 advance**（决定排版宽度），head.unitsPerEm 沿用源字体，
///   因此 hmtx 里的数值与源字体的 hmtx 逐字相等；补字码位用上面的默认 advance。
/// * cmap：BMP 码位写 format 4；一旦出现非 BMP 码位，再写一张覆盖全部码位的
///   format 12（否则 getBestCmap 会只看到非 BMP 那张表）。
/// * 表按 tag 升序排列、每张表 4 字节对齐、head.checkSumAdjustment 按规范回填。
MinimalTtfResult buildMinimalTtfResult({
  required FontMetrics src,
  required List<int> codepoints,
  String familyName = 'OCRPDFText',
  bool includeMissingCodepoints = false,
  Map<int, ({int left, int right})> inkBounds = const {},
}) {
  final cps = <int>[];
  final seen = <int>{};
  final synthesized = <int>[];
  final unmapped = <int>[];
  final synthesizedWidth1000 = <int, int>{};
  for (final cp in codepoints) {
    if (!seen.add(cp)) continue;
    if (src.hasCodePoint(cp)) {
      cps.add(cp);
      continue;
    }
    if (!includeMissingCodepoints) {
      unmapped.add(cp);
      continue;
    }
    cps.add(cp);
    synthesized.add(cp);
    synthesizedWidth1000[cp] = isCjkCodePoint(cp)
        ? kSynthesizedCjkWidth1000
        : kSynthesizedOtherWidth1000;
  }
  if (cps.isEmpty) {
    throw ArgumentError(
      'buildMinimalTtf: no codepoint exists in the source font',
    );
  }

  final upem = src.unitsPerEm;
  final numGlyphs = cps.length + 1;

  // hmtx：字形 0 沿用源字体 .notdef 的 advance，其余用对应码位的真实 advance；
  // 补字码位用 1000/500 per 1000 em 换算出来的默认 advance。
  final advanceOfGid = List<int>.filled(numGlyphs, 0);
  advanceOfGid[0] = src.advancesByGid.isNotEmpty
      ? src.advancesByGid[0]
      : upem ~/ 2;
  var advanceWidthMax = advanceOfGid[0];
  for (var i = 0; i < cps.length; i++) {
    final synthWidth = synthesizedWidth1000[cps[i]];
    final adv = synthWidth == null
        ? (src.advanceOf(cps[i]) ?? upem ~/ 2)
        : pyRound(synthWidth * upem / 1000.0);
    if (adv < 0 || adv > 0xFFFF) {
      throw ArgumentError(
        'advance out of range for codepoint ' +
            cps[i].toString() +
            ': ' +
            adv.toString(),
      );
    }
    advanceOfGid[i + 1] = adv;
    if (adv > advanceWidthMax) advanceWidthMax = adv;
  }
  final hmtx = Uint8List(4 * numGlyphs);
  final hmtxBd = ByteData.sublistView(hmtx);
  for (var gid = 0; gid < numGlyphs; gid++) {
    hmtxBd.setUint16(gid * 4, advanceOfGid[gid]);
    final bounds = gid == 0 ? null : inkBounds[cps[gid - 1]];
    if (bounds != null &&
        (bounds.left < -0x7FFF ||
            bounds.right > 0x7FFF ||
            bounds.right <= bounds.left ||
            bounds.right - bounds.left > 0x7FFF)) {
      throw ArgumentError('invalid ink bounds for glyph $gid');
    }
    hmtxBd.setInt16(gid * 4 + 2, bounds?.left ?? 0);
  }

  // glyf / loca：只调整选区轮廓，绝不把轮廓宽度反写到 hmtx。
  // 零 advance（组合符号）仍需非空轮廓；glyf 的坐标是有符号 int16。
  final glyphWidths = <int>[
    for (final advance in advanceOfGid) advance.clamp(1, 0x7FFF),
  ];
  // 保留历史垂直范围：改变它会影响 PDFium 的跨对象换行/阅读顺序推断。
  final yMin = 0;
  final glyphWidthMax = glyphWidths.reduce((a, b) => a > b ? a : b);
  const glyphLength = 34;
  final glyf = Uint8List(glyphLength * numGlyphs);
  for (var gid = 0; gid < numGlyphs; gid++) {
    final bounds = gid == 0 ? null : inkBounds[cps[gid - 1]];
    glyf.setRange(
      gid * glyphLength,
      (gid + 1) * glyphLength,
      _boxGlyph(
        bounds == null ? glyphWidths[gid] : bounds.right - bounds.left,
        upem,
        yMin,
        left: bounds?.left ?? 0,
      ),
    );
  }
  final longLoca = glyf.length ~/ 2 > 0xFFFF;
  final locaStride = longLoca ? 4 : 2;
  final loca = Uint8List(locaStride * (numGlyphs + 1));
  final locaBd = ByteData.sublistView(loca);
  for (var gid = 0; gid <= numGlyphs; gid++) {
    if (longLoca) {
      locaBd.setUint32(gid * 4, gid * glyphLength);
    } else {
      locaBd.setUint16(gid * 2, gid * glyphLength ~/ 2);
    }
  }

  final tables = <String, Uint8List>{
    'head': _headTable(upem, glyphWidthMax, yMin, longLoca),
    'hhea': _hheaTable(
      ascender: src.ascender,
      descender: src.descender,
      advanceWidthMax: advanceWidthMax,
      xMaxExtent: glyphWidthMax,
      minRightSideBearing: advanceOfGid.contains(0) ? -1 : 0,
      numberOfHMetrics: numGlyphs,
    ),
    'maxp': _maxpTable(numGlyphs),
    'hmtx': hmtx,
    'cmap': _cmapTable(cps),
    'glyf': glyf,
    'loca': loca,
    'post': _postTable(),
    'OS/2': _os2Table(src, numGlyphs),
    // PDFium's content generator keys resources by BaseFont. Different cmap
    // subsets must not share a family name or saved PDFs use the wrong cmap.
    'name': _nameTable(familyName),
  };
  if (inkBounds.isNotEmpty) {
    var minLeft = 0,
        maxRight = glyphWidthMax,
        minBearing = 0,
        minRightBearing = 0;
    for (var i = 0; i < cps.length; i++) {
      final bounds = inkBounds[cps[i]];
      if (bounds == null) continue;
      if (bounds.left < minLeft) minLeft = bounds.left;
      if (bounds.right > maxRight) maxRight = bounds.right;
      if (bounds.left < minBearing) minBearing = bounds.left;
      final rsb = advanceOfGid[i + 1] - bounds.right;
      if (rsb < minRightBearing) minRightBearing = rsb;
    }
    final head = ByteData.sublistView(tables['head']!);
    head.setInt16(36, minLeft);
    head.setInt16(40, maxRight);
    final hhea = ByteData.sublistView(tables['hhea']!);
    hhea.setInt16(12, minBearing);
    hhea.setInt16(14, minRightBearing);
    hhea.setInt16(16, maxRight);
  }
  return MinimalTtfResult(
    bytes: _assemble(tables),
    codepoints: List<int>.unmodifiable(cps),
    synthesizedCodepoints: List<int>.unmodifiable(synthesized),
    unmappedCodepoints: List<int>.unmodifiable(unmapped),
    synthesizedWidth1000: Map<int, int>.unmodifiable(synthesizedWidth1000),
  );
}

/// 只要字节的入口（既有调用方与 golden 测试用这个）。
///
/// [includeMissingCodepoints] 默认 false，源字体缺失的码位仍按历史规则跳过；
/// 需要补字明细（哪些字是补的、用了多宽的 advance）时用 [buildMinimalTtfResult]。
Uint8List buildMinimalTtf({
  required FontMetrics src,
  required List<int> codepoints,
  String familyName = 'OCRPDFText',
  bool includeMissingCodepoints = false,
  Map<int, ({int left, int right})> inkBounds = const {},
}) {
  return buildMinimalTtfResult(
    src: src,
    codepoints: codepoints,
    familyName: familyName,
    includeMissingCodepoints: includeMissingCodepoints,
    inkBounds: inkBounds,
  ).bytes;
}

/// 3786825600 = 2024-01-01T00:00:00Z 相对 1904-01-01 的秒数。
const int _kFixedTimestamp = 3786825600;

Uint8List _headTable(int unitsPerEm, int width, int yMin, bool longLoca) {
  final b = Uint8List(54);
  final bd = ByteData.sublistView(b);
  bd.setUint32(0, 0x00010000); // version
  bd.setUint32(4, 0x00010000); // fontRevision 1.0
  bd.setUint32(8, 0); // checkSumAdjustment，_assemble 回填
  bd.setUint32(12, 0x5F0F3CF5); // magicNumber
  bd.setUint16(16, 0x000B); // flags
  bd.setUint16(18, unitsPerEm);
  // LONGDATETIME = 1904-01-01 起的秒数。写死一个确定值（2024-01-01T00:00:00Z 附近），
  // 既保证字节级可复现，又不会被 fontTools 当成「时间戳过低」告警。
  bd.setUint32(20, 0); // created 高位
  bd.setUint32(24, _kFixedTimestamp); // created 低位
  bd.setUint32(28, 0); // modified 高位
  bd.setUint32(32, _kFixedTimestamp); // modified 低位
  // 字体级 bbox 是所有占位矩形的并集，高度保持完整 em，避免选区退化。
  bd.setInt16(36, 0); // xMin
  bd.setInt16(38, yMin);
  bd.setInt16(40, width); // xMax
  bd.setInt16(42, yMin + unitsPerEm); // yMax
  bd.setUint16(44, 0); // macStyle
  bd.setUint16(46, 8); // lowestRecPPEM
  bd.setInt16(48, 2); // fontDirectionHint
  bd.setInt16(50, longLoca ? 1 : 0); // indexToLocFormat
  bd.setInt16(52, 0); // glyphDataFormat
  return b;
}

Uint8List _hheaTable({
  required int ascender,
  required int descender,
  required int advanceWidthMax,
  required int xMaxExtent,
  required int minRightSideBearing,
  required int numberOfHMetrics,
}) {
  final b = Uint8List(36);
  final bd = ByteData.sublistView(b);
  bd.setUint32(0, 0x00010000); // version
  bd.setInt16(4, ascender);
  bd.setInt16(6, descender);
  bd.setInt16(8, 0); // lineGap
  bd.setUint16(10, advanceWidthMax);
  bd.setInt16(12, 0); // minLeftSideBearing
  bd.setInt16(14, minRightSideBearing);
  bd.setInt16(16, xMaxExtent);
  bd.setInt16(18, 1); // caretSlopeRise
  bd.setInt16(20, 0); // caretSlopeRun
  bd.setInt16(22, 0); // caretOffset
  bd.setUint16(34, numberOfHMetrics);
  return b;
}

Uint8List _maxpTable(int numGlyphs) {
  final b = Uint8List(32);
  final bd = ByteData.sublistView(b);
  bd.setUint32(0, 0x00010000); // version 1.0
  bd.setUint16(4, numGlyphs);
  bd.setUint16(6, 4); // maxPoints
  bd.setUint16(8, 1); // maxContours
  bd.setUint16(10, 0); // maxCompositePoints
  bd.setUint16(12, 0); // maxCompositeContours
  bd.setUint16(14, 2); // maxZones
  bd.setUint16(28, 1); // maxComponentElements
  return b;
}

/// post format 3：不含字形名，32 字节定长。
Uint8List _postTable() {
  final b = Uint8List(32);
  final bd = ByteData.sublistView(b);
  bd.setUint32(0, 0x00030000);
  bd.setInt32(4, 0); // italicAngle
  bd.setInt16(8, -100); // underlinePosition
  bd.setInt16(10, 50); // underlineThickness
  return b;
}

Uint8List _os2Table(FontMetrics src, int numGlyphs) {
  final upem = src.unitsPerEm;
  final b = Uint8List(96);
  final bd = ByteData.sublistView(b);
  bd.setUint16(0, 4); // version
  bd.setInt16(2, src.advanceOf(0x20) ?? (upem ~/ 2)); // xAvgCharWidth（字体单位）
  bd.setUint16(4, 400); // usWeightClass
  bd.setUint16(6, 5); // usWidthClass
  bd.setInt16(8, 0); // fsType
  bd.setInt16(10, 65); // ySubscriptXSize
  bd.setInt16(12, 60); // ySubscriptYSize
  bd.setInt16(14, 0); // ySubscriptXOffset
  bd.setInt16(16, 75); // ySubscriptYOffset
  bd.setInt16(18, 65); // ySuperscriptXSize
  bd.setInt16(20, 60); // ySuperscriptYSize
  bd.setInt16(22, 0); // ySuperscriptXOffset
  bd.setInt16(24, 350); // ySuperscriptYOffset
  bd.setInt16(26, 50); // yStrikeoutSize
  bd.setInt16(28, 250); // yStrikeoutPosition
  bd.setInt16(30, 0); // sFamilyClass
  const vendor = 'OCRPDF';
  for (var i = 0; i < 4; i++) {
    bd.setUint8(58 + i, vendor.codeUnitAt(i));
  }
  bd.setUint16(62, 0x0040); // fsSelection: REGULAR
  bd.setUint16(64, 0x0020); // usFirstCharIndex
  bd.setUint16(66, 0xFFFF); // usLastCharIndex
  bd.setInt16(68, src.ascender);
  bd.setInt16(70, src.descender);
  bd.setInt16(72, 0); // sTypoLineGap
  bd.setUint16(74, src.ascender > 0 ? src.ascender : 0);
  bd.setUint16(76, src.descender < 0 ? -src.descender : 0);
  bd.setInt16(86, pyRound(src.capHeight1000 * upem / 1000.0)); // sxHeight
  bd.setInt16(88, pyRound(src.capHeight1000 * upem / 1000.0)); // sCapHeight
  bd.setUint16(90, 0); // usDefaultChar
  bd.setUint16(92, 0x20); // usBreakChar
  bd.setUint16(94, 1); // usMaxContext
  return b;
}

/// name 表：format 0，只有一条 nameID 1（字体家族名），UTF-16BE。
Uint8List _nameTable(String family) {
  final encoded = Uint8List(family.length * 2);
  for (var i = 0; i < family.length; i++) {
    final cu = family.codeUnitAt(i);
    encoded[i * 2] = (cu >> 8) & 0xFF;
    encoded[i * 2 + 1] = cu & 0xFF;
  }
  final b = Uint8List(6 + 12 + encoded.length);
  final bd = ByteData.sublistView(b);
  bd.setUint16(0, 0); // format
  bd.setUint16(2, 1); // count
  bd.setUint16(4, 6 + 12); // stringOffset
  bd.setUint16(6, 3); // platformID
  bd.setUint16(8, 1); // encodingID
  bd.setUint16(10, 0x0409); // languageID
  bd.setUint16(12, 1); // nameID = family
  bd.setUint16(14, encoded.length);
  bd.setUint16(16, 0); // offset
  b.setRange(18, 18 + encoded.length, encoded);
  return b;
}

Uint8List _cmapTable(List<int> cps) {
  final entries = <List<int>>[];
  for (var i = 0; i < cps.length; i++) {
    entries.add(<int>[cps[i], i + 1]);
  }
  final bmp = entries.where((e) => e[0] < 0xFFFF).toList()
    ..sort((a, b) => a[0] - b[0]);
  final hasNonBmp = entries.any((e) => e[0] > 0xFFFF);
  final format4 = _cmapFormat4(bmp);
  final format12 = hasNonBmp
      ? _cmapFormat12(entries.toList()..sort((a, b) => a[0] - b[0]))
      : null;

  final numSubtables = format12 == null ? 1 : 2;
  final headerLength = 4 + 8 * numSubtables;
  final offset4 = headerLength;
  final offset12 = format12 == null ? 0 : offset4 + format4.length;
  final total =
      headerLength + format4.length + (format12 == null ? 0 : format12.length);
  final b = Uint8List(total);
  final bd = ByteData.sublistView(b);
  bd.setUint16(0, 0); // version
  bd.setUint16(2, numSubtables);
  bd.setUint16(4, 3); // platformID Microsoft
  bd.setUint16(6, 1); // encodingID Unicode BMP
  bd.setUint32(8, offset4);
  if (format12 != null) {
    bd.setUint16(12, 3); // platformID Microsoft
    bd.setUint16(14, 10); // encodingID Unicode full repertoire
    bd.setUint32(16, offset12);
  }
  b.setRange(offset4, offset4 + format4.length, format4);
  if (format12 != null) {
    b.setRange(offset12, offset12 + format12.length, format12);
  }
  return b;
}

/// cmap format 4：segments 用 idDelta（同段内码位与字形号同步递增才合并），
/// 末尾补 0xFFFF -> .notdef 的终止段。
Uint8List _cmapFormat4(List<List<int>> sortedBmp) {
  final segments = <List<int>>[]; // [startCode, endCode, idDelta]
  for (final e in sortedBmp) {
    final cp = e[0];
    final gid = e[1];
    final delta = (gid - cp) & 0xFFFF;
    if (segments.isNotEmpty &&
        segments.last[1] == cp - 1 &&
        segments.last[2] == delta) {
      segments.last[1] = cp;
    } else {
      segments.add(<int>[cp, cp, delta]);
    }
  }
  if (segments.isEmpty || segments.last[1] != 0xFFFF) {
    segments.add(<int>[0xFFFF, 0xFFFF, 1]); // 0xFFFF -> glyph 0
  }
  final segCount = segments.length;
  final length = 16 + 8 * segCount;
  final b = Uint8List(length);
  final bd = ByteData.sublistView(b);
  var pow2 = 1;
  var entrySelector = 0;
  while (pow2 * 2 <= segCount) {
    pow2 *= 2;
    entrySelector++;
  }
  bd.setUint16(0, 4); // format
  bd.setUint16(2, length);
  bd.setUint16(4, 0); // language
  bd.setUint16(6, segCount * 2); // segCountX2
  bd.setUint16(8, pow2 * 2); // searchRange
  bd.setUint16(10, entrySelector);
  bd.setUint16(12, segCount * 2 - pow2 * 2); // rangeShift
  var o = 14;
  for (final s in segments) {
    bd.setUint16(o, s[1]);
    o += 2;
  }
  o += 2; // reservedPad
  for (final s in segments) {
    bd.setUint16(o, s[0]);
    o += 2;
  }
  for (final s in segments) {
    bd.setUint16(o, s[2]);
    o += 2;
  }
  for (var i = 0; i < segCount; i++) {
    bd.setUint16(o, 0); // idRangeOffset
    o += 2;
  }
  return b;
}

/// cmap format 12：连续码位且字形号同步递增的合并成一组。
Uint8List _cmapFormat12(List<List<int>> sorted) {
  final groups = <List<int>>[]; // [startCharCode, endCharCode, startGlyphID]
  for (final e in sorted) {
    final cp = e[0];
    final gid = e[1];
    if (groups.isNotEmpty) {
      final g = groups.last;
      final expected = g[2] + (g[1] - g[0]) + 1;
      if (cp == g[1] + 1 && gid == expected) {
        g[1] = cp;
        continue;
      }
    }
    groups.add(<int>[cp, cp, gid]);
  }
  final b = Uint8List(16 + 12 * groups.length);
  final bd = ByteData.sublistView(b);
  bd.setUint16(0, 12); // format
  bd.setUint16(2, 0); // reserved
  bd.setUint32(4, b.length); // length
  bd.setUint32(8, 0); // language
  bd.setUint32(12, groups.length); // nGroups
  for (var i = 0; i < groups.length; i++) {
    final g = groups[i];
    final rec = 16 + i * 12;
    bd.setUint32(rec, g[0]);
    bd.setUint32(rec + 4, g[1]);
    bd.setUint32(rec + 8, g[2]);
  }
  return b;
}

int _tableChecksum(Uint8List data) {
  final padded = (data.length + 3) & ~3;
  var sum = 0;
  for (var i = 0; i < padded; i += 4) {
    var word = 0;
    for (var k = 0; k < 4; k++) {
      final idx = i + k;
      word = (word << 8) | (idx < data.length ? data[idx] : 0);
    }
    sum = (sum + word) & 0xFFFFFFFF;
  }
  return sum;
}

/// 组字体：表按 tag 升序、4 字节对齐、回填 head.checkSumAdjustment。
Uint8List _assemble(Map<String, Uint8List> tables) {
  final tags = tables.keys.toList(growable: false)..sort();
  final numTables = tags.length;
  var total = 12 + 16 * numTables;
  final offsets = <String, int>{};
  for (final tag in tags) {
    offsets[tag] = total;
    total += (tables[tag]!.length + 3) & ~3;
  }
  final out = Uint8List(total);
  final bd = ByteData.sublistView(out);
  bd.setUint32(0, 0x00010000); // sfntVersion
  bd.setUint16(4, numTables);
  var pow2 = 1;
  var entrySelector = 0;
  while (pow2 * 2 <= numTables) {
    pow2 *= 2;
    entrySelector++;
  }
  bd.setUint16(6, pow2 * 16); // searchRange
  bd.setUint16(8, entrySelector);
  bd.setUint16(10, numTables * 16 - pow2 * 16); // rangeShift
  for (var i = 0; i < numTables; i++) {
    final tag = tags[i];
    final data = tables[tag]!;
    final rec = 12 + i * 16;
    for (var k = 0; k < 4; k++) {
      out[rec + k] = tag.codeUnitAt(k);
    }
    bd.setUint32(rec + 4, _tableChecksum(data));
    bd.setUint32(rec + 8, offsets[tag]!);
    bd.setUint32(rec + 12, data.length);
    out.setRange(offsets[tag]!, offsets[tag]! + data.length, data);
  }
  final headOffset = offsets['head'];
  if (headOffset == null) throw StateError('head table is required');
  var fontSum = 0;
  for (var i = 0; i < total; i += 4) {
    fontSum = (fontSum + bd.getUint32(i)) & 0xFFFFFFFF;
  }
  bd.setUint32(headOffset + 8, (0xB1B0AFBA - fontSum) & 0xFFFFFFFF);
  return out;
}
