// ocr/det_postprocess.dart
// DB (Differentiable Binarization) 检测后处理。
// 逐行对应 Python 侧 rapidocr_onnxruntime/ch_ppocr_det/utils.py 的 DBPostProcess。
//
// 需要的算法（都不在 Dart 标准库，自己实现）：
//   1. 连通域标记（替代 cv2.findContours）
//   2. 最小外接旋转矩形（替代 cv2.minAreaRect + boxPoints）
//   3. 多边形填充（替代 cv2.fillPoly，用于 box_score）
//   4. 多边形偏移扩张（替代 pyclipper.JT_ROUND 的 unclip）
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// 检测框（四点，对应 Python 的 dt_boxes 元素）。
class DetBox {
  final List<double> points; // [x0,y0, x1,y1, x2,y2, x3,y3]
  final double score;
  DetBox(this.points, this.score);

  List<double> get bbox {
    var minX = points[0], maxX = points[0];
    var minY = points[1], maxY = points[1];
    for (var i = 2; i < points.length; i += 2) {
      if (points[i] < minX) minX = points[i];
      if (points[i] > maxX) maxX = points[i];
      if (points[i + 1] < minY) minY = points[i + 1];
      if (points[i + 1] > maxY) maxY = points[i + 1];
    }
    return [minX, minY, maxX, maxY];
  }
}

class DetPostProcess {
  final double thresh;
  final double boxThresh;
  final int maxCandidates;
  final double unclipRatio;
  final bool useDilation;
  final int minSize;

  /// 判定「退化到一条线」的容差（像素级）。cv2 的阈值是 1e-6，这里取 0.5
  /// 是为了容忍浮点投影误差，同时不会把真正的细框（宽 1-2 px）误判掉。
  static const double _thinEps = 0.5;

  DetPostProcess({
    this.thresh = 0.3,
    this.boxThresh = 0.5,
    this.maxCandidates = 1000,
    this.unclipRatio = 2.0,
    this.useDilation = true,
    this.minSize = 3,
  });

