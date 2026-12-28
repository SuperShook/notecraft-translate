// 「一段连续文字一个 text object + 字号按行取」的排版契约。
//
// 这里只验纯数学部分（不吃 pdfium、不吃 PDF）：把一个 span 的逐字位置合并成对象
// 之后，**每个字的落点必须与逐字布局逐字相等**——这条不变量一旦破了，文字层的
// 选中框就会与真实文字错位（错位了肉眼也看不出来，因为 3 Tr 不渲染，所以只能靠
// 这里的断言守住）。
//
// 字号口径：业界（OCRmyPDF / Tesseract）按行算 Tf，我们跟着按行算——所以同一页
// 不同行高的对象字号**不同**，「整页字号唯一」这条旧断言已经反过来了。
import 'package:flutter_ocr/pdf/font_coverage.dart';
import 'package:flutter_ocr/pdf/layout.dart';
import 'package:flutter_ocr/pdf/text_layer.dart';
import 'package:flutter_test/flutter_test.dart';

const double _dpi = 200.0;
const double _displayHeightPt = 669.68;

/// 与 layoutSpan 的输入同口径的 span 记录。
Map<String, dynamic> _span(String text, List<double> bboxPx) => <String, dynamic>{
      'text': text,
      'bbox_px': bboxPx,
    };

List<GlyphPlacement> _layout(Map<String, dynamic> span, {double dpi = _dpi}) =>
    layoutSpan(
      span,
      dpi: dpi,
      displayHeightPt: _displayHeightPt,
      meter: staticFontMetrics,
    );

/// text 在字号 sizePt 下的自然宽度（pt）。
double _naturalPt(String text, double sizePt) {
  var w = 0.0;
  for (final rune in text.runes) {
    w += staticFontMetrics.width1000(String.fromCharCode(rune)) * sizePt / 1000.0;
  }
  return w;
}

/// 造一个「行框宽度正好等于自然宽度」的 span：layoutSpan 里 k = 1。
Map<String, dynamic> _tightSpan(String text, double sizePt, double topPx) {
  final wPx = _naturalPt(text, sizePt) * _dpi / 72.0;
  final hPx = sizePt * _dpi / 72.0;
  return _span(text, <double>[100, topPx, 100 + wPx, topPx + hPx]);
}

/// 按 [TextRun] 的矩阵把每个字的笔位重新推一遍：
/// 段内前进 = scaleX * width1000(ch)/1000 * 该对象自己的字号。
List<double> _penPositions(List<TextRun> runs) {
  final xs = <double>[];
  for (final run in runs) {
    var x = run.xBu;
    for (final cp in run.text.runes) {
      xs.add(x);
      x += run.scaleX *
          staticFontMetrics.width1000(String.fromCharCode(cp)) *
          run.sizePt /
          1000.0;
    }
  }
  return xs;
}

