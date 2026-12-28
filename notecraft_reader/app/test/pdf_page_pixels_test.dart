import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/paper_tone.dart';
import 'package:notecraft/reader/pdf_page_pixels.dart';

/// 整页同色的 BGRA 光栅。
Uint8List page(int w, int h, int r, int g, int b, {int a = 255}) {
  final Uint8List out = Uint8List(w * h * 4);
  for (int i = 0; i < w * h; i++) {
    out[i * 4] = b;
    out[i * 4 + 1] = g;
    out[i * 4 + 2] = r;
    out[i * 4 + 3] = a;
  }
  return out;
}

List<int> rgbAt(Uint8List d, int w, int x, int y) {
  final int i = (y * w + x) * 4;
  return <int>[d[i + 2], d[i + 1], d[i]];
}

void expectRgb(List<int> got, Color want, {int tol = 2}) {
  final int v = want.toARGB32();
  expect(got[0], closeTo((v >> 16) & 0xFF, tol), reason: 'R');
  expect(got[1], closeTo((v >> 8) & 0xFF, tol), reason: 'G');
  expect(got[2], closeTo(v & 0xFF, tol), reason: 'B');
}

/// pdfrx 把页面永远渲在纯白上，所以 PDF 这条路的源纸必须报白色。
final List<double> kDark = darkRasterMatrix(
  sourcePaper: const Color(0xFFFFFFFF),
  sourceInk: const Color(0xFF000000),
);

