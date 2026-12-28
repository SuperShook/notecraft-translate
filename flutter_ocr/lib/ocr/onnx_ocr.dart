// ocr/onnx_ocr.dart
// PP-OCRv4 Chinese OCR in Dart. Pipeline: det -> cls -> rec + CTC.
//
// API per flutter_onnxruntime 1.9.0 real source:
//   OnnxRuntime.createSession(path) / createSessionFromAsset(key)
//   OrtSession.run(Map<String,OrtValue>) -> Map<String,OrtValue>
//   OrtValue.fromList(data, shape) builds input tensor
//   OrtValue.asFlattenedList() / .shape reads output
//
// Hyper-params from rapidocr_onnxruntime/config.yaml (measured).
//
// 分辨率：默认开启 max_side 封顶（RapidOCR 的 reduce_max_side(2000)），
// 见 ocr/preprocess.dart。关闭方式（优先级：显式构造参数 > 环境变量 > 默认）：
//   - 构造参数 capMaxSide: false
//   - 环境变量 DSH_OCR_NO_MAX_SIDE=1（仅在未显式传参时生效，桌面调试后门）
//
// 平台自适应：loadFromAsset 在 Android/iOS 默认 true（模型在 APK/IPA 内的
// assets 里），桌面默认仍为 false（走 modelsDir 文件路径，行为与旧版本逐字节
// 一致）。文件模式下 modelsDir 必填，缺失时构造即抛 ArgumentError。
//
// asset 模式下的键名不写死：按 modelAssetKeyPrefixes 的顺序解析——先
// assets/models/...（应用自己声明资产的老布局），再 packages/flutter_ocr/
// assets/models/...（flutter_ocr 被当作包依赖时包里唯一的布局）。
// flutter_onnxruntime 的 createSessionFromAsset 只是 rootBundle.load(key)，
// 不解析前缀，所以这层回退必须在这里做。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import 'rgb_image.dart';
import 'det_postprocess.dart';
import 'preprocess.dart';
import 'page_number_column.dart';
import 'graphic_row_order.dart';
import 'layout_detect.dart';
import 'leader_rows.dart';
import 'reading_order.dart';
import 'rec_charset.dart';
import 'span_split.dart';

/// 因「det 把同一 y 上相隔一段空白的两段文字并成一个框」而拆开的 span 数（累计）。
int ocrSpanSplitCount = 0;

/// 因「cls 误判 180° 导致 rec 空手而归」而用原方向复核抢救回来的 span 数（累计）。
int ocrClsRetryRecovered = 0;

/// 需要「换回原方向复核」的框下标：已经按 cls 转过 180° 的框全部复核。
///
/// 旧判据是「旋转后一个字都没认出」——那是针对 v4 的（v4 对倒置字给分 0.46，
/// 必然空手而归，旧判据够用）。换 rec 模型后这条失效：实测 v6_small 对倒置
/// 正文行给出 0.53-0.79 的**高分乱码**（癌病书 p50「以增强AMP激酶…」整行
/// 只剩「众/-」），垃圾过不了空判据，复核永不触发。现在改成无条件复核 +
/// 调用方按置信度择优：v4 行为不变（原方向分数总是更高），v6 救回全部误串行。
///
/// 抽成纯函数便于单测（test/ocr/cls_retry_test.dart）。只与「空文本 + 已旋转」
/// 有关，因此不会命中任何已经认得出字的框——已有 span 的文本因而不可能被它改动。
List<int> clsRetryCandidates(List<String> texts, List<bool> rotatedByCls) {
  final out = <int>[];
  final n = texts.length < rotatedByCls.length
      ? texts.length
      : rotatedByCls.length;
  for (var i = 0; i < n; i++) {
    if (rotatedByCls[i]) out.add(i);
  }
  return out;
}

/// 复核结果是否采纳（纯函数，便于单测）。
///
/// [altScore] 原方向读数、[curScore] cls 旋转方向读数。原方向必须同时过
/// textScore 且**明显**高于旋转方向（margin 0.10）才替换：
///   * v4 误旋：旋转方向空手（0.0），原方向 0.98 → 替换（与旧行为一致）；
///   * v6 误旋：旋转方向高分乱码（0.53-0.79），原方向 0.98-0.99 → 替换（旧判据救不到）；
///   * 真倒置页：旋转方向正确（0.9+），原方向乱码过不了 margin → 保留旋转结果。
bool clsRetryShouldAdopt(
  double altScore,
  double curScore,
  double textScore, {
  double margin = 0.10,
  String? altText,
  String? curText,
}) {
  if (altScore < textScore) return false;
  if (altScore <= curScore + margin) return false;
  // 照抄 408 的额外保护：重认结果里「字母数字」的个数不得少于原结果。
  // 只看置信度会放过「更自信但更短」的结果（丢了半句照样高分），
  // 那正是稀疏行重认踩过的坑。
  if (altText != null && curText != null) {
    if (_alnumCount(altText) < _alnumCount(curText)) return false;
  }
  return true;
}

/// 字母数字个数（中文也算：一个汉字是一个有效字符）。
int _alnumCount(String s) {
  var n = 0;
  for (final r in s.runes) {
    final isDigit = r >= 0x30 && r <= 0x39;
    final isLatin = (r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A);
    final isCjk =
        (r >= 0x3400 && r <= 0x9FFF) ||
        (r >= 0x3000 && r <= 0x303F) ||
        (r >= 0xFF00 && r <= 0xFF60);
    if (isDigit || isLatin || isCjk) n++;
  }
  return n;
}

/// 排序用「墨迹收紧矩形」（纯函数，便于单测 test/ocr/order_snap_test.dart）。
///
/// [box] 是 det 框（**封顶坐标系**：plan.capW×capH），[inkFirst]/[inkLast] 是
/// crop 列号（半开区间），[ratioW]/[ratioH] 是 det 规划里「原图 / 封顶图」的
/// 还原比例。
///
/// **返回的矩形必须和输出的 bbox 同坐标系（原图）**：emitted 的坐标乘过
/// ratioW/ratioH，排序矩形若留在封顶坐标系，收紧过的框就会和没收紧的框落在两套
/// 尺度上——x 投影被撕成锯齿，栏间空隙在 XY-Cut 里消失，双栏页退化成「左右逐行
/// 交错」。只有 maxSide > 2000 的大页才被 cap（地狱书 2024×2867，ratioW=1.4375），
/// 小页 ratioW=1 时同一处漏乘完全无形，所以这个 bug 只在地狱书上炸、英文教材
/// （1399×1901）上不炸：地狱书 p43 ratio 0.8913 → 0.0821，英文 p42 反而"变好"
/// （那是收紧框在错尺度下偶然拼出的假栏距）。
///
/// 已知未尽事项（本轮**不改**，测得为负收益故不并入本次修复）：cls 判 180° 的框，
/// probe 是在旋转后的 crop 上量的，墨迹左右在页内其实是镜像；按镜像修正后英文
/// 教材 p35 的 ratio 0.3547 → 0.3182（−0.0365，同批 20 页里唯一受影响的页），
/// 其余页不动。要动它得单独评估，别混进坐标系修复。
///
/// 返回 null 表示不值得收紧（墨迹几乎占满整框），调用方保持 det 原框。
List<double>? orderSnapRect(
  List<double> box, {
  required int inkFirst,
  required int inkLast,
  required double ratioW,
  required double ratioH,
}) {
  final x0cap = box[0];
  final x1cap = box[2];
  final cx = x0cap.floorToDouble();
  final x0 = math.max(x0cap, cx + inkFirst);
  final x1 = math.min(x1cap, cx + inkLast);
  if (!(x1 - x0 > 1)) return null;
  if (x0 - x0cap <= 0.5 && x1cap - x1 <= 0.5) return null;
  return <double>[x0 * ratioW, box[1] * ratioH, x1 * ratioW, box[3] * ratioH];
}

/// [PageGutters.overlapsAny] 的加宽版：只有宽度 >= [minWidth] 的栏线才允许被收紧。
///
/// 为什么需要它：收紧的收益来自 det 框的空白页边（p42 右栏框比墨迹多出 26px，
/// 真实栏距 3px = 0.27% 内容宽，切开后两栏才能分开）。但"把空隙榨成空白"这件事
/// 只在空隙**本来就是栏线**时才是收益；窄于排序器信任门槛的空隙被榨干后，XY-Cut
/// 会在页顶凭空切一刀，双栏/多栏页退化成整列整列地读（详见 reading_order.dart 的
/// trustedGapFrac，以及 :63 起 orderSnapRect 的坐标系说明）。
bool snapGutterOverlaps(
  PageGutters gutters,
  double x0,
  double x1,
  double minWidth,
) {
  for (var i = 0; i < gutters.count; i++) {
    final s = gutters.starts[i];
    final e = gutters.ends[i];
    if (e - s < minWidth) continue;
    if (x1 > s && x0 < e) return true;
  }
  return false;
}

/// 页面内容宽（det 框整体的 x 跨度），用来把 trustedGapFrac 换成像素门槛。
double _contentWidth(List<List<double>> bboxes) {
  if (bboxes.isEmpty) return 0;
  var minX = bboxes.first[0];
  var maxX = bboxes.first[2];
  for (final b in bboxes) {
    minX = math.min(minX, b[0]);
    maxX = math.max(maxX, b[2]);
  }
  return maxX - minX;
}

/// 阶段耗时（毫秒）累积表，供性能埋点输出。
final Map<String, int> ocrStageMs = <String, int>{};

void _stage(String name, int micros) {
  ocrStageMs[name] = (ocrStageMs[name] ?? 0) + micros ~/ 1000;
}

Map<String, dynamic>? _alignRecognitionEvidence(
  Map<String, dynamic>? evidence,
  String text,
) {
  if (evidence == null) return null;
  final raw = (evidence['text'] as String).runes.toList();
  final sourceFrames = List<int>.from(evidence['frames']);
  final sourceCandidates = List<double>.from(evidence['fullwidth_candidates']);
  final frames = <double>[], candidates = <double>[];
  final insertedSpaces = <int>[];
  var at = 0;
  for (final cp in text.runes) {
    if (at < raw.length && raw[at] == cp) {
      frames.add(sourceFrames[at].toDouble());
      candidates.add(sourceCandidates[at]);
      at++;
    } else if (cp == 32 && at > 0 && at < raw.length) {
      insertedSpaces.add(frames.length);
      frames.add((sourceFrames[at - 1] + sourceFrames[at]) / 2);
      candidates.add(-1);
    } else {
      return null;
    }
  }
  if (at != raw.length) return null;
  return {
    'text': text,
    'frames': frames,
    'fullwidth_candidates': candidates,
    'frame_count': evidence['frame_count'],
    'inserted_space_indices': insertedSpaces,
  };
}

class OcrBox {
  final List<double> points;
  final String text;
  final double score;

  /// Optional CTC ordering / equivalent-width candidates, never PDF positions.
  final Map<String, dynamic>? recognition;

