// 静态码位表自检：与 simhei.ttf 的 readMetrics() 逐码位对账，并核对合成字体逐字节相同。
//
// 这是「文字层注入不再依赖系统字体」的回归门：静态表（lib/pdf/font_coverage.dart）与
// 母字体读出来的度量必须完全等价，否则一旦母字体缺席（Android / iOS / macOS / Linux），
// 注入结果就会与传 fontPath 时不同。
//
// 母字体不可用时（没有 simhei.ttf 的机器）对账部分跳过——静态表本身的结构自检照常跑，
// 因为那正是不依赖母字体的那条路。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_ocr/pdf/font_coverage.dart';
import 'package:flutter_ocr/pdf/ttf_builder.dart';
import 'package:flutter_test/flutter_test.dart';

import 'golden_io.dart';

/// 对账用的母字体：优先用 golden 夹具里记录的路径，其次 Windows 的默认安装位置。
String? _sourceFontPath() {
  try {
    final p = loadFixtureMap('golden_metrics.json')['font_path'] as String?;
    if (p != null && File(p).existsSync()) return p;
  } on Object {
    // 夹具缺失就继续走下面的默认路径。
  }
  const fallback = r'C:\Windows\Fonts\simhei.ttf';
  return File(fallback).existsSync() ? fallback : null;
}

void main() {
  final fontPath = _sourceFontPath();
  final skipReason = fontPath == null
      ? '母字体不可用（本机没有 simhei.ttf）：静态表与母字体的对账跳过'
      : null;

  group('静态码位表结构', () {
    test('三元组长度、升序、互不重叠', () {
      expect(kCoverageRuns.length % 3, 0);
      var prevEnd = -1;
      for (var i = 0; i < kCoverageRuns.length; i += 3) {
        final start = kCoverageRuns[i];
        final end = kCoverageRuns[i + 1];
        final advance = kCoverageRuns[i + 2];
        expect(start, lessThanOrEqualTo(end), reason: '区间 ' + i.toString());
        expect(start, greaterThan(prevEnd), reason: '区间 ' + i.toString() + ' 与上一段重叠');
        expect(advance, greaterThan(0), reason: '区间 ' + i.toString() + ' 的 advance');
        prevEnd = end;
      }
    });

    test('码位总数等于导出的 28522', () {
      expect(coveredCodePointCount, kStaticCodePointCount);
      expect(kStaticCodePointCount, 28522);
    });

    test('isCovered / advanceOf 的语义', () {
      expect(isCovered(0x20), isTrue);
      expect(advanceOf(0x20), 128);
      expect(isCovered(0x41), isTrue);
      expect(advanceOf(0x41), 128);
      expect(isCovered(0x4E2D), isTrue); // 中
      expect(advanceOf(0x4E2D), 256);
      expect(isCovered(0xFFE5), isTrue); // ￥
      expect(isCovered(0x00B2), isFalse); // ²：simhei 的 cmap 里没有
      expect(advanceOf(0x00B2), isNull);
      expect(isCovered(0x0), isFalse);
      expect(isCovered(0x1F600), isFalse); // 非 BMP 表情：simhei 没有
    });

    test('staticFontMetrics 的标量与常量一致', () {
      final m = staticFontMetrics;
      expect(m.unitsPerEm, kStaticUnitsPerEm);
      expect(m.ascender, kStaticAscender);
      expect(m.descender, kStaticDescender);
      expect(m.unitsPerEm, 256);
      expect(m.ascender, 220);
      expect(m.descender, -36);
      expect(m.ascent1000, 859);
      expect(m.descent1000, -141);
      expect(m.capHeight1000, 688);
      expect(m.numGlyphs, kStaticCodePointCount + 1);
      expect(m.advancesByGid.length, kStaticCodePointCount + 1);
      expect(m.advancesByGid[0], kStaticNotdefAdvance);
      expect(m.hasCodePoint(0x4E2D), isTrue);
      expect(m.advanceOf(0x4E2D), 256);
      expect(m.width1000Of(0x4E2D), 1000);
      expect(m.width1000Of(0x41), 500);
      expect(m.width1000Of(0x00B2), 1000);
      expect(m.width1000('中'), 1000);
      expect(m.width1000(''), 1000);
    });
  });

  group('与 simhei.ttf 的 readMetrics() 对账', () {
    test('标量度量相等', () {
      final src = readMetrics(File(fontPath!).readAsBytesSync());
      final dst = staticFontMetrics;
      expect(dst.unitsPerEm, src.unitsPerEm);
      expect(dst.ascender, src.ascender);
      expect(dst.descender, src.descender);
      expect(dst.ascent1000, src.ascent1000);
      expect(dst.descent1000, src.descent1000);
      expect(dst.capHeight1000, src.capHeight1000);
      expect(dst.advancesByGid[0], src.advancesByGid[0]);
      expect(dst.advanceOf(0x20), src.advanceOf(0x20));
    }, skip: skipReason);

    test('码位集合与每个码位的 advance 逐一相等', () {
      final src = readMetrics(File(fontPath!).readAsBytesSync());
      final dst = staticFontMetrics;
      expect(dst.cmap.length, src.cmap.length);

      var missing = 0;
      var extra = 0;
      var advanceDiff = 0;
      for (final cp in src.cmap.keys) {
        if (!dst.hasCodePoint(cp)) missing++;
      }
      for (final cp in dst.cmap.keys) {
        if (!src.hasCodePoint(cp)) extra++;
      }
      // 静态表里所有码位（含区间展开）逐个核对 advance。
      for (var i = 0; i < kCoverageRuns.length; i += 3) {
        for (var cp = kCoverageRuns[i]; cp <= kCoverageRuns[i + 1]; cp++) {
          if (dst.advanceOf(cp) != src.advanceOf(cp)) advanceDiff++;
        }
      }
      expect(missing, 0, reason: '静态表缺少母字体的码位');
      expect(extra, 0, reason: '静态表多出母字体没有的码位');
      expect(advanceDiff, 0, reason: '静态表的 advance 与母字体不同');
    }, skip: skipReason);

    test('同码位集合合成出的 TrueType 逐字节相同', () {
      final src = readMetrics(File(fontPath!).readAsBytesSync());
      const text = '中文测试 ABC 0123 abc ，。！？·—②'
          'αβγАБВ　￥％…　一二三龥²';
      final codepoints = <int>[];
      final seen = <int>{};
      for (final cp in text.runes) {
        if (seen.add(cp)) codepoints.add(cp);
      }
      for (final includeMissing in <bool>[true, false]) {
        final fromFont = buildMinimalTtfResult(
          src: src,
          codepoints: codepoints,
          includeMissingCodepoints: includeMissing,
        );
        final fromTable = buildMinimalTtfResult(
          src: staticFontMetrics,
          codepoints: codepoints,
          includeMissingCodepoints: includeMissing,
        );
        expect(fromTable.bytes, fromFont.bytes,
            reason: 'includeMissingCodepoints=' + includeMissing.toString());
        expect(fromTable.codepoints, fromFont.codepoints);
        expect(fromTable.synthesizedCodepoints, fromFont.synthesizedCodepoints);
        expect(fromTable.unmappedCodepoints, fromFont.unmappedCodepoints);
        expect(fromTable.synthesizedWidth1000, fromFont.synthesizedWidth1000);
        expect(fromFont.bytes, isA<Uint8List>());
      }
    }, skip: skipReason);
  });
}
