// ocr/preprocess.dart
// det 阶段的分辨率规划（长边封顶）。
//
// 逐步对齐 Python 侧 rapidocr_onnxruntime 的三段逻辑：
//   1. RapidOCR.preprocess()            main.py:130
//        max(h,w) > max_side_len  ->  utils/process_img.py :: reduce_max_side()
//        min(h,w) < min_side_len  ->  utils/process_img.py :: increase_min_side()
//   2. TextDetector.__call__()          ch_ppocr_det/text_detect.py
//        DetPreProcess.resize()         ch_ppocr_det/utils.py（limit_type=min）
//
// 两个必须复刻的 Python 语义细节：
//   (a) int(x) 是向零截断；Dart 的 .toInt() 同样是向零截断，一致。
//   (b) round() 是「四舍六入五取偶」（banker's rounding），Dart 的 .round()
//       是「远离零取整」。本图 5463*ratio=2000 -> 2000/32=62.5：
//         Python round(62.5) = 62  -> 1984   <- 正确（cv2 实测 1440x1984）
//         Dart   round(62.5) = 63  -> 2016   <- 会偏一格
//       所以这里用 pyRoundDiv32 复刻，不用 .round()。
library;

import 'dart:math' as math;

/// 复刻 Python `int(round(v / 32) * 32)`（含 banker's rounding）。
int pyRoundDiv32(int v) {
  final q = v / 32.0;
  final f = q.floor();
  final d = q - f;
  final int r;
  if (d > 0.5) {
    r = f + 1;
  } else if (d < 0.5) {
    r = f;
  } else {
    // 恰好 .5 -> 取偶（Python round() 语义）
    r = f.isEven ? f : f + 1;
  }
  return r * 32;
}

/// det 前处理的结果规划。
class DetPlan {
  /// RapidOCR.preprocess() 的输出尺寸（长边封顶后）。
  /// Python 侧后续所有操作（裁框、坐标还原）都在这个坐标系上。
  final int capW;
  final int capH;

  /// DetPreProcess.resize() 的输出尺寸，即真正送进 det 网络的尺寸。
  final int dstW;
  final int dstH;

  /// 封顶坐标系 -> 原图坐标系的还原系数（Python 的 ratio_w / ratio_h）。
  final double ratioW;
  final double ratioH;

  /// 是否做了封顶（false = 开关关闭或原图没超上限，即旧行为）。
  final bool capped;

  const DetPlan({
    required this.capW,
    required this.capH,
    required this.dstW,
    required this.dstH,
    required this.ratioW,
    required this.ratioH,
    required this.capped,
  });

  @override
  String toString() => 'cap ${capW}x$capH -> net ${dstW}x$dstH '
      '(capped=$capped, ratioW=${ratioW.toStringAsFixed(4)}, '
      'ratioH=${ratioH.toStringAsFixed(4)})';
}

/// det 前处理参数，默认值全部来自 rapidocr_onnxruntime/config.yaml。
class DetPreprocess {
  /// Global.max_side_len
  final int maxSideLen;

  /// Global.min_side_len
  final int minSideLen;

  /// Det.limit_side_len
  final int limitSideLen;

  /// Det.limit_type == 'max'（config.yaml 里是 'min'，所以默认 false）
  final bool limitTypeMax;

  const DetPreprocess({
    this.maxSideLen = 2000,
    this.minSideLen = 30,
    this.limitSideLen = 736,
    this.limitTypeMax = false,
  });

  /// 按 Python 的顺序算尺寸：[srcW]x[srcH] 是原图。
  DetPlan plan(int srcW, int srcH, {bool disableCap = false}) {
    var h = srcH;
    var w = srcW;
    var ratioH = 1.0;
    var ratioW = 1.0;
    var capped = false;

    // --- 1a. reduce_max_side（main.py: max_value > self.max_side_len）---
    if (!disableCap && math.max(h, w) > maxSideLen) {
      final ratio = h > w ? maxSideLen / h : maxSideLen / w;
      final rh = pyRoundDiv32((h * ratio).toInt());
      final rw = pyRoundDiv32((w * ratio).toInt());
      ratioH = h / rh;
      ratioW = w / rw;
      h = rh;
      w = rw;
      capped = true;
    }

    // --- 1b. increase_min_side（main.py: min_value < self.min_side_len）---
    // 注意：Python 这里是覆盖 ratio_h/ratio_w，不是连乘，照抄。
    if (math.min(h, w) < minSideLen) {
      final ratio = h < w ? minSideLen / h : minSideLen / w;
      final rh = pyRoundDiv32((h * ratio).toInt());
      final rw = pyRoundDiv32((w * ratio).toInt());
      ratioH = h / rh;
      ratioW = w / rw;
      h = rh;
      w = rw;
      capped = true;
    }

    // --- 2. DetPreProcess.resize（ch_ppocr_det/utils.py）---
    // limit_type='min' 时 limit_side_len 恒为 736（text_detect.py :: get_preprocess）
    final int ls;
    if (limitTypeMax) {
      final maxWh = math.max(h, w);
      if (maxWh < 960) {
        ls = 960;
      } else if (maxWh < 1500) {
        ls = 1500;
      } else {
        ls = 2000;
      }
    } else {
      ls = limitSideLen;
    }

    final double ratio;
    if (limitTypeMax) {
      ratio = math.max(h, w) > ls ? (h > w ? ls / h : ls / w) : 1.0;
    } else {
      ratio = math.min(h, w) < ls ? (h < w ? ls / h : ls / w) : 1.0;
    }
    final dh = pyRoundDiv32((h * ratio).toInt());
    final dw = pyRoundDiv32((w * ratio).toInt());

    return DetPlan(
      capW: w,
      capH: h,
      dstW: dw,
      dstH: dh,
      ratioW: ratioW,
      ratioH: ratioH,
      capped: capped,
    );
  }
}
