// 静态字体度量与码位覆盖表 —— 由 simhei.ttf 一次性导出，运行时不再读任何字体文件。
//
// 为什么要这张表：文字层不嵌母字体的字形（真正嵌进 PDF 的是我们合成的占位方块字形，
// 实测 /FontFile3 只有几百字节，母字体 simhei.ttf 是 9.29 MB），母字体只被用来回答两件事：
//   1. 哪些 Unicode 码位要收（cmap）；
//   2. 度量：head.unitsPerEm / hhea.ascender,descender / 每个码位的 advance。
// 这两样都是静态事实数据，写进代码即可。于是 Android / iOS / macOS / Linux 上不再需要
// 系统里存在 simhei.ttf，也不再有任何以母字体存在为前提的启动条件。
//
// 表里有什么：只有字符集合（码位区间 + 每个码位的 advance，字体单位）与几个标量度量，
// 不含任何字形轮廓，也不含字体程序（fpgm/prep/cvt）、name 表、cmap 表结构。它因此不是
// 字体文件的副本，只是字符集合（事实数据），不涉及字体再分发。
//
// 生成步骤（一次性，在装有母字体的机器上执行；换母字体时照做）：
//   1. 用 ttf_builder.dart 的 readMetrics() 读母字体（纯 Dart，与运行时同一份解析代码）；
//   2. 把 cmap 的码位升序排列，连续码位且 advance 相同的压成一个 [start, end, advance]
//      三元组（simhei 恰好只需 167 组：整个字体只有 128 与 256 两种 advance）；
//   3. 把 head/hhea/OS/2 的原始度量写成下面的常量，三元组原样写进 kCoverageRuns。
// test/pdf/font_coverage_test.dart 会在母字体可用的机器上核对这张表与 readMetrics() 逐码位
// 完全一致（码位总数、每个码位的 advance、全部标量度量），并核对合成字体逐字节相同。

import 'layout.dart';
import 'ttf_builder.dart';

/// 母字体 head.unitsPerEm。
const int kStaticUnitsPerEm = 256;

/// 母字体 hhea.ascender（字体单位）。
const int kStaticAscender = 220;

/// 母字体 hhea.descender（字体单位，负值）。
const int kStaticDescender = -36;

/// 母字体 OS/2.sCapHeight（字体单位；0 表示母字体的 OS/2 里没有该字段）。
const int kStaticCapHeight = 176;

/// 母字体字形 0（.notdef）的 advance（hmtx[0]）。合成字体的字形 0 沿用它。
const int kStaticNotdefAdvance = 256;

/// 母字体 cmap 的码位总数（表的自检基准；与 simhei.ttf 完全一致）。
const int kStaticCodePointCount = 28522;

