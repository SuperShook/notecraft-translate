// 逐值对账：Dart 排版数学 vs Python 参考实现产出的 golden。
//
// golden 来源（只读，由 Python 执行者生成）：
//   .tmp/fixtures/golden_metrics.json  readMetrics 的真值
//   .tmp/fixtures/golden_font.json     FontSubset 的 ascent/descent/cap/width1000
//   .tmp/fixtures/golden_layout.json   layout_span 的逐 glyph 真值
import 'dart:io';

import 'package:flutter_ocr/pdf/layout.dart';
import 'package:flutter_ocr/pdf/ttf_builder.dart';
import 'package:flutter_test/flutter_test.dart';

import 'golden_io.dart';

double _maxAbsX = 0;
double _maxAbsY = 0;

void main() {
  // 整份文件都依赖私有 golden。缺失时注册一条 skip 占位，
  // 而不是在 main() 顶层抛 StateError（那会让 flutter test 报「加载失败」）。
  final metricsRaw = tryLoadFixtureMap('golden_metrics.json');
  final fontRaw = tryLoadFixtureMap('golden_font.json');
  final layoutRaw = tryLoadFixtureMap('golden_layout.json');
  final fontPathRaw =
      metricsRaw == null ? null : metricsRaw['font_path'] as String?;
  if (metricsRaw == null ||
      fontPathRaw == null ||
      fontRaw == null ||
      layoutRaw == null ||
      !File(fontPathRaw).existsSync()) {
    group('layout golden', () {
      test('需要私有 golden 夹具', () {},
          skip: '缺少 golden_metrics/golden_font/golden_layout 或字体文件');
    });
    return;
  }
  final metricsGolden = metricsRaw;
  final fontGolden = fontRaw;
  final layoutGolden = layoutRaw;
  final fontPath = fontPathRaw;
  final simhei = readMetrics(File(fontPath).readAsBytesSync());

  final mediaBox = <double>[
    for (final v in layoutGolden['media_box'] as List) (v as num).toDouble(),
  ];
  final display = layoutGolden['display'] as Map<String, dynamic>;
  final displayWidthPt = (display['width_pt'] as num).toDouble();
  final displayHeightPt = (display['height_pt'] as num).toDouble();
  final dpi = (layoutGolden['dpi'] as num).toDouble();
  final rotation = (layoutGolden['rotation'] as num).toInt();
  final maxStretchRatio =
      (layoutGolden['max_stretch_ratio'] as num).toDouble();

  group('geometry (contract 3.1 / 3.2)', () {
    test('pxToPt 与 dpi 校验', () {
      expect(pxToPt(200.0, 200.0), 72.0);
      expect(pxToPt(0.0, 300.0), 0.0);
      expect(() => pxToPt(1.0, 0.0), throwsArgumentError);
      expect(() => pxToPt(1.0, -1.0), throwsArgumentError);
    });

    test('expectedDisplaySize 旋转互换宽高', () {
      final size0 = expectedDisplaySize(0, mediaBox);
      expect(size0.widthPt, displayWidthPt);
      expect(size0.heightPt, displayHeightPt);
      final size180 = expectedDisplaySize(180, mediaBox);
      expect(size180.widthPt, displayWidthPt);
      expect(size180.heightPt, displayHeightPt);
      final size90 = expectedDisplaySize(90, mediaBox);
      expect(size90.widthPt, displayHeightPt);
      expect(size90.heightPt, displayWidthPt);
      final size270 = expectedDisplaySize(270, mediaBox);
      expect(size270.widthPt, displayHeightPt);
      expect(size270.heightPt, displayWidthPt);
      expect(() => expectedDisplaySize(45, mediaBox), throwsArgumentError);
    });

    test('displayToUserMatrix 与 golden 的 matrix 一致', () {
      final golden = <double>[
        for (final v in layoutGolden['matrix'] as List) (v as num).toDouble(),
      ];
      final m = displayToUserMatrix(rotation, mediaBox);
      expect(m.length, 6);
      for (var i = 0; i < 6; i++) {
        expect(m[i], golden[i], reason: 'matrix[' + i.toString() + ']');
      }
    });

    test('displayToUserMatrix 四个旋转的嫁接表', () {
      final box = <double>[0.0, 0.0, 100.0, 200.0];
      expect(displayToUserMatrix(0, box), <double>[1, 0, 0, 1, 0, 0]);
      expect(displayToUserMatrix(90, box), <double>[0, 1, -1, 0, 100, 0]);
      expect(displayToUserMatrix(180, box), <double>[-1, 0, 0, -1, 100, 200]);
      expect(displayToUserMatrix(270, box), <double>[0, -1, 1, 0, 0, 200]);
      final shifted = <double>[10.0, 20.0, 110.0, 220.0];
      expect(displayToUserMatrix(0, shifted), <double>[1, 0, 0, 1, 10, 20]);
      // rot=180: e = (x1-x0) + MediaBox[0], f = (y1-y0) + MediaBox[1]
      expect(displayToUserMatrix(180, shifted), <double>[-1, 0, 0, -1, 110, 220]);
      expect(displayToUserMatrix(90, shifted), <double>[0, 1, -1, 0, 110, 20]);
      expect(displayToUserMatrix(270, shifted), <double>[0, -1, 1, 0, 10, 220]);
      expect(() => displayToUserMatrix(45, box), throwsArgumentError);
    });
  });

  group('readMetrics vs golden_metrics.json / golden_font.json', () {
    test('head / hhea / OS2 汇总', () {
      final head = metricsGolden['head'] as Map<String, dynamic>;
      final hhea = metricsGolden['hhea'] as Map<String, dynamic>;
      expect(simhei.unitsPerEm, head['unitsPerEm']);
      expect(simhei.ascender, hhea['ascender']);
      expect(simhei.descender, hhea['descender']);
      expect(simhei.numGlyphs, metricsGolden['numGlyphs']);
      expect(simhei.ascent1000, fontGolden['ascent1000']);
      expect(simhei.descent1000, fontGolden['descent1000']);
      expect(simhei.capHeight1000, fontGolden['cap_height1000']);
    });

    test('cmap 与 hmtx 逐码位对账（135 个码位）', () {
      final codepoints = (metricsGolden['codepoints'] as List)
          .cast<Map<String, dynamic>>();
      expect(codepoints.length, 135);
      for (final rec in codepoints) {
        final cp = (rec['cp'] as num).toInt();
        final ch = rec['ch'] as String;
        if (rec['gid'] == null) {
          // 源字体 cmap 里没有这个码位（U+00B2），Dart 侧也必须认为没有
          expect(simhei.hasCodePoint(cp), isFalse, reason: 'cmap 不应有 ' + ch);
          expect(simhei.advanceOf(cp), isNull, reason: 'advance 应为空 ' + ch);
          expect(simhei.width1000Of(cp), 1000, reason: '缺字默认宽度 ' + ch);
          continue;
        }
        expect(simhei.hasCodePoint(cp), isTrue, reason: 'cmap 缺 ' + ch);
        expect(simhei.glyphIdOf(cp), rec['gid'], reason: 'gid ' + ch);
        expect(simhei.advanceOf(cp), rec['advance'], reason: 'advance ' + ch);
        final advance1000 = (rec['advance_1000'] as num).toDouble();
        expect(simhei.width1000Of(cp), pyRound(advance1000),
            reason: 'width1000 ' + ch);
      }
      final missing = (metricsGolden['missing_in_cmap'] as List).cast<String>();
      expect(missing.length, 1);
      for (final ch in missing) {
        expect(simhei.hasCodePoint(ch.runes.first), isFalse,
            reason: 'simhei 的 cmap 里不应有 ' + ch);
        expect(simhei.width1000(ch), 1000, reason: '缺字默认宽度 ' + ch);
      }
    });

    test('width1000 与 golden_font 的 134 个字符逐个相等', () {
      final widths = (fontGolden['width1000'] as Map).cast<String, dynamic>();
      final chars = (fontGolden['chars'] as List).cast<String>();
      expect(chars.length, fontGolden['glyph_count']);
      for (final ch in chars) {
        expect(simhei.width1000(ch), (widths[ch] as num).toInt(),
            reason: 'width1000 ' + ch);
      }
    });
  });

  group('cleanSpanText vs golden_layout.clean_text', () {
    test('61 个 span 的清洗结果逐个相等', () {
      final spans = (layoutGolden['spans'] as List).cast<Map<String, dynamic>>();
      expect(spans.length, layoutGolden['span_count']);
      for (var i = 0; i < spans.length; i++) {
        final src = spans[i]['src_text'] as String;
        final want = spans[i]['clean_text'] as String;
        expect(cleanSpanText(src), want, reason: 'span ' + i.toString());
      }
    });

    test('CJK 之间的空格被去掉，其它空白归一为单个空格', () {
      expect(cleanSpanText('合 同 编 号'), '合同编号');
      expect(cleanSpanText('a b'), 'a b');
      expect(cleanSpanText('  合  同  '), '合同');
      expect(cleanSpanText('中文 and English'), '中文 and English');
      expect(cleanSpanText(''), '');
      expect(cleanSpanText(' \t\n '), '');
      expect(cleanSpanText('\u3000合\u3000同\u3000'), '合同');
      // A/B 不是 CJK，中间空格保留；单个全角空格被归一为半角空格。
      expect(cleanSpanText('A 中'), 'A 中');
      expect(cleanSpanText('中 文 x'), '中文 x');
    });
  });

  group('layoutSpan vs golden_layout.json（逐 glyph）', () {
    test('525 个 glyph 的 x_bu / y_bu / size_pt 与 golden 一致', () {
      final spans = (layoutGolden['spans'] as List).cast<Map<String, dynamic>>();
      var glyphTotal = 0;
      var sizeMismatch = 0;
      for (var i = 0; i < spans.length; i++) {
        final gs = spans[i];
        final placements = layoutSpan(
          <String, dynamic>{
            'text': gs['src_text'],
            'bbox_px': gs['bbox_px'],
          },
          dpi: dpi,
          displayHeightPt: displayHeightPt,
          meter: simhei,
          maxStretchRatio: maxStretchRatio,
        );
        final glyphs = (gs['glyphs'] as List).cast<Map<String, dynamic>>();
        expect(placements.length, glyphs.length,
            reason: 'span ' + i.toString() + ' glyph 数');
        for (var j = 0; j < glyphs.length; j++) {
          final want = glyphs[j];
          final got = placements[j];
          expect(got.ch, want['ch'],
              reason: 'span ' + i.toString() + ' glyph ' + j.toString());
          final dx = (got.xBu - (want['x_bu'] as num).toDouble()).abs();
          final dy = (got.yBu - (want['y_bu'] as num).toDouble()).abs();
          if (dx > _maxAbsX) _maxAbsX = dx;
          if (dy > _maxAbsY) _maxAbsY = dy;
          expect(got.sizePt, (want['size_pt'] as num).toDouble(),
              reason: 'span ' + i.toString() + ' glyph ' + j.toString() +
                  ' size_pt');
          if (got.sizePt != (want['size_pt'] as num).toDouble()) {
            sizeMismatch++;
          }
          expect(dx, lessThanOrEqualTo(1e-4),
              reason: 'span ' + i.toString() + ' glyph ' + j.toString() +
                  ' x_bu');
          expect(dy, lessThanOrEqualTo(1e-4),
              reason: 'span ' + i.toString() + ' glyph ' + j.toString() +
                  ' y_bu');
          glyphTotal++;
        }
      }
      expect(glyphTotal, layoutGolden['glyph_count']);
      expect(sizeMismatch, 0);
      // 证据：把最大绝对误差打出来
      print('layout 逐 glyph 对账: glyphs=' +
          glyphTotal.toString() +
          ' max|x_bu diff|=' +
          _maxAbsX.toString() +
          ' max|y_bu diff|=' +
          _maxAbsY.toString());
    });

    test('k > 3.0 时退回自然宽度（golden 的 k_bumped_span_indices）', () {
      final spans = (layoutGolden['spans'] as List).cast<Map<String, dynamic>>();
      final bumped =
          (layoutGolden['k_bumped_span_indices'] as List).cast<Map<String, dynamic>>();
      expect(bumped.isNotEmpty, isTrue);
      for (final rec in bumped) {
        final idx = (rec['span_index'] as num).toInt();
        final gs = spans[idx];
        expect(gs['k'], 1.0, reason: 'span ' + idx.toString() + ' k 应退回 1.0');
        final glyphs = (gs['glyphs'] as List).cast<Map<String, dynamic>>();
        // 退回自然宽度后，第二个 glyph 的 x 增量 = width1000*size/1000
        final w0 = (glyphs[0]['width1000'] as num).toInt();
        final size = (glyphs[0]['size_pt'] as num).toDouble();
        final x0 = (glyphs[0]['x_bu'] as num).toDouble();
        final x1 = (glyphs[1]['x_bu'] as num).toDouble();
        expect(x1 - x0, closeTo(w0 * size / 1000.0, 1e-9));
      }
    });

    test('退化 bbox 与空文本返回空列表', () {
      expect(
          layoutSpan(<String, dynamic>{'text': '合同', 'bbox_px': <double>[0, 0, 0, 10]},
              dpi: dpi, displayHeightPt: displayHeightPt, meter: simhei),
          isEmpty);
      expect(
          layoutSpan(<String, dynamic>{'text': '', 'bbox_px': <double>[0, 0, 10, 10]},
              dpi: dpi, displayHeightPt: displayHeightPt, meter: simhei),
          isEmpty);
      expect(
          layoutSpan(<String, dynamic>{'text': '   ', 'bbox_px': <double>[0, 0, 10, 10]},
              dpi: dpi, displayHeightPt: displayHeightPt, meter: simhei),
          isEmpty);
      // bbox 反序也要能读（与 Python 的 swap 语义一致）
      final reversed = layoutSpan(
          <String, dynamic>{'text': 'x', 'bbox_px': <double>[100, 50, 0, 0]},
          dpi: dpi,
          displayHeightPt: displayHeightPt,
          meter: simhei);
      expect(reversed.length, 1);
      expect(reversed[0].xBu, pxToPt(0.0, dpi));
    });

    test('size 下限 0.5pt', () {
      final p = layoutSpan(
          <String, dynamic>{'text': 'x', 'bbox_px': <double>[0, 0, 10, 0.1]},
          dpi: dpi,
          displayHeightPt: displayHeightPt,
          meter: simhei);
      expect(p.length, 1);
      expect(p[0].sizePt, kMinSizePt);
    });
  });
}