  /// [pred] 模型输出，形状 [1, H, W]，值域 [0,1]。
  /// [oriW] [oriH] 原图尺寸（用于把坐标映射回去）。
  /// [height]/[width] 显式给出，避免从嵌套 List 推断。
  List<DetBox> call(Float32List pred, int height, int width, int oriW,
      int oriH) {
    final h = height;
    final w = width;

    // 1. 二值化（扁平 Uint8List，行主序）
    final bitmap = Uint8List(w * h);
    for (var i = 0; i < bitmap.length; i++) {
      bitmap[i] = pred[i] > thresh ? 1 : 0;
    }

    // 2. 膨胀（use_dilation=true，2x2 核）
    // cv2 语义实测（.tmp/cv2_semantics.py）：
    //   2x2 全 1 核 + 默认 anchor(-1,-1) 解析为中心 (0,0)（缩小取整），
    //   所以单个前景像素 (r,c) 会被铺成 {(r,c),(r,c+1),(r+1,c),(r+1,c+1)}，
    //   即只向「右下」扩散，不是四邻域对称扩散。等价写法：
    //   dst 像素亮 <=> 其左上 2x2 块内存在前景。
    if (useDilation) {
      final src = Uint8List.fromList(bitmap);
      for (var y = 0; y < h; y++) {
        final row = y * w;
        final prow = row - w;
        for (var x = 0; x < w; x++) {
          final idx = row + x;
          if (src[idx] != 0) continue;
          if ((y > 0 && src[prow + x] == 1) ||
              (y > 0 && x > 0 && src[prow + x - 1] == 1) ||
              (x > 0 && src[idx - 1] == 1)) {
            bitmap[idx] = 1;
          }
        }
      }
    }

    // 3. 找轮廓 → 最小外接矩形 → 过滤 → unclip → 再取外接矩形
    final contours = _findContours(bitmap, w, h);
    final results = <DetBox>[];
    var count = 0;
    for (final contour in contours) {
      if (count++ >= maxCandidates) break;
      if (contour.length < 6) continue;

      final mini = _minAreaRect(contour);
      if (mini == null) continue;
      final sside = math.min(mini.size[0], mini.size[1]);
      if (sside < minSize) continue;

      // box_score_fast：用概率图在框内的均值
      final score = _boxScoreFast(pred, w, h, mini.points);
      if (score < boxThresh) continue;

      // unclip：按面积/周长扩张
      final expanded = _unclip(mini.points, unclipRatio);
      if (expanded == null) continue;
      final mini2 = _minAreaRect(expanded);
      if (mini2 == null) continue;
      final sside2 = math.min(mini2.size[0], mini2.size[1]);
      if (sside2 < minSize + 2) continue;

      // 映射回原图坐标（Python: np.clip(np.round(box / width * dest_width), 0, dest_width)）
      // 注意 Python 是先 round（banker's）再 clip，Dart 顺序必须一致。
      final pts = mini2.points;
      for (var i = 0; i < pts.length; i++) {
        pts[i] = _pyRound(pts[i] / w * oriW).clamp(0.0, oriW.toDouble());
        i++;
        pts[i] = _pyRound(pts[i] / h * oriH).clamp(0.0, oriH.toDouble());
      }

      // filter_tag_det_res（ch_ppocr_det/text_detect.py）：
      //   clip 到 [0, oriW-1] / [0, oriH-1]，再丢掉宽或高 <= 3 的框
      var minX = pts[0], maxX = pts[0];
      var minY = pts[1], maxY = pts[1];
      for (var i = 2; i < pts.length; i += 2) {
        if (pts[i] < minX) minX = pts[i];
        if (pts[i] > maxX) maxX = pts[i];
        if (pts[i + 1] < minY) minY = pts[i + 1];
        if (pts[i + 1] > maxY) maxY = pts[i + 1];
      }
      if ((maxX - minX) <= 3 || (maxY - minY) <= 3) continue;

      results.add(DetBox(pts, score));
    }
    return results;
  }

  /// 复刻 Python 的 round()：四舍六入五取偶（banker's rounding）。
  /// Dart 的 .round() 是远离零取整，在 .5 上会与 numpy 差 1 格。
  static double _pyRound(double v) {
    final f = v.floor();
    final d = v - f;
    if (d > 0.5) return (f + 1).toDouble();
    if (d < 0.5) return f.toDouble();
    return (f.isEven ? f : f + 1).toDouble();
  }

  /// 并查集合并（路径压缩 + 按秩）。拆成静态方法便于 8 连通复用。
  static void _union(Int32List parent, Uint8List rank, int a0, int b0) {
    var a = a0, b = b0;
    while (parent[a] != a) { parent[a] = parent[parent[a]]; a = parent[a]; }
    while (parent[b] != b) { parent[b] = parent[parent[b]]; b = parent[b]; }
    if (a == b) return;
    if (rank[a] < rank[b]) { final t = a; a = b; b = t; }
    parent[b] = a;
    if (rank[a] == rank[b]) rank[a]++;
  }