  OcrBox(this.points, this.text, this.score, {this.recognition});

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

/// asset 键前缀候选，按优先级排列。
///
/// 1. `assets/models/...`：模型由**应用自己**在 pubspec 里声明（本仓库的
///    ocr_test 就是这样，包里另有一份模型文件，键不带前缀）。
/// 2. `packages/flutter_ocr/assets/models/...`：flutter_ocr 被当作**包依赖**
///    使用时，它自己的 assets 在 APK/IPA 里被打上包名前缀，只剩这个键。
///
/// flutter_onnxruntime 的 createSessionFromAsset 内部就是 rootBundle.load(key)，
/// 键名必须精确匹配，**不会**替我们解析前缀——所以必须在这里按顺序试。
const List<String> modelAssetKeyPrefixes = <String>[
  'assets/models',
  'packages/flutter_ocr/assets/models',
];

/// 资产探测约定：返回 null 表示该键在 bundle 里可用；返回非 null 表示不可用
/// （该值通常就是命中的错误对象，会被拼进最终的异常信息便于排查）。
typedef AssetKeyProbe = Future<Object?> Function(String key);

/// 已解析的键（按文件名缓存）。只缓存**命中**结果：命中后同一个文件不再重复
/// 探测，失败不缓存，因此行为与不做缓存时逐次一致。
final Map<String, String> _resolvedAssetKeys = <String, String>{};

/// 默认探测器：直接按 key 读 bundle（与 createSessionFromAsset 同一入口）。
Future<Object?> _probeAssetBytes(String key) async {
  try {
    await rootBundle.load(key);
    return null;
  } catch (e) {
    return e;
  }
}

/// 把 [fileName] 解析成 bundle 里真正存在的键：按 [modelAssetKeyPrefixes]
/// 的顺序逐个探测，第一个命中的即返回（并缓存）。
///
/// 全部失败时抛 StateError，异常信息里**列出所有尝试过的键**，否则用户没法
/// 自己排查（最常见的错因就是漏了 packages 前缀或漏了 pubspec 声明）。
///
/// [probe] 仅供测试注入，生产路径传 null 走 bundle。
Future<String> resolveModelAssetKey(
  String fileName, {
  AssetKeyProbe? probe,
}) async {
  final cached = _resolvedAssetKeys[fileName];
  if (cached != null) return cached;
  final p = probe ?? _probeAssetBytes;
  final tried = <String>[];
  final errors = <Object?>[];
  for (final prefix in modelAssetKeyPrefixes) {
    final key = '$prefix/$fileName';
    tried.add(key);
    final err = await p(key);
    if (err == null) {
      _resolvedAssetKeys[fileName] = key;
      return key;
    }
    errors.add(err);
  }
  throw StateError(
    'OCR 模型资源找不到：$fileName。已按顺序尝试的 asset 键全部失败：'
    '${tried.map((k) => '\n  - $k').join()}'
    '\n（flutter_ocr 作为依赖时，assets 在包里被加上 packages/flutter_ocr/ '
    '前缀；把模型放进应用自己的 assets/models/ 也能命中。两边都没有时请检查'
    'pubspec.yaml 的 assets 声明。）'
    '\n原始错误：${errors.join(' | ')}',
  );
}

/// 随包 rec 模型档位。只有 [v6Small]：假书/真书实测英文完全一致率 59.7%→77.3%、
/// 中文 37.4%→38.9%（含 cls 复核修复）。
///
/// v4_mobile 档位连同 ch_PP-OCRv4_rec_infer.onnx 与 ppocrv4_dict.txt 已按
/// 用户要求删除；枚举值一并移除，避免留下「有名字但没有模型文件」的档位。
enum RecModel { v6Small }

/// 每个档位的 rec 权重与配套字典文件名（都随包放在 assets/models/）。
const Map<RecModel, ({String model, String dict})> kRecModelFiles =
    <RecModel, ({String model, String dict})>{
      RecModel.v6Small: (
        model: 'ppocrv6_small_rec.onnx',
        dict: 'ppocrv6_small_dict.txt',
      ),
    };

/// 平台 GPU provider 列表（纯函数可单测）。
List<OrtProvider> gpuProvidersForPlatform({
  required bool isAndroid,
  required bool isIOS,
  required bool isMacOS,
  required bool isWindows,
}) {
  if (isAndroid) {
    return const <OrtProvider>[OrtProvider.NNAPI, OrtProvider.XNNPACK, OrtProvider.CPU];
  }
  if (isIOS || isMacOS) {
    return const <OrtProvider>[OrtProvider.CORE_ML, OrtProvider.CPU];
  }
  if (isWindows) {
    return const <OrtProvider>[OrtProvider.DIRECT_ML, OrtProvider.CPU];
  }
  return const <OrtProvider>[OrtProvider.CPU];
}

class OnnxOcr {
  /// 模型文件目录。文件模式（loadFromAsset=false）必填；assets 模式可省略。
  final String? modelsDir;

  /// 是否从 assets 加载模型。默认按平台自适应（Android/iOS=true，桌面=false）。
  final bool loadFromAsset;
  final double textScore;

  /// cls 每批框数。解析顺序：显式参数 > DSH_CLS_BATCH > 32。
  final int clsBatch;

  /// ORT intra-op 线程数。解析顺序：显式参数 > DSH_ORT_INTRA > 不指定。
  final int? ortIntraThreads;

  /// ORT inter-op 线程数。解析顺序：显式参数 > DSH_ORT_INTER > 不指定。
  final int? ortInterOpThreads;

  /// 是否启用 ORT 的 arena 分配器。
  ///
  /// `null`（默认）与 `true` 等价，即维持历史行为：arena 会把推理的中间张量
  /// 攒在原生堆里复用，跑完**不还给系统**（实测 `session.close()` 也不还，
  /// det 模型常驻约 880 MB）。
  ///
  /// 传 `false` 则每次推理结束就把中间张量还给系统：实测原生常驻从
  /// 879–894 MB 降到 33–408 MB（−53%~−96%），rec 反而快 14%~28%，
  /// det 慢 0%~33%（中位 +7%，落在设备抖动内）。适合「用完就要还内存」的场景。
  final bool? useArena;

  /// 版面模型（PP-DocLayout-S）开关：默认**关**。
  /// 开启 = 每页多一次 480x480 推理（实测 12-38ms，OCR 单页 12.4s 的 0.3%），
  /// 产出 image/chart/table 框，供 A2 行内重排（graphic_row_order.dart）使用。
  /// 解析顺序：显式参数 > DSH_OCR_LAYOUT=1 > false。关闭时行为与历史逐字节一致。
  final bool useLayout;

  /// 只建版面模型（pp_doclayout_s）的轻量实例：翻译视图的版式识别用；
  /// 不建 det/cls/rec（它们常驻内存很大，且这里不需要 OCR）。
  final bool layoutOnly;

  /// GPU（DirectML）推理开关：默认**关**。解析顺序：显式参数 > DSH_OCR_GPU=1 > false。
  ///
  /// **只加速 det / rec / cls**。版面模型 `pp_doclayout_s` 实测在 DirectML 上
  /// 结果不一致（同一输入：CPU 5 个框 vs DML 6 个框，坐标最大差 770），
  /// 所以版面恒走 CPU —— 与开关无关。
  ///
  /// 独立基准（onnxruntime C API，各 5 次平均，数值与 CPU 等价）：
  ///   det 110.8ms -> 8.2ms（13.5x）
  ///   rec  20.0ms -> 14.2ms（1.4x）
  ///   cls  13.8ms -> 5.0ms（2.8x）
  /// 真实整页收益取决于 rec 调用次数与张量大小，须在应用里再量一次。
  final bool useGpu;

  /// 本轮会话是否真的挂上了 GPU（false 表示回退用了 CPU）。
  bool _usingGpu = false;

  /// 本机实际可用的 execution provider 列表（UI 决定要不要显示 GPU 选项）。
  List<OrtProvider> _providers = const <OrtProvider>[];

  /// 本次 init 建三个会话花了多少毫秒（诊断用）。
  int _initMs = 0;

  /// 见 [_initMs]。
  int get initMs => _initMs;

  /// 见 [_providers]。
  List<OrtProvider> get availableProviders => _providers;

  /// 见 [_usingGpu]。
  bool get usingGpu => _usingGpu;

  /// 版面模型文件名（与 rapid_layout 官方导出同名，Apache-2.0）。
  static const String layoutModelFile = 'pp_doclayout_s.onnx';

  /// 随包 rec 档位（默认 v6_small）。用户自备模型/字典优先于它。
  final RecModel recModel;

  /// 用户自备的 rec 模型文件路径（null = 用 [recModel] 指定的随包模型）。
  ///
  /// **为什么开这个口子**：形近字（人/入、0/O、Iran→lran）是 mobile rec 模型的
  /// 能力天花板，唯一的提升路是换更强的 rec（如 PP-OCRv5 server：10.4MB→~80MB、
  /// 慢 3-5 倍）。体积是产品底线，所以默认不换；这个钩子让需要更高精度的用户
  /// 自己放一份 rec 模型进来，包体积零增长。
  ///
  /// **兼容性由 [validateCustomRec] 校验**：模型输出类别数必须与字典长度对上
  /// （blank + dict + 可选空格），否则 CTC 解码会把字认错，宁可当场报错。
  final String? customRecModelPath;

  /// 配套字典（每行一个字符，PaddleOCR keys 格式）。给了模型就必须给字典。
  final String? customRecDictPath;

  /// 是否记录输出张量的来源类型（诊断用，只记录不参与计算）。false 则完全不记录。
  final bool tensorDiagnostics;

  /// 显式传入的封顶开关；null 表示未指定（交给环境变量/内置默认值）。
  final bool? _capMaxSideArg;

  String? _lastTensorSourceType;
  int? _lastTensorSourceLength;
  bool? _lastTensorFastPath;

  /// 最近一次 Float32 转换收到的张量运行时类型（如 Float32List / List<dynamic>）。
  /// 用于确认插件回传的是否命中零装箱快路径；未记录时为 null。
  String? get lastTensorSourceType => _lastTensorSourceType;

  /// 上述张量的元素个数。
  int? get lastTensorSourceLength => _lastTensorSourceLength;

  /// 上述张量是否命中 src is Float32List 快路径（true=无逐元素装箱）。
  bool? get lastTensorFastPath => _lastTensorFastPath;

  /// 是否对长边做封顶（RapidOCR reduce_max_side）。
  /// 解析顺序：显式构造参数 > DSH_OCR_NO_MAX_SIDE=1 > 内置默认 true。
  bool get capMaxSide => _capMaxSideArg == null
      ? Platform.environment['DSH_OCR_NO_MAX_SIDE'] != '1'
      : _capMaxSideArg == true;

  final OnnxRuntime _rt = OnnxRuntime();
  OrtSession? _det;
  OrtSession? _cls;
  OrtSession? _rec;
  OrtSession? _layout;

  List<String> _chars = [];

  /// 首次 rec 前向拿到的真实类别数（用于自定义模型的字典兼容性校验）。
  int? _recClassCountChecked;
  bool _ready = false;

  static const _detMean = [0.5, 0.5, 0.5];
  static const _detStd = [0.5, 0.5, 0.5];
  static const _detThresh = 0.3;
  static const _detBoxThresh = 0.5;
  static const _detUnclipRatio = 2.0;
  static const _clsShapeH = 48;
  static const _clsShapeW = 192;

  /// cls 每批框数。
  /// cls 的输入张量是固定 3x48x192（每框各自 resize + 右侧补零到 192），
  /// **批大小不影响任何单框的像素数据**，只影响 ORT 的批维。
  /// 所以调大它是纯吞吐优化，不改变结果（已用逐页 span 比对验证：
  /// 框数/坐标/文本全等）。可用 DSH_CLS_BATCH 覆盖。
  static const _clsThresh = 0.9;
  static const _clsLabels = ['0', '180'];
  static const _recShapeH = 48;
  static const _recShapeW = 320;
  static const _recBatch = 6;

  late final DetPostProcess _detPost;
  late final DetPreprocess _pre;

