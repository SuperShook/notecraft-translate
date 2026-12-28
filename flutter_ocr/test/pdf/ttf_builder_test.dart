// 最小 TrueType 合成器的纯 Dart 单测。
//
// 产物落到 .tmp/fixtures/dart_minimal.ttf，随后由带 fontTools 的 Python 侧再断言
// 一遍（脚本不落盘，见交付报告里的命令）。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_ocr/pdf/layout.dart';
import 'package:flutter_ocr/pdf/ttf_builder.dart';
import 'package:flutter_test/flutter_test.dart';

import 'golden_io.dart';

Map<String, dynamic> _tables(Uint8List ttf) {
  final bd = ByteData.sublistView(ttf);
  final numTables = bd.getUint16(4);
  final out = <String, dynamic>{};
  for (var i = 0; i < numTables; i++) {
    final rec = 12 + i * 16;
    final tag = String.fromCharCodes(ttf, rec, rec + 4);
    out[tag] = <String, int>{
      'offset': bd.getUint32(rec + 8),
      'length': bd.getUint32(rec + 12),
      'checksum': bd.getUint32(rec + 4),
    };
  }
  return out;
}

int _sum32(Uint8List data, {int limit = -1}) {
  final end = limit < 0 ? data.length : limit;
  final bd = ByteData.sublistView(data);
  var sum = 0;
  for (var i = 0; i + 4 <= end; i += 4) {
    sum = (sum + bd.getUint32(i)) & 0xFFFFFFFF;
  }
  return sum;
}

/// 按 spans.json 的**原始** span 文本收集唯一码位（首次出现顺序）。
/// Python 端 _core.py 就是从原始 text 收集 chars 的（清洗后文本的顺序恰好相同，
/// 已在 golden 上验证过）。
List<int> _codepointsInOrder() {
  final spans = (loadFixtureJson('spans.json') as List)
      .first as Map<String, dynamic>;
  final seen = <int>{};
  final cps = <int>[];
  for (final span in (spans['spans'] as List).cast<Map<String, dynamic>>()) {
    final text = span['text'] as String;
    for (final cp in text.runes) {
      if (seen.add(cp)) cps.add(cp);
    }
  }
  return cps;
}

