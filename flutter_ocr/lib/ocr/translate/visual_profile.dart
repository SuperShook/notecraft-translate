// ocr/translate/visual_profile.dart
// 渲染前的视觉采样（照 retain-pdf 的 visual_profile）：给一个块从页面位图上
// 取「局部背景色」和「文字色」。
//
// 为什么不能硬编码白底黑字：非白底页（深色封面、米色纸、扫描底图）涂白会露
// 白块，译文黑字也会和原底色打架。retain-pdf 的做法是先在页面像素上采样
// background_rgb / text_rgb，再用它们画覆盖块和译文。
library;

import 'dart:math' as math;

import '../rgb_image.dart';
import 'page_render_plan.dart'
    show BlockColors, kBackgroundGridCols, kBackgroundGridRows;

const BlockColors kDefaultBlockColors = BlockColors(
  backgroundRgb: 0xFFFFFF,
  textRgb: 0x000000,
);

/// 从位图 [page]（RGB）上按框 [bboxPx] 采样块颜色。
///
/// * 背景色：框**外**一圈（左右 + 上下）出现最多的颜色（量化到 12 位）；
/// * 文字色：框**内**与背景色差得最远、且出现次数够的量化色；没有就取对比色；
/// * 空图 / 空框 → 默认白底黑字。
BlockColors sampleBlockColors(RgbImage page, List<double> bboxPx) {
  if (bboxPx.length != 4) return kDefaultBlockColors;
  var x0 = bboxPx[0], y0 = bboxPx[1], x1 = bboxPx[2], y1 = bboxPx[3];
  if (x1 < x0) {
    final t = x0;
    x0 = x1;
    x1 = t;
  }
  if (y1 < y0) {
    final t = y0;
    y0 = y1;
    y1 = t;
  }
  final w = page.width, h = page.height;
  if (w <= 0 || h <= 0) return kDefaultBlockColors;

  final boxH = y1 - y0;
  final band = math.max(2.0, math.min(8.0, boxH * 0.25)).round();
  final bgBins = <int, int>{};
  void addBg(int x, int y) {
    if (x < 0 || y < 0 || x >= w || y >= h) return;
    final k = _bucket(page, x, y);
    bgBins[k] = (bgBins[k] ?? 0) + 1;
  }

  final yStart = y0.floor(), yEnd = y1.ceil();
  for (var y = yStart; y < yEnd; y += 2) {
    for (var d = 1; d <= band; d++) {
      addBg(x0.floor() - d, y);
      addBg(x1.ceil() - 1 + d, y);
    }
  }
  final xStart = x0.floor(), xEnd = x1.ceil();
  for (var x = xStart; x < xEnd; x += 2) {
    for (var d = 1; d <= band; d++) {
      addBg(x, y0.floor() - d);
      addBg(x, y1.ceil() - 1 + d);
    }
  }

  var bgKey = 0xFFF;
  if (bgBins.isNotEmpty) {
    var best = -1;
    bgBins.forEach((k, c) {
      if (c > best) {
        best = c;
        bgKey = k;
      }
    });
  }
  final bgRgb = _unbucket(bgKey);

  // 文字色：框内扫描（隔行隔列，省时）。
  final ix0 = math.max(0, x0.floor()), iy0 = math.max(0, y0.floor());
  final ix1 = math.min(w, x1.ceil()), iy1 = math.min(h, y1.ceil());
  if (ix1 <= ix0 || iy1 <= iy0) {
    return BlockColors(backgroundRgb: bgRgb, textRgb: _contrast(bgRgb));
  }
  final fgBins = <int, int>{};
  var total = 0;
  for (var y = iy0; y < iy1; y += 2) {
    for (var x = ix0; x < ix1; x += 2) {
      final k = _bucket(page, x, y);
      fgBins[k] = (fgBins[k] ?? 0) + 1;
      total += 1;
    }
  }
  // 文字色：在「离背景够远（dist>=80）」的桶里，先找最暗的墨色亮度，再在
  // 「亮度 <= 最暗+40」的暗色核心里取出现最多的那一桶。
  // （之前的众数把抗锯齿边缘的浅灰投成文字色：实测 #231f20 的正文被投成 #999999
  //  → 整页译文发灰。真正的墨色是笔画核心的暗色，不是边缘浅灰。同时也不再取
  //  「离背景最远」的桶 —— 那会被彩色小方块把整行染成方块色。）
  final minCount = math.max(2, total ~/ 500);
  final cand = <int, int>{};
  var minLum = 1000.0;
  double lumOf(int k) {
    final int rgb = _unbucket(k);
    return 0.299 * ((rgb >> 16) & 0xFF) +
        0.587 * ((rgb >> 8) & 0xFF) +
        0.114 * (rgb & 0xFF);
  }

  fgBins.forEach((k, c) {
    if (c < minCount || k == bgKey) return;
    final int d = _dist(k, bgKey);
    if (d < 80) return;
    cand[k] = c;
    final double l = lumOf(k);
    if (l < minLum) minLum = l;
  });
  var textKey = 0;
  var bestCount = -1;
  var bestDist = -1;
  cand.forEach((k, c) {
    if (lumOf(k) > minLum + 40) return;
    final int d = _dist(k, bgKey);
    if (c > bestCount || (c == bestCount && d > bestDist)) {
      bestCount = c;
      bestDist = d;
      textKey = k;
    }
  });
  // 均匀页（找不到和背景差得够远的像素）→ 用对比色。
  final textRgb = bestCount > 0 ? _unbucket(textKey) : _contrast(bgRgb);
  return BlockColors(backgroundRgb: bgRgb, textRgb: textRgb);
}