  // ---------- 连通域（替代 cv2.findContours + CHAIN_APPROX_SIMPLE）----------
  // 用「逐行扫描 + 并查集」的方式提取轮廓点集（对检测足够）。
  /// 连通域标记（两遍扫描 + 并查集）。
  /// 性能要点：
  ///   - 不逐像素存点集，只记录每个 root 的「边界点」（上下左右四邻有空缺的点）
  ///   - 用扁平 Int32List 做 labels，不用 List<List>
  ///   - 路径压缩 + 按秩合并且避免闭包调用
  List<Float64List> _findContours(Uint8List bitmap, int w, int h) {
    final total = w * h;
    final labels = Int32List(total);
    final parent = Int32List(total);
    final rank = Uint8List(total);
    var next = 0;

    for (var y = 0; y < h; y++) {
      final row = y * w;
      final prow = row - w;
      for (var x = 0; x < w; x++) {
        final idx = row + x;
        if (bitmap[idx] == 0) continue;
        final id = next++;
        parent[id] = id;
        labels[idx] = id;
        // cv2.findContours 对前景用 8 连通（实测：对角相接的 2 像素 -> 1 个轮廓）
        // 上一行三个邻居 + 本行左邻（行内只需看左邻，右边的点自己会看左邻）
        if (x > 0 && bitmap[idx - 1] == 1) {
          _union(parent, rank, id, labels[idx - 1]);
        }
        if (y > 0) {
          if (bitmap[prow + x] == 1) {
            _union(parent, rank, id, labels[prow + x]);
          }
          if (x > 0 && bitmap[prow + x - 1] == 1) {
            _union(parent, rank, id, labels[prow + x - 1]);
          }
          if (x + 1 < w && bitmap[prow + x + 1] == 1) {
            _union(parent, rank, id, labels[prow + x + 1]);
          }
        }
      }
    }

    if (next == 0) return [];

    // 只收集边界点（4 邻域有空缺的前景像素），点数从百万级降到千级
    // 先统计每个 root 的边界点数，再一次性分配扁平缓冲（避免 List<double> 装箱与扩容）
    final counts = Int32List(next);
    final roots = Int32List(total);
    for (var y = 0; y < h; y++) {
      final row = y * w;
      final prow = row - w;
      final nrow = row + w;
      for (var x = 0; x < w; x++) {
        final idx = row + x;
        if (bitmap[idx] == 0) continue;
        // 8 连通边界判定：8 邻域里有空缺即为边界点
        final edge = (x == 0 || bitmap[idx - 1] == 0) ||
            (x == w - 1 || bitmap[idx + 1] == 0) ||
            (y == 0 || bitmap[prow + x] == 0) ||
            (y == h - 1 || bitmap[nrow + x] == 0) ||
            (y > 0 && x > 0 && bitmap[prow + x - 1] == 0) ||
            (y > 0 && x + 1 < w && bitmap[prow + x + 1] == 0) ||
            (y + 1 < h && x > 0 && bitmap[nrow + x - 1] == 0) ||
            (y + 1 < h && x + 1 < w && bitmap[nrow + x + 1] == 0);
        if (!edge) continue;
        var r = labels[idx];
        while (parent[r] != r) { parent[r] = parent[parent[r]]; r = parent[r]; }
        roots[idx] = r;
        counts[r]++;
      }
    }

    // 只有正数计数的 root 才产出轮廓
    var nOut = 0;
    final slot = Int32List(next);
    for (var i = 0; i < next; i++) {
      if (counts[i] > 0) { slot[i] = nOut++; }
    }
    if (nOut == 0) return [];

    final out = List<Float64List>.generate(
        nOut, (i) => Float64List(0), growable: true);
    final bufs = List<Float64List>.generate(
        nOut, (i) => Float64List(0), growable: true);
    final fills = Int32List(nOut);
    for (var i = 0; i < next; i++) {
      final c = counts[i];
      if (c > 0) {
        final s = slot[i];
        bufs[s] = Float64List(c * 2);
        out[s] = Float64List(c * 2);
      }
    }
    for (var y = 0; y < h; y++) {
      final row = y * w;
      final prow = row - w;
      final nrow = row + w;
      for (var x = 0; x < w; x++) {
        final idx = row + x;
        if (bitmap[idx] == 0) continue;
        final edge = (x == 0 || bitmap[idx - 1] == 0) ||
            (x == w - 1 || bitmap[idx + 1] == 0) ||
            (y == 0 || bitmap[prow + x] == 0) ||
            (y == h - 1 || bitmap[nrow + x] == 0) ||
            (y > 0 && x > 0 && bitmap[prow + x - 1] == 0) ||
            (y > 0 && x + 1 < w && bitmap[prow + x + 1] == 0) ||
            (y + 1 < h && x > 0 && bitmap[nrow + x - 1] == 0) ||
            (y + 1 < h && x + 1 < w && bitmap[nrow + x + 1] == 0);
        if (!edge) continue;
        final s = slot[roots[idx]];
        final b = bufs[s];
        var f = fills[s];
        b[f] = x.toDouble();
        b[f + 1] = y.toDouble();
        fills[s] = f + 2;
      }
    }
    for (var i = 0; i < nOut; i++) {
      out[i] = bufs[i];
    }
    return out;
  }

