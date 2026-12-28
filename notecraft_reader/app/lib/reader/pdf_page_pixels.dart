// PDF 页面深色重着色：把 pdfium 渲染出来的「白纸黑字」光栅，按 paper_tone.dart
// 那套线性变换（darkRasterMatrix）改写成用户选定的纸色 / 字色；页内图片对象可以
// 原样留下（用户 2026-11-07：「能不能让用户自己决定纸面的色彩和文字的色彩」＋
// 「图片正常显示，而不是统一的暴力反色」），也可以按 EPUB 那套只压暗
// （darkImageMatrix，用户 2026-11-07 第 3 点：「给 pdf 图片加个和 epub 一样的
// 变暗滤镜」——两处共用 paper_tone.dart 里同一个函数，没有第二份实现）。
//
// 为什么这件事有时得在 CPU 上做：ColorFilter.matrix 是整张一次过，没法「跳过某
// 几块像素」，而图片对象的位置只有光栅阶段才知道（pdfrx 把矩形传进钩子）。
import 'dart:typed_data';
import 'dart:ui' show Rect;

/// 4×5 矩阵的查表版：每个通道三条 256 项表 + 常数项。
///
/// 1400×1900 的页面逐像素做浮点乘法要几十毫秒，查表只要几毫秒（缩放时每页都要
/// 走一遍，这个差别肉眼可见）。
class _Lut {
  _Lut(List<double> m)
      : r = Int32List(768),
        g = Int32List(768),
        b = Int32List(768),
        offR = m[4].round(),
        offG = m[9].round(),
        offB = m[14].round() {
    for (int v = 0; v < 256; v++) {
      r[v] = (m[0] * v).round();
      r[256 + v] = (m[1] * v).round();
      r[512 + v] = (m[2] * v).round();
      g[v] = (m[5] * v).round();
      g[256 + v] = (m[6] * v).round();
      g[512 + v] = (m[7] * v).round();
      b[v] = (m[10] * v).round();
      b[256 + v] = (m[11] * v).round();
      b[512 + v] = (m[12] * v).round();
    }
  }

  final Int32List r;
  final Int32List g;
  final Int32List b;
  final int offR;
  final int offG;
  final int offB;

  static int _clamp(int v) => v < 0 ? 0 : (v > 255 ? 255 : v);

  /// 就地改写 `[start, end)` 这段 BGRA（end 由调用方保证落在行尾）。
  void apply(Uint8List buf, int start, int end) =>
      applyFrom(buf, buf, start, end);

  /// 从 [src] 读、往 [dst] 写同一段区间（用来对「底片」再套一次矩阵）。
  void applyFrom(Uint8List src, Uint8List dst, int start, int end) {
    for (int i = start; i + 3 < end; i += 4) {
      final int bb = src[i];
      final int gg = src[i + 1];
      final int rr = src[i + 2];
      dst[i + 2] = _clamp(r[rr] + r[256 + gg] + r[512 + bb] + offR);
      dst[i + 1] = _clamp(g[rr] + g[256 + gg] + g[512 + bb] + offG);
      dst[i] = _clamp(b[rr] + b[256 + gg] + b[512 + bb] + offB);
    }
  }
}

/// 用 [matrix]（`darkRasterMatrix()` 的输出，4×5 行主序）重写整页 BGRA 光栅。
///
/// [protect] 里的矩形（**渲染像素坐标**）走 [protectMatrix]：
/// - [protectMatrix] 为 null ⟹ 原样保留（「图片保持原色」）；
/// - 给了矩阵 ⟹ 只对图片区域套一次（`darkImageMatrix()` 的输出就是变暗滤镜，
///   与 EPUB 插图同一条算法，只是这里按矩形挑像素）。
///
/// alpha 不受影响：矩阵第四行本来就 `0,0,0,1,0`。
Uint8List recolorPageBgra(
  Uint8List bgra,
  List<double> matrix, {
  int width = 0,
  int height = 0,
  List<Rect> protect = const <Rect>[],
  List<double>? protectMatrix,
}) {
  if (matrix.length != 20 || bgra.length < 4) return bgra;
  if (width <= 0 || height <= 0) {
    // 不知道宽度就没法按行还原保护矩形；这时宁可不做，也不猜。
    return bgra;
  }

  final _Lut? dim =
      (protectMatrix != null && protectMatrix.length == 20)
          ? _Lut(protectMatrix)
          : null;
  // 保护矩形里的像素要么原样还原、要么只套变暗矩阵 —— 两条路都得从**改写前**的
  // 底片算：拿已经着过色的像素再压暗，得到的永远是纸色（实测 189 → 36）。
  final Uint8List? original =
      protect.isEmpty ? null : Uint8List.fromList(bgra);

  _Lut(matrix).apply(bgra, 0, bgra.length);

  if (protect.isEmpty) return bgra;
  final int stride = width * 4;
  for (final Rect box in protect) {
    final int x0 = box.left.floor().clamp(0, width);
    final int x1 = box.right.ceil().clamp(0, width);
    final int y0 = box.top.floor().clamp(0, height);
    final int y1 = box.bottom.ceil().clamp(0, height);
    if (x1 <= x0 || y1 <= y0) continue;
    for (int y = y0; y < y1; y++) {
      final int start = y * stride + x0 * 4;
      final int end = y * stride + x1 * 4;
      if (end > bgra.length) break;
      if (dim != null) {
        dim.applyFrom(original!, bgra, start, end);
      } else {
        bgra.setRange(start, end, original!, start);
      }
    }
  }
  return bgra;
}
