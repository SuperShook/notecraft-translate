// 纸与墨：两条深色化变换的不变量。
//
// 这两条矩阵是「PDF 与 EPUB 在深色下看起来完全一样」的全部依据 —— PDF 的整页
// 变成深色纸、EPUB 的插图只被压暗，靠的就是它们。所以这里钉的是**映射到哪**
// 而不是「矩阵长什么样」：以后换算法（比如上 FragmentProgram），这些断言
// 仍然该过。
//
// 要防的三类错误，编译器和肉眼都不会报：
//   1. 用 `1 - x` 硬反相。白→纯黑、黑→纯白，而且每个颜色被送到补色上 ——
//      红色小标题变青色、浅蓝表格底纹变橙色，一整页像底片。纸色还不能是纯黑。
//   2. 深色下把图片也反相。照片变底片，比不处理还糟。图片只该被压暗。
//   3. 纸色判据写成比较某个具体色值（`paper == t.panel2`）。换一次色值就悄悄
//      失效，表现是深色纸上描一条发光的浅边。所以判据必须是亮度。

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/paper_tone.dart';

/// 把 4×5 颜色矩阵作用到一个颜色上，算法与 `ColorFilter.matrix` 一致。
/// 测试不能依赖渲染管线（那是 GPU 的事），所以自己算一遍。
ui.Color _apply(List<double> m, ui.Color c) {
  final v = c.toARGB32();
  final inR = ((v >> 16) & 0xFF).toDouble();
  final inG = ((v >> 8) & 0xFF).toDouble();
  final inB = (v & 0xFF).toDouble();
  final inA = ((v >> 24) & 0xFF).toDouble();
  double row(int i) {
    final o = i * 5;
    return m[o] * inR + m[o + 1] * inG + m[o + 2] * inB + m[o + 3] * inA + m[o + 4];
  }

  int q(double x) => x.clamp(0.0, 255.0).round();
  return ui.Color.fromARGB(q(row(3)), q(row(0)), q(row(1)), q(row(2)));
}

int _r(ui.Color c) => (c.toARGB32() >> 16) & 0xFF;
int _g(ui.Color c) => (c.toARGB32() >> 8) & 0xFF;
int _b(ui.Color c) => c.toARGB32() & 0xFF;