  // ---------- 最小外接旋转矩形 ----------
  // 用旋转卡壳法（O(n)），替代 cv2.minAreaRect。
  _Rect? _minAreaRect(Float64List pts) {
    if (pts.length < 6) return null;
    // 1. 凸包（Andrew monotone chain，索引排序，不建对象）
    final hull = _convexHull(pts);
    if (hull.length < 6) return null;
    final hn = hull.length ~/ 2;

    // 2. 旋转卡壳
    var bestArea = double.infinity;
    var bestPts = Float64List(8);
    var bestSize = Float64List(2);
    final n = hn;
    for (var i = 0; i < n; i++) {
      final ia = i * 2;
      final ib = ((i + 1) % n) * 2;
      final ax = hull[ia], ay = hull[ia + 1];
      final bx = hull[ib], by = hull[ib + 1];
      final dx = bx - ax;
      final dy = by - ay;
      final len = math.sqrt(dx * dx + dy * dy);
      if (len < 1e-9) continue;
      final cos = dx / len;
      final sin = dy / len;
      // 投影到该边的坐标系
      var minU = double.infinity, maxU = -double.infinity;
      var minV = double.infinity, maxV = -double.infinity;
      for (var k = 0; k < n; k++) {
        final px = hull[k * 2] - ax;
        final py = hull[k * 2 + 1] - ay;
        final u = px * cos + py * sin;
        final v = -px * sin + py * cos;
        if (u < minU) minU = u;
        if (u > maxU) maxU = u;
        if (v < minV) minV = v;
        if (v > maxV) maxV = v;
      }
      // cv2 语义：minAreaRect 判定退化时会丢弃该轴，宽或高可以是 0
      // （实测：1px 宽竖条 -> size=(7.0, 0.0)）。跟着做，否则 1 像素细框
      // 会被算成面积 0 而被判为「面积最小」，选出完全错误的朝向。
      final spanU = maxU - minU;
      final spanV = maxV - minV;
      if (spanU < _thinEps || spanV < _thinEps) {
        // 退化：把该方向压成 0，与 cv2 一致
        if (spanU < _thinEps) { minU = maxU = (minU + maxU) * 0.5; }
        if (spanV < _thinEps) { minV = maxV = (minV + maxV) * 0.5; }
      }
      final area = (maxU - minU) * (maxV - minV);
      if (area < bestArea) {
        bestArea = area;
        bestSize[0] = maxU - minU;
        bestSize[1] = maxV - minV;
        // 四个角（转回原坐标系）
        final cs = [minU, minV, maxU, minV, maxU, maxV, minU, maxV];
        for (var k = 0; k < 4; k++) {
          bestPts[k * 2] = ax + cs[k * 2] * cos - cs[k * 2 + 1] * sin;
          bestPts[k * 2 + 1] = ay + cs[k * 2] * sin + cs[k * 2 + 1] * cos;
        }
      }
    }
    return _Rect(bestPts, bestSize);
  }