void main() {
  test('白纸落回深色纸、黑字落回深色墨（与 darkRasterMatrix 同一个数）', () {
    final Uint8List w = page(1, 1, 255, 255, 255);
    recolorPageBgra(w, kDark, width: 1, height: 1);
    expectRgb(rgbAt(w, 1, 0, 0), kReadingPaperDark);

    final Uint8List b = page(1, 1, 0, 0, 0);
    recolorPageBgra(b, kDark, width: 1, height: 1);
    expectRgb(rgbAt(b, 1, 0, 0), kReadingInkDark);
  });

  test('纸色/字色是参数：换一对目标色就换一整页的样子', () {
    final List<double> m = darkRasterMatrix(
      sourcePaper: const Color(0xFFFFFFFF),
      sourceInk: const Color(0xFF000000),
      targetPaper: const Color(0xFF000000),
      targetInk: const Color(0xFFFFFFFF),
    );
    final Uint8List w = page(1, 1, 255, 255, 255);
    recolorPageBgra(w, m, width: 1, height: 1);
    expectRgb(rgbAt(w, 1, 0, 0), const Color(0xFF000000));

    final Uint8List b = page(1, 1, 0, 0, 0);
    recolorPageBgra(b, m, width: 1, height: 1);
    expectRgb(rgbAt(b, 1, 0, 0), const Color(0xFFFFFFFF));
  });

  test('彩色内容不被翻成补色（红还是红，不是青）', () {
    final Uint8List d = page(1, 1, 229, 57, 53);
    recolorPageBgra(d, kDark, width: 1, height: 1);
    final List<int> c = rgbAt(d, 1, 0, 0);
    expect(c[0], greaterThan(c[1]), reason: 'R 仍高于 G');
    expect(c[0], greaterThan(c[2]), reason: 'R 仍高于 B');
    expect(c[0], greaterThan(120), reason: '没被压成灰');
  });

  test('protect 里的像素原样保留，外面照常重着色', () {
    final Uint8List d = page(4, 2, 255, 255, 255);
    recolorPageBgra(d, kDark,
        width: 4, height: 2,
        protect: <Rect>[const Rect.fromLTWH(0, 0, 2, 2)]);
    expectRgb(rgbAt(d, 4, 0, 0), const Color(0xFFFFFFFF), tol: 0);
    expectRgb(rgbAt(d, 4, 1, 1), const Color(0xFFFFFFFF), tol: 0);
    expectRgb(rgbAt(d, 4, 2, 0), kReadingPaperDark);
    expectRgb(rgbAt(d, 4, 3, 1), kReadingPaperDark);
  });

  test('protect 越界不抛（矩形可以超出页面）', () {
    final Uint8List d = page(2, 2, 255, 255, 255);
    expect(
      () => recolorPageBgra(d, kDark,
          width: 2, height: 2,
          protect: <Rect>[const Rect.fromLTRB(-10, -10, 99, 99)]),
      returnsNormally,
    );
    // 整页都在保护矩形里 ⟹ 一个像素都没动。
    expectRgb(rgbAt(d, 2, 1, 1), const Color(0xFFFFFFFF), tol: 0);
  });

  test('alpha 不受影响', () {
    final Uint8List d = page(1, 1, 255, 255, 255, a: 128);
    recolorPageBgra(d, kDark, width: 1, height: 1);
    expect(d[3], 128);
  });

  test('坏输入原样返回：矩阵长度不对 / 不知道宽高 / 空光栅', () {
    final Uint8List a = page(1, 1, 255, 255, 255);
    recolorPageBgra(a, <double>[1, 0, 0], width: 1, height: 1);
    expect(rgbAt(a, 1, 0, 0), <int>[255, 255, 255]);

    final Uint8List b = page(1, 1, 255, 255, 255);
    recolorPageBgra(b, kDark); // 没给宽高：不猜，不动
    expect(rgbAt(b, 1, 0, 0), <int>[255, 255, 255]);

    expect(recolorPageBgra(Uint8List(0), kDark, width: 1, height: 1), isEmpty);
  });

  test('保护矩形给了矩阵 ⟹ 图片只被压暗（EPUB 那条 darkImageMatrix），外面仍是纸墨',
     () {
    // 与 epub_layout.dart:709 完全同一个函数：EPUB 插图怎么压暗，PDF 图片就怎么压。
    final List<double> dim = darkImageMatrix(paper: kReadingPaperDark);
    final int paperR = (kReadingPaperDark.toARGB32() >> 16) & 0xFF;
    final double wantR = 255 * (1 - kDarkImageDim) + paperR * kDarkImageDim;
    final Uint8List d = page(4, 1, 255, 255, 255);
    recolorPageBgra(d, kDark,
        width: 4,
        height: 1,
        protect: <Rect>[const Rect.fromLTWH(0, 0, 2, 1)],
        protectMatrix: dim);
    final List<int> img = rgbAt(d, 4, 0, 0);
    expect(img[0], closeTo(wantR, 2), reason: '图片区按变暗矩阵走，不是原色也不是纸色');
    expect(img[0], lessThan(255));
    expectRgb(rgbAt(d, 4, 3, 0), kReadingPaperDark);
  });

  test('强度 0 = 图片原样；强度 1 = 图片整块变成纸色', () {
    final Uint8List keep = page(2, 1, 255, 255, 255);
    recolorPageBgra(keep, kDark,
        width: 2,
        height: 1,
        protect: <Rect>[const Rect.fromLTWH(0, 0, 1, 1)],
        protectMatrix: darkImageMatrix(paper: kReadingPaperDark, strength: 0));
    expectRgb(rgbAt(keep, 2, 0, 0), const Color(0xFFFFFFFF), tol: 0);

    final Uint8List gone = page(2, 1, 255, 255, 255);
    recolorPageBgra(gone, kDark,
        width: 2,
        height: 1,
        protect: <Rect>[const Rect.fromLTWH(0, 0, 1, 1)],
        protectMatrix: darkImageMatrix(paper: kReadingPaperDark, strength: 1));
    expectRgb(rgbAt(gone, 2, 0, 0), kReadingPaperDark);
  });

  test('protectMatrix 长度不对时退回「原样保留」，不会把整页弄花', () {
    final Uint8List d = page(2, 1, 255, 255, 255);
    recolorPageBgra(d, kDark,
        width: 2,
        height: 1,
        protect: <Rect>[const Rect.fromLTWH(0, 0, 1, 1)],
        protectMatrix: <double>[1, 0, 0]);
    expectRgb(rgbAt(d, 2, 0, 0), const Color(0xFFFFFFFF), tol: 0);
  });
}
