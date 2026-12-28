// ocr/layout_detect.dart
// rapid_layout(RapidAI) PP-DocLayout-S 链路的逐行 Dart 移植：纯 Dart + 现有
// flutter_onnxruntime，零新增依赖。参考源码 .tmp/site/rapid_layout/model_handler/
// pp_doc_layout/{pre,post}_process.py（S 是 PP-DocLayout 家族最小成员，1.21M 参数，
// 23 类中英文版面，Apache-2.0，与 PP-OCRv4 同家同许可）。
//
// 与旧 PicoDet 版（封存于 archive/figure-detect-route-2026-11-07）的区别：
// S 的 ONNX 图内已完成解码+NMS，输出就是 (N,6)=[cls,score,x1,y1,x2,y2] + 数量，
// Dart 侧只剩过滤与坐标换算——没有 DFL/网格/topk 那 200 行。
//
// 归一化口径：ImageNet mean/std（与全部实验脚本一致，人工核对 82 页零误弹的口径；
// 官方 RapidLayout 对 S 用 mean=0/std=1，实测两者框位一致，但 parity 基准必须跟实验
// 侧一致，故锁定 ImageNet 口径，改动需重跑 sdump 对照）。缩放 = cv2.INTER_LINEAR
// 同语义的 RgbImage.resize（见其注释），Python 实验同样未开 keep_ratio 直接拉 480x480。
import 'dart:math' as math;
import 'dart:typed_data';

import 'rgb_image.dart';

/// ppdoc_s.yml label_list 的逐行拷贝（顺序 = class id，23 类）。
const List<String> kLayoutLabels = <String>[
  'paragraph_title',
  'image',
  'text',
  'number',
  'abstract',
  'content',
  'figure_title',
  'formula',
  'table',
  'table_title',
  'reference',
  'doc_title',
  'footnote',
  'header',
  'algorithm',
  'footer',
  'seal',
  'chart_title',
  'chart',
  'formula_number',
  'header_image',
  'footer_image',
  'aside_text',
];

/// 版面模型的弹图三类（A2 的行内重排只在这些框内部做）。
const Set<String> kGraphicClasses = <String>{'image', 'chart', 'table'};

class LayoutBox {
  const LayoutBox(this.bbox, this.score, this.classId);
  /// [x0, y0, x1, y1]，原图像素（与 spans 的 bbox_px 同口径）。
  final List<double> bbox;
  final double score;
  final int classId;
  String get label => kLayoutLabels[classId];
  bool get isGraphic => kGraphicClasses.contains(label);
}

/// PPDocLayoutPreProcess：RGB -> [1,3,480,480] + scale_factor [1,2]。
class LayoutPreProcess {
  const LayoutPreProcess();

  static const int size = 480;
  static const List<double> mean = <double>[0.485, 0.456, 0.406];
  static const List<double> std = <double>[0.229, 0.224, 0.225];

  Float32List imageTensor(RgbImage img) {
    return img.resize(size, size).toCHWFloat(mean, std);
  }

  Float32List scaleFactor(int oriW, int oriH) {
    // 官方 resize(): scale_factors=[img_w/img_ori_w, img_h/img_ori_h]，
    // 再按 [h 比例, w 比例] 顺序进 batch（scale_factor 输入约定）。
    return Float32List.fromList(<double>[
      size / oriH.toDouble(),
      size / oriW.toDouble(),
    ]);
  }
}

/// PPDocLayoutPostProcess 的 S 形态：(N,6) 过滤 conf。
///
/// **坐标已是原图像素，不得再缩放**：S 的 ONNX 图内部已按 scale_factor 还原
/// （实测：再乘 ori/480 会把框放大 3.4 倍，p24 出现 222% 页面积的荒谬框）。
/// [oriW]/[oriH] 只用于越界钳制。
///
/// [flat] 是 fetch_name_0 展平（每行 6 个：cls,score,x1,y1,x2,y2），
/// [count] 是 fetch_name_1 的整数值（有效行数，可能小于 100）。
List<LayoutBox> decodeLayoutBoxes(
  List<num> flat,
  int count, {
  required int oriW,
  required int oriH,
  double confThresh = 0.45,
}) {
  final out = <LayoutBox>[];
  final n = math.min(count, flat.length ~/ 6);
  for (var k = 0; k < n; k++) {
    final i = k * 6;
    final score = flat[i + 1].toDouble();
    if (score <= confThresh) continue;
    final x0 = flat[i + 2].toDouble().clamp(0.0, oriW.toDouble());
    final y0 = flat[i + 3].toDouble().clamp(0.0, oriH.toDouble());
    final x1 = flat[i + 4].toDouble().clamp(0.0, oriW.toDouble());
    final y1 = flat[i + 5].toDouble().clamp(0.0, oriH.toDouble());
    if (x1 <= x0 || y1 <= y0) continue;
    out.add(LayoutBox(<double>[x0, y0, x1, y1], score, flat[i].toInt()));
  }
  return out;
}
