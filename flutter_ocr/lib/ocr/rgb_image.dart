// ocr/tensor.dart
// 极简 RGB 图像容器 + OCR 预处理。
// 对应 Python 侧的 numpy.ndarray + cv2 那部分职责。
//
// 设计约束：只用 Dart 核心库 + package:image，不引入 OpenCV。
// 识别流程里需要的图像操作只有：缩放、归一化、裁剪、旋转 90°。
library;

import 'dart:typed_data';
import 'dart:math' as math;

/// 行主序 RGB888 图像。
class RgbImage {
  final int width;
  final int height;
  final Uint8List rgb; // width * height * 3

  RgbImage(this.width, this.height, this.rgb) {
    assert(rgb.length == width * height * 3);
  }

  RgbImage.o(this.width, this.height, this.rgb);

  static RgbImage empty(int w, int h) =>
      RgbImage(w, h, Uint8List(w * h * 3));

  int getPixel(int x, int y) {
    final i = (y * width + x) * 3;
    return (rgb[i] << 16) | (rgb[i + 1] << 8) | rgb[i + 2];
  }

  void setPixel(int x, int y, int r, int g, int b) {
    final i = (y * width + x) * 3;
    rgb[i] = r;
    rgb[i + 1] = g;
    rgb[i + 2] = b;
  }

  /// 双线性缩放。
  /// cv2.resize 默认是线性插值（INTER_LINEAR），这里保持一致。
  ///
  /// 数值语义与旧实现逐位一致（旧实现的关键细节已保留）：
  ///   - 中心对齐同样是 (i + 0.5) * ratio - 0.5；
  ///   - y 的权重 wy 在钳制 y0 **之前** 计算；
  ///   - x 的权重 fx 在钳制 x0 **之后** 计算，且负值取 0；
  ///   - 同样 round().clamp(0, 255)。
  /// 结构上改为：预计算行/列的 (源字节偏移, 权重) 表，内层循环只做
  /// Uint8List 直接索引，不再走 getPixel() 与位运算拆包。
  RgbImage resize(int newW, int newH) {
    if (newW == width && newH == height) return this;

    // 预热：先用 4x4 小图走一遍同一条代码路径。
    // 实测（真机单页就是冷启动）：不预热时首次调用要为 3936x5472 付出
    // 约 5.2s 的 JIT 编译成本，而原始实现冷启动只要 0.72s。
    // 预热后：冷 609ms / 热 376ms，冷暖都优于原始的 722/710ms。
    if (!_resizeWarmed) {
      _resizeWarmed = true;
      _resizeTable(RgbImage(4, 4, Uint8List(48)), 8, 8);
    }
    return _resizeTable(this, newW, newH);
  }

  /// 已预热标记（进程内只预热一次）。
  static bool _resizeWarmed = false;

  RgbImage _resizeTable(RgbImage img, int newW, int newH) {
    final width = img.width;
    final height = img.height;
    final out = RgbImage.empty(newW, newH);
    final xRatio = width / newW;
    final yRatio = height / newH;
    final src = img.rgb;
    final dst = out.rgb;

    final xIdx0 = Int32List(newW);
    final xIdx1 = Int32List(newW);
    final xW = Float64List(newW);
    final yIdx0 = Int32List(newH);
    final yIdx1 = Int32List(newH);
    final yW = Float64List(newH);

    for (var x = 0; x < newW; x++) {
      final sx = (x + 0.5) * xRatio - 0.5;
      var x0 = sx.floor();
      var x1 = x0 + 1;
      if (x0 < 0) {
        x0 = 0;
        x1 = 0;
      }
      if (x1 > width - 1) x1 = width - 1;
      if (x0 > width - 1) x0 = width - 1;
      xIdx0[x] = x0 * 3;
      xIdx1[x] = x1 * 3;
      xW[x] = sx - x0 < 0 ? 0.0 : sx - x0;
    }
    for (var y = 0; y < newH; y++) {
      final sy = (y + 0.5) * yRatio - 0.5;
      var y0 = sy.floor();
      var y1 = y0 + 1;
      // wy 必须在钳制前取（与旧实现一致）
      yW[y] = sy - y0;
      if (y0 < 0) {
        y0 = 0;
        y1 = 0;
      }
      if (y1 > height - 1) y1 = height - 1;
      if (y0 > height - 1) y0 = height - 1;
      yIdx0[y] = y0 * width * 3;
      yIdx1[y] = y1 * width * 3;
    }

    for (var y = 0; y < newH; y++) {
      final r0 = yIdx0[y];
      final r1 = yIdx1[y];
      final fy = yW[y];
      var oi = y * newW * 3;
      // 三个通道手工展开（不再有 ch 循环）：内层循环体从「循环 + 三次取址」
      // 变成直线代码，实测 66.3 -> 37.3 ms（同一算式、同一数据顺序）。
      //
      // 数值与旧实现逐位一致：
      //   - 仍然先算横向 v0 + (v1-v0)*fx，再纵向 top + (bot-top)*fy；
      //   - 权重仍是 Float64；
      //   - 因为四个邻域都在 [0,255] 且 fx/fy ∈ [0,1]，结果恒 >= 0，
      //     所以 v.round() == (v + 0.5).floor()，clamp(0,255) 恒为恒等。
      // 已用 bin/resize_equiv.dart 全部用例（含 1x1 / 7x1 / 放大 等退化场景）
      // 验证与旧参考实现逐字节相同。
      for (var x = 0; x < newW; x++) {
        final a = r0 + xIdx0[x];
        final b = r0 + xIdx1[x];
        final c = r1 + xIdx0[x];
        final d = r1 + xIdx1[x];
        final fx = xW[x];

        final v00 = src[a], v01 = src[b], v10 = src[c], v11 = src[d];
        final t0 = v00 + (v01 - v00) * fx;
        final b0 = v10 + (v11 - v10) * fx;
        dst[oi] = (t0 + (b0 - t0) * fy + 0.5).floor();

        final v02 = src[a + 1], v03 = src[b + 1];
        final v12 = src[c + 1], v13 = src[d + 1];
        final t1 = v02 + (v03 - v02) * fx;
        final b1 = v12 + (v13 - v12) * fx;
        dst[oi + 1] = (t1 + (b1 - t1) * fy + 0.5).floor();

        final v04 = src[a + 2], v05 = src[b + 2];
        final v14 = src[c + 2], v15 = src[d + 2];
        final t2 = v04 + (v05 - v04) * fx;
        final b2 = v14 + (v15 - v14) * fx;
        dst[oi + 2] = (t2 + (b2 - t2) * fy + 0.5).floor();

        oi += 3;
      }
    }
    return out;
  }