  OnnxOcr({
    this.modelsDir,
    bool? loadFromAsset,
    this.textScore = 0.5,
    bool? capMaxSide,
    int? clsBatch,
    int? ortIntraThreads,
    int? ortInterOpThreads,
    this.useArena,
    bool? useLayout,
    this.layoutOnly = false,
    bool? useGpu,
    this.recModel = RecModel.v6Small,
    this.customRecModelPath,
    this.customRecDictPath,
    this.tensorDiagnostics = true,
  }) : useLayout = useLayout ?? Platform.environment['DSH_OCR_LAYOUT'] == '1',
       useGpu = useGpu ?? Platform.environment['DSH_OCR_GPU'] == '1',
       loadFromAsset = loadFromAsset ?? _platformDefaultLoadFromAsset(),
       clsBatch = clsBatch ?? _envInt('DSH_CLS_BATCH', min: 1) ?? 32,
       // 照抄 408-guided-reader 的线程口径：intra = min(4, 核数-1)，留一个核给界面；
       // inter 固定 1（多模型串行时更稳）。不设上限会让 ORT 吃掉所有核，
       // 用户切窗口、翻页都会卡。
       ortIntraThreads =
           ortIntraThreads ??
           _envInt('DSH_ORT_INTRA', min: 1, max: 1024) ??
           math.max(1, math.min(4, Platform.numberOfProcessors - 1)),
       ortInterOpThreads =
           ortInterOpThreads ??
           _envInt('DSH_ORT_INTER', min: 1, max: 1024) ??
           1,
       _capMaxSideArg = capMaxSide {
    if (!this.loadFromAsset && modelsDir == null) {
      throw ArgumentError(
        'OnnxOcr: loadFromAsset=false 时必须给 modelsDir（模型文件所在目录）。'
        'Android/iOS 上默认 loadFromAsset=true，无需 modelsDir；'
        '若要从文件加载，请显式传 modelsDir 指向已落盘的模型目录。',
      );
    }
    _checkCustomRecPairing();
    _detPost = DetPostProcess(
      thresh: _detThresh,
      boxThresh: _detBoxThresh,
      unclipRatio: _detUnclipRatio,
    );
    _pre = const DetPreprocess();
  }

  /// 移动端模型只能在应用包内，默认走 assets；桌面保持文件模式不变。
  static bool _platformDefaultLoadFromAsset() =>
      Platform.isAndroid || Platform.isIOS;

  /// 解析环境变量里的整数：缺失/空串/非数字/越界一律返回 null，**不抛异常**。
  static int? _envInt(String key, {int? min, int? max}) {
    final raw = Platform.environment[key];
    if (raw == null) return null;
    final v = int.tryParse(raw.trim());
    if (v == null) return null;
    if (min != null && v < min) return null;
    if (max != null && v > max) return null;
    return v;
  }

  bool get isReady => _ready;

  int get debugChars => _chars.length;

  /// 最终生效的封顶开关（等价于 capMaxSide，保留旧名以兼容现有调用点）。
  bool get capEnabled => capMaxSide;

  Future<void> init() async {
    // 新的会话要重新校验字典兼容性：留着上一次的结果会让换过的模型直接放行。
    _recClassCountChecked = null;
    try {
      await _initSessions();
    } catch (_) {
      // 中途失败时前面几个会话已经建好：不回收就泄漏整份 arena（det 常驻约
      // 880 MB）。dispose() 内部逐个 try，失败的那个不会挡住其余句柄。
      await dispose();
      rethrow;
    }
    _ready = true;
  }

  /// 建一个会话选项。
  ///
  /// [gpu] 为 true 时给出 `[DIRECT_ML, CPU]` —— ORT 会按列表顺序回退，
  /// 所以 DirectML 不可用的机器自动落到 CPU，不会建会话失败。
  ///
  /// `gpu=false` 且线程/arena 都没指定时返回 null：与历史行为逐字节一致
  /// （走 ORT 默认选项）。
  OrtSessionOptions? _options({required bool gpu}) {
    final hasThreads =
        ortIntraThreads != null ||
        ortInterOpThreads != null ||
        useArena != null;
    if (!gpu && !hasThreads) return null;
    return OrtSessionOptions(
      intraOpNumThreads: ortIntraThreads,
      interOpNumThreads: ortInterOpThreads,
      useArena: useArena,
      providers: gpu ? _gpuProviders : null,
    );
  }

  /// 平台 GPU provider 顺序（ORT 按顺序回退）：Windows=DirectML；Android=NNAPI、
  /// XNNPACK；iOS/macOS=CoreML；其它=CPU。Android 的 NNAPI/XNNPACK 与 iOS CoreML
  /// 由 flutter_onnxruntime 的 Kotlin/Swift 插件映射（addNnapi/addXnnpack/addCoreML）。
  List<OrtProvider> get _gpuProviders => gpuProvidersForPlatform(
    isAndroid: Platform.isAndroid,
    isIOS: Platform.isIOS,
    isMacOS: Platform.isMacOS,
    isWindows: Platform.isWindows,
  );

  /// 本轮该不该挂 GPU：用户要 GPU **且**本机 provider 列表里真有 DirectML。
  ///
  /// 不在这里做「建失败再退回 CPU」的重试：`createSessionFromAsset` 会先把
  /// asset 拷到临时目录再建会话，重试会撞上同一路径（实测 PathAccessException，
  /// errno 5）。provider 列表本身由 ORT 按顺序回退，探测已经足够。
  bool get _gpuWanted => useGpu &&
      _gpuProviders.any(
        (OrtProvider p) => p != OrtProvider.CPU && _providers.contains(p),
      );

  /// 按 [gpu] 建会话。provider 列表由 ORT 自己按顺序回退（DIRECT_ML 不可用就用 CPU），
  /// 这里不重试 —— 重试会撞上同一个临时路径。
  Future<T> _open<T>(
    Future<T> Function(OrtSessionOptions? opts) build, {
    required bool gpu,
  }) => build(_options(gpu: gpu));

  Future<void> _initSessions() async {
    final _initSw = Stopwatch()..start();
    // 探测可用 provider（UI 据此决定要不要显示 GPU 选项）；探测失败不影响建会话。
    try {
      _providers = await _rt.getAvailableProviders();
    } catch (_) {
      _providers = const <OrtProvider>[];
    }
    // OCR 三个模型（det/cls/rec）吃 GPU 开关；版面模型恒走 CPU ——
    // DirectML 在它上面结果不一致（同一输入 CPU 5 个框 vs DML 6 个框）。
    final layoutOpts = _options(gpu: false);
    if (layoutOnly) {
      // 轻量版面实例：只建 pp_doclayout_s 会话，不建 det/cls/rec（不需要 OCR）。
      if (useLayout) {
        _layout = loadFromAsset
            ? await _rt.createSessionFromAsset(
                await resolveModelAssetKey(layoutModelFile),
                options: layoutOpts,
              )
            : await _rt.createSession(
                modelsDir! + '/' + layoutModelFile,
                options: layoutOpts,
              );
      }
      _initMs = _initSw.elapsedMilliseconds;
      return;
    }
    Future<OrtSession> detFrom(String keyOrPath, {required bool asset}) =>
        _open<OrtSession>(
          (o) => asset
              ? _rt.createSessionFromAsset(keyOrPath, options: o)
              : _rt.createSession(keyOrPath, options: o),
          gpu: _gpuWanted,
        );
    Future<OrtSession> clsFrom(String keyOrPath, {required bool asset}) =>
        _open<OrtSession>(
          (o) => asset
              ? _rt.createSessionFromAsset(keyOrPath, options: o)
              : _rt.createSession(keyOrPath, options: o),
          gpu: _gpuWanted,
        );
    Future<OrtSession> recFrom(String keyOrPath, {required bool asset}) =>
        _open<OrtSession>(
          (o) => asset
              ? _rt.createSessionFromAsset(keyOrPath, options: o)
              : _rt.createSession(keyOrPath, options: o),
          gpu: _gpuWanted,
        );

    if (loadFromAsset) {
      // 键名按 modelAssetKeyPrefixes 的顺序解析：先试不带前缀的（应用自己声明
      // assets/models/ 的老布局），再试带包名前缀的（flutter_ocr 被当依赖时
      // 包里真实存在的布局）。全失败会抛出列出全部候选键的 StateError。
      _det = await detFrom(
        await resolveModelAssetKey('PP-OCRv6_det_small.onnx'),
        asset: true,
      );
      _cls = await clsFrom(
        await resolveModelAssetKey('ch_ppocr_mobile_v2.0_cls_infer.onnx'),
        asset: true,
      );
      _rec = await recFrom(
        await resolveModelAssetKey(kRecModelFiles[recModel]!.model),
        asset: true,
      );
      if (useLayout) {
        _layout = await _rt.createSessionFromAsset(
          await resolveModelAssetKey(layoutModelFile),
          options: layoutOpts,
        );
      }
      if (customRecModelPath != null) {
        // 自定义 rec 覆盖默认 rec：先建新的再关旧的，避免默认会话泄漏。
        final previous = _rec;
        _rec = await recFrom(customRecModelPath!, asset: false);
        try {
          await previous?.close();
        } catch (_) {
          // 关不掉旧会话不影响已经建好的新会话。
        }
      }
      if (customRecDictPath != null) {
        _chars = _loadCharsFromFile(customRecDictPath!);
      } else {
        _chars = await _loadCharsFromAsset();
      }
    } else {
      final dir = modelsDir!;
      _det = await detFrom(dir + '/PP-OCRv6_det_small.onnx', asset: false);
      _cls = await clsFrom(
        dir + '/ch_ppocr_mobile_v2.0_cls_infer.onnx',
        asset: false,
      );
      _rec = await recFrom(
        dir + '/' + kRecModelFiles[recModel]!.model,
        asset: false,
      );
      if (useLayout) {
        _layout = await _rt.createSession(
          dir + '/' + layoutModelFile,
          options: layoutOpts,
        );
      }
      if (customRecModelPath != null) {
        final previous = _rec;
        _rec = await recFrom(customRecModelPath!, asset: false);
        try {
          await previous?.close();
        } catch (_) {
          // 同上：旧会话关不掉不阻塞新会话。
        }
      }
      _chars = customRecDictPath != null
          ? _loadCharsFromFile(customRecDictPath!)
          : _loadCharsFromFile(dir + '/' + kRecModelFiles[recModel]!.dict);
    }
    _usingGpu = _gpuWanted;
    _initMs = _initSw.elapsedMilliseconds;
    if (Platform.environment['DSH_OCR_DEBUG_MODEL'] == '1') {
      stderr.writeln(
        '[model] recModel=' +
            recModel.name +
            ' file=' +
            kRecModelFiles[recModel]!.model +
            ' dict=' +
            kRecModelFiles[recModel]!.dict +
            ' chars=' +
            _chars.length.toString(),
      );
      stderr.writeln(
        '[gpu] useGpu=' +
            useGpu.toString() +
            ' usingGpu=' +
            _usingGpu.toString() +
            ' initMs=' +
            _initMs.toString() +
            ' providers=' +
            _providers.map((e) => e.name).join(','),
      );
    }
    _checkCustomRecArgs();
  }

  /// 构造期就能查的部分：模型与字典必须成对、字典必须非空。
  /// 类别数只有跑一次前向才知道，那部分留给首次 rec（见 _recInto）。
  void _checkCustomRecPairing() {
    if (customRecModelPath == null) return;
    if (customRecDictPath == null) {
      throw ArgumentError(
        'OnnxOcr: 指定了 customRecModelPath 就必须同时给 customRecDictPath。'
        '不同 rec 模型的字符表不同，用错字典会把文字解成乱码（而不是报错）。',
      );
    }
    final dictLines = _splitDict(_readDictIfExists(customRecDictPath!));
    if (dictLines.isEmpty) {
      throw StateError('OnnxOcr: 自定义字典读不出来或为空：' + customRecDictPath!);
    }
  }

  /// 构造期读字典（容忍文件暂时不可读，交给 init 再判）。
  String _readDictIfExists(String path) {
    try {
      final f = File(path);
      return f.existsSync() ? f.readAsStringSync() : '';
    } catch (_) {
      return '';
    }
  }

  /// 自定义 rec 的兼容性闸门：**宁可当场报错，也不要静默认错字**。
  ///
  /// CTC 解码按「0=blank、1..n=字典、n+1=空格」三段式取字符。若 rec 模型的输出
  /// 类别数与字典长度对不上（例如用户拿了 PP-OCRv5 的 rec 却忘了换配套字典），
  /// 解码不会崩——它会**把下标映射到错误的字符**，整页文字变成乱码且看起来「正常」。
  /// 这种静默错误比直接失败危险得多，所以这里用一次真实前向拿输出类别数做校验。
  void _checkCustomRecArgs() {
    if (customRecModelPath == null) return;
    if (customRecDictPath == null) {
      throw ArgumentError(
        'OnnxOcr: 指定了 customRecModelPath 就必须同时给 customRecDictPath。'
        '不同 rec 模型的字符表不同，用错字典会把文字解成乱码（而不是报错）。',
      );
    }
    if (_chars.isEmpty) {
      throw StateError('OnnxOcr: 自定义字典读不出来或为空：' + customRecDictPath!);
    }
    // 类别数是**部署期才能知道**的（会话不暴露输出元数据），所以在第一次 rec
    // 前向里校验（见 _recInto），那里 shape[2] 就是真实类别数。
  }