/// 12 位量化：每通道 4 位（取高 4 位）。
int _bucket(RgbImage img, int x, int y) {
  final i = (y * img.width + x) * 3;
  final r = img.rgb[i] >> 4;
  final g = img.rgb[i + 1] >> 4;
  final b = img.rgb[i + 2] >> 4;
  return (r << 8) | (g << 4) | b;
}

/// 量化色 → 0xRRGGBB（每通道 ×17，15 → 255）。
int _unbucket(int key) {
  final r = ((key >> 8) & 15) * 17;
  final g = ((key >> 4) & 15) * 17;
  final b = (key & 15) * 17;
  return (r << 16) | (g << 8) | b;
}

/// 两个 0xRRGGBB 的曼哈顿距离（0..765）。
int _dist(int a, int b) {
  final ar = (a >> 16) & 0xFF, ag = (a >> 8) & 0xFF, ab = a & 0xFF;
  final br = (b >> 16) & 0xFF, bg = (b >> 8) & 0xFF, bb = b & 0xFF;
  return (ar - br).abs() + (ag - bg).abs() + (ab - bb).abs();
}

/// 与 [bg] 对比的文字色：亮底黑字、暗底白字。
int _contrast(int bg) {
  final r = (bg >> 16) & 0xFF, g = (bg >> 8) & 0xFF, b = bg & 0xFF;
  final lum = 0.299 * r + 0.587 * g + 0.114 * b;
  return lum >= 128 ? 0x000000 : 0xFFFFFF;
}