/// 覆盖区间表：每 3 个整数一组 [起始码位, 结束码位(含), advance(字体单位)]，
/// 按起始码位升序、区间互不重叠。
const List<int> kCoverageRuns = <int>[
  // 起始码位, 结束码位(含), advance（字体单位）
  0x0020, 0x007E, 128,
  0x00A4, 0x00A4, 256,
  0x00A7, 0x00A8, 256,
  0x00B0, 0x00B1, 256,
  0x00B7, 0x00B7, 256,
  0x00D7, 0x00D7, 256,
  0x00E0, 0x00E1, 128,
  0x00E8, 0x00EA, 128,
  0x00EC, 0x00ED, 128,
  0x00F2, 0x00F3, 128,
  0x00F7, 0x00F7, 256,
  0x00F9, 0x00FA, 128,
  0x00FC, 0x00FC, 128,
  0x0101, 0x0101, 128,
  0x0113, 0x0113, 128,
  0x011B, 0x011B, 128,
  0x012B, 0x012B, 128,
  0x0144, 0x0144, 128,
  0x0148, 0x0148, 128,
  0x014D, 0x014D, 128,
  0x016B, 0x016B, 128,
  0x01CE, 0x01CE, 128,
  0x01D0, 0x01D0, 128,
  0x01D2, 0x01D2, 128,
  0x01D4, 0x01D4, 128,
  0x01D6, 0x01D6, 128,
  0x01D8, 0x01D8, 128,
  0x01DA, 0x01DA, 128,
  0x01DC, 0x01DC, 128,
  0x01F9, 0x01F9, 128,
  0x0251, 0x0251, 128,
  0x0261, 0x0261, 128,
  0x02C7, 0x02C7, 256,
  0x02C9, 0x02CB, 256,
  0x02D9, 0x02D9, 256,
  0x0391, 0x03A1, 256,
  0x03A3, 0x03A9, 256,
  0x03B1, 0x03C1, 256,
  0x03C3, 0x03C9, 256,
  0x0401, 0x0401, 256,
  0x0410, 0x044F, 256,
  0x0451, 0x0451, 256,
  0x2010, 0x2010, 256,
  0x2013, 0x2016, 256,
  0x2018, 0x2019, 256,
  0x201C, 0x201D, 256,
  0x2025, 0x2026, 256,
  0x2030, 0x2030, 256,
  0x2032, 0x2033, 256,
  0x2035, 0x2035, 256,
  0x203B, 0x203B, 256,
  0x20AC, 0x20AC, 256,
  0x2103, 0x2103, 256,
  0x2105, 0x2105, 256,
  0x2109, 0x2109, 256,
  0x2116, 0x2116, 256,
  0x2121, 0x2121, 256,
  0x2160, 0x216B, 256,
  0x2170, 0x2179, 256,
  0x2190, 0x2193, 256,
  0x2196, 0x2199, 256,
  0x2208, 0x2208, 256,
  0x220F, 0x220F, 256,
  0x2211, 0x2211, 256,
  0x2215, 0x2215, 256,
  0x221A, 0x221A, 256,
  0x221D, 0x2220, 256,
  0x2223, 0x2223, 256,
  0x2225, 0x2225, 256,
  0x2227, 0x222B, 256,
  0x222E, 0x222E, 256,
  0x2234, 0x2237, 256,
  0x223D, 0x223D, 256,
  0x2248, 0x2248, 256,
  0x224C, 0x224C, 256,
  0x2252, 0x2252, 256,
  0x2260, 0x2261, 256,
  0x2264, 0x2267, 256,
  0x226E, 0x226F, 256,
  0x2295, 0x2295, 256,
  0x2299, 0x2299, 256,
  0x22A5, 0x22A5, 256,
  0x22BF, 0x22BF, 256,
  0x2312, 0x2312, 256,
  0x2460, 0x2469, 256,
  0x2474, 0x249B, 256,
  0x2500, 0x254B, 256,
  0x2550, 0x2573, 256,
  0x2581, 0x258F, 256,
  0x2593, 0x2595, 256,
  0x25A0, 0x25A1, 256,
  0x25B2, 0x25B3, 256,
  0x25BC, 0x25BD, 256,
  0x25C6, 0x25C7, 256,
  0x25CB, 0x25CB, 256,
  0x25CE, 0x25CF, 256,
  0x25E2, 0x25E5, 256,
  0x2605, 0x2606, 256,
  0x2609, 0x2609, 256,
  0x2640, 0x2640, 256,
  0x2642, 0x2642, 256,
  0x2E81, 0x2E81, 256,
  0x2E84, 0x2E84, 256,
  0x2E88, 0x2E88, 256,
  0x2E8B, 0x2E8C, 256,
  0x2E97, 0x2E97, 256,
  0x2EA7, 0x2EA7, 256,
  0x2EAA, 0x2EAA, 256,
  0x2EAE, 0x2EAE, 256,
  0x2EB3, 0x2EB3, 256,
  0x2EB6, 0x2EB7, 256,
  0x2EBB, 0x2EBB, 256,
  0x2ECA, 0x2ECA, 256,
  0x2FF0, 0x2FFB, 256,
  0x3000, 0x3003, 256,
  0x3005, 0x3017, 256,
  0x301D, 0x301E, 256,
  0x3021, 0x3029, 256,
  0x303E, 0x303E, 256,
  0x3041, 0x3093, 256,
  0x309B, 0x309E, 256,
  0x30A1, 0x30F6, 256,
  0x30FC, 0x30FE, 256,
  0x3105, 0x3129, 256,
  0x3220, 0x3229, 256,
  0x3231, 0x3231, 256,
  0x32A3, 0x32A3, 256,
  0x338E, 0x338F, 256,
  0x339C, 0x339E, 256,
  0x33A1, 0x33A1, 256,
  0x33C4, 0x33C4, 256,
  0x33CE, 0x33CE, 256,
  0x33D1, 0x33D2, 256,
  0x33D5, 0x33D5, 256,
  0x3400, 0x4DB5, 256,
  0x4E00, 0x9FA5, 256,
  0xE78D, 0xE796, 256,
  0xE7C7, 0xE7C7, 128,
  0xE816, 0xE818, 256,
  0xE81E, 0xE81E, 256,
  0xE826, 0xE826, 256,
  0xE82B, 0xE82C, 256,
  0xE831, 0xE832, 256,
  0xE83B, 0xE83B, 256,
  0xE843, 0xE843, 256,
  0xE854, 0xE855, 256,
  0xE864, 0xE864, 256,
  0xF92C, 0xF92C, 256,
  0xF979, 0xF979, 256,
  0xF995, 0xF995, 256,
  0xF9E7, 0xF9E7, 256,
  0xF9F1, 0xF9F1, 256,
  0xFA0C, 0xFA0F, 256,
  0xFA11, 0xFA11, 256,
  0xFA13, 0xFA14, 256,
  0xFA18, 0xFA18, 256,
  0xFA1F, 0xFA21, 256,
  0xFA23, 0xFA24, 256,
  0xFA27, 0xFA29, 256,
  0xFE30, 0xFE31, 256,
  0xFE33, 0xFE44, 256,
  0xFE49, 0xFE52, 256,
  0xFE54, 0xFE57, 256,
  0xFE59, 0xFE66, 256,
  0xFE68, 0xFE6B, 256,
  0xFF01, 0xFF5E, 256,
  0xFFE0, 0xFFE5, 256,
];