void main() {
  // pyRound 是纯数学，不依赖私有 golden：放在最前面，缺夹具也照常跑。
  group('pyRound 与 Python round() 一致', () {
    test('恰好 .5 时向偶数取整', () {
      expect(pyRound(0.5), 0);
      expect(pyRound(1.5), 2);
      expect(pyRound(2.5), 2);
      expect(pyRound(-0.5), 0);
      expect(pyRound(-2.5), -2);
      expect(pyRound(562.5), 562); // 144 * 1000 / 256
      expect(pyRound(859.375), 859);
      expect(pyRound(-140.625), -141);
      expect(pyRound(687.5), 688);
      expect(pyRound(0.0), 0);
    });
  });

  // golden 夹具是私有导出的，没有入库；缺失时只跳过依赖它的那组，
  // 不要让整份文件加载失败把上面的纯数学用例一起屏蔽掉。
  final metricsGolden = tryLoadFixtureMap('golden_metrics.json');
  final fontGolden = tryLoadFixtureMap('golden_font.json');
  final fontPath =
      metricsGolden == null ? null : metricsGolden['font_path'] as String?;
  final hasFont = fontPath != null && File(fontPath).existsSync();
  if (!hasFont || fontGolden == null) {
    group('buildMinimalTtf', () {
      test('需要私有 golden 夹具', () {},
          skip: '缺少 golden_metrics.json / 字体文件 / golden_font.json');
    });
    return;
  }
  final src = readMetrics(File(fontPath).readAsBytesSync());

  group('buildMinimalTtf', () {
    final cps = _codepointsInOrder();
    final ttf = buildMinimalTtf(src: src, codepoints: cps);
    final outPath = fixturePath('spans.json').replaceAll('spans.json', 'dart_minimal.ttf');

    test('唯一码位收集与 golden 的 chars 一致', () {
      expect(cps.length, 135); // 含 simhei 没有的 U+00B2
      final chars = (fontGolden['chars'] as List).cast<String>();
      expect(chars.length, fontGolden['glyph_count']); // 134
      final present = cps.where((cp) => src.hasCodePoint(cp)).toList();
      expect(present.length, 134);
      expect(present.map(String.fromCharCode).toList(), chars);
    });

    test('字节数 < 8KB，且落盘到 .tmp/fixtures/dart_minimal.ttf', () {
      File(outPath).writeAsBytesSync(ttf);
      final written = File(outPath).lengthSync();
      final pythonSubset = (fontGolden['subset_bytes_len'] as num).toInt();
      print('dart_minimal.ttf bytes=' +
          ttf.length.toString() +
          ' (written ' +
          written.toString() +
          '), python_subset.ttf bytes=' +
          pythonSubset.toString() +
          ', glyphs=' +
          cps.where(src.hasCodePoint).length.toString() +
          ' (+1 .notdef)');
      expect(written, ttf.length);
      expect(ttf.length, lessThan(8 * 1024));
    });

    test('同样的输入产生逐字节相同的字体（可复现）', () {
      final again = buildMinimalTtf(src: src, codepoints: cps);
      expect(again.length, ttf.length);
      for (var i = 0; i < ttf.length; i++) {
        if (again[i] != ttf[i]) {
          fail('字节 ' + i.toString() + ' 不同: ' +
              again[i].toString() + ' != ' + ttf[i].toString());
        }
      }
    });

    test('表目录：tag 升序、4 字节对齐、每张表校验和正确', () {
      final bd = ByteData.sublistView(ttf);
      expect(bd.getUint32(0), 0x00010000);
      final tables = _tables(ttf);
      expect(tables.keys.toList(), <String>[
        'OS/2', 'cmap', 'glyf', 'head', 'hhea', 'hmtx', 'loca', 'maxp', 'name',
        'post',
      ]);
      expect(bd.getUint16(4), tables.length);
      for (final entry in tables.entries) {
        final rec = entry.value as Map<String, int>;
        final offset = rec['offset']!;
        final length = rec['length']!;
        expect(offset % 4, 0, reason: entry.key + ' 未 4 字节对齐');
        expect(offset + length, lessThanOrEqualTo(ttf.length));
        final data = Uint8List.sublistView(ttf, offset, offset + length);
        if (entry.key == 'head') {
          // 规范：head 的目录校验和必须在 checkSumAdjustment = 0 的前提下计算
          final zeroed = Uint8List.fromList(data);
          for (var k = 8; k < 12; k++) {
            zeroed[k] = 0;
          }
          expect(rec['checksum'], _tableChecksumForTest(zeroed),
              reason: 'head 校验和（adjustment 置 0）');
          expect(bd.getUint32(offset + 8), isNot(0),
              reason: 'checkSumAdjustment 应已回填');
          continue;
        }
        expect(rec['checksum'], _tableChecksumForTest(data),
            reason: entry.key + ' 校验和');
      }
      // 全文件校验和（含 head.checkSumAdjustment）必须是魔数
      expect(_sum32(ttf), 0xB1B0AFBA);
    });

    test('每个 glyph 都是 1 个简单轮廓 + 4 个点（方块）', () {
      final tables = _tables(ttf);
      final glyfRec = tables['glyf'] as Map<String, int>;
      final locaRec = tables['loca'] as Map<String, int>;
      final headRec = tables['head'] as Map<String, int>;
      final bd = ByteData.sublistView(ttf);
      final numGlyphs = bd.getUint16(
        (tables['maxp'] as Map<String, int>)['offset']! + 4,
      );
      // U+00B2 不在源字体里，会被跳过，所以字形数 = 134 + 1
      expect(numGlyphs, cps.where(src.hasCodePoint).length + 1);
      expect(
        bd.getInt16(headRec['offset']! + 50),
        0,
        reason: 'indexToLocFormat=short',
      );
      final offsets = <int>[];
      for (var gid = 0; gid <= numGlyphs; gid++) {
        offsets.add(bd.getUint16(locaRec['offset']! + gid * 2) * 2);
      }
      expect(offsets.last, glyfRec['length']);
      final upem = src.unitsPerEm;
      for (var gid = 0; gid < numGlyphs; gid++) {
        // int16 增量 + 4 点：34 字节定长（早先是 1x1 单位的 26 字节短向量版）
        expect(
          offsets[gid + 1] - offsets[gid],
          34,
          reason: 'glyph ' + gid.toString() + ' 长度',
        );
        final at = glyfRec['offset']! + offsets[gid];
        expect(
          bd.getInt16(at),
          1,
          reason: 'glyph ' + gid.toString() + ' contours',
        );
        expect(
          bd.getUint16(at + 10),
          3,
          reason: 'glyph ' + gid.toString() + ' endPtsOfContours[0]',
        );
        expect(
          bd.getUint16(at + 12),
          0,
          reason: 'glyph ' + gid.toString() + ' instructionLength',
        );
        // 选区宽度跟随原有 advance，高度和基线沿用原有一 em 范围。
        const yMin = 0;
        final advance = readMetrics(ttf).advancesByGid[gid];
        expect(bd.getInt16(at + 2), 0, reason: 'glyph xMin');
        expect(bd.getInt16(at + 4), yMin, reason: 'glyph yMin');
        expect(
          bd.getInt16(at + 6),
          advance.clamp(1, 0x7FFF),
          reason: 'glyph width = advance',
        );
        expect(bd.getInt16(at + 8), yMin + upem, reason: 'glyph height = em');
      }
      // head bbox 是轮廓并集，不能退化成 1x1 单位。
      const yMin = 0;
      final widthMax = readMetrics(ttf).advancesByGid
          .map((a) => a.clamp(1, 0x7FFF))
          .reduce((a, b) => a > b ? a : b);
      expect(bd.getInt16(headRec['offset']! + 36), 0, reason: 'head.xMin');
      expect(bd.getInt16(headRec['offset']! + 38), yMin, reason: 'head.yMin');
      expect(
        bd.getInt16(headRec['offset']! + 40),
        widthMax,
        reason: 'head.xMax',
      );
      expect(
        bd.getInt16(headRec['offset']! + 42),
        yMin + upem,
        reason: 'head.height = em',
      );
    });

    test('回读合成字体：cmap 覆盖全部码位、hmtx 与源字体逐字相等', () {
      final round = readMetrics(ttf);
      expect(round.unitsPerEm, src.unitsPerEm);
      expect(round.ascent1000, fontGolden['ascent1000']);
      expect(round.descent1000, fontGolden['descent1000']);
      expect(round.capHeight1000, fontGolden['cap_height1000']);
      expect(round.numGlyphs, cps.where(src.hasCodePoint).length + 1);
      final cids = (fontGolden['cid'] as Map).cast<String, dynamic>();
      var gid = 0;
      for (var i = 0; i < cps.length; i++) {
        final cp = cps[i];
        if (!src.hasCodePoint(cp)) {
          // 源字体没有的码位被跳过，不占字形号（与 Python 端子集化一致）
          expect(round.hasCodePoint(cp), isFalse);
          continue;
        }
        gid += 1;
        expect(round.glyphIdOf(cp), gid, reason: 'gid of U+' + cp.toRadixString(16));
        expect(round.glyphIdOf(cp), cids[String.fromCharCode(cp)],
            reason: 'cid 顺序 of U+' + cp.toRadixString(16));
        expect(round.advanceOf(cp), src.advanceOf(cp),
            reason: 'hmtx advance of U+' + cp.toRadixString(16));
        expect(round.width1000(String.fromCharCode(cp)),
            src.width1000(String.fromCharCode(cp)));
      }
      // 缺字不再出现在合成字体里
      expect(round.hasCodePoint(0xB2), isFalse);
    });
  });

  group('buildMinimalTtf: 非 BMP 码位走 cmap format 12', () {
    test('format 4 + format 12 同时存在且都能反查', () {
      final fake = FontMetrics(
        unitsPerEm: 1000,
        ascender: 800,
        descender: -200,
        numberOfHMetrics: 4,
        cmap: <int, int>{0x41: 1, 0x4E2D: 2, 0x20000: 3},
        advancesByGid: <int>[500, 600, 1000, 1000],
        ascent1000: 800,
        descent1000: -200,
        capHeight1000: 700,
      );
      final ttf = buildMinimalTtf(
          src: fake, codepoints: <int>[0x41, 0x4E2D, 0x20000, 0xB2]);
      final round = readMetrics(ttf);
      expect(round.hasCodePoint(0x41), isTrue);
      expect(round.hasCodePoint(0x4E2D), isTrue);
      expect(round.hasCodePoint(0x20000), isTrue);
      expect(round.hasCodePoint(0xB2), isFalse, reason: '源字体没有 U+00B2');
      expect(round.glyphIdOf(0x20000), 3);
      expect(round.advanceOf(0x20000), 1000);
      expect(round.numGlyphs, 4);
      // 两张子表都在
      final tables = _tables(ttf);
      final cmapRec = tables['cmap'] as Map<String, int>;
      final bd = ByteData.sublistView(ttf);
      final numSubtables = bd.getUint16(cmapRec['offset']! + 2);
      expect(numSubtables, 2);
      final formats = <int>[];
      for (var i = 0; i < numSubtables; i++) {
        final rec = cmapRec['offset']! + 4 + i * 8;
        formats.add(bd.getUint16(cmapRec['offset']! + bd.getUint32(rec + 4)));
      }
      expect(formats, <int>[4, 12]);
      // 全文件校验和依然正确
      expect(_sum32(ttf), 0xB1B0AFBA);
      expect(ttf.length, lessThan(8 * 1024));
    });

    test('源字体一个码位都没有时报错', () {
      expect(
          () => buildMinimalTtf(src: src, codepoints: <int>[0x10FFFF]),
          throwsArgumentError);
    });
  });
}

int _tableChecksumForTest(Uint8List data) {
  var word = 0;
  var count = 0;
  var sum = 0;
  for (var i = 0; i < data.length; i++) {
    word = (word << 8) | data[i];
    count++;
    if (count == 4) {
      sum = (sum + word) & 0xFFFFFFFF;
      word = 0;
      count = 0;
    }
  }
  if (count > 0) {
    while (count < 4) {
      word = (word << 8) | 0;
      count++;
    }
    sum = (sum + word) & 0xFFFFFFFF;
  }
  return sum;
}