  /// 关闭三个会话并释放其原生资源。重复调用安全。
  ///
  /// 注意：**arena 开启（默认）时 close() 不会把 arena 还给系统**——实测 det 模型
  /// 在 close 后仍常驻约 880 MB。要真正做到「用完即还」，请构造时传
  /// `useArena: false`（代价见该字段注释）。
  Future<void> dispose() async {
    final det = _det;
    final cls = _cls;
    final rec = _rec;
    final layout = _layout;
    _det = null;
    _cls = null;
    _rec = null;
    _layout = null;
    _ready = false;
    // 一个会话关不掉不能挡住其余句柄：半关的状态比没关更糟（arena 全留着）。
    for (final session in <OrtSession?>[det, cls, rec, layout]) {
      if (session == null) continue;
      try {
        await session.close();
      } catch (_) {
        // 继续关下一个。
      }
    }
  }

  /// 上次推理超时后置位：下次 recognize 前重建会话。
  bool _reinitPending = false;

  /// 放弃当前会话，下次 recognize 自动重建。
  ///
  /// **不调用 close()**：那一页的推理可能还在 native 里跑，关它没有收益
  /// （实测：arena 开启时释放会话只归还 10 MB，峰值 160 MB 留在 arena 里），
  /// 却要冒「关掉正在使用的句柄」的风险。ORT 内部按引用计数回收，run 结束
  /// 会释放校验流和数据；真正的 arena 内存在下一次会话创建/销毁时归还。
  ///
  /// 代价是每超时一次泄漏一个句柄（很小），换取「跳过这页、继续下一页」
  /// 不必等那页跑完，也不必冒崩溃风险。
  void abandonSession() {
    if (!_ready && _reinitPending) return;
    _det = null;
    _cls = null;
    _rec = null;
    _layout = null;
    _ready = false;
    _reinitPending = true;
  }

  /// 只跑版面模型（PP-DocLayout-S）一次前向，返回 23 类版面框（原图像素坐标）。
  /// 与 OCR 的 recognize(useLayout:...) 共用同一段推理（口径完全一致）。
  Future<List<LayoutBox>> _runLayoutOn(RgbImage img) async {
    final laySess = _layout;
    if (laySess == null) return const <LayoutBox>[];
    final lpre = const LayoutPreProcess();
    final lchw = lpre.imageTensor(img);
    final lsfn = lpre.scaleFactor(img.width, img.height);
    final lin = await OrtValue.fromList(lchw, <int>[1, 3, 480, 480]);
    final lsf = await OrtValue.fromList(lsfn, <int>[1, 2]);
    Map<String, OrtValue>? outs;
    List<double>? boxFlat;
    var count = 0;
    try {
      final inames = laySess.inputNames.toList();
      final imgName = inames.firstWhere(
        (n) => n == 'image',
        orElse: () => inames[0],
      );
      final sfName = inames.firstWhere(
        (n) => n.contains('scale'),
        orElse: () => inames[1],
      );
      outs = await laySess.run(<String, OrtValue>{imgName: lin, sfName: lsf});
      for (final e in outs.entries) {
        final flat = await e.value.asFlattenedList();
        if (flat.length >= 600) {
          boxFlat = <double>[for (final v in flat) (v as num).toDouble()];
        } else if (flat.length == 1) {
          count = (flat.first as num).round();
        }
      }
    } finally {
      for (final value in outs?.values ?? const <OrtValue>[]) {
        try {
          await value.dispose();
        } catch (_) {}
      }
      try {
        await lin.dispose();
      } catch (_) {}
      try {
        await lsf.dispose();
      } catch (_) {}
    }
    if (boxFlat != null && count > 0) {
      return decodeLayoutBoxes(
        boxFlat,
        count,
        oriW: img.width,
        oriH: img.height,
      );
    }
    return const <LayoutBox>[];
  }

  /// 公共入口：只做版面识别。需 OnnxOcr(layoutOnly: true, useLayout: true) 的实例 init 过。
  /// 没有版面会话 / 未 init → 返回空表（调用方按“没有版面信息”处理）。
  Future<List<LayoutBox>> detectLayoutBoxes(RgbImage img) async {
    if (!_ready || !useLayout || _layout == null) return const <LayoutBox>[];
    return _runLayoutOn(img);
  }