void main() {
  group('PDF 整页变换', () {
    test('浅纸与黑字被**精确**映到声明的深色纸与墨色', () {
      final m = darkRasterMatrix();

      // 这一条是整个「PDF 与 EPUB 深色完全一致」的支点。深色纸与深色墨不是挑
      // 出来的色值，而是这两个输入过一遍矩阵的结果 —— 所以 PDF 位图翻过来的
      // 纸色与 EPUB 排版用的纸色是**同一个数**，不是「差一点点」。
      // 改了 kReadingPaperLight 或矩阵，这条会先失败，提醒你重推那两个常量。
      expect(_apply(m, kReadingPaperLight), kReadingPaperDark);
      expect(_apply(m, const ui.Color(0xFF000000)), kReadingInkDark);
    });

    test('纸是深灰不是纯黑，字是浅灰不是纯白', () {
      final m = darkRasterMatrix();
      final paper = _apply(m, kReadingPaperLight);
      final ink = _apply(m, const ui.Color(0xFF000000));

      // 纯黑会把纸的质感抹掉，白字压上去边缘发毛 —— 所以两端都要留余地。
      expect(_r(paper), greaterThan(15));
      expect(_r(ink), lessThan(245));
      // 纸还得是「暖调的深灰」而不是中性灰：它继承浅纸那点暖调。
      expect(_r(paper), greaterThan(_b(paper)));
      expect(_g(paper), greaterThan(_b(paper)));
    });

    test('饱和红翻过来还是红的，不是青色', () {
      final m = darkRasterMatrix();
      final red = _apply(m, const ui.Color(0xFFFF0000));

      expect(_r(red), greaterThan(_g(red)));
      expect(_r(red), greaterThan(_b(red)));
      // 硬反相会给出 (0,255,255)：绿蓝齐平且都高过红。这里绿蓝应当基本齐平
      // （红几乎没有绿蓝分量），红的偏移就是被保留下来的那个红。
      expect((_g(red) - _b(red)).abs(), lessThan(12));
      expect(_r(red) - _g(red), greaterThan(40));
    });

    test('浅蓝底纹翻成深蓝，而不是翻成橙色', () {
      final m = darkRasterMatrix();
      final blue = _apply(m, const ui.Color(0xFFCFE3FF));
      expect(_b(blue), greaterThan(_r(blue)));
      // 整体确实变暗了（原来是很亮的浅蓝）
      expect(_b(blue), lessThan(150));
    });

    test('亮度是翻的：越亮的输入，输出越暗', () {
      final m = darkRasterMatrix();
      var prev = 2.0;
      for (final v in <int>[0, 64, 128, 192, 255]) {
        final out = _apply(m, ui.Color.fromARGB(255, v, v, v));
        final l = out.computeLuminance();
        expect(l, lessThan(prev), reason: '灰阶 $v 的输出应该比上一档更暗');
        prev = l;
      }
    });

    test('alpha 不被改动', () {
      final m = darkRasterMatrix();
      expect(_apply(m, const ui.Color(0x80FFFFFF)).toARGB32() >> 24, 0x80);
    });
  });

  // PDF 有两条渲染路径，源纸不是一个数：pdfrx 把页面永远画在**纯白**上
  // （pdf_viewer.dart 写死 backgroundColor: 0xffffffff），自绘光栅用的是温白
  // kReadingPaperLight。矩阵必须两种源都精确落到同一张深色纸 —— 否则
  // 「PDF 与 EPUB 深色完全一致」只在其中一条路径上成立。曾经就是漏了这条：
  // 纯白源沿用温白源的矩阵，纸色落到 #141414（用户要求的暖深灰 #241F17 全丢）。
  group('两种源纸都精确落到同一张深色纸', () {
    test('纯白源 → 精确等于 kReadingPaperDark，且暖调原样带过来', () {
      const ui.Color white = ui.Color(0xFFFFFFFF);
      final m = darkRasterMatrix(sourcePaper: white, sourceInk: const ui.Color(0xFF000000));
      final paper = _apply(m, white);

      expect(paper, kReadingPaperDark, reason: '纯白纸必须精确落到 #241F17，差一位都不行');
      // 「高级深灰」而不是中性灰：暖调必须是 R > G > B，红蓝差要看得出来。
      expect(_r(paper), greaterThan(_g(paper)));
      expect(_g(paper), greaterThan(_b(paper)));
      expect(_r(paper) - _b(paper), closeTo(13, 1));
    });

    test('温白源 → 也精确等于 kReadingPaperDark（两条路径同一张纸）', () {
      final m = darkRasterMatrix();
      expect(_apply(m, kReadingPaperLight), kReadingPaperDark);
    });

    test('两种源的纸色逐位相同', () {
      final fromWhite = _apply(
        darkRasterMatrix(sourcePaper: const ui.Color(0xFFFFFFFF)),
        const ui.Color(0xFFFFFFFF),
      );
      final fromLight = _apply(darkRasterMatrix(), kReadingPaperLight);
      expect(fromWhite, fromLight);
    });

    test('两种源的墨色都精确等于 kReadingInkDark，且保持中性', () {
      // 回正项在黑的 L_in == sI 处恰好消失，所以墨不会跟着纸一起变暖。
      for (final src in <ui.Color>[const ui.Color(0xFFFFFFFF), kReadingPaperLight]) {
        final ink = _apply(darkRasterMatrix(sourcePaper: src), const ui.Color(0xFF000000));
        expect(ink, kReadingInkDark, reason: '源纸 $src 下墨色必须精确等于 #E1E1E1');
        expect(_r(ink), _g(ink));
        expect(_g(ink), _b(ink));
      }
    });

    test('纯白源：饱和红仍是红，没被推成青', () {
      final red = _apply(
        darkRasterMatrix(sourcePaper: const ui.Color(0xFFFFFFFF)),
        const ui.Color(0xFFC81E1E),
      );
      expect(_r(red), greaterThan(_g(red)));
      expect(_r(red), greaterThan(_b(red)));
      expect(_r(red) - _g(red), greaterThan(40));
      expect((_g(red) - _b(red)).abs(), lessThan(12));
    });

    test('纯白源：中性灰的亮度仍单调递减', () {
      final m = darkRasterMatrix(sourcePaper: const ui.Color(0xFFFFFFFF));
      var prev = 2.0;
      for (final v in <int>[0, 64, 128, 192, 255]) {
        final l = _apply(m, ui.Color.fromARGB(255, v, v, v)).computeLuminance();
        expect(l, lessThan(prev), reason: '灰阶 $v 的输出应该比上一档更暗');
        prev = l;
      }
    });

    test('纯白源：纸色比墨色暗得多，纸墨不会撞在一起', () {
      final m = darkRasterMatrix(sourcePaper: const ui.Color(0xFFFFFFFF));
      final paper = _apply(m, const ui.Color(0xFFFFFFFF));
      final ink = _apply(m, const ui.Color(0xFF000000));
      expect(ink.computeLuminance(), greaterThan(paper.computeLuminance() * 3));
    });
  });

  group('图片压暗', () {
    test('白色被压暗但没塌成纸色', () {
      final m = darkImageMatrix();
      final white = _apply(m, const ui.Color(0xFFFFFFFF));
      expect(_r(white), lessThan(255));
      expect(_r(white), greaterThan(_r(kReadingPaperDark) + 60));
    });

    test('色相不变：红还是红的（不是青的）', () {
      final m = darkImageMatrix();
      final red = _apply(m, const ui.Color(0xFFFF0000));
      expect(_r(red), greaterThan(_g(red)));
      expect(_r(red), greaterThan(_b(red)));
    });

    test('不是反相：黑不会变成白', () {
      final m = darkImageMatrix();
      final black = _apply(m, const ui.Color(0xFF000000));
      expect(_r(black), lessThan(60));
    });

    test('透明像素仍然是透明的', () {
      final m = darkImageMatrix();
      expect(_apply(m, const ui.Color(0x00FFFFFF)).toARGB32() >> 24, 0);
    });

    test('压暗强度是可调的，调大更暗', () {
      const double k = kDarkImageDim;
      final soft = _apply(darkImageMatrix(strength: k * 0.5), const ui.Color(0xFFFFFFFF));
      final hard = _apply(darkImageMatrix(strength: k * 2), const ui.Color(0xFFFFFFFF));
      expect(_r(hard), lessThan(_r(soft)));
    });
  });

  group('深浅纸判据', () {
    test('两套纸色各自判对', () {
      expect(paperIsDark(kReadingPaperDark), isTrue);
      expect(paperIsDark(kReadingPaperLight), isFalse);
    });

    test('判的是亮度，不是色值 —— 换个深色也认得出来', () {
      expect(paperIsDark(const ui.Color(0xFF101010)), isTrue);
      expect(paperIsDark(const ui.Color(0xFFFFFFFF)), isFalse);
    });
  });
}