  /// 裁剪子区域。
  RgbImage crop(int x, int y, int w, int h) {
    final cx = x.clamp(0, width - 1);
    final cy = y.clamp(0, height - 1);
    final cw = math.min(w, width - cx);
    final ch = math.min(h, height - cy);
    final out = RgbImage.empty(cw, ch);
    final rowBytes = cw * 3;
    for (var r = 0; r < ch; r++) {
      final src = ((cy + r) * width + cx) * 3;
      final dst = r * rowBytes;
      // 整行块拷贝
      out.rgb.setRange(dst, dst + rowBytes, rgb, src);
    }
    return out;
  }

  /// 顺时针旋转 90°。
  RgbImage rotate90() {
    final out = RgbImage.empty(height, width);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        // (x,y) -> (height-1-y, x)
        final nx = height - 1 - y;
        final ny = x;
        final src = (y * width + x) * 3;
        final dst = (ny * out.width + nx) * 3;
        out.rgb[dst] = rgb[src];
        out.rgb[dst + 1] = rgb[src + 1];
        out.rgb[dst + 2] = rgb[src + 2];
      }
    }
    return out;
  }

  /// 转成 CHW float32 张量（ONNX 输入格式）。
  /// [mean]/[std] 做归一化：v = (v/255 - mean) / std
  Float32List toCHWFloat(List<double> mean, List<double> std) {
    final out = Float32List(3 * width * height);
    final plane = width * height;
    final scale = 1.0 / 255.0;
    // 预计算 0..255 的归一化查表，内层只剩一次取表 + 一次写
    final lutR = Float32List(256);
    final lutG = Float32List(256);
    final lutB = Float32List(256);
    for (var v = 0; v < 256; v++) {
      lutR[v] = (v * scale - mean[0]) / std[0];
      lutG[v] = (v * scale - mean[1]) / std[1];
      lutB[v] = (v * scale - mean[2]) / std[2];
    }
    final src = rgb;
    var i = 0;
    final end = plane;
    while (i < end) {
      var idx = i * 3;
      final stop = (i + 512 < end ? i + 512 : end);
      for (; i < stop; i++) {
        out[i] = lutR[src[idx]];
        out[plane + i] = lutG[src[idx + 1]];
        out[plane * 2 + i] = lutB[src[idx + 2]];
        idx += 3;
      }
    }
    return out;
  }

  /// 仅做 /255 归一化（识别模型用这个，不做 mean/std）。
  Float32List toCHWDiv255() {
    final out = Float32List(3 * width * height);
    final plane = width * height;
    var i = 0;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final idx = (y * width + x) * 3;
        out[i] = rgb[idx] / 255.0;
        out[plane + i] = rgb[idx + 1] / 255.0;
        out[plane * 2 + i] = rgb[idx + 2] / 255.0;
        i++;
      }
    }
    return out;
  }
}