  Future<List<OcrBox>> recognize(RgbImage img, {bool useCls = true}) async {
    if (_reinitPending) {
      _reinitPending = false;
      await init();
    }
    if (!_ready) throw StateError('call init() first');
    final results = <OcrBox>[];
    final sw = Stopwatch();

    // ---------- 0. 分辨率规划（封顶 + limit_type=min）----------
    final plan = _pre.plan(img.width, img.height, disableCap: !capEnabled);

    // 封顶缩放：原图 -> 封顶坐标系（Python 的 preprocess 输出）
    RgbImage work = img;
    if (plan.capW != img.width || plan.capH != img.height) {
      sw
        ..reset()
        ..start();
      work = img.resize(plan.capW, plan.capH);
      sw.stop();
      _stage('cap-resize', sw.elapsedMicroseconds);
    }

    // ---------- 1. det 前处理 ----------
    sw
      ..reset()
      ..start();
    final resized = work.resize(plan.dstW, plan.dstH);
    sw.stop();
    _stage('det-resize', sw.elapsedMicroseconds);

    sw
      ..reset()
      ..start();
    final chwData = resized.toCHWFloat(_detMean, _detStd);
    sw.stop();
    _stage('det-chw', sw.elapsedMicroseconds);

    // ---------- 1b. 版面推理（useLayout 才跑；A2 行内重排的依据）----------
    List<LayoutBox>? layoutBoxes;
    final laySess = _layout;
    if (useLayout && laySess != null) {
      sw
        ..reset()
        ..start();
      layoutBoxes = await _runLayoutOn(img);
      sw.stop();
      _stage('layout-infer', sw.elapsedMicroseconds);
    }

    sw
      ..reset()
      ..start();
    final input = await OrtValue.fromList(chwData, [
      1,
      3,
      plan.dstH,
      plan.dstW,
    ]);
    sw.stop();
    _stage('det-tensor', sw.elapsedMicroseconds);

    // ---------- 2. det 推理 ----------
    sw
      ..reset()
      ..start();
    Map<String, OrtValue> detOut;
    try {
      detOut = await _det!.run({'x': input});
    } finally {
      // 推理抛错时输入张量也要回收：这条路径原来只在成功时才 dispose。
      try {
        await input.dispose();
      } catch (_) {}
    }
    sw.stop();
    _stage('det-infer', sw.elapsedMicroseconds);
    final dv = detOut.values.first;

    sw
      ..reset()
      ..start();
    final detFlat = await dv.asFlattenedList();
    sw.stop();
    _stage('det-flatten', sw.elapsedMicroseconds);

    sw
      ..reset()
      ..start();
    final hw = _shapeHW(dv.shape);
    final prob = _probFromFlat(detFlat, hw.$1, hw.$2);
    sw.stop();
    _stage('det-toHW', sw.elapsedMicroseconds);
    await dv.dispose();

    // ---------- 3. det 后处理（坐标落在封顶坐标系）----------
    sw
      ..reset()
      ..start();
    final boxes = _detPost(prob, hw.$1, hw.$2, plan.capW, plan.capH);
    sw.stop();
    _stage('det-post', sw.elapsedMicroseconds);
    if (boxes.isEmpty) return results;

    // ---------- 4. 裁框（Python 从 preprocess 后的图上裁）----------
    sw
      ..reset()
      ..start();
    var crops = boxes.map((b) => _cropBox(work, b)).toList();
    sw.stop();
    _stage('crop', sw.elapsedMicroseconds);

    // ---------- 5. cls 方向分类 ----------
    final rawCrops = crops;
    final rotatedByCls = List<bool>.filled(crops.length, false);
    if (useCls && crops.isNotEmpty) {
      sw
        ..reset()
        ..start();
      final clsRes = await _runCls(crops);
      sw.stop();
      _stage('cls', sw.elapsedMicroseconds);
      sw
        ..reset()
        ..start();
      final rotated = <RgbImage>[];
      for (var i = 0; i < crops.length; i++) {
        if (clsRes[i].label == '180' && clsRes[i].score > _clsThresh) {
          rotated.add(crops[i].rotate90().rotate90());
          rotatedByCls[i] = true;
        } else {
          rotated.add(crops[i]);
        }
      }
      crops = rotated;
      sw.stop();
      _stage('cls-rotate', sw.elapsedMicroseconds);
    }

    // ---------- 6. rec 分批（按像素宽排序 + 固定 6 个/批）----------
    //
    // 已实测并**放弃**「按宽高比分档组批」这一优化（代码见 git 历史 /
    // 本文件 recBucket 分支的注释）：它能把 rec_infer 从 1531 → 1352 ms
    // （−179 ms，padding 浪费 29.1% → 22.6%），但**会让文本变**。
    //
    // 原因不是 padding 本身，而是批内几何：imgW = round(48 × 批内最大 aspect)，
    // 而每个框的 rw 会被 imgW 钳制、其余的右侧补零。改变分批 → 改变 imgW
    // → 改变零填充的宽度 → 双向 LSTM 在反向上看到的后缀长度变了
    // → 输出分布变化，CTC 贪心解码在少数位置改写字符。
    //
    // 实测（30 页，1399 span）：框数 0 处不符、坐标漂移 0.0000 px，
    // 但 28/30 页出现文本差异（丢字、标点互换、插入 "..."）。
    // 违反「文本逐字相同」硬约束，故回退。
    // 这条路径的收益只能靠「不改变批内组成」的手段拿到。
    final texts = List<String>.filled(crops.length, '');
    final scores = List<double>.filled(crops.length, 0.0);
    // 词间空格标定用的逐字帧位置（只在 DSH_OCR_SPACE_DUMP 打开时落盘）。
    final frameOut = List<Int32List?>.filled(crops.length, null);
    final pspaceOut = List<Float32List?>.filled(crops.length, null);
    final rawOut = List<String>.filled(crops.length, '');
    final evidenceOut = List<Map<String, dynamic>?>.filled(crops.length, null);
    await _recInto(
      crops,
      texts,
      scores,
      framesOut: frameOut,
      spaceProbOut: pspaceOut,
      rawOut: rawOut,
      evidenceOut: evidenceOut,
    );

    final spaceDump = Platform.environment['DSH_OCR_SPACE_DUMP'];
    if (spaceDump != null && spaceDump.isNotEmpty) {
      final sb = StringBuffer();
      for (var i = 0; i < crops.length; i++) {
        final fr = frameOut[i];
        if (fr == null || texts[i].isEmpty) continue;
        final b = boxes[i].bbox;
        sb.writeln(
          jsonEncode(<String, Object?>{
            'x0': b[0],
            'y0': b[1],
            'x1': b[2],
            'y1': b[3],
            'w': crops[i].width,
            'h': crops[i].height,
            'pspace': [
              for (final p in pspaceOut[i]!) (p * 1000).round() / 1000.0,
            ],
            'text': texts[i],
            'raw': rawOut[i],
            'frames': fr.toList(),
            'wh_ratio': crops[i].width / crops[i].height,
            'batch_max_wh_ratio': evidenceOut[i]?['batch_max_wh_ratio'],
          }),
        );
      }
      File(
        spaceDump,
      ).writeAsStringSync(sb.toString(), mode: FileMode.append, flush: true);
    }

    // ---------- 6a. 方向复核：cls 转过 180° 却一个字都没认出时，换回原方向再认 ----------
    //
    // 根因（S8「行距 2.0× 漏行」）：cls 的输入固定 48x192，正文行框的宽高比常在
    // 30-45，横向被压 13-22 倍。压扁后的纹理偶尔被判成 180°（实测 score 0.90-0.99），
    // 整行于是被转 180°，rec 连一个字都出不来（CTC 全 blank，score 0.0），
    // 该 span 又在 emit 时按「空文本」被静默丢弃——用户看到的是整行没有文字层。
    //
    // 复核刻意做得极窄：只兜「已按 cls 转过 180° 且 rec 空手而归」的框，且必须
    // 在未旋转的原框上重新认出 >= textScore 的文本才采用。因此
    //   * 没有这种框的页零成本（一次数组扫描，不碰模型）；
    //   * 任何**已有** span 的文本逐位不变（第一批 rec 的批内组成没有改动）；
    //   * 真·扫描倒置的页仍然走 cls 的旋转结果（那一方向认得出字，不进入复核）。
    final retry = Platform.environment['DSH_OCR_NO_CLS_RETRY'] == '1'
        ? const <int>[]
        : clsRetryCandidates(texts, rotatedByCls);
    if (retry.isNotEmpty) {
      sw
        ..reset()
        ..start();
      final alt = <RgbImage>[for (final i in retry) rawCrops[i]];
      final altText = List<String>.filled(alt.length, '');
      final altScore = List<double>.filled(alt.length, 0.0);
      final altEvidence = List<Map<String, dynamic>?>.filled(alt.length, null);
      await _recInto(alt, altText, altScore, evidenceOut: altEvidence);
      var recovered = 0;
      for (var k = 0; k < retry.length; k++) {
        final i = retry[k];
        if (altText[k].isEmpty) continue;
        if (!clsRetryShouldAdopt(
          altScore[k],
          scores[i],
          textScore,
          altText: altText[k],
          curText: texts[i],
        )) {
          continue;
        }
        texts[i] = altText[k];
        scores[i] = altScore[k];
        evidenceOut[i] = altEvidence[k];
        recovered++;
      }
      ocrClsRetryRecovered += recovered;
      sw.stop();
      _stage('cls-retry', sw.elapsedMicroseconds);
    }

    // ---------- 6b. 拆开被 det 并成一个框的两段并排文字 ----------
    //
    // 只在三关都过时才拆（见 ocr/span_split.dart 的注释）：
    // 形貌（内部竖直空白带）+ 字号台阶（左半墨迹明显更高）+ 页级版式证据
    // （切分点落在该页其它框的列边缘族里）。拆完对两半单独再跑一次 rec，
    // 再用**文本**校验一遍（字距接近、右半以中文为主、字数之和与整框相符），
    // 任何一关不过就保持原框——真书上宁可漏切，也不能多出 span。
    sw
      ..reset()
      ..start();
    final cuts = List<SpanCut?>.filled(crops.length, null);
    final splitText = List<String?>.filled(crops.length, null);
    final splitTextScore = List<double>.filled(crops.length, 0.0);
    final splitTextR = List<String?>.filled(crops.length, null);
    final splitTextScoreR = List<double>.filled(crops.length, 0.0);
    // ---------- 6a. 稀疏行重认（照抄 408 的 _retry_sparse_line）----------
    for (var i = 0; i < boxes.length; i++) {
      final retry = await _retrySparseLine(
        page: work,
        bbox: boxes[i].bbox,
        text: texts[i],
        score: scores[i],
        index: i,
      );
      if (retry == null) continue;
      texts[i] = retry.text;
      scores[i] = retry.score;
      if (retry.frames.isNotEmpty) frameOut[i] = retry.frames;
      if (retry.ev != null) evidenceOut[i] = retry.ev;
      // 关键：拆分探测（cuts/splitText）是在重认【之前】基于旧文本算的。
      // 若这一行被判为「可拆成两栏」，emit 会走拆分路径、用旧的 splitText，
      // 把刚重认出来的长文本整个丢掉。重认成功后必须清掉，让它走正常路径。
      cuts[i] = null;
      splitText[i] = null;
      splitTextR[i] = null;
    }
    // 排序用的收紧框（见 ocr/span_split.dart 的 SpanSplitProbe）：det 框自带的空白
    // 边距会把真实的栏间空隙挤窄，XY-Cut 于是看不见这条空隙。p42 实测：右栏行首的
    // 框左边缘比墨迹多出 26px，空隙只剩 3px（0.3% 内容宽，门槛 1.2%），整段双栏退化
    // 成 y 主序 = 左右栏逐行交错。这里只把**排序**用的矩形收紧到墨迹：
    // 输出的 bbox 与文本逐位不变，注入与坐标还原完全不受影响。
    final orderX = List<List<double>?>.filled(crops.length, null);
    final orderBox = Map<OcrBox, List<double>>.identity();
    final snapOrder = Platform.environment['DSH_OCR_NO_ORDER_SNAP'] != '1';
    var guttersCount = 0;
    if (Platform.environment['DSH_OCR_NO_SPAN_SPLIT'] != '1') {
      final edges = ColumnEdgeIndex.of(<List<double>>[
        for (final b in boxes) b.bbox,
      ]);
      // 页级栏间空隙：右边缘族 + 左边缘族共同证明的竖直栏线（跨栏路的前提）。
      final gutters = PageGutters.of(<List<double>>[
        for (final b in boxes) b.bbox,
      ]);
      guttersCount = gutters.count;
      // 收紧只允许「揭示」排序器本来就信任的栏线。窄于 trustedGapFrac × 内容宽的
      // 竖直空隙，XY-Cut 自己就当作不可信的窄缝（reading_order.dart 的
      // trustedGapFrac），把它榨成空白等于凭空制造一次页顶切分：p7（三栏目录，
      // 数字栏与菜名栏只隔 9.5px = 1.60% 内容宽）实测 ratio 0.9081 → 0.8543，
      // 整页退化成「先读完整列数字、再读完整列菜名」。
      final contentW = _contentWidth(<List<double>>[
        for (final b in boxes) b.bbox,
      ]);
      final minGutterW = contentW <= 0 ? 0.0 : trustedGapFrac * contentW;
      final halfCrops = <RgbImage>[];
      final halfOwner = <int>[];
      for (var i = 0; i < crops.length; i++) {
        if (texts[i].isEmpty) continue;
        final probe = probeBox(
          crops[i],
          textLength: texts[i].length,
          boxMinX: boxes[i].bbox[0],
          edges: edges,
          skipIndex: i,
          gutters: gutters,
          latinText: _latinFrac(texts[i]) >= 0.6,
        );
        if (probe == null) continue;
        if (snapOrder &&
            snapGutterOverlaps(
              gutters,
              boxes[i].bbox[0],
              boxes[i].bbox[2],
              minGutterW,
            )) {
          final r = orderSnapRect(
            boxes[i].bbox,
            inkFirst: probe.inkFirst,
            inkLast: probe.inkLast,
            ratioW: plan.ratioW,
            ratioH: plan.ratioH,
          );
          if (r != null) orderX[i] = r;
        }
        final cut = probe.cut;
        if (cut == null) continue;
        final c = crops[i];
        halfCrops
          ..add(c.crop(0, 0, cut.cut, c.height))
          ..add(c.crop(cut.cut, 0, c.width - cut.cut, c.height));
        halfOwner
          ..add(i)
          ..add(i);
        cuts[i] = cut;
      }
      sw.stop();
      _stage('span-split-probe', sw.elapsedMicroseconds);

      if (halfCrops.isNotEmpty) {
        sw
          ..reset()
          ..start();
        final ht = List<String>.filled(halfCrops.length, '');
        final hs = List<double>.filled(halfCrops.length, 0.0);
        await _recInto(halfCrops, ht, hs);
        sw.stop();
        _stage('span-split-rec', sw.elapsedMicroseconds);
        for (var k = 0; k < halfCrops.length; k += 2) {
          final i = halfOwner[k];
          final cut = cuts[i]!;
          // 两条路各用自己的文本校验：字号台阶那一路只服务「中文正文 + 中文图注」，
          // 跨栏那一路服务同字号双栏（英文教材双栏页）。
          final ok = cut.crossColumn
              ? _splitIsSaneCross(
                  cut,
                  texts[i],
                  ht[k],
                  ht[k + 1],
                  hs[k],
                  hs[k + 1],
                )
              : _splitIsSane(
                  crops[i],
                  cut,
                  texts[i],
                  ht[k],
                  ht[k + 1],
                  hs[k],
                  hs[k + 1],
                );
          if (!ok) {
            cuts[i] = null;
            continue;
          }
          splitText[i] = ht[k];
          splitTextScore[i] = hs[k];
          splitTextR[i] = ht[k + 1];
          splitTextScoreR[i] = hs[k + 1];
          ocrSpanSplitCount++;
        }
      }
    } else {
      sw.stop();
    }

    if (Platform.environment['DSH_OCR_ORDER_DEBUG'] == '1') {
      var sn = 0;
      for (final o in orderX) {
        if (o != null) sn++;
      }
      final sample = <String>[];
      for (var i = 0; i < orderX.length && sample.length < 6; i++) {
        final o = orderX[i];
        if (o == null) continue;
        final b = boxes[i].bbox;
        sample.add(
          b[0].round().toString() +
              '-' +
              b[2].round().toString() +
              '->' +
              o[0].round().toString() +
              '-' +
              o[2].round().toString(),
        );
      }
      final dbgMinW =
          trustedGapFrac *
          _contentWidth(<List<double>>[for (final b in boxes) b.bbox]);
      stderr.writeln(
        '[order-snap] snapped=' +
            sn.toString() +
            ' minW=' +
            dbgMinW.toStringAsFixed(1) +
            ' gutters=' +
            guttersCount.toString() +
            ' ratioW=' +
            plan.ratioW.toStringAsFixed(4) +
            ' ratioH=' +
            plan.ratioH.toStringAsFixed(4) +
            ' capped=' +
            plan.capped.toString() +
            ' rotated=' +
            rotatedByCls.where((v) => v).length.toString() +
            ' sample=' +
            sample.join(','),
      );
    }

    if (Platform.environment['DSH_OCR_SPLIT_DEBUG'] == '1') {
      var n = 0;
      for (final c in cuts) {
        if (c != null) n++;
      }
      stderr.writeln(
        '[span-split] thisPage=' +
            n.toString() +
            ' cumulative=' +
            ocrSpanSplitCount.toString() +
            ' probe=' +
            (ocrStageMs['span-split-probe'] ?? 0).toString() +
            'ms' +
            ' halfRec=' +
            (ocrStageMs['span-split-rec'] ?? 0).toString() +
            'ms',
      );
    }

    // ---------- 7. 坐标还原到原图（Python _get_origin_points）----------
    sw
      ..reset()
      ..start();
    final emitted = <OcrBox>[];
    OcrBox emit(
      List<double> pts,
      String text,
      double score, {
      Map<String, dynamic>? recognition,
    }) {
      for (var k = 0; k < pts.length; k += 2) {
        pts[k] = (pts[k] * plan.ratioW).clamp(0.0, img.width.toDouble());
        pts[k + 1] = (pts[k + 1] * plan.ratioH).clamp(
          0.0,
          img.height.toDouble(),
        );
      }
      final box = OcrBox(pts, text, score, recognition: recognition);
      emitted.add(box);
      return box;
    }

    for (var i = 0; i < boxes.length; i++) {
      if (texts[i].isEmpty) continue;
      final cut = cuts[i];
      final lt = splitText[i];
      if (cut != null && lt != null) {
        final b = boxes[i].bbox;
        final cx0 = b[0].floorToDouble();
        final cy0 = b[1].floorToDouble();
        final lx0 = cx0 + cut.inkLeft;
        final lx1 = cx0 + cut.gapStart;
        final rx0 = cx0 + cut.gapEnd;
        final rx1 = cx0 + cut.inkRight;
        // 两半各用自己的墨迹上下沿与左右沿：图注比正文小一号，两个 span 的框高、
        // 基线因此各自不同，文字层才会给它们各自的字号，且两个对象之间留出真实的空白
        // （用整框一分为二时两半共用一个框高/基线，图注会被排成正文的字号）。
        final lTop = cy0 + cut.leftTop;
        final lBot = cy0 + cut.leftBot + 1;
        final rTop = cy0 + cut.rightTop;
        final rBot = cy0 + cut.rightBot + 1;
        emit(
          <double>[lx0, lTop, lx1, lTop, lx1, lBot, lx0, lBot],
          lt,
          splitTextScore[i],
        );
        emit(
          <double>[rx0, rTop, rx1, rTop, rx1, rBot, rx0, rBot],
          splitTextR[i]!,
          splitTextScoreR[i],
        );
        continue;
      }
      // frames 与 raw（未补空格）等长；texts[i] 可能被 insertMissedSpaces 插过空格，
      // 用 rawOut 重建对齐：插入位置补 -1，文字层遇到 -1 就用相邻帧插值。
      final box = emit(
        boxes[i].points,
        texts[i],
        scores[i],
        recognition: _alignRecognitionEvidence(evidenceOut[i], texts[i]),
      );
      final ox = orderX[i];
      if (ox != null) orderBox[box] = ox;
    }
    sw.stop();
    _stage('coord', sw.elapsedMicroseconds);
    // 按阅读顺序重排（XY-Cut）：det 的顺序是光栅扫描，双栏页面会「左1 右1 左2 …」交错。
    // 只重排列表，不动任何框的坐标与识别文本；排序用的矩形取「墨迹收紧框」
    // （orderBox，见上面 orderX 的注释），输出的 bbox 仍是 det 原始矩形。
    // 目录页（点线引导符）：det 会把一整行切成多个碎片（'第一章'/'绪论'/'15'），
    // 产品是「一框一 span」，于是同一目录行被拆成多个 span、目录解析拿不到整行。
    // mergeLeaderFragments 按 y 基线聚类把它们并回一个框；判据很保守（≥3 碎片 +
    // 全是短文本 + 存在大水平空隙），普通正文页一个框都不动。
    var ordered = sortByReadingOrder(
      mergeLeaderFragments(emitted),
      bbox: (b) => orderBox[b] ?? b.bbox,
    );
    // A2：版面 image/chart/table 框内按行重排（表格「列串」修复）。坐标口径用
    // det 原始 bbox（与实验侧一致），框外元素一个不动；useLayout=false 时跳过，
    // 行为与历史逐字节一致。见 graphic_row_order.dart 头部注释。
    if (layoutBoxes != null && layoutBoxes.isNotEmpty) {
      final graphic = <List<double>>[
        for (final lb in layoutBoxes)
          if (lb.isGraphic) lb.bbox,
      ];
      if (graphic.isNotEmpty) {
        // 诊断（来源标注）：默认关。开 DSH_OCR_ORDER_DEBUG=1 时把「哪些元素被重排、
        // 依据哪个版面框、行数、改动前后顺序」写进 stderr，用于排查某页顺序异常。
        final bool orderDebug =
            Platform.environment['DSH_OCR_ORDER_DEBUG'] == '1';
        ordered = reorderInsideGraphicBoxes(
          ordered,
          bbox: (b) => b.bbox,
          graphicBoxes: graphic,
          onReport: orderDebug
              ? (GraphicReorderReport r) {
                  stderr.writeln(
                    '[order] page spans=' +
                        r.totalItems.toString() +
                        ' inside=' +
                        r.itemsInside.toString() +
                        ' groups=' +
                        r.groups.length.toString() +
                        ' changed=' +
                        r.changedGroups.toString(),
                  );
                  for (final g in r.groups) {
                    if (!g.changed) continue;
                    stderr.writeln(
                      '[order]   by=' +
                          g.reason +
                          ' box=[' +
                          g.box.map((v) => v.toStringAsFixed(0)).join(',') +
                          '] rows=' +
                          g.rowCount.toString() +
                          ' n=' +
                          g.sourceIndexes.length.toString() +
                          ' from=' +
                          g.sourceIndexes.take(8).join(',') +
                          ' to=' +
                          g.resultIndexes.take(8).join(','),
                    );
                  }
                }
              : null,
        );
      }
    }
    // 页码列拉回本行（见 ocr/page_number_column.dart）：目录页「标题 …… 页码」
    // 排版里，页码列会被 XY-Cut 当成独立一栏排到整页末尾，于是同一视觉行在
    // 内容流里相隔几百个字，用户拖一行就选中一大片。
    // 只在「≥3 个短数字右边缘对齐成一列」时动手，所以正文页一个都不会被动。
    // DSH_OCR_NO_NUMBER_COHERE=1 关掉。
    if (Platform.environment['DSH_OCR_NO_NUMBER_COHERE'] == '1') return ordered;
    List<double> bb(OcrBox b) => orderBox[b] ?? b.bbox;
    if (!hasPageNumberColumns(ordered, bbox: bb, text: (b) => b.text)) {
      return ordered;
    }
    // 先整页按「居中页眉 → 左栏 → 右栏」重排（居中页眉横跨两栏时 XY-Cut 会把它
    // 和其中一栏归到一起，顺序就乱了），再把单栏目录里的页码拉回本行。
    final byColumn = orderTwoColumnTocPage(
      ordered,
      bbox: bb,
      text: (b) => b.text,
    );
    return coherePageNumberColumns(byColumn, bbox: bb, text: (b) => b.text);
  }