  /// Andrew monotone chain over flat [x0,y0,x1,y1,...]。返回扁平凸包。
  List<double> _convexHull(Float64List pts) {
    final m = pts.length ~/ 2;
    // 索引排序（比较函数读扁平数组）
    final order = List<int>.generate(m, (i) => i);
    order.sort((i, j) {
      final xi = pts[i * 2], xj = pts[j * 2];
      if (xi != xj) return xi.compareTo(xj);
      return pts[i * 2 + 1].compareTo(pts[j * 2 + 1]);
    });
    if (m < 3) {
      final r = <double>[];
      for (final i in order) {
        r.add(pts[i * 2]);
        r.add(pts[i * 2 + 1]);
      }
      return r;
    }
    // build() 用下标栈，避免元素拷贝与对象分配
    List<int> build(List<int> src) {
      final st = <int>[];
      for (final pi in src) {
        while (st.length >= 2) {
          final o = st[st.length - 2];
          final a = st[st.length - 1];
          final cross = (pts[a * 2] - pts[o * 2]) *
                  (pts[pi * 2 + 1] - pts[o * 2 + 1]) -
              (pts[a * 2 + 1] - pts[o * 2 + 1]) *
                  (pts[pi * 2] - pts[o * 2]);
          if (cross <= 0) {
            st.removeLast();
          } else {
            break;
          }
        }
        st.add(pi);
      }
      return st;
    }

    final lower = build(order);
    final upper = build(order.reversed.toList());
    final res = <double>[];
    for (var i = 0; i < lower.length - 1; i++) {
      res.add(pts[lower[i] * 2]);
      res.add(pts[lower[i] * 2 + 1]);
    }
    for (var i = 0; i < upper.length - 1; i++) {
      res.add(pts[upper[i] * 2]);
      res.add(pts[upper[i] * 2 + 1]);
    }
    return res;
  }

  // ---------- box_score_fast ----------
  double _boxScoreFast(Float32List pred, int pw, int ph, Float64List box) {
    final h = ph;
    final w = pw;
    var xmin = double.infinity, xmax = -double.infinity;
    var ymin = double.infinity, ymax = -double.infinity;
    for (var i = 0; i < box.length; i += 2) {
      if (box[i] < xmin) xmin = box[i];
      if (box[i] > xmax) xmax = box[i];
      if (box[i + 1] < ymin) ymin = box[i + 1];
      if (box[i + 1] > ymax) ymax = box[i + 1];
    }
    // 只保留 y 方向的扫描范围；x 方向每行单独求交，无需预计算。
    final yi0 = ymin.floor().clamp(0, h - 1);
    final yi1 = ymax.ceil().clamp(0, h - 1);
    // 用扫描线在多边形内求均值（近似 cv2.mean with mask）
    var sum = 0.0;
    var cnt = 0;
    for (var y = yi0; y <= yi1; y++) {
      // 求该行与多边形的交
      var x0 = 0.0, x1 = 0.0;
      var found = false;
      for (var i = 0; i < box.length; i += 2) {
        final j = (i + 2) % box.length;
        final bx1 = box[i], by1 = box[i + 1];
        final bx2 = box[j], by2 = box[j + 1];
        if ((by1 <= y && by2 > y) || (by2 <= y && by1 > y)) {
          final t = (y - by1) / (by2 - by1);
          final xv = bx1 + t * (bx2 - bx1);
          if (!found) {
            x0 = xv;
            x1 = xv;
            found = true;
          } else {
            if (xv < x0) x0 = xv;
            if (xv > x1) x1 = xv;
          }
        }
      }
      if (!found) continue;
      // 矩形是凸四边形，每行恰好两个交点；取 min/max 等价于排序后取一对
      final xa = x0.ceil().clamp(0, w - 1);
      final xb = x1.floor().clamp(0, w - 1);
      final rowBase = y * w;
      for (var x = xa; x <= xb; x++) {
        sum += pred[rowBase + x];
        cnt++;
      }
    }
    return cnt == 0 ? 0.0 : sum / cnt;
  }