/// 扫描页「局部背景补丁」：把框拆成 cols×rows 格，每格颜色由框**外**四条边
/// 带（左/右按行格、上/下按列格，各取通道中位数抗杂点/描边）按线性插值算出来。
///
/// 比单色实心矩形强在：扫描件常见的明暗渐变（装订阴影、纸张泛黄不均、光照）
/// 能跟着变。返回长度 cols*rows 的 0xRRGGBB 列表（行优先）；四条边都取不到
/// 样本（比如整框在页外）返回 null。
List<int>? sampleBackgroundGrid(
  RgbImage page,
  List<double> bboxPx, {
  int cols = kBackgroundGridCols,
  int rows = kBackgroundGridRows,
}) {
  if (bboxPx.length != 4 || cols <= 0 || rows <= 0) return null;
  var x0 = bboxPx[0], y0 = bboxPx[1], x1 = bboxPx[2], y1 = bboxPx[3];
  if (x1 < x0) {
    final t = x0;
    x0 = x1;
    x1 = t;
  }
  if (y1 < y0) {
    final t = y0;
    y0 = y1;
    y1 = t;
  }
  final w = page.width, h = page.height;
  final boxW = x1 - x0, boxH = y1 - y0;
  if (w <= 0 || h <= 0 || boxW <= 0 || boxH <= 0) return null;
  final band = math.max(2, math.min(6, math.min(boxW, boxH) * 0.25)).round();
  final bx0 = x0.floor(), by0 = y0.floor();
  final bx1 = x1.ceil(), by1 = y1.ceil();

  int? median(int xa, int ya, int xb, int yb, int ch) {
    final vals = <int>[];
    final xa2 = math.max(0, xa), ya2 = math.max(0, ya);
    final xb2 = math.min(w, xb), yb2 = math.min(h, yb);
    for (var y = ya2; y < yb2; y++) {
      for (var x = xa2; x < xb2; x++) {
        vals.add(page.rgb[(y * w + x) * 3 + ch]);
      }
    }
    if (vals.isEmpty) return null;
    vals.sort();
    return vals[vals.length ~/ 2];
  }

  int? rgbOf(int xa, int ya, int xb, int yb) {
    final r = median(xa, ya, xb, yb, 0);
    final g = median(xa, ya, xb, yb, 1);
    final b = median(xa, ya, xb, yb, 2);
    if (r == null || g == null || b == null) return null;
    return (r << 16) | (g << 8) | b;
  }

  final left = <int?>[];
  final right = <int?>[];
  for (var r = 0; r < rows; r++) {
    final ya = (by0 + boxH * r / rows).round();
    final yb = (by0 + boxH * (r + 1) / rows).round();
    left.add(rgbOf(bx0 - band, ya, bx0, yb));
    right.add(rgbOf(bx1, ya, bx1 + band, yb));
  }
  final top = <int?>[];
  final bottom = <int?>[];
  for (var c = 0; c < cols; c++) {
    final xa = (bx0 + boxW * c / cols).round();
    final xb = (bx0 + boxW * (c + 1) / cols).round();
    top.add(rgbOf(xa, by0 - band, xb, by0));
    bottom.add(rgbOf(xa, by1, xb, by1 + band));
  }

  final out = List<int>.filled(cols * rows, 0);
  var got = false;
  for (var r = 0; r < rows; r++) {
    final v = (r + 0.5) / rows;
    for (var c = 0; c < cols; c++) {
      final u = (c + 0.5) / cols;
      var sr = 0.0, sg = 0.0, sb = 0.0, sw = 0.0;
      void add(int? rgb, double wgt) {
        if (rgb == null || wgt <= 0) return;
        sr += ((rgb >> 16) & 0xFF) * wgt;
        sg += ((rgb >> 8) & 0xFF) * wgt;
        sb += (rgb & 0xFF) * wgt;
        sw += wgt;
      }

      final l = left[r], rr = right[r], t = top[c], bt = bottom[c];
      if (l != null && rr != null) {
        add(l, 1 - u);
        add(rr, u);
      } else {
        add(l, 1);
        add(rr, 1);
      }
      if (t != null && bt != null) {
        add(t, 1 - v);
        add(bt, v);
      } else {
        add(t, 1);
        add(bt, 1);
      }
      if (sw <= 0) continue;
      got = true;
      final r3 = (sr / sw).round().clamp(0, 255);
      final g3 = (sg / sw).round().clamp(0, 255);
      final b3 = (sb / sw).round().clamp(0, 255);
      out[r * cols + c] = (r3 << 16) | (g3 << 8) | b3;
    }
  }
  return got ? out : null;
}