  /// 对 [crops] 跑 rec，把文本与置信度写回 [texts] / [scores]（下标一致）。
  ///
  /// 分批语义必须保持**逐位**不变：按像素宽排序、固定 _recBatch 个一批，
  /// 批内几何决定 imgW。（每次调用独立分批，所以对拆出来的两半单独调用时
  /// 会用这两半自己的 imgW——那是新 span，不影响任何既有 span 的文本。）
  Future<void> _recInto(
    List<RgbImage> crops,
    List<String> texts,
    List<double> scores, {
    List<Int32List?>? framesOut,
    List<Float32List?>? spaceProbOut,
    List<String>? rawOut,
    List<Map<String, dynamic>?>? evidenceOut,
  }) async {
    final equivalentClasses = <int, int>{
      if (evidenceOut != null)
        for (var i = 0; i < _chars.length; i++)
          if (_chars[i].runes.length == 1 &&
              _chars[i].runes.first >= 0xff01 &&
              _chars[i].runes.first <= 0xff5e)
            _chars[i].runes.first: i + 1,
    };
    final sw = Stopwatch();
    final order = List<int>.generate(crops.length, (i) => i);
    order.sort((a, b) => crops[a].width.compareTo(crops[b].width));

    for (var beg = 0; beg < crops.length; beg += _recBatch) {
      final end = math.min(crops.length, beg + _recBatch);
      sw
        ..reset()
        ..start();
      final batch = <RgbImage>[];
      for (var i = beg; i < end; i++) {
        batch.add(crops[order[i]]);
      }
      var maxWhRatio = _recShapeW / _recShapeH;
      for (final c in batch) {
        final r = c.width / c.height;
        if (r > maxWhRatio) maxWhRatio = r;
      }
      final imgW = (_recShapeH * maxWhRatio).round();
      // 已实测并**放弃**「把张量宽裁到批内实际内容宽（裁 T）」这一优化：
      // 假设「右侧 padding 列只会产出 blank，裁掉无害」是**错的**。
      // 实测 30 页：13 页框数变化（59→60、54→55、64→66、61→57…），
      // 11 页文本变化，坐标最大漂移 1464 px，且 rec_infer 反而
      // 1658 → 1914 ms（张量形状变了，ORT 走了不同的 kernel 路径）。
      // 原因：rec 网络是固定输入宽的 CNN+BiLSTM，右侧零列参与
      // 特征图与双向上下文，不是「无害的尾巴」。
      // 结论：imgW 必须是 48×批内最大 aspect，不可裁剪。
      // 直接写进整批的大张量，省掉「每框一个小 Float32List + 再 setRange 拼一次」。
      // 数值逐位相同：每个元素仍由同一条 _writeNormRec 路径算出。
      final merged = Float32List((end - beg) * 3 * _recShapeH * imgW);
      final perBatch = 3 * _recShapeH * imgW;
      for (var i = 0; i < batch.length; i++) {
        _writeNormRec(batch[i], imgW, merged, i * perBatch);
      }
      final inp = await OrtValue.fromList(merged, [
        end - beg,
        3,
        _recShapeH,
        imgW,
      ]);
      sw.stop();
      _stage('rec-resize', sw.elapsedMicroseconds);

      sw
        ..reset()
        ..start();
      // 输入和输出都在 whenComplete 里释放：原来只在推理成功时才 dispose，
      // 一次推理抛错就漏一份输入/输出张量。
      final out = await _rec!.run({'x': inp}).whenComplete(inp.dispose);
      sw.stop();
      _stage('rec-infer', sw.elapsedMicroseconds);
      sw
        ..reset()
        ..start();
      final v = out.values.first;
      final shape = v.shape;
      final n = shape[0], t = shape[1], c = shape[2];
      // 优先走**原生 argmax**：只回 n*t 个「最优类索引 + 分数 + 空格类分数」，
      // 而不是把 n*t*c 个概率全搬进 Dart。本项目字典 18,708 行（18,710 类），
      // 一次 6x180x18710 的输出是 77 MB —— 为了拿 6x180 个答案搬 77 MB。
      // 实测一页 7 次调用共 530 MB、1.2 秒，全花在这上面。
      //
      // 未实现该通道的平台（Android/iOS/macOS/Linux 的插件）会抛
      // UnimplementedError / MissingPluginException，这里回退到全量张量，
      // 结果与历史逐位一致 —— 只有速度不同，所以可移植性不受影响。
      final spaceIdx = recSpaceClassIndex(c, _chars.length);
      (Int32List, Float32List, Float32List)? reduced;
      List<dynamic>? flat;
      try {
        reduced = await v.asReduced(spaceIndex: spaceIdx);
        sw.stop();
        _stage('rec-reduce', sw.elapsedMicroseconds);
      } catch (_) {
        reduced = null;
        sw
          ..reset()
          ..start();
        flat = await v.asFlattenedList();
        sw.stop();
        _stage('rec-transfer', sw.elapsedMicroseconds);
      }
      if (Platform.environment['DSH_OCR_DEBUG_MODEL'] == '1') {
        final elems = shape.fold<int>(1, (a, b) => a * b);
        stderr.writeln(
          '[rec] shape=' +
              shape.join('x') +
              ' elems=' +
              elems.toString() +
              ' MB=' +
              (elems * 4 / 1048576).toStringAsFixed(1) +
              ' reduced=' +
              (reduced != null).toString() +
              ' ms=' +
              sw.elapsedMilliseconds.toString(),
        );
      }
      // 自定义 rec：用真实类别数校验字典兼容性（只做一次，结果记住）。
      // 必须在校验通过后才记，先标记再抛错会让第二次调用直接放行。
      if (_recClassCountChecked == null) {
        final expectBlank = _chars.length + 1;
        final expectSpace = _chars.length + 2;
        if (c != expectBlank && c != expectSpace) {
          throw ArgumentError(
            'OnnxOcr: 自定义 rec 模型与字典不匹配——模型输出类别数=' +
                c.toString() +
                '，字典 ' +
                _chars.length.toString() +
                ' 字符，应为 ' +
                expectBlank.toString() +
                '（含 blank）或 ' +
                expectSpace.toString() +
                '（含 blank+空格）。请确认这份 rec 模型配的是它自己的字典。',
          );
        }
        _recClassCountChecked = c;
      }
      final data = flat == null ? null : _asFloat32(flat);
      if (data != null) {
        sw.stop();
        _stage('rec-toF32', sw.elapsedMicroseconds);
      }
      sw
        ..reset()
        ..start();
      try {
        for (var i = 0; i < n; i++) {
          final (txt, score, frames, pspace) = data != null
              ? _ctcDecodeFlat(data, i * t * c, t, c)
              : _ctcDecodeReduced(reduced!, i, t, c);
          sw.stop();
          _stage('ctc', sw.elapsedMicroseconds);
          sw
            ..reset()
            ..start();
          if (score >= textScore) {
            final at = order[beg + i];
            final noSpace =
                Platform.environment['DSH_OCR_NO_WORD_SPACE'] == '1';
            texts[at] = noSpace ? txt : insertMissedSpaces(txt, frames, pspace);
            scores[at] = score;
            if (framesOut != null) framesOut[at] = frames;
            if (spaceProbOut != null) spaceProbOut[at] = pspace;
            if (rawOut != null) rawOut[at] = txt;
            if (evidenceOut != null && txt.runes.length == frames.length) {
              final probabilities = <double>[];
              if (data != null) {
                for (var k = 0; k < frames.length; k++) {
                  final cp = txt.runes.elementAt(k);
                  final alternate = cp >= 33 && cp <= 126 ? cp + 0xfee0 : -1;
                  final ci = equivalentClasses[alternate];
                  probabilities.add(
                    ci == null ? -1 : data[i * t * c + frames[k] * c + ci],
                  );
                }
              } else {
                // 压缩路径下只 gather 那几十个「全角候选」的概率。
                final offsets = <int>[];
                final slots = <int>[];
                for (var k = 0; k < frames.length; k++) {
                  final cp = txt.runes.elementAt(k);
                  final alternate = cp >= 33 && cp <= 126 ? cp + 0xfee0 : -1;
                  final ci = equivalentClasses[alternate];
                  if (ci == null) continue;
                  slots.add(k);
                  offsets.add(i * t * c + frames[k] * c + ci);
                }
                final vals = offsets.isEmpty
                    ? Float32List(0)
                    : await v.gather(offsets);
                var vi = 0;
                var nextSlot = 0;
                for (var k = 0; k < frames.length; k++) {
                  if (nextSlot < slots.length && slots[nextSlot] == k) {
                    probabilities.add(vals[vi++]);
                    nextSlot += 1;
                  } else {
                    probabilities.add(-1);
                  }
                }
              }
              evidenceOut[at] = {
                'text': txt,
                'frames': frames.toList(),
                'frame_count': t,
                // 408 的 line_txt_len = T * wh_ratio / max_wh_ratio（官方
                // rec_postprocess.py:122）。少了这两个值就只能拿 T 当分母，
                // 短行会算出「覆盖率只有 10%」这种假象。
                'wh_ratio': batch[i].width / batch[i].height,
                'batch_max_wh_ratio': maxWhRatio,
                'fullwidth_candidates': probabilities,
              };
            }
          }
        }
      } finally {
        // 两条路径都在这里释放：压缩路径要等 gather 完才能放。
        try {
          await v.dispose();
        } catch (_) {}
      }
    }
  }