void main() {
  group('buildTextRuns 的落点不变量', () {
    // 一行混排：中文 + 数字 + 英文 + 半角标点，覆盖两种脚本与空格。
    final mixed = _span('第 12 章 OCR 层 2024', <double>[120, 400, 900, 440]);

    test('每个字的落点与逐字布局相等（分段切）', () {
      final placements = _layout(mixed);
      final runs = buildTextRuns(
        placements: placements,
        meter: staticFontMetrics,
        splitByScript: true,
      );
      expect(runs.length, greaterThan(1), reason: '混排必须切成多段');
      expect(runs.map((r) => r.text).join(), mixed['text']);
      final xs = _penPositions(runs);
      expect(xs.length, placements.length);
      for (var i = 0; i < xs.length; i++) {
        expect((xs[i] - placements[i].xBu).abs(), lessThan(1e-9),
            reason: '第 ' + i.toString() + ' 个字的 x 变了');
      }
    });

    test('默认（一行一个对象）落点也不变', () {
      final placements = _layout(mixed);
      final runs = buildTextRuns(
        placements: placements,
        meter: staticFontMetrics,
      );
      expect(runs.length, 1, reason: '默认一行只写一个 text object');
      expect(runs.single.text, mixed['text']);
      final xs = _penPositions(runs);
      for (var i = 0; i < xs.length; i++) {
        expect((xs[i] - placements[i].xBu).abs(), lessThan(1e-9));
      }
    });

    test('对象字号 = 该行行高（不是整页中位数）', () {
      final placements = _layout(mixed);
      final runs = buildTextRuns(
        placements: placements,
        meter: staticFontMetrics,
      );
      expect(runs.single.sizePt, placements.first.sizePt);
      // 行高 = bbox 高（kVSizeRatio = 1.0）：40px @200dpi = 14.4pt
      expect(runs.single.sizePt, closeTo(40 * 72 / _dpi, 1e-9));
    });

    test('横向缩放 = layoutSpan 的 k（同一 span 内各段相同）', () {
      final placements = _layout(mixed);
      final runs = buildTextRuns(
        placements: placements,
        meter: staticFontMetrics,
        splitByScript: true,
      );
      for (final run in runs) {
        expect(run.scaleX, closeTo(runs.first.scaleX, 1e-12));
      }
      // 反推 layoutSpan 用过的 k：k = (末字 x - 首字 x) / 前 n-1 字的自然宽度
      var natural = 0.0;
      for (var i = 0; i < placements.length - 1; i++) {
        natural += staticFontMetrics.width1000(placements[i].ch) *
            placements.first.sizePt /
            1000.0;
      }
      final k = (placements.last.xBu - placements.first.xBu) / natural;
      expect(runs.first.scaleX, closeTo(k, 1e-12));
    });
  });

  group('字号按行：混合字号页不再整页统一', () {
    test('同一页两行不同行高 → 两个不同的 Tf', () {
      final body = _layout(_span('正文一行文字', <double>[100, 400, 900, 433]));
      final title = _layout(_span('标题', <double>[100, 200, 900, 275]));
      final bodyRun =
          buildTextRuns(placements: body, meter: staticFontMetrics).single;
      final titleRun =
          buildTextRuns(placements: title, meter: staticFontMetrics).single;
      expect(bodyRun.sizePt, closeTo(33 * 72 / _dpi, 1e-9));
      expect(titleRun.sizePt, closeTo(75 * 72 / _dpi, 1e-9));
      expect((titleRun.sizePt - bodyRun.sizePt).abs(), greaterThan(10));
    });

    test('标题行不再被横向拉伸：27pt 标题在 11.88pt 正文页上 scaleX ≈ 1', () {
      final body = _layout(_tightSpan('正文一行文字', 11.88, 400));
      final title = _layout(_tightSpan('标题', 27.0, 200));
      final bodyRun =
          buildTextRuns(placements: body, meter: staticFontMetrics).single;
      final titleRun =
          buildTextRuns(placements: title, meter: staticFontMetrics).single;

      expect(bodyRun.sizePt, closeTo(11.88, 1e-9));
      expect(titleRun.sizePt, closeTo(27.0, 1e-9));
      // 行框宽度 = 自然宽度时 k = 1，横向缩放就是 1：没有变形。
      expect(bodyRun.scaleX, closeTo(1.0, 1e-9));
      expect(titleRun.scaleX, closeTo(1.0, 1e-9));
      // 旧口径（整页统一字号 = 正文中位数）下这个标题要拉多少：
      final legacyStretch = 27.0 / 11.88;
      expect(legacyStretch, closeTo(2.2727, 1e-3));
    });
  });

  group('buildTextRuns 的分段规则', () {
    test('CJK 与拉丁各自成段，空格跟上一段', () {
      final span = _span('第 12 章 abc 编', <double>[100, 300, 800, 340]);
      final placements = _layout(span);
      final runs = buildTextRuns(
        placements: placements,
        meter: staticFontMetrics,
        splitByScript: true,
      );
      expect(runs.map((r) => r.text).toList(), <String>['第 ', '12 ', '章 ', 'abc ', '编']);
    });

    test('纯中文一行只有一段', () {
      final span = _span('隐形文字层', <double>[100, 300, 400, 340]);
      final placements = _layout(span);
      final runs = buildTextRuns(
        placements: placements,
        meter: staticFontMetrics,
      );
      expect(runs.length, 1);
      expect(runs.single.text, '隐形文字层');
    });

    test('空 placements 返回空列表', () {
      expect(
        buildTextRuns(
          placements: const <GlyphPlacement>[],
          meter: staticFontMetrics,
        ),
        isEmpty,
      );
    });

    test('单字行只有一个字，缩放为 k(=1)', () {
      final span = _span('中', <double>[100, 300, 140, 340]);
      final placements = _layout(span);
      final runs = buildTextRuns(
        placements: placements,
        meter: staticFontMetrics,
        splitByScript: false,
      );
      expect(runs.single.text, '中');
      expect(runs.single.scaleX, closeTo(1.0, 1e-12));
      expect(runs.single.xBu, placements.single.xBu);
      expect(runs.single.sizePt, placements.single.sizePt);
    });
  });

  group('lineFontSizePt / medianSizePt', () {
    List<GlyphPlacement> line(double h) => <GlyphPlacement>[
          GlyphPlacement(ch: '中', xBu: 0, yBu: 0, sizePt: h),
        ];

    test('行字号就是行高，不取整', () {
      expect(lineFontSizePt(line(11.87654321)), 11.87654321);
      expect(lineFontSizePt(const <GlyphPlacement>[]), 0);
    });

    test('非法行高退回 1.0（不写 0pt 的 Tf）', () {
      expect(lineFontSizePt(line(0)), 1.0);
      expect(lineFontSizePt(line(-3)), 1.0);
      expect(lineFontSizePt(line(double.nan)), 1.0);
    });

    test('中位数只用于报表，空列表为 0', () {
      expect(medianSizePt(const <double>[]), 0);
      expect(medianSizePt(<double>[9.36, 10.08, 12.6]), 10.08);
      expect(medianSizePt(<double>[9.36, 10.08]), 9.72);
      expect(medianSizePt(<double>[10.08, 10.08, 10.08, 27.0]), 10.08);
    });
  });

  group('composeTranslateScale', () {
    test('不缩放时等价于 composeTranslate', () {
      final m = <double>[0.0, 1.0, -1.0, 0.0, 396.0, 0.0]; // /Rotate 90
      expect(composeTranslateScale(m, 12.5, 34.5, 1.0),
          composeTranslate(m, 12.5, 34.5));
    });

    test('只乘水平两列，e/f 不受缩放影响', () {
      final m = <double>[0.0, 1.0, -1.0, 0.0, 396.0, 0.0];
      final out = composeTranslateScale(m, 12.5, 34.5, 2.0);
      expect(out[0], 0.0);
      expect(out[1], 2.0);
      expect(out[2], -1.0);
      expect(out[3], 0.0);
      expect(out[4], closeTo(396.0 + 0.0 * 12.5 + -1.0 * 34.5, 1e-12));
      expect(out[5], closeTo(1.0 * 12.5 + 0.0 * 34.5, 1e-12));
    });
  });
}