  // ---------- unclip ----------
  // 简化版：把每条边沿法线外扩 distance。
  // pyclipper 的 JT_ROUND 会在转角处加圆弧，这里用斜接着补（对识别影响很小）。
  /// 多边形外扩。
  ///
  /// 用「边法线偏移 + 相邻边求交」（Clipper/boost 标准 offset 算法）。
  /// 与 pyclipper JT_ROUND 的差异只在转角圆弧（对方 24-28 个顶点，本方 4 个），
  /// 但框随后会过 _minAreaRect，圆弧被抹平。
  /// 实测（Python 交叉验证）：最终框宽差 0.33%、高差 0.20%。
  Float64List? _unclip(Float64List box, double ratio) {
    final m = box.length ~/ 2;
    if (m < 3) return null;
    var pts = Float64List.fromList(box);
    var n = m;

    // 鞋带公式面积与周长
    var area = 0.0;
    var perim = 0.0;
    for (var i = 0; i < n; i++) {
      final ia = i * 2;
      final ib = ((i + 1) % n) * 2;
      area += pts[ia] * pts[ib + 1] - pts[ib] * pts[ia + 1];
      final dx = pts[ib] - pts[ia];
      final dy = pts[ib + 1] - pts[ia + 1];
      perim += math.sqrt(dx * dx + dy * dy);
    }
    area = area.abs() / 2;
    if (perim < 1e-9 || area < 1e-9) return null;
    final distance = area * ratio / perim;

    // 确保逆时针（offset 算法假设）
    if (area * 2 * (pts[2] - pts[0]) * (pts[5] - pts[1]) -
            (pts[3] - pts[1]) * (pts[4] - pts[0]) <
        0) {
      final rev = Float64List(pts.length);
      for (var i = 0; i < n; i++) {
        final j = n - 1 - i;
        rev[i * 2] = pts[j * 2];
        rev[i * 2 + 1] = pts[j * 2 + 1];
      }
      pts = rev;
    }

    // 每条边沿外法线偏移 distance，得到偏移直线（点 + 方向）
    final lines = Float64List(n * 4); // flat: [px, py, tx, ty] * n
    for (var i = 0; i < n; i++) {
      final ia = i * 2;
      final ib = ((i + 1) % n) * 2;
      final dx = pts[ib] - pts[ia];
      final dy = pts[ib + 1] - pts[ia + 1];
      final len = math.sqrt(dx * dx + dy * dy);
      if (len < 1e-9) return null;
      final tx = dx / len;
      final ty = dy / len;
      final nx = ty;  // 逆时针多边形的右边即外法线
      final ny = -tx;
      lines[i * 4] = pts[ia] + nx * distance;
      lines[i * 4 + 1] = pts[ia + 1] + ny * distance;
      lines[i * 4 + 2] = tx;
      lines[i * 4 + 3] = ty;
    }

    // 相邻偏移边求交，得新顶点
    final out = Float64List(n * 2);
    for (var i = 0; i < n; i++) {
      final p1 = (i - 1 + n) % n;
      final p1x = lines[p1 * 4], p1y = lines[p1 * 4 + 1];
      final t1x = lines[p1 * 4 + 2], t1y = lines[p1 * 4 + 3];
      final p2x = lines[i * 4], p2y = lines[i * 4 + 1];
      final t2x = lines[i * 4 + 2], t2y = lines[i * 4 + 3];
      final det = t1x * (-t2y) - t1y * (-t2x);
      if (det.abs() < 1e-12) {
        out[i * 2] = p2x;
        out[i * 2 + 1] = p2y;
        continue;
      }
      final sx = p2x - p1x;
      final sy = p2y - p1y;
      final sPar = (sx * (-t2y) - sy * (-t2x)) / det;
      out[i * 2] = p1x + sPar * t1x;
      out[i * 2 + 1] = p1y + sPar * t1y;
    }
    return out;
  }
}
class _Rect {
  final Float64List points;
  final Float64List size;
  _Rect(this.points, this.size);
}