  /// 切分后的**文本**校验：任何一条不过就放弃切分、保持原框。
  ///
  /// 用识别结果自己验证几何假设，比再加几何阈值更稳：
  ///   - 两半都得识别出文字且置信度过线（切进字缝会得到半截字、分数掉下来）；
  ///   - 两半的「墨迹宽/字数」接近（同一栏里的两段文字字距一致；中文与西文混排
  ///     的一行两侧字距会差一倍以上）；
  ///   - 右半以中文为主（本流水线要修的是「中文正文 + 中文图注」，不是中西文混排）；
  ///   - 两半字数之和与整框字数相差不超过 30%（切错位置会丢字）。
  bool _splitIsSane(
    RgbImage crop,
    SpanCut cut,
    String whole,
    String left,
    String right,
    double leftScore,
    double rightScore,
  ) {
    if (left.isEmpty || right.isEmpty) return false;
    if (leftScore < textScore || rightScore < textScore) return false;
    final leftInk = cut.gapStart.toDouble();
    final rightInk = (crop.width - cut.gapEnd).toDouble();
    if (leftInk <= 0 || rightInk <= 0) return false;
    final pitchL = leftInk / left.length;
    final pitchR = rightInk / right.length;
    if (pitchR <= 0) return false;
    final ratio = pitchL / pitchR;
    if (ratio < 0.80 || ratio > 1.35) return false;
    var cjk = 0;
    for (final c in right.codeUnits) {
      if (c >= 0x4E00 && c <= 0x9FFF) cjk++;
    }
    if (cjk / right.length < 0.85) return false;
    final sum = left.length + right.length;
    if (sum < whole.length * 0.7 || sum > whole.length * 1.3) return false;
    return true;
  }

  /// 跨栏切分的**文本**校验：任何一条不过就放弃切分、保持原框。
  ///
  /// 与 [_splitIsSane] 的区别只在「不要求右半是中文」：跨栏路修的是同字号双栏
  /// （英文教材），两半文种相同、字距一致才是真栏。任何一条不过就退回原框，
  /// 保证「宁可漏切，不可误切」。
  bool _splitIsSaneCross(
    SpanCut cut,
    String whole,
    String left,
    String right,
    double leftScore,
    double rightScore,
  ) {
    if (left.isEmpty || right.isEmpty) return false;
    if (left.length < 3 || right.length < 3) return false;
    if (leftScore < textScore || rightScore < textScore) return false;
    final leftInk = cut.gapStart.toDouble();
    final rightInk = (cut.inkRight - cut.gapEnd).toDouble();
    if (leftInk <= 0 || rightInk <= 0) return false;
    final pitchL = leftInk / left.length;
    final pitchR = rightInk / right.length;
    if (pitchR <= 0) return false;
    final ratio = pitchL / pitchR;
    if (ratio < 0.72 || ratio > 1.38) return false;
    // 同一文种：两半要么都以中文为主，要么都不是（拉丁/数字）。混排说明切点
    // 落在「中文正文 + 西文注号」这种单行内部，不切。
    final fL = _cjkFrac(left);
    final fR = _cjkFrac(right);
    final bothCjk = fL >= 0.5 && fR >= 0.5;
    final bothLatin = fL < 0.3 && fR < 0.3;
    if (!bothCjk && !bothLatin) return false;
    final sum = left.length + right.length;
    if (sum < whole.length * 0.7 || sum > whole.length * 1.3) return false;
    return true;
  }

  /// 拉丁字母/数字的占比（跨栏路只服务拉丁文本，见 span_split.dart）。
  static double _latinFrac(String text) {
    if (text.isEmpty) return 0.0;
    var n = 0;
    for (final c in text.codeUnits) {
      if ((c >= 0x41 && c <= 0x5A) ||
          (c >= 0x61 && c <= 0x7A) ||
          (c >= 0x30 && c <= 0x39)) {
        n++;
      }
    }
    return n / text.length;
  }

  /// 文本里中日韩统一汉字的占比。
  static double _cjkFrac(String text) {
    if (text.isEmpty) return 0.0;
    var n = 0;
    for (final c in text.codeUnits) {
      if (c >= 0x4E00 && c <= 0x9FFF) n++;
    }
    return n / text.length;
  }

  /// 取 det 输出的概率图（扁平 Float32List，行主序 HxW）。
  /// 快路径：ORT 回传的本就是 Float32List，走 setRange 不做逐元素 `as num` 装箱。
  Float32List _probFromFlat(List<dynamic> flat, int h, int w) {
    final need = h * w;
    final skip = flat.length - need;
    final out = Float32List(need);
    if (flat is Float32List) {
      out.setRange(0, need, flat, skip);
      return out;
    }
    for (var k = 0; k < need; k++) {
      out[k] = (flat[skip + k] as num).toDouble();
    }
    return out;
  }

  Float32List _asFloat32(List<dynamic> src) {
    if (src is Float32List) {
      _recordTensorSource(src, src.length, fast: true);
      return src;
    }
    _recordTensorSource(src, src.length, fast: false);
    final out = Float32List(src.length);
    for (var i = 0; i < src.length; i++) {
      out[i] = (src[i] as num).toDouble();
    }
    return out;
  }

  /// 首次调用时记录一次张量来源（诊断用）。只读不写、不参与任何计算。
  void _recordTensorSource(Object src, int length, {required bool fast}) {
    if (!tensorDiagnostics || _lastTensorSourceType != null) return;
    _lastTensorSourceType = src.runtimeType.toString();
    _lastTensorSourceLength = length;
    _lastTensorFastPath = fast;
  }

  /// CTC 贪心解码，直接在扁平张量上做（不再构造 List<List<double>>）。
  ///
  /// 类别表是**三段**，不是「blank + 字典」两段：
  ///   0             = blank
  ///   1..n          = ppocrv4_dict.txt 的 n 个字符（实测 n = 6623，**不含空格**）
  ///   n+1（= 6624） = 空格
  /// 空格来自 PaddleOCR 的 use_space_char=True：keys 文件里没有空格，解码前把
  /// " " 追加到字符表末尾；v4 rec 模型的输出维度因此是 **6625** 而不是 6624
  /// （实测 ch_PP-OCRv4_rec_infer.onnx 输出 [N,T,6625]）。旧实现只认 1..n，
  /// 把第 6624 类当越界**静默丢弃**，于是英文的词间空格 100% 消失
  /// （p36 实测：原生 568 个空格 → 我们 0 个，复制出 "politicalgeography"）。
  /// 与 [_ctcDecodeFlat] 逐条等价，只是数据来源换成原生算好的
  /// argmax 三数组（最优类索引 / 最优值 / 空格类概率），
  /// 不再需要 n*t*c 的全量张量。
  (String, double, Int32List, Float32List) _ctcDecodeReduced(
    (Int32List, Float32List, Float32List) reduced,
    int i,
    int t,
    int c,
  ) {
    final (bestIdx, bestVal, spaceVal) = reduced;
    final sb = StringBuffer();
    final frames = <int>[];
    final spaceProb = Float32List(t);
    var sum = 0.0;
    var cnt = 0;
    var prev = -1;
    final nChars = _chars.length;
    final spaceIdx = recSpaceClassIndex(c, nChars);
    final off = i * t;
    for (var s = 0; s < t; s++) {
      final best = bestIdx[off + s];
      final bv = bestVal[off + s];
      spaceProb[s] = off + s < spaceVal.length ? spaceVal[off + s] : 0.0;
      if (best != prev && best != 0) {
        final ci = best - 1;
        if (ci >= 0 && ci < nChars) {
          sb.write(_chars[ci]);
          frames.add(s);
          sum += bv;
          cnt++;
        } else if (best == spaceIdx) {
          sb.write(' ');
          frames.add(s);
        }
      }
      prev = best;
    }
    final raw = cnt == 0 ? '' : sb.toString();
    if (cnt == 0) return ('', 0.0, Int32List(0), Float32List(0));
    final cps = raw.runes.toList();
    var l = 0;
    var r = cps.length;
    while (l < r && cps[l] == 0x20) {
      l++;
    }
    while (r > l && cps[r - 1] == 0x20) {
      r--;
    }
    final out = Int32List(r - l);
    for (var k = l; k < r; k++) {
      out[k - l] = k < frames.length ? frames[k] : 0;
    }
    return (String.fromCharCodes(cps.sublist(l, r)), sum / cnt, out, spaceProb);
  }

