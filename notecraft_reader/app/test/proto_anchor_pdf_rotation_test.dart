import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/anchor/anchor.dart';

/// **我的旋转数学与 pdfrx 的旋转数学是同一个东西** —— 这条不是推理，是断言。
///
/// 起因：一个很好的问题 ——「PDF 旋转只有 90° 的整数倍，但它从哪儿当旋转轴？」
///
/// 答案：**没有单独一根轴**。`/Rotate` 是「把内容页那个矩形整体转过去」，轴隐含在
/// 矩形自己的角上；pdfrx 已经把正反两个方向都实现了：
///
/// ```
/// // pdfrx_engine-0.6.1/lib/src/pdf_point.dart:38-71（照抄公式，只改缩进）
/// PdfPoint rotate(int rotation, PdfPage page) {
///   final swap = (page.rotation.index & 1) == 1;
///   final width  = swap ? page.height : page.width;
///   final height = swap ? page.width  : page.height;
///   switch (rotation & 3) {
///     case 0: return this;
///     case 1: return PdfPoint(y, width - x);
///     case 2: return PdfPoint(width - x, height - y);
///     case 3: return PdfPoint(height - y, x);
///   }
/// }
/// // rotateReverse 是它的反向：case 1 是 PdfPoint(width - y, x)
/// ```
///
/// 两边唯一的差别是坐标系：pdfrx 在 **PDF 空间**（y 朝上、原点左下），我在**显示空间**
/// （y 朝下、原点左上，也就是 Flutter 的屏幕坐标）。两地之间只隔一次 y 翻转。
/// 这个文件把那座桥写出来，然后对四个角度逐点断言。
///
/// **为什么值得单独一个文件**：接引擎时「旋转之后笔记错位」是最难查的一类 bug ——
/// 它看起来只是「差了一点点」，而真实原因往往是两个库对 y 轴原点/方向约定不同。
/// 到那时候要重开 PDF、翻页、量像素；现在用纯数学，几毫秒。

/// y 轴翻转。它自己是自己的逆运算，所以正反两个方向共用一个。
Offset _flipY(Offset p, double boxHeight) => Offset(p.dx, boxHeight - p.dy);

/// 旋转之后那个盒子的高：90°/270° 换轴。
double _boxHeight(double w, double h, int rotation) {
  final int q = normalizeRotation(rotation) ~/ 90;
  return (q == 1 || q == 3) ? w : h;
}

/// pdfrx 的 `PdfPoint.rotate`（PDF 空间，y 朝上）。[w]/[h] 是**内容页**宽高。
Offset _pdfrxRotate(Offset p, double w, double h, int rotation) {
  switch (normalizeRotation(rotation) ~/ 90) {
    case 0:
      return p;
    case 1:
      return Offset(p.dy, w - p.dx);
    case 2:
      return Offset(w - p.dx, h - p.dy);
    default:
      return Offset(h - p.dy, p.dx);
  }
}

/// pdfrx 的 `PdfPoint.rotateReverse`（PDF 空间）。
Offset _pdfrxRotateReverse(Offset p, double w, double h, int rotation) {
  switch (normalizeRotation(rotation) ~/ 90) {
    case 0:
      return p;
    case 1:
      return Offset(w - p.dy, p.dx);
    case 2:
      return Offset(w - p.dx, h - p.dy);
    default:
      return Offset(p.dy, h - p.dx);
  }
}

/// 把 pdfrx 的算法走一遍，得到「我的显示空间」里的点。
Offset _viaPdfrx(Offset contentMine, double w, double h, int rotation) {
  final Offset pdf = _flipY(contentMine, h);
  final Offset rotated = _pdfrxRotate(pdf, w, h, rotation);
  return _flipY(rotated, _boxHeight(w, h, rotation));
}

/// [viaPdfrx] 的反向：显示空间 → pdfrx 算法 → 我的内容空间。
Offset _viaPdfrxReverse(Offset displayMine, double w, double h, int rotation) {
  final Offset pdfDisplay = _flipY(displayMine, _boxHeight(w, h, rotation));
  final Offset pdfContent = _pdfrxRotateReverse(pdfDisplay, w, h, rotation);
  return _flipY(pdfContent, h);
}

void main() {
  // 非正方形的纸：换轴之后宽高不同，方向要是搞反了一眼就能看出来。
  const double w = 420;
  const double h = 630;
  const List<int> rotations = <int>[0, 90, 180, 270];

  final List<Offset> samples = <Offset>[
    const Offset(0, 0),
    const Offset(w, 0),
    const Offset(0, h),
    const Offset(w, h),
    const Offset(w / 2, h / 2),
    const Offset(37, 512),
    const Offset(399, 5),
  ];

  test('四个角度：contentToDisplay 与 pdfrx 的 rotate 逐点一致', () {
    for (final int rot in rotations) {
      for (final Offset p in samples) {
        final Offset mine = contentToDisplay(p, w, h, rot);
        final Offset theirs = _viaPdfrx(p, w, h, rot);
        expect(mine.dx, closeTo(theirs.dx, 1e-9), reason: 'rot=$rot p=$p dx');
        expect(mine.dy, closeTo(theirs.dy, 1e-9), reason: 'rot=$rot p=$p dy');
      }
    }
  });

  test('四个角度：displayToContent 与 pdfrx 的 rotateReverse 逐点一致', () {
    for (final int rot in rotations) {
      for (final Offset p in samples) {
        final Offset mine = displayToContent(p, w, h, rot);
        final Offset theirs = _viaPdfrxReverse(p, w, h, rot);
        expect(mine.dx, closeTo(theirs.dx, 1e-9), reason: 'rot=$rot p=$p dx');
        expect(mine.dy, closeTo(theirs.dy, 1e-9), reason: 'rot=$rot p=$p dy');
      }
    }
  });

  test('往返恒等：四个角度下 displayToContent(contentToDisplay(p)) == p', () {
    for (final int rot in rotations) {
      for (final Offset p in samples) {
        final Offset back = displayToContent(contentToDisplay(p, w, h, rot), w, h, rot);
        expect(back.dx, closeTo(p.dx, 1e-9));
        expect(back.dy, closeTo(p.dy, 1e-9));
      }
    }
  });

  test('内容空间原点在 90° 下跑到显示页的右上角（顺时针，不是逆时针）', () {
    // 这条是「方向」的哨兵：把 90° 写成逆时针，四个角的落点会两两互换。
    expect(contentToDisplay(Offset.zero, w, h, 90).dx, closeTo(h, 1e-9));
    expect(contentToDisplay(Offset.zero, w, h, 90).dy, closeTo(0, 1e-9));
    // 内容左下角 -> 显示左上角
    expect(contentToDisplay(const Offset(0, h), w, h, 90).dx, closeTo(0, 1e-9));
    expect(contentToDisplay(const Offset(0, h), w, h, 90).dy, closeTo(0, 1e-9));
  });
}