/// 表里覆盖的码位总数（按区间累加，等于 kStaticCodePointCount）。
int get coveredCodePointCount {
  var total = 0;
  for (var i = 0; i < kCoverageRuns.length; i += 3) {
    total += kCoverageRuns[i + 1] - kCoverageRuns[i] + 1;
  }
  return total;
}

/// codePoint 是否在覆盖表里（对应 FontMetrics.hasCodePoint）。
bool isCovered(int codePoint) => _runIndexOf(codePoint) >= 0;

/// codePoint 的 advance（字体单位）；不在表里时为 null（对应 FontMetrics.advanceOf）。
int? advanceOf(int codePoint) {
  final i = _runIndexOf(codePoint);
  return i < 0 ? null : kCoverageRuns[i + 2];
}

/// 二分定位码位所在的区间，返回该区间在 kCoverageRuns 里的起始下标；没有则 -1。
int _runIndexOf(int codePoint) {
  var lo = 0;
  var hi = kCoverageRuns.length ~/ 3 - 1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    final start = kCoverageRuns[mid * 3];
    final end = kCoverageRuns[mid * 3 + 1];
    if (codePoint < start) {
      hi = mid - 1;
    } else if (codePoint > end) {
      lo = mid + 1;
    } else {
      return mid * 3;
    }
  }
  return -1;
}

/// 母字体度量的静态替身：字段与 readMetrics() 读出来的完全一致，
/// 因此用同一个 buildMinimalTtfResult() 合成出的 TrueType 逐字节相同。
///
/// 顶层 final 惰性初始化：只有真的要盖章（真的要造字体）时才建这张 map。
final FontMetrics staticFontMetrics = _buildStaticFontMetrics();

FontMetrics _buildStaticFontMetrics() {
  final ascent1000 = _ascent1000();
  final cmap = <int, int>{};
  final advances = <int>[kStaticNotdefAdvance];
  var gid = 1;
  for (var i = 0; i < kCoverageRuns.length; i += 3) {
    final advance = kCoverageRuns[i + 2];
    for (var cp = kCoverageRuns[i]; cp <= kCoverageRuns[i + 1]; cp++) {
      cmap[cp] = gid++;
      advances.add(advance);
    }
  }
  return FontMetrics(
    unitsPerEm: kStaticUnitsPerEm,
    ascender: kStaticAscender,
    descender: kStaticDescender,
    numberOfHMetrics: advances.length,
    cmap: cmap,
    advancesByGid: advances,
    ascent1000: ascent1000,
    descent1000: _descent1000(),
    capHeight1000: _capHeight1000(ascent1000),
    unitsPerEmSource: 'static-table',
  );
}

// 下面三个换算与 readMetrics() 逐字相同：先取回退链上的第一个非零值，
// 再用 pyRound 折到 1/1000 em（Python round 语义，.5 时向偶数取整）。

int _ascent1000() {
  final raw = kStaticAscender != 0 ? kStaticAscender : 220;
  return pyRound(raw * 1000.0 / kStaticUnitsPerEm);
}

int _descent1000() {
  final raw = kStaticDescender != 0 ? kStaticDescender : -36;
  return pyRound(raw * 1000.0 / kStaticUnitsPerEm);
}

int _capHeight1000(int ascent1000) {
  if (kStaticCapHeight == 0) return (ascent1000 * 0.8).truncate();
  return pyRound(kStaticCapHeight * 1000.0 / kStaticUnitsPerEm);
}