  (String, double, Int32List, Float32List) _ctcDecodeFlat(
    Float32List data,
    int off,
    int t,
    int c,
  ) {
    final sb = StringBuffer();
    final frames = <int>[];
    final spaceProb = Float32List(t);
    var sum = 0.0;
    var cnt = 0;
    var prev = -1;
    final nChars = _chars.length;
    // 空格下标由 rec_charset.dart 统一给出（含「类别数对不上就不猜」的守卫）。
    final spaceIdx = recSpaceClassIndex(c, nChars);
    for (var s = 0; s < t; s++) {
      final base = off + s * c;
      var best = 0;
      var bv = data[base];
      for (var k = 1; k < c; k++) {
        final v = data[base + k];
        if (v > bv) {
          bv = v;
          best = k;
        }
      }
      final pSpace = spaceIdx >= 0 && spaceIdx < c
          ? data[base + spaceIdx]
          : 0.0;
      spaceProb[s] = pSpace;
      if (best != prev && best != 0) {
        final ci = best - 1;
        if (ci >= 0 && ci < nChars) {
          sb.write(_chars[ci]);
          frames.add(s);
          sum += bv;
          cnt++;
        } else if (best == spaceIdx) {
          // 空格是词边界，必须留进文本，否则复制/搜索全废
          // （"political geography" 会变成 "politicalgeography"）。
          //
          // 但**不计入置信度均值**（sum/cnt 只统计真正的字符）：空白/装饰框
          // 会被 rec 读出一串高置信度空格，一旦计分就会把垃圾框的均值抬过
          // textScore，凭空多出 "s"、's s  si, e p    s  n' 这种 span
          // （实测 p1/p2 各多 1 个 conf≈0.54 的伪 span）。只写不记分时，
          // 纯空白框 cnt 仍为 0 → 文本为空 → span 照旧被丢弃。
          sb.write(' ');
          frames.add(s);
        }
      }
      prev = best;
    }
    // 只去首尾：中间的空格是词边界，一个都不能动。
    final raw = cnt == 0 ? '' : sb.toString();
    if (cnt == 0) return ('', 0.0, Int32List(0), Float32List(0));
    // 帧号是按码位记录的，trim 必须同样按码位走：用 String.length /
    // substring 会把非 BMP 字（代理对）当成两个位置，索引与 frames 长度不一致，
    // 结果要么抛 RangeError 让整页没有文字层，要么截断后半句。
    final cps = raw.runes.toList();
    var l = 0;
    var r = cps.length;
    while (l < r && cps[l] == 0x20) {
      l++;
    }
    while (r > l && cps[r - 1] == 0x20) {
      r--;
    }
    final out = Int32List(r - l);
    for (var i = l; i < r; i++) {
      out[i - l] = i < frames.length ? frames[i] : 0;
    }
    return (String.fromCharCodes(cps.sublist(l, r)), sum / cnt, out, spaceProb);
  }

  /// 稀疏行重认（照抄 408 的 _retry_sparse_line）。
  /// 触发：行又长（宽高比 ≥ 12）、置信度 < 0.85、字数明显偏少。
  /// 做法：整行连余量裁下，跳过检测直接喂 rec 重认。
  Future<
    ({String text, double score, Int32List frames, Map<String, dynamic>? ev})?
  >
  _retrySparseLine({
    required RgbImage page,
    required List<double> bbox,
    required String text,
    required double score,
    required int index,
  }) async {
    final w = bbox[2] - bbox[0];
    final h = bbox[3] - bbox[1];
    final aspect = w / math.max(h, 1.0);
    final visible = text.replaceAll(' ', '').length;
    final bool dbg = Platform.environment['DSH_OCR_SPARSE_DEBUG'] == '1';
    if (dbg) {
      stderr.writeln(
        '[SPARSE-IN] #' +
            index.toString() +
            ' aspect=' +
            aspect.toStringAsFixed(1) +
            ' score=' +
            score.toStringAsFixed(2) +
            ' visible=' +
            visible.toString() +
            ' text=' +
            text.substring(0, math.min(10, text.length)),
      );
    }
    if (aspect < 12 ||
        score >= 0.85 ||
        visible > math.max(3, (aspect * 0.2).toInt())) {
      return null;
    }
    // 官方用 0.75 行高留余量，但那是目录页（行间距大）的口径；
    // 密集书页上 0.75 会把邻行圈进来，重认文本混入邻行内容。
    // 收到 0.28 行高：足够包住字形上下缘，又不会带进邻行。
    final pad = math.max(2, (h * 0.28).round());
    final x0 = (bbox[0] - pad).floor().clamp(0, page.width - 1);
    final y0 = (bbox[1] - pad).floor().clamp(0, page.height - 1);
    final x1 = (bbox[2] + pad).ceil().clamp(x0 + 1, page.width);
    final y1 = (bbox[3] + pad).ceil().clamp(y0 + 1, page.height);
    if (x1 - x0 < 8 || y1 - y0 < 8) return null;
    final crop = page.crop(x0, y0, x1 - x0, y1 - y0);
    final t = List<String>.filled(1, '');
    final s = List<double>.filled(1, 0.0);
    final f = List<Int32List?>.filled(1, null);
    final p = List<Float32List?>.filled(1, null);
    final raw = List<String>.filled(1, '');
    final ev = List<Map<String, dynamic>?>.filled(1, null);
    try {
      await _recInto(
        [crop],
        t,
        s,
        framesOut: f,
        spaceProbOut: p,
        rawOut: raw,
        evidenceOut: ev,
      );
    } catch (e) {
      if (dbg) {
        stderr.writeln(
          '[SPARSE] #' + index.toString() + ' rec 异常 ' + e.toString(),
        );
      }
      return null;
    }
    final s2 = s[0];
    final vis2 = t[0].replaceAll(' ', '').length;
    final need = math.max(visible + 4, (aspect * 0.3).toInt());
    final cap = math.max(12, (aspect * 3).toInt());
    final pass =
        t[0].isNotEmpty &&
        s2.isFinite &&
        s2 >= 0 &&
        s2 <= 1 &&
        s2 >= math.max(0.8, score + 0.1) &&
        vis2 >= need &&
        vis2 <= cap;
    stderr.writeln(
      '[SPARSE] #' +
          index.toString() +
          ' aspect=' +
          aspect.toStringAsFixed(1) +
          ' 原(' +
          visible.toString() +
          '字/' +
          score.toStringAsFixed(2) +
          ') 新(' +
          vis2.toString() +
          '字/' +
          s2.toStringAsFixed(2) +
          ') need=' +
          need.toString() +
          ' cap=' +
          cap.toString() +
          (pass ? ' 采纳' : ' 拒绝') +
          ' 原=' +
          text.substring(0, math.min(14, text.length)) +
          ' 新=' +
          t[0].substring(0, math.min(14, t[0].length)),
    );
    if (!pass) return null;
    return (text: t[0], score: s2, frames: f[0] ?? Int32List(0), ev: ev[0]);
  }

  RgbImage _cropBox(RgbImage img, DetBox box) {
    final b = box.bbox;
    return img.crop(
      b[0].floor(),
      b[1].floor(),
      (b[2] - b[0]).ceil() + 1,
      (b[3] - b[1]).ceil() + 1,
    );
  }

  Future<List<({String label, double score})>> _runCls(
    List<RgbImage> crops,
  ) async {
    final out = <({String label, double score})>[];
    for (var beg = 0; beg < crops.length; beg += clsBatch) {
      final end = math.min(crops.length, beg + clsBatch);
      final tensors = <Float32List>[];
      for (var i = beg; i < end; i++) {
        tensors.add(_resizeNormCls(crops[i]));
      }
      final merged = _concatBatch(tensors);
      final inp = await OrtValue.fromList(merged, [
        end - beg,
        3,
        _clsShapeH,
        _clsShapeW,
      ]);
      final res = await _cls!.run({'x': inp}).whenComplete(inp.dispose);
      final v = res.values.first;
      final shape = v.shape;
      final data = _asFloat32(
        await v.asFlattenedList().whenComplete(v.dispose),
      );
      final n = shape[0];
      final c = shape[1];
      for (var i = 0; i < n; i++) {
        var best = 0;
        var bv = data[i * c];
        for (var k = 1; k < c; k++) {
          if (data[i * c + k] > bv) {
            bv = data[i * c + k];
            best = k;
          }
        }
        out.add((label: _clsLabels[best], score: bv));
      }
    }
    return out;
  }

  Float32List _resizeNormCls(RgbImage img) {
    final h = _clsShapeH;
    final w = _clsShapeW;
    final ratio = img.width / img.height;
    var rw = (h * ratio).ceil();
    if (rw > w) rw = w;
    if (rw < 1) rw = 1;
    final r = img.resize(rw, h);
    final out = Float32List(3 * h * w);
    final plane = h * w;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < rw; x++) {
        final i = (y * r.width + x) * 3;
        final di = y * w + x;
        out[di] = (r.rgb[i] / 255.0 - 0.5) / 0.5;
        out[plane + di] = (r.rgb[i + 1] / 255.0 - 0.5) / 0.5;
        out[plane * 2 + di] = (r.rgb[i + 2] / 255.0 - 0.5) / 0.5;
      }
    }
    return out;
  }

  /// 把单个 crop 归一化写进整批张量 [out] 的 [off] 处（off 为 3*h*imgW 的整数倍）。
  /// 数值与旧的「每框单独建一个 Float32List 再拼接」逐位相同。
  void _writeNormRec(RgbImage img, int imgW, Float32List out, int off) {
    final h = _recShapeH;
    final ratio = img.width / img.height;
    var rw = (h * ratio).ceil();
    if (rw > imgW) {
      rw = imgW;
    } else if (rw < 1) {
      rw = 1;
    }
    final r = img.resize(rw, h);
    final plane = h * imgW;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < rw; x++) {
        final i = (y * r.width + x) * 3;
        final di = off + y * imgW + x;
        out[di] = r.rgb[i] / 255.0;
        out[plane + di] = r.rgb[i + 1] / 255.0;
        out[plane * 2 + di] = r.rgb[i + 2] / 255.0;
      }
    }
  }

  Float32List _concatBatch(List<Float32List> tensors) {
    if (tensors.length == 1) return tensors[0];
    final per = tensors[0].length;
    final out = Float32List(per * tensors.length);
    for (var i = 0; i < tensors.length; i++) {
      out.setRange(i * per, (i + 1) * per, tensors[i]);
    }
    return out;
  }

  /// 从 shape 里取 (H, W)。
  (int, int) _shapeHW(List<int> shape) {
    if (shape.length == 2) return (shape[0], shape[1]);
    if (shape.length == 3) return (shape[1], shape[2]);
    return (shape[shape.length - 2], shape[shape.length - 1]);
  }

  List<String> _loadCharsFromFile(String path) {
    final f = File(path);
    if (!f.existsSync()) return [];
    return _splitDict(f.readAsStringSync());
  }

  /// 切字符表（换行处理见下）。文件模式与 asset 模式共用，保证两条路径同解。
  List<String> _splitDict(String text) {
    // ppocrv4_dict.txt 是 CRLF（实测首字节 27 0d 0a）。Python 的 open() 走
    // universal newlines 会把 \r\n 折成 \n，Dart 不会——只按 \n 切会让每个
    // 字符尾部挂一个 \r（基线输出里每个字后面都有换行，就是这个毛病）。
    return text
        .split(String.fromCharCode(10))
        .map((l) => l.endsWith('\r') ? l.substring(0, l.length - 1) : l)
        .where((l) => l.isNotEmpty)
        .toList();
  }

  Future<List<String>> _loadCharsFromAsset() async {
    // flutter_onnxruntime 不暴露 model metadata，字符表用随包 txt。
    // 桌面：给了 modelsDir 且文件存在 -> 走原来那条 File 路径（行为不变）。
    final dir = modelsDir;
    if (dir != null) {
      final f = File(dir + '/ppocrv4_dict.txt');
      if (f.existsSync()) return _loadCharsFromFile(f.path);
    }
    // Android/iOS：assets 在 APK/IPA 内，没有可读文件路径，只能走 asset bundle。
    // 键名与三个 onnx 会话走同一套候选前缀（见 modelAssetKeyPrefixes）：
    // 应用自带模型时命中无前缀键，纯依赖 flutter_ocr 时命中包名前缀键。
    // 与 onnx 共用同一个探测器，所以四条资产走的是同一条解析路径。
    final key = await resolveModelAssetKey('ppocrv4_dict.txt');
    try {
      final s = await rootBundle.loadString(key);
      return _splitDict(s);
    } catch (e) {
      throw StateError(
        'ppocrv4_dict.txt 加载失败（modelsDir=$dir）：解析出的资产键 '
        '$key 读取时出错。原始错误：$e',
      );
    }
  }
}
