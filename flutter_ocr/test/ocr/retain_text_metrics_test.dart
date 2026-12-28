import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/retain_text_metrics.dart';

// 黄金值来自 Node 直接运行上游 src/text/metrics.js（.tmp/golden_metrics.js）。
void main() {
  late RetainFontMetrics fm;
  setUpAll(() {
    final String json = File(
      'test/ocr/fixtures/fonts/source-han-serif-sc-regular.json',
    ).readAsStringSync();
    fm = retainFontMetricsFromJson(json);
  });
  test('FontMetrics 字段与原库一致', () {
    expect(fm.ascender, closeTo(0.88, 1e-12));
    expect(fm.descender, closeTo(0.12, 1e-12));
    expect(fm.capHeight, closeTo(0.729, 1e-12));
    expect(fm.xHeight, closeTo(0.514, 1e-12));
    expect(fm.unitsPerEm, closeTo(1000, 1e-12));
    expect(fm.defaultAdvance, closeTo(1000, 1e-12));
    expect(fm.font, 'SourceHanSerifSC-Regular.otf');
  });
  test('modeOf 与原库一致', () {
    expect(RetainFontMetrics.modeOf('中文，。ABC——…… AV To ff'), 'zh');
    expect(RetainFontMetrics.modeOf('fi fl ffi AV To'), 'zh');
    expect(RetainFontMetrics.modeOf('123，。'), 'dflt');
  });
  test('shape 逐 unit 与原库一致（kern/ligature/CJK）', () {
    {
      final List<double> g = fm.shape('中文，。ABC——…… AV To ff');
      expect(g.length, 20);
      expect(g[0], closeTo(1, 1e-9));
      expect(g[1], closeTo(1, 1e-9));
      expect(g[2], closeTo(1, 1e-9));
      expect(g[3], closeTo(1, 1e-9));
      expect(g[4], closeTo(0.708, 1e-9));
      expect(g[5], closeTo(0.663, 1e-9));
      expect(g[6], closeTo(0.691, 1e-9));
      expect(g[7], closeTo(2, 1e-9));
      expect(g[8], closeTo(0, 1e-9));
      expect(g[9], closeTo(1, 1e-9));
      expect(g[10], closeTo(1, 1e-9));
      expect(g[11], closeTo(0.256, 1e-9));
      expect(g[12], closeTo(0.586, 1e-9));
      expect(g[13], closeTo(0.714, 1e-9));
      expect(g[14], closeTo(0.256, 1e-9));
      expect(g[15], closeTo(0.5860000000000001, 1e-9));
      expect(g[16], closeTo(0.596, 1e-9));
      expect(g[17], closeTo(0.256, 1e-9));
      expect(g[18], closeTo(0.724, 1e-9));
      expect(g[19], closeTo(0, 1e-9));
    }
    {
      final List<double> g = fm.shape('fi fl ffi AV To');
      expect(g.length, 15);
      expect(g[0], closeTo(0.672, 1e-9));
      expect(g[1], closeTo(0, 1e-9));
      expect(g[2], closeTo(0.256, 1e-9));
      expect(g[3], closeTo(0.665, 1e-9));
      expect(g[4], closeTo(0, 1e-9));
      expect(g[5], closeTo(0.256, 1e-9));
      expect(g[6], closeTo(1.009, 1e-9));
      expect(g[7], closeTo(0, 1e-9));
      expect(g[8], closeTo(0, 1e-9));
      expect(g[9], closeTo(0.256, 1e-9));
      expect(g[10], closeTo(0.586, 1e-9));
      expect(g[11], closeTo(0.714, 1e-9));
      expect(g[12], closeTo(0.256, 1e-9));
      expect(g[13], closeTo(0.5860000000000001, 1e-9));
      expect(g[14], closeTo(0.596, 1e-9));
    }
    {
      final List<double> g = fm.shape('123，。');
      expect(g.length, 5);
      expect(g[0], closeTo(0.471, 1e-9));
      expect(g[1], closeTo(0.558, 1e-9));
      expect(g[2], closeTo(0.557, 1e-9));
      expect(g[3], closeTo(1, 1e-9));
      expect(g[4], closeTo(1, 1e-9));
    }
  });
  test('shape kernOut：AV 的 kern 写到左 unit', () {
    final List<double> k = List<double>.filled(2, 0);
    final List<double> g = fm.shape('AV', kernOut: k);
    expect(g[0], closeTo(0.586, 1e-9)); // A advance + kern(-0.132)
    expect(k[0], closeTo(-0.132, 1e-9));
  });

  test('kernAs/aliases 从数组读取（185/8）+ decompose 后的 shape 与 Node 一致', () {
    expect(fm.kernAs.length, 185);
    expect(fm.aliases.length, 8);
    final a = fm.shape('AĆ');
    expect(a[0], closeTo(0.6799999999999999, 1e-9));
    expect(a[1], closeTo(0.691, 1e-9));
    final b = fm.shape('ĆA');
    expect(b[0], closeTo(0.691, 1e-9));
    expect(b[1], closeTo(0.718, 1e-9));
  });

  test('modeOf：精确 STRONG_SCRIPT ranges 对边界码点与原库一致', () {
    expect(RetainFontMetrics.modeOf(String.fromCharCode(7838)), 'zh');
    expect(RetainFontMetrics.modeOf(String.fromCharCode(7936)), 'zh');
    expect(RetainFontMetrics.modeOf(String.fromCharCode(1280)), 'zh');
    expect(RetainFontMetrics.modeOf(String.fromCharCode(131072)), 'zh');
    expect(RetainFontMetrics.modeOf(String.fromCharCode(65313)), 'zh');
    expect(RetainFontMetrics.modeOf(String.fromCharCode(64257)), 'zh');
    expect(RetainFontMetrics.modeOf(String.fromCharCode(44032)), 'zh');
    expect(RetainFontMetrics.modeOf(String.fromCharCode(12352)), 'dflt');
    expect(RetainFontMetrics.modeOf(String.fromCharCode(12448)), 'dflt');
    expect(RetainFontMetrics.modeOf(String.fromCharCode(880)), 'zh');
    expect(RetainFontMetrics.modeOf(String.fromCharCode(1024)), 'zh');
    expect(RetainFontMetrics.modeOf(String.fromCharCode(65)), 'zh');
    expect(RetainFontMetrics.modeOf(String.fromCharCode(12289)), 'dflt');
    expect(RetainFontMetrics.modeOf(String.fromCharCode(65292)), 'dflt');
    expect(RetainFontMetrics.modeOf(String.fromCharCode(7680)), 'zh');
  });
